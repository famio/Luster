# luster

Strikes an SVG into a 3D gold enamel badge, and shows it lit and turning.

![An SVG of a great wave on the left, and the enamel badge Luster strikes from it on the right, turning under studio lighting](https://raw.githubusercontent.com/famio/Luster/main/docs/images/hero-light.webp)

Hand it a document and Luster builds the whole object from its paths — the
silhouette, the enamel cells, the raised gold line work, the rolled edge, the
sandblasted reverse — then draws it with flutter_scene or writes it out as GLB.
It ships no 3D model assets and no artwork: everything comes from the document.

The engine is Rust, shared with Luster's Swift package, Kotlin library and npm
package, so the same document gives the same badge, to the byte, on every platform.

## Setup

Luster needs Flutter 3.47.1 or later. The widget draws with Flutter GPU, which
the app has to turn on:

```xml
<!-- ios/Runner/Info.plist, and macos/Runner/Info.plist -->
<key>FLTEnableFlutterGPU</key>
<true/>
```

```xml
<!-- android/app/src/main/AndroidManifest.xml, inside <application> -->
<meta-data android:name="io.flutter.embedding.android.EnableFlutterGPU" android:value="true" />
<meta-data android:name="io.flutter.embedding.android.ImpellerBackend" android:value="vulkan" />
```

On Android Flutter GPU wants the Vulkan backend. The standard emulator images
run Impeller on OpenGL ES, where the scene never comes up, so try it on a device.

The engine comes prebuilt, so the app needs no Rust. On iOS and macOS it comes
through Swift Package Manager, which checks it against the checksum the package
names; Flutter uses Swift Package Manager by default, and an app that has turned
it off cannot use the package there. On Android the files are signed: the
package checks each against its key before using it. Where `rustup` is
installed the Android engine is built from source instead, unless a
`cargokit_options.yaml` at the app's root asks for the prebuilt one:

```yaml
use_precompiled_binaries: true
```

Dart reaches the engine through flutter_rust_bridge, held to the one version its
bindings were generated with: the bridge refuses to start with any other. Another
package in the app that is built on flutter_rust_bridge has to be on that same
version, or `flutter pub get` cannot find one to suit both.

## Use

```dart
import 'package:luster/luster.dart';

LusterView(
  source: LusterSource.url(Uri.parse('https://example.com/badge.svg')),
  options: const LusterOptions(metalLines: true),
  // The engine's silver: await Luster.init() before naming it.
  appearance: LusterAppearance(metal: LusterColor.silver),
  onStateChange: (state) => switch (state) {
    LusterReady(:final badge) => print(badge.designKey),
    LusterFailed(:final error) => print(error), // a LusterException, with its kind
    _ => null,
  },
)
```

Drag to turn the badge; it keeps going with momentum, unless the system asks for
reduced motion or `momentumEnabled` is false. Pinch to bring it up to five times
closer and slide two fingers, or a trackpad's, to look about it; a double tap puts
it back, and `zoomEnabled` set to false leaves it at its size. With `rotationEnabled`
false a drag does not turn it and is left to what is round the widget, such as a scrolling
list; a pinch still works, and the badge still turns on its own and plays its entrance. The badge opens slightly
off-axis: `restingTilt` (about x) and `restingSpin` (about y), in radians, give it another
pose. `autoRotationEnabled` keeps it turning on its own, at `autoRotationSpeed` radians a
second (above zero counterclockwise seen from above, below zero the other way), until it
is touched, and again once it is turned on again; never while the system asks for
reduced motion. `entrance` brings each new badge on turning in (`LusterEntrance.spinLeft` or
`.spinRight`) or turning over from its back (`.flipUp` or `.flipDown`), over
`entranceDuration`; each is named for the way the face moves, so with a negative
`autoRotationSpeed`, `.spinLeft` carries on into the turning. The widget paints
nothing behind the badge: put it in a `ColoredBox`, or in a `Stack` over anything, for a
background.

Minting runs on the engine's own threads, so the UI isolate keeps its frames, and
the previous badge stays on screen while a new one is struck. A different `source`
or `options` mints again; a different `appearance` only re-lights and re-plates.

Until there is a badge to show, the widget can show something of yours in its
place: a spinner while the first badge is struck, a word if it fails. It sits in
the middle and fades as the badge arrives. A badge struck later takes the place of
the one on screen without it.

```dart
LusterView(
  source: source,
  placeholder: (context, state) => state is LusterFailed
      ? const Icon(Icons.error_outline)
      : const CircularProgressIndicator(),
)
```

| What | Type |
| --- | --- |
| The document | `LusterSource.url(uri)`, `.bytes(bytes)`, `.svg(text)` |
| What to strike | `LusterOptions(metalLines:, withoutHiddenFaces:, reverse:)`, the last the logos and texts to [engrave on the back](https://github.com/famio/Luster#engraving-the-back) |
| How to light it | `LusterAppearance(metal:, lighting:, grayscale:)`, with `LusterColor.gold / silver / copper` or any `LusterColor`, and `LusterLighting.showcase / off` or a studio of one's own ([Lighting](https://github.com/famio/Luster#lighting)). `grayscale` takes the colour out, 0 to 1, for a badge [not earned yet](https://github.com/famio/Luster#badges-not-earned-yet) |
| What it is doing | `LusterIdle`, `LusterMinting`, `LusterReady(badge)`, `LusterFailed(error)` |
| Until the badge is up | `placeholder: (context, state) => …`, given `LusterMinting` or `LusterFailed` |

`Luster.init()` loads the engine and flutter_scene's shaders. The widget calls it
itself; calling it at launch gets it done before the first badge is wanted. The
named colours are the engine's, so they are there once it has loaded, and so
is what `LusterLighting.showcase` and `off` hold: `copyWith` on either, or
reading their fields, needs it.

### Without a view

```dart
final badge = await Luster.mint(LusterSource.bytes(bytes),
    options: const LusterOptions(metalLines: true));
final glb = await badge.glb(metal: LusterColor.gold);          // glTF binary
final still = await LusterSnapshot.image(badge, pixelSize: 512); // ui.Image
```

At most two mints run at once across the process, and recent badges are kept,
keyed by the document's bytes and the options, so asking again is immediate;
asking for one already being struck waits for that mint rather than starting
another. A badge's `designKey` names the document and the options it was struck
with: equal keys mean the same badge.

A mint that fails throws a `LusterException`, whose `kind` says why:
`invalidSvg`, `inputTooComplex` or `nothingToMint` for the document,
`unsupportedText` for a text the back cannot be engraved with, `tooLarge`
or `unreadableSource` for where it came from, `engineFailure` for a bug.

A list or a grid wants stills, not a view per row. A still is drawn as the view
draws, and has no background unless it is given one: its alpha is the badge's
coverage. `background:` takes a colour to lay it over instead.

`badge.glb()` writes the same bytes the other platforms write for the same
badge and metal, so two exports can be compared directly.

### From the web

A web source is fetched with `Luster.loader`, by default `dart:io`'s `HttpClient`,
which keeps nothing; documents over 20 MB are refused. On Android the app needs the
`INTERNET` permission, and on macOS the `com.apple.security.network.client`
entitlement, in `DebugProfile.entitlements` and `Release.entitlements`.

To fetch through flutter_cache_manager, as cached_network_image does:

```dart
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

Luster.loader = (url) async =>
    (await DefaultCacheManager().getSingleFile(url.toString())).readAsBytes();
```

A source that cannot be fetched fails with a `LusterException` whose `kind` is
`unreadableSource` (`tooLarge` past the limit). Whatever the loader, the engine
keeps recent badges by the document's bytes, so a document fetched again is not
struck again.

## How it is drawn

The engine hands over the meshes and one sheet of colours, and the widget builds
the scene in Dart with flutter_scene, not a platform view.

flutter_scene's tone curves keep a colour's saturation as it brightens, where
RealityKit's let it fade towards white. The widget draws with no curve of its
own and reads the result through RealityKit's, measured into a table, so a badge
shows the colours it shows on the Apple side.

The badge is drawn every frame only while it turns; at rest it is drawn once,
when something changes. Under a studio with no lamps, the showcase among
them, it is drawn with its own shader
(`shaders/luster_badge.frag`, compiled by `hook/build.dart`): flutter_scene's
standard image-based lighting and nothing else, several times cheaper a pixel
than the standard material. On a GPU too slow for full resolution the widget
starts each turn coarser and comes down further while frames come too slowly.

## License

MIT. See [How it works](https://github.com/famio/Luster/blob/main/docs/how-it-works.md) for how
the badge is made.
