//! A look at a document's shape before usvg builds it.
//!
//! roxmltree parses nested elements by recursion, usvg expands every `use`
//! into a copy of what it points at and follows `url(#…)` and `href`
//! references by recursion, and the walk in `read` does the same. A small file
//! can therefore ask for a huge tree (uses of uses of uses) or one deep enough
//! to overflow the stack. Nesting is first measured on the raw text, before
//! roxmltree sees it (`nesting`); then the parsed XML is measured with every
//! reference followed (`check`), including those a `<style>` sheet adds, matched
//! the way usvg matches them. Neither recurses.

use usvg::roxmltree::{Document, Node};

use super::read::{MAX_DEPTH, MAX_NODES};
use crate::Error;

const XLINK: &str = "http://www.w3.org/1999/xlink";

#[derive(Clone, Copy)]
enum State {
    Unvisited,
    InProgress,
    /// How deep the element reaches and how many elements it expands to.
    Done {
        depth: usize,
        nodes: usize,
    },
}

/// Where an element leads: its children and a `use`'s target are copied into
/// it, while any other reference is only followed.
struct Edge<'a, 'input> {
    to: Node<'a, 'input>,
    copied: bool,
}

/// Refuses text whose elements nest deeper than `MAX_DEPTH`, and a DTD entity
/// that would expand into markup, since roxmltree would parse that by
/// recursion too. Anything else malformed is left for roxmltree to report.
pub fn nesting(text: &str) -> Result<(), Error> {
    let too_deep = || Error::InputTooComplex(format!("nested over {MAX_DEPTH} levels deep"));
    let bytes = text.as_bytes();
    let after = |from: usize, end: &str| text[from..].find(end).map_or(bytes.len(), |at| from + at + end.len());
    let (mut at, mut depth) = (0usize, 0usize);
    while let Some(offset) = text[at..].find('<') {
        at += offset;
        let rest = &text[at..];
        at = if rest.starts_with("<!--") {
            after(at, "-->")
        } else if rest.starts_with("<![CDATA[") {
            after(at, "]]>")
        } else if rest.starts_with("<?") {
            after(at, "?>")
        } else if rest.starts_with("<!") {
            doctype(text, at)?
        } else if rest.starts_with("</") {
            depth = depth.saturating_sub(1);
            after(at, ">")
        } else {
            let end = tag_end(bytes, at);
            if bytes.get(end.wrapping_sub(2)) != Some(&b'/') {
                depth += 1;
                if depth > MAX_DEPTH {
                    return Err(too_deep());
                }
            }
            end
        };
    }
    Ok(())
}

/// Where a start tag ends, just past its `>`, skipping quoted attribute values.
fn tag_end(bytes: &[u8], from: usize) -> usize {
    let mut quote = None;
    for (i, &b) in bytes.iter().enumerate().skip(from) {
        match (quote, b) {
            (None, b'"' | b'\'') => quote = Some(b),
            (Some(q), _) if b == q => quote = None,
            (None, b'>') => return i + 1,
            _ => {}
        }
    }
    bytes.len()
}

/// Where a `<!DOCTYPE …>` ends. Its internal subset may declare entities;
/// one whose value holds a `<` would expand into elements, and is refused.
fn doctype(text: &str, from: usize) -> Result<usize, Error> {
    let bytes = text.as_bytes();
    let mut quote: Option<(u8, bool)> = None;
    let mut i = from + 2;
    while i < bytes.len() {
        let b = bytes[i];
        match quote {
            Some((q, markup)) => {
                if b == q {
                    if markup {
                        return Err(Error::InputTooComplex("a DTD entity that expands into markup".into()));
                    }
                    quote = None;
                } else if b == b'<' {
                    quote = Some((q, true));
                }
            }
            None if text[i..].starts_with("<!--") => {
                i = text[i..].find("-->").map_or(bytes.len(), |at| i + at + 3);
                continue;
            }
            None if b == b'"' || b == b'\'' => quote = Some((b, false)),
            // A `>` closes a declaration inside the subset; only one outside
            // brackets closes the doctype. Declarations hold no brackets.
            None if b == b'>' && !text[from..i].contains('[') => return Ok(i + 1),
            None if b == b']' => {
                let close = text[i..].find('>').map_or(bytes.len(), |at| i + at + 1);
                return Ok(close);
            }
            None => {}
        }
        i += 1;
    }
    Ok(bytes.len())
}

pub fn check(doc: &Document) -> Result<(), Error> {
    let ids: Ids = doc.descendants().filter_map(|n| Some((n.attribute("id")?, n))).collect();
    let sheet = style_sheet(doc);
    // Only the rules that name something can add a reference.
    let rules: Vec<(&simplecss::Selector, Vec<&str>)> = sheet
        .rules
        .iter()
        .map(|rule| (&rule.selector, rule.declarations.iter().flat_map(|d| url_ids(d.value)).collect::<Vec<_>>()))
        .filter(|(_, named)| !named.is_empty())
        .collect();
    let refs = Refs { ids, rules };
    let mut state = vec![State::Unvisited; doc.descendants().count()];
    let index = |node: Node| node.id().get_usize();
    let mut stack = vec![(doc.root_element(), false)];
    while let Some((node, leaving)) = stack.pop() {
        if !leaving {
            if !matches!(state[index(node)], State::Unvisited) {
                continue;
            }
            state[index(node)] = State::InProgress;
            stack.push((node, true));
            stack.extend(edges(node, &refs).into_iter().map(|e| (e.to, false)));
            continue;
        }
        // Everything pushed above this node is done by now, except a target
        // that leads back to it: usvg drops such a loop, so it counts nothing.
        let (mut depth, mut nodes) = (0usize, 1usize);
        for edge in edges(node, &refs) {
            if let State::Done { depth: d, nodes: n } = state[index(edge.to)] {
                depth = depth.max(d);
                if edge.copied {
                    nodes = nodes.saturating_add(n);
                }
            }
        }
        let depth = depth + 1;
        if depth > MAX_DEPTH {
            return Err(Error::InputTooComplex(format!("nested over {MAX_DEPTH} levels deep")));
        }
        if nodes > MAX_NODES {
            return Err(Error::InputTooComplex(format!("over {MAX_NODES} elements once expanded")));
        }
        state[index(node)] = State::Done { depth, nodes };
    }
    Ok(())
}

type Ids<'a, 'input> = std::collections::HashMap<&'a str, Node<'a, 'input>>;

/// What an element's references are looked up in.
struct Refs<'a, 'input, 's> {
    ids: Ids<'a, 'input>,
    /// Style-sheet rules with the ids their declarations name.
    rules: Vec<(&'s simplecss::Selector<'s>, Vec<&'s str>)>,
}

/// The `<style>` sheets, read as usvg reads them.
fn style_sheet<'a>(doc: &'a Document) -> simplecss::StyleSheet<'a> {
    let mut sheet = simplecss::StyleSheet::new();
    for node in doc.descendants().filter(|n| n.has_tag_name("style")) {
        if matches!(node.attribute("type"), None | Some("text/css"))
            && let Some(text) = node.text()
        {
            sheet.parse_more(text);
        }
    }
    sheet
}

/// An element as simplecss matches it, the way usvg wraps one.
struct Css<'a, 'input>(Node<'a, 'input>);

impl simplecss::Element for Css<'_, '_> {
    fn parent_element(&self) -> Option<Self> {
        self.0.parent_element().map(Css)
    }

    fn prev_sibling_element(&self) -> Option<Self> {
        self.0.prev_sibling_element().map(Css)
    }

    fn has_local_name(&self, local_name: &str) -> bool {
        self.0.tag_name().name() == local_name
    }

    fn attribute_matches(&self, local_name: &str, operator: simplecss::AttributeOperator) -> bool {
        self.0.attribute(local_name).is_some_and(|value| operator.matches(value))
    }

    fn pseudo_class_matches(&self, class: simplecss::PseudoClass) -> bool {
        matches!(class, simplecss::PseudoClass::FirstChild) && self.prev_sibling_element().is_none()
    }
}

fn edges<'a, 'input>(node: Node<'a, 'input>, refs: &Refs<'a, 'input, '_>) -> Vec<Edge<'a, 'input>> {
    let ids = &refs.ids;
    let mut out: Vec<Edge> = node.children().filter(Node::is_element).map(|to| Edge { to, copied: true }).collect();
    let is_use = node.tag_name().name() == "use";
    for attribute in node.attributes() {
        let value = attribute.value();
        let is_href = attribute.name() == "href" && matches!(attribute.namespace(), None | Some(XLINK));
        if is_href && let Some(to) = value.trim().strip_prefix('#').and_then(|id| ids.get(id)) {
            out.push(Edge { to: *to, copied: is_use });
        }
        out.extend(url_ids(value).filter_map(|id| ids.get(id)).map(|to| Edge { to: *to, copied: false }));
    }
    for (selector, named) in &refs.rules {
        if selector.matches(&Css(node)) {
            out.extend(named.iter().filter_map(|id| ids.get(id)).map(|to| Edge { to: *to, copied: false }));
        }
    }
    out
}

/// The ids named by `url(#id)` in an attribute's value, `style` included.
fn url_ids(value: &str) -> impl Iterator<Item = &str> {
    value.split("url(").skip(1).filter_map(|rest| {
        let inner = rest.split(')').next()?.trim().trim_matches(|c| c == '"' || c == '\'').trim();
        inner.strip_prefix('#')
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn check_str(svg: &str) -> Result<(), Error> {
        check(&Document::parse(svg).unwrap())
    }

    fn nested(levels: usize) -> String {
        format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg">{}<rect width="1" height="1"/>{}</svg>"#,
            "<g>".repeat(levels),
            "</g>".repeat(levels)
        )
    }

    #[test]
    fn raw_nesting_is_measured_before_parsing() {
        assert!(nesting(&nested(MAX_DEPTH - 1)).is_ok());
        assert!(matches!(nesting(&nested(MAX_DEPTH)), Err(Error::InputTooComplex(_))));
        assert!(matches!(nesting(&nested(100_000)), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn what_is_not_an_element_does_not_nest() {
        let svg = format!(
            r#"<?xml version="1.0"?><!-- <g> --><svg xmlns="http://www.w3.org/2000/svg">{}<![CDATA[<g><g>]]><rect title="a > b" width="1"/><g/></svg>"#,
            "<g>a<?pi <g>?></g>".repeat(1_000)
        );
        assert!(nesting(&svg).is_ok());
    }

    #[test]
    fn illustrator_style_entities_are_accepted() {
        let svg = r#"<?xml version="1.0"?>
            <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd" [
                <!-- don't mind this -->
                <!ENTITY ns_svg "http://www.w3.org/2000/svg">
                <!ENTITY ns_xlink 'http://www.w3.org/1999/xlink'>
            ]>
            <svg xmlns="&ns_svg;" xmlns:xlink="&ns_xlink;"><g><rect width="1" height="1"/></g></svg>"#;
        assert!(nesting(svg).is_ok());
        let options = usvg::roxmltree::ParsingOptions { allow_dtd: true, ..Default::default() };
        assert!(check(&Document::parse_with_options(svg, options).unwrap()).is_ok());
    }

    #[test]
    fn an_entity_that_expands_into_elements_is_refused() {
        let svg =
            r#"<!DOCTYPE svg [<!ENTITY deep "<g><g></g></g>">]><svg xmlns="http://www.w3.org/2000/svg">&deep;</svg>"#;
        assert!(matches!(nesting(svg), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn nesting_is_limited() {
        // The svg and the rect are two of the levels.
        assert!(check_str(&nested(MAX_DEPTH - 2)).is_ok());
        assert!(matches!(check_str(&nested(MAX_DEPTH - 1)), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn a_chain_of_references_counts_as_nesting() {
        let mut svg = String::from(r#"<svg xmlns="http://www.w3.org/2000/svg"><defs>"#);
        svg += r#"<clipPath id="c0"><rect width="1" height="1"/></clipPath>"#;
        for i in 1..MAX_DEPTH {
            svg += &format!(
                r##"<clipPath id="c{i}"><rect width="1" height="1" style="clip-path: url('#c{p}')"/></clipPath>"##,
                p = i - 1
            );
        }
        svg += &format!(r##"</defs><rect width="1" height="1" clip-path="url(#c{})"/></svg>"##, MAX_DEPTH - 1);
        assert!(matches!(check_str(&svg), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn a_chain_of_references_in_a_style_sheet_counts_as_nesting() {
        let mut style = String::new();
        let mut defs = String::from(r#"<clipPath id="c0"><rect width="1" height="1"/></clipPath>"#);
        for i in 1..MAX_DEPTH {
            style += &format!(".k{i} {{ clip-path: url(#c{p}) }}", p = i - 1);
            defs += &format!(r#"<clipPath id="c{i}" class="k{i}"><rect width="1" height="1"/></clipPath>"#);
        }
        style += &format!("#top {{ clip-path: url(#c{}) }}", MAX_DEPTH - 1);
        let svg = format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg"><style>{style}</style><defs>{defs}</defs><rect id="top" width="1" height="1"/></svg>"#
        );
        assert!(matches!(check_str(&svg), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn gradients_named_from_a_style_sheet_are_fine() {
        // As Illustrator writes them: one class per gradient.
        let mut svg = String::from(r#"<svg xmlns="http://www.w3.org/2000/svg"><style>"#);
        for i in 0..200 {
            svg += &format!(".st{i}{{fill:url(#SVGID_{i}_);}}");
        }
        svg += "</style>";
        for i in 0..200 {
            svg += &format!(
                r#"<linearGradient id="SVGID_{i}_"><stop offset="0"/><stop offset="1"/></linearGradient><rect class="st{i}" width="1" height="1"/>"#
            );
        }
        svg += "</svg>";
        assert!(check_str(&svg).is_ok());
    }

    #[test]
    fn uses_of_uses_are_counted_as_expanded() {
        let mut svg = String::from(
            r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><defs><rect id="a0" width="1" height="1"/>"#,
        );
        for i in 1..20 {
            svg += &format!(r##"<g id="a{i}"><use xlink:href="#a{p}"/><use href="#a{p}"/></g>"##, p = i - 1);
        }
        svg += r##"</defs><use href="#a19"/></svg>"##;
        assert!(matches!(check_str(&svg), Err(Error::InputTooComplex(_))));
    }

    #[test]
    fn a_shared_gradient_is_not_counted_per_use() {
        let mut svg = String::from(r#"<svg xmlns="http://www.w3.org/2000/svg"><linearGradient id="g">"#);
        svg += &r#"<stop offset="0"/>"#.repeat(200);
        svg += "</linearGradient>";
        svg += &r#"<rect width="1" height="1" fill="url(#g)"/>"#.repeat(1_000);
        svg += "</svg>";
        assert!(check_str(&svg).is_ok());
    }

    #[test]
    fn a_use_that_loops_back_is_not_an_error() {
        let svg = r##"<svg xmlns="http://www.w3.org/2000/svg"><g id="g"><use href="#g"/></g></svg>"##;
        assert!(check_str(svg).is_ok());
    }
}
