import 'dart:convert';

import 'luster.dart';
import 'rust/api/luster.dart' as rust;

/// How a badge is lit: a studio of panels the badge reflects, lamps that
/// shine on it, the surround between them, and how its surfaces are
/// finished. Every platform reads and writes the same JSON ([toJson],
/// [LusterLighting.fromJson]), so a studio built in one app looks the same in
/// another. Angles are radians.
///
/// [showcase] and [off] are the engine's own; [copyWith] on one starts a
/// studio from it.
final class LusterLighting {
  /// A studio of one's own. What it leaves out takes the engine's default:
  /// no panels or lamps, the showcase's surround, polished surfaces. At most
  /// 32 panels, 8 lamps and 8 surround stops; past that, and any number out
  /// of its range, is kept to what the engine can hold.
  const LusterLighting({
    this._panels = const [],
    this._lamps = const [],
    this._surround,
    this._surfaces = LusterSurfaces.polished,
    this._exposure = 0,
    this._rotation = 0,
  }) : _name = null;

  const LusterLighting._named(String name)
    : _name = name,
      _panels = const [],
      _lamps = const [],
      _surround = null,
      _surfaces = LusterSurfaces.polished,
      _exposure = 0,
      _rotation = 0;

  /// A product photographer's studio: strip lights that sweep across the
  /// enamel as a band of sheen when the badge turns, over a dim tent that
  /// keeps plated lines their colour at any angle, and no lamps. The enamel
  /// shows the colours the document paints.
  static const LusterLighting showcase = LusterLighting._named('showcase');

  /// For checking a badge's shape: lamps alone, no reflections, and nothing
  /// that shines.
  static const LusterLighting off = LusterLighting._named('off');

  /// The engine's lightings, by name.
  static const Map<String, LusterLighting> presets = {'showcase': showcase, 'off': off};

  /// Reads a lighting's JSON, kept to what the engine can hold. Throws a
  /// [LusterException] of kind [LusterErrorKind.invalidLighting] for what is
  /// no lighting, or one of a newer version than this engine reads. After
  /// [Luster.init].
  factory LusterLighting.fromJson(String json) => _decode(_engineJson(json));

  /// The engine's lighting by its name, `showcase` or `off`; null for any
  /// other.
  static LusterLighting? named(String name) => presets[name];

  final String? _name;
  final List<LusterPanel> _panels;
  final List<LusterLamp> _lamps;
  final List<LusterSurroundStop>? _surround;
  final LusterSurfaces _surfaces;
  final double _exposure;
  final double _rotation;

  /// The name of one of the engine's lightings; null for one's own.
  String? get name => _name;

  /// What the engine's lighting holds, read from the engine. After
  /// [Luster.init].
  LusterLighting get _contents => _resolved[_name!] ??= LusterLighting.fromJson(_name);
  static final Map<String, LusterLighting> _resolved = {};

  /// The lights the badge reflects, painted into its panorama.
  List<LusterPanel> get panels => _name == null ? _panels : _contents.panels;

  /// The lights that shade it.
  List<LusterLamp> get lamps => _name == null ? _lamps : _contents.lamps;

  /// What the panorama is where no panel is, floor to ceiling; null is the
  /// showcase's.
  List<LusterSurroundStop>? get surround => _name == null ? _surround : _contents.surround;

  LusterSurfaces get surfaces => _name == null ? _surfaces : _contents.surfaces;

  /// Stops of light over the whole studio, -5 to 5: +1 is twice as bright.
  double get exposure => _name == null ? _exposure : _contents.exposure;

  /// Radians about the vertical, panels and lamps alike, but for a lamp
  /// that follows the camera.
  double get rotation => _name == null ? _rotation : _contents.rotation;

  /// The same lighting with what is given changed. On [showcase] or [off],
  /// a studio of one's own that starts from it.
  LusterLighting copyWith({
    List<LusterPanel>? panels,
    List<LusterLamp>? lamps,
    List<LusterSurroundStop>? surround,
    LusterSurfaces? surfaces,
    double? exposure,
    double? rotation,
  }) => LusterLighting(
    panels: panels ?? this.panels,
    lamps: lamps ?? this.lamps,
    surround: surround ?? this.surround,
    surfaces: surfaces ?? this.surfaces,
    exposure: exposure ?? this.exposure,
    rotation: rotation ?? this.rotation,
  );

  /// Its JSON, every field written, as every platform reads it. After
  /// [Luster.init].
  String toJson() => _engineJson(engine);

  /// What the engine is given: the name of one of its own, or the JSON.
  /// JSON has no room for a number that is not finite: a NaN is left out,
  /// to take the field's default, and an infinity is written as a number
  /// past any range, for the engine to keep to its limit.
  String get engine => _name ?? jsonEncode(_finite(_map()));

  Map<String, Object?> _map() => {
    'version': 1,
    'panels': [for (final p in _panels) p._map()],
    'lamps': [for (final l in _lamps) l._map()],
    if (_surround != null) 'surround': [for (final s in _surround) s._map()],
    'surfaces': _surfaces.name,
    'exposure': _exposure,
    'rotation': _rotation,
  };

  static String _engineJson(String lighting) {
    try {
      return rust.lightingJson(lighting: lighting);
    } on rust.LusterError catch (e) {
      throw LusterException(LusterErrorKind.invalidLighting, e.reason);
    }
  }

  static LusterLighting _decode(String json) {
    final m = jsonDecode(json) as Map<String, Object?>;
    return LusterLighting(
      panels: [for (final p in m['panels'] as List) LusterPanel._of(p as Map<String, Object?>)],
      lamps: [for (final l in m['lamps'] as List) LusterLamp._of(l as Map<String, Object?>)],
      surround: [
        for (final s in m['surround'] as List) LusterSurroundStop._of(s as Map<String, Object?>),
      ],
      surfaces: LusterSurfaces.values.byName(m['surfaces'] as String),
      exposure: _number(m['exposure']),
      rotation: _number(m['rotation']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LusterLighting &&
      (_name != null || other._name != null ? _name == other._name : engine == other.engine);

  @override
  int get hashCode => (_name ?? engine).hashCode;

  @override
  String toString() => _name != null ? 'LusterLighting.$_name' : 'LusterLighting($engine)';
}

/// How the badge's surfaces are finished in a studio.
enum LusterSurfaces {
  /// Polished gold and glassy enamel, for a studio of panels: lamps alone
  /// leave its metal dark.
  polished,

  /// Rough everywhere, nothing that shines, for a studio of lamps: panels
  /// alone hardly light it.
  matte,
}

/// The shape of a panel.
enum LusterPanelShape { ellipse, rounded, rectangle }

/// A light the badge reflects, painted into the panorama around it: a flat
/// panel facing the badge. [azimuth] runs from straight ahead of the badge
/// (0) towards its right, [elevation] up from the horizon; [width] and
/// [height] are the angles it spans from the badge. Left at its defaults, it
/// is a small white softbox straight ahead.
final class LusterPanel {
  const LusterPanel({
    this.azimuth = 0,
    this.elevation = 0,
    this.width = 0.5,
    this.height = 0.5,
    this.roll = 0,
    this.shape = LusterPanelShape.rectangle,
    this.softness = 0.25,
    this.color = const LusterColor(1, 1, 1),
    this.intensity = 3.5,
    this.falloffTop = 1,
    this.falloffBottom = 1,
  });

  final double azimuth;
  final double elevation;
  final double width;
  final double height;

  /// How far it is turned about its centre.
  final double roll;
  final LusterPanelShape shape;

  /// How far either side of its edge it fades, as a part of its half-size.
  final double softness;

  /// Linear RGB, 0 to 1 a channel; how bright it is is [intensity].
  final LusterColor color;

  /// Its radiance: the showcase's softbox overhead is 7.5, its strips 3.5 to
  /// 8.
  final double intensity;

  /// What its radiance is multiplied by at its top and at its bottom.
  final double falloffTop;
  final double falloffBottom;

  LusterPanel copyWith({
    double? azimuth,
    double? elevation,
    double? width,
    double? height,
    double? roll,
    LusterPanelShape? shape,
    double? softness,
    LusterColor? color,
    double? intensity,
    double? falloffTop,
    double? falloffBottom,
  }) => LusterPanel(
    azimuth: azimuth ?? this.azimuth,
    elevation: elevation ?? this.elevation,
    width: width ?? this.width,
    height: height ?? this.height,
    roll: roll ?? this.roll,
    shape: shape ?? this.shape,
    softness: softness ?? this.softness,
    color: color ?? this.color,
    intensity: intensity ?? this.intensity,
    falloffTop: falloffTop ?? this.falloffTop,
    falloffBottom: falloffBottom ?? this.falloffBottom,
  );

  LusterPanel._of(Map<String, Object?> m)
    : azimuth = _number(m['azimuth']),
      elevation = _number(m['elevation']),
      width = _number(m['width']),
      height = _number(m['height']),
      roll = _number(m['roll']),
      shape = LusterPanelShape.values.byName(m['shape'] as String),
      softness = _number(m['softness']),
      color = _color(m['color']),
      intensity = _number(m['intensity']),
      falloffTop = _number((m['falloff'] as List)[0]),
      falloffBottom = _number((m['falloff'] as List)[1]);

  Map<String, Object?> _map() => {
    'azimuth': azimuth,
    'elevation': elevation,
    'width': width,
    'height': height,
    'roll': roll,
    'shape': shape.name,
    'softness': softness,
    'color': _rgb(color),
    'intensity': intensity,
    'falloff': [falloffTop, falloffBottom],
  };

  @override
  bool operator ==(Object other) =>
      other is LusterPanel && jsonEncode(_finite(_map())) == jsonEncode(_finite(other._map()));

  @override
  int get hashCode => jsonEncode(_finite(_map())).hashCode;
}

/// A light that shines on the badge, from where [azimuth] and [elevation]
/// say. With no [distance] it is so far that its light is parallel; with one,
/// in lengths of the badge's longer side, it stands that far from the
/// badge's centre, and with a [cone] as well (a half-angle) it is a spot
/// aimed at it. [intensity] is its brightness at the badge's centre, however
/// far it stands: the lamps' lighting has a key of 110 and a fill of 60.
final class LusterLamp {
  const LusterLamp({
    this.azimuth = 0,
    this.elevation = 0,
    this.color = const LusterColor(1, 1, 1),
    this.intensity = 110,
    this.distance,
    this.cone,
    this.coneSoftness = 0.2,
    this.followsCamera = false,
  });

  final double azimuth;
  final double elevation;

  /// Linear RGB, 0 to 1 a channel.
  final LusterColor color;
  final double intensity;
  final double? distance;
  final double? cone;

  /// How much of the cone fades to its edge.
  final double coneSoftness;

  /// Rides on the camera, placed by its view rather than the studio's, and
  /// not turned by the lighting's rotation.
  final bool followsCamera;

  LusterLamp._of(Map<String, Object?> m)
    : azimuth = _number(m['azimuth']),
      elevation = _number(m['elevation']),
      color = _color(m['color']),
      intensity = _number(m['intensity']),
      distance = m['distance'] == null ? null : _number(m['distance']),
      cone = m['cone'] == null ? null : _number(m['cone']),
      coneSoftness = _number(m['coneSoftness']),
      followsCamera = m['followsCamera'] == true;

  Map<String, Object?> _map() => {
    'azimuth': azimuth,
    'elevation': elevation,
    'color': _rgb(color),
    'intensity': intensity,
    if (distance != null) 'distance': distance,
    if (cone != null) 'cone': cone,
    'coneSoftness': coneSoftness,
    'followsCamera': followsCamera,
  };

  @override
  bool operator ==(Object other) =>
      other is LusterLamp && jsonEncode(_finite(_map())) == jsonEncode(_finite(other._map()));

  @override
  int get hashCode => jsonEncode(_finite(_map())).hashCode;
}

/// The surround's colour at an elevation; between stops it is graded.
final class LusterSurroundStop {
  const LusterSurroundStop(this.elevation, this.color);

  final double elevation;

  /// Linear RGB, its radiance.
  final LusterColor color;

  LusterSurroundStop._of(Map<String, Object?> m)
    : elevation = _number(m['elevation']),
      color = _color(m['color']);

  Map<String, Object?> _map() => {'elevation': elevation, 'color': _rgb(color)};

  @override
  bool operator ==(Object other) =>
      other is LusterSurroundStop && other.elevation == elevation && other.color == color;

  @override
  int get hashCode => Object.hash(elevation, color);
}

double _number(Object? v) => (v as num).toDouble();

/// [value] with every number JSON cannot hold made one it can: see
/// [LusterLighting.engine]. In a list, where nothing can be left out, a NaN
/// is 1, the default of every list's numbers (colours, falloffs).
Object? _finite(Object? value) => switch (value) {
  final double v when v.isNaN => 1.0,
  final double v when v.isInfinite => v.sign * 1e30,
  final Map<String, Object?> m => {
    for (final e in m.entries)
      if (!(e.value is double && (e.value as double).isNaN)) e.key: _finite(e.value),
  },
  final List<Object?> l => [for (final v in l) _finite(v)],
  _ => value,
};

LusterColor _color(Object? v) {
  final c = v as List;
  return LusterColor(_number(c[0]), _number(c[1]), _number(c[2]));
}

List<double> _rgb(LusterColor c) => [c.red, c.green, c.blue];
