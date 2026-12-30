//! Dart API. Those not marked `sync` run on flutter_rust_bridge's thread
//! pool, off the UI isolate.

use std::sync::Arc;

use flutter_rust_bridge::frb;
use luster_core::{badge, studio, style, texture, vertex as mesh};

use crate::frb_generated::RustAutoOpaque;

/// The engine's version.
#[frb(sync)]
pub fn version() -> String {
    luster_core::version().to_owned()
}

/// sRGB, straight alpha.
pub struct Rgba {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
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

pub enum MaterialRole {
    Plated,
    GoldBack,
    Field,
    Art,
    /// Metal plated in the document's colours: a metal, in the colour it
    /// carries rather than the metal's.
    Glaze,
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

impl From<MaterialRole> for badge::MaterialRole {
    fn from(r: MaterialRole) -> Self {
        match r {
            MaterialRole::Plated => Self::Plated,
            MaterialRole::GoldBack => Self::GoldBack,
            MaterialRole::Field => Self::Field,
            MaterialRole::Art => Self::Art,
            MaterialRole::Glaze => Self::Glaze,
        }
    }
}

pub struct Material {
    pub name: String,
    pub role: MaterialRole,
    pub color: Rgba,
    pub metallic: f32,
    pub roughness: f32,
    /// A texture for the front face, where the document's colour changes
    /// across it; indexes the badge's textures.
    pub texture: Option<u32>,
}

/// One submesh as separate attribute arrays, the shape flutter_scene's
/// `MeshGeometry.fromArrays` takes, in flutter_scene's left-handed space: the
/// engine's z is negated (the badge's face looks down -z) and triangles are
/// wound the other way to match.
pub struct Submesh {
    pub name: String,
    pub material: u32,
    pub positions: Vec<f32>,
    pub normals: Vec<f32>,
    pub tex_coords: Vec<f32>,
    pub tangents: Vec<f32>,
    pub indices: Vec<u32>,
}

// Translated, not opaque: flutter_scene reads the arrays in Dart.
#[frb(non_opaque)]
pub struct LusterBadge {
    pub design_key: String,
    pub submeshes: Vec<Submesh>,
    pub materials: Vec<Material>,
    pub textures: Vec<Sheet>,
    /// The badge as the engine struck it, which is what a GLB is written from:
    /// the arrays above are already in flutter_scene's space.
    pub struck: RustAutoOpaque<Struck>,
}

/// A struck badge, held in Rust.
#[frb(opaque)]
pub struct Struck(Arc<badge::Badge>);

impl Struck {
    /// The badge as a glTF binary: see `LusterBadge.glb` in Dart.
    pub fn glb(&self, scale: f32, metal: Rgba) -> Vec<u8> {
        luster_core::export::glb(&self.0, scale, metal.into())
    }
}


/// What went wrong, as the other bindings tell it apart.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LusterErrorKind {
    InvalidSvg,
    InputTooComplex,
    NothingToMint,
    /// The reverse's text has characters the engine has no outlines for.
    UnsupportedText,
    Cancelled,
    /// Dart's `LusterErrorKind.engineFailure`.
    Internal,
    /// A lighting that is none, or of a newer version than this engine reads.
    InvalidLighting,
}

/// Why a badge could not be minted: thrown to Dart.
#[derive(Debug)]
pub struct LusterError {
    pub kind: LusterErrorKind,
    /// What the engine said, for a person to read.
    pub reason: String,
}

impl From<luster_core::Error> for LusterError {
    fn from(e: luster_core::Error) -> Self {
        use luster_core::Error as E;
        let kind = match &e {
            E::InvalidSvg(_) => LusterErrorKind::InvalidSvg,
            E::InputTooComplex(_) => LusterErrorKind::InputTooComplex,
            E::NothingToMint => LusterErrorKind::NothingToMint,
            E::UnsupportedText(_) => LusterErrorKind::UnsupportedText,
            E::Cancelled => LusterErrorKind::Cancelled,
            E::Internal(_) => LusterErrorKind::Internal,
        };
        LusterError { kind, reason: e.to_string() }
    }
}

/// What to strike: see `LusterOptions` in Dart.
pub struct MintOptions {
    pub without_hidden_faces: bool,
    pub metal_lines: bool,
    /// What is engraved on the reverse, from the top or from the left.
    pub reverse: Vec<ReversePart>,
    pub reverse_arrangement: Arrangement,
}

/// A logo or a text on the reverse: the other is empty.
pub struct ReversePart {
    /// An SVG.
    pub logo: Vec<u8>,
    pub text: String,
    /// How many times the size the engine would make it, 0.1 to 10.
    pub scale: f64,
}

impl From<ReversePart> for luster_core::ReversePart {
    fn from(part: ReversePart) -> Self {
        let scale = luster_core::Scale::new(part.scale as f32);
        if part.logo.is_empty() { Self::text(part.text) } else { Self::logo(part.logo) }.scaled(scale)
    }
}

/// How the reverse's parts are set.
pub enum Arrangement {
    /// `Vertical`, or `Horizontal` where the badge is so low that they are
    /// much larger that way.
    Automatic,
    /// One under another.
    Vertical,
    /// Side by side.
    Horizontal,
}

impl From<Arrangement> for luster_core::Arrangement {
    fn from(arrangement: Arrangement) -> Self {
        match arrangement {
            Arrangement::Automatic => Self::Automatic,
            Arrangement::Vertical => Self::Vertical,
            Arrangement::Horizontal => Self::Horizontal,
        }
    }
}

/// A badge asked for: struck on the engine's own threads, shared with anyone
/// else asking for the same one, and ready at once if it was struck lately.
#[frb(opaque)]
pub struct MintRequest(luster_core::mints::Request);

impl MintRequest {
    #[frb(sync)]
    pub fn new(svg: Vec<u8>, options: MintOptions) -> MintRequest {
        let options = luster_core::MintOptions {
            metal_lines: options.metal_lines,
            without_hidden_faces: options.without_hidden_faces,
            reverse: luster_core::Reverse {
                parts: options.reverse.into_iter().map(Into::into).collect(),
                arrangement: options.reverse_arrangement.into(),
            },
        };
        MintRequest(luster_core::mints::request(svg, options))
    }

    /// The badge, once it is struck; a `cancelled` error once given up.
    pub async fn badge(&self) -> Result<LusterBadge, LusterError> {
        Ok(translate(self.0.badge().await?))
    }

    /// Gives the badge up: `badge` ends `cancelled`, and the engine stops if
    /// nobody else wants it. Nothing once it has come.
    #[frb(sync)]
    pub fn cancel(&self) {
        self.0.cancel()
    }
}

/// The badge as Dart reads it.
fn translate(badge: Arc<badge::Badge>) -> LusterBadge {
    LusterBadge {
        design_key: badge.design_key.clone(),
        submeshes: badge.submeshes.iter().map(split).collect(),
        materials: badge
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
            .collect(),
        textures: badge.textures.iter().map(sheet).collect(),
        struck: RustAutoOpaque::new(Struck(badge)),
    }
}

/// Splits the engine's interleaved vertices into attribute arrays.
fn split(s: &badge::Submesh) -> Submesh {
    let n = s.vertex_count as usize;
    let f = |o: usize| f32::from_le_bytes(s.vertices[o..o + 4].try_into().unwrap());
    let mut out = Submesh {
        name: s.name.clone(),
        material: s.material,
        positions: Vec::with_capacity(n * 3),
        normals: Vec::with_capacity(n * 3),
        tex_coords: Vec::with_capacity(n * 2),
        tangents: Vec::with_capacity(n * 4),
        indices: s
            .indices
            .chunks_exact(12)
            .flat_map(|t| {
                let i = |k: usize| u32::from_le_bytes(t[4 * k..4 * k + 4].try_into().unwrap());
                [i(0), i(2), i(1)]
            })
            .collect(),
    };
    // Right-handed to left-handed: negate z on every vector.
    let flip = |mut v: Vec<f32>, z: usize, stride: usize| {
        v.iter_mut().skip(z).step_by(stride).for_each(|c| *c = -*c);
        v
    };
    for i in 0..n {
        let o = i * mesh::VERTEX_STRIDE;
        out.positions.extend((0..3).map(|k| f(o + mesh::POSITION_OFFSET + 4 * k)));
        out.normals.extend((0..3).map(|k| f(o + mesh::NORMAL_OFFSET + 4 * k)));
        out.tex_coords.extend((0..2).map(|k| f(o + mesh::UV_OFFSET + 4 * k)));
        out.tangents.extend((0..4).map(|k| f(o + mesh::TANGENT_OFFSET + 4 * k)));
    }
    out.positions = flip(out.positions, 2, 3);
    out.normals = flip(out.normals, 2, 3);
    out.tangents = flip(out.tangents, 2, 4);
    out
}

/// RGBA8, sRGB, rows top to bottom.
pub struct Texture {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// A badge's texture with its mip chain, made here rather than by
/// flutter_scene on the UI thread: the texture's own pixels first, then each
/// level below, each the RGBA8 sRGB of half the one before, to one texel.
pub struct Sheet {
    pub width: u32,
    pub height: u32,
    pub levels: Vec<Vec<u8>>,
}

fn sheet(t: &texture::Texture) -> Sheet {
    let below = texture::mipmaps(t).into_iter().map(|level| level.rgba);
    Sheet { width: t.width, height: t.height, levels: std::iter::once(t.rgba.clone()).chain(below).collect() }
}

/// The badge's reverse: a tangent-space normal map of sandblasted metal, the
/// same for every badge.
pub fn sandblast() -> Texture {
    let t = texture::sandblast();
    Texture { width: t.width, height: t.height, rgba: t.rgba }
}

#[frb(sync)]
pub fn default_gold() -> Rgba {
    badge::GOLD.into()
}

#[frb(sync)]
pub fn silver() -> Rgba {
    badge::SILVER.into()
}

#[frb(sync)]
pub fn copper() -> Rgba {
    badge::COPPER.into()
}

/// A lighting by name, `showcase` or `off`, or its JSON, kept to what it
/// can hold.
fn studio_of(lighting: &str) -> Result<studio::Studio, LusterError> {
    match lighting {
        "showcase" => Ok(studio::Studio::showcase()),
        "off" => Ok(studio::Studio::off()),
        json => studio::Studio::from_json(json)
            .map_err(|e| LusterError { kind: LusterErrorKind::InvalidLighting, reason: e.to_string() }),
    }
}

/// A lighting's JSON with every field written, read from a name or JSON.
#[frb(sync)]
pub fn lighting_json(lighting: String) -> Result<String, LusterError> {
    Ok(studio_of(&lighting)?.to_json())
}

/// What flutter_scene needs of a lighting: how much of the environment to
/// take, and what the lamps are worth here.
pub struct LightingPreset {
    /// What the environment is worth here: flutter_scene's
    /// `environmentIntensity`.
    pub environment: f32,
    pub scene_lux: f32,
}

pub enum LampKind {
    Directional,
    Point,
    Spot,
}

/// A lamp as flutter_scene builds it, already in its left-handed space,
/// placed for a badge one unit across its longer side: positions scale
/// with the badge, and a point's or a spot's intensity, what it gives one
/// unit away, with its square. Multiply the intensity by `scene_lux`.
pub struct StudioLamp {
    pub kind: LampKind,
    /// Linear RGB.
    pub color: Vec<f32>,
    pub intensity: f32,
    pub position: Vec<f32>,
    /// Which way it shines; none for a point.
    pub direction: Vec<f32>,
    /// A spot's half-angles: full inside `inner`, gone at `outer`.
    pub outer: f32,
    pub inner: f32,
}

/// How a material of `role` is finished.
pub struct RoleFinish {
    pub role: MaterialRole,
    pub finish: Finish,
}

/// What a view builds of a lighting, but for how much of its panorama it
/// takes, which waits on the panorama (`lighting_preset`).
pub struct StudioLighting {
    /// Its JSON, every field written: what the other calls take.
    pub json: String,
    /// Names its panorama; empty when the panorama is black and the lamps
    /// alone light the badge.
    pub environment_key: String,
    /// Radians its panorama is turned about the vertical.
    pub rotation: f32,
    pub scene_lux: f32,
    pub finishes: Vec<RoleFinish>,
    pub lamps: Vec<StudioLamp>,
}

/// Reads a lighting, `exposure` EV brighter and turned `rotation` radians
/// more than it says.
#[frb(sync)]
pub fn studio_lighting(lighting: String, exposure: f32, rotation: f32) -> Result<StudioLighting, LusterError> {
    let mut s = studio_of(&lighting)?;
    s.exposure += if exposure.is_finite() { exposure } else { 0.0 };
    s.rotation += if rotation.is_finite() { rotation } else { 0.0 };
    let s = s.sanitized();
    let preset = s.preset(texture::SHOWCASE_RANGE);
    use badge::MaterialRole as R;
    let finishes = [R::Plated, R::GoldBack, R::Field, R::Art, R::Glaze]
        .into_iter()
        .map(|role| {
            let f = style::finish(role, &preset);
            RoleFinish {
                role: role.into(),
                finish: Finish { metallic: f.metallic, roughness: f.roughness, specular: f.specular, plated: f.plated },
            }
        })
        .collect();
    let flip = |[x, y, z]: [f32; 3]| vec![x, y, -z];
    let lamps = s
        .lamps
        .iter()
        .map(|lamp| {
            let color = lamp.color.to_vec();
            match lamp.placement(s.rotation, 1.0) {
                studio::Placement::Directional { direction, intensity } => StudioLamp {
                    kind: LampKind::Directional,
                    color,
                    intensity,
                    position: vec![0.0; 3],
                    direction: flip(direction),
                    outer: 0.0,
                    inner: 0.0,
                },
                studio::Placement::Point { position, intensity } => StudioLamp {
                    kind: LampKind::Point,
                    color,
                    intensity,
                    position: flip(position),
                    direction: vec![0.0; 3],
                    outer: 0.0,
                    inner: 0.0,
                },
                studio::Placement::Spot { position, direction, intensity, outer, inner } => StudioLamp {
                    kind: LampKind::Spot,
                    color,
                    intensity,
                    position: flip(position),
                    direction: flip(direction),
                    outer,
                    inner,
                },
            }
        })
        .collect();
    Ok(StudioLighting {
        json: s.to_json(),
        environment_key: if s.has_environment() { format!("{:016x}", s.environment_key()) } else { String::new() },
        rotation: s.rotation,
        scene_lux: preset.scene_lux,
        finishes,
        lamps,
    })
}

/// How much of its panorama a lighting (its JSON) takes, the panorama
/// stored at `range`.
#[frb(sync)]
pub fn lighting_preset(lighting: String, range: f32) -> Result<LightingPreset, LusterError> {
    let p = studio_of(&lighting)?.preset(range);
    Ok(LightingPreset { environment: p.environment * p.scene_environment, scene_lux: p.scene_lux })
}

/// A lighting's panorama (equirectangular), and the radiance its brightest
/// byte stands for. Painted once while it is among the last few asked for;
/// tens of milliseconds otherwise.
pub struct StudioEnvironment {
    pub key: String,
    pub range: f32,
    pub panorama: Texture,
}

pub fn studio_environment(lighting: String) -> Result<StudioEnvironment, LusterError> {
    let s = studio_of(&lighting)?;
    let painted = texture::environment(&s);
    let t = &painted.texture;
    Ok(StudioEnvironment {
        key: format!("{:016x}", s.environment_key()),
        range: painted.range,
        panorama: Texture { width: t.width, height: t.height, rgba: t.rgba.clone() },
    })
}

/// What the studio is worth to flutter_scene whatever the lighting.
pub struct SceneCalibration {
    pub exposure: f32,
    /// What a lamp's intensity, times `scene_lux`, is worth here.
    pub lamp_unit: f32,
}

#[frb(sync)]
pub fn scene_calibration() -> SceneCalibration {
    let s = style::FLUTTER_SCENE;
    SceneCalibration { exposure: s.exposure, lamp_unit: s.lamp_unit }
}

/// RealityKit's tone mapping as a `.cube` table, for flutter_scene to draw
/// through with no tone curve of its own: a scene exposed by
/// `SceneCalibration.exposure`, clamped and read through it, shows what
/// RealityKit would.
pub fn realitykit_tone_cube() -> String {
    style::realitykit_tone_cube()
}

/// How one of the badge's materials is finished under a lighting.
pub struct Finish {
    pub metallic: f32,
    pub roughness: f32,
    /// How much a dielectric reflects, as a part of glass's 4% head on:
    /// glTF's `KHR_materials_specular` factor. Metal takes no notice of it.
    pub specular: f32,
    /// Coloured by the metal the badge is plated in, rather than by the
    /// material's own colour.
    pub plated: bool,
}

/// Where the camera stands.
pub struct Camera {
    pub fov: f32,
    pub distance: f32,
}

#[frb(sync)]
pub fn studio_camera() -> Camera {
    Camera { fov: style::CAMERA_FOV, distance: style::CAMERA_DISTANCE }
}

/// The camera's vertical field of view, degrees, for a badge `width` by
/// `height` across in a view `aspect` wide over tall.
#[frb(sync)]
pub fn field_of_view(width: f32, height: f32, aspect: f32) -> f32 {
    style::field_of_view(width, height, aspect)
}

/// How the badge answers a drag, the same on every platform.
pub struct Handling {
    /// Radians per logical pixel dragged.
    pub spin_per_point: f32,
    pub tilt_per_point: f32,
    pub tilt_limit: f32,
    /// Where the badge sits before it is touched, radians.
    pub resting_tilt: f32,
    pub resting_spin: f32,
    /// How fast a view turns the badge on its own, radians per second.
    pub auto_rotation_speed: f32,
    /// How long an entrance takes, seconds.
    pub entrance_duration: f32,
    /// The closest a pinch brings the badge, times its size at rest.
    pub closest: f32,
}

#[frb(sync)]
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
pub struct Look {
    pub zoom: f32,
    pub x: f32,
    pub y: f32,
}

/// Brings the badge `zoom` times closer with the point of its frame at
/// `point_x`, `point_y` seen at `at_x`, `at_y` in the view (fractions of it
/// from its middle, y down), as near as the frame lets it.
#[frb(sync)]
pub fn look(zoom: f32, point_x: f32, point_y: f32, at_x: f32, at_y: f32) -> Look {
    let l = style::look(zoom, [point_x, point_y], [at_x, at_y]);
    Look { zoom: l.zoom, x: l.x, y: l.y }
}

/// How far a flick carries the badge over a frame, and the spin it is left with.
pub struct Coast {
    pub turn: f32,
    pub velocity: f32,
}

/// See `LusterEntrance` in Dart.
pub enum Entrance {
    None,
    SpinLeft,
    SpinRight,
    FlipUp,
    FlipDown,
}

/// How far an entrance has the badge from its pose, radians: a flip about its
/// own x, turned last, and a spin to add to the pose's.
pub struct Turn {
    pub flip: f32,
    pub spin: f32,
}

/// How far from its pose the entrance `kind` has the badge at `progress`,
/// from 0 as it begins to 1 as it ends.
#[frb(sync)]
pub fn entrance(kind: Entrance, progress: f32) -> Turn {
    let kind = match kind {
        Entrance::None => style::Entrance::None,
        Entrance::SpinLeft => style::Entrance::SpinLeft,
        Entrance::SpinRight => style::Entrance::SpinRight,
        Entrance::FlipUp => style::Entrance::FlipUp,
        Entrance::FlipDown => style::Entrance::FlipDown,
    };
    let [flip, spin] = style::entrance(kind, progress);
    Turn { flip, spin }
}

/// Carries a flick's spin (radians per second) over `dt` seconds.
#[frb(sync)]
pub fn coast(velocity: f32, dt: f32) -> Coast {
    let (turn, velocity) = style::coast(velocity, dt);
    Coast { turn, velocity }
}
