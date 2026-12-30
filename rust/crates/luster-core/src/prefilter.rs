//! Cubemaps blurred for a renderer that reflects them: a level for each
//! roughness, sharpest first.
//!
//! A port of what Filament's `generatePrefilterMipmap` runs on the CPU
//! (`libs/ibl`, 1.77.1), which Filament's Java API has dropped since:
//!
//! Copyright (C) 2015 The Android Open Source Project, under the Apache
//! License, Version 2.0 (THIRD_PARTY_NOTICES.md).
//!
//! The badge was matched against Filament's own blur, so this keeps to it, its
//! peculiarities included: samples turned by the same random numbers and read
//! half a texel off. It differs in that rows are blurred side by side, that
//! nothing is mirrored, that it answers in half floats, that it takes more
//! samples, and in the roughness each level is blurred for, which is the one
//! Filament's shader reads that level at.

use std::f32::consts::PI;

use crate::math;
use crate::par::prelude::*;
use crate::texture::{Texture, direction};

/// How many samples are taken for a texel. Filament's default is 8, which
/// leaves fine streaks in a reflection as sharp as the badge's edge gives.
const SAMPLES: usize = 32;

/// A cubemap as a GPU takes it: linear RGB in little-endian half floats.
#[derive(Clone, Debug)]
pub struct Cubemap {
    /// The first level's width; each level after is half as wide.
    pub size: u32,
    pub levels: u32,
    /// The levels one after another, each its six faces in the order +X, -X,
    /// +Y, -Y, +Z, -Z, six bytes a texel with no padding.
    pub rgb16f: Vec<u8>,
}

/// Six stacked sRGB faces as linear light, with no blur.
pub fn linear(faces: &Texture) -> Cubemap {
    let texels = light(faces);
    let mut rgb16f = vec![0; texels.len() * 6];
    write(&texels, &mut rgb16f);
    Cubemap { size: faces.width, levels: 1, rgb16f }
}

/// The perceptual roughness a level is blurred for, by how far along the
/// levels it is, 0 the first and 1 the last: Filament's shader reads
/// roughness `r` at `r * (2 - r)`, and this is the inverse. It leaves more
/// levels to the smooth surfaces, whose reflections change fastest.
fn roughness_at(along: f32) -> f32 {
    1.0 - (1.0 - along).sqrt()
}

/// Six stacked sRGB faces, blurred for every roughness: level `i` of `n` is
/// what a surface of perceptual roughness `roughness_at(i / (n - 1))` reflects,
/// and the last is one texel a face. The faces must be a power of two wide.
pub fn prefiltered(faces: &Texture) -> Cubemap {
    assert!(faces.width.is_power_of_two(), "a cubemap {} wide has no whole mip levels", faces.width);
    let sharp = light(faces);
    let last = faces.width.ilog2() as usize;

    let mut chain = vec![Level::new(faces.width as usize, &sharp)];
    for i in 0..last {
        chain.push(chain[i].halved());
    }

    let mut rgb16f = vec![0; chain.iter().map(|level| level.dim * level.dim * 6 * 6).sum()];
    let (first, mut rest) = rgb16f.split_at_mut(sharp.len() * 6);
    // A mirror reflects the faces as they are.
    write(&sharp, first);
    for i in 1..=last {
        let (level, after) = rest.split_at_mut(chain[i].dim * chain[i].dim * 6 * 6);
        let roughness = roughness_at(i as f32 / last as f32);
        blur(&chain, chain[i].dim, roughness * roughness, level);
        rest = after;
    }
    Cubemap { size: faces.width, levels: last as u32 + 1, rgb16f }
}

/// The faces' texels as light.
fn light(faces: &Texture) -> Vec<[f32; 3]> {
    let table: [f32; 256] = std::array::from_fn(|i| crate::model::linear(i as f32 / 255.0));
    faces.rgba.as_chunks::<4>().0.iter().map(|p| [p[0], p[1], p[2]].map(|c| table[c as usize])).collect()
}

fn write(texels: &[[f32; 3]], out: &mut [u8]) {
    for (texel, bytes) in texels.iter().zip(out.as_chunks_mut::<6>().0) {
        for (channel, pair) in texel.iter().zip(bytes.as_chunks_mut::<2>().0) {
            *pair = half(*channel).to_le_bytes();
        }
    }
}

/// The nearest half float to a value from 0 up to what one can hold.
fn half(v: f32) -> u16 {
    let bits = v.to_bits();
    let exponent = (bits >> 23) as i32 - 112;
    if exponent <= 0 {
        // Below the normal ones, a half counts in 2^-24ths.
        return (v * 16_777_216.0).round_ties_even() as u16;
    }
    let (kept, lost) = (((exponent as u32) << 10) | ((bits >> 13) & 0x3ff), bits & 0x1fff);
    let up = lost > 0x1000 || (lost == 0x1000 && kept & 1 == 1);
    (kept + u32::from(up)) as u16
}

/// One size of the unblurred cubemap, each face with a column more at its
/// right and a row more at its bottom, taken from the faces beside it: a
/// sample may be read across the edge.
struct Level {
    dim: usize,
    texels: Vec<[f32; 3]>,
}

impl Level {
    fn new(dim: usize, faces: &[[f32; 3]]) -> Level {
        let mut level = Level { dim, texels: vec![[0.0; 3]; (dim + 1) * (dim + 1) * 6] };
        for (row, line) in faces.chunks_exact(dim).enumerate() {
            let at = level.at(row / dim, 0, row % dim);
            level.texels[at..at + dim].copy_from_slice(line);
        }
        level.join();
        level
    }

    fn at(&self, face: usize, x: usize, y: usize) -> usize {
        (face * (self.dim + 1) + y) * (self.dim + 1) + x
    }

    fn join(&mut self) {
        let (d, l) = (self.dim, self.dim - 1);
        for i in 0..d {
            // For each face, the texel past row i's end and the one below
            // column i's.
            let beside = [
                [(5, 0, i), (3, l, i)],
                [(4, 0, i), (3, 0, l - i)],
                [(0, l - i, 0), (4, i, 0)],
                [(0, i, l), (5, l - i, l)],
                [(0, 0, i), (3, i, 0)],
                [(1, 0, i), (3, l - i, l)],
            ];
            for (face, [right, below]) in beside.into_iter().enumerate() {
                for ((x, y), (from, u, v)) in [((d, i), right), ((i, d), below)] {
                    let to = self.at(face, x, y);
                    self.texels[to] = self.texels[self.at(from, u, v)];
                }
            }
        }
        // Three faces meet at a corner. Filament counts the one at the right
        // twice and leaves out the one below, and so does this.
        for face in 0..6 {
            let [own, right] = [l, d].map(|x| self.texels[self.at(face, x, l)]);
            let corner = self.at(face, d, d);
            self.texels[corner] = std::array::from_fn(|k| (own[k] + right[k] + right[k]) / 3.0);
        }
    }

    fn halved(&self) -> Level {
        let dim = self.dim / 2;
        let mut faces = Vec::with_capacity(dim * dim * 6);
        for row in 0..dim * 6 {
            for x in 0..dim {
                let [a, b, c, d] = self.four(row / dim, x * 2, row % dim * 2);
                faces.push(std::array::from_fn(|k| (a[k] + b[k] + c[k] + d[k]) * 0.25));
            }
        }
        Level::new(dim, &faces)
    }

    /// A texel, the one right of it, the one below, and the one below that.
    fn four(&self, face: usize, x: usize, y: usize) -> [[f32; 3]; 4] {
        let at = self.at(face, x, y);
        let below = at + self.dim + 1;
        [self.texels[at], self.texels[at + 1], self.texels[below], self.texels[below + 1]]
    }

    /// A face between texels, `s` and `t` from 0 to 1 across it. Texels are
    /// read from their corners, not their centres, as Filament reads them.
    fn sample(&self, face: usize, s: f32, t: f32) -> [f32; 3] {
        let dim = self.dim as f32;
        let inside = dim.next_down();
        let (x, y) = ((s * dim).min(inside), (t * dim).min(inside));
        let [a, b, c, d] = self.four(face, x as usize, y as usize);
        let (u, v) = (x.fract(), y.fract());
        let (wa, wb, wc, wd) = ((1.0 - u) * (1.0 - v), u * (1.0 - v), (1.0 - u) * v, u * v);
        std::array::from_fn(|k| wa * a[k] + wb * b[k] + wc * c[k] + wd * d[k])
    }
}

/// A direction light is gathered from, about a normal along z.
struct Sample {
    direction: [f32; 3],
    weight: f32,
    /// The level it is read at, by the share of the lobe it stands for, and
    /// how far toward the next.
    level: usize,
    toward: f32,
}

/// GGX's lobe at `alpha`, the square of perceptual roughness, seen head on.
fn lobe(alpha: f32, size: usize, last: usize) -> Vec<Sample> {
    let texel = 4.0 * PI / (6 * size * size) as f32;
    let mut samples = Vec::with_capacity(SAMPLES);
    for i in 0..SAMPLES {
        // Hammersley's points, mapped to the lobe's half vectors.
        let (u, v) = (i as f32 / SAMPLES as f32, (i as u32).reverse_bits() as f32 * (0.5 / 0x8000_0000u32 as f32));
        let phi = 2.0 * PI * u;
        let cos2 = (1.0 - v) / (1.0 + (alpha + 1.0) * ((alpha - 1.0) * v));
        let (cos, sin) = (cos2.sqrt(), (1.0 - cos2).sqrt());
        let facing = 2.0 * cos2 - 1.0;
        if facing <= 0.0 {
            continue;
        }
        let f = (alpha - 1.0) * ((alpha + 1.0) * cos2) + 1.0;
        let density = alpha * alpha / (PI * f * f) / 4.0;
        let covered = 1.0 / (SAMPLES as f32 * density);
        // Four times its share, so that neighbouring samples overlap.
        let lod = (0.5 * math::log2(covered / texel) + 1.0).clamp(0.0, last as f32);
        samples.push(Sample {
            direction: [2.0 * cos * sin * math::cos(phi), 2.0 * cos * sin * math::sin(phi), facing],
            weight: facing,
            level: lod as usize,
            toward: lod.fract(),
        });
    }
    let total: f32 = samples.iter().map(|s| s.weight).sum();
    for sample in &mut samples {
        sample.weight /= total;
    }
    samples
}

fn blur(chain: &[Level], dim: usize, alpha: f32, out: &mut [u8]) {
    let last = chain.len() - 1;
    let samples = lobe(alpha, chain[0].dim, last);
    out.par_chunks_mut(dim * 6).enumerate().for_each(|(row, line)| {
        let (face, y) = (row / dim, row % dim);
        // Filament draws a small level's numbers in one run and starts a
        // larger one's again on each face.
        let run = if dim * SAMPLES <= 256 { row } else { y };
        let mut random = Random::after((run * dim) as u32);
        for (x, bytes) in line.as_chunks_mut::<6>().0.iter_mut().enumerate() {
            let scale = 2.0 / dim as f32;
            let n = direction(face, (x as f32 + 0.5) * scale - 1.0, (y as f32 + 0.5) * scale - 1.0);
            let (across, up) = turned_about(n, random.angle());
            let mut sum = [0.0f32; 3];
            for sample in &samples {
                let d = sample.direction;
                let (face, s, t) = address(std::array::from_fn(|k| across[k] * d[0] + up[k] * d[1] + n[k] * d[2]));
                let near = chain[sample.level].sample(face, s, t);
                let far = chain[(sample.level + 1).min(last)].sample(face, s, t);
                for k in 0..3 {
                    sum[k] += (near[k] + sample.toward * (far[k] - near[k])) * sample.weight;
                }
            }
            write(&[sum], bytes);
        }
    });
}

/// Two axes square to `n` and to each other, turned about it by `angle`.
fn turned_about(n: [f32; 3], angle: f32) -> ([f32; 3], [f32; 3]) {
    // Across from the pole, or from x where n is all but the pole itself.
    let a = if n[2].abs() < 0.999 { [-n[1], n[0], 0.0] } else { [0.0, -n[2], n[1]] };
    let length = (a[0] * a[0] + a[1] * a[1] + a[2] * a[2]).sqrt();
    let a = a.map(|v| v / length);
    let b = [n[1] * a[2] - n[2] * a[1], n[2] * a[0] - n[0] * a[2], n[0] * a[1] - n[1] * a[0]];
    let (sin, cos) = (math::sin(angle), math::cos(angle));
    (std::array::from_fn(|k| cos * a[k] + sin * b[k]), std::array::from_fn(|k| cos * b[k] - sin * a[k]))
}

/// The face a direction falls on, and how far across and down it, 0 to 1.
fn address(d: [f32; 3]) -> (usize, f32, f32) {
    let [x, y, z] = d.map(f32::abs);
    let (face, s, t, along) = if x >= y && x >= z {
        if d[0] >= 0.0 { (0, -d[2], -d[1], x) } else { (1, d[2], -d[1], x) }
    } else if y >= z {
        if d[1] >= 0.0 { (2, d[0], d[2], y) } else { (3, d[0], -d[2], y) }
    } else if d[2] >= 0.0 {
        (4, d[0], -d[1], z)
    } else {
        (5, -d[0], -d[1], z)
    };
    (face, (s / along + 1.0) * 0.5, (t / along + 1.0) * 0.5)
}

/// libc++'s `default_random_engine`, the numbers Filament turns its samples
/// by: x -> 48271 x mod 2^31 - 1, from 1.
struct Random(u64);

impl Random {
    const FACTOR: u64 = 48271;
    const MODULUS: u64 = 0x7fff_ffff;

    /// As it stands once `drawn` numbers have been drawn, so that every row
    /// can start where the one before it ends.
    fn after(drawn: u32) -> Random {
        let (mut state, mut factor, mut left) = (1, Self::FACTOR, drawn);
        while left > 0 {
            if left & 1 == 1 {
                state = state * factor % Self::MODULUS;
            }
            factor = factor * factor % Self::MODULUS;
            left >>= 1;
        }
        Random(state)
    }

    /// The next number, as an angle from -π to π.
    fn angle(&mut self) -> f32 {
        self.0 = self.0 * Self::FACTOR % Self::MODULUS;
        2.0 * PI * ((self.0 - 1) as f32 / (Self::MODULUS - 1) as f32) - PI
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::texture::{showcase_cubemap, showcase_irradiance};

    fn halves(cubemap: &Cubemap) -> Vec<u16> {
        cubemap.rgb16f.chunks_exact(2).map(|b| u16::from_le_bytes([b[0], b[1]])).collect()
    }

    /// Android's lighting is calibrated against these bytes. The blur itself
    /// was compared with Filament 1.77.1's own code, with its samples and each
    /// level at the roughness that took: every value was within a half float's
    /// rounding.
    #[test]
    fn the_showcase_is_blurred_as_android_was_matched_to() {
        let fnv = |bytes: &[u8]| {
            bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3))
        };
        assert_eq!(fnv(&prefiltered(&showcase_cubemap(64)).rgb16f), 0xee5c_2da8_0d31_f178);
    }

    /// Filament's shader reads roughness `r` at `r * (2 - r)` of the way along.
    #[test]
    fn a_level_is_blurred_for_the_roughness_that_reads_it() {
        assert_eq!((roughness_at(0.0), roughness_at(1.0)), (0.0, 1.0));
        for r in [0.1, 0.43, 0.55, 0.8] {
            assert!((roughness_at(r * (2.0 - r)) - r).abs() < 1e-6, "{r}");
        }
    }

    #[test]
    fn a_level_is_half_as_wide_as_the_one_before() {
        let cubemap = prefiltered(&showcase_cubemap(16));
        assert_eq!((cubemap.size, cubemap.levels), (16, 5));
        assert_eq!(cubemap.rgb16f.len(), (256 + 64 + 16 + 4 + 1) * 6 * 6);
        let flat = linear(&showcase_irradiance(8));
        assert_eq!((flat.size, flat.levels, flat.rgb16f.len()), (8, 1, 64 * 6 * 6));
    }

    #[test]
    fn an_even_light_stays_even() {
        let even = Texture { width: 32, height: 192, rgba: [255, 255, 255, 255].repeat(32 * 192) };
        for value in halves(&prefiltered(&even)) {
            assert!(value.abs_diff(0x3c00) <= 1, "{value:#x}");
        }
    }

    #[test]
    fn a_half_float_is_the_nearest() {
        for (value, bits) in [
            (0.0, 0),
            (1.0, 0x3c00),
            (0.5, 0x3800),
            (65504.0, 0x7bff),
            // The least normal one, and the least of all.
            (6.103_515_6e-5, 0x0400),
            (5.960_464_5e-8, 0x0001),
            // Halfway goes to the even one, and past it up.
            (1.0 + 1.0 / 2048.0, 0x3c00),
            (1.0 + 3.0 / 2048.0, 0x3c02),
            (1.0 + 1.1 / 2048.0, 0x3c01),
            // Rounding up carries into the exponent.
            (0.999_9, 0x3c00),
        ] {
            assert_eq!(half(value), bits, "{value}");
        }
    }

    #[test]
    fn a_row_s_numbers_follow_on_from_the_row_before() {
        let mut run = Random::after(0);
        for _ in 0..1000 {
            run.angle();
        }
        assert_eq!(run.0, Random::after(1000).0);
    }
}
