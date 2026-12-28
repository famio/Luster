import 'dart:async';
import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_gpu/gpu.dart' show StorageMode, gpuContext;
import 'package:flutter_scene/gpu.dart' as gpu;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'grayscale.dart';
import 'luster.dart';
import 'rust/api/luster.dart' as rust;

/// The process's environment, where a platform has one.
final Map<String, String> _environment = kIsWeb ? const {} : io.Platform.environment;

/// One submesh on stage: its geometry is kept so that re-plating only swaps
/// materials.
class _Part {
  _Part(this.node, this.geometry, this.material);
  final Node node;
  final MeshGeometry geometry;
  final rust.Material material;
}

/// What a badge is drawn in, whoever draws it: the badge in the studio,
/// lit, plated and posed. [LusterView] shows one on screen, and
/// [LusterSnapshot] draws one into a still.
class BadgeStage {
  /// Every frame asked for is drawn. flutter_scene would show the last one
  /// again while the GPU is behind, and the view, which draws coarser when
  /// frames come slowly and times a few to see where to start, would take a
  /// slow GPU for a fast one.
  final Scene scene = Scene()..maxGpuFramesInFlight = 0;
  Node? _pivot;
  final List<TextureSource> _sheets = [];
  final List<_Part> _parts = [];

  /// What the badge on stage measures across its face, wide by tall.
  double wide = 1, tall = 1;

  /// Counts calls to [light], so that a later one wins.
  int _lit = 0;

  /// The appearance the latest call to [light] asked for, and the lighting
  /// of it under way: one panorama is painted at a time, and of several
  /// asked for meanwhile, only the last.
  LusterAppearance? _wanted;
  Future<void>? _lighting;
  bool _lightingRuns = false;

  /// The panoramas painted lately, by their key, most recent last: the
  /// showcase's for good, and the last few others shown.
  static final Map<String, Future<_Panorama>> _panoramas = {};

  /// Those of them already painted.
  static final Map<String, _Panorama> _painted = {};
  static const _keptPanoramas = 4;

  /// How long a panorama must have been shown to be kept once another takes
  /// its place: one passed through on a slider is not.
  static const _keepAfter = Duration(milliseconds: 500);

  /// The reverse's sandblast, the same for every badge.
  static Future<Texture2D>? _grit;
  Texture2D? _gritTexture;

  /// RealityKit's tone mapping, as a table, made once.
  static Future<ColorLut>? _tone;

  /// The badge's own shader (`shaders/luster_badge.frag`), loaded once; null
  /// where it could not be, and the badge is drawn with flutter_scene's
  /// standard material instead.
  static Future<_BadgeShader?>? _badgeShader;
  _BadgeShader? _shader;

  /// The lighting the badge is lit by, its panorama, and since when.
  rust.StudioLighting? _litBy;
  _Panorama? _panorama;
  final Stopwatch _shown = Stopwatch();

  /// The lamps' nodes in the scene, placed for the badge's size.
  final List<Node> _lampNodes = [];

  static final rust.Handling handling = rust.handling();

  /// What the studio's light is worth here: the engine's, set by drawing the
  /// same badge on every platform and matching what came out.
  static final rust.SceneCalibration calibration = rust.sceneCalibration();

  /// `LUSTER_EXPOSURE` in the environment overrides the engine's exposure,
  /// for matching it against the other renderers.
  static double get exposure =>
      double.tryParse(_environment['LUSTER_EXPOSURE'] ?? '') ?? calibration.exposure;

  /// Loads the engine and what every badge is drawn with, and lights the
  /// studio for [appearance].
  Future<void> setUp(LusterAppearance appearance) async {
    await Luster.init();
    // None of these waits on another, the panorama least of all.
    final grit = _grit ??= forgetting(_sandblast(), () => _grit = null);
    final toneTable = _tone ??= forgetting(_realityKitTone(), () => _tone = null);
    final shader = _badgeShader ??= forgetting(_BadgeShader.load(), () => _badgeShader = null);
    final studio = _paint('showcase', _showcaseKey);
    // Every one awaited, so that none fails unheard; the first failure is
    // the one thrown.
    await Future.wait([grit, toneTable, shader, studio]);
    _gritTexture = await grit;
    final tone = await toneTable;
    _shader = await shader;
    // flutter_scene's own curves keep a colour's saturation as it
    // brightens, where RealityKit lets it fade towards white, and the
    // pale gold of the Apple side came out orange. With no curve of its
    // own, clamped and read through RealityKit's, the scene shows what
    // RealityKit would.
    scene.toneMapping = ToneMappingMode.linear;
    scene.postProcess.colorGrading.lut = tone;
    await light(appearance);
  }

  /// A shared future that is dropped if it fails, so the next ask tries again.
  static Future<T> forgetting<T>(Future<T> future, void Function() forget) =>
      future.catchError((Object e) {
        forget();
        throw e;
      });

  // MARK: The studio

  /// The panorama of [lighting] (a name or JSON), painted on the engine's
  /// threads and kept while it is among the last few asked for.
  static Future<_Panorama> _paint(String lighting, String key) {
    final kept = _panoramas.remove(key);
    if (kept != null) return _panoramas[key] = kept;
    final painting = forgetting(() async {
      final painted = await rust.studioEnvironment(lighting: lighting);
      final map = await _blurred(await _image(painted.panorama));
      final panorama = _Panorama(key, painted.range, map);
      if (_panoramas.containsKey(key)) _painted[key] = panorama;
      return panorama;
    }(), () => _forget(key));
    _panoramas[key] = painting;
    // The oldest go, but the showcase's, kept for good wherever it stands.
    while (_panoramas.length > _keptPanoramas + 1) {
      _forget(_panoramas.keys.firstWhere((k) => k != _showcaseKey));
    }
    return painting;
  }

  /// Calls to [_blurred] under way, and what the app had set before them.
  static int _blurring = 0;
  static bool _blurredAtOnce = false;

  /// The environment of [panorama], its reflections blurred when this
  /// completes. Left to itself flutter_scene blurs them over the next frames:
  /// a still would keep the sharp ones it starts from, and waiting for the
  /// rest takes seconds where no frames are shown. The setting is
  /// flutter_scene's own, for every environment, so the app's is put back.
  static Future<EnvironmentMap> _blurred(ui.Image panorama) async {
    if (_blurring++ == 0) _blurredAtOnce = EnvironmentMap.synchronousRadiancePrefilter;
    EnvironmentMap.synchronousRadiancePrefilter = true;
    try {
      return await EnvironmentMap.fromUIImages(radianceImage: panorama);
    } finally {
      if (--_blurring == 0) EnvironmentMap.synchronousRadiancePrefilter = _blurredAtOnce;
    }
  }

  /// The panorama of [key] if it is painted and kept, as the most recent.
  static _Panorama? _kept(String key) {
    final painted = _painted[key];
    if (painted != null) _panoramas[key] = _panoramas.remove(key)!;
    return painted;
  }

  static void _forget(String key) {
    _panoramas.remove(key);
    _painted.remove(key);
  }

  /// The showcase's key, which every lighting without a panorama of its own
  /// is drawn with, at no strength.
  static final String _showcaseKey = rust
      .studioLighting(lighting: 'showcase', exposure: 0, rotation: 0)
      .environmentKey;

  /// Turns a direction in this scene into the one the engine's panorama is
  /// laid out by. The engine's panorama puts longitude at atan2(x, -z) in
  /// its right-handed space, flutter_scene reads one at atan2(z, x), and the
  /// badge arrives here with z negated; together that is x and z swapped.
  /// Without it the studio is reflected mirrored across a diagonal: the
  /// same head on, where it is nearly symmetric, and ever further off as
  /// the badge tips, so a turned badge misses the lights it should catch.
  static final vm.Matrix3 _panoramaAxes = vm.Matrix3(0, 0, 1, 0, 1, 0, 1, 0, 0);

  /// [_panoramaAxes] for a panorama turned [rotation] radians: the turn
  /// undone first. With z negated here, the engine's turn the other way
  /// round is this one's.
  static vm.Matrix3 _axesFor(double rotation) => _panoramaAxes * vm.Matrix3.rotationY(rotation);

  static Future<ColorLut> _realityKitTone() async =>
      ColorLut.fromCubeString(await rust.realitykitToneCube());

  static Future<Texture2D> _sandblast() async {
    final t = await rust.sandblast();
    // A normal map is data, not colour.
    return Texture2D.fromPixels(t.rgba, t.width, t.height, content: TextureContent.normal);
  }

  /// Lights and plates the studio for [appearance]. A lighting whose
  /// panorama is kept takes effect at once; one still to be painted waits
  /// for it, the badge lit as it was meanwhile. False when a later call
  /// overtook this one, and the studio is that one's. Throws a
  /// [LusterException] of kind [LusterErrorKind.invalidLighting] for a
  /// lighting the engine cannot read.
  Future<bool> light(LusterAppearance appearance) async {
    final mine = ++_lit;
    _wanted = appearance;
    // A lighting under way takes this one up when it is done; one that
    // finished, even within this same turn, is not waited on.
    if (!_lightingRuns) _lighting = _lightLatest();
    await _lighting;
    return mine == _lit;
  }

  Future<void> _lightLatest() async {
    _lightingRuns = true;
    try {
      await _lightEach();
    } finally {
      _lightingRuns = false;
    }
  }

  Future<void> _lightEach() async {
    for (;;) {
      final wanted = _wanted!;
      final rust.StudioLighting lighting;
      try {
        lighting = rust.studioLighting(lighting: wanted.lighting.engine, exposure: 0, rotation: 0);
      } on rust.LusterError catch (e) {
        throw LusterException(LusterErrorKind.invalidLighting, e.reason);
      }
      final key = lighting.environmentKey.isEmpty ? _showcaseKey : lighting.environmentKey;
      // Kept, it is lit at once, before this returns.
      final panorama =
          _kept(key) ??
          await _paint(lighting.environmentKey.isEmpty ? 'showcase' : lighting.json, key);
      if (!identical(wanted, _wanted)) continue;
      _apply(wanted, lighting, panorama);
      return;
    }
  }

  void _apply(LusterAppearance appearance, rust.StudioLighting lighting, _Panorama panorama) {
    final old = _panorama;
    if (old != null &&
        old.key != panorama.key &&
        old.key != _showcaseKey &&
        _shown.elapsed < _keepAfter) {
      // Passed through: not kept for later.
      _forget(old.key);
    }
    _shown
      ..reset()
      ..start();
    _litBy = lighting;
    _panorama = panorama;
    scene.environment = panorama.map;
    scene.environmentTransform = _axesFor(lighting.rotation);
    scene.environmentIntensity = _environmentWorth;
    scene.exposure = exposure;
    _placeLamps();
    plate(appearance);
  }

  /// What the panorama is worth: nothing for a lighting without one, which
  /// is drawn with the showcase's.
  double get _environmentWorth {
    final lighting = _litBy!;
    if (lighting.environmentKey.isEmpty) return 0;
    return rust.lightingPreset(lighting: lighting.json, range: _panorama!.range).environment;
  }

  /// Puts the lighting's lamps in the scene, placed for the badge on stage.
  /// Filament and RealityKit each take the lamps in their own units; so does
  /// this one, which is what the lighting's lux and the calibration's lamp
  /// unit are for.
  void _placeLamps() {
    for (final old in scene.root.getComponents<DirectionalLightComponent>().toList()) {
      scene.root.removeComponent(old);
    }
    for (final node in _lampNodes) {
      scene.remove(node);
    }
    _lampNodes.clear();
    final lighting = _litBy;
    if (lighting == null) return;
    final worth = lighting.sceneLux * calibration.lampUnit;
    // The lamps are placed for a badge one unit across.
    final size = math.max(math.max(wide, tall), 1e-3);
    for (final lamp in lighting.lamps) {
      final color = vm.Vector3(lamp.color[0], lamp.color[1], lamp.color[2]);
      final position = vm.Vector3(lamp.position[0], lamp.position[1], lamp.position[2])
        ..scale(size);
      final direction = vm.Vector3(lamp.direction[0], lamp.direction[1], lamp.direction[2]);
      // A point's and a spot's intensity is what it gives one unit away.
      final near = worth * lamp.intensity * size * size;
      switch (lamp.kind) {
        case rust.LampKind.directional:
          // The root has no transform of its own, so the lamp's local
          // direction is where it points in the scene.
          scene.root.addComponent(
            DirectionalLightComponent.aimed(
              DirectionalLight(color: color, intensity: worth * lamp.intensity),
              direction,
            ),
          );
        case rust.LampKind.point:
          final node = Node(name: 'lamp')..localTransform = vm.Matrix4.translation(position);
          node.addComponent(PointLightComponent(PointLight(color: color, intensity: near)));
          scene.add(node);
          _lampNodes.add(node);
        case rust.LampKind.spot:
          final node = Node(name: 'lamp')..localTransform = vm.Matrix4.translation(position);
          node.addComponent(
            SpotLightComponent(
              SpotLight(
                color: color,
                intensity: near,
                direction: direction,
                innerConeAngle: lamp.inner,
                outerConeAngle: lamp.outer,
              ),
            ),
          );
          scene.add(node);
          _lampNodes.add(node);
      }
    }
  }

  // MARK: The badge

  /// Puts [badge] on stage in [appearance], at the pose it had; none clears
  /// the stage.
  void show(rust.LusterBadge? badge, LusterAppearance appearance) {
    if (_pivot != null) scene.remove(_pivot!);
    _pivot = null;
    _parts.clear();
    _sheets.clear();
    if (badge == null) return;
    // Every colour the badge wears is on one sheet; the pieces point at it.
    for (final sheet in badge.textures) {
      _sheets.add(_upload(sheet));
    }
    final node = Node(name: 'badge');
    wide = 0;
    tall = 0;
    for (final s in badge.submeshes) {
      final geometry = MeshGeometry.fromArrays(
        positions: s.positions,
        normals: s.normals,
        texCoords: s.texCoords,
        tangents: s.tangents,
        indices: s.indices,
      );
      final material = badge.materials[s.material];
      final part = Node(name: s.name, mesh: Mesh(geometry, _material(material, appearance)));
      _parts.add(_Part(part, geometry, material));
      node.add(part);
      for (var i = 0; i < s.positions.length; i += 3) {
        wide = math.max(wide, s.positions[i].abs() * 2);
        tall = math.max(tall, s.positions[i + 1].abs() * 2);
      }
    }
    scene.add(node);
    _pivot = node;
    pose(_tilt, _spin, _flip);
    // Placed for the badge's size.
    if (_lampNodes.isNotEmpty) _placeLamps();
  }

  /// A sheet with the mip chain the engine made for it: the chain
  /// flutter_scene would make, on the UI thread, where a large sheet's holds
  /// up a frame. Sampled as flutter_scene samples its own.
  static TextureSource _upload(rust.Sheet sheet) {
    final levels = math.min(
      sheet.levels.length,
      gpu.Texture.fullMipCount(sheet.width, sheet.height),
    );
    final texture = gpuContext.createTexture(
      StorageMode.hostVisible,
      sheet.width,
      sheet.height,
      mipLevelCount: levels,
    );
    for (var level = 0; level < levels; level++) {
      texture.overwrite(ByteData.sublistView(sheet.levels[level]), mipLevel: level);
    }
    // flutter_scene's gpu.Texture is flutter_gpu's own wherever this package
    // runs; the analyzer is shown a stand-in for it.
    return GpuTextureSource(texture as gpu.Texture);
  }

  /// Whether there is a badge on stage.
  bool get showing => _parts.isNotEmpty;

  /// Gives the badge on stage the metal [appearance] asks for, in the
  /// lighting it is lit by.
  void plate(LusterAppearance appearance) {
    // A new mesh on the same geometry: flutter_scene keeps the node's render
    // items and takes the new material. Assigning a primitive's material
    // alone is not seen, as the items hold the one they were made with.
    for (final part in _parts) {
      part.node.mesh = Mesh(part.geometry, _material(part.material, appearance));
    }
  }

  Material _material(rust.Material m, LusterAppearance appearance) {
    final lighting = _litBy!;
    final finish = lighting.finishes.firstWhere((f) => f.role == m.role).finish;
    final color = finish.plated ? metalRgba(appearance.metal) : m.color;
    final shader = _shader;
    final panorama = _panorama;
    // A panorama alone is all the badge's shader does. Lamps take the
    // standard material, which adds the panorama's light to theirs.
    if (shader != null && panorama != null && lighting.lamps.isEmpty) {
      return _badgeMaterial(shader, panorama.map, m, finish, color, lighting);
    }
    final material = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(_linear(color.r), _linear(color.g), _linear(color.b), 1)
      ..metallicFactor = finish.metallic
      ..roughnessFactor = finish.roughness
      ..specular = finish.specular;
    // What the document paints on this face; its colour stands for the sides.
    final index = m.texture;
    if (index != null && index < _sheets.length) {
      material.baseColorTexture = _sheets[index];
    }
    if (m.role == rust.MaterialRole.goldBack && _gritTexture != null) {
      material.normalTexture = _gritTexture;
    }
    return material;
  }

  /// The badge's shader, set up as the standard material would be for the
  /// same finish, colour and textures.
  ShaderMaterial _badgeMaterial(
    _BadgeShader shader,
    EnvironmentMap environment,
    rust.Material m,
    rust.Finish finish,
    rust.Rgba color,
    rust.StudioLighting lighting,
  ) {
    final material = ShaderMaterial(
      fragmentShader: shader.flat,
      radianceCubeFragmentShader: shader.cube,
      useEnvironment: true,
    );
    final index = m.texture;
    final normalMap = m.role == rust.MaterialRole.goldBack ? _gritTexture : null;
    // The standard material's dielectric F0 for a specular factor:
    // glass's 4% head on, scaled.
    final f0 = (0.04 * finish.specular).clamp(0.0, 1.0);
    final axes = _axesFor(lighting.rotation).storage;
    material.setUniformBlockFromFloats('BadgeInfo', [
      _linear(color.r), _linear(color.g), _linear(color.b), 1, //
      f0, f0, f0, 0, //
      finish.metallic, finish.roughness, 1, normalMap != null ? 1 : 0, //
      // The environment's strength, and the standard material's specular
      // anti-aliasing.
      _environmentWorth, 0.15, 0.2, 0, //
      axes[0], axes[1], axes[2], 0, //
      axes[3], axes[4], axes[5], 0, //
      axes[6], axes[7], axes[8], 0, //
      0, 0, 0, 1,
    ]);
    material.setTexture(
      'base_color_texture',
      index != null && index < _sheets.length ? _sheets[index] : _BadgeShader.white,
    );
    material.setTexture('normal_texture', normalMap ?? _BadgeShader.white);
    material.setTexture('irradiance_sh', environment.diffuseShTexture);
    return material;
  }

  static double _linear(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

  static Future<ui.Image> _image(rust.Texture t) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(t.rgba, t.width, t.height, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  // MARK: Posing it

  // Read from the engine only when first wanted: a stage can be made before
  // the engine is up.
  late double _tilt = handling.restingTilt, _spin = handling.restingSpin;
  double _flip = 0;

  /// Turns the badge to [tilt] (about x) and [spin] (about y), radians, then
  /// by [flip] about its own x: what is left of a flip entrance, so the badge
  /// turns over about its own axis however it is spun. The engine's meshes
  /// arrive mirrored into flutter_scene's left-handed space (z negated),
  /// which reverses the sense of turns about x and y.
  void pose(double tilt, double spin, [double flip = 0]) {
    _tilt = tilt;
    _spin = spin;
    _flip = flip;
    _pivot?.rotation =
        vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), -tilt) *
        vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), -spin) *
        vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), -flip);
  }

  /// The studio's camera, wide enough to hold the badge in a view [aspect]
  /// wide over tall: the engine's framing, the one every platform uses.
  /// [look] brings it closer to a part of that frame.
  Camera camera(double aspect, [rust.Look? look]) {
    final setup = rust.studioCamera();
    final fov = rust.fieldOfView(width: wide, height: tall, aspect: aspect);
    return _StudioCamera(
      fovRadiansY: fov * math.pi / 180,
      // In front of the face, which looks down -z here.
      position: vm.Vector3(0, 0, -setup.distance),
      target: vm.Vector3.zero(),
      look: look,
    );
  }

  /// The badge drawn into a square [pixelSize] across, as a view draws it,
  /// over [background] or over nothing, [grayscale] of the badge's colour
  /// taken out.
  Future<ui.Image> still(int pixelSize, LusterColor? background, double grayscale) async {
    final size = ui.Size.square(pixelSize.toDouble());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    if (background != null) {
      canvas.drawRect(
        ui.Offset.zero & size,
        ui.Paint()
          ..color = ui.Color.from(
            alpha: 1,
            red: background.red,
            green: background.green,
            blue: background.blue,
          ),
      );
    }
    final filter = grayscaleFilter(grayscale);
    if (filter != null) {
      canvas.saveLayer(ui.Offset.zero & size, ui.Paint()..colorFilter = filter);
    }
    scene.render(camera(1), canvas, viewport: ui.Offset.zero & size);
    if (filter != null) canvas.restore();
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(pixelSize, pixelSize);
    } finally {
      picture.dispose();
    }
  }
}

/// A lighting's panorama, painted, and the radiance its brightest byte
/// stands for.
class _Panorama {
  _Panorama(this.key, this.range, this.map);
  final String key;
  final double range;
  final EnvironmentMap map;
}

/// The badge's shader and its twin for a cubemap environment.
class _BadgeShader {
  _BadgeShader(this.flat, this.cube);
  final gpu.Shader flat;
  final gpu.Shader? cube;

  /// Where a material has no texture of its own: the standard material's
  /// white.
  static final Texture2D white = Texture2D.fromPixels(
    Uint8List.fromList([255, 255, 255, 255]),
    1,
    1,
  );

  static Future<_BadgeShader?> load() async {
    final gpu.Shader? flat, cube;
    try {
      final library = await gpu.loadShaderLibraryAsync(
        'packages/luster/shaders/generated/luster.shaderbundle',
      );
      flat = library?['BadgeFragment'];
      cube = library?['BadgeCubeFragment'];
    } catch (_) {
      return null;
    }
    if (flat == null) return null;
    // On Apple platforms flutter_scene reads a shader's inputs, in the
    // background, before it draws with it, and draws nothing meanwhile.
    // Making a material starts that; a still made at once would be empty.
    ShaderMaterial(fragmentShader: flat, radianceCubeFragmentShader: cube, useEnvironment: true);
    await Scene.preload(physicalMaterials: false);
    return _BadgeShader(flat, cube);
  }
}

/// The studio's camera, brought closer to a part of its frame from where it
/// stands: the light and its reflections stay as they are.
class _StudioCamera extends PerspectiveCamera {
  _StudioCamera({
    required super.fovRadiansY,
    required super.position,
    required super.target,
    this.look,
  });

  final rust.Look? look;

  @override
  CameraProjection get projection {
    final look = this.look;
    final lens = super.projection;
    return look == null || (look.zoom == 1 && look.x == 0 && look.y == 0)
        ? lens
        : _Closer(lens, look);
  }
}

/// [lens]'s picture [look] times larger, moved so that the point of it [look]
/// names is in the middle.
class _Closer extends CameraProjection {
  _Closer(this.lens, this.look);

  final CameraProjection lens;
  final rust.Look look;

  @override
  vm.Matrix4 getProjectionMatrix(double aspectRatio, {vm.Vector2? jitter}) {
    final m = lens.getProjectionMatrix(aspectRatio);
    final zoom = look.zoom;
    m.setEntry(0, 0, m.entry(0, 0) * zoom);
    m.setEntry(1, 1, m.entry(1, 1) * zoom);
    // Moved in the clip's own units, with the jitter after, unscaled.
    m.setEntry(0, 2, m.entry(0, 2) - 2 * zoom * look.x + (jitter?.x ?? 0));
    m.setEntry(1, 2, m.entry(1, 2) + 2 * zoom * look.y + (jitter?.y ?? 0));
    return m;
  }
}
