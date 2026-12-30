# Luster

Turns an SVG into a 3D gold enamel badge, and shows it lit and turning — or writes it
out as GLB.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.webp">
    <img src="docs/images/hero-light.webp" width="800" alt="An SVG of a great wave on the left, and the enamel badge Luster strikes from it on the right, turning under studio lighting">
  </picture>
</p>

Luster builds the whole object from the document's paths: the silhouette, the enamel
cells, the raised gold line work, the rolled edge, the sandblasted reverse. It ships no
3D model assets and no artwork.

The engine is Rust, shared by a Swift package, a Kotlin library, a Flutter package and
an npm package, so the same document gives the same badge, to the byte, on every
platform.

## Requirements

| Platform | Minimum |
| --- | --- |
| Apple | iOS 18 or macOS 15, Swift 6 |
| Android | Android 7 (API 24); to build, Kotlin 2.3 and `compileSdk` 37 with an Android Gradle plugin that supports it (9.1) |
| Flutter | Flutter 3.47.1, with Flutter GPU enabled ([see below](#flutter)) |
| Web | A browser with WebAssembly, module workers and WebGL 2; three.js 0.186 for the view |

## Install

**Swift Package Manager**

```swift
.package(url: "https://github.com/famio/Luster.git", from: "0.5.0")
```

Two products: `Luster` (mint a badge, take a still) and `LusterUI` (views).

**Android** — on Maven Central:

```kotlin
implementation("dev.famio:luster:0.5.0")          // the View system
implementation("dev.famio:luster-compose:0.5.0")  // Compose; brings luster with it
```

**Flutter** — on [pub.dev](https://pub.dev/packages/luster):

```yaml
dependencies:
  luster: ^0.5.0
```

**Web** — on npm:

```sh
npm install @famio/luster three@0.186
```

## Quick start

**SwiftUI**

```swift
import LusterUI

LusterView(source: .url(url))
```

**Jetpack Compose**

```kotlin
import dev.famio.luster.compose.LusterView

LusterView(
    source = LusterSource.url("https://example.com/badge.svg"),
    modifier = Modifier.size(280.dp),
)
```

**Flutter**

```dart
import 'package:luster/luster.dart';

LusterView(source: LusterSource.url(Uri.parse('https://example.com/badge.svg')))
```

**Web**

```html
<script type="module">import '@famio/luster/view';</script>
<luster-view src="badge.svg"></luster-view>
```

Drag to turn the badge; a flick keeps it turning for a while. Pinch to bring it up to
five times closer and slide two fingers to look about it; a double tap puts it back. How
it rests, turns on its own and comes on screen can be set: [see below](#pose-and-motion).

Minting runs off the UI thread, and the previous badge stays on screen while a new one is
struck.

To show another badge, give the same view a new `source` rather than making the view
anew (with `.id`, say): the badge on screen stays until the new one is struck, where a
new view starts empty.

The view draws nothing behind the badge, so the background is yours: a colour, a
gradient, a photo, or nothing.

Until there is a badge to show, the view can show something of yours in its place: a
spinner while the first badge is struck, a word if it fails. It sits in the middle and
fades as the badge arrives. A badge struck later takes the place of the one on screen
without it.

```swift
LusterView(source: .url(url)) { state in
    if case .failed = state { Image(systemName: "exclamationmark.triangle") }
    else { ProgressView() }
}
```

## Settings

The apps' platforms have the same settings under the same names; the web's are
attributes of `<luster-view>` ([see below](#web)).

```swift
LusterView(source: .url(url),
           options: LusterOptions(metalLines: true),
           appearance: LusterAppearance(metal: .silver),
           onStateChange: { state in … })
```

| What | Swift | Kotlin | Dart |
| --- | --- | --- | --- |
| The document | `LusterSource.url(_:)` (a file or the web), `.data(_:)`, `.svg(_:)` | `LusterSource.url(…)`, `.bytes(…)`, `.svg(…)` | `LusterSource.url(…)`, `.bytes(…)`, `.svg(…)` |
| What to strike | `LusterOptions(metalLines:withoutHiddenFaces:reverse:)` | `LusterOptions(metalLines, withoutHiddenFaces, reverse)` | `LusterOptions(metalLines:, withoutHiddenFaces:, reverse:)` |
| How to light it | `LusterAppearance(metal:lighting:grayscale:)` | `LusterAppearance(metal, lighting, grayscale)` | `LusterAppearance(metal:, lighting:, grayscale:)` |
| The metal | `.gold`, `.silver`, `.copper`, any `LusterColor` | `LusterColor.Gold`, `Silver`, `Copper`, … | `LusterColor.gold`, `silver`, `copper`, … |
| The lighting | `.showcase`, `.off`, any `LusterLighting` | `LusterLighting.SHOWCASE`, `OFF`, … | `LusterLighting.showcase`, `off`, … |
| What it is doing | `LusterState` `.idle / .minting / .ready / .failed` | `LusterState.Idle / Minting / Ready / Failed` | `LusterIdle / LusterMinting / LusterReady / LusterFailed` |
| Until the badge is up | `placeholder: { state in … }`; `placeholderView` on UIKit and AppKit | `placeholder = { state -> … }`; `placeholderView` on the View | `placeholder: (context, state) => …` |

- **`metalLines`** — By default the lines the document strokes stand as metal walls
  plated in their own stroke colours. `metalLines` leaves them in bare metal instead:
  gold walls round coloured enamel.
- **`withoutHiddenFaces`** — Leaves out the faces no view can see. It costs more time
  than it saves on screen, so it suits GLB files made once and loaded many times.
- **`reverse`** — A logo and a text to engrave on the badge's back:
  [see below](#engraving-the-back).
- **`showcase`** lights the badge as a product photograph would; **`off`** shows its
  shape under plain lamps, with nothing that shines. An app can also bring either up or
  down, turn it, or light the badge in a studio of its own: [see below](#lighting).
- **`grayscale`** — How much of the badge's colour is taken out, from 0 (none) to 1, for
  a badge [not earned yet](#badges-not-earned-yet).

A different source or options mints again; a different appearance only re-lights and
re-plates.

### Pose and motion

| Setting | What it does | Unless given |
| --- | --- | --- |
| `restingTilt`, `restingSpin` | The pose the badge rests at, in radians: how far it leans back, and how far it is turned | Slightly off-axis |
| `autoRotationEnabled` | Keeps the badge turning on its own until it is touched, and again once it is turned off and on | Off |
| `autoRotationSpeed` | How fast it does, in radians a second. Above zero its face moves right, below zero left | Once in about twelve seconds |
| `entrance` | How a new badge comes on: `spinLeft` and `spinRight` turn it in, `flipUp` and `flipDown` turn it over from its back. Each is named for the way the face moves | None |
| `entranceDuration` | How long that takes, in seconds; a `Duration` in Dart, and `entranceDurationMillis`, in milliseconds, on Android | One second |
| `rotationEnabled` | Whether a drag turns the badge. Off, a drag is left to what is round the view, such as a scrolling list; a pinch still works, and the badge still turns on its own and plays its entrance | On |
| `momentumEnabled` | Whether a flick keeps the badge turning | On |
| `zoomEnabled` | Whether a pinch brings it closer | On |

```swift
LusterView(source: .url(url), autoRotationEnabled: true, entrance: .flipUp)
```

Kotlin writes the entrances `LusterEntrance.FLIP_UP` and so on, Dart
`LusterEntrance.flipUp`. While the system asks for reduced motion, a badge neither turns
on its own nor plays an entrance, and a flick does not keep it turning.

### Badges not earned yet

`grayscale` takes the colour out of the badge and leaves its gloss and reflections as
they are. It works on the finished picture, so every platform shows the same, and what
is behind the badge keeps its colour. Changing it alone lights and plates nothing again,
so an app can bring the colour back, frame by frame, as the badge is earned.

**SwiftUI**

```swift
LusterView(source: source, appearance: LusterAppearance(grayscale: earned ? 0 : 1))

withAnimation(.easeOut(duration: 0.8)) { earned = true }  // as it is earned
```

**Jetpack Compose**

```kotlin
val grayscale by animateFloatAsState(if (earned) 0f else 1f, tween(800))
LusterView(source, appearance = LusterAppearance(grayscale = grayscale))
```

**Flutter**

```dart
TweenAnimationBuilder<double>(
  tween: Tween(end: earned ? 0 : 1),
  duration: const Duration(milliseconds: 800),
  builder: (context, grayscale, _) =>
      LusterView(source: source, appearance: LusterAppearance(grayscale: grayscale)),
)
```

**Web**

```html
<luster-view src="badge.svg" grayscale="1"></luster-view>
```

In UIKit, AppKit, Android Views and on the web, set the value each frame, with
`CADisplayLink`, `ValueAnimator` or `requestAnimationFrame`, say.

Stills take `grayscale` too, which suits a page of mostly unearned badges. A GLB is always in
colour: it holds the badge's shape and materials, not a picture of it. A badge that is
silver or grey to begin with looks nearly the same without its colour: show that it is
not earned some other way as well, such as a lock or a word beside it.

### Engraving the back

`reverse` engraves logos and texts on the badge's back, in the order they are given: a
service's mark and the date the badge was earned, say. They are cut into the metal, so
they catch the light as the badge turns, and a GLB has them too.

```swift
LusterOptions(reverse: LusterReverse([.logo(.svg(mark)), .text("2026.12.29")]))
```

```kotlin
LusterOptions(reverse = LusterReverse(listOf(
    LusterReversePart.logo(LusterSource.svg(mark)),
    LusterReversePart.text("2026.12.29"),
)))
```

```dart
LusterOptions(reverse: LusterReverse([
  LusterReversePart.logo(LusterSource.svg(mark)),
  LusterReversePart.text('2026.12.29'),
]))
```

```html
<luster-view src="badge.svg" reverse-logo="mark.svg" reverse-text="2026.12.29"></luster-view>
```

- **A text** can hold ASCII letters, digits and symbols, spaces, line breaks and
  年月日, at most 100 characters in all (`inputTooComplex` past that, or past 8 parts). Luster carries their outlines, so they need no font and
  look the same everywhere. Any other character, an accented letter included, fails with
  `unsupportedText`: outline it as part of a logo.
- **A logo** is an SVG, engraved wherever it paints, whatever the colour; what it leaves
  clear stays standing. A background it paints is engraved as well, so leave it out, and
  keep its strokes bold: fine ones hardly show.
- **How large they are** follows from the badge: capitals stand 6% of its longer side
  tall, logos of most shapes cover the same area, and all of them take up to 58% of it
  across and down, so the more there are, the smaller each is. A part's `scale` makes it
  larger or smaller than that, 0.1 to 10 times: `.text("2026.12.29", scale: 0.8)`. Where
  there is no room for what is asked, they are all made smaller together.
- **`arrangement`** is `vertical`, one under another, `horizontal`, side by side from the
  left, or `automatic`, the default: `vertical`, but `horizontal` on a badge so low that
  they are much larger that way.
- **On the web** the attributes set one logo over one text; the element's `reverse`
  property takes the parts, `{ parts: [{ logo }, { text, scale }] }`.
- **Where they go** follows from the badge too: in the middle if there is room, and
  otherwise where there is most, away from holes and the edge. A badge too narrow
  anywhere for them is left plain.
- It is part of what is struck, so a new text mints the badge again.

### Lighting

A lighting is a studio: **panels** the badge reflects, **lamps** that shine on it, the
**surround** (what the badge reflects where there is no panel), and how its
**surfaces** are finished. The panels and the surround are painted into a panorama,
an image of the whole room round the badge. `showcase` and `off` are two such studios,
and every field of them can be changed.

Two fields light the same studio differently without painting anything, so they are
cheap enough to follow a slider:

- **`exposure`** — how much brighter the whole studio is, in stops (EV), -5 to 5: +1 is
  twice as bright, -1 half.
- **`rotation`** — turns the whole studio about the vertical, in radians,
  counterclockwise seen from above: the same as adding it to every panel's and lamp's
  `azimuth`, but for a lamp that follows the camera.

```swift
var lighting = LusterLighting.showcase
lighting.exposure = 0.5
lighting.rotation = .pi / 4
LusterView(source: .url(url), appearance: LusterAppearance(lighting: lighting))
```

```kotlin
val lighting = LusterLighting.SHOWCASE.copy(exposure = 0.5f, rotation = PI.toFloat() / 4)
```

```dart
final lighting = LusterLighting.showcase.copyWith(exposure: 0.5, rotation: pi / 4);
```

On the web these are `lighting-exposure` and `lighting-rotation`, added to the
lighting's own.

For a studio of one's own, add, move or take away lights, starting from either preset or
from nothing: `LusterLighting()` (Swift, Kotlin, Dart) is a dark room with no panels or
lamps, the showcase's surround and polished surfaces.

```swift
var studio = LusterLighting.showcase
studio.panels[0].intensity *= 2
studio.lamps.append(LusterLamp(azimuth: -0.8, elevation: 0.4, intensity: 60, distance: 2))
```

- **Angles** are radians. An `azimuth` of 0 is on the camera's side of the badge, and it
  grows towards the right as the camera sees it; an `elevation` is up from the horizon.
  A panel's `width` and `height` are the angles it spans as the badge sees it.
- **A panel** is a flat light facing the badge, `rectangle`, `rounded` or `ellipse`, with
  soft edges (`softness`) and a brightness that can fall off towards its top or bottom.
  Its `intensity` is its radiance: the showcase's softbox overhead is 7.5 and its strips
  3.5 to 8.
- **A lamp** with no `distance` shines from far away. With one, in lengths of the
  badge's longer side (0.6 to 50), it stands that far off, and with a `cone` as well (a
  half-angle, 0.02 to 1.5) it is a spot aimed at the badge; a `cone` without a
  `distance` is passed over. Its `intensity` is its brightness at the badge's
  centre, however far it stands: `off`'s key is 110 and its fill 60. A lamp that
  `followsCamera` is placed by the camera's view rather than the studio's, and
  `rotation` leaves it where it is.
- **The surround** is what the badge reflects where there is no panel: stops of a
  colour at an elevation, graded from floor to ceiling. Left out, it is the showcase's,
  close to black. A studio with no panels and an empty surround, as `off` is, has no
  panorama at all and is lit by its lamps alone.
- **Colours** of panels, lamps and the surround are linear RGB, though they are given
  as a `LusterColor`: a metal's `LusterColor` is sRGB, so `.gold` makes a paler light
  than the gold it plates.
- **`surfaces`** — `polished` (glossy gold and enamel) suits panels: lamps alone leave
  polished metal dark. `matte` suits lamps: panels alone hardly light it.
- **Limits** — at most 32 panels, 8 lamps and 8 surround stops. A panel spans at most 3
  radians each way, and an `intensity` is at most 1000. Anything past that, or a number
  out of its range, is cut back to what the engine can hold; each field's range is in
  its API documentation. A field a studio leaves out takes its default.

The enamel takes its colour from what the badge's face seldom points at, so a studio
lights it best with large panels high overhead and high to either side, dim light
straight ahead, and narrow strips at the angles a face turns through: those cross the
enamel as a band of sheen rather than wash it out. `showcase` is laid out that way, and
is the place to start.

Every platform reads and writes the same JSON: `json()` and `init(json:)` (Swift),
`toJson()` and `fromJson()` (Kotlin, Dart). On the web the `lighting` property takes the
object, and `Luster.lighting()` takes a name, an object or JSON and resolves to the
lighting with every field written. A studio built in one app looks the same in
another.

Changing the panels or the surround paints a new panorama. It is painted off the main
thread, which takes from a few tens of milliseconds to a few hundred, by device; on
Android, handing it to the GPU then holds the main thread for about a tenth of a second
(measured on an emulator). The badge keeps the lighting it has until the new one is
ready, and of several set in a row only the last is painted. The last few panoramas
shown are kept, so going back to one is immediate, and the showcase's always is.
Changing only exposure, rotation, lamps or surfaces never paints.

## What an SVG can hold

Luster builds a badge from an SVG's shapes: its fills, strokes, gradients, masks and
clips.

- **Text** in the document is left out. Convert it to outlines before exporting the SVG.
- **Bitmap images** are not drawn. One used as a mask gives the badge its shape, if it is
  a PNG, JPEG or GIF embedded as a `data:` URL, at most 4096 pixels a side. Links to
  other files are ignored.
- **Limits** — a document over 20 MB is refused as `tooLarge`, and one with more than
  5,000 painted shapes, or nested more than 32 levels deep (a `use` or a reference counts
  as a level), as `inputTooComplex`.

## Without a view

```swift
let badge = try await LusterEngine.mint(.url(url), options: .init(metalLines: true))
let glb = await badge.glb(metal: .gold)                          // glTF binary
let still = try await LusterSnapshot.image(badge, pixelSize: 512)  // CGImage
```

```kotlin
val badge = Luster.mint(LusterSource.bytes(svg), LusterOptions(metalLines = true))
val glb = badge.glb(metal = LusterColor.Gold)
val still = LusterSnapshot.bitmap(context, badge, pixelSize = 512)  // Bitmap
```

```dart
final badge = await Luster.mint(LusterSource.bytes(bytes));
final glb = await badge.glb(metal: LusterColor.gold);
final still = await LusterSnapshot.image(badge, pixelSize: 512);    // ui.Image
```

```js
import { Luster } from '@famio/luster';
import { LusterSnapshot } from '@famio/luster/snapshot';

const badge = await Luster.mint(svg, { metalLines: true });
const glb = await badge.glb();
const still = await LusterSnapshot.image(badge, { pixelSize: 512 });  // ImageBitmap
```

- **Stills** look as the view does. A list or a grid wants stills rather than a live
  view per row. A still is transparent round the badge unless it is given a
  `background` colour.
- **GLB** is glTF 2.0 binary. The same badge writes the same bytes on every platform.
- **Caching** — recent badges are kept, keyed by the document's bytes and the options,
  so asking again is immediate, and asking for one already being struck waits for that
  mint. A badge's `designKey` names what it was struck from: equal keys mean the same
  badge.
- **Prewarming** — `LusterEngine.prewarm()` (Swift) or `Luster.prewarm()` (Android) at
  launch prepares the lighting ahead of the first badge; `Luster.init()` does the same
  in Flutter and fetches the engine on the web. A view starts it too, alongside its
  first mint, if the app has not.
- **Cancelling** the task or coroutine, or on the web the `AbortSignal` given to the
  mint, stops it, unless someone else still wants the same badge.

### Errors

A mint that fails throws `LusterError` (Swift), a subclass of `LusterException`
(Kotlin), a `LusterException` with a `kind` (Dart), or rejects with a `LusterError`
with a `kind` (web). The cases are the same on every
platform:

| Case | Why |
| --- | --- |
| `invalidSvg`, `inputTooComplex` | The document, or what is engraved on the back |
| `nothingToMint` | The document |
| `unsupportedText` | The text for the back |
| `tooLarge`, `unreadableSource` | Where it came from |
| `engineFailure` | A bug |

Reading a lighting's JSON that is not one, or is a newer version than the engine knows,
throws `invalidLighting` the same way.

## From the web

`LusterSource.url` fetches with the loader in `LusterEngine.loader` (Swift) or
`Luster.loader` (Kotlin, Dart, and the web, for a `URL`, with `fetch`). Documents over 20 MB are refused. The default loaders
are `URLSession.shared`, which `URLCache` caches as the server's headers allow;
`HttpURLConnection`, which caches nothing unless the app installs an
`HttpResponseCache`; and `dart:io`'s `HttpClient`, which caches nothing. On Android the
app needs the `INTERNET` permission, and a sandboxed macOS app the
`com.apple.security.network.client` entitlement.

To share the cache an app already uses for images, set your own loader:

<details>
<summary>Nuke (Swift)</summary>

```swift
import Nuke

nonisolated struct NukeLoader: LusterLoader {
    var pipeline = ImagePipeline(configuration: .withDataCache)  // or .shared

    func data(for url: URL) async throws -> Data {
        try await pipeline.data(for: ImageRequest(url: url)).0
    }
}

LusterEngine.loader = NukeLoader()
```

</details>

<details>
<summary>SDWebImage (Swift)</summary>

SDWebImage's downloader throws away what it cannot decode as an image, and an SVG is
one of those unless an SVG coder is installed, so its cache is used directly:

```swift
import SDWebImage

nonisolated struct SDWebImageLoader: LusterLoader {
    // Off the caller's actor: the disk cache is read synchronously.
    @concurrent func data(for url: URL) async throws -> Data {
        let cache = SDImageCache.shared, key = url.absoluteString
        if let data = cache.diskImageData(forKey: key) { return data }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        cache.storeImageData(toDisk: data, forKey: key)
        return data
    }
}

LusterEngine.loader = SDWebImageLoader()
```

</details>

<details>
<summary>OkHttp (Kotlin)</summary>

```kotlin
class OkHttpLoader(private val client: OkHttpClient) : LusterLoader {
    override suspend fun load(url: String): ByteArray = runInterruptible(Dispatchers.IO) {
        client.newCall(Request.Builder().url(url).build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            response.body!!.bytes()
        }
    }
}

Luster.loader = OkHttpLoader(
    OkHttpClient.Builder().cache(Cache(File(context.cacheDir, "luster"), 10L shl 20)).build()
)
```

</details>

<details>
<summary>flutter_cache_manager (Dart)</summary>

```dart
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

Luster.loader = (url) async =>
    (await DefaultCacheManager().getSingleFile(url.toString())).readAsBytes();
```

</details>

## Platform notes

### Apple

`LusterUIView` (UIKit) and `LusterNSView` (AppKit) are plain views with the same
settings as properties, so they go anywhere a view can: a stack, a cell, a view
controller's own view.

```swift
let view = LusterUIView(source: .url(url))
view.options = LusterOptions(metalLines: true)
view.badgeAppearance = LusterAppearance(metal: .silver)

let spinner = UIActivityIndicatorView(style: .large)
spinner.startAnimating()
view.placeholderView = spinner
```

Their placeholder is a view, `placeholderView`, laid in the middle at its own size, or
over the whole view if it has none. The badge view shows it and takes it away, so a
spinner can be left turning: one stopped as the badge arrives hides itself before it
can fade.

### Android

`dev.famio.luster.LusterView` is a `TextureView` for the View system; the composable is
`dev.famio.luster.compose.LusterView` in the `luster-compose` module. A drag on either one
turns the badge, inside a scrolling list or a pager too. Call `release()` when you are
done with the View; the composable frees itself when it leaves the composition.

```kotlin
val view = LusterView(context)
view.source = LusterSource.url("https://example.com/badge.svg")
view.options = LusterOptions(metalLines = true)
view.appearance = LusterAppearance(metal = LusterColor.Silver)
view.placeholderView = spinner  // over the view, in your layout
```

The View's placeholder is laid out by you, over the view, as a list's empty view is; the
view only shows it and takes it away. The composable lays its `placeholder` in the
middle, as the Apple views do.

Filament, which draws the badge, is built against Kotlin 2.4's standard library and asks
for `compileSdk` 37, so an app with Luster needs a Kotlin compiler of 2.3 or newer and an
Android Gradle plugin that knows API 37 (9.1 or newer). Neither changes the devices it
runs on.

The engine is built for `arm64-v8a`, and `x86_64` for the emulator. Filament and JNA
bring libraries for 32-bit ABIs too, which an app with Luster cannot use: name the two in
the app's `abiFilters`, so that an APK leaves the rest out and Google Play does not
offer the app to a device with no engine to run. The library brings the keep rules it
needs, so an app that shrinks with R8 has none to add.

```kotlin
android {
    defaultConfig {
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
}
```

### Flutter

The widget draws with Flutter GPU, which the app has to enable, and on Android Flutter
GPU needs the Vulkan backend: try it on a device, because the standard emulator images
run OpenGL ES. A released version brings the engine prebuilt, so the app needs no Rust.
See [the package's README](flutter/luster/README.md) for the setup.

### Web

The engine runs in module workers and `<luster-view>` draws with three.js, which the
page provides. Its settings are attributes: `src`, `metal`, `lighting`,
`lighting-exposure` (EV), `lighting-rotation` (radians), `metal-lines` and
`without-hidden-faces`; `reverse-logo` (a URL), `reverse-text`, `reverse-logo-scale`,
`reverse-text-scale` and `reverse-arrangement`; `resting-tilt`, `resting-spin`, `auto-rotate` and
`auto-rotate-speed`; `entrance` (`spin-left`, `spin-right`, `flip-up` or `flip-down`) and
`entrance-duration` (seconds); and `momentum`, `zoomable` and `rotatable` (the apps'
`rotationEnabled`), which are on unless set to `"false"`. See [the package's README](web/luster/README.md) for bundlers, CDNs and the
rest.

## Examples

| | |
| --- | --- |
| `Examples/LusterDemo` | The iOS demos: open an SVG, pick the lines, the metal, the light and its exposure and rotation, how it turns on its own, the pose it opens on and how it comes on, save a GLB. Two apps, the same demo in each framework: `LusterDemo-SwiftUI` (`LusterView`) and `LusterDemo-UIKit` (`LusterUIView`). `xcodegen generate` first |
| `android/sample` | The Android demos, the same two ways: Luster Compose and Luster View, the second with Views alone. `cd android && ./gradlew :sample:installComposeDebug` or `:sample:installViewsDebug` |
| `flutter/luster/example` | The Flutter demo. `cd flutter/luster/example && fvm flutter run`, after `Scripts/build-flutter-xcframework.sh` for iOS and macOS |
| `Apps/LusterMac` | A macOS app: drop an SVG, pick the metal and the lines, light it or edit a lighting of your own, set how it rests, turns and comes on, export a GLB. A notarized build is on each [release](https://github.com/famio/Luster/releases); `Apps/LusterMac/make-app.sh` builds one |
| `Apps/LusterWeb` | The same app as a page, at [luster.famio.dev](https://luster.famio.dev): the badge is made in the browser, and the SVG never leaves it |

[How it works](docs/how-it-works.md) describes how a badge is built and lit.
[CONTRIBUTING.md](CONTRIBUTING.md) covers building from a checkout, testing and
releasing.

## Acknowledgements

Luster stands on [Minted](https://github.com/haplollc/Minted) by Haplo LLC, which turns
any SVG into a physically lit 3D gold medallion for SwiftUI on iOS.

The idea at the heart of this project is theirs: generate the entire coin from 2D
paths and ship no model files. So is the construction — the gold body, the enamel
cells, the raised wire, the die-struck orange-peel reverse and the studio reflections
that make the metal read as metal. Luster began as a macOS port of that work and grew
from there into full-document SVG reading with colours, the badge and cloisonné
finishes, GLB export, and an engine shared across platforms.

Thank you to the Minted authors for building it and for sharing it openly. Minted is
released under the MIT License, © 2026 Haplo LLC; its notice is reproduced in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

Luster is released under the [MIT License](LICENSE).
