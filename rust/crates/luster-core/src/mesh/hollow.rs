//! A hollow cut into the reverse.

use crate::Error;
use crate::geom::offset;
use crate::geom::path::Contours;

use super::*;

/// Builds the walls and the floor of a hollow cut into a surface that faces
/// back at `back`, down to `floor`, its walls leaning in by `bevel`.
///
/// Where the region is narrower than two bevels its walls cross on the way
/// down. Seen from behind, each hides what lies past the crossing, so it reads
/// as a groove that comes to an edge.
pub fn hollow(
    rings: &Contours,
    back: f32,
    floor: f32,
    bevel: f64,
    walls: &mut MeshBuilder,
    floors: &mut MeshBuilder,
) -> Result<(), Error> {
    let foot = offset::inset(rings, bevel);
    // The block that would fill the hollow, turned inside out.
    let mut block = MeshBuilder::new();
    band(rings, back, &foot, floor, &mut block);
    for vertex in block.vertices.chunks_exact_mut(VERTEX_STRIDE) {
        for at in (NORMAL_OFFSET..NORMAL_OFFSET + 12).step_by(4) {
            let n = f32::from_le_bytes(vertex[at..at + 4].try_into().unwrap());
            vertex[at..at + 4].copy_from_slice(&(-n).to_le_bytes());
        }
    }
    for triangle in block.indices.chunks_exact_mut(3) {
        triangle.swap(1, 2);
    }
    walls.append(&block);

    let (min, max) = bounds(&foot);
    let size = [(max[0] - min[0]).max(1e-9), (max[1] - min[1]).max(1e-9)];
    cap(&foot, floor, false, min, size, floors)
}
