//! JavaScript API, described for TypeScript in `ABOUT` below.


use luster_core::{CancelToken, badge, studio, style, texture};
use wasm_bindgen::prelude::*;

#[wasm_bindgen(typescript_custom_section)]
const ABOUT: &str = r#"
/**
 * A mint runs on the calling thread to the end, so a page calls it from a
 * worker, off the thread that draws; ending the worker is how one is given
 * up. Everything is in the engine's own space, glTF's and three.js's:
 * right-handed, y up, the badge's face turned towards +z.
 *
 * A failure in the engine itself traps the module: the call throws a
 * `WebAssembly.RuntimeError`, the engine's message goes to the console, and
 * the module is not to be called again. Treat it as an `engineFailure` and
 * start a new worker.
 */
"#;

#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = console, js_name = error)]
    fn console_error(message: &str);
}

/// A trap leaves only its own "unreachable": the engine's message goes to the
/// console first, wherever the module is instantiated.
#[wasm_bindgen(start)]
fn report_panics() {
    std::panic::set_hook(Box::new(|info| console_error(&format!("luster: {info}"))));
}

/// The engine's version.
#[wasm_bindgen]
pub fn version() -> String {
    luster_core::version().to_owned()
}

/// sRGB, straight alpha.
#[wasm_bindgen]
#[derive(Clone, Copy)]
pub struct Rgba {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

#[wasm_bindgen]
impl Rgba {
    #[wasm_bindgen(constructor)]
    pub fn new(r: f32, g: f32, b: f32, a: f32) -> Rgba {
        Rgba { r, g, b, a }
    }
}

impl From<badge::Rgba> for Rgba {
    fn from(c: badge::Rgba) -> Self {
        Self { r: c.r, g: c.g, b: c.b, a: c.a }
    }
}

impl From<Rgba> for badge::Rgba {
    fn from(c: Rgba) -> Self {
        Self { r: c.r, g: c.g, b: c.b, a: c.a }
    }
}

/// The default metal: pale gold.
#[wasm_bindgen(js_name = defaultGold)]
pub fn default_gold() -> Rgba {
    badge::GOLD.into()
}

#[wasm_bindgen]
pub fn silver() -> Rgba {
    badge::SILVER.into()
}

#[wasm_bindgen]
pub fn copper() -> Rgba {
    badge::COPPER.into()
}

#[wasm_bindgen]
#[derive(Clone, Copy)]
pub enum MaterialRole {
    Plated = "plated",
    GoldBack = "goldBack",
    Field = "field",
    Art = "art",
    /// Metal plated in the document's colours: a metal, in the colour it
    /// carries rather than the metal's.
    Glaze = "glaze",
}

impl From<badge::MaterialRole> for MaterialRole {
    fn from(r: badge::MaterialRole) -> Self {
        match r {
            badge::MaterialRole::Plated => Self::Plated,
            badge::MaterialRole::GoldBack => Self::GoldBack,
            badge::MaterialRole::Field => Self::Field,
            badge::MaterialRole::Art => Self::Art,
            badge::MaterialRole::Glaze => Self::Glaze,
        }
    }
}

impl MaterialRole {
    fn core(self) -> Option<badge::MaterialRole> {
        Some(match self {
            Self::Plated => badge::MaterialRole::Plated,
            Self::GoldBack => badge::MaterialRole::GoldBack,
            Self::Field => badge::MaterialRole::Field,
            Self::Art => badge::MaterialRole::Art,
            Self::Glaze => badge::MaterialRole::Glaze,
            // A string from JavaScript that names no role.
            Self::__Invalid => return None,
        })
    }
}

#[wasm_bindgen(getter_with_clone)]
pub struct Material {
    #[wasm_bindgen(readonly)]
    pub name: String,
    #[wasm_bindgen(readonly)]
    pub role: MaterialRole,
    #[wasm_bindgen(readonly)]
    pub color: Rgba,
    #[wasm_bindgen(readonly)]
    pub metallic: f32,
    #[wasm_bindgen(readonly)]
    pub roughness: f32,
    /// A texture for the front face, where the document's colour changes
    /// across it; indexes the badge's textures.
    #[wasm_bindgen(readonly)]
    pub texture: Option<u32>,
}

/// One submesh: its vertices interleaved twelve floats each, position (3),
/// normal (3), texture coordinates (2, v running down the image, as glTF's)
/// and tangent (4, w the handedness), and three indices a triangle, wound counter-clockwise seen from outside. Each field
/// read is a fresh copy; read it once.
#[wasm_bindgen(getter_with_clone)]
pub struct Submesh {
    #[wasm_bindgen(readonly)]
    pub name: String,
    /// Indexes the badge's materials.
    #[wasm_bindgen(readonly)]
    pub material: u32,
    #[wasm_bindgen(readonly)]
    pub vertices: Vec<f32>,
    #[wasm_bindgen(readonly)]
    pub indices: Vec<u32>,
    #[wasm_bindgen(readonly, js_name = vertexCount)]
    pub vertex_count: u32,
    /// The lowest corner of the submesh's bounds, x, y and z.
    #[wasm_bindgen(readonly)]
    pub min: Vec<f32>,
    /// The highest corner.
    #[wasm_bindgen(readonly)]
    pub max: Vec<f32>,
}

/// RGBA8, rows top to bottom. Colour textures are sRGB-encoded; a normal map
/// holds its vectors as they are.
#[wasm_bindgen(getter_with_clone)]
#[derive(Clone)]
pub struct Texture {
    #[wasm_bindgen(readonly)]
    pub width: u32,
    #[wasm_bindgen(readonly)]
    pub height: u32,
    #[wasm_bindgen(readonly)]
    pub rgba: Vec<u8>,
}

impl From<texture::Texture> for Texture {
    fn from(t: texture::Texture) -> Self {
        Self { width: t.width, height: t.height, rgba: t.rgba }
    }
}

/// A badge's texture with its mip chain, made by the engine so that every
/// renderer filters the same levels: the texture's own pixels first, then
/// each level below, each the RGBA8 sRGB of half the one before, to one
/// texel.
#[wasm_bindgen]
pub struct Sheet {
    #[wasm_bindgen(readonly)]
    pub width: u32,
    #[wasm_bindgen(readonly)]
    pub height: u32,
    levels: Vec<Vec<u8>>,
}

#[wasm_bindgen]
impl Sheet {
    #[wasm_bindgen(getter, js_name = levelCount)]
    pub fn level_count(&self) -> u32 {
        self.levels.len() as u32
    }

    /// Level `index`, `max(1, width >> index)` by `max(1, height >> index)`.
    pub fn level(&self, index: u32) -> Option<Vec<u8>> {
        self.levels.get(index as usize).cloned()
    }
}

/// A minted badge, held in the module's memory until `free` is called or it
/// is collected.
#[wasm_bindgen]
pub struct LusterBadge(badge::Badge);

#[wasm_bindgen]
impl LusterBadge {
    /// Stable across runs and platforms for the same document and options;
    /// equal keys mean the same badge.
    #[wasm_bindgen(getter, js_name = designKey)]
    pub fn design_key(&self) -> String {
        self.0.design_key.clone()
    }

    pub fn submeshes(&self) -> Vec<Submesh> {
        self.0
            .submeshes
            .iter()
            .map(|s| Submesh {
                name: s.name.clone(),
                material: s.material,
                vertices: s.vertices.as_chunks().0.iter().map(|v| f32::from_le_bytes(*v)).collect(),
                indices: s.indices.as_chunks().0.iter().map(|i| u32::from_le_bytes(*i)).collect(),
                vertex_count: s.vertex_count,
                min: s.min.to_vec(),
                max: s.max.to_vec(),
            })
            .collect()
    }

    pub fn materials(&self) -> Vec<Material> {
        self.0
            .materials
            .iter()
            .map(|m| Material {
                name: m.name.clone(),
                role: m.role.into(),
                color: m.color.into(),
                metallic: m.metallic,
                roughness: m.roughness,
                texture: m.texture,
            })
            .collect()
    }

    /// In the order `Material.texture` indexes them. Each call builds the mip
    /// chains again; keep the result.
    pub fn textures(&self) -> Vec<Sheet> {
        self.0
            .textures
            .iter()
            .map(|t| {
                let below = texture::mipmaps(t).into_iter().map(|level| level.rgba);
                Sheet {
                    width: t.width,
                    height: t.height,
                    levels: std::iter::once(t.rgba.clone()).chain(below).collect(),
                }
            })
            .collect()
    }

    /// The badge as a glTF binary, `scale` units (metres, in glTF) across and
    /// plated in `metal`.
    pub fn glb(&self, scale: f32, metal: &Rgba) -> Vec<u8> {
        luster_core::export::glb(&self.0, scale, (*metal).into())
    }
}

#[wasm_bindgen(typescript_custom_section)]
const MINT_OPTIONS: &str = r#"
/** What to strike, beyond the artwork itself. All of it is off unless given. */
export interface MintOptions {
  /** Leave out the triangles no view can see: a smaller badge to send on,
   *  at the cost of the work to find them. */
  withoutHiddenFaces?: boolean;
  /** Leave the lines and the edge's top in the metal, rather than plate them
   *  in the colours the document paints on them. */
  metalLines?: boolean;
  /** What is engraved on the reverse, from the top or from the left: SVGs'
   *  bytes, and texts of printable ASCII, spaces, line breaks and 年月日, each
   *  so many times the size the engine would make it, 0.1 to 10. */
  reverse?: {
    parts: ({ logo: Uint8Array; scale?: number } | { text: string; scale?: number })[];
    arrangement?: "automatic" | "vertical" | "horizontal";
  };
}

/** Why a badge could not be minted: what `mint` throws. A mint is given up
 *  by ending its worker, so none is ever cancelled. */
export interface LusterError extends Error {
  name: "LusterError";
  kind: "invalidSvg" | "inputTooComplex" | "nothingToMint" | "unsupportedText" | "engineFailure" | "invalidLighting";
}
"#;

#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(typescript_type = "MintOptions")]
    pub type MintOptionsArg;
}

/// Only `true` sets one: a string such as "false" is not taken for it.
fn flag(options: &JsValue, name: &str) -> bool {
    js_sys::Reflect::get(options, &JsValue::from_str(name)).is_ok_and(|v| v.as_bool() == Some(true))
}

/// What to engrave on the reverse, of what a page passed for it.
fn reverse(options: &JsValue) -> badge::Reverse {
    let field = |of: &JsValue, name: &str| {
        js_sys::Reflect::get(of, &JsValue::from_str(name)).unwrap_or(JsValue::UNDEFINED)
    };
    let given = field(options, "reverse");
    if !given.is_object() {
        return badge::Reverse::default();
    }
    let part = |part: JsValue| {
        let mark = match field(&part, "logo").dyn_ref::<js_sys::Uint8Array>() {
            Some(logo) => badge::ReversePart::logo(logo.to_vec()),
            None => badge::ReversePart::text(field(&part, "text").as_string().unwrap_or_default()),
        };
        mark.scaled(field(&part, "scale").as_f64().map(|n| badge::Scale::new(n as f32)).unwrap_or_default())
    };
    badge::Reverse {
        parts: field(&given, "parts")
            .dyn_ref::<js_sys::Array>()
            .map(|parts| parts.iter().map(part).collect())
            .unwrap_or_default(),
        arrangement: match field(&given, "arrangement").as_string().as_deref() {
            Some("vertical") => badge::Arrangement::Vertical,
            Some("horizontal") => badge::Arrangement::Horizontal,
            _ => badge::Arrangement::Automatic,
        },
    }
}

/// Mints a badge from SVG data: the artwork's silhouette in metal, its fills
/// set into it as enamel, the metal its lines stand in plated in their
/// colours. Throws a `LusterError`.
#[wasm_bindgen]
pub fn mint(svg: &[u8], options: Option<MintOptionsArg>) -> Result<LusterBadge, JsValue> {
    let options = options.map(JsValue::from).unwrap_or(JsValue::UNDEFINED);
    let options = if options.is_object() {
        badge::MintOptions {
            without_hidden_faces: flag(&options, "withoutHiddenFaces"),
            metal_lines: flag(&options, "metalLines"),
            reverse: reverse(&options),
        }
    } else {
        badge::MintOptions::default()
    };
    badge::mint_with(svg, &options, &CancelToken::new()).map(LusterBadge).map_err(error)
}

fn error(e: luster_core::Error) -> JsValue {
    use luster_core::Error as E;
    let kind = match &e {
        E::InvalidSvg(_) => "invalidSvg",
        E::InputTooComplex(_) => "inputTooComplex",
        E::NothingToMint => "nothingToMint",
        E::UnsupportedText(_) => "unsupportedText",
        // No token here is ever cancelled.
        E::Cancelled => "engineFailure",
        E::Internal(_) => "engineFailure",
    };
    let thrown = js_sys::Error::new(&e.to_string());
    thrown.set_name("LusterError");
    let _ = js_sys::Reflect::set(&thrown, &"kind".into(), &kind.into());
    thrown.into()
}

/// The largest cubemap face: six of them, four bytes a texel, are 100 MB,
/// and a size much past it overflows the module's 32-bit lengths.
const MAX_FACE: u32 = 2048;

fn face(size: u32) -> Result<u32, JsError> {
    if (1..=MAX_FACE).contains(&size) {
        Ok(size)
    } else {
        Err(JsError::new(&format!("a cubemap face is 1 to {MAX_FACE} texels across, not {size}")))
    }
}

/// The badge's reverse: a tangent-space normal map of sandblasted metal, the
/// same for every badge.
#[wasm_bindgen]
pub fn sandblast() -> Texture {
    texture::sandblast().into()
}

/// A lighting: the studio a badge is lit in, read from the JSON every
/// platform shares, and kept to what it can hold.
#[wasm_bindgen]
pub struct StudioLighting(studio::Studio);

fn invalid_lighting(e: studio::StudioError) -> JsValue {
    let thrown = js_sys::Error::new(&e.to_string());
    thrown.set_name("LusterError");
    let _ = js_sys::Reflect::set(&thrown, &"kind".into(), &"invalidLighting".into());
    thrown.into()
}

#[wasm_bindgen]
impl StudioLighting {
    /// Reads a lighting's JSON: what it leaves out takes its default, and a
    /// newer version than this engine reads, or no lighting at all, throws a
    /// `LusterError` of kind `invalidLighting`.
    #[wasm_bindgen(constructor)]
    pub fn new(json: &str) -> Result<StudioLighting, JsValue> {
        studio::Studio::from_json(json).map(Self).map_err(invalid_lighting)
    }

    /// The studio the panorama is painted for.
    pub fn showcase() -> StudioLighting {
        Self(studio::Studio::showcase())
    }

    /// For looking at a badge's shape rather than at the badge: lamps alone,
    /// no panorama, and every surface a rough dielectric.
    pub fn off() -> StudioLighting {
        Self(studio::Studio::off())
    }

    /// The same lighting `exposure` EV brighter and turned `rotation`
    /// radians more.
    pub fn adjusted(&self, exposure: f32, rotation: f32) -> StudioLighting {
        let mut s = self.0.clone();
        s.exposure += if exposure.is_finite() { exposure } else { 0.0 };
        s.rotation += if rotation.is_finite() { rotation } else { 0.0 };
        Self(s.sanitized())
    }

    /// Its JSON, every field written.
    #[wasm_bindgen(js_name = toJson)]
    pub fn to_json(&self) -> String {
        self.0.to_json()
    }

    /// Names the panorama: lightings with the same key reflect the same
    /// one, whatever their lamps, surfaces, exposure or rotation. Empty when
    /// the panorama is black, and the lamps alone light the badge.
    #[wasm_bindgen(getter, js_name = environmentKey)]
    pub fn environment_key(&self) -> String {
        if self.0.has_environment() { format!("{:016x}", self.0.environment_key()) } else { String::new() }
    }

    /// Radians the panorama and the lamps that do not follow the camera are
    /// turned about the vertical.
    #[wasm_bindgen(getter)]
    pub fn rotation(&self) -> f32 {
        self.0.sanitized().rotation
    }

    /// The panorama it reflects, and what a diffuse surface receives from
    /// it. Painted once while it is among the last few asked for; slow
    /// otherwise, tens of milliseconds.
    pub fn environment(&self, irradiance_size: u32) -> Result<StudioEnvironment, JsError> {
        let size = face(irradiance_size)?;
        let painted = texture::environment(&self.0);
        Ok(StudioEnvironment {
            key: format!("{:016x}", self.0.environment_key()),
            range: painted.range,
            panorama: painted.texture.clone().into(),
            irradiance: texture::environment_irradiance(&self.0, size).into(),
        })
    }

    /// What a scene takes of it, for a panorama stored at `range`.
    pub fn preset(&self, range: f32) -> LightingPreset {
        let p = self.0.preset(range);
        LightingPreset { environment: p.environment * p.scene_environment, scene_lux: p.scene_lux }
    }

    /// How one of the badge's materials is finished in it.
    pub fn finish(&self, role: MaterialRole) -> Result<Finish, JsError> {
        let role = role.core().ok_or_else(|| JsError::new("no such material role"))?;
        let f = style::finish(role, &self.0.preset(texture::SHOWCASE_RANGE));
        Ok(Finish { metallic: f.metallic, roughness: f.roughness, specular: f.specular, plated: f.plated })
    }

    /// Its lamps, placed for a badge `size` across its longer side.
    pub fn lamps(&self, size: f32) -> Vec<StudioLamp> {
        let s = self.0.sanitized();
        s.lamps
            .iter()
            .map(|lamp| {
                let mut out = StudioLamp {
                    kind: LampKind::Directional,
                    color: lamp.color.to_vec(),
                    intensity: 0.0,
                    position: vec![0.0; 3],
                    direction: vec![0.0; 3],
                    outer: 0.0,
                    inner: 0.0,
                    follows_camera: lamp.follows_camera,
                };
                match lamp.placement(s.rotation, size) {
                    studio::Placement::Directional { direction, intensity } => {
                        out.direction = direction.to_vec();
                        out.intensity = intensity;
                    }
                    studio::Placement::Point { position, intensity } => {
                        out.kind = LampKind::Point;
                        out.position = position.to_vec();
                        out.intensity = intensity;
                    }
                    studio::Placement::Spot { position, direction, intensity, outer, inner } => {
                        out.kind = LampKind::Spot;
                        out.position = position.to_vec();
                        out.direction = direction.to_vec();
                        out.intensity = intensity;
                        out.outer = outer;
                        out.inner = inner;
                    }
                }
                out
            })
            .collect()
    }
}

/// A lighting's panorama, `range` the radiance its brightest byte stands
/// for, and its irradiance: six faces stacked, +X to -Z.
#[wasm_bindgen(getter_with_clone)]
pub struct StudioEnvironment {
    #[wasm_bindgen(readonly)]
    pub key: String,
    #[wasm_bindgen(readonly)]
    pub range: f32,
    #[wasm_bindgen(readonly)]
    pub panorama: Texture,
    #[wasm_bindgen(readonly)]
    pub irradiance: Texture,
}

#[wasm_bindgen]
#[derive(Clone, Copy)]
pub enum LampKind {
    Directional = "directional",
    Point = "point",
    Spot = "spot",
}

/// A lamp as a renderer builds it, in the engine's space with the badge at
/// the origin, or the camera's for one that follows it. Its intensity is in
/// the studio's units: multiply by `sceneLux`; a point's and a spot's are
/// what they give one unit away.
#[wasm_bindgen(getter_with_clone)]
pub struct StudioLamp {
    #[wasm_bindgen(readonly)]
    pub kind: LampKind,
    /// Linear RGB.
    #[wasm_bindgen(readonly)]
    pub color: Vec<f32>,
    #[wasm_bindgen(readonly)]
    pub intensity: f32,
    #[wasm_bindgen(readonly)]
    pub position: Vec<f32>,
    /// Which way it shines, a unit vector; none for a point.
    #[wasm_bindgen(readonly)]
    pub direction: Vec<f32>,
    /// A spot's half-angles: full inside `inner`, gone at `outer`.
    #[wasm_bindgen(readonly)]
    pub outer: f32,
    #[wasm_bindgen(readonly)]
    pub inner: f32,
    #[wasm_bindgen(readonly, js_name = followsCamera)]
    pub follows_camera: bool,
}

/// What a scene takes of a lighting, in flutter_scene's calibration, which a
/// renderer here is measured against: how much of the environment, and what
/// the lamps are worth.
#[wasm_bindgen]
pub struct LightingPreset {
    #[wasm_bindgen(readonly)]
    pub environment: f32,
    #[wasm_bindgen(readonly, js_name = sceneLux)]
    pub scene_lux: f32,
}

/// What flutter_scene's studio is worth whatever the lighting.
#[wasm_bindgen]
pub struct SceneCalibration {
    /// What brings the scene into the tone table's range.
    #[wasm_bindgen(readonly)]
    pub exposure: f32,
    /// What a lamp's intensity, times `sceneLux`, is worth.
    #[wasm_bindgen(readonly, js_name = lampUnit)]
    pub lamp_unit: f32,
}

#[wasm_bindgen(js_name = sceneCalibration)]
pub fn scene_calibration() -> SceneCalibration {
    let s = style::FLUTTER_SCENE;
    SceneCalibration { exposure: s.exposure, lamp_unit: s.lamp_unit }
}

/// RealityKit's tone mapping, measured: for each point of a `size`³ grid
/// over sRGB-encoded [0, 1], red fastest, then green, then blue, what
/// RealityKit shows for that linear colour times `range`, sRGB-encoded, a
/// byte a channel. A scene exposed by `SceneCalibration.exposure`, drawn
/// with no tone curve of its own, clamped and read through it, shows what
/// RealityKit would.
#[wasm_bindgen(getter_with_clone)]
pub struct ToneTable {
    #[wasm_bindgen(readonly)]
    pub size: u32,
    #[wasm_bindgen(readonly)]
    pub range: f32,
    #[wasm_bindgen(readonly)]
    pub rgb: Vec<u8>,
}

#[wasm_bindgen(js_name = realitykitTone)]
pub fn realitykit_tone() -> ToneTable {
    ToneTable {
        size: style::REALITYKIT_TONE_SIZE as u32,
        range: style::REALITYKIT_TONE_RANGE,
        rgb: style::REALITYKIT_TONE.to_vec(),
    }
}

/// How one of the badge's materials is finished under a lighting.
#[wasm_bindgen]
pub struct Finish {
    #[wasm_bindgen(readonly)]
    pub metallic: f32,
    #[wasm_bindgen(readonly)]
    pub roughness: f32,
    /// How much a dielectric reflects, as a part of glass's 4% head on:
    /// glTF's `KHR_materials_specular` factor. Metal takes no notice of it.
    #[wasm_bindgen(readonly)]
    pub specular: f32,
    /// Coloured by the metal the badge is plated in, rather than by the
    /// material's own colour.
    #[wasm_bindgen(readonly)]
    pub plated: bool,
}

/// Where the camera stands: its vertical field of view in degrees, and how
/// far it is from the badge.
#[wasm_bindgen]
pub struct Camera {
    #[wasm_bindgen(readonly)]
    pub fov: f32,
    #[wasm_bindgen(readonly)]
    pub distance: f32,
}

#[wasm_bindgen(js_name = studioCamera)]
pub fn studio_camera() -> Camera {
    Camera { fov: style::CAMERA_FOV, distance: style::CAMERA_DISTANCE }
}

/// The camera's vertical field of view, degrees, for a badge `width` by
/// `height` across in a view `aspect` wide over tall.
#[wasm_bindgen(js_name = fieldOfView)]
pub fn field_of_view(width: f32, height: f32, aspect: f32) -> f32 {
    style::field_of_view(width, height, aspect)
}

/// How the badge answers a drag, the same on every platform.
#[wasm_bindgen]
pub struct Handling {
    /// Radians per CSS pixel dragged.
    #[wasm_bindgen(readonly, js_name = spinPerPoint)]
    pub spin_per_point: f32,
    #[wasm_bindgen(readonly, js_name = tiltPerPoint)]
    pub tilt_per_point: f32,
    #[wasm_bindgen(readonly, js_name = tiltLimit)]
    pub tilt_limit: f32,
    /// Where the badge sits before it is touched, radians.
    #[wasm_bindgen(readonly, js_name = restingTilt)]
    pub resting_tilt: f32,
    #[wasm_bindgen(readonly, js_name = restingSpin)]
    pub resting_spin: f32,
    /// How fast a view turns the badge on its own, radians per second.
    #[wasm_bindgen(readonly, js_name = autoRotationSpeed)]
    pub auto_rotation_speed: f32,
    /// How long an entrance takes, seconds.
    #[wasm_bindgen(readonly, js_name = entranceDuration)]
    pub entrance_duration: f32,
    /// The closest a pinch brings the badge, times its size at rest.
    #[wasm_bindgen(readonly)]
    pub closest: f32,
}

#[wasm_bindgen]
pub fn handling() -> Handling {
    let h = style::HANDLING;
    Handling {
        spin_per_point: h.spin_per_point,
        tilt_per_point: h.tilt_per_point,
        tilt_limit: h.tilt_limit,
        resting_tilt: style::RESTING_POSE[0],
        resting_spin: style::RESTING_POSE[1],
        auto_rotation_speed: style::AUTO_ROTATION_SPEED,
        entrance_duration: style::ENTRANCE_DURATION,
        closest: h.closest,
    }
}

/// What a view shows of the badge brought closer: `zoom` times its size at
/// rest, centred on `x`, `y`, a point of the frame it fits at rest, in
/// fractions of that frame from its middle, x to the right and y down.
#[wasm_bindgen]
pub struct Look {
    #[wasm_bindgen(readonly)]
    pub zoom: f32,
    #[wasm_bindgen(readonly)]
    pub x: f32,
    #[wasm_bindgen(readonly)]
    pub y: f32,
}

/// Brings the badge `zoom` times closer with the point of its frame at
/// `point_x`, `point_y` seen at `at_x`, `at_y` in the view (fractions of it
/// from its middle, y down), as near as the frame lets it.
#[wasm_bindgen]
pub fn look(zoom: f32, point_x: f32, point_y: f32, at_x: f32, at_y: f32) -> Look {
    let l = style::look(zoom, [point_x, point_y], [at_x, at_y]);
    Look { zoom: l.zoom, x: l.x, y: l.y }
}

/// How far a flick carries the badge over a frame, and the spin it is left with.
#[wasm_bindgen]
pub struct Coast {
    #[wasm_bindgen(readonly)]
    pub turn: f32,
    #[wasm_bindgen(readonly)]
    pub velocity: f32,
}

/// How far from its pose an entrance (`"spin-left"`, `"spin-right"`,
/// `"flip-up"` or `"flip-down"`; anything else is none) has the badge at
/// `progress`, from 0 as it begins to 1 as it ends, radians: a flip about the
/// badge's own x, turned last, and a spin to add to the pose's.
#[wasm_bindgen]
pub fn entrance(kind: &str, progress: f32) -> Vec<f32> {
    let kind = match kind {
        "spin-left" => style::Entrance::SpinLeft,
        "spin-right" => style::Entrance::SpinRight,
        "flip-up" => style::Entrance::FlipUp,
        "flip-down" => style::Entrance::FlipDown,
        _ => style::Entrance::None,
    };
    style::entrance(kind, progress).to_vec()
}

/// Carries a flick's spin (radians per second) over `dt` seconds.
#[wasm_bindgen]
pub fn coast(velocity: f32, dt: f32) -> Coast {
    let (turn, velocity) = style::coast(velocity, dt);
    Coast { turn, velocity }
}
