//! The reverse's engraving: logos and texts cut into the plate.
//!
//! A hollow with upright walls hardly shows: seen head-on, its floor faces the
//! same way as the metal round it and shines the same. So the walls lean, to
//! catch the light as the badge turns, and the floor is polished where the
//! reverse is satin.

use std::collections::HashMap;
use std::sync::OnceLock;

use kurbo::{Affine, BezPath, Point, Vec2};

use crate::geom::boolean::{self, Rule};
use crate::geom::islands;
use crate::geom::path::{self, Contours};
use crate::model::{Arrangement, Mark, Reverse, ReversePart, Scale};
use crate::svg::read;
use crate::{CancelToken, Error};

use super::consts::SPECKS;

/// How deep the engraving goes. The enamel's sides reach down to 0.0065 over
/// the reverse, and a floor any nearer would let them through.
pub const DEPTH: f32 = 0.005;
/// How far its walls lean in from top to floor, at most.
const BEVEL: f64 = 0.0028;
/// The most of a stroke's width one wall takes, so that a thin stroke keeps
/// some floor to shine.
const BEVEL_SHARE: f64 = 0.22;
/// How far the engraving keeps from the plate's edge.
const MARGIN: f64 = 0.03;

// The layout, in capitals' heights. Each part is to the next as the golden
// ratio: the text's width to the logo's size, the gap to a capital, the logo's
// height beside a line to that gap.
const GOLDEN: f64 = 1.618;
/// A logo's size, the side of the square as large as its bounds, so that a
/// wide one, a tall one and a round one look as large: a date's width over
/// `GOLDEN`, and a wider text's own.
const LOGO: f64 = 8.4 / GOLDEN;
/// The widest a logo is made for that, unless the text is wider, and the
/// tallest against its size.
const WIDEST: f64 = 9.6;
const TALLER: f64 = 1.25;
const LOGO_GAP: f64 = GOLDEN;
/// How much larger the logo and the text have to come out side by side for
/// that to be how they are set.
const MUCH_LARGER: f64 = 1.4;
/// Beside the text, the logo is this large, and a line more for each after
/// the first.
const BESIDE: f64 = GOLDEN * GOLDEN;
const BESIDE_GAP: f64 = 1.0;
/// Between one text and the next under it.
const LINES_GAP: f64 = 1.0;
const LINE: f64 = 1.75;
const TRACKING: f64 = 0.07;
const SPACE: f64 = 0.4;

/// The most of the plate the engraving takes, across and down, and the
/// tallest its capitals stand, in badge units, before either is scaled: a
/// short word would otherwise fill the reverse.
const LARGEST: f64 = 1.0 / GOLDEN;
const TALLEST: f64 = 0.06;
/// The most parts taken, and the most characters in them: more would be too
/// small to read.
pub const MAX_PARTS: usize = 8;
pub const MAX_TEXT: usize = 100;

/// The most opaque a logo's shape may be and still be taken for clear.
const CLEAR: f32 = 0.02;
/// The most outlines a logo may have, and the most points in them: each point
/// is some six triangles of the badge.
const MAX_PIECES: usize = 5_000;
const MAX_POINTS: usize = 40_000;
/// The least of its square a logo may cover, and its largest piece: a hairline
/// or a dust of dots would be lost, and still take up its room.
const THINNEST: f64 = 1e-3;
const SMALLEST: f64 = 1e-5;

/// A region cut into the reverse, and how far its walls lean in.
#[derive(Clone, Debug)]
pub struct Hollow {
    pub rings: Contours,
    pub bevel: f64,
}

/// What is cut into the plate of `plate`: nothing if there is nothing to cut
/// or no room for it.
pub fn engraving(plate: &Contours, reverse: &Reverse, cancel: &CancelToken) -> Result<Vec<Hollow>, Error> {
    let items = read_parts(&reverse.parts, cancel)?;
    // Seen from behind, the plate's left is its right.
    let mirror = Affine::scale_non_uniform(-1.0, 1.0);
    let room = boolean::inset(plate, MARGIN);
    // Seen a little smaller than it is, for what a cell cannot tell.
    let cell = path::bounds(&room).map_or(0.0, |b| b.width().max(b.height())) / GRID as f64;
    let Some(room_seen) = Room::new(&place(&boolean::inset(&room, cell / 2.0), mirror)) else { return Ok(Vec::new()) };
    let fitted = |across: bool, scaled: bool, most: Option<f64>| {
        let block = lay_out(&items, across, scaled);
        let size = path::bounds(&block.iter().flat_map(Part::bounds).collect())?;
        let (center, scale) = room_seen.place_for(size.width(), size.height(), most)?;
        Some((block, size, center, scale))
    };
    let across = items.len() > 1
        && match reverse.arrangement {
            Arrangement::Horizontal => true,
            Arrangement::Vertical => false,
            // One under another, unless the badge is so wide and low that side
            // by side they are much larger: told at their own sizes, so that
            // asking for another does not turn one into the other.
            Arrangement::Automatic => {
                let largest = |across: bool| fitted(across, false, None).map_or(0.0, |(_, _, _, scale)| scale);
                largest(true) > largest(false) * MUCH_LARGER
            }
        };
    // Each is as many times the size it would be on this badge, so what one is
    // asked to be does not move the others, unless there is no room for all.
    let usual = fitted(across, false, None);
    let chosen = if reverse.parts.iter().all(|part| part.scale == Scale::default()) {
        usual
    } else {
        usual.and_then(|(_, _, _, scale)| fitted(across, true, Some(scale)))
    };
    let Some((block, size, center, scale)) = chosen else { return Ok(Vec::new()) };
    let placement = mirror
        * Affine::translate(center.to_vec2())
        * Affine::scale(scale)
        * Affine::translate(-size.center().to_vec2());
    let mut shape: Contours = Vec::new();
    for part in &block {
        shape.extend(part.placed(placement));
    }
    cancel.check()?;
    // The room is measured on a grid; this holds the engraving to it whatever
    // the grid missed.
    let shape = boolean::intersection(&boolean::simplify(&shape, Rule::NonZero), &room, Rule::NonZero);
    cancel.check()?;
    Ok(islands::split(&shape, SPECKS)
        .into_iter()
        .map(|island| {
            let rings = island.rings();
            let bevel = BEVEL.min(BEVEL_SHARE * mean_width(&rings));
            Hollow { rings, bevel }
        })
        .collect())
}

/// A part of the reverse, read, and how many times its usual size it is.
struct Item {
    what: What,
    scale: f64,
}

enum What {
    Logo(Contours, kurbo::Rect),
    Text(Text),
}

/// The parts that hold something.
fn read_parts(parts: &[ReversePart], cancel: &CancelToken) -> Result<Vec<Item>, Error> {
    if parts.len() > MAX_PARTS {
        return Err(Error::InputTooComplex(format!("the reverse has more than {MAX_PARTS} parts")));
    }
    // The texts first: they are quick to refuse.
    let mut left = MAX_TEXT;
    for part in parts {
        if let Mark::Text(text) = &part.mark {
            left = left.checked_sub(text.chars().count()).ok_or_else(|| {
                Error::InputTooComplex(format!("the reverse's text is longer than {MAX_TEXT} characters"))
            })?;
        }
    }
    let texts = parts.iter().filter_map(|part| match &part.mark {
        Mark::Text(text) => Some(Text::set(text)),
        Mark::Logo(_) => None,
    });
    let mut texts = texts.collect::<Result<Vec<Text>, Error>>()?.into_iter();
    let mut items = Vec::new();
    let mut points = 0;
    for part in parts {
        let what = match &part.mark {
            Mark::Text(_) => texts.next().filter(|text| !text.letters.is_empty()).map(What::Text),
            Mark::Logo(svg) if svg.is_empty() => None,
            Mark::Logo(svg) => {
                let rings = logo(svg, cancel)?;
                points += rings.iter().map(Vec::len).sum::<usize>();
                if points > MAX_POINTS {
                    let reason = format!("the reverse's logos have more than {MAX_POINTS} points");
                    return Err(Error::InputTooComplex(reason));
                }
                path::bounds(&rings).map(|bounds| What::Logo(rings, bounds))
            }
        };
        items.extend(what.map(|what| Item { what, scale: part.scale.get() }));
        cancel.check()?;
    }
    Ok(items)
}

/// One thing the engraving is made of: in capitals' heights, y up.
enum Part {
    /// Flattened already, as the document was read.
    Logo(Contours),
    /// A letter, still curves, to be flattened at the size it is cut.
    Letter(BezPath),
}

impl Part {
    /// Its bounds' corners, as a ring.
    fn bounds(&self) -> Option<Vec<Point>> {
        let b = match self {
            Part::Logo(rings) => path::bounds(rings)?,
            Part::Letter(path) => kurbo::Shape::bounding_box(path),
        };
        Some(vec![Point::new(b.x0, b.y0), Point::new(b.x1, b.y0), Point::new(b.x1, b.y1), Point::new(b.x0, b.y1)])
    }

    fn placed(&self, placement: Affine) -> Contours {
        match self {
            Part::Logo(rings) => place(rings, placement),
            Part::Letter(path) => {
                boolean::simplify(&path::contours(&(placement * path.clone()), path::TOLERANCE), Rule::NonZero)
            }
        }
    }
}

/// `rings` moved, and wound as `simplify` leaves them, which a mirror would
/// turn about.
fn place(rings: &Contours, placement: Affine) -> Contours {
    let placed = rings.iter().map(|ring| ring.iter().map(|p| placement * *p).collect()).collect();
    boolean::simplify(&placed, Rule::NonZero)
}

/// Everything a logo paints, as one region: its colours do not matter, and
/// what it leaves clear stays standing.
fn logo(svg: &[u8], cancel: &CancelToken) -> Result<Contours, Error> {
    let of_the_logo = |reason: String| format!("the reverse's logo: {reason}");
    let document = read::read(svg, cancel).map_err(|e| match e {
        Error::InvalidSvg(reason) => Error::InvalidSvg(of_the_logo(reason)),
        Error::InputTooComplex(reason) => Error::InputTooComplex(of_the_logo(reason)),
        other => other,
    })?;
    let painted: Contours = document
        .elements
        .iter()
        // A design tool leaves clear rectangles round what it exports.
        .filter(|element| element.color.is_some_and(|color| color.a > CLEAR))
        .flat_map(|element| element.rings.iter().cloned())
        .collect();
    // Each element's rings are wound alike, outers one way and holes the
    // other, so one pass unites them and no hole cuts into a neighbour.
    let united = boolean::simplify(&painted, Rule::NonZero);
    if united.len() > MAX_PIECES {
        return Err(Error::InputTooComplex(of_the_logo(format!("more than {MAX_PIECES} pieces"))));
    }
    if united.iter().map(Vec::len).sum::<usize>() > MAX_POINTS {
        return Err(Error::InputTooComplex(of_the_logo(format!("more than {MAX_POINTS} points"))));
    }
    let covers = |rings: &Contours| path::signed_area(&path::from_contours(rings)).abs();
    let area = covers(&united);
    let largest = united.iter().map(|ring| covers(&vec![ring.clone()])).fold(0.0, f64::max);
    let square = path::bounds(&united).map_or(0.0, |b| b.width().max(b.height()).powi(2));
    if area > THINNEST * square && largest > SMALLEST * square {
        Ok(united)
    } else {
        Err(Error::InvalidSvg(of_the_logo("it draws nothing that can be engraved".into())))
    }
}

/// Lines of letters, in capitals' heights: the first baseline at 0, each line
/// centred on 0.
struct Text {
    letters: Vec<BezPath>,
    width: f64,
    /// How far the last baseline is under the first.
    drop: f64,
}

impl Text {
    fn set(text: &str) -> Result<Text, Error> {
        let glyphs = glyphs();
        let mut unknown: Vec<char> = Vec::new();
        let mut set = Text { letters: Vec::new(), width: 0.0, drop: 0.0 };
        for (row, line) in text.trim().lines().enumerate() {
            let mut letters: Vec<(f64, &BezPath)> = Vec::new();
            let mut pen = 0.0;
            for c in line.trim().chars() {
                // A date written by the system can hold a space of any kind.
                if c.is_whitespace() {
                    pen += SPACE;
                } else if let Some((advance, path)) = glyphs.get(&c) {
                    letters.push((pen, path));
                    pen += advance + TRACKING;
                } else if !unknown.contains(&c) {
                    unknown.push(c);
                }
            }
            let width = (pen - TRACKING).max(0.0);
            let down = -(row as f64) * LINE;
            set.letters.extend(
                letters.into_iter().map(|(at, path)| Affine::translate((at - width / 2.0, down)) * path.clone()),
            );
            set.width = set.width.max(width);
            set.drop = -down;
        }
        if !unknown.is_empty() {
            let unknown: String = unknown.into_iter().collect();
            return Err(Error::UnsupportedText(unknown));
        }
        Ok(set)
    }
}

/// Each character's advance and outline, in capitals' heights.
fn glyphs() -> &'static HashMap<char, (f64, BezPath)> {
    static GLYPHS: OnceLock<HashMap<char, (f64, BezPath)>> = OnceLock::new();
    GLYPHS.get_or_init(|| {
        include_str!("reverse-glyphs.txt")
            .lines()
            .filter_map(|line| {
                let mut fields = line.splitn(3, ' ');
                let code = u32::from_str_radix(fields.next()?, 16).ok()?;
                let advance: f64 = fields.next()?.parse().ok()?;
                let outline = BezPath::from_svg(fields.next()?).ok()?;
                Some((char::from_u32(code)?, (advance / 1000.0, Affine::scale(0.001) * outline)))
            })
            .collect()
    })
}

/// The parts in their order, one under another and centred on x = 0; or,
/// `across`, from left to right and centred on y = 0. At their usual sizes, or
/// `scaled` as they are asked to be.
fn lay_out(items: &[Item], across: bool, scaled: bool) -> Vec<Part> {
    let texts = || items.iter().filter_map(|item| if let What::Text(text) = &item.what { Some(text) } else { None });
    let logos = items.len() - texts().count();
    let widest_text = texts().map(|text| text.width).fold(0.0, f64::max);
    let drop = texts().map(|text| text.drop).fold(0.0, f64::max);
    // A logo's size, and the widest it is made for that.
    let (size, widest) = if across {
        (BESIDE + drop, WIDEST)
    } else {
        // Stacked, several cover no more together than one would.
        (LOGO.max(widest_text / GOLDEN) / (logos.max(1) as f64).sqrt(), WIDEST.max(widest_text))
    };
    let mut parts: Vec<Part> = Vec::new();
    // Where the next goes: down, or to the right.
    let mut at = 0.0;
    let mut before: Option<&Item> = None;
    for item in items {
        let times = |item: &Item| if scaled { item.scale } else { 1.0 };
        let scale = times(item);
        if let Some(before) = before {
            let (one, other) = (matches!(before.what, What::Text(_)), matches!(item.what, What::Text(_)));
            let gap = match (across, one && other) {
                (false, true) => LINES_GAP,
                (true, false) => BESIDE_GAP,
                _ => LOGO_GAP,
            };
            // A letter's tail hangs into the gap, and is as much larger.
            let larger = [(one, times(before)), (other, scale)];
            at += larger.into_iter().filter(|(text, _)| *text).map(|(_, scale)| scale).fold(1.0, f64::max) * gap;
        }
        before = Some(item);
        match &item.what {
            What::Logo(rings, b) => {
                let scale = scale
                    * (size / (b.width() * b.height()).sqrt()).min(widest / b.width()).min(TALLER * size / b.height());
                let (width, height) = (b.width() * scale, b.height() * scale);
                let middle = if across { Vec2::new(at + width / 2.0, 0.0) } else { Vec2::new(0.0, -at - height / 2.0) };
                at += if across { width } else { height };
                // A document's y runs down.
                let placement = Affine::translate(middle)
                    * Affine::scale_non_uniform(scale, -scale)
                    * Affine::translate(-b.center().to_vec2());
                parts.push(Part::Logo(place(rings, placement)));
            }
            What::Text(text) => {
                let (width, height) = (text.width * scale, (1.0 + text.drop) * scale);
                // Its first baseline is a capital's height under its top.
                let first = if across {
                    Vec2::new(at + width / 2.0, height / 2.0 - scale)
                } else {
                    Vec2::new(0.0, -at - scale)
                };
                at += if across { width } else { height };
                let placement = Affine::translate(first) * Affine::scale(scale);
                parts.extend(text.letters.iter().map(|letter| Part::Letter(placement * letter.clone())));
            }
        }
    }
    parts
}

/// Cells along the longer side of the grid room is looked for on.
const GRID: usize = 160;
/// Of the places that have nearly this much of the most room, the one nearest
/// the middle is taken.
const NEARLY: f64 = 0.97;
/// How much of the room it is given a block takes, where that is less than it
/// might: some air round it.
const AIR: f64 = 0.92;

/// The plate as cells, each solid or not.
struct Room {
    frame: kurbo::Rect,
    cell: f64,
    columns: usize,
    rows: usize,
    /// How many solid cells lie before each corner, so that a rectangle's are
    /// counted from four of them.
    before: Vec<u32>,
}

impl Room {
    fn new(rings: &Contours) -> Option<Room> {
        let frame = path::bounds(rings)?;
        let cell = frame.width().max(frame.height()) / GRID as f64;
        if cell <= 0.0 {
            return None;
        }
        let (columns, rows) = ((frame.width() / cell).ceil() as usize, (frame.height() / cell).ceil() as usize);
        let mut before = vec![0u32; (columns + 1) * (rows + 1)];
        for row in 0..rows {
            let crossings = crossings(rings, frame.y0 + (row as f64 + 0.5) * cell);
            let mut along = 0;
            for column in 0..columns {
                let x = frame.x0 + (column as f64 + 0.5) * cell;
                along += u32::from(crossings.iter().filter(|c| **c < x).count() % 2 == 1);
                before[(row + 1) * (columns + 1) + column + 1] = before[row * (columns + 1) + column + 1] + along;
            }
        }
        Some(Room { frame, cell, columns, rows, before })
    }

    /// Whether a rectangle `width` by `height` round `p` touches only solid
    /// cells.
    fn fits(&self, p: Point, width: f64, height: f64) -> bool {
        let f = &self.frame;
        let (x0, x1) = (p.x - width / 2.0, p.x + width / 2.0);
        let (y0, y1) = (p.y - height / 2.0, p.y + height / 2.0);
        if x0 < f.x0 || y0 < f.y0 || x1 > f.x1 || y1 > f.y1 {
            return false;
        }
        // Every cell the rectangle touches.
        let first = |v: f64| (v / self.cell).floor() as usize;
        let last = |v: f64| (v / self.cell).ceil() as usize;
        let (c0, c1) = (first(x0 - f.x0), last(x1 - f.x0).min(self.columns));
        let (r0, r1) = (first(y0 - f.y0), last(y1 - f.y0).min(self.rows));
        let at = |r: usize, c: usize| self.before[r * (self.columns + 1) + c];
        (at(r1, c1) + at(r0, c0) - at(r0, c1) - at(r1, c0)) as usize == (c1 - c0) * (r1 - r0)
    }

    /// Where a block `width` by `height` goes, and how much it is scaled: in
    /// the middle if it can be its full size there, `most` where that is given,
    /// and otherwise where there is most room.
    fn place_for(&self, width: f64, height: f64, most: Option<f64>) -> Option<(Point, f64)> {
        if !(width > 0.0 && height > 0.0) {
            return None;
        }
        let frame = &self.frame;
        let full = most.unwrap_or_else(|| {
            (LARGEST * frame.width() / width).min(LARGEST * frame.height() / height).min(TALLEST)
        });
        let middle = frame.center();
        if self.fits(middle, width * full, height * full) {
            return Some((middle, full));
        }
        let most = (frame.width() / width).min(frame.height() / height);
        // How large it could be round `p`, by halves.
        let room = |p: Point| -> f64 {
            let (mut low, mut high) = (0.0, most);
            for _ in 0..12 {
                let half = (low + high) / 2.0;
                if self.fits(p, width * half, height * half) { low = half } else { high = half }
            }
            low
        };
        let mut places: Vec<(Point, f64)> = vec![(middle, room(middle))];
        for row in 0..self.rows {
            for column in 0..self.columns {
                let across = (column as f64 + 0.5) * self.cell;
                let p = Point::new(frame.x0 + across, frame.y0 + (row as f64 + 0.5) * self.cell);
                places.push((p, room(p)));
            }
        }
        let best = places.iter().map(|(_, scale)| *scale).fold(0.0, f64::max);
        places
            .into_iter()
            .filter(|(_, scale)| *scale > 0.0 && *scale >= best * NEARLY)
            .min_by(|(a, _), (b, _)| (*a - middle).hypot2().total_cmp(&(*b - middle).hypot2()))
            .map(|(p, scale)| (p, full.min(scale * AIR)))
    }
}

/// Where `rings` cross the level `y`. A ring's inside lies between an odd one
/// and the next.
fn crossings(rings: &Contours, y: f64) -> Vec<f64> {
    rings
        .iter()
        .flat_map(|ring| ring.iter().zip(ring.iter().cycle().skip(1)))
        .filter(|(a, b)| (a.y > y) != (b.y > y))
        .map(|(a, b)| a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
        .collect()
}

/// A stroke's width, near enough: the area over half the outline's length.
fn mean_width(rings: &Contours) -> f64 {
    let area = path::signed_area(&path::from_contours(rings)).abs();
    let length: f64 = rings
        .iter()
        .flat_map(|ring| ring.iter().zip(ring.iter().cycle().skip(1)))
        .map(|(a, b)| crate::math::distance(*a, *b))
        .sum();
    if length > 0.0 { 2.0 * area / length } else { 0.0 }
}

#[cfg(test)]
mod tests {
    use super::*;
    use kurbo::Rect;

    fn disc(radius: f64) -> Contours {
        let path = kurbo::Shape::to_path(&kurbo::Circle::new((0.0, 0.0), radius), 1e-6);
        boolean::simplify(&path::contours(&path, path::TOLERANCE), Rule::NonZero)
    }

    /// A logo and then a text; an empty one is none.
    fn both(logo: &str, text: &str) -> Reverse {
        of(vec![ReversePart::logo(logo.as_bytes()), ReversePart::text(text)])
    }

    fn of(parts: Vec<ReversePart>) -> Reverse {
        Reverse { parts, ..Reverse::default() }
    }

    fn cut(plate: &Contours, logo: &str, text: &str) -> Vec<Hollow> {
        let reverse = both(logo, text);
        engraving(plate, &reverse, &CancelToken::new()).expect("an engraving")
    }

    fn bounds(hollows: &[Hollow]) -> Rect {
        path::bounds(&hollows.iter().flat_map(|h| h.rings.iter().cloned()).collect()).expect("something cut")
    }

    /// A bar on the left of the document, taller than it is wide.
    const LOGO: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 90 60">
        <path d="M10 10H20V50H10Z M20 40H60V50H20Z" fill="#fff"/>
    </svg>"##;

    #[test]
    fn every_character_promised_has_an_outline() {
        let promised = (0x21u8..0x7f).map(char::from).chain("年月日".chars());
        for c in promised {
            let (advance, path) = glyphs().get(&c).unwrap_or_else(|| panic!("no outline for {c}"));
            assert!(*advance > 0.0 && !path.is_empty(), "{c}");
        }
        assert_eq!(glyphs().len(), 97);
    }

    #[test]
    fn a_date_is_cut_a_hollow_a_digit_inside_the_plate() {
        let hollows = cut(&disc(0.45), "", "2026.12.29");
        assert_eq!(hollows.len(), 10);
        let b = bounds(&hollows);
        assert!(b.center().to_vec2().hypot2() < 0.01 * 0.01, "{b:?}");
        assert!(b.width() > 0.3 && b.width() < 0.6, "{b:?}");
        assert!(hollows.iter().all(|h| h.bevel > 0.0 && h.bevel <= BEVEL));
    }

    #[test]
    fn it_reads_from_behind() {
        // The logo's upright bar is on its left, which from behind is the
        // side x grows towards; its foot is down.
        let hollows = cut(&disc(0.45), LOGO, "");
        let b = bounds(&hollows);
        let has = |x: f64, y: f64| hollows.iter().any(|h| path::inside(Point::new(x, y), &h.rings, false));
        assert!(has(b.x1 - 0.02, b.y1 - 0.02), "the bar's top is seen on the left");
        assert!(!has(b.x0 + 0.02, b.y1 - 0.02));
        assert!(has(b.x0 + 0.02, b.y0 + 0.02), "the foot is at the bottom");
    }

    #[test]
    fn the_logo_stands_over_the_text() {
        let text = bounds(&cut(&disc(0.45), "", "-"));
        assert!(text.height() < 0.05);
        let both = cut(&disc(0.45), LOGO, "0123");
        let logo = both.iter().map(|h| path::bounds(&h.rings).unwrap()).max_by(|a, b| a.area().total_cmp(&b.area())).unwrap();
        let rest = both.iter().map(|h| path::bounds(&h.rings).unwrap()).filter(|b| b.y1 < logo.y0).count();
        assert_eq!(rest, 4, "each digit is under the logo");
    }

    /// What `cut` leaves, asked for its own way: the logo's bounds, then the
    /// text's, on a disc.
    fn set(logo: &str, ask: impl Fn(&mut Reverse)) -> (Rect, Rect) {
        let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200">{logo}</svg>"##);
        let mut reverse = both(&svg, "0123");
        ask(&mut reverse);
        let mut all = engraving(&disc(0.5), &reverse, &CancelToken::new()).expect("an engraving");
        let size = |h: &Hollow| path::bounds(&h.rings).unwrap().area();
        let at = (0..all.len()).max_by(|a, b| size(&all[*a]).total_cmp(&size(&all[*b]))).unwrap();
        let logo = all.remove(at);
        assert_eq!(all.len(), 4);
        (bounds(&[logo]), bounds(&all))
    }

    const SQUARE: &str = r##"<path d="M0 0H100V100H0Z"/>"##;

    #[test]
    fn logos_of_any_shape_are_as_large() {
        let area = |logo: &str| set(logo, |_| ()).0.area();
        let square = area(SQUARE);
        for shape in ["M0 0H150V60H0Z", "M0 0H70V100H0Z"] {
            let found = area(&format!(r##"<path d="{shape}"/>"##));
            assert!((found / square - 1.0).abs() < 0.01, "{shape}: {found} for {square}");
        }
    }

    #[test]
    fn each_is_scaled_alone() {
        let (logo, text) = set(SQUARE, |_| ());
        let near = |a: f64, b: f64| assert!((a / b - 1.0).abs() < 0.01, "{a} for {b}");
        let (larger, same) = set(SQUARE, |r| r.parts[0].scale = Scale::new(1.5));
        near(larger.width(), 1.5 * logo.width());
        near(same.width(), text.width());
        let (same, larger) = set(SQUARE, |r| r.parts[1].scale = Scale::new(1.5));
        near(same.width(), logo.width());
        near(larger.width(), 1.5 * text.width());
        // Past the room there is, only what they are to each other changes.
        let (large, small) = set(SQUARE, |r| r.parts[0].scale = Scale::new(8.0));
        near(large.width() / small.width(), 8.0 * logo.width() / text.width());
        assert!(large.width() < 0.8, "{large:?}");
    }

    /// Where it is the plate that keeps them small, too.
    #[test]
    fn each_is_scaled_alone_on_a_low_badge_and_with_a_long_text() {
        let strip = vec![vec![
            Point::new(-0.5, -0.09),
            Point::new(0.5, -0.09),
            Point::new(0.5, 0.09),
            Point::new(-0.5, 0.09),
        ]];
        let svg = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><path d="M0 0H9V9H0Z"/></svg>"##;
        let near = |a: f64, b: f64| assert!((a / b - 1.0).abs() < 0.02, "{a} for {b}");
        for (plate, text) in [(strip, "HHHH"), (disc(0.5), "HHHHHHHHHHHHHHHHHHHHHHHH")] {
            // The square's side, and a letter's height.
            let set = |logo: f32, letters: f32| {
                let mut reverse = both(svg, text);
                (reverse.parts[0].scale, reverse.parts[1].scale) = (Scale::new(logo), Scale::new(letters));
                let mut tall: Vec<f64> = engraving(&plate, &reverse, &CancelToken::new())
                    .unwrap()
                    .iter()
                    .map(|h| path::bounds(&h.rings).unwrap().height())
                    .collect();
                assert_eq!(tall.len(), text.len() + 1);
                tall.sort_by(f64::total_cmp);
                (tall[text.len()], tall[0])
            };
            let (logo, letter) = set(1.0, 1.0);
            for (a, b) in [(0.5, 1.0), (1.0, 0.5), (0.5, 0.5)] {
                let (found, found_letter) = set(a, b);
                near(found, logo * f64::from(a));
                near(found_letter, letter * f64::from(b));
            }
        }
    }

    #[test]
    fn a_scale_is_kept_to_what_makes_sense() {
        let kept = |times: f32| Scale::new(times).get();
        assert_eq!([kept(f32::NAN), kept(-2.0), kept(0.0), kept(f32::INFINITY)], [1.0, f64::from(0.1f32), f64::from(0.1f32), 10.0]);
        assert_eq!(Scale::default(), Scale::new(1.0));
    }

    #[test]
    fn the_logo_stands_where_it_is_asked_to() {
        let (logo, text) = set(SQUARE, |r| r.arrangement = Arrangement::Horizontal);
        assert!(text.x1 < logo.x0, "on the left as seen from behind");
        assert!((logo.center().y - text.center().y).abs() < 1e-3);
        let strip = vec![vec![
            Point::new(-0.5, -0.1),
            Point::new(0.5, -0.1),
            Point::new(0.5, 0.1),
            Point::new(-0.5, 0.1),
        ]];
        let reverse = Reverse { arrangement: Arrangement::Vertical, ..both(LOGO, "0123") };
        let hollows = engraving(&strip, &reverse, &CancelToken::new()).unwrap();
        let logo = hollows.iter().map(|h| path::bounds(&h.rings).unwrap()).max_by(|a, b| a.area().total_cmp(&b.area())).unwrap();
        assert_eq!(hollows.iter().filter(|h| path::bounds(&h.rings).unwrap().y1 < logo.y0).count(), 4);
    }

    #[test]
    fn on_a_low_wide_badge_the_logo_stands_beside_the_text() {
        let strip = vec![vec![
            Point::new(-0.5, -0.08),
            Point::new(0.5, -0.08),
            Point::new(0.5, 0.08),
            Point::new(-0.5, 0.08),
        ]];
        let hollows = cut(&strip, LOGO, "2026.12.29");
        let logo = hollows.iter().map(|h| path::bounds(&h.rings).unwrap()).max_by(|a, b| a.area().total_cmp(&b.area())).unwrap();
        // On the left as seen from behind.
        let left = hollows.iter().map(|h| path::bounds(&h.rings).unwrap()).filter(|b| b.x1 < logo.x0).count();
        assert_eq!(left, 10);
    }

    #[test]
    fn the_parts_are_set_in_their_order() {
        let square = || {
            let svg = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><path d="M0 0H9V9H0Z"/></svg>"##;
            ReversePart::logo(svg.as_bytes())
        };
        let text = || ReversePart::text("H");
        // Each kind down the badge, then from left to right as seen from
        // behind; a square is the wider, whatever its size.
        let order = |parts: Vec<ReversePart>, arrangement| {
            let hollows = engraving(&disc(0.5), &Reverse { parts, arrangement }, &CancelToken::new()).unwrap();
            let mut found: Vec<Rect> = hollows.iter().map(|h| path::bounds(&h.rings).unwrap()).collect();
            let along = |b: &Rect| if arrangement == Arrangement::Vertical { -b.center().y } else { -b.center().x };
            found.sort_by(|a, b| along(a).total_cmp(&along(b)));
            let apart = found.windows(2).all(|pair| pair[0].intersect(pair[1]).area() <= 0.0);
            assert!(apart, "{found:?}");
            found.iter().map(|b| if b.width() > 0.95 * b.height() { 'L' } else { 'T' }).collect::<String>()
        };
        for arrangement in [Arrangement::Vertical, Arrangement::Horizontal] {
            assert_eq!(order(vec![square(), text(), square()], arrangement), "LTL");
            assert_eq!(order(vec![text(), square(), text(), text()], arrangement), "TLTT");
        }
    }

    #[test]
    fn a_large_letters_tail_is_clear_of_what_is_under_it() {
        let large = ReversePart::text("j").scaled(Scale::new(10.0));
        for under in [ReversePart::text("-"), ReversePart::logo(LOGO.as_bytes())] {
            let hollows = cut_all(&of(vec![large.clone(), under]));
            let mut found: Vec<Rect> = hollows.iter().map(|h| path::bounds(&h.rings).unwrap()).collect();
            found.sort_by(|a, b| b.y1.total_cmp(&a.y1));
            let last = found.last().unwrap();
            assert!(found[..found.len() - 1].iter().all(|b| b.y0 > last.y1), "{found:?}");
        }
    }

    #[test]
    fn too_many_parts_or_characters_are_refused() {
        let refused = |parts: Vec<ReversePart>| {
            engraving(&disc(0.4), &of(parts), &CancelToken::new()).unwrap_err()
        };
        let parts = refused(vec![ReversePart::text("1"); MAX_PARTS + 1]);
        assert!(matches!(parts, Error::InputTooComplex(_)), "{parts:?}");
        let long = refused(vec![ReversePart::text("1".repeat(MAX_TEXT / 2 + 1)); 2]);
        assert!(matches!(long, Error::InputTooComplex(_)), "{long:?}");
    }

    fn cut_all(reverse: &Reverse) -> Vec<Hollow> {
        engraving(&disc(0.5), reverse, &CancelToken::new()).expect("an engraving")
    }

    #[test]
    fn it_goes_where_there_is_room() {
        // A disc on a thin stem: the middle of the whole is not the disc's.
        let mut pin = disc(0.25);
        pin.push(vec![Point::new(-0.02, -0.7), Point::new(0.02, -0.7), Point::new(0.02, 0.0), Point::new(-0.02, 0.0)]);
        let b = bounds(&cut(&boolean::simplify(&pin, Rule::NonZero), LOGO, "2026.12.29"));
        assert!(b.center().to_vec2().hypot2() < 0.03 * 0.03, "{b:?}");
    }

    #[test]
    fn it_keeps_clear_of_a_hole_and_of_the_edge() {
        let mut ring = disc(0.45);
        ring.extend(disc(0.2).into_iter().map(|r| r.into_iter().rev().collect::<Vec<_>>()));
        let ring = boolean::simplify(&ring, Rule::NonZero);
        let hollows = cut(&ring, "", "2026.12.29");
        assert_eq!(hollows.len(), 10);
        for p in hollows.iter().flat_map(|h| h.rings.iter().flatten()) {
            let r = crate::math::length(p.to_vec2());
            assert!((0.2 + MARGIN - 1e-3..0.45 - MARGIN + 1e-3).contains(&r), "{r}");
        }
    }

    /// On a narrow plate, where the room is looked for, a letter is as tall
    /// against its width as on a wide one.
    #[test]
    fn no_letter_is_cut_short() {
        let shape = |b: Rect| b.width() / b.height();
        let whole = shape(bounds(&cut(&disc(0.45), "", "HHH")));
        for arm in [0.075, 0.08, 0.085, 0.09, 0.1, 0.11, 0.15] {
            let corner = vec![vec![
                Point::new(-0.5, -0.5),
                Point::new(0.5, -0.5),
                Point::new(0.5, -0.5 + arm),
                Point::new(-0.5 + arm, -0.5 + arm),
                Point::new(-0.5 + arm, 0.5),
                Point::new(-0.5, 0.5),
            ]];
            let found = shape(bounds(&cut(&corner, "", "HHH")));
            assert!((found / whole - 1.0).abs() < 0.01, "{arm}: {found} for {whole}");
        }
    }

    #[test]
    fn what_a_logo_leaves_clear_is_not_engraved() {
        let logo = |clear: &str| {
            format!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{clear}<circle cx="50" cy="50" r="20"/></svg>"##
            )
        };
        let with = cut(&disc(0.45), &logo(r##"<rect width="100" height="100" fill="#fff" fill-opacity="0"/>"##), "");
        let without = cut(&disc(0.45), &logo(""), "");
        assert_eq!(bounds(&with), bounds(&without));
        assert_eq!(with[0].rings, without[0].rings);
    }

    #[test]
    fn a_logo_too_fine_or_too_dense_is_refused() {
        let refused = |art: &str| {
            let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{art}</svg>"##);
            let reverse = both(&svg, "");
            engraving(&disc(0.4), &reverse, &CancelToken::new()).unwrap_err()
        };
        let hairline = refused(r##"<path d="M0 50H100" stroke="#000" stroke-width="0.01"/>"##);
        assert!(matches!(hairline, Error::InvalidSvg(_)), "{hairline:?}");
        let squares: String = (0..80 * 80).map(|i| format!("M{} {}h.6v.6h-.6z", i % 80, i / 80)).collect();
        let many = refused(&format!(r##"<path d="{squares}"/>"##));
        assert!(matches!(many, Error::InputTooComplex(_)), "{many:?}");
        let dots = |r: f64| -> String {
            (0..70 * 70).map(|i| format!(r##"<circle cx="{}" cy="{}" r="{r}"/>"##, i % 70, i / 70)).collect()
        };
        let dust = refused(&dots(0.05));
        assert!(matches!(dust, Error::InvalidSvg(_)), "{dust:?}");
        let halftone = refused(&dots(0.35));
        assert!(matches!(halftone, Error::InputTooComplex(_)), "{halftone:?}");
    }

    #[test]
    fn a_character_with_no_outline_is_named() {
        let reverse = both("", "田中 12");
        let error = engraving(&disc(0.4), &reverse, &CancelToken::new()).unwrap_err();
        assert_eq!(error, Error::UnsupportedText("田中".into()));
    }

    #[test]
    fn any_kind_of_space_is_a_space() {
        assert_eq!(cut(&disc(0.4), "", "1\u{202f}2").len(), 2);
        assert!(cut(&disc(0.4), "", " \u{3000}\n").is_empty());
    }

    #[test]
    fn text_on_two_lines_is_two_lines() {
        let one = bounds(&cut(&disc(0.45), "", "ALEX"));
        let two = bounds(&cut(&disc(0.45), "", "ALEX\n2026"));
        assert!(two.height() > one.height() * 2.0);
    }

    #[test]
    fn a_logo_that_is_none_says_whose_fault_it_is() {
        let reverse = both("not svg", "");
        match engraving(&disc(0.4), &reverse, &CancelToken::new()) {
            Err(Error::InvalidSvg(reason)) => assert!(reason.contains("logo"), "{reason}"),
            other => panic!("{other:?}"),
        }
    }
}
