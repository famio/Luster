import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';

import 'gestures.dart';
import 'grayscale.dart';
import 'luster.dart';
import 'rust/api/luster.dart' as rust;
import 'stage.dart';

/// A badge minted from an SVG, lit in the studio. Drag to turn it; it keeps
/// spinning briefly with momentum, unless the system asks for reduced motion,
/// and with [LusterView.autoRotationEnabled] goes on turning on its own.
/// Pinch to bring it closer and slide two fingers to look about it; a double
/// tap puts it back.
///
/// The engine runs on its own threads, so minting never blocks the UI
/// isolate. A different [source] gives up a mint in flight; an equal one does
/// nothing.
///
/// Until a badge is on screen the widget shows its [placeholder], if it is
/// given one:
///
/// ```dart
/// LusterView(
///   source: source,
///   placeholder: (context, state) => state is LusterFailed
///       ? const Icon(Icons.error_outline)
///       : const CircularProgressIndicator(),
/// )
/// ```
class LusterView extends StatefulWidget {
  const LusterView({
    super.key,
    required this.source,
    this.options = const LusterOptions(),
    this.appearance = const LusterAppearance(),
    this.momentumEnabled = true,
    this.zoomEnabled = true,
    this.rotationEnabled = true,
    this.restingTilt,
    this.restingSpin,
    this.autoRotationEnabled = false,
    this.autoRotationSpeed,
    this.entrance = LusterEntrance.none,
    this.entranceDuration,
    this.onStateChange,
    this.placeholder,
  });

  final LusterSource? source;
  final LusterOptions options;
  final LusterAppearance appearance;

  /// Whether a flick keeps the badge turning; never while the system asks
  /// for reduced motion.
  final bool momentumEnabled;

  /// Whether a pinch brings the badge closer. Turned off, the badge is put
  /// back at its size.
  final bool zoomEnabled;

  /// Whether a drag turns the badge. Turned off, the badge stops where it is
  /// and a drag is left to what is round the widget, such as a scrolling
  /// list. A pinch still brings it closer, and it still turns on its own and
  /// plays its entrance, which only a pinch then interrupts.
  final bool rotationEnabled;

  /// The tilt the badge opens on, about x, radians: the engine's, slightly
  /// off-axis, unless given. A different one turns the badge to it; it is
  /// kept within the limit a drag has.
  final double? restingTilt;

  /// The spin the badge opens on, about y, radians: the engine's unless
  /// given. A different one turns the badge to it.
  final double? restingSpin;

  /// Whether the badge keeps turning on its own. A touch stops it until this
  /// is turned on again; never while the system asks for reduced motion.
  final bool autoRotationEnabled;

  /// How fast the badge turns on its own, radians a second: the engine's,
  /// about once in twelve seconds, unless given. Above zero it turns
  /// counterclockwise seen from above, its face moving right, as a drag to
  /// the right turns it; below zero the other way. A flick turns it the way
  /// it was flicked.
  final double? autoRotationSpeed;

  /// How a new badge is brought on: at its pose at once unless given. A new
  /// one plays at once on the badge on screen, and waits while the widget is
  /// off the screen. A touch ends a spin where it is, and a flip runs on to
  /// its end. None plays while the system asks for reduced motion.
  final LusterEntrance entrance;

  /// How long an entrance takes: the engine's, a second, unless given.
  final Duration? entranceDuration;

  /// Told of every change: minting, ready with a badge, or failed.
  final ValueChanged<LusterState>? onStateChange;

  /// Shown over the view, in the middle, while a source is set and no badge
  /// is on screen: while the first is struck, given [LusterMinting], and if
  /// it fails, given [LusterFailed]. A badge struck later takes the place of
  /// the one on screen without it.
  final Widget Function(BuildContext context, LusterState state)? placeholder;

  @override
  State<LusterView> createState() => _LusterViewState();
}

class _LusterViewState extends State<LusterView> with SingleTickerProviderStateMixin {
  final BadgeStage stage = BadgeStage();
  Scene get scene => stage.scene;
  bool ready = false;

  /// Whether the engine is loaded, so that the studio can be asked for.
  bool started = false;
  Minting? minting;
  int generation = 0;

  /// The last failure, with the source and options it was for: the
  /// placeholder is told of it only while they are the widget's.
  (LusterFailed, LusterSource?, LusterOptions)? failure;

  /// Why the engine would not start, if it would not: nothing is minted
  /// after, and the placeholder is told of it whatever the source.
  LusterFailed? broken;

  /// Whether the badge on screen has been drawn, so that the placeholder
  /// can go. See [_settle].
  bool settled = false;

  /// Moves on whenever the stage is emptied, giving up a wait for a badge
  /// shown before to be drawn.
  int emptied = 0;

  /// The engine's: read only once it has [started].
  static final rust.Handling handling = BadgeStage.handling;

  // Tilt (about x) and spin (about y), radians: the resting pose once the
  // engine has [started].
  double tilt = 0, spin = 0;
  double velocity = 0;
  bool dragging = false;

  /// Which way the badge turns on its own: the way it was last flicked.
  double direction = 1;

  /// A touch has stopped the badge turning on its own, until it is turned
  /// on again: whoever touched it wants to look.
  bool halted = false;

  /// Whether the system asks for reduced motion, as last built.
  bool still = false;

  /// The screen's size, as last built.
  Size _screen = Size.zero;

  /// Whether any of the widget is on the screen: an entrance moves on only
  /// then, so that it is not played out unseen, in a list's cache, say.
  bool get _onScreen {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || _screen.isEmpty) return true;
    return (box.localToGlobal(Offset.zero) & box.size).overlaps(Offset.zero & _screen);
  }

  /// The resting pose the widget gives, or the engine's.
  (double, double) get _restingPose => (
    (widget.restingTilt ?? handling.restingTilt).clamp(-handling.tiltLimit, handling.tiltLimit),
    widget.restingSpin ?? handling.restingSpin,
  );

  /// Turns the badge on its own the way the widget's speed says, until a
  /// flick.
  void _aim() {
    final speed = widget.autoRotationSpeed ?? handling.autoRotationSpeed;
    if (speed != 0) direction = speed.sign;
  }

  /// The entrance under way, and how far into it the badge is, seconds.
  (LusterEntrance, double)? entering;

  /// How long an entrance takes, seconds.
  double get _entranceDuration =>
      (widget.entranceDuration?.inMicroseconds ?? (handling.entranceDuration * 1e6)) / 1e6;

  /// What is left of the entrance under way: a flip about the badge's own x,
  /// turned after the pose, and a spin to add to the pose's.
  (double, double) get _entranceLeft {
    final entering = this.entering;
    if (entering == null) return (0, 0);
    final (kind, elapsed) = entering;
    final left = rust.entrance(
      kind: kind.engine,
      progress: elapsed / math.max(_entranceDuration, 0.001),
    );
    return (left.flip, left.spin);
  }

  /// Starts the entrance on the badge on screen, unless it has none.
  void _enter() {
    final kind = widget.entrance;
    entering = kind == LusterEntrance.none || still || _entranceDuration <= 0 ? null : (kind, 0);
    _pose();
    if (entering != null) _turnOn();
  }

  /// A touch ends a spin entrance where it is, the spin kept in the pose. A
  /// flip, which no tilt and spin can hold, runs on to its end under the
  /// finger.
  void _settleEntrance() {
    final kind = entering?.$1;
    if (kind != LusterEntrance.spinLeft && kind != LusterEntrance.spinRight) return;
    spin += _entranceLeft.$2;
    entering = null;
    _pose();
  }

  /// Turns the badge to the resting pose the widget gives, stopping it there.
  void _rest() {
    final (restingTilt, restingSpin) = _restingPose;
    tilt = restingTilt;
    spin = restingSpin;
    velocity = 0;
    _pose();
  }

  static const rust.Look atRest = rust.Look(zoom: 1, x: 0, y: 0);

  /// How close a pinch has brought the badge, and where it looks. Kept
  /// across badges, as the pose is.
  rust.Look look = atRest;

  /// The zoom and the point of the badge between the fingers as a pinch
  /// began, while one is going on.
  (double, double, double)? pinch;

  /// A pinch was made since the fingers came down: the one left behind does
  /// not turn the badge.
  bool pinched = false;

  @override
  void initState() {
    super.initState();
    _setUp();
  }

  /// The studio being set up. A badge is struck meanwhile, and waits for it
  /// only to be shown.
  Future<void>? studio;

  Future<void> _setUp() async {
    try {
      await Luster.init();
      if (!mounted) return;
      started = true;
      _rest();
      _aim();
      final appearance = widget.appearance;
      final studio = this.studio = stage.setUp(appearance);
      unawaited(_load(widget.source));
      await studio;
      // The studio is lit last for the appearance it was given, over one
      // asked for meanwhile: that one is lit again.
      if (mounted && widget.appearance != appearance) await stage.light(widget.appearance);
    } catch (e) {
      if (!mounted) return;
      // The badge being struck will not be shown, and is not to report.
      generation++;
      _giveUp();
      final failed = LusterFailed(e);
      setState(() => broken = failed);
      widget.onStateChange?.call(failed);
      return;
    }
    if (!mounted) return;
    setState(() => ready = true);
  }

  @override
  void didUpdateWidget(LusterView old) {
    super.didUpdateWidget(old);
    // Deferred: _load reports state, and a parent that rebuilds on state
    // must not be told while it is still building.
    if (old.source != widget.source || old.options != widget.options) {
      Future.microtask(() => _load(widget.source));
    }
    // Before the engine is up there is no pose or speed to read; `_setUp`
    // takes the widget's by then.
    if (started &&
        (old.restingTilt != widget.restingTilt || old.restingSpin != widget.restingSpin)) {
      _rest();
    }
    if (old.autoRotationSpeed != widget.autoRotationSpeed) {
      if (started) _aim();
      // A new speed starts it again after a touch.
      halted = false;
    }
    // Turned on again, it turns again after a touch.
    if (!old.autoRotationEnabled && widget.autoRotationEnabled) halted = false;
    // A new entrance plays at once on the badge on screen.
    if (old.entrance != widget.entrance &&
        widget.entrance != LusterEntrance.none &&
        stage.showing) {
      _enter();
    }
    if (old.zoomEnabled && !widget.zoomEnabled) {
      pinch = null;
      look = atRest;
    }
    if (old.rotationEnabled && !widget.rotationEnabled) {
      dragging = false;
      velocity = 0;
    }
    if (!widget.rotationEnabled && !widget.zoomEnabled) {
      // The gestures go with both, and tell of no end.
      pinch = null;
      pinched = false;
    }
    // `build` takes the colour out of the finished picture: nothing is lit
    // or plated again for it.
    final relit =
        old.appearance.metal != widget.appearance.metal ||
        old.appearance.lighting != widget.appearance.lighting;
    if (relit && started) {
      // A lighting whose panorama is kept is lit before this returns; one
      // still to be painted draws when it has come.
      final lit = stage.light(widget.appearance);
      if (stage.showing) setState(() {});
      lit.then(
        (lit) {
          if (lit && mounted) setState(() {});
        },
        onError: (Object e) {
          // The lighting's failure, not the badge's: the placeholder is not
          // told.
          if (mounted) widget.onStateChange?.call(LusterFailed(e));
        },
      );
    }
  }

  @override
  void dispose() {
    _frames.dispose();
    _drawn.dispose();
    _giveUp();
    super.dispose();
  }

  // MARK: The badge

  /// Gives up the mint in flight, if any: the engine stops unless someone
  /// else wants the same badge.
  void _giveUp() {
    minting?.cancel();
    minting = null;
  }

  Future<void> _load(LusterSource? source) async {
    // Before the engine is up there is nothing to ask; `_setUp` loads the
    // document the widget has by then. One that would not start is never
    // asked.
    if (!mounted || !started || broken != null) return;
    _giveUp();
    final mine = ++generation;
    if (source == null) {
      entering = null;
      stage.show(null, widget.appearance);
      settled = false;
      emptied++;
      setState(() {});
      _report(const LusterIdle(), source);
      return;
    }
    _report(const LusterMinting(), source);
    final minting = this.minting = Minting(source, widget.options);
    try {
      final badge = await minting.badge();
      try {
        await studio;
      } catch (_) {
        // The studio's failure, which `_setUp` reports.
        return;
      }
      if (!mounted || mine != generation) return;
      stage.show(badge.engine, widget.appearance);
      _enter();
      setState(() {});
      _report(LusterReady(badge), source);
      if (!settled) unawaited(_settle(emptied));
      // Once it is on screen, get ready to turn it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _prepareToTurn(mine));
    } catch (e) {
      // A studio that would not set up is the view's failure, told once.
      try {
        await studio;
      } catch (_) {
        return;
      }
      // A newer document took over; it reports its own state.
      if (mounted && mine == generation) _report(LusterFailed(e), source);
    }
  }

  /// Tells the parent of [state], and keeps a failure for the placeholder,
  /// with the [source] that failed.
  void _report(LusterState state, LusterSource? source) {
    final failure = state is LusterFailed ? (state, source, widget.options) : null;
    if (failure != null || this.failure != null) setState(() => this.failure = failure);
    widget.onStateChange?.call(state);
  }

  /// Lets the placeholder go once the first badge has been drawn. The
  /// frame that first draws it can take a third of a second to rasterize,
  /// and a fade timed from that frame would be over by the next. The frames
  /// after it wait for the raster thread to catch up, so the fade starts
  /// three frames on. A newer source does not stop it: the badge stays on
  /// screen while the next is struck.
  Future<void> _settle(int mine) async {
    for (var frame = 0; frame < 3; frame++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || mine != emptied) return;
    }
    setState(() => settled = true);
  }

  /// What the placeholder is told: the failure of the widget's source and
  /// options, and minting until then, before their mint has begun too.
  LusterState get _placeholderState => switch ((broken, failure)) {
    (final broken?, _) => broken,
    (_, (final failed, final source, final options))
        when source == widget.source && options == widget.options =>
      failed,
    _ => const LusterMinting(),
  };

  /// [view] under the placeholder, if the widget has one. The same with or
  /// without, so that giving the widget one keeps the view.
  Widget _withPlaceholder(BuildContext context, Widget view) {
    final placeholder = widget.placeholder;
    final shown = widget.source != null && !(stage.showing && settled);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        view,
        if (placeholder != null)
          Positioned.fill(
            child: AnimatedSwitcher(
              // There from the first frame, and fading once the badge has been
              // drawn.
              duration: Duration.zero,
              reverseDuration: const Duration(milliseconds: 200),
              switchOutCurve: Curves.easeOut,
              // A placeholder on its way out leaves a touch to the badge. Every
              // child is wrapped alike, under its own key, so that each keeps
              // its state as the others come and go.
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.center,
                children: [
                  for (final child in [...previous, ?current])
                    IgnorePointer(
                      key: child.key,
                      ignoring: !identical(child, current),
                      child: child,
                    ),
                ],
              ),
              child: shown
                  // Its own layer, so that a spinner turning over the view
                  // repaints only itself.
                  ? RepaintBoundary(
                      key: const ValueKey('placeholder'),
                      child: Center(child: placeholder(context, _placeholderState)),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }

  // MARK: Turning it

  void _pose() {
    final (flipLeft, spinLeft) = _entranceLeft;
    stage.pose(tilt, spin + spinLeft, flipLeft);
  }

  // MARK: Bringing it closer

  /// A point in the view, in fractions of it from its middle.
  (double, double) _fraction(Offset local) => (
    local.dx / math.max(_viewSize.width, 1) - 0.5,
    local.dy / math.max(_viewSize.height, 1) - 0.5,
  );

  /// Two fingers or a trackpad, their middle at [local]: the drag gives way
  /// to them without a flick.
  void _pinchStarted(Offset local) {
    if (!stage.showing) return;
    final (atX, atY) = _fraction(local);
    pinched = true;
    pinch = (look.zoom, look.x + atX / look.zoom, look.y + atY / look.zoom);
    setState(() {
      dragging = false;
      velocity = 0;
    });
  }

  /// The pinch is [scale] times its spread as it began, its middle at
  /// [local]: the point of the badge that was there stays there.
  void _pinched(double scale, Offset local) {
    final (zoom, pointX, pointY) = pinch!;
    final (atX, atY) = _fraction(local);
    _see(rust.look(zoom: zoom * scale, pointX: pointX, pointY: pointY, atX: atX, atY: atY));
  }

  void _see(rust.Look look) {
    if (look == this.look) return;
    setState(() => this.look = look);
  }

  void _scaleStarted(ScaleStartDetails d) {
    final pinches = widget.zoomEnabled && d.pointerCount >= 2;
    if (!pinches && !widget.rotationEnabled) return;
    // A trackpad's pinch puts no pointer down. A touch before a badge
    // is on screen leaves the one to come turning.
    if (stage.showing) halted = true;
    _settleEntrance();
    if (pinches) {
      _pinchStarted(d.localFocalPoint);
      return;
    }
    if (pinched) return;
    setState(() {
      dragging = true;
      velocity = 0;
    });
    _turnOn();
  }

  void _scaled(ScaleUpdateDetails d) {
    if (pinch != null) {
      if (d.pointerCount >= 2) _pinched(d.scale, d.localFocalPoint);
      return;
    }
    if (!dragging) return;
    spin += d.focalPointDelta.dx * handling.spinPerPoint;
    tilt = (tilt + d.focalPointDelta.dy * handling.tiltPerPoint).clamp(
      -handling.tiltLimit,
      handling.tiltLimit,
    );
    _pose();
  }

  void _scaleEnded(ScaleEndDetails d) => setState(() {
    pinch = null;
    // Fingers still down: one was added or lifted, and there is no
    // flick.
    if (d.pointerCount == 0) pinched = false;
    final flick = dragging && d.pointerCount == 0 && !still && widget.momentumEnabled;
    dragging = false;
    velocity = flick ? d.velocity.pixelsPerSecond.dx * handling.spinPerPoint : 0;
    if (velocity != 0) direction = velocity.sign;
  });

  /// Draws the badge every frame while it turns. One ticker, started and
  /// stopped: SceneView's `autoTick` makes a new one each time it is turned
  /// on, which its single-ticker state does not allow, and a debug build
  /// shows a red error screen for the frame a turn starts.
  late final Ticker _frames = createTicker(_frame);
  Duration? _lastFrame;

  /// Counts the frames drawn while the badge turns. Only the SceneView
  /// listens: it draws again whenever it is rebuilt, and rebuilding the
  /// rest of the view every frame slows a debug build down until a flick's
  /// speed is lost.
  final ValueNotifier<int> _drawn = ValueNotifier(0);

  /// Starts drawing every frame, if it is not already.
  void _turnOn() {
    if (!_frames.isActive) _frames.start();
  }

  void _frame(Duration elapsed) {
    final last = _lastFrame;
    _lastFrame = elapsed;
    _tick(last == null ? 0 : (elapsed - last).inMicroseconds / 1e6);
    if (!_moving) {
      // At rest: stop drawing every frame, and draw the last pose at full
      // resolution.
      _frames.stop();
      _lastFrame = null;
      setState(() {});
      return;
    }
    _drawn.value++;
  }

  void _tick(double dt) {
    _pace(dt);
    final entering = this.entering;
    if (entering != null && _onScreen) {
      final (kind, elapsed) = entering;
      final now = elapsed + dt;
      this.entering = now < _entranceDuration ? (kind, now) : null;
      _pose();
    }
    final speed = (widget.autoRotationSpeed ?? handling.autoRotationSpeed).abs();
    if (_turningOnItsOwn && velocity.abs() <= speed) {
      // A flick slower than the turn on its own gives way to it.
      velocity = 0;
      spin += direction * speed * dt;
      _pose();
      return;
    }
    if (dragging || velocity == 0) return;
    final coast = rust.coast(velocity: velocity, dt: dt);
    spin += coast.turn;
    velocity = coast.velocity;
    _pose();
  }

  /// How finely the badge is drawn while it turns, as a part of the
  /// display's resolution. It starts where the GPU should keep up
  /// (`_prepareToTurn`), comes down further while frames come too slowly,
  /// and is kept for the next turn; at rest the badge is drawn full again.
  /// flutter_scene's lit shader costs a fixed amount per pixel, and a phone
  /// GPU facing a badge that fills the screen can take a hundred
  /// milliseconds a frame at full resolution and ten at half — past a size
  /// the frame no longer fits the GPU's tile memory. A fast GPU keeps up at
  /// full resolution and is never touched.
  double _turningScale = 1;

  /// What a frame at full resolution costs this device's GPU, in seconds a
  /// million pixels: measured once a process, on the first badge shown.
  static Future<double>? _gpuCost;

  /// What the view measures and how it is seen, as last built: what a
  /// frame drawn away from the screen has to match.
  Size _viewSize = Size.zero;
  Camera? _camera;

  /// Sets the resolution the badge starts turning at, and makes what turning
  /// at it takes, before the first turn. Otherwise the first turn starts at
  /// full resolution: on a phone GPU its first frames take a tenth of a
  /// second, the touches of a flick arrive too far apart for its speed to
  /// be read, and the badge stops dead under the finger; and the coarser
  /// drawing it then falls back to makes its shaders mid-turn, another
  /// tenth of a second.
  Future<void> _prepareToTurn(int mine) async {
    final camera = _camera;
    if (!mounted || mine != generation || camera == null || _viewSize.isEmpty) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixels = _viewSize.width * _viewSize.height * ratio * ratio / 1e6;
    try {
      final cost = await (_gpuCost ??= BadgeStage.forgetting(
        _measureGpu(camera, _viewSize, ratio, pixels),
        () => _gpuCost = null,
      ));
      if (!mounted || mine != generation) return;
      // The scale whose pixels fit a frame, as `_pace` would step to.
      final keepsUp = math.sqrt(_slowFrame / (cost * pixels)) * 0.95;
      _turningScale = math.min(_turningScale, keepsUp.clamp(_coarsest, 1.0));
      if (_turningScale < 1 && !_moving) {
        await scene.warmUp([
          RenderView(
            camera: camera,
            antiAliasingMode: AntiAliasingMode.fxaa,
            renderScale: _turningScale,
          ),
        ]);
      }
    } catch (_) {
      // Only a head start: without it the badge still turns, and `_pace`
      // brings it down.
    }
  }

  /// Draws the scene as the view does, away from the screen, and waits for
  /// the GPU to finish: the quickest of a few tries is what a frame costs.
  /// The first pays for anything not yet made, and a GPU that has been idle
  /// takes a frame or two to get up to speed.
  Future<double> _measureGpu(Camera camera, Size size, double ratio, double pixels) async {
    Future<double> frame() async {
      final watch = Stopwatch()..start();
      final recorder = ui.PictureRecorder();
      scene.render(camera, ui.Canvas(recorder), viewport: Offset.zero & size, pixelRatio: ratio);
      final picture = recorder.endRecording();
      final image = await picture.toImage(1, 1);
      // Reading it back is what waits for the GPU.
      await image.toByteData();
      image.dispose();
      picture.dispose();
      return watch.elapsedMicroseconds / 1e6;
    }

    await frame();
    var quickest = double.infinity;
    for (var i = 0; i < 3; i++) {
      quickest = math.min(quickest, await frame());
    }
    return quickest / pixels;
  }

  /// The frames of this turn so far, and how long they are taking.
  int _turned = 0;
  double _frameTime = 0;

  /// The slowest a frame may take while the badge turns before it is drawn
  /// coarser: 45 frames a second.
  static const _slowFrame = 1 / 45;

  /// The coarsest the badge is drawn while turning.
  static const _coarsest = 0.4;

  void _pace(double dt) {
    // The first frames of a turn are the ones that change resolution.
    if (++_turned <= 3) return;
    _frameTime = _frameTime == 0 ? dt : _frameTime * 0.7 + dt * 0.3;
    if (_turned % 6 == 0 && _frameTime > _slowFrame && _turningScale > _coarsest) {
      // A frame's cost goes with the pixels drawn, the square of the scale:
      // step straight to the scale that should keep up, and a little under.
      final keepsUp = _turningScale * math.sqrt(_slowFrame / _frameTime) * 0.95;
      // At least a tenth down, never below the coarsest. Not `clamp`: just
      // above the coarsest, a tenth down is below it, and `clamp` throws
      // when its bounds cross; thrown from a frame, that leaves the ticker
      // stopped for good, and the badge never coasts again.
      _turningScale = math.max(_coarsest, math.min(keepsUp, _turningScale * 0.9));
      scene.renderScale = _turningScale;
      scene.antiAliasingMode = AntiAliasingMode.fxaa;
      _turned = 0;
      _frameTime = 0;
    }
  }

  /// Whether the badge is turning, under a finger or on its own. Only then
  /// is the scene drawn every frame; at rest it is drawn when something
  /// changes. Drawing a still badge sixty times a second keeps the GPU
  /// flat out for nothing, heats a phone until it slows down, and holds up
  /// the UI thread while each frame waits for the last.
  bool get _moving => dragging || velocity != 0 || entering != null || _turningOnItsOwn;

  /// Whether the badge turns on its own now: asked to, on screen, and with
  /// nothing holding it.
  bool get _turningOnItsOwn =>
      widget.autoRotationEnabled &&
      !halted &&
      widget.autoRotationSpeed != 0 &&
      !still &&
      stage.showing &&
      !dragging &&
      pinch == null &&
      (_down == 0 || !widget.rotationEnabled);

  @override
  Widget build(BuildContext context) {
    still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _screen = MediaQuery.maybeSizeOf(context) ?? Size.zero;
    final moving = _moving;
    // Turning on its own, once it is built with a badge and nothing holds it.
    if (_turningOnItsOwn && !_frames.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _moving) _turnOn();
      });
    }
    if (!moving) _turned = 0;
    scene.renderScale = moving ? _turningScale : 1;
    // Drawn coarser, it is smoothed after the fact rather than sampled four
    // times over: in motion no one sees the difference, and it is the
    // cheaper of the two.
    scene.antiAliasingMode = moving && _turningScale < 1
        ? AntiAliasingMode.fxaa
        : AntiAliasingMode.auto;
    if (!ready) return _withPlaceholder(context, const SizedBox.expand());
    // One finger turns the badge; two, or a trackpad, which counts as two,
    // pinch and slide it. A finger added or lifted ends the gesture, and a
    // finger moving after starts another.
    //
    // Where one finger does not turn it, one is left to what is round the
    // view; where two do nothing either, no gesture is listened for.
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    final view = RawGestureDetector(
      gestures: {
        if (widget.rotationEnabled || widget.zoomEnabled) ...{
          // First, as GestureDetector has them: a tap counts before a pinch does.
          DoubleTapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
                () => DoubleTapGestureRecognizer(debugOwner: this),
                (recognizer) => recognizer
                  ..onDoubleTap = (() => _see(atRest))
                  ..gestureSettings = settings,
              ),
          BadgeGestureRecognizer: GestureRecognizerFactoryWithHandlers<BadgeGestureRecognizer>(
            () => BadgeGestureRecognizer(debugOwner: this),
            (recognizer) => recognizer
              ..oneFinger = widget.rotationEnabled
              ..twoFingers = widget.zoomEnabled
              ..onStart = _scaleStarted
              ..onUpdate = _scaled
              ..onEnd = _scaleEnded
              ..dragStartBehavior = DragStartBehavior.start
              ..gestureSettings = settings,
          ),
        },
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final camera = stage.camera(box.maxWidth / math.max(box.maxHeight, 1), look);
          _viewSize = box.biggest;
          _camera = camera;
          final drawn = ValueListenableBuilder<int>(
            key: _picture,
            valueListenable: _drawn,
            builder: (context, frame, child) => SceneView(
              scene,
              camera: camera,
              // Drawn every frame by `_frames` while it turns, not by
              // SceneView's own ticker.
              autoTick: false,
            ),
          );
          final filter = grayscaleFilter(widget.appearance.grayscale);
          return filter == null ? drawn : ColorFiltered(colorFilter: filter, child: drawn);
        },
      ),
    );
    // The gesture tells of no end when the last finger lifts without moving
    // after another lifted: the fingers are counted here, and the pinch is
    // over once none is down.
    final counted = Listener(
      onPointerDown: (_) {
        _down++;
        if (stage.showing && widget.rotationEnabled) halted = true;
      },
      onPointerUp: (_) => _lifted(),
      onPointerCancel: (_) => _lifted(),
      child: view,
    );
    return _withPlaceholder(context, counted);
  }

  /// Keeps the drawn badge as it is while a filter comes and goes round it.
  final GlobalKey _picture = GlobalKey();

  /// Fingers on the view.
  int _down = 0;

  void _lifted() {
    _down = math.max(0, _down - 1);
    if (_down > 0) return;
    pinch = null;
    pinched = false;
    // Turning on its own again, if it was.
    if (_turningOnItsOwn) _turnOn();
  }
}
