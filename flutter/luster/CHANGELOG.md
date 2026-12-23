## 0.5.0

* `LusterLighting` is a studio of panels the badge reflects, lamps that shine
  on it (far off, a point, or a spot), the surround, how its surfaces are
  finished, an `exposure` and a `rotation`. `showcase` and `off` are two such
  studios and look as they always have; `copyWith` on either starts one's own.
  `exposure` and `rotation` paint no new panorama, so they can follow a
  slider.
* Every platform reads and writes the same JSON: `LusterLighting.fromJson`
  and `toJson`. One that is not a lighting throws a `LusterException` of kind
  `invalidLighting`.
* A new set of panels is painted off the UI thread; the badge keeps the
  lighting it has until it is ready, and the last few shown are kept.
* `LusterLighting` is a class rather than an enum: a `switch` over it needs a
  default case, or a look at `name`, and `LusterLighting.presets` takes the
  place of `values`.
* A badge rests at a pose of the app's own (`restingTilt`, `restingSpin`),
  keeps turning until it is touched (`autoRotationEnabled`,
  `autoRotationSpeed`), and comes on with an `entrance`: a spin or a flip,
  over `entranceDuration`.
* An SVG's images are taken only from `data:` URLs, never from a file it
  names. One over 4096 pixels a side is left out, and a document nested too
  deep, or that multiplies itself through references, throws a
  `LusterException` of kind `inputTooComplex`.
* Draws with flutter_scene 0.24, which an app that uses flutter_scene itself
  has to be on too.

## 0.4.0

* Pinch the badge up to five times closer, and slide two fingers, or a
  trackpad's, to look about it; a double tap puts it back. `zoomEnabled: false`
  leaves it at its size.
* A rolled edge keeps its normals and tangents whole where an inset pinches
  it, so some documents' GLB files differ from 0.3.0's.

## 0.3.0

* On iOS and macOS the engine comes prebuilt through Swift Package Manager,
  checked against its checksum, instead of through CocoaPods; it is no longer
  built from source where Rust is installed. Flutter uses Swift Package Manager
  by default; an app that has turned it off cannot use the package on iOS and
  macOS.

## 0.2.0

* `LusterView` takes a `placeholder`, shown while its first badge is struck
  and if that fails.
* The first badge is on screen sooner: it is struck while the view sets up its
  studio, and the mipmaps of its colours are made off the UI thread.
* A line's colour no longer glints along the metal's walls as a badge turns.

## 0.1.0

* First release: `LusterView`, `Luster.mint`, `LusterSnapshot` and GLB export.
