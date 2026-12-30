//! Generated textures: the showcase's panorama the metal reflects, the
//! reverse's grit, and the sheet a badge's painted faces are packed on.

use std::sync::{Arc, Mutex, OnceLock};

use crate::par::prelude::*;

use crate::math;
use crate::studio::{Panel, Shape, Studio};

/// RGBA8, rows top to bottom. Colour textures are sRGB-encoded; a normal map
/// holds its vectors as they are.
#[derive(Clone, Debug)]
pub struct Texture {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl Texture {
    /// The texture as a PNG, for writing into a glTF file.
    ///
    /// The settings are fixed, so that the same texture always makes the same
    /// bytes and an export can be compared with another byte for byte.
    pub fn png(&self) -> Vec<u8> {
        let mut out = Vec::new();
        {
            let mut encoder = png::Encoder::new(&mut out, self.width, self.height);
            encoder.set_color(png::ColorType::Rgba);
            encoder.set_depth(png::BitDepth::Eight);
            encoder.set_compression(png::Compression::Default);
            if let Ok(mut writer) = encoder.write_header() {
                let _ = writer.write_image_data(&self.rgba);
            }
        }
        out
    }
}

/// How bright the showcase's panorama is at full white. Its lights are
/// painted in radiance, the brightest at about twelve where two overlap,
/// and stored divided by this so that they fit an sRGB byte; `style::preset`
/// gives the exposure back. A byte of sRGB holds the lights and the all but
/// black surround alike: rendered from floats instead, the badge comes out
/// within two levels of it.
pub const SHOWCASE_RANGE: f32 = 14.0;

/// The showcase's panorama: the studio `Studio::showcase` describes.
///
/// Painted once for the process and copied out: every view, still and
/// cubemap is lit by the same one.
pub fn showcase_environment() -> Texture {
    showcase().texture.clone()
}

fn showcase() -> Arc<Environment> {
    static PAINTED: OnceLock<Arc<Environment>> = OnceLock::new();
    PAINTED.get_or_init(|| Arc::new(paint(&Studio::showcase()))).clone()
}

/// A studio's panorama, and what its brightest byte stands for.
#[derive(Clone, Debug)]
pub struct Environment {
    /// sRGB-encoded, 1024 by 512, laid out by longitude and latitude as the
    /// showcase's always has been.
    pub texture: Texture,
    /// The radiance a full byte stands for: `SHOWCASE_RANGE`, unless a
    /// panel is brighter than the showcase's lights, when the panorama is
    /// stored darker so that it fits and `Studio::preset` gives it back.
    pub range: f32,
    /// `Studio::environment_key` of the studio it was painted from.
    pub key: u64,
}

/// How many panoramas are kept, the most recently asked for.
const KEPT_ENVIRONMENTS: usize = 4;

/// A studio's panorama, painted once and kept while it is among the last
/// few asked for: views and stills in one studio share it. The showcase's is
/// kept for good.
pub fn environment(studio: &Studio) -> Arc<Environment> {
    // Kept to its limits however it was built, not only when read from JSON.
    let studio = &studio.sanitized();
    let key = studio.environment_key();
    if key == Studio::showcase().environment_key() {
        return showcase();
    }
    type Slot = Arc<OnceLock<Arc<Environment>>>;
    static KEPT: Mutex<Vec<(u64, Slot)>> = Mutex::new(Vec::new());
    let slot = {
        let mut kept = KEPT.lock().unwrap_or_else(|e| e.into_inner());
        let slot = match kept.iter().position(|(k, _)| *k == key) {
            Some(i) => kept.remove(i).1,
            None => Slot::default(),
        };
        kept.push((key, slot.clone()));
        if kept.len() > KEPT_ENVIRONMENTS {
            kept.remove(0);
        }
        slot
    };
    // Painted outside the lock; asked twice at once, it is painted once.
    slot.get_or_init(|| Arc::new(paint(studio))).clone()
}

/// A studio's panorama as a cubemap: six `size` square faces stacked in
/// one image, in the order +X, -X, +Y, -Y, +Z, -Z.
pub fn environment_cubemap(studio: &Studio, size: u32) -> Texture {
    cubemap(&environment(studio).texture, size)
}

/// What a diffuse surface receives in a studio, in the same layout.
pub fn environment_irradiance(studio: &Studio, size: u32) -> Texture {
    irradiance(&environment(studio).texture, size)
}

fn paint(studio: &Studio) -> Environment {
    crate::work::ready();
    let surround: Vec<(f32, [f32; 3])> = studio.surround.iter().map(|s| (s.elevation, s.color)).collect();

    let (w, h) = (1024usize, 512usize);
    let placed: Vec<Placed> = studio.panels.iter().map(Placed::new).collect();
    let columns: Vec<(f32, f32)> = (0..w)
        .map(|x| {
            let longitude = ((x as f32 + 0.5) / w as f32 - 0.5) * std::f32::consts::TAU;
            (math::sin(longitude), math::cos(longitude))
        })
        .collect();
    // Painted in radiance first: how bright the brightest light is decides
    // how it is stored.
    let mut light = vec![0f32; w * h * 3];
    light.par_chunks_mut(w * 3).enumerate().for_each(|(y, row)| {
        let theta = (y as f32 + 0.5) / h as f32 * std::f32::consts::PI;
        let (st, ct) = (math::sin(theta), math::cos(theta));
        let elevation = std::f32::consts::FRAC_PI_2 - theta;
        let base = graded(&surround, elevation);
        for (&(sl, cl), pixel) in columns.iter().zip(row.as_chunks_mut::<3>().0) {
            let d = [st * sl, ct, -st * cl];
            let mut c = base;
            for p in &placed {
                let a = p.cover(d);
                if a > 0.0 {
                    for (channel, light) in c.iter_mut().zip(p.light) {
                        *channel += light * a;
                    }
                }
            }
            *pixel = c;
        }
    });
    let brightest = light.iter().fold(0f32, |m, &v| m.max(v));
    let range = SHOWCASE_RANGE.max(brightest);
    let mut rgba = vec![0u8; w * h * 4];
    rgba.par_chunks_mut(w * 4).zip(light.par_chunks(w * 3)).for_each(|(row, light)| {
        for (pixel, c) in row.as_chunks_mut::<4>().0.iter_mut().zip(light.as_chunks::<3>().0) {
            for k in 0..3 {
                let encoded = crate::model::encoded((c[k] / range).clamp(0.0, 1.0));
                pixel[k] = (encoded * 255.0).round() as u8;
            }
            pixel[3] = 255;
        }
    });
    Environment { texture: Texture { width: w as u32, height: h as u32, rgba }, range, key: studio.environment_key() }
}

/// A panel worked out once: where it faces, its own axes, and its size as
/// the tangents it spans.
struct Placed<'a> {
    panel: &'a Panel,
    centre: [f32; 3],
    across: [f32; 3],
    up: [f32; 3],
    half: [f32; 2],
    light: [f32; 3],
}

impl<'a> Placed<'a> {
    fn new(panel: &'a Panel) -> Self {
        let (az, el) = (panel.azimuth, panel.elevation);
        let centre = [math::cos(el) * math::sin(az), math::sin(el), math::cos(el) * math::cos(az)];
        // Level: its horizontal axis lies in the horizon's plane.
        let across = normalized([centre[2], 0.0, -centre[0]]);
        let up = cross(centre, across);
        let (s, c) = libm::sincosf(panel.roll);
        let turned = |a: [f32; 3], b: [f32; 3], sa: f32, sb: f32| {
            [a[0] * sa + b[0] * sb, a[1] * sa + b[1] * sb, a[2] * sa + b[2] * sb]
        };
        let (across, up) = (turned(across, up, c, s), turned(across, up, -s, c));
        let half = [math::tan(panel.width / 2.0), math::tan(panel.height / 2.0)];
        let light = panel.color.map(|v| v * panel.intensity);
        Placed { panel, centre, across, up, half, light }
    }

    /// How much of the panel's light reaches along `d`: 1 inside it, fading
    /// to nothing across its edge, and graded top to bottom.
    fn cover(&self, d: [f32; 3]) -> f32 {
        let facing = dot(d, self.centre);
        if facing <= 1e-3 {
            return 0.0;
        }
        // Where `d` meets the panel's plane, in its own half-sizes.
        let x = dot(d, self.across) / facing / self.half[0];
        let y = dot(d, self.up) / facing / self.half[1];
        let p = self.panel;
        let reach = 1.0 + p.softness;
        if x.abs() >= reach || y.abs() >= reach {
            return 0.0;
        }
        // |(x, y)| in the panel's own norm, by square roots rather than
        // powers: exact, and cheap enough for every pixel.
        let (x2, y2) = (x * x, y * y);
        let r = match p.shape {
            Shape::Ellipse => (x2 + y2).sqrt(),
            Shape::Rounded => (x2 * x2 + y2 * y2).sqrt().sqrt(),
            Shape::Rectangle => {
                let (x4, y4) = (x2 * x2, y2 * y2);
                (x4 * x4 + y4 * y4).sqrt().sqrt().sqrt()
            }
        };
        let edge = 1.0 - smoothstep(1.0 - p.softness, reach, r);
        let t = ((y + 1.0) / 2.0).clamp(0.0, 1.0);
        edge * (p.falloff[1] + (p.falloff[0] - p.falloff[1]) * t)
    }
}

/// The colour at `elevation` of a surround graded between stops.
fn graded(stops: &[(f32, [f32; 3])], elevation: f32) -> [f32; 3] {
    match stops {
        [] => [0.0; 3],
        [only] => only.1,
        _ => {
            let at = stops.iter().position(|s| s.0 >= elevation).unwrap_or(stops.len() - 1).max(1);
            let (low, high) = (stops[at - 1], stops[at]);
            let t = ((elevation - low.0) / (high.0 - low.0)).clamp(0.0, 1.0);
            lerp3(low.1, high.1, t)
        }
    }
}

fn smoothstep(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn dot(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn cross(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}

fn normalized(v: [f32; 3]) -> [f32; 3] {
    let length = dot(v, v).sqrt();
    if length == 0.0 { [1.0, 0.0, 0.0] } else { [v[0] / length, v[1] / length, v[2] / length] }
}

/// The showcase's panorama as a cubemap: six `size` square faces stacked in
/// one image, in the order +X, -X, +Y, -Y, +Z, -Z.
///
/// A renderer that reflects a cubemap wants this and not the panorama, and
/// building it here means no baked file has to travel with the app. The
/// pixels stay sRGB-encoded, as the panorama's are.
pub fn showcase_cubemap(size: u32) -> Texture {
    cubemap(&showcase().texture, size)
}

/// What a diffuse surface receives from the showcase, in the same layout.
pub fn showcase_irradiance(size: u32) -> Texture {
    irradiance(&showcase().texture, size)
}

fn cubemap(panorama: &Texture, size: u32) -> Texture {
    let size = size.max(1) as usize;
    let mut rgba = vec![0u8; size * size * 6 * 4];
    // A row of the stack at a time: the faces are one above the next.
    rgba.par_chunks_mut(size * 4).enumerate().for_each(|(row, line)| {
        let (face, y) = (row / size, row % size);
        for (x, pixel) in line.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let u = (x as f32 + 0.5) / size as f32 * 2.0 - 1.0;
            let v = (y as f32 + 0.5) / size as f32 * 2.0 - 1.0;
            *pixel = look_up(panorama, direction(face, u, v));
        }
    });
    Texture { width: size as u32, height: (size * 6) as u32, rgba }
}

fn irradiance(panorama: &Texture, size: u32) -> Texture {
    // Coarse enough to integrate quickly, fine enough that a softbox still
    // reads as a direction rather than a wash.
    let (lw, lh) = (128usize, 64usize);
    let mut light = Vec::with_capacity(lw * lh);
    for y in 0..lh {
        let theta = (y as f32 + 0.5) / lh as f32 * std::f32::consts::PI;
        // The area a texel covers on the sphere.
        let weight = math::sin(theta);
        for x in 0..lw {
            let phi = (x as f32 + 0.5) / lw as f32 * std::f32::consts::TAU;
            let dir = [
                math::sin(theta) * math::sin(phi - std::f32::consts::PI),
                math::cos(theta),
                -math::sin(theta) * math::cos(phi - std::f32::consts::PI),
            ];
            let rgba = look_up(panorama, dir);
            let linear = |c: u8| crate::model::linear(f32::from(c) / 255.0);
            light.push((dir, [linear(rgba[0]), linear(rgba[1]), linear(rgba[2])], weight));
        }
    }
    let scale = std::f32::consts::TAU * std::f32::consts::PI / (lw * lh) as f32;

    let size = size.max(1) as usize;
    let mut rgba = vec![0u8; size * size * 6 * 4];
    rgba.par_chunks_mut(size * 4).enumerate().for_each(|(row, line)| {
        let (face, y) = (row / size, row % size);
        for (x, pixel) in line.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let u = (x as f32 + 0.5) / size as f32 * 2.0 - 1.0;
            let v = (y as f32 + 0.5) / size as f32 * 2.0 - 1.0;
            let n = direction(face, u, v);
            let mut sum = [0.0f32; 3];
            for (dir, colour, weight) in &light {
                let cosine = n[0] * dir[0] + n[1] * dir[1] + n[2] * dir[2];
                if cosine <= 0.0 {
                    continue;
                }
                let w = cosine * weight * scale;
                for c in 0..3 {
                    sum[c] += colour[c] * w;
                }
            }
            let encode = |c: f32| {
                // The average radiance, not the integral: a surface of
                // albedo 1 under an even sky reads as that sky.
                let c = (c / std::f32::consts::PI).clamp(0.0, 1.0);
                let s = crate::model::encoded(c);
                (s * 255.0).round() as u8
            };
            *pixel = [encode(sum[0]), encode(sum[1]), encode(sum[2]), 255];
        }
    });
    Texture { width: size as u32, height: (size * 6) as u32, rgba }
}

/// Which way a point on a cubemap face looks, in the usual order and
/// orientation: +X, -X, +Y, -Y, +Z, -Z, with y up.
pub(crate) fn direction(face: usize, u: f32, v: f32) -> [f32; 3] {
    let d = match face {
        0 => [1.0, -v, -u],
        1 => [-1.0, -v, u],
        2 => [u, 1.0, v],
        3 => [u, -1.0, -v],
        4 => [u, -v, 1.0],
        _ => [-u, -v, -1.0],
    };
    let len = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt();
    [d[0] / len, d[1] / len, d[2] / len]
}

/// The panorama's colour in a direction, sampled bilinearly. The seam wraps.
fn look_up(panorama: &Texture, dir: [f32; 3]) -> [u8; 4] {
    let (w, h) = (panorama.width as usize, panorama.height as usize);
    let longitude = math::atan2(dir[0], -dir[2]);
    let latitude = math::acos(dir[1].clamp(-1.0, 1.0));
    let x = (longitude / std::f32::consts::TAU + 0.5) * w as f32 - 0.5;
    let y = (latitude / std::f32::consts::PI) * h as f32 - 0.5;
    let x0 = x.floor();
    let y0 = y.floor();
    let (fx, fy) = (x - x0, y - y0);
    let at = |x: i64, y: i64| -> [f32; 4] {
        let x = x.rem_euclid(w as i64) as usize;
        let y = y.clamp(0, h as i64 - 1) as usize;
        let i = (y * w + x) * 4;
        [
            f32::from(panorama.rgba[i]),
            f32::from(panorama.rgba[i + 1]),
            f32::from(panorama.rgba[i + 2]),
            f32::from(panorama.rgba[i + 3]),
        ]
    };
    let (x0, y0) = (x0 as i64, y0 as i64);
    let (a, b, c, d) = (at(x0, y0), at(x0 + 1, y0), at(x0, y0 + 1), at(x0 + 1, y0 + 1));
    let mut out = [0u8; 4];
    for i in 0..4 {
        let top = a[i] + (b[i] - a[i]) * fx;
        let bottom = c[i] + (d[i] - c[i]) * fx;
        out[i] = (top + (bottom - top) * fy).round().clamp(0.0, 255.0) as u8;
    }
    out
}

/// How much of the badge, in badge units, one tile of [`sandblast`] covers.
pub const GRIT_TILE: f32 = 0.125;

/// Where [`sandblast`] is all but flat, in its own 0…1 coordinates: the corner
/// its four flattest neighbouring texels share.
pub const SMOOTH_GRIT: [f32; 2] = [3.0 / 256.0, 5.0 / 256.0];

/// The badge's reverse: a tangent-space normal map of sandblasted metal, a
/// fine even grit with nothing in it for the eye to pick out.
///
/// The map tiles, and the reverse repeats it every [`GRIT_TILE`]: one map
/// stretched over the whole badge would be too coarse to be grit.
///
/// glTF and RealityKit want the normals themselves, not a height map.
pub fn sandblast() -> Texture {
    // Small, and repeated often: the size of the grit on screen is the tile
    // over the side, and a smaller map is a smaller file and less memory.
    let side = 256usize;
    // White noise from a hash of the texel, so the grit is the same on every
    // platform, then blurred with wrapping so that the map tiles. Blurred
    // noise has no lattice to show, as value noise does.
    let noise = |salt: u64| -> Vec<f32> {
        (0..side * side)
            .map(|i| {
                let mut h = (i as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ salt;
                h ^= h >> 33;
                h = h.wrapping_mul(0xFF51_AFD7_ED55_8CCD);
                h ^= h >> 33;
                (h >> 40) as f32 / (1u64 << 24) as f32
            })
            .collect()
    };
    let blur = |field: Vec<f32>, sigma: f32| -> Vec<f32> {
        let reach = (sigma * 3.0).ceil() as i64;
        let weights: Vec<f32> = (-reach..=reach).map(|d| math::exp(-(d * d) as f32 / (2.0 * sigma * sigma))).collect();
        let total: f32 = weights.iter().sum();
        let pass = |from: &[f32], across: bool| -> Vec<f32> {
            let mut to = vec![0f32; side * side];
            for y in 0..side {
                for x in 0..side {
                    let mut sum = 0.0;
                    for (k, w) in weights.iter().enumerate() {
                        let d = k as i64 - reach;
                        let (sx, sy) = if across {
                            ((x as i64 + d).rem_euclid(side as i64) as usize, y)
                        } else {
                            (x, (y as i64 + d).rem_euclid(side as i64) as usize)
                        };
                        sum += from[sy * side + sx] * w;
                    }
                    to[y * side + x] = sum / total;
                }
            }
            to
        };
        pass(&pass(&field, true), false)
    };
    // Two sizes of grit, a pixel or two on a badge filling a screen. Nothing
    // coarser: a broad swell would show the tiles repeating.
    let fine = blur(noise(0xB1A5), 1.2);
    let coarse = blur(noise(0x5A7D), 2.5);
    let height: Vec<f32> = fine.iter().zip(&coarse).map(|(f, c)| f * 0.6 + c * 0.4).collect();

    // Slopes into normals. The strength is what the grit reads as at a
    // badge's size: enough to break up the reflection, never enough to show.
    const STRENGTH: f32 = 3.0;
    let at = |x: usize, y: usize| height[(y % side) * side + (x % side)];
    let mut rgba = vec![0u8; side * side * 4];
    for y in 0..side {
        for x in 0..side {
            let dx = at(x + 1, y) - at((x + side - 1) % side, y);
            let dy = at(x, y + 1) - at(x, (y + side - 1) % side);
            let n = [-dx * STRENGTH, -dy * STRENGTH, 1.0];
            let length = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
            let byte = |v: f32| ((v / length * 0.5 + 0.5).clamp(0.0, 1.0) * 255.0).round() as u8;
            let at = (y * side + x) * 4;
            rgba[at] = byte(n[0]);
            rgba[at + 1] = byte(n[1]);
            rgba[at + 2] = byte(n[2]);
            rgba[at + 3] = 255;
        }
    }
    Texture { width: side as u32, height: side as u32, rgba }
}

/// The levels of a colour texture's mip chain below `texture` itself: each
/// half the one above, rounded down and never under a texel, down to a
/// single texel. A texel is the 2x2 block above it, clamped at the edge,
/// averaged in linear light; its alpha is the block's mean.
///
/// It is flutter_scene's own filter, made here on the engine's threads
/// rather than on the UI thread, where it holds up a frame for a large sheet.
pub fn mipmaps(texture: &Texture) -> Vec<Texture> {
    crate::work::ready();
    // A byte has 256 values, each made linear once.
    let linear: Vec<f64> = (0..=255u8)
        .map(|byte| {
            let c = f64::from(byte) / 255.0;
            if c <= 0.04045 { c / 12.92 } else { math::powf((c + 0.055) / 1.055, 2.4) }
        })
        .collect();
    let encoded = |light: f64| -> u8 {
        let c = if light <= 0.0031308 { light * 12.92 } else { 1.055 * math::powf(light, 1.0 / 2.4) - 0.055 };
        (c * 255.0).round().clamp(0.0, 255.0) as u8
    };
    let mut levels: Vec<Texture> = Vec::new();
    let (mut w, mut h) = (texture.width as usize, texture.height as usize);
    if w == 0 || h == 0 {
        return levels;
    }
    while w > 1 || h > 1 {
        let above = levels.last().unwrap_or(texture);
        let (nw, nh) = ((w / 2).max(1), (h / 2).max(1));
        let mut rgba = vec![0u8; nw * nh * 4];
        rgba.par_chunks_mut(nw * 4).enumerate().for_each(|(y, row)| {
            let y0 = (y * 2).min(h - 1);
            let y1 = (y0 + 1).min(h - 1);
            for (x, texel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let x0 = (x * 2).min(w - 1);
                let x1 = (x0 + 1).min(w - 1);
                let block = [(y0 * w + x0) * 4, (y0 * w + x1) * 4, (y1 * w + x0) * 4, (y1 * w + x1) * 4];
                for channel in 0..3 {
                    let light = |at: usize| linear[above.rgba[at + channel] as usize];
                    let sum = light(block[0]) + light(block[1]) + light(block[2]) + light(block[3]);
                    texel[channel] = encoded(sum * 0.25);
                }
                let alpha: u32 = block.iter().map(|&at| u32::from(above.rgba[at + 3])).sum();
                texel[3] = ((alpha + 2) / 4) as u8;
            }
        });
        levels.push(Texture { width: nw as u32, height: nh as u32, rgba });
        (w, h) = (nw, nh);
    }
    levels
}

fn lerp3(a: [f32; 3], b: [f32; 3], t: f32) -> [f32; 3] {
    [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_showcase_is_a_dark_room_lit_by_its_panels() {
        let panorama = showcase_environment();
        assert_eq!((panorama.width, panorama.height), (1024, 512));
        let at = |azimuth: f32, elevation: f32| {
            // The panorama's convention: u = 0.5 looks down -z, u = 0.75
            // down +x, and azimuth is measured from +z toward +x.
            let u = 1.0 - azimuth / 360.0;
            let v = (90.0 - elevation) / 180.0;
            let (x, y) = ((u.rem_euclid(1.0) * 1024.0) as usize, (v * 512.0) as usize);
            panorama.rgba[(y * 1024 + x) * 4]
        };
        // The stripe a face at rest crosses stands out of what is either side.
        assert!(at(-44.0, -8.0) > at(-52.0, -8.0) + 60, "the stripe: {} {}", at(-44.0, -8.0), at(-52.0, -8.0));
        // Behind the badge is dark; the enamel is lit from overhead, where a
        // face seldom points, more than from the camera's side, where it does.
        assert!(at(180.0, 0.0) < 12, "behind the badge: {}", at(180.0, 0.0));
        assert!(at(0.0, 60.0) > at(0.0, 0.0) + 60);
        // The scrim round the camera is bright at the top, dark at the bottom.
        assert!(at(0.0, 22.0) > at(0.0, -4.0) + 30);
        // Nothing is clipped: the brightest light still fits a byte.
        assert!(panorama.rgba.chunks_exact(4).all(|p| p[0] < 255 && p[1] < 255 && p[2] < 255));
    }

    /// Every renderer's exposure was matched against these bytes: painting
    /// the showcase any differently, on any platform or in any order of
    /// threads, is recalibrating all of them.
    #[test]
    fn the_showcase_is_painted_as_it_was_calibrated() {
        let fnv = |bytes: &[u8]| {
            bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3))
        };
        assert_eq!(fnv(&showcase_environment().rgba), 0xc9ac_d063_b9e8_60c8);
        assert_eq!(fnv(&showcase_cubemap(64).rgba), 0xb4c9_b2af_3ca4_fce8);
        assert_eq!(fnv(&showcase_irradiance(8).rgba), 0x0737_21b1_5fe2_a3e5);
    }

    #[test]
    fn a_studio_brighter_than_the_showcase_is_stored_darker() {
        let mut studio = Studio::showcase();
        studio.panels[5].intensity = 60.0;
        let env = environment(&studio);
        assert!(env.range > 50.0, "{}", env.range);
        assert_eq!(env.key, studio.environment_key());
        // The brightest light fills a byte and nothing is clipped past it.
        assert!(env.texture.rgba.chunks_exact(4).any(|p| p[0] == 255));
    }

    #[test]
    fn a_studio_is_painted_once_while_it_is_kept() {
        let mut studio = Studio::default();
        studio.panels.push(Studio::showcase().panels[0]);
        let first = environment(&studio);
        assert!(Arc::ptr_eq(&first, &environment(&studio)));
        // Others push it out once more than the cache holds have come since.
        for i in 0..KEPT_ENVIRONMENTS {
            let mut other = studio.clone();
            other.panels[0].intensity += 1.0 + i as f32;
            environment(&other);
        }
        assert!(!Arc::ptr_eq(&first, &environment(&studio)));
    }

    #[test]
    fn the_lamps_studio_paints_a_black_panorama() {
        let env = environment(&Studio::off());
        assert!(env.texture.rgba.chunks_exact(4).all(|p| p[..3] == [0, 0, 0]));
    }

    #[test]
    fn the_reverse_is_a_normal_map_of_shallow_grit() {
        let grit = sandblast();
        let normals: Vec<[f32; 3]> = grit
            .rgba
            .chunks_exact(4)
            .map(|p| {
                let f = |v: u8| f32::from(v) / 255.0 * 2.0 - 1.0;
                [f(p[0]), f(p[1]), f(p[2])]
            })
            .collect();
        assert!(normals.iter().all(|n| n[2] > 0.0), "a normal map never points into the surface");
        let mean = normals.iter().map(|n| n[2]).sum::<f32>() / normals.len() as f32;
        assert!(mean > 0.95, "the grit is shallow: {mean}");
        // It is not flat: some texels lean, but none far over.
        let lean = |n: &[f32; 3]| (n[0] * n[0] + n[1] * n[1]).sqrt();
        assert!(normals.iter().any(|n| lean(n) > 0.2));
        assert!(normals.iter().all(|n| lean(n) < 0.7));
    }

    #[test]
    fn the_smooth_spot_of_the_grit_is_flat() {
        let grit = sandblast();
        let corner = SMOOTH_GRIT.map(|at| (at * grit.width as f32) as usize);
        for (dx, dy) in [(1, 1), (0, 1), (1, 0), (0, 0)] {
            let at = ((corner[1] - dy) * grit.width as usize + corner[0] - dx) * 4;
            let texel = &grit.rgba[at..at + 2];
            assert!(texel.iter().all(|v| v.abs_diff(128) <= 3), "it leans: {texel:?}");
        }
    }

    #[test]
    fn the_reverse_is_the_same_every_time() {
        assert_eq!(sandblast().rgba, sandblast().rgba);
    }
}

/// Where a tile ended up in an atlas: the multiplier and offset that turn the
/// tile's own 0…1 coordinates into the atlas's.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tile {
    pub scale: [f32; 2],
    pub offset: [f32; 2],
}

/// Lays tiles out on one sheet, tallest first, row by row.
///
/// A badge paints a face at a time, which on a detailed design is a hundred
/// small textures; a renderer would rather have one. Each tile keeps its own
/// pixels, with its edge repeated into a border so that filtering at the seam
/// reads the tile and not its neighbour.
pub fn atlas(tiles: &[Texture]) -> (Texture, Vec<Tile>) {
    const PAD: u32 = 4;
    let mut order: Vec<usize> = (0..tiles.len()).collect();
    // Tallest first, and by size then index so the same input always packs the
    // same way.
    order.sort_by_key(|&i| (u32::MAX - tiles[i].height, u32::MAX - tiles[i].width, i));

    let area: u64 = tiles.iter().map(|t| u64::from(t.width + 2 * PAD) * u64::from(t.height + 2 * PAD)).sum();
    let widest = tiles.iter().map(|t| t.width + 2 * PAD).max().unwrap_or(1);
    // Room for the rows that will not fill exactly.
    let mut width = ((area as f64) * 1.1).sqrt().ceil() as u32;
    width = width.max(widest).next_power_of_two();

    let mut places = vec![Tile { scale: [1.0, 1.0], offset: [0.0, 0.0] }; tiles.len()];
    let mut spots: Vec<(usize, u32, u32)> = Vec::with_capacity(tiles.len());
    let (mut x, mut y, mut row) = (0, 0, 0);
    for &i in &order {
        let (w, h) = (tiles[i].width + 2 * PAD, tiles[i].height + 2 * PAD);
        if x + w > width {
            x = 0;
            y += row;
            row = 0;
        }
        spots.push((i, x + PAD, y + PAD));
        x += w;
        row = row.max(h);
    }
    let height = (y + row).max(1).next_power_of_two();

    let mut sheet = Texture { width, height, rgba: vec![0; (width as usize * height as usize) * 4] };
    for (i, x, y) in spots {
        blit(&mut sheet, &tiles[i], x, y, PAD);
        places[i] = Tile {
            scale: [tiles[i].width as f32 / width as f32, tiles[i].height as f32 / height as f32],
            offset: [x as f32 / width as f32, y as f32 / height as f32],
        };
    }
    (sheet, places)
}

/// Copies a tile onto the sheet at (x, y), with its edge pixels repeated
/// `pad` further out on every side.
fn blit(sheet: &mut Texture, tile: &Texture, x: u32, y: u32, pad: u32) {
    let (tw, th) = (tile.width as i64, tile.height as i64);
    if tw == 0 || th == 0 {
        return;
    }
    let pad = pad as i64;
    for row in -pad..th + pad {
        let sy = row.clamp(0, th - 1);
        let dy = y as i64 + row;
        if dy < 0 || dy >= sheet.height as i64 {
            continue;
        }
        for column in -pad..tw + pad {
            let sx = column.clamp(0, tw - 1);
            let dx = x as i64 + column;
            if dx < 0 || dx >= sheet.width as i64 {
                continue;
            }
            let from = ((sy * tw + sx) * 4) as usize;
            let to = ((dy * sheet.width as i64 + dx) * 4) as usize;
            sheet.rgba[to..to + 4].copy_from_slice(&tile.rgba[from..from + 4]);
        }
    }
}

#[cfg(test)]
mod packing {
    use super::*;

    fn block(width: u32, height: u32, shade: u8) -> Texture {
        Texture { width, height, rgba: vec![shade; (width * height * 4) as usize] }
    }

    #[test]
    fn every_tile_is_found_again_where_its_place_says() {
        let tiles = [block(40, 10, 10), block(7, 30, 20), block(4, 4, 30), block(60, 25, 40)];
        let (sheet, places) = atlas(&tiles);
        for (tile, place) in tiles.iter().zip(&places) {
            // The middle of the tile, read through the place it was given.
            let x = (place.offset[0] + 0.5 * place.scale[0]) * sheet.width as f32;
            let y = (place.offset[1] + 0.5 * place.scale[1]) * sheet.height as f32;
            let at = ((y as u32 * sheet.width + x as u32) * 4) as usize;
            assert_eq!(sheet.rgba[at], tile.rgba[0], "tile {}x{}", tile.width, tile.height);
        }
    }

    #[test]
    fn tiles_do_not_run_into_one_another() {
        let tiles = [block(30, 30, 100), block(30, 30, 200)];
        let (sheet, places) = atlas(&tiles);
        // A pixel just outside a tile is its own edge repeated, never its
        // neighbour's colour.
        for (tile, place) in tiles.iter().zip(&places) {
            let x = (place.offset[0] * sheet.width as f32) as i64 - 1;
            let y = (place.offset[1] * sheet.height as f32) as i64;
            if x < 0 {
                continue;
            }
            let at = ((y * sheet.width as i64 + x) * 4) as usize;
            assert_eq!(sheet.rgba[at], tile.rgba[0]);
        }
    }

    #[test]
    fn the_same_tiles_pack_the_same_way() {
        let tiles = [block(12, 9, 1), block(9, 12, 2), block(12, 9, 3)];
        let (a, first) = atlas(&tiles);
        let (b, second) = atlas(&tiles);
        assert_eq!(first, second);
        assert_eq!((a.width, a.height, a.rgba), (b.width, b.height, b.rgba));
    }
}

#[cfg(test)]
mod mips {
    use super::*;

    fn texture(width: u32, height: u32, texel: impl Fn(u32, u32) -> [u8; 4]) -> Texture {
        let rgba = (0..height).flat_map(|y| (0..width).map(move |x| (x, y))).flat_map(|(x, y)| texel(x, y)).collect();
        Texture { width, height, rgba }
    }

    #[test]
    fn each_level_halves_the_last_down_to_a_texel() {
        let sizes: Vec<(u32, u32)> =
            mipmaps(&texture(12, 5, |_, _| [0; 4])).iter().map(|t| (t.width, t.height)).collect();
        assert_eq!(sizes, [(6, 2), (3, 1), (1, 1)]);
        assert!(mipmaps(&texture(1, 1, |_, _| [0; 4])).is_empty());
        assert!(mipmaps(&texture(0, 3, |_, _| [0; 4])).is_empty());
    }

    #[test]
    fn an_even_colour_stays_that_colour() {
        for byte in 0..=255u8 {
            let even = texture(4, 4, |_, _| [byte, 255 - byte, byte / 2, byte]);
            for level in mipmaps(&even) {
                assert!(level.rgba.as_chunks::<4>().0.iter().all(|t| *t == [byte, 255 - byte, byte / 2, byte]), "{byte}");
            }
        }
    }

    /// Black and white side by side are half the light, which sRGB writes
    /// as 188, not as the 128 halfway between their bytes.
    #[test]
    fn colour_is_averaged_in_light_and_alpha_as_it_is() {
        let checks = texture(2, 2, |x, y| if (x + y) % 2 == 0 { [255, 255, 255, 255] } else { [0, 0, 0, 0] });
        assert_eq!(mipmaps(&checks)[0].rgba, [188, 188, 188, 128]);
    }

    /// An odd last column is passed over, and a single row read twice, as
    /// flutter_scene's filter has it.
    #[test]
    fn an_odd_edge_is_passed_over() {
        let ramp = texture(3, 1, |x, _| [[0, 255, 255][x as usize], [0, 0, 255][x as usize], 0, 255]);
        let levels = mipmaps(&ramp);
        assert_eq!((levels[0].width, levels[0].height), (1, 1));
        assert_eq!(&levels[0].rgba[..2], [188, 0]);
    }
}

#[cfg(test)]
mod cubemaps {
    use super::*;

    #[test]
    fn a_cubemap_is_six_square_faces() {
        let sheet = showcase_cubemap(16);
        assert_eq!((sheet.width, sheet.height), (16, 96));
        assert_eq!(sheet.rgba.len(), 16 * 96 * 4);
    }

    #[test]
    fn the_faces_meet_at_their_edges() {
        // Each edge of +Z is an edge of the face beside it: the same
        // directions along it, so the faces are turned as they are sampled.
        // The panorama is not asked: a panel's edge can fall on a seam.
        type Edge = fn(f32) -> (f32, f32);
        let beside: [(Edge, usize, Edge); 4] = [
            (|t: f32| (1.0, t), 0, |t: f32| (-1.0, t)),  // +X
            (|t: f32| (-1.0, t), 1, |t: f32| (1.0, t)),  // -X
            (|t: f32| (t, -1.0), 2, |t: f32| (t, 1.0)),  // +Y
            (|t: f32| (t, 1.0), 3, |t: f32| (t, -1.0)),  // -Y
        ];
        for (front_edge, face, edge) in beside {
            for k in 0..=8 {
                let t = k as f32 / 4.0 - 1.0;
                let ((fu, fv), (u, v)) = (front_edge(t), edge(t));
                let (a, b) = (direction(4, fu, fv), direction(face, u, v));
                assert!(dot(a, b) > 0.9999, "+Z against face {face} at {t}: {a:?} vs {b:?}");
            }
        }
    }

    #[test]
    fn what_a_surface_receives_is_softer_than_what_it_reflects() {
        let size = 8;
        let sharp = showcase_cubemap(size);
        let soft = showcase_irradiance(size);
        let spread = |t: &Texture| {
            let lumas: Vec<f32> = t
                .rgba
                .chunks_exact(4)
                .map(|p| 0.2126 * f32::from(p[0]) + 0.7152 * f32::from(p[1]) + 0.0722 * f32::from(p[2]))
                .collect();
            let mean = lumas.iter().sum::<f32>() / lumas.len() as f32;
            (lumas.iter().map(|l| (l - mean) * (l - mean)).sum::<f32>() / lumas.len() as f32).sqrt()
        };
        assert!(spread(&soft) < spread(&sharp), "a cosine lobe evens the light out");
    }
}
