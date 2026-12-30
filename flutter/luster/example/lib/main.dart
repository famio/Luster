import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:luster/luster.dart';
import 'package:material_ui/material_ui.dart';

/// `--dart-define=LUSTER_CYCLE=true` mints the sample repeatedly and prints the
/// longest gap between frames on the UI isolate while each mint ran, then
/// exits. The UI is kept drawing while a mint runs, so a long gap is a hitch.
const cycle = bool.fromEnvironment('LUSTER_CYCLE');

/// `LUSTER_LIGHTING=off` in the environment opens on the lamps' light, for
/// photographing the same badge the same way on every platform.
final startingLighting = Platform.environment['LUSTER_LIGHTING'] ?? '';

/// The document the demo opens on; any other is opened from a file.
const sample = (asset: 'assets/svg/namiura.svg', title: 'Namiura');

/// `--dart-define=LUSTER_URL=<url>` opens on a document on the web instead.
const startingUrl = String.fromEnvironment('LUSTER_URL');

/// `--dart-define=LUSTER_STATUS=true` shows the status line under the table:
/// what the badge reports, and how long a mint took.
/// A variable, so that the integration test can show it.
var showStatus = const bool.fromEnvironment('LUSTER_STATUS');

void main() {
  // Start the engine without waiting: the badge view waits for it, so the rest
  // of the UI shows at once.
  unawaited(Luster.init());
  runApp(const DemoApp());
}

/// The engine's resting pose and entrance length (luster-core's style.rs):
/// the sliders start on them. The library reads its own from the engine,
/// which is not up yet when the demo's state is made.
const engineRestingTilt = 0.12, engineRestingSpin = -0.35, engineEntranceDuration = 1.0;

/// Follows the system's light or dark appearance, in greys, as the iOS demo
/// does.
class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Luster',
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: const DemoPage(),
  );

  static ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.grey,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
    ),
    scaffoldBackgroundColor: brightness == Brightness.dark ? Colors.black : Colors.white,
  );
}

/// The choices the menus offer, as the iOS demo names them. Each menu is
/// called after the argument it sets.
const metalLinesChoices = [('Off', false), ('On', true)];

/// Each metal is read from the engine when it is used, as the engine may
/// still be loading while the menus show.
final metals = <(String, LusterColor? Function())>[
  ('Gold', () => null), // the engine's own
  ('Silver', () => LusterColor.silver),
  ('Copper', () => LusterColor.copper),
];
const lightings = [('Showcase', LusterLighting.showcase), ('Off', LusterLighting.off)];

/// One of the demo's sliders: what it is called, after the argument it sets,
/// its ends, how many stops there are to one unit, the value its reset
/// button sets, and how the value it sets reads, as it can be copied into an
/// app.
typedef SliderSpec = ({
  String title,
  IconData icon,
  double min,
  double max,
  int perUnit,
  double reset,
  String Function(double value) text,
});

/// [value] on [spec]'s nearest stop, within its ends: stops land on whole
/// fractions of a unit, and exactly 0 at 0.
double _stop(SliderSpec spec, double value) =>
    ((value * spec.perUnit).round() / spec.perUnit).clamp(spec.min, spec.max);

String _radians(double value) => '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)} rad';

/// Stops brighter, or darker below zero, than the lighting picked: +1 is
/// twice as bright.
final SliderSpec lightingExposureSlider = (
  title: 'Lighting exposure',
  icon: CupertinoIcons.sun_max,
  min: -2.0,
  max: 2.0,
  perUnit: 10,
  reset: 0,
  text: (double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} EV',
);

/// How far the lighting is turned about the vertical, radians:
/// counterclockwise seen from above, as a positive auto rotation turns the
/// badge.
final SliderSpec lightingRotationSlider = (
  title: 'Lighting rotation',
  icon: CupertinoIcons.arrow_counterclockwise_circle,
  min: -3.14,
  max: 3.14,
  perUnit: 100,
  reset: 0,
  text: _radians,
);

/// How much of the badge's colour is taken out: 1 for one not earned yet.
final SliderSpec grayscaleSlider = (
  title: 'Grayscale',
  icon: CupertinoIcons.circle_lefthalf_fill,
  min: 0.0,
  max: 1.0,
  perUnit: 20,
  reset: 0,
  text: (double v) => v.toStringAsFixed(2),
);

/// How far the badge leans back at rest, radians, within the limit a drag has.
final SliderSpec restingTiltSlider = (
  title: 'Resting tilt',
  icon: CupertinoIcons.arrow_up_down,
  min: -0.55,
  max: 0.55,
  perUnit: 100,
  reset: engineRestingTilt,
  text: _radians,
);

/// How far the badge is turned at rest, radians.
final SliderSpec restingSpinSlider = (
  title: 'Resting spin',
  icon: CupertinoIcons.rotate_right,
  min: -3.14,
  max: 3.14,
  perUnit: 100,
  reset: engineRestingSpin,
  text: _radians,
);

/// How fast the badge turns on its own, radians a second: 0 is off, and to
/// the right the face moves right.
final SliderSpec autoRotationSpeedSlider = (
  title: 'Auto rotation speed',
  icon: CupertinoIcons.arrow_2_circlepath,
  min: -3.0,
  max: 3.0,
  perUnit: 20,
  reset: 0,
  text: (double v) => v == 0 ? 'Off' : '${v > 0 ? '+' : ''}${v.toStringAsFixed(2)} rad/s',
);

/// How long an entrance takes, seconds.
final SliderSpec entranceDurationSlider = (
  title: 'Entrance duration',
  icon: CupertinoIcons.timer,
  min: 0.2,
  max: 3.0,
  perUnit: 10,
  reset: engineEntranceDuration,
  text: (double v) => '${v.toStringAsFixed(1)} s',
);

/// How a new badge is brought on. Picking one makes the badge view again, so
/// it plays as it would where a view brings a badge on.
const entrances = [
  ('None', LusterEntrance.none),
  ('Spin left', LusterEntrance.spinLeft),
  ('Spin right', LusterEntrance.spinRight),
  ('Flip up', LusterEntrance.flipUp),
  ('Flip down', LusterEntrance.flipDown),
];

/// A logo for the badge's back, and what its row calls it.
typedef BackLogo = ({String title, LusterSource? source});

const BackLogo noBackLogo = (title: 'None', source: null);

/// A sample mark; a file of the user's own can be opened instead.
final BackLogo starBackLogo = (
  title: 'Star',
  source: LusterSource.svg(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><polygon points="12,1 '
    '14.8,8.1 22.5,8.6 16.6,13.5 18.5,20.9 12,16.8 5.5,20.9 7.4,13.5 1.5,8.6 9.2,8.1"/></svg>',
  ),
);

/// Which of the logo and the text on the back comes first.
const backOrders = [('Logo first', false), ('Text first', true)];

const backArrangements = [
  ('Automatic', LusterArrangement.automatic),
  ('Vertical', LusterArrangement.vertical),
  ('Horizontal', LusterArrangement.horizontal),
];

/// How many times its usual size the logo on the back is.
final SliderSpec backLogoScaleSlider = _backScale('Back logo scale');

/// How many times its usual size the text on the back is.
final SliderSpec backTextScaleSlider = _backScale('Back text scale');

SliderSpec _backScale(String title) => (
  title: title,
  icon: CupertinoIcons.arrow_up_left_arrow_down_right,
  min: 0.1,
  max: 3.0,
  perUnit: 10,
  reset: 1,
  text: (double v) => v.toStringAsFixed(1),
);

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  /// The document on screen: bytes from the bundle or a file, or a web URL.
  LusterSource? source;
  set svg(Uint8List bytes) => source = LusterSource.bytes(bytes);
  String svgTitle = sample.title;
  bool metalLines = false;
  String metal = metals.first.$1;
  LusterLighting lighting = switch (startingLighting) {
    'off' => LusterLighting.off,
    _ => LusterLighting.showcase,
  };

  /// What the two sliders under the lighting set; they keep their values
  /// when another lighting is picked.
  double lightingExposure = 0;
  double lightingRotation = 0;
  double grayscale = 0;

  /// How fast the badge turns on its own, radians a second; 0, it does not.
  /// Negative turns it the other way.
  double spin = 0;
  double restingTilt = engineRestingTilt;
  double restingSpin = engineRestingSpin;
  LusterEntrance entrance = LusterEntrance.none;

  /// How long an entrance takes, seconds.
  double entranceDuration = engineEntranceDuration;

  BackLogo backLogo = noBackLogo;
  double backLogoScale = 1;

  /// The text engraved on the badge's back; empty, there is none.
  String backText = '';
  double backTextScale = 1;
  bool backTextFirst = false;
  LusterArrangement backArrangement = LusterArrangement.automatic;

  /// What is engraved on the badge's back.
  LusterBack get back {
    final parts = [
      if (backLogo.source case final logo?) LusterBackPart.logo(logo, scale: backLogoScale),
      if (backText.isNotEmpty) LusterBackPart.text(backText, scale: backTextScale),
    ];
    // Nothing to arrange: the badge is the one with a plain back.
    if (parts.isEmpty) return const LusterBack([]);
    return LusterBack(
      backTextFirst ? parts.reversed.toList() : parts,
      arrangement: backArrangement,
    );
  }

  /// How many times an entrance has been picked: the badge view is made
  /// again for each, so it mints the source again and plays the entrance from
  /// the resting pose, with nothing left of a drag or a turn on its own.
  int entrancesPicked = 0;
  String status = 'loading';

  /// The badge on screen, once it is ready: what the Export GLB row writes out.
  LusterBadge? badge;

  /// Whether the view has a badge up: one stays there while another is
  /// struck, and when that fails.
  bool showsBadge = false;
  bool exporting = false;
  Duration longestFrame = Duration.zero;
  Duration? lastFrame;
  bool minting = false;

  /// Times a mint from the moment it is asked for.
  final Stopwatch mintWatch = Stopwatch();

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addPersistentFrameCallback((stamp) {
      final last = lastFrame;
      if (last != null && stamp - last > longestFrame) longestFrame = stamp - last;
      lastFrame = stamp;
      // A badge at rest is not redrawn, so nothing else asks for frames while
      // a mint runs; asking here keeps them coming.
      if (minting) SchedulerBinding.instance.scheduleFrame();
    });
    if (startingUrl.isNotEmpty) {
      final url = Uri.parse(startingUrl);
      svgTitle = url.pathSegments.last.replaceFirst(RegExp(r'\.svg$', caseSensitive: false), '');
      source = LusterSource.url(url);
      return;
    }
    rootBundle.load(sample.asset).then((data) {
      setState(() => svg = data.buffer.asUint8List());
      if (cycle) _cycle(data.buffer.asUint8List());
    });
  }

  /// Mints fresh copies of the sample (so nothing is cached) and reports the
  /// longest frame while each was in flight.
  Future<void> _cycle(Uint8List base) async {
    await Future<void>.delayed(const Duration(seconds: 3));
    debugPrint('round\tmint+scene ms\tlongest frame gap ms');
    for (var round = 0; round < 6; round++) {
      final bytes = Uint8List.fromList([...base, ...'<!-- $round -->'.codeUnits]);
      longestFrame = Duration.zero;
      final watch = Stopwatch()..start();
      setState(() => svg = bytes);
      while (!status.startsWith('ready')) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (watch.elapsed > const Duration(seconds: 10)) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      debugPrint(
        '$round\t${watch.elapsedMilliseconds}\t'
        '${(longestFrame.inMicroseconds / 1000).toStringAsFixed(1)}',
      );
      status = '';
    }
    debugPrint('done');
    exit(0);
  }

  /// Puts an SVG the user picks on the badge, under its name.
  Future<void> _open() => _pick((bytes, title) {
    svg = bytes;
    svgTitle = title;
  });

  /// Engraves an SVG the user picks on the badge's back.
  Future<void> _openBackLogo() =>
      _pick((bytes, title) => backLogo = (title: title, source: LusterSource.bytes(bytes)));

  /// Asks for the text on the badge's back, engraved once it is done.
  Future<void> _editBackText() async {
    final text = await showDialog<String>(
      context: context,
      builder: (context) => BackTextDialog(text: backText),
    );
    if (text != null && mounted) setState(() => backText = text);
  }

  /// Asks for an SVG file, and sets its bytes and name with [set].
  Future<void> _pick(void Function(Uint8List bytes, String title) set) async {
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['svg']);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final title = file.name.replaceFirst(RegExp(r'\.svg$', caseSensitive: false), '');
      setState(() => set(bytes, title));
    } catch (error) {
      setState(() => status = 'failed: $error');
      _tell("Couldn't open: ${_reason(error)}");
    }
  }

  /// What went wrong, for a person to read.
  static String _reason(Object error) => error is LusterException ? error.message : '$error';

  /// Tells the user, briefly, what saving or opening a file came to, or why
  /// there is no new badge. In place of the message before it: they wait for
  /// each other, and a slider can fail many times.
  void _tell(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Writes the badge on screen as a GLB, in the metal it is shown in, where
  /// the user says.
  Future<void> _export() async {
    final badge = this.badge;
    if (badge == null) return;
    setState(() => exporting = true);
    try {
      final bytes = await badge.glb(metal: metals.firstWhere((m) => m.$1 == metal).$2());
      final saved = await FilePicker.saveFile(
        fileName: '$svgTitle.glb',
        bytes: bytes,
        mimeType: 'model/gltf-binary',
        type: FileType.custom,
        allowedExtensions: ['glb'],
      );
      if (!mounted) return;
      if (saved != null) {
        setState(() => status = 'exported $svgTitle.glb · ${bytes.length ~/ 1024} KB');
        _tell('Saved $svgTitle.glb (${bytes.length ~/ 1024} KB)');
      } else {
        setState(() => status = 'not saved');
        _tell('Not saved');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => status = 'failed: $error');
      _tell("Couldn't save: ${_reason(error)}");
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  void _onState(LusterState state) {
    _setStatus(state);
    if (state is LusterReady) showsBadge = true;
    // With no badge up, the badge's place says it.
    if (state is LusterFailed && showsBadge) {
      _tell("Couldn't make a badge: ${_reason(state.error)}");
    }
  }

  void _setStatus(LusterState state) => setState(() {
    badge = null;
    minting = state is LusterMinting;
    switch (state) {
      case LusterIdle():
        status = 'idle';
      case LusterMinting():
        longestFrame = Duration.zero;
        lastFrame = null;
        mintWatch
          ..reset()
          ..start();
        status = 'minting…';
      case LusterReady(:final badge):
        this.badge = badge;
        status =
            'ready ${badge.designKey.substring(0, 6)} · '
            '${mintWatch.elapsedMilliseconds} ms · longest frame gap '
            '${longestFrame.inMilliseconds} ms';
      case LusterFailed(:final error):
        status = 'failed: $error';
    }
  });

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    // The window is drawn under the system's bars: what they cover at the top, the sides and the
    // bottom, with at least a margin at the last two.
    final insets = MediaQuery.paddingOf(context);
    final sides = EdgeInsets.only(left: 16 + insets.left, right: 16 + insets.right);
    final bottom = math.max(16.0, insets.bottom);
    return Scaffold(
      body: Column(
        children: [
          SizedBox(height: insets.top),
          // A square as wide as the window; the table scrolls in what is left.
          AspectRatio(
            aspectRatio: 1,
            child: LusterView(
              key: ValueKey(entrancesPicked),
              source: source,
              options: LusterOptions(metalLines: metalLines, back: back),
              appearance: LusterAppearance(
                metal: metals.firstWhere((m) => m.$1 == metal).$2(),
                // A lighting of one's own is read from the engine's, so only
                // once a slider is moved, which waits for the engine.
                lighting: lightingExposure == 0 && lightingRotation == 0
                    ? lighting
                    : lighting.copyWith(exposure: lightingExposure, rotation: lightingRotation),
                grayscale: grayscale,
              ),
              restingTilt: restingTilt,
              restingSpin: restingSpin,
              autoRotationEnabled: spin != 0,
              autoRotationSpeed: spin,
              entrance: entrance,
              entranceDuration: Duration(microseconds: (entranceDuration * 1e6).round()),
              onStateChange: _onState,
              placeholder: (context, state) => switch (state) {
                LusterFailed(:final error) => Failure(reason: _reason(error)),
                LusterMinting() => const CircularProgressIndicator(),
                _ => const SizedBox.shrink(),
              },
            ),
          ),
          // Down to the window's bottom edge, under the home indicator or the navigation bar,
          // unless the status line is there: the last row scrolls up clear of it.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    padding: sides.copyWith(top: 16, bottom: showStatus ? 8 : bottom),
                    children: [
                      Material(
                        color: scheme.surfaceContainerHigh,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: ListTile.divideTiles(
                            context: context,
                            tiles: [
                              SettingRow(
                                icon: CupertinoIcons.folder,
                                title: 'Source',
                                value: svgTitle,
                                accessory: CupertinoIcons.chevron_right,
                                onPressed: _open,
                              ),
                              ChoiceMenu(
                                title: 'Metal lines',
                                icon: CupertinoIcons.scribble,
                                choices: metalLinesChoices,
                                selected: metalLines,
                                onSelected: (v) => setState(() => metalLines = v),
                              ),
                              ChoiceMenu(
                                title: 'Metal',
                                icon: CupertinoIcons.paintbrush,
                                choices: [for (final (name, _) in metals) (name, name)],
                                selected: metal,
                                // Only gold is shown until the engine is ready.
                                onSelected: (v) async {
                                  await Luster.init();
                                  if (mounted) setState(() => metal = v);
                                },
                              ),
                              ChoiceMenu(
                                title: 'Lighting',
                                icon: CupertinoIcons.lightbulb,
                                choices: lightings,
                                selected: lighting,
                                onSelected: (v) => setState(() => lighting = v),
                              ),
                              SliderRow(
                                spec: lightingExposureSlider,
                                value: lightingExposure,
                                onChanged: (v) async {
                                  await Luster.init();
                                  if (mounted) setState(() => lightingExposure = v);
                                },
                              ),
                              SliderRow(
                                spec: lightingRotationSlider,
                                value: lightingRotation,
                                onChanged: (v) async {
                                  await Luster.init();
                                  if (mounted) setState(() => lightingRotation = v);
                                },
                              ),
                              SliderRow(
                                spec: grayscaleSlider,
                                value: grayscale,
                                onChanged: (v) => setState(() => grayscale = v),
                              ),
                              SliderRow(
                                spec: restingTiltSlider,
                                value: restingTilt,
                                onChanged: (v) => setState(() => restingTilt = v),
                              ),
                              SliderRow(
                                spec: restingSpinSlider,
                                value: restingSpin,
                                onChanged: (v) => setState(() => restingSpin = v),
                              ),
                              SliderRow(
                                spec: autoRotationSpeedSlider,
                                value: spin,
                                onChanged: (v) => setState(() => spin = v),
                              ),
                              ChoiceMenu(
                                title: 'Entrance',
                                icon: CupertinoIcons.sparkles,
                                choices: entrances,
                                selected: entrance,
                                // Any choice, the one already set too, makes the view again.
                                onSelected: (v) => setState(() {
                                  entrance = v;
                                  entrancesPicked++;
                                  // The badge it is over goes with the view.
                                  badge = null;
                                  showsBadge = false;
                                }),
                              ),
                              SliderRow(
                                spec: entranceDurationSlider,
                                value: entranceDuration,
                                onChanged: (v) => setState(() => entranceDuration = v),
                              ),
                              ChoiceMenu(
                                title: 'Back logo',
                                icon: CupertinoIcons.star,
                                choices: [
                                  for (final logo in [noBackLogo, starBackLogo]) (logo.title, logo),
                                ],
                                selected: backLogo,
                                onSelected: (v) => setState(() => backLogo = v),
                                file: (title: backLogo.title, onOpen: _openBackLogo),
                              ),
                              SliderRow(
                                spec: backLogoScaleSlider,
                                value: backLogoScale,
                                onChanged: (v) => setState(() => backLogoScale = v),
                              ),
                              SettingRow(
                                icon: CupertinoIcons.textformat,
                                title: 'Back text',
                                value: backText.isEmpty ? 'None' : backText,
                                accessory: CupertinoIcons.chevron_right,
                                onPressed: _editBackText,
                              ),
                              SliderRow(
                                spec: backTextScaleSlider,
                                value: backTextScale,
                                onChanged: (v) => setState(() => backTextScale = v),
                              ),
                              ChoiceMenu(
                                title: 'Back order',
                                icon: CupertinoIcons.arrow_up_arrow_down,
                                choices: backOrders,
                                selected: backTextFirst,
                                onSelected: (v) => setState(() => backTextFirst = v),
                              ),
                              ChoiceMenu(
                                title: 'Back arrangement',
                                icon: CupertinoIcons.rectangle_split_3x1,
                                choices: backArrangements,
                                selected: backArrangement,
                                onSelected: (v) => setState(() => backArrangement = v),
                              ),
                              SettingRow(
                                icon: CupertinoIcons.square_arrow_up,
                                title: 'Export GLB',
                                // Until a badge is ready there is nothing to write.
                                onPressed: badge == null || exporting ? null : _export,
                              ),
                            ],
                          ).toList(),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showStatus)
                  Padding(
                    padding: sides.copyWith(bottom: bottom),
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontFamilyFallback: const ['monospace'],
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Where the badge would be, when it could not be made: that it could not,
/// and why.
class Failure extends StatelessWidget {
  const Failure({super.key, required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Icon(CupertinoIcons.exclamationmark_triangle, size: 36, color: scheme.onSurfaceVariant),
          const SizedBox(height: 4),
          Text("Couldn't make a badge", style: TextTheme.of(context).bodyLarge),
          Text(
            reason,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextTheme.of(context).bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Asks for the text on the badge's back, and pops with it once it is done.
class BackTextDialog extends StatefulWidget {
  const BackTextDialog({super.key, required this.text});

  final String text;

  @override
  State<BackTextDialog> createState() => _BackTextDialogState();
}

class _BackTextDialogState extends State<BackTextDialog> {
  late final field = TextEditingController(text: widget.text);

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, field.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Back text'),
    // The keyboard can leave less room than it takes.
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        const Text('ASCII characters and 年月日, at most 100. Leave it empty for no text.'),
        TextField(
          controller: field,
          autofocus: true,
          autocorrect: false,
          // Only ASCII can be engraved.
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          decoration: const InputDecoration(hintText: '2026.12.29'),
          onSubmitted: (_) => _done(),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(onPressed: _done, child: const Text('OK')),
    ],
  );
}

/// A row of the table: an icon and a name, then what is set, then a mark of
/// what a tap does. Greyed out while [onPressed] is null, unless it is a
/// heading that is not [dimmed].
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.accessory,
    required this.onPressed,
    this.dimmed = true,
  });

  final IconData icon;
  final String title;
  final String? value;
  final IconData? accessory;
  final VoidCallback? onPressed;

  /// Whether a row with no [onPressed] is greyed out; a heading is not.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return ListTile(
      enabled: onPressed != null || !dimmed,
      onTap: onPressed,
      minTileHeight: 48,
      leading: Icon(icon, color: scheme.primary),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (value case final value?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          if (accessory case final accessory?) Icon(accessory, size: 16, color: scheme.outline),
        ],
      ),
    );
  }
}

/// A slider's row: its value, which can be copied into an app, over the
/// slider that sets it. Under the icon, a button sets the value back; it is
/// off while the value is on its reset value.
class SliderRow extends StatelessWidget {
  const SliderRow({super.key, required this.spec, required this.value, required this.onChanged});

  final SliderSpec spec;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final perUnit = spec.perUnit;
    final reset = _stop(spec, spec.reset);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingRow(
          icon: spec.icon,
          title: spec.title,
          value: spec.text(value),
          onPressed: null,
          dimmed: false,
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          // The button is centred under the row's icon and reaches into the
          // slider's own padding, so the slider starts where it would without it.
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 40, end: 8),
                child: Slider(
                  value: value,
                  min: spec.min,
                  max: spec.max,
                  divisions: ((spec.max - spec.min) * perUnit).round(),
                  semanticFormatterCallback: spec.text,
                  onChanged: (v) => onChanged(_stop(spec, v)),
                ),
              ),
              PositionedDirectional(
                start: 8,
                child: IconButton(
                  icon: const Icon(CupertinoIcons.arrow_counterclockwise, size: 18),
                  tooltip: 'Reset ${spec.title}',
                  color: ColorScheme.of(context).primary,
                  visualDensity: VisualDensity.compact,
                  onPressed: _stop(spec, value) == reset ? null : () => onChanged(reset),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A row that opens a menu of choices, checking the one that is set, and
/// shows that one as its value. With a [file], a last choice opens one.
class ChoiceMenu<T> extends StatelessWidget {
  const ChoiceMenu({
    super.key,
    required this.title,
    required this.icon,
    required this.choices,
    required this.selected,
    required this.onSelected,
    this.file,
  });

  final String title;
  final IconData icon;
  final List<(String, T)> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  /// What to call the file that is set, when [selected] is none of the
  /// [choices], and what asks for one.
  final ({String title, VoidCallback onOpen})? file;

  @override
  Widget build(BuildContext context) {
    final current = choices.where((c) => c.$2 == selected).firstOrNull;
    Widget mark(bool isOn) => isOn ? const Icon(Icons.check, size: 18) : const SizedBox(width: 18);
    return MenuAnchor(
      // The choices open at the row's end, under what is set.
      style: const MenuStyle(alignment: AlignmentDirectional.bottomEnd),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(title, style: TextTheme.of(context).labelSmall),
        ),
        for (final (name, value) in choices)
          MenuItemButton(
            leadingIcon: mark(value == selected),
            onPressed: () => onSelected(value),
            child: Text(name),
          ),
        if (file case final file?)
          MenuItemButton(
            leadingIcon: mark(current == null),
            onPressed: file.onOpen,
            child: const Text('Open SVG…'),
          ),
      ],
      builder: (context, controller, _) => SettingRow(
        icon: icon,
        title: title,
        value: current?.$1 ?? file?.title ?? '—',
        accessory: CupertinoIcons.chevron_up_chevron_down,
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
