//! A studio a badge is shown in: the panels its metal reflects, the lamps
//! that shade it, the dark round them, and how its surfaces are finished.
//!
//! `Studio::showcase()` and `Studio::off()` are the two lightings the engine
//! has always had, written out as data; an app can start from either and
//! move, add or take away lights, or build a studio of its own. Every
//! renderer is given what it needs from here (`preset`, `Lamp::placement`,
//! `texture::environment`), so a studio looks the same on every platform.
//!
//! Angles are radians. An azimuth is measured round from the camera's side
//! (+z) toward +x, the camera's right; an elevation up from the horizon.
//! `rotation` turns the whole studio about the vertical axis, counterclockwise
//! seen from above, as a positive auto-rotation turns the badge.

use serde::{Deserialize, Serialize};

use crate::math;
use crate::style::{self, LightingPreset};

/// The JSON a studio is written in, and the newest one this engine reads.
pub const STUDIO_VERSION: u32 = 1;

/// The most panels a studio paints: painting costs every pixel each one.
pub const MAX_PANELS: usize = 32;
/// The most lamps a studio lights with: RealityKit draws eight lights at most.
pub const MAX_LAMPS: usize = 8;
/// The most stops the surround is graded through.
pub const MAX_SURROUND_STOPS: usize = 8;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Studio {
    /// The lights the badge reflects, painted into its panorama.
    pub panels: Vec<Panel>,
    /// The lights that shade it.
    pub lamps: Vec<Lamp>,
    /// What the panorama is where no panel is, floor to ceiling.
    pub surround: Vec<Stop>,
    pub surfaces: Surfaces,
    /// Stops of light over the whole studio: +1 is twice as bright.
    pub exposure: f32,
    /// Radians about the vertical axis, panels and lamps alike, but for a
    /// lamp that follows the camera.
    pub rotation: f32,
}

/// A light in the panorama as the badge sees it: a flat panel facing the
/// badge, so it keeps its shape wherever it hangs, rather than a shape drawn
/// on the panorama and stretched toward the poles.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Panel {
    /// Where its centre is.
    pub azimuth: f32,
    pub elevation: f32,
    /// How wide and tall it looks from the badge, as angles.
    pub width: f32,
    pub height: f32,
    /// How far it is turned about its centre.
    #[serde(default)]
    pub roll: f32,
    #[serde(default)]
    pub shape: Shape,
    /// How far either side of its edge it fades, as a part of its half-size.
    #[serde(default = "Panel::default_softness")]
    pub softness: f32,
    /// Its colour, 0 to 1 a channel; how bright it is is `intensity`.
    #[serde(default = "white")]
    pub color: [f32; 3],
    /// Its radiance, in the studio's units: the showcase's softbox overhead
    /// is 7.5, its strips 3.5 to 8, its tent 0.1.
    pub intensity: f32,
    /// What its radiance is multiplied by at its top and at its bottom.
    #[serde(default = "Panel::default_falloff")]
    pub falloff: [f32; 2],
}

/// The shape of a panel: an ellipse, or a rectangle with its corners
/// rounded a lot or a little (a superellipse of degree 2, 4 or 8).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Shape {
    Ellipse,
    Rounded,
    #[default]
    Rectangle,
}

/// A lamp: a directional light, or with a `distance` a point light, or with
/// a `cone` as well a spot aimed at the badge.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Lamp {
    /// Where the light comes from.
    pub azimuth: f32,
    pub elevation: f32,
    #[serde(default = "white")]
    pub color: [f32; 3],
    /// How bright it is at the badge's centre, in the studio's units: the
    /// lamps' lighting has a key of 110 and a fill of 60.
    pub intensity: f32,
    /// How far from the badge's centre it stands, in lengths of the badge's
    /// longer side. None: so far that its light is parallel.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub distance: Option<f32>,
    /// The half-angle of a spot's cone. Needs a distance.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cone: Option<f32>,
    /// How much of the cone fades to its edge.
    #[serde(default = "Lamp::default_cone_softness")]
    pub cone_softness: f32,
    /// Rides on the camera, placed by the camera's view rather than the
    /// studio's, and not turned by `rotation`.
    #[serde(default)]
    pub follows_camera: bool,
}

/// The surround's colour at an elevation; between stops it is graded.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Stop {
    pub elevation: f32,
    pub color: [f32; 3],
}

/// How the badge's surfaces are finished under a studio.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Surfaces {
    /// Polished gold and glassy enamel, for a studio of panels.
    #[default]
    Polished,
    /// Rough everywhere, nothing that shines, for a studio of lamps.
    Matte,
}

/// Why a studio's JSON could not be read.
#[derive(Clone, Debug, thiserror::Error, PartialEq, Eq)]
pub enum StudioError {
    #[error("the lighting could not be read: {0}")]
    Invalid(String),
    #[error("the lighting is version {0}, newer than this engine reads")]
    Version(u32),
}

fn white() -> [f32; 3] {
    [1.0, 1.0, 1.0]
}

impl Panel {
    fn default_softness() -> f32 {
        0.25
    }

    fn default_falloff() -> [f32; 2] {
        [1.0, 1.0]
    }
}

impl Lamp {
    fn default_cone_softness() -> f32 {
        0.2
    }
}

/// What a panel left out of JSON takes: a small white softbox straight
/// ahead, as bright as the showcase's dimmest strip.
impl Default for Panel {
    fn default() -> Self {
        Self {
            azimuth: 0.0,
            elevation: 0.0,
            width: 0.5,
            height: 0.5,
            roll: 0.0,
            shape: Shape::default(),
            softness: Self::default_softness(),
            color: white(),
            intensity: 3.5,
            falloff: Self::default_falloff(),
        }
    }
}

/// And a lamp: a white directional light from straight ahead, as bright as
/// the lamps' lighting's key.
impl Default for Lamp {
    fn default() -> Self {
        Self {
            azimuth: 0.0,
            elevation: 0.0,
            color: white(),
            intensity: 110.0,
            distance: None,
            cone: None,
            cone_softness: Self::default_cone_softness(),
            follows_camera: false,
        }
    }
}

impl Default for Stop {
    fn default() -> Self {
        Self { elevation: 0.0, color: [0.0; 3] }
    }
}

impl Default for Studio {
    /// No lights: a dark room, polished, which a studio built from nothing
    /// starts as.
    fn default() -> Self {
        Self {
            panels: Vec::new(),
            lamps: Vec::new(),
            surround: showcase_surround(),
            surfaces: Surfaces::Polished,
            exposure: 0.0,
            rotation: 0.0,
        }
    }
}

fn deg(d: f32) -> f32 {
    d.to_radians()
}

#[allow(clippy::too_many_arguments)]
fn panel(
    azimuth: f32,
    elevation: f32,
    width: f32,
    height: f32,
    roll: f32,
    shape: Shape,
    softness: f32,
    color: [f32; 3],
    intensity: f32,
    falloff: [f32; 2],
) -> Panel {
    Panel {
        azimuth: deg(azimuth),
        elevation: deg(elevation),
        width: deg(width),
        height: deg(height),
        roll: deg(roll),
        shape,
        softness,
        color,
        intensity,
        falloff,
    }
}

/// The showcase's surround by elevation, floor to ceiling: all but black,
/// which is what gives the metal its edges.
fn showcase_surround() -> Vec<Stop> {
    [
        (-90.0, [0.012, 0.010, 0.008]),
        (-25.0, [0.014, 0.013, 0.012]),
        (0.0, [0.008, 0.008, 0.009]),
        (35.0, [0.014, 0.014, 0.016]),
        (90.0, [0.035, 0.035, 0.038]),
    ]
    .map(|(elevation, color)| Stop { elevation: deg(elevation), color })
    .to_vec()
}

impl Studio {
    /// A product photographer's studio for a glossy badge, lit by its
    /// panorama alone.
    ///
    /// A flat face reflects one direction, so what a badge looks like is
    /// mostly which part of the room its face points at, and the room is laid
    /// out by those directions. At rest the face looks down and to the left of
    /// the camera, about 40° round and 12° down, and a drag swings that across
    /// the whole front.
    ///
    /// Enamel and the metal round it face the same way and see the same light,
    /// and metal reflects twenty times what enamel does: what makes the metal
    /// bright hazes dark enamel over. So the front, where a face points, is
    /// kept dim, and the enamel's colour comes from where a face seldom points:
    /// a large softbox overhead and two more high up either side. What the
    /// front does hold is shaped. Narrow strips stand at the angles a face
    /// turns through, so glossy enamel catches one as a band of sheen crossing
    /// it rather than a wash, with a thin one leaning across where the face
    /// points at rest; a scrim round the camera, bright at the top and dark at
    /// the bottom, grades a face seen head on; a card low down catches one
    /// tipped toward the viewer, and a faint tent keeps metal plated in the
    /// art's colours from going black wherever it points. Strips far round
    /// either side line the rim.
    pub fn showcase() -> Self {
        use Shape::*;
        let panels = vec![
            // Overhead, and high up either side: most of what the enamel's
            // colour is lit by.
            panel(0.0, 60.0, 120.0, 50.0, 0.0, Rectangle, 0.25, [1.0, 0.98, 0.96], 7.5, [0.6, 1.0]),
            panel(-105.0, 35.0, 50.0, 50.0, 0.0, Rounded, 0.5, [1.0, 0.97, 0.93], 2.0, [1.0, 1.0]),
            panel(105.0, 35.0, 50.0, 50.0, 0.0, Rounded, 0.5, [0.97, 0.98, 1.0], 2.0, [1.0, 1.0]),
            // The tent: a faint fill over the whole front.
            panel(0.0, 0.0, 150.0, 120.0, 0.0, Ellipse, 0.6, [1.0, 0.98, 0.96], 0.1, [1.0, 1.0]),
            // The scrim round the camera, bright at the top and dark at the bottom.
            panel(0.0, 10.0, 38.0, 36.0, 0.0, Rounded, 0.45, [1.0, 0.98, 0.95], 1.0, [1.4, 0.15]),
            // The stripe the face crosses at rest.
            panel(-44.0, -8.0, 4.5, 70.0, 22.0, Rectangle, 0.3, [1.0, 0.98, 0.95], 3.5, [1.0, 1.0]),
            // Strips to the left and the right, the right ones a shade cooler.
            panel(-78.0, 0.0, 13.0, 75.0, 0.0, Rectangle, 0.25, [1.0, 0.97, 0.93], 6.0, [1.0, 0.55]),
            panel(38.0, 2.0, 12.0, 70.0, -10.0, Rectangle, 0.3, [0.97, 0.98, 1.0], 5.0, [1.0, 0.5]),
            panel(82.0, 4.0, 10.0, 80.0, 0.0, Rectangle, 0.25, [0.96, 0.98, 1.0], 6.0, [1.0, 1.0]),
            // Far round either side, for the rim.
            panel(125.0, 6.0, 7.0, 80.0, 0.0, Rectangle, 0.2, [0.95, 0.97, 1.0], 8.0, [1.0, 1.0]),
            panel(-128.0, 10.0, 7.0, 70.0, 0.0, Rectangle, 0.2, [1.0, 0.96, 0.9], 6.0, [1.0, 1.0]),
            // The card below, and a little warmth off the floor.
            panel(0.0, -38.0, 110.0, 26.0, 0.0, Rectangle, 0.5, [1.0, 0.95, 0.88], 0.4, [1.0, 0.4]),
            panel(0.0, -70.0, 120.0, 40.0, 0.0, Ellipse, 0.6, [0.6, 0.45, 0.3], 0.1, [1.0, 1.0]),
        ];
        Self { panels, ..Self::default() }
    }

    /// For looking at a badge's shape rather than at the badge: lamps alone,
    /// no panorama, and every surface a rough dielectric, so that nothing
    /// shines and every facet shows by how it faces the light.
    pub fn off() -> Self {
        let lamp = |azimuth: f32, elevation: f32, color: [f32; 3], intensity: f32, follows_camera: bool| Lamp {
            azimuth,
            elevation,
            color,
            intensity,
            distance: None,
            cone: None,
            cone_softness: Lamp::default_cone_softness(),
            follows_camera,
        };
        let lamps = vec![
            // Warm key from above.
            lamp(0.4, 0.5, [1.0, 0.96, 0.9], 110.0, false),
            // Cool fill from the far side.
            lamp(-0.9, 0.15, [0.88, 0.92, 1.0], 60.0, false),
            // Warm light on the reverse.
            lamp(std::f32::consts::PI - 0.4, 0.3, [1.0, 0.93, 0.85], 60.0, false),
            // On the camera, carrying the even light no renderer here has:
            // 90 of its own and half the ambient's 900.
            lamp(0.0, 0.0, [1.0, 0.97, 0.92], 90.0 + 900.0 * 0.5, true),
        ];
        Self { panels: Vec::new(), lamps, surround: Vec::new(), surfaces: Surfaces::Matte, exposure: 0.0, rotation: 0.0 }
    }

    /// The studio as JSON, which every platform reads alike.
    pub fn to_json(&self) -> String {
        #[derive(Serialize)]
        struct Versioned<'a> {
            version: u32,
            #[serde(flatten)]
            studio: &'a Studio,
        }
        serde_json::to_string(&Versioned { version: STUDIO_VERSION, studio: self })
            .expect("a studio is plain numbers")
    }

    /// A studio from its JSON, kept to the ranges a studio can hold.
    /// Anything left out takes its default; anything unknown is passed over.
    pub fn from_json(json: &str) -> Result<Self, StudioError> {
        let value: serde_json::Value = serde_json::from_str(json).map_err(|e| StudioError::Invalid(e.to_string()))?;
        let version = match value.get("version") {
            None => STUDIO_VERSION,
            Some(v) => v
                .as_u64()
                .and_then(|v| u32::try_from(v).ok())
                .ok_or_else(|| StudioError::Invalid("version is not a whole number".into()))?,
        };
        if version > STUDIO_VERSION {
            return Err(StudioError::Version(version));
        }
        let studio: Studio = serde_json::from_value(value).map_err(|e| StudioError::Invalid(e.to_string()))?;
        Ok(studio.sanitized())
    }

    /// The studio kept to what it can hold: counts capped, every number in
    /// its range, and anything not a number put back to its default.
    pub fn sanitized(&self) -> Self {
        let panels = self.panels.iter().take(MAX_PANELS).map(Panel::sanitized).collect();
        let lamps = self.lamps.iter().take(MAX_LAMPS).map(Lamp::sanitized).collect();
        let mut surround: Vec<Stop> = self
            .surround
            .iter()
            .map(|s| Stop { elevation: clamp(s.elevation, -std::f32::consts::FRAC_PI_2, std::f32::consts::FRAC_PI_2, 0.0), color: colour(s.color) })
            .collect();
        // In order of elevation; of two at one elevation, the later stands.
        surround.reverse();
        surround.sort_by(|a, b| a.elevation.total_cmp(&b.elevation));
        surround.dedup_by(|a, b| a.elevation == b.elevation);
        surround.truncate(MAX_SURROUND_STOPS);
        Self {
            panels,
            lamps,
            surround,
            surfaces: self.surfaces,
            exposure: clamp(self.exposure, -5.0, 5.0, 0.0),
            rotation: if self.rotation.is_finite() { self.rotation } else { 0.0 },
        }
    }

    /// Whether anything in the panorama gives light. A studio whose panorama
    /// is black is lit by its lamps alone, and renderers leave the panorama
    /// out rather than reflect nothing.
    pub fn has_environment(&self) -> bool {
        let studio = self.sanitized();
        let lit = |c: &[f32; 3]| c.iter().any(|&v| v > 0.0);
        studio.panels.iter().any(|p| p.intensity > 0.0 && lit(&p.color) && p.falloff.iter().any(|&f| f > 0.0))
            || studio.surround.iter().any(|s| lit(&s.color))
    }

    /// What the panorama is painted from, as a number: studios with equal
    /// keys have the same panorama, whatever their lamps, surfaces, exposure
    /// or rotation. The same on every platform.
    pub fn environment_key(&self) -> u64 {
        let studio = self.sanitized();
        let mut h = Fnv::new();
        for p in &studio.panels {
            h.floats(&[p.azimuth, p.elevation, p.width, p.height, p.roll, p.softness, p.intensity]);
            h.floats(&p.color);
            h.floats(&p.falloff);
            h.byte(p.shape as u8);
        }
        h.byte(0xff);
        for s in &studio.surround {
            h.floats(&[s.elevation]);
            h.floats(&s.color);
        }
        h.0
    }

    /// What every renderer needs of the studio in its own units.
    ///
    /// `range` is what the panorama's brightest byte stands for
    /// (`texture::Environment::range`): a panorama brighter than the
    /// showcase's is stored darker, and given back here.
    pub fn preset(&self, range: f32) -> LightingPreset {
        let studio = self.sanitized();
        let showcase = style::SHOWCASE_CALIBRATION;
        let off = style::OFF_CALIBRATION;
        let exposure = math::powf(2.0, studio.exposure);
        let stored = range / crate::texture::SHOWCASE_RANGE;
        let (environment, ibl_exponent, filament_environment_lux, scene_environment) = if studio.has_environment() {
            (
                showcase.environment * exposure * stored,
                showcase.ibl_exponent + studio.exposure + math::log2(stored),
                showcase.filament_environment_lux * exposure * stored,
                showcase.scene_environment,
            )
        } else {
            (off.environment, off.ibl_exponent, off.filament_environment_lux, off.scene_environment)
        };
        let (lux, filament_lux, scene_lux) = if studio.lamps.is_empty() {
            (showcase.lux, showcase.filament_lux, showcase.scene_lux)
        } else {
            (off.lux * exposure, off.filament_lux * exposure, off.scene_lux * exposure)
        };
        let finish = match studio.surfaces {
            Surfaces::Polished => showcase,
            Surfaces::Matte => off,
        };
        LightingPreset {
            environment,
            lux,
            ibl_exponent,
            filament_lux,
            filament_environment_lux,
            filament_gold_roughness: finish.filament_gold_roughness,
            filament_back_roughness: finish.filament_back_roughness,
            scene_lux,
            scene_environment,
            key: 0.0,
            fill: 0.0,
            back: 0.0,
            headlight: 0.0,
            ambient: 0.0,
            gold_metalness: finish.gold_metalness,
            gold_roughness: finish.gold_roughness,
            enamel_roughness: finish.enamel_roughness,
            art_roughness: finish.art_roughness,
            back_roughness: finish.back_roughness,
            enamel_specular: finish.enamel_specular,
        }
    }
}

impl Panel {
    fn sanitized(&self) -> Self {
        Self {
            azimuth: clamp(self.azimuth, -1e4, 1e4, 0.0),
            elevation: clamp(self.elevation, -std::f32::consts::FRAC_PI_2, std::f32::consts::FRAC_PI_2, 0.0),
            width: clamp(self.width, 0.01, 3.0, 0.5),
            height: clamp(self.height, 0.01, 3.0, 0.5),
            roll: clamp(self.roll, -1e4, 1e4, 0.0),
            shape: self.shape,
            softness: clamp(self.softness, 0.0, 1.0, Self::default_softness()),
            color: colour(self.color),
            intensity: clamp(self.intensity, 0.0, 1000.0, 0.0),
            falloff: self.falloff.map(|f| clamp(f, 0.0, 4.0, 1.0)),
        }
    }
}

impl Lamp {
    fn sanitized(&self) -> Self {
        let distance = self.distance.map(|d| clamp(d, 0.6, 50.0, 3.0));
        Self {
            azimuth: clamp(self.azimuth, -1e4, 1e4, 0.0),
            elevation: clamp(self.elevation, -std::f32::consts::FRAC_PI_2, std::f32::consts::FRAC_PI_2, 0.0),
            color: colour(self.color),
            intensity: clamp(self.intensity, 0.0, 1000.0, 0.0),
            distance,
            // A spot stands somewhere: without a distance it is a plain lamp.
            cone: distance.and(self.cone.map(|c| clamp(c, 0.02, 1.5, 0.5))),
            cone_softness: clamp(self.cone_softness, 0.0, 1.0, Self::default_cone_softness()),
            follows_camera: self.follows_camera,
        }
    }

    /// The unit vector toward where the light comes from, turned by the
    /// studio's `rotation` unless the lamp rides on the camera, in which case
    /// it is in the camera's own space.
    pub fn toward(&self, rotation: f32) -> [f32; 3] {
        let azimuth = if self.follows_camera { self.azimuth } else { self.azimuth + rotation };
        let (se, ce) = (math::sin(self.elevation), math::cos(self.elevation));
        [ce * math::sin(azimuth), se, ce * math::cos(azimuth)]
    }

    /// Where and how a renderer puts the lamp, for a badge `size` across its
    /// longer side, in the renderer's own units.
    pub fn placement(&self, rotation: f32, size: f32) -> Placement {
        let lamp = self.sanitized();
        let toward = lamp.toward(if rotation.is_finite() { rotation } else { 0.0 });
        let shining = toward.map(|v| -v);
        match lamp.distance {
            None => Placement::Directional { direction: shining, intensity: lamp.intensity },
            Some(distance) => {
                let reach = distance * size;
                let position = toward.map(|v| v * reach);
                // Bright as asked at the badge's centre, for any distance.
                let intensity = lamp.intensity * reach * reach;
                match lamp.cone {
                    None => Placement::Point { position, intensity },
                    Some(cone) => Placement::Spot {
                        position,
                        direction: shining,
                        intensity,
                        outer: cone,
                        inner: cone * (1.0 - lamp.cone_softness),
                    },
                }
            }
        }
    }
}

/// A lamp as a renderer builds it. Directions and positions are in the
/// engine's right-handed, y-up space with the badge at the origin, or the
/// camera's for a lamp that follows it. Intensities are in the studio's
/// units, which each renderer scales as it does any lamp's (`lux`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Placement {
    /// Shines along `direction`.
    Directional { direction: [f32; 3], intensity: f32 },
    /// Falls off with the square of the distance from `position`; its
    /// intensity is what it gives at one unit.
    Point { position: [f32; 3], intensity: f32 },
    /// A point light narrowed to a cone about `direction`, full inside
    /// `inner` and gone at `outer`, both half-angles.
    Spot { position: [f32; 3], direction: [f32; 3], intensity: f32, outer: f32, inner: f32 },
}

fn clamp(v: f32, lo: f32, hi: f32, otherwise: f32) -> f32 {
    if v.is_finite() { v.clamp(lo, hi) } else { otherwise }
}

fn colour(c: [f32; 3]) -> [f32; 3] {
    c.map(|v| clamp(v, 0.0, 1.0, 1.0))
}

/// FNV-1a: small, and the same on every platform.
struct Fnv(u64);

impl Fnv {
    fn new() -> Self {
        Self(0xcbf2_9ce4_8422_2325)
    }

    fn byte(&mut self, b: u8) {
        self.0 = (self.0 ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3);
    }

    fn floats(&mut self, values: &[f32]) {
        for v in values {
            // -0 and 0 paint alike.
            let v = if *v == 0.0 { 0.0f32 } else { *v };
            for b in v.to_bits().to_le_bytes() {
                self.byte(b);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_two_lightings_read_back_from_their_json_unchanged() {
        for studio in [Studio::showcase(), Studio::off()] {
            let json = studio.to_json();
            assert!(json.starts_with("{\"version\":1,"), "{json}");
            assert_eq!(Studio::from_json(&json).unwrap(), studio);
        }
    }

    #[test]
    fn what_json_leaves_out_takes_its_default() {
        let studio = Studio::from_json(r#"{"panels":[{"azimuth":0.5,"elevation":0.1,"width":0.2,"height":1,"intensity":4}],
            "lamps":[{"azimuth":0,"elevation":0.3,"intensity":50,"distance":2}],"somethingNew":true}"#)
            .unwrap();
        let p = studio.panels[0];
        assert_eq!((p.roll, p.shape, p.softness, p.color, p.falloff), (0.0, Shape::Rectangle, 0.25, [1.0; 3], [1.0, 1.0]));
        let l = studio.lamps[0];
        assert_eq!((l.distance, l.cone, l.cone_softness, l.follows_camera), (Some(2.0), None, 0.2, false));
        assert_eq!(studio.surround, Studio::default().surround);
        assert_eq!((studio.surfaces, studio.exposure, studio.rotation), (Surfaces::Polished, 0.0, 0.0));
    }

    #[test]
    fn a_panel_or_a_lamp_may_leave_out_anything() {
        let studio = Studio::from_json(r#"{"panels":[{"azimuth":0.5}],"lamps":[{}],"surround":[{"elevation":1}]}"#).unwrap();
        assert_eq!(studio.panels[0], Panel { azimuth: 0.5, ..Panel::default() });
        assert_eq!(studio.lamps[0], Lamp::default());
        assert_eq!(studio.surround, vec![Stop { elevation: 1.0, color: [0.0; 3] }]);
    }

    #[test]
    fn json_from_a_newer_engine_or_not_json_at_all_is_refused() {
        assert_eq!(Studio::from_json(r#"{"version":2}"#), Err(StudioError::Version(2)));
        assert!(matches!(Studio::from_json("{"), Err(StudioError::Invalid(_))));
        assert!(matches!(Studio::from_json(r#"{"panels":[{"azimuth":"left"}]}"#), Err(StudioError::Invalid(_))));
        assert_eq!(Studio::from_json("{}").unwrap(), Studio::default());
    }

    #[test]
    fn a_studio_is_kept_to_what_it_can_hold() {
        let wild = Panel { width: 9.0, softness: f32::NAN, intensity: -3.0, color: [2.0, -1.0, f32::INFINITY], ..Studio::showcase().panels[0] };
        let mut studio = Studio { panels: vec![wild; 40], exposure: 12.0, rotation: f32::NAN, ..Studio::off() };
        studio.lamps.extend([Lamp { cone: Some(0.3), ..studio.lamps[0] }; 9]);
        studio.surround = vec![
            Stop { elevation: 0.5, color: [0.1; 3] },
            Stop { elevation: -0.5, color: [0.2; 3] },
            Stop { elevation: 0.5, color: [0.3; 3] },
        ];
        let s = studio.sanitized();
        assert_eq!((s.panels.len(), s.lamps.len()), (MAX_PANELS, MAX_LAMPS));
        let p = s.panels[0];
        assert_eq!((p.width, p.softness, p.intensity, p.color), (3.0, 0.25, 0.0, [1.0, 0.0, 1.0]));
        assert_eq!((s.exposure, s.rotation), (5.0, 0.0));
        // A cone without a distance is no spot.
        assert_eq!(s.lamps[5].cone, None);
        assert_eq!(s.surround, vec![Stop { elevation: -0.5, color: [0.2; 3] }, Stop { elevation: 0.5, color: [0.3; 3] }]);
    }

    #[test]
    fn a_studio_built_in_code_is_kept_to_its_limits_too() {
        let wild = Panel { width: 9.0, softness: f32::NAN, ..Studio::showcase().panels[0] };
        let studio = Studio { panels: vec![wild; 40], exposure: f32::NAN, ..Studio::showcase() };
        let kept = studio.sanitized();
        assert_eq!(studio.environment_key(), kept.environment_key());
        assert_eq!(studio.preset(14.0), kept.preset(14.0));
        assert!(studio.preset(14.0).environment.is_finite());
        let lamp = Lamp { intensity: f32::NAN, distance: Some(500.0), cone: Some(9.0), ..Studio::off().lamps[0] };
        assert_eq!(lamp.placement(f32::NAN, 1.0), lamp.sanitized().placement(0.0, 1.0));
    }

    #[test]
    fn the_key_follows_the_panorama_and_nothing_else() {
        let showcase = Studio::showcase();
        let turned = Studio { rotation: 1.0, exposure: 2.0, lamps: Studio::off().lamps, surfaces: Surfaces::Matte, ..showcase.clone() };
        assert_eq!(turned.environment_key(), showcase.environment_key());
        let mut moved = showcase.clone();
        moved.panels[5].azimuth += 0.01;
        assert_ne!(moved.environment_key(), showcase.environment_key());
        assert_ne!(Studio::off().environment_key(), showcase.environment_key());
    }

    #[test]
    fn the_lamps_lighting_has_no_panorama() {
        assert!(!Studio::off().has_environment());
        assert!(Studio::showcase().has_environment());
        assert!(Studio::default().has_environment(), "the surround alone lights metal");
    }

    #[test]
    fn the_lamps_shine_as_they_always_have() {
        let off = Studio::off();
        for (lamp, light) in off.lamps.iter().zip(style::lights()) {
            let Placement::Directional { direction, .. } = lamp.placement(0.0, 1.0) else { panic!() };
            let [x, y, z] = style::light_direction(light.pitch, light.yaw);
            for (a, b) in direction.iter().zip([x, y, z]) {
                assert!((a - b).abs() < 1e-6, "{direction:?} {:?}", [x, y, z]);
            }
            assert_eq!(lamp.color, [light.color.r, light.color.g, light.color.b]);
        }
    }

    #[test]
    fn a_near_lamp_is_as_bright_at_the_badge_as_a_far_one() {
        let lamp = Lamp { distance: Some(2.0), ..Studio::off().lamps[0] };
        let Placement::Point { position, intensity } = lamp.placement(0.0, 1.5) else { panic!() };
        let r2: f32 = position.iter().map(|v| v * v).sum();
        assert!((intensity / r2 - lamp.intensity).abs() < 1e-3);
        let spot = Lamp { cone: Some(0.4), cone_softness: 0.25, ..lamp };
        let Placement::Spot { direction, outer, inner, .. } = spot.placement(0.0, 1.5) else { panic!() };
        assert_eq!((outer, inner), (0.4, 0.3));
        // Aimed at the badge.
        let toward = spot.toward(0.0);
        assert!(direction.iter().zip(toward).all(|(d, t)| (d + t).abs() < 1e-6));
    }

    #[test]
    fn rotation_turns_the_studio_but_not_the_camera() {
        let off = Studio::off();
        let key = off.lamps[0];
        let turned = key.toward(0.3);
        let moved = Lamp { azimuth: key.azimuth + 0.3, ..key }.toward(0.0);
        assert_eq!(turned, moved);
        let headlight = off.lamps[3];
        assert_eq!(headlight.toward(0.3), headlight.toward(0.0));
    }
}
