//! The uniffi surface: the only place that knows about FFI types. Minting is
//! a request the engine runs on threads of its own; everything else is
//! synchronous, and the Swift and Kotlin wrappers run the slow parts off the
//! main thread.
//!
//! Badges cross as the engine makes them: interleaved vertices, right-handed,
//! v running down the image. Each renderer turns them into what it takes on
//! its own side (RealityKit flips v; Filament reads them as they are). The
//! Dart surface, luster-dart, converts in Rust instead, since a per-vertex
//! loop in Dart would cost more than the mint.

use std::sync::Arc;

use luster_core::{badge, prefilter, studio, style, texture};

uniffi::setup_scaffolding!();

/// The engine's version.
#[uniffi::export]
pub fn version() -> String {
    luster_core::version().to_owned()
}

// MARK: - Errors and cancellation

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum LusterError {
    // Not `message`: Kotlin's Throwable has one of those, and a field by that
    // name comes out of the bindings as a clash.
    #[error("the SVG could not be read: {reason}")]
    InvalidSvg { reason: String },
    #[error("the SVG is too complex: {reason}")]
    InputTooComplex { reason: String },
    #[error("the SVG has nothing to mint")]
    NothingToMint,
    /// The reverse's text has characters the engine has no outlines for.
    #[error("the reverse's text cannot be engraved: {characters}")]
    UnsupportedText { characters: String },
    #[error("cancelled")]
    Cancelled,
    #[error("the engine failed: {reason}")]
    Internal { reason: String },
    /// A lighting that is no lighting, or of a newer version than this
    /// engine reads.
    #[error("{reason}")]
    InvalidLighting { reason: String },
}

impl From<luster_core::Error> for LusterError {
    fn from(e: luster_core::Error) -> Self {
        use luster_core::Error as E;
        match e {
            E::InvalidSvg(reason) => Self::InvalidSvg { reason },
            E::InputTooComplex(reason) => Self::InputTooComplex { reason },
            E::NothingToMint => Self::NothingToMint,
            E::UnsupportedText(characters) => Self::UnsupportedText { characters },
            E::Cancelled => Self::Cancelled,
            E::Internal(reason) => Self::Internal { reason },
        }
    }
}

// MARK: - Badges

#[derive(uniffi::Record, Clone, Copy)]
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

#[derive(uniffi::Enum, Clone, Copy)]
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

#[derive(uniffi::Record)]
pub struct Material {
    pub name: String,
    pub role: MaterialRole,
    /// sRGB, straight alpha.
    pub color: Rgba,
    pub metallic: f32,
    pub roughness: f32,
    /// A texture for the front face, where the document's colour changes
    /// across it; indexes the badge's textures.
    pub texture: Option<u32>,
}

/// Vertices are laid out as `vertex_layout()` says: position f32×3, normal
/// f32×3, uv f32×2, tangent f32×4, little-endian. Indices are u32, three per
/// triangle.
#[derive(uniffi::Record)]
pub struct Submesh {
    pub name: String,
    pub material: u32,
    pub vertices: Vec<u8>,
    pub indices: Vec<u8>,
    pub vertex_count: u32,
    pub index_count: u32,
}

/// Where each attribute sits in a vertex, in bytes.
#[derive(uniffi::Record)]
pub struct VertexLayout {
    pub stride: u32,
    pub position: u32,
    pub normal: u32,
    pub uv: u32,
    pub tangent: u32,
}

#[uniffi::export]
pub fn vertex_layout() -> VertexLayout {
    use luster_core::vertex as mesh;
    VertexLayout {
        stride: mesh::VERTEX_STRIDE as u32,
        position: mesh::POSITION_OFFSET as u32,
        normal: mesh::NORMAL_OFFSET as u32,
        uv: mesh::UV_OFFSET as u32,
        tangent: mesh::TANGENT_OFFSET as u32,
    }
}

/// A minted badge. Immutable; buffers are copied out on request.
#[derive(uniffi::Object)]
pub struct LusterBadge(Arc<badge::Badge>);

#[uniffi::export]
impl LusterBadge {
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
                vertices: s.vertices.clone(),
                indices: s.indices.clone(),
                vertex_count: s.vertex_count,
                index_count: s.index_count,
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

    /// The badge as a glTF binary, textures and all, its metal plated in
    /// `metal`, `scale` units (metres, in glTF) across. Blocks: call it off
    /// the main thread.
    pub fn glb(&self, scale: f32, metal: Rgba) -> Vec<u8> {
        luster_core::export::glb(&self.0, scale, metal.into())
    }

    /// What the materials' textures are made of, in the order they index.
    pub fn textures(&self) -> Vec<Texture> {
        self.0
            .textures
            .iter()
            .map(|t| Texture { width: t.width, height: t.height, rgba: t.rgba.clone() })
            .collect()
    }
}


/// What to strike, beyond the artwork itself. The metal's colour is not
/// here: it changes no part of the badge's shape, and is the renderer's.
#[derive(uniffi::Record)]
pub struct MintOptions {
    /// Leave out the triangles no view can see: a smaller badge to send on,
    /// at the cost of the work to find them.
    pub without_hidden_faces: bool,
    /// Leave the lines and the edge's top in the metal, rather than plate them
    /// in the colours the document paints on them.
    pub metal_lines: bool,
    /// What is engraved on the reverse, from the top or from the left.
    pub reverse: Vec<ReversePart>,
    pub reverse_arrangement: Arrangement,
}

/// A logo or a text on the reverse: the other is empty.
#[derive(uniffi::Record)]
pub struct ReversePart {
    /// An SVG.
    pub logo: Vec<u8>,
    pub text: String,
    /// How many times the size the engine would make it, 0.1 to 10.
    pub scale: f32,
}

impl From<ReversePart> for luster_core::ReversePart {
    fn from(part: ReversePart) -> Self {
        let scale = luster_core::Scale::new(part.scale);
        if part.logo.is_empty() { Self::text(part.text) } else { Self::logo(part.logo) }.scaled(scale)
    }
}

/// How the reverse's parts are set.
#[derive(uniffi::Enum, Clone, Copy)]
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
/// Dropping it, or `cancel`, gives it up.
#[derive(uniffi::Object)]
pub struct MintRequest(luster_core::mints::Request);

#[uniffi::export]
impl MintRequest {
    #[uniffi::constructor]
    pub fn new(svg: Vec<u8>, options: MintOptions) -> Arc<Self> {
        let options = luster_core::MintOptions {
            metal_lines: options.metal_lines,
            without_hidden_faces: options.without_hidden_faces,
            reverse: luster_core::Reverse {
                parts: options.reverse.into_iter().map(Into::into).collect(),
                arrangement: options.reverse_arrangement.into(),
            },
        };
        Arc::new(Self(luster_core::mints::request(svg, options)))
    }

    /// The badge, once it is struck; `Cancelled` once given up.
    pub async fn badge(&self) -> Result<Arc<LusterBadge>, LusterError> {
        Ok(Arc::new(LusterBadge(self.0.badge().await?)))
    }

    /// Gives the badge up: `badge` ends with `Cancelled`, and the engine stops
    /// if nobody else wants it. Nothing once it has come.
    pub fn cancel(&self) {
        self.0.cancel()
    }
}

/// The default metal color.
#[uniffi::export]
pub fn default_gold() -> Rgba {
    badge::GOLD.into()
}

#[uniffi::export]
pub fn silver() -> Rgba {
    badge::SILVER.into()
}

#[uniffi::export]
pub fn copper() -> Rgba {
    badge::COPPER.into()
}

// MARK: - Studio

/// What a renderer needs of a lighting beyond its lamps and materials, which
/// come from `studio_lighting`.
#[derive(uniffi::Record)]
pub struct LightingPreset {
    /// How much of the environment to take.
    pub environment: f32,
    /// What a RealityKit renderer takes, in a view and off screen alike:
    /// lux per unit of a lamp's worth, and its image-based light's exponent.
    pub lux: f32,
    pub ibl_exponent: f32,
    /// What the lamps and the environment are worth to a renderer in real
    /// photometric units (Filament): lux per unit of a lamp's worth, and per
    /// unit of `environment`. The camera is `filament_calibration`.
    pub filament_lux: f32,
    pub filament_environment_lux: f32,
}

/// A lighting by name, `showcase` or `off`, or its JSON, kept to what it
/// can hold.
fn studio_of(lighting: &str) -> Result<studio::Studio, LusterError> {
    match lighting {
        "showcase" => Ok(studio::Studio::showcase()),
        "off" => Ok(studio::Studio::off()),
        json => studio::Studio::from_json(json).map_err(|e| LusterError::InvalidLighting { reason: e.to_string() }),
    }
}

/// A lighting's JSON with every field written, read from a name or JSON.
#[uniffi::export]
pub fn lighting_json(lighting: String) -> Result<String, LusterError> {
    Ok(studio_of(&lighting)?.to_json())
}

#[derive(uniffi::Enum, Clone, Copy)]
pub enum LampKind {
    Directional,
    Point,
    Spot,
}

/// A lamp as a renderer builds it, right-handed and y up, placed for a badge
/// one unit across its longer side: positions scale with the badge, and a
/// point's or a spot's intensity, what it gives one unit away, with its
/// square. Multiply the intensity by the preset's lux.
#[derive(uniffi::Record)]
pub struct StudioLamp {
    pub kind: LampKind,
    /// Linear RGB.
    pub color: Rgba,
    pub intensity: f32,
    /// Where a point or a spot stands, about the badge's centre; for a lamp
    /// that follows the camera, as the camera sees it unturned.
    pub position: Direction,
    /// Which way a directional light or a spot shines: down -z, turned as
    /// `Light` says, orientation = Rx(pitch) · Ry(yaw).
    pub pitch: f32,
    pub yaw: f32,
    /// A spot's half-angles: full inside `inner`, gone at `outer`.
    pub outer: f32,
    pub inner: f32,
    /// Rides on the camera, and is not turned by the lighting's rotation.
    pub follows_camera: bool,
}

/// How a material of `role` is finished.
#[derive(uniffi::Record)]
pub struct RoleFinish {
    pub role: MaterialRole,
    pub finish: Finish,
}

/// What a view builds of a lighting, but for how much of its panorama it
/// takes, which waits on the panorama (`studio_preset`).
#[derive(uniffi::Record)]
pub struct StudioLighting {
    /// Its JSON, every field written: what the other calls take.
    pub json: String,
    /// Names its panorama; empty when the panorama is black and the lamps
    /// alone light the badge.
    pub environment_key: String,
    /// Radians its panorama is turned about the vertical, counterclockwise
    /// seen from above.
    pub rotation: f32,
    pub finishes: Vec<RoleFinish>,
    pub lamps: Vec<StudioLamp>,
}

/// Reads a lighting, `exposure` EV brighter and turned `rotation` radians
/// more than it says.
#[uniffi::export]
pub fn studio_lighting(lighting: String, exposure: f32, rotation: f32) -> Result<StudioLighting, LusterError> {
    let mut s = studio_of(&lighting)?;
    s.exposure += if exposure.is_finite() { exposure } else { 0.0 };
    s.rotation += if rotation.is_finite() { rotation } else { 0.0 };
    let s = s.sanitized();
    let preset = s.preset(texture::SHOWCASE_RANGE);
    use badge::MaterialRole as R;
    let finishes = [R::Plated, R::GoldBack, R::Field, R::Art, R::Glaze]
        .into_iter()
        .map(|role| RoleFinish { role: role.into(), finish: style::finish(role, &preset).into() })
        .collect();
    let lamps = s
        .lamps
        .iter()
        .map(|lamp| {
            let [r, g, b] = lamp.color;
            // The way `Lamp::toward` turns it, as `Light` writes a turn.
            let pitch = -lamp.elevation;
            let yaw = if lamp.follows_camera { lamp.azimuth } else { lamp.azimuth + s.rotation };
            let (kind, intensity, [x, y, z], outer, inner) = match lamp.placement(s.rotation, 1.0) {
                studio::Placement::Directional { intensity, .. } => (LampKind::Directional, intensity, [0.0; 3], 0.0, 0.0),
                studio::Placement::Point { position, intensity } => (LampKind::Point, intensity, position, 0.0, 0.0),
                studio::Placement::Spot { position, intensity, outer, inner, .. } => {
                    (LampKind::Spot, intensity, position, outer, inner)
                }
            };
            StudioLamp {
                kind,
                color: Rgba { r, g, b, a: 1.0 },
                intensity,
                position: Direction { x, y, z },
                pitch,
                yaw,
                outer,
                inner,
                follows_camera: lamp.follows_camera,
            }
        })
        .collect();
    Ok(StudioLighting {
        json: s.to_json(),
        environment_key: if s.has_environment() { format!("{:016x}", s.environment_key()) } else { String::new() },
        rotation: s.rotation,
        finishes,
        lamps,
    })
}

/// What a lighting (its JSON) is worth to a renderer, its panorama stored at
/// `range` (`StudioEnvironment::range`).
#[uniffi::export]
pub fn studio_preset(lighting: String, range: f32) -> Result<LightingPreset, LusterError> {
    let p = studio_of(&lighting)?.preset(range);
    Ok(LightingPreset {
        environment: p.environment,
        lux: p.lux,
        ibl_exponent: p.ibl_exponent,
        filament_lux: p.filament_lux,
        filament_environment_lux: p.filament_environment_lux,
    })
}

/// A lighting's panorama (equirectangular), and the radiance its brightest
/// byte stands for. Painted once while it is among the last few asked for,
/// the showcase's for good; tens of milliseconds otherwise. Call it off the
/// main thread.
#[derive(uniffi::Record)]
pub struct StudioEnvironment {
    pub key: String,
    pub range: f32,
    pub panorama: Texture,
}

#[uniffi::export]
pub fn studio_environment(lighting: String) -> Result<StudioEnvironment, LusterError> {
    let s = studio_of(&lighting)?;
    let painted = texture::environment(&s);
    let t = &painted.texture;
    Ok(StudioEnvironment {
        key: format!("{:016x}", painted.key),
        range: painted.range,
        panorama: Texture { width: t.width, height: t.height, rgba: t.rgba.clone() },
    })
}

/// Linear RGB in little-endian half floats, `size` square: `levels` levels one
/// after another, each half as wide as the one before and six faces in the
/// order +X, -X, +Y, -Y, +Z, -Z, with no padding.
#[derive(uniffi::Record)]
pub struct Cubemap {
    pub size: u32,
    pub levels: u32,
    pub rgb16f: Vec<u8>,
}

impl From<prefilter::Cubemap> for Cubemap {
    fn from(c: prefilter::Cubemap) -> Self {
        Cubemap { size: c.size, levels: c.levels, rgb16f: c.rgb16f }
    }
}

/// A lighting's panorama as Filament takes it: what a surface reflects, a
/// level for each roughness, and what a diffuse one receives, one level.
#[derive(uniffi::Record)]
pub struct StudioCubemaps {
    pub key: String,
    pub range: f32,
    pub reflections: Cubemap,
    pub irradiance: Cubemap,
}

/// Painted as `studio_environment` is, and turned into cubemaps each call:
/// call it off the main thread. `reflections`, their width, is a power of two.
#[uniffi::export]
pub fn studio_cubemaps(lighting: String, reflections: u32, irradiance: u32) -> Result<StudioCubemaps, LusterError> {
    let s = studio_of(&lighting)?;
    let painted = texture::environment(&s);
    Ok(StudioCubemaps {
        key: format!("{:016x}", painted.key),
        range: painted.range,
        reflections: prefilter::prefiltered(&texture::environment_cubemap(&s, reflections)).into(),
        irradiance: prefilter::linear(&texture::environment_irradiance(&s, irradiance)).into(),
    })
}

/// The camera Filament exposes the studio with, whatever the lighting.
#[derive(uniffi::Record)]
pub struct FilamentCalibration {
    /// The camera's exposure: aperture (f-stops), shutter speed (seconds)
    /// and sensitivity (ISO).
    pub aperture: f32,
    pub shutter: f32,
    pub sensitivity: f32,
}

#[uniffi::export]
pub fn filament_calibration() -> FilamentCalibration {
    let f = style::FILAMENT;
    FilamentCalibration {
        aperture: f.aperture,
        shutter: f.shutter,
        sensitivity: f.sensitivity,
    }
}

#[derive(uniffi::Record)]
pub struct Camera {
    /// Vertical field of view, degrees.
    pub fov: f32,
    pub distance: f32,
}

#[uniffi::export]
pub fn studio_camera() -> Camera {
    Camera { fov: style::CAMERA_FOV, distance: style::CAMERA_DISTANCE }
}

/// The camera's vertical field of view, degrees, for a badge `width` by
/// `height` across in a view `aspect` wide over tall.
#[uniffi::export]
pub fn field_of_view(width: f32, height: f32, aspect: f32) -> f32 {
    style::field_of_view(width, height, aspect)
}

/// How one of the badge's materials is finished under a lighting.
#[derive(uniffi::Record)]
pub struct Finish {
    pub metallic: f32,
    pub roughness: f32,
    /// How much a dielectric reflects, as a part of glass's 4% head on:
    /// glTF's `KHR_materials_specular` factor. Metal takes no notice of it.
    pub specular: f32,
    /// Coloured by the metal the badge is plated in, rather than by the
    /// material's own colour.
    pub plated: bool,
    /// What Filament is given in place of `roughness`: its image-based
    /// light blurs a reflection more than RealityKit's at the same value.
    pub filament_roughness: f32,
}

impl From<style::Finish> for Finish {
    fn from(f: style::Finish) -> Self {
        Self {
            metallic: f.metallic,
            roughness: f.roughness,
            specular: f.specular,
            plated: f.plated,
            filament_roughness: f.filament_roughness,
        }
    }
}

/// The roughness Filament gives the reverse in place of its finish's, by
/// how squarely it faces the camera, 1 head on and 0 edge on: its finish's
/// `filament_roughness` head on, going over to its `roughness` edge on.
#[uniffi::export]
pub fn filament_back_roughness(head_on: f32, edge_on: f32, facing: f32) -> f32 {
    style::reverse_roughness(head_on, edge_on, facing)
}

#[derive(uniffi::Record)]
pub struct Direction {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

/// Which way a lamp shines, right-handed and y up.
#[uniffi::export]
pub fn light_direction(pitch: f32, yaw: f32) -> Direction {
    let [x, y, z] = style::light_direction(pitch, yaw);
    Direction { x, y, z }
}

/// How the badge answers a drag, the same on every platform.
#[derive(uniffi::Record)]
pub struct Handling {
    /// Radians per point dragged.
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

#[uniffi::export]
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
#[derive(uniffi::Record)]
pub struct Look {
    pub zoom: f32,
    pub x: f32,
    pub y: f32,
}

/// Brings the badge `zoom` times closer with the point of its frame at
/// `point_x`, `point_y` seen at `at_x`, `at_y` in the view (fractions of it
/// from its middle, y down), as near as the frame lets it.
#[uniffi::export]
pub fn look(zoom: f32, point_x: f32, point_y: f32, at_x: f32, at_y: f32) -> Look {
    let l = style::look(zoom, [point_x, point_y], [at_x, at_y]);
    Look { zoom: l.zoom, x: l.x, y: l.y }
}

/// How far a flick carries the badge over a frame, and the spin it is left with.
#[derive(uniffi::Record)]
pub struct Coast {
    pub turn: f32,
    pub velocity: f32,
}

/// How a view brings a new badge on.
#[derive(uniffi::Enum, Clone, Copy)]
pub enum Entrance {
    None,
    SpinLeft,
    SpinRight,
    FlipUp,
    FlipDown,
}

/// How far an entrance has the badge from its pose, radians: a flip about its
/// own x, turned last, and a spin to add to the pose's.
#[derive(uniffi::Record)]
pub struct Turn {
    pub flip: f32,
    pub spin: f32,
}

/// How far from its pose the entrance `kind` has the badge at `progress`,
/// from 0 as it begins to 1 as it ends.
#[uniffi::export]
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
#[uniffi::export]
pub fn coast(velocity: f32, dt: f32) -> Coast {
    let (turn, velocity) = style::coast(velocity, dt);
    Coast { turn, velocity }
}

/// RGBA8, sRGB-encoded, rows top to bottom.
#[derive(uniffi::Record)]
pub struct Texture {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// The panorama the badge reflects (equirectangular): the showcase's. Takes a
/// few milliseconds: call it off the main thread and keep the result.
#[uniffi::export]
pub fn showcase_environment() -> Texture {
    let t = texture::showcase_environment();
    Texture { width: t.width, height: t.height, rgba: t.rgba }
}

/// The badge's reverse: a tangent-space normal map of sandblasted metal.
/// The same for every badge, so a renderer makes it once and keeps it.
#[uniffi::export]
pub fn sandblast() -> Texture {
    let t = texture::sandblast();
    Texture { width: t.width, height: t.height, rgba: t.rgba }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_lamps_lighting_turns_its_lamps_as_it_always_has() {
        let off = studio_lighting("off".into(), 0.0, 0.0).unwrap();
        assert_eq!(off.environment_key, "");
        let preset = style::preset(style::Lighting::Off);
        for (lamp, light) in off.lamps.iter().zip(style::lights()) {
            assert!(matches!(lamp.kind, LampKind::Directional));
            assert_eq!((lamp.pitch, lamp.yaw), (light.pitch, light.yaw));
            assert_eq!((lamp.color.r, lamp.color.g, lamp.color.b), (light.color.r, light.color.g, light.color.b));
            assert_eq!(lamp.intensity, style::lamp(light.role, &preset));
            assert_eq!(lamp.follows_camera, light.role == style::LightRole::Headlight);
        }
    }

    #[test]
    fn the_two_lightings_give_what_their_presets_always_have() {
        for (name, lighting) in [("showcase", style::Lighting::Showcase), ("off", style::Lighting::Off)] {
            let studio = studio_lighting(name.into(), 0.0, 0.0).unwrap();
            let range = if studio.environment_key.is_empty() {
                texture::SHOWCASE_RANGE
            } else {
                studio_environment(studio.json.clone()).unwrap().range
            };
            let (a, b) = (studio_preset(studio.json.clone(), range).unwrap(), style::preset(lighting));
            assert_eq!(
                (a.lux, a.ibl_exponent, a.environment, a.filament_lux, a.filament_environment_lux),
                (b.lux, b.ibl_exponent, b.environment, b.filament_lux, b.filament_environment_lux)
            );
            for f in &studio.finishes {
                let old = style::finish(f.role.into(), &b);
                assert_eq!(
                    (f.finish.metallic, f.finish.roughness, f.finish.specular, f.finish.plated, f.finish.filament_roughness),
                    (old.metallic, old.roughness, old.specular, old.plated, old.filament_roughness)
                );
                if matches!(f.role, MaterialRole::GoldBack) {
                    for facing in [0.0, 0.3, 1.0] {
                        assert_eq!(
                            filament_back_roughness(f.finish.filament_roughness, f.finish.roughness, facing),
                            style::filament_back_roughness(&b, facing)
                        );
                    }
                }
            }
        }
        assert_eq!(
            studio_lighting("showcase".into(), 0.0, 0.0).unwrap().json,
            studio_lighting(lighting_json("showcase".into()).unwrap(), 0.0, 0.0).unwrap().json
        );
    }

    #[test]
    fn the_showcase_s_cubemaps_are_its_faces_blurred() {
        let cubemaps = studio_cubemaps("showcase".into(), 32, 8).unwrap();
        assert_eq!(cubemaps.reflections.rgb16f, prefilter::prefiltered(&texture::showcase_cubemap(32)).rgb16f);
        assert_eq!(cubemaps.irradiance.rgb16f, prefilter::linear(&texture::showcase_irradiance(8)).rgb16f);
        assert_eq!(cubemaps.range, texture::SHOWCASE_RANGE);
        assert_eq!(cubemaps.key, studio_lighting("showcase".into(), 0.0, 0.0).unwrap().environment_key);
    }

    #[test]
    fn what_is_no_lighting_is_refused() {
        assert!(matches!(lighting_json("{".into()), Err(LusterError::InvalidLighting { .. })));
        assert!(matches!(studio_lighting(r#"{"version":9}"#.into(), 0.0, 0.0), Err(LusterError::InvalidLighting { .. })));
    }
}
