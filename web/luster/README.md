# @famio/luster

The Luster engine compiled to WebAssembly: an SVG struck into a 3D enamel badge, in a
worker, off the thread that draws, and `<luster-view>` to show one. The badges are the
same bytes the engine makes on every other platform.

```sh
npm install @famio/luster three@0.186   # three only for the view and stills
```

Without a bundler, from a CDN that serves the package's files as published:

```html
<script type="importmap">
  { "imports": {
      "@famio/luster": "https://cdn.jsdelivr.net/npm/@famio/luster@0.5.0/src/index.js",
      "@famio/luster/view": "https://cdn.jsdelivr.net/npm/@famio/luster@0.5.0/src/view.js",
      "three": "https://cdn.jsdelivr.net/npm/three@0.186/build/three.module.js" } }
</script>
```

## Use

```js
import { Luster, LusterError } from '@famio/luster';

const badge = await Luster.mint(new URL('/badge.svg', location.href));
badge.submeshes;   // interleaved Float32Array vertices and Uint32Array indices
badge.materials;
badge.textures;    // RGBA8 with their mip chains
const glb = await badge.glb({ scale: 0.04 });
```

A source is SVG text, its bytes, or a `URL` object, fetched over http(s) with
`Luster.loader`. `Luster.mint` takes
`withoutHiddenFaces`, `metalLines`, `reverse` and an `AbortSignal`, and fails with a `LusterError`
whose `kind` says why. Two mints run at once across the page, the last eight badges are
kept, and asking for a badge already being minted waits for that mint. `Luster.close()`
ends the workers and lets go of their memory, which a WebAssembly module never gives
back while it lives.

The engine is fetched from `engine/luster_wasm_bg.wasm` next to the package, resolved
with `import.meta.url`; serve it as `application/wasm`, compressed, so it compiles as it
arrives. Vite and webpack bundle the worker and the engine as they are, served with the
page. Loaded from a CDN that serves the package's files as published, as jsDelivr's
`/npm/` and unpkg do, it starts its workers from a `blob:` script that imports them; a
CDN that rebundles modules moves the engine from beside them. A Content Security Policy
lets the engine compile with `script-src 'wasm-unsafe-eval'`, and the workers from a
CDN start with `worker-src blob:`.

Safari on iOS runs a page served over plain http from the local network without its
JIT, and a mint takes some fifteen times as long: try one on a phone over https.

## Show

```html
<script type="module">
  import '@famio/luster/view';
</script>

<luster-view src="badge.svg" metal="gold" style="width: 320px; height: 320px">
  <span class="spinner"></span>
</luster-view>
```

The view draws with [three.js](https://threejs.org), which the page provides (`three`
0.186, whose shader chunks it builds on; a page without a bundler maps it with an
import map). Drag to turn the badge; a flick keeps it spinning briefly, unless the
system asks for reduced motion or `momentum` is false. Pinch, on a trackpad or with
two fingers, to bring it up to five times closer, and slide two fingers to look about
it; a double click or tap puts it back, and `zoomable` set to false leaves it at its
size. With `rotatable` set to false a drag does not turn the badge and the page scrolls
under a finger on it; a pinch still works, and the badge still turns on its own and plays
its entrance. All three are on unless their attribute says otherwise: `momentum="false"`,
`zoomable="false"`, `rotatable="false"`, as `draggable="false"` does. The badge opens slightly off-axis:
`resting-tilt` (about x) and `resting-spin` (about y), in radians, give it another pose,
and a new one turns it there. `auto-rotate` keeps it turning on its own while it is on
screen, until it is touched, and again once the attribute is set again; never while the system asks for
reduced motion, and off unless the attribute is there. `auto-rotate-speed` sets how
fast, in radians a second (0.5, about once in twelve seconds, unless given): above zero
counterclockwise seen from above, the face moving right, and below zero the other way.
`entrance` brings each new badge on: `spin-left` or `spin-right` turns it in about its
own vertical axis, `flip-up` or `flip-down` turns it over from its back as a coin does,
each named for the way the face moves (with a negative `auto-rotate-speed`, `spin-left`
carries on into the turning), and `entrance-duration` is how long that takes, in seconds (a second unless given). `metal` is `gold`, `silver`, `copper`
or a `#rrggbb` colour, and `lighting` is `showcase` or `off` (or a studio of one's own,
below); `metal-lines` and
`without-hidden-faces` are the mint's options, `reverse-logo` (a URL) and `reverse-text`
are [engraved on the back](#engraving-the-back), and the `source` property takes SVG
text or bytes in place of `src`.

The children are a placeholder, shown in the middle until the badge is on screen. The
element's `state` attribute is `minting`, `ready`, `failed` or `idle`, for styling it,
and each state it reports fires `statechange` with the state, the badge and the error.

### Engraving the back

A logo, a text or both can be engraved on the badge's back: a service's mark and the date
the badge was earned, say.

```html
<luster-view src="badge.svg" reverse-logo="mark.svg" reverse-text="2026.12.29"></luster-view>
```

```js
const badge = await Luster.mint(svg, {
  reverse: { parts: [{ logo: mark }, { text: '2026.12.29', scale: 0.8 }, { logo: ribbon }] },
});
```

The attributes set one logo over one text. For any others, in any order, give the element's
`reverse` property what `Luster.mint` takes: up to 8 parts, each a `logo`, a source as the
badge's own is (SVG text, its bytes or a `URL`), or a `text`. A logo is engraved wherever it
paints, whatever the colour. The texts can hold ASCII letters, digits and symbols, spaces,
line breaks and 年月日, and need no font; any other character fails with a `LusterError` of
kind `unsupportedText`, and more than 100 of them in all with `inputTooComplex`.

A part's `scale` (`reverse-logo-scale` and `reverse-text-scale`) makes it larger or smaller
than usual, 0.1 to 10 times; where the badge has no room for that, all of them are made
smaller together. `arrangement` (`reverse-arrangement`) is `vertical`, one under another,
`horizontal`, side by side from the left, or `automatic`, unless given: `vertical`, but
`horizontal` on a badge so low that they are much larger that way.

### Badges not earned yet

`grayscale` takes the colour out of the badge, from 0 (none) to 1, and leaves its gloss as
it is. It works on the finished picture and lights nothing again, so a script can bring it
from 1 to 0 frame by frame as the badge is earned. A badge that is silver or grey to begin
with looks nearly the same without its colour: show that it is not earned some other way
as well.

### Lighting

`lighting-exposure` brings the lighting up by that many EV (down below zero), and
`lighting-rotation` turns it about the vertical, in radians; neither needs anything
painted again. For a studio of one's own, set the `lighting` property to an object in the
JSON every platform reads: panels the badge reflects, lamps that shine on it, the
surround, `surfaces` (`polished` or `matte`), `exposure` and `rotation`, angles in
radians. What it leaves out takes its default.

```js
const studio = await Luster.lighting('showcase'); // every field written: a start
studio.panels[0].intensity *= 2;
studio.lamps.push({ azimuth: -0.8, elevation: 0.4, intensity: 60, distance: 2 });
view.lighting = studio;
```

A lamp with no `distance` shines from far away; with one (in the badge's longer side)
it stands that far off, and with a `cone` too (a half-angle) it is a spot aimed at the
badge. Its `intensity` is its brightness at the badge's centre. A new panorama is painted
in a worker the first time, which takes tens of milliseconds; the badge keeps its
lighting meanwhile, and of several set in a row only the last is painted. The last few
shown are kept. One that cannot be read, a newer version than the engine knows, leaves
the last that could and is told on the console; `Luster.lighting` throws a `LusterError`
of kind `invalidLighting` for it.

Every view on the page draws in one WebGL context and copies its frame onto its own
canvas: a browser keeps only a few contexts a page, and a gallery of badges would lose
the first ones. The lighting is the studio every platform shares, its tone curve
RealityKit's.

## Stills

```js
import { LusterSnapshot } from '@famio/luster/snapshot';

const still = await LusterSnapshot.image(badge, { pixelSize: 512, metal: 'silver' });
canvas.getContext('bitmaprenderer').transferFromImageBitmap(still);

const file = await LusterSnapshot.blob(svg, { metalLines: true, type: 'image/webp' });
```

A still is the picture a view shows, at the resting pose unless `tilt` and `spin` say
otherwise. A list or a grid wants stills rather than a live view per row. `image` gives
an `ImageBitmap`, written into no file, for a canvas to draw; `blob` writes a PNG, or
the `type` asked for where the browser writes it (WebP in Chrome and Firefox; Safari
writes PNG), for saving or sending. Either takes a badge, or a source to strike one from
with the mint's options. A still is transparent round the badge unless it is given a
`background`, a `#rrggbb` colour or one in sRGB from 0 to 1. `lighting`,
`lightingExposure` and `lightingRotation` light it as a view's attributes do, and `grayscale`
takes its colour out, leaving the `background` its own. It draws
with three.js, as the view does.
