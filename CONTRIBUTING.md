# Contributing

## Building from a checkout

Building the engine needs Rust (`rust/rust-toolchain.toml` pins the version and the
targets), and for Android the NDK and `cargo-ndk`.

```sh
Scripts/build-xcframework.sh           # iOS, the simulator and macOS; regenerates the Swift bindings
Scripts/build-android.sh               # arm64-v8a and x86_64; regenerates the Kotlin bindings
Scripts/build-flutter-xcframework.sh   # the Flutter plugin's engine for iOS, the simulator and macOS
Scripts/build-wasm.sh                  # the web package's engine, into web/luster/engine
```

The first leaves the XCFramework `Package.swift` points at; the second leaves the `.so`
files in `android/luster`; the third leaves the XCFramework the Flutter plugin's
`darwin/luster/Package.swift` points at, and has to run again after a change to the
Rust. On Android the Flutter package builds the engine itself when the app is built.
It pins its Flutter version in `flutter/luster/.fvmrc`.

To use the Android libraries in an app before they are published, put them in the local
Maven repository after `Scripts/build-android.sh`:

```sh
cd android && ./gradlew :luster:publishToMavenLocal :luster-compose:publishToMavenLocal
```

and in the app, add `mavenLocal()` to the repositories and depend on `dev.famio:luster`
(and `dev.famio:luster-compose` for Compose) at the version in
`android/luster/build.gradle.kts`.

## Checks

```sh
cargo test --manifest-path rust/Cargo.toml   # the engine
swift test                                   # the Swift package
Scripts/parity.sh                            # what the engine makes of the fixtures
Scripts/parity.sh wasm                       # the same, built for WebAssembly (Node 24)
(cd web/luster && npm test)                  # how the web package schedules its mints
Scripts/format.sh --lint                     # the Swift's and the Dart's formatting
(cd flutter/luster && fvm flutter test)      # which touches the Flutter widget takes
(cd android && ./gradlew lint)               # Android Lint, over the Kotlin and the resources
```

The Swift is formatted by swift-format, the one in the toolchain (`swift format`), as
`.swift-format` says: four spaces. The Dart is formatted by `dart format`, 100 columns
wide (`formatter:` in `flutter/luster`'s `analysis_options.yaml`). `Scripts/format.sh`
rewrites the files of both; CI fails on anything it would change. Android Lint takes its
warnings for errors; `android/lint.xml` leaves out its notices of newer dependencies.

`fixtures/svg` holds the documents the engine is tested on, and `fixtures/golden` what
it must make of them: the regions it reads, the cells before and after merging, the
pieces struck with the lines plated and left in the metal, with their areas, bounds and
colours, and a hash of every GLB it writes. Anything that moves in one of them is
reported, down to a byte of a badge. CI strikes the same documents on Linux, on both
architectures, and as WebAssembly, against the same hashes: a badge has to be the same
bytes wherever it is made. That is why the engine's maths goes through `libm` rather
than the platform's own (`luster-core/src/math.rs`; clippy refuses the std functions).
`luster golden <dir> <svg>…` writes the dumps, for a change meant to move them or a
document added later.

The letters the reverse is engraved with are outlines in
`luster-core/src/mint/reverse-glyphs.txt`, written from Inter and Noto Sans JP by
`Scripts/reverse-glyphs.py`.

Three of the documents are heavier than the rest on purpose — a scene under gradients,
a wheel of thirty flat colours under a wash, and a wreath of small pieces with thin line
work — because a badge someone actually draws is nothing like a test shape.

## Demos and tools

**`Examples/LusterDemo`** (iOS, the `LusterDemo-SwiftUI` and `LusterDemo-UIKit` apps) takes these launch arguments:

| | |
| --- | --- |
| `-url <url>` | Open on a document on the web |
| `-grayscale <n>` | Open with this much of the badge's colour taken out, 0 to 1 |
| `-status` | Show the status line: how long the badge took, the longest frame gap, what was saved. The UI tests set it |
| `-cycle` | Measure minting and the longest main-thread frame gap |
| `-compare` | The SwiftUI app only: set `LusterView` above `LusterUIView`, to see that they draw alike |

**`android/sample`** (the `compose` and `views` flavors; the second is opened as `dev.famio.luster.sample.views/dev.famio.luster.sample.MainActivity`) takes these intent extras:

| | |
| --- | --- |
| `--es url <url>` | Open on a document on the web (a debug build may fetch plain HTTP from the development machine, 10.0.2.2) |
| `--es backText <text>` | Engrave this text on the badge's back; `--es backLogo Star` a sample logo |
| `--ez bare true` | Show the app's badge alone, to compare stills |
| `--ez list true` | The Compose app only: set badges in a scrolling list; with `--ez stills true`, stills (`LusterSnapshot`) instead |
| `--ez status true` | Show the status line under the table: what the badge reports, how long a mint took, and the longest frame gap |

**`flutter/luster/example`** opens on a document on the web with
`--dart-define=LUSTER_URL=<url>`, and shows the status line under the table with
`--dart-define=LUSTER_STATUS=true`.

**`Tools/LusterShot`** is a headless renderer:

```sh
LusterShot out.png art.svg [--metal-lines] [--off] [--grayscale n] [--background hex|clear] [--size n] [--spin deg] [--tilt deg] [--back-logo logo.svg] [--back-text text] [--logo-scale n] [--text-scale n] [--arrangement vertical|horizontal]
LusterShot --tone-table out.bin   # measures RealityKit's tone mapping for the Flutter view
```

`LUSTER_TIME=1` prints where a scene's time goes.

**`Apps/LusterWeb`** is the macOS app as a page, at [luster.famio.dev](https://luster.famio.dev),
built on `web/luster` from the checkout after `Scripts/build-wasm.sh`:

```sh
cd Apps/LusterWeb && npm install
npm run dev                         # Vite, with the package as it is in web/luster
npm run build && npx wrangler dev   # the build, served as Cloudflare serves it
```

The Site workflow deploys it to Cloudflare Workers once CI has passed on `main`, or when
run by hand, with the repository's `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`.
The page is static: every badge is minted and drawn in the visitor's browser.

## Project layout

- `Package.swift`, `Sources/Luster`, `Sources/LusterUI` — the Swift package. `Luster`
  mints and takes stills; `LusterUI` has the SwiftUI, UIKit and AppKit views.
  `Sources/LusterCore/Generated` is the uniffi output, committed.
- `rust/crates/luster-core` — the engine, in the order a badge is made: `svg` (reading
  and cells), `design` (artwork), `mint` (the plate, the badge, its metal, the reverse's
  engraving), `mesh`
  (extrusion), `cull` (hidden faces), `badge` (assembly) and `export` (GLB). Beneath
  them `geom` and `raster` (paths, booleans, distance fields, tracing), `paint` (face
  colours), `texture`, and `model` and `math`, which use nothing else. `style` is the
  studio every renderer builds: the lighting, how each material is finished, the
  framing and how a drag turns the badge, and what each renderer's numbers are worth,
  RealityKit's measured tone mapping among them, so the renderers cannot drift apart. `studio`
  is a lighting as data, the panels, lamps and surround the showcase and the lamps'
  lighting are written as, and what an app's own studio is read from and kept to. `mints` is how every binding asks for a badge: a few at once, the recent ones
  kept, and one mint shared by everyone asking for the same one
- `rust/crates/luster-ffi` — uniffi bindings for Swift and Kotlin
- `rust/crates/luster-dart` — flutter_rust_bridge bindings, which hand Dart the meshes
  as attribute arrays in flutter_scene's left-handed space
- `rust/crates/luster-cli` — `luster mint|artwork|export|parity|golden`
- `rust/crates/luster-wasm` — wasm-bindgen bindings for the web
- `android/luster` — the Kotlin library: the bindings, `Luster.mint`, `LusterView`
  (Filament) and `LusterSnapshot`
- `android/luster-compose` — the same view as a composable, a thin layer over the stage
  `android/luster` draws with
- `android/sample` — the Android demo
- `flutter/luster` — the Flutter package: `LusterView`, the bindings, and the badge's
  own shader (`shaders/`), which `hook/build.dart` compiles for the app's Flutter SDK
- `web/luster` — the npm package: minting in workers, `<luster-view>` (three.js) and
  `LusterSnapshot`
- `Examples/`, `Apps/`, `Tools/` — the iOS demo, the macOS app and its page, LusterShot
- `Scripts/` — building the engine, the parity check, formatting, releasing

## Releasing

Nothing publishes by itself. A release is prepared here and finished by hand.

```sh
Scripts/release.sh X.Y.Z --dry-run   # set the version, build, check, see the diff
Scripts/release.sh X.Y.Z             # the same, then commit and tag locally
```

It sets the version in the engine, the Flutter package, the Android library and the npm
package, builds the engine for every platform and the web, runs the tests and the parity
checks, packs the
XCFrameworks and points `Package.swift` and the Flutter plugin's
`darwin/luster/Package.swift` at the zips the release will carry — by URL and
checksum, so a consumer never needs Rust. It pushes nothing.

After the tag it commits both manifests back to the local XCFrameworks, so work on the
branch goes on against the engine built from it. That is also why pub.dev is published
from the tag: only there does the plugin's manifest name the release's zip, and a
package published from anywhere else has no engine on iOS and macOS. Nothing in the
branch stops `dart pub publish` there: `publish_to: none` would, but pub.dev's score
reads the default branch's pubspec and marks the repository unverified for it.

When the release is really wanted, from the repository's root:

```sh
git push origin HEAD X.Y.Z
gh release create X.Y.Z rust/target/apple/LusterFFI.xcframework.zip \
  rust/target/flutter/luster_dart.xcframework.zip \
  --draft --verify-tag --title "Luster X.Y.Z" --generate-notes     # the zips the tag names
gh workflow run release.yml -f version=X.Y.Z -f publish=false   # check
gh workflow run release.yml -f version=X.Y.Z -f publish=true    # publish
git checkout X.Y.Z && (cd flutter/luster && dart pub publish); git checkout -
                                          # pub.dev, by hand, once the workflow is done
(cd web/luster && npm publish)            # npm, by hand, with the engine release.sh built
Apps/LusterMac/notarize.sh                # the macOS app, signed and notarized
gh release upload X.Y.Z Apps/LusterMac/.build/Luster-X.Y.Z-macos.zip
```

Packing the npm package copies the licences into it and refuses an engine that is not
this version's release build (`web/luster/scripts/prepack.mjs`).

`notarize.sh` signs the app with the Developer ID in the keychain and has Apple
notarize it, through a notarytool profile stored once with `xcrun notarytool
store-credentials luster-notary`. A download that is not notarized will not open on
macOS 15 until the user overrides it in System Settings.

The zips have to be the ones `release.sh` packed: the engine never builds to the same
bytes twice (the XCFramework's slices come out in any order and its archives carry the
time they were made), so the workflow does not rebuild them. It refuses a tag whose
manifests still point at the local XCFrameworks, checks that the draft's zips have the
checksums the tag carries, runs the tests and builds the Flutter example linked against
them, and only then takes the draft public. The Android libraries go to Maven Central as
`dev.famio:luster` and `dev.famio:luster-compose`, once the Apple side has passed,
signed with the key in the repository's secrets (`SIGNING_KEY`, `SIGNING_PASSWORD`;
the Central Portal token is `MAVEN_CENTRAL_USERNAME` and `MAVEN_CENTRAL_PASSWORD`).
A check run signs them too, without uploading.

A Flutter app needs no Rust either. On iOS and macOS the plugin's Swift package
fetches the release's `luster_dart.xcframework.zip`. For Android, with `publish`, the
workflow also builds the plugin's engine for every target it runs on, signs it with
`CARGOKIT_PRIVATE_KEY` and puts it in a `precompiled_<hash>` prerelease. cargokit, in an app's build, works out the
hash from the package's Rust sources, fetches those files and checks them against the
public key in `rust/crates/luster-dart/cargokit.yaml`. The hash covers luster-dart,
luster-core and the workspace's manifest and lock file (the vendored cargokit is changed
to take in all of them), so a change to the engine alone gets new files. That is why
`dart pub publish` waits for the workflow. `flutter/luster/rust` links to `rust/`, so
the package carries the sources, which the hash and a build from source both need.
`dart run build_tool gen-key` in `flutter/luster/cargokit/build_tool` makes a new key
pair.

`flutter/luster/cargokit` is the copy flutter_rust_bridge 2.13.0 ships
(`frb_example/flutter_package/cargokit`), which is ahead of upstream
irondash/cargokit (it runs on Gradle 9). It differs from that copy in three
places: the crate hash above, precompiled binaries going into a prerelease so
they never become the repository's Latest, and no `build-pod` command, since
the plugin builds with Swift packages. When flutter_rust_bridge moves on, copy
its cargokit over this one and put those three back; CI's `flutter-android`
job builds the example for Android with it.
