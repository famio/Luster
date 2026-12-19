import Foundation
internal import LusterCore

/// How a badge is lit: a studio of panels the badge reflects, lamps that
/// shine on it, the surround between them, and how its surfaces are
/// finished. Every platform reads and writes the same JSON (`json()`,
/// `init(json:)`), so a studio built in one app looks the same in another.
/// Angles are radians.
///
/// `showcase` and `off` are the engine's own; a copy of one, changed, is a
/// studio that starts from it. What a studio leaves out takes the engine's
/// default. At most 32 panels, 8 lamps and 8 surround stops are used; past
/// that, and any number out of its range, is kept to what the engine can
/// hold.
public struct LusterLighting: Sendable, Hashable, Codable {
    /// The lights the badge reflects, painted into its panorama.
    public var panels: [LusterPanel]
    /// The lights that shade it.
    public var lamps: [LusterLamp]
    /// What the panorama is where no panel is, floor to ceiling; nil is the
    /// showcase's.
    public var surround: [LusterSurroundStop]?
    public var surfaces: LusterSurfaces
    /// Stops of light over the whole studio, -5 to 5: +1 is twice as bright.
    public var exposure: Float
    /// Radians about the vertical, counterclockwise seen from above, panels
    /// and lamps alike but for a lamp that follows the camera.
    public var rotation: Float

    /// A studio of one's own. Left at its defaults: no lights, a dark room.
    public init(
        panels: [LusterPanel] = [], lamps: [LusterLamp] = [],
        surround: [LusterSurroundStop]? = nil, surfaces: LusterSurfaces = .polished,
        exposure: Float = 0, rotation: Float = 0
    ) {
        self.panels = panels
        self.lamps = lamps
        self.surround = surround
        self.surfaces = surfaces
        self.exposure = exposure
        self.rotation = rotation
    }

    /// A product photographer's studio: strip lights that sweep across the
    /// enamel as a band of sheen when the badge turns, over a dim tent that
    /// keeps plated lines their colour at any angle, and no lamps. The
    /// enamel shows the colours the document paints.
    public static let showcase = engine("showcase")

    /// For checking a badge's shape: lamps alone, no reflections, and nothing
    /// that shines.
    public static let off = engine("off")

    /// The engine's lightings, in the order a picker shows them.
    public static let presets: [LusterLighting] = [.showcase, .off]

    /// The engine's lighting by its name, `showcase` or `off`; nil for any
    /// other.
    public init?(named name: String) {
        switch name {
        case "showcase": self = .showcase
        case "off": self = .off
        default: return nil
        }
    }

    /// The name of the engine's lighting this is, `showcase` or `off`; nil
    /// for one's own.
    public var name: String? {
        if self == .showcase { return "showcase" }
        if self == .off { return "off" }
        return nil
    }

    /// Reads a lighting's JSON as the engine does, kept to what it can hold.
    /// Throws `LusterError.invalidLighting` for what is no lighting, or one
    /// of a newer version than this engine reads.
    public init(json: Data) throws {
        guard let text = String(data: json, encoding: .utf8) else {
            throw LusterError.invalidLighting("the lighting is not UTF-8")
        }
        try self.init(engineJSON: Self.read(text))
    }

    /// Its JSON, every field written, as every platform reads it. JSON has
    /// no room for a number that is not finite: a NaN is left out, to take
    /// the field's default, and an infinity is written as a number past any
    /// range, for the engine to keep to its limit.
    public func json() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Every number is made finite on the way out (`finite`).
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    /// What the engine is given: the name of one of its own, or the JSON.
    var engine: String {
        name ?? String(decoding: json(), as: UTF8.self)
    }

    private static func engine(_ name: String) -> LusterLighting {
        // The engine's own lightings always read.
        try! LusterLighting(engineJSON: read(name))
    }

    private static func read(_ lighting: String) throws -> String {
        do {
            return try LusterCore.lightingJson(lighting: lighting)
        } catch let error as LusterCore.LusterError {
            throw LusterError(error)
        }
    }

    private init(engineJSON: String) throws {
        do {
            self = try JSONDecoder().decode(Self.self, from: Data(engineJSON.utf8))
        } catch {
            throw LusterError.invalidLighting("\(error)")
        }
    }

    // Two lightings are equal when they write the same JSON: a NaN is equal
    // to itself, as it reads the same.
    public static func == (a: Self, b: Self) -> Bool {
        a.json() == b.json()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(json())
    }

    // MARK: Codable

    private enum Keys: String, CodingKey {
        case version, panels, lamps, surround, surfaces, exposure, rotation
    }

    /// The version of the JSON written, and the newest read.
    static let version = 1

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let version = try c.decodeIfPresent(Int.self, forKey: .version), version > Self.version {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: c,
                debugDescription: "the lighting is version \(version), newer than this engine reads"
            )
        }
        panels = try c.decodeIfPresent([LusterPanel].self, forKey: .panels) ?? []
        lamps = try c.decodeIfPresent([LusterLamp].self, forKey: .lamps) ?? []
        surround = try c.decodeIfPresent([LusterSurroundStop].self, forKey: .surround)
        surfaces = try c.decodeIfPresent(LusterSurfaces.self, forKey: .surfaces) ?? .polished
        exposure = try c.decodeIfPresent(Float.self, forKey: .exposure) ?? 0
        rotation = try c.decodeIfPresent(Float.self, forKey: .rotation) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(panels, forKey: .panels)
        try c.encode(lamps, forKey: .lamps)
        try c.encodeIfPresent(surround, forKey: .surround)
        try c.encode(surfaces, forKey: .surfaces)
        try c.encodeIfPresent(finite(exposure), forKey: .exposure)
        try c.encodeIfPresent(finite(rotation), forKey: .rotation)
    }
}

/// How the badge's surfaces are finished in a studio.
public enum LusterSurfaces: String, Sendable, Hashable, Codable, CaseIterable {
    /// Polished gold and glassy enamel, for a studio of panels: lamps alone
    /// leave its metal dark.
    case polished
    /// Rough everywhere, nothing that shines, for a studio of lamps: panels
    /// alone hardly light it.
    case matte
}

/// The shape of a panel: an ellipse, or a rectangle with its corners
/// rounded a lot or a little.
public enum LusterPanelShape: String, Sendable, Hashable, Codable, CaseIterable {
    case ellipse, rounded, rectangle
}

/// A light the badge reflects, painted into the panorama around it: a flat
/// panel facing the badge. `azimuth` runs from straight ahead of the badge
/// (0) towards its right, `elevation` up from the horizon; `width` and
/// `height` are the angles it spans from the badge. Left at its defaults, it
/// is a small white softbox straight ahead.
public struct LusterPanel: Sendable, Hashable, Codable {
    public var azimuth: Float
    public var elevation: Float
    public var width: Float
    public var height: Float
    /// How far it is turned about its centre.
    public var roll: Float
    public var shape: LusterPanelShape
    /// How far either side of its edge it fades, as a part of its half-size.
    public var softness: Float
    /// Linear RGB, 0 to 1 a channel; how bright it is is `intensity`.
    public var color: LusterColor
    /// Its radiance: the showcase's softbox overhead is 7.5, its strips 3.5
    /// to 8.
    public var intensity: Float
    /// What its radiance is multiplied by at its top and at its bottom.
    public var falloffTop: Float
    public var falloffBottom: Float

    public init(
        azimuth: Float = 0, elevation: Float = 0, width: Float = 0.5, height: Float = 0.5,
        roll: Float = 0, shape: LusterPanelShape = .rectangle, softness: Float = 0.25,
        color: LusterColor = LusterColor(red: 1, green: 1, blue: 1), intensity: Float = 3.5,
        falloffTop: Float = 1, falloffBottom: Float = 1
    ) {
        self.azimuth = azimuth
        self.elevation = elevation
        self.width = width
        self.height = height
        self.roll = roll
        self.shape = shape
        self.softness = softness
        self.color = color
        self.intensity = intensity
        self.falloffTop = falloffTop
        self.falloffBottom = falloffBottom
    }

    private enum Keys: String, CodingKey {
        case azimuth, elevation, width, height, roll, shape, softness, color, intensity, falloff
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = LusterPanel()
        azimuth = try c.decodeIfPresent(Float.self, forKey: .azimuth) ?? d.azimuth
        elevation = try c.decodeIfPresent(Float.self, forKey: .elevation) ?? d.elevation
        width = try c.decodeIfPresent(Float.self, forKey: .width) ?? d.width
        height = try c.decodeIfPresent(Float.self, forKey: .height) ?? d.height
        roll = try c.decodeIfPresent(Float.self, forKey: .roll) ?? d.roll
        shape = try c.decodeIfPresent(LusterPanelShape.self, forKey: .shape) ?? d.shape
        softness = try c.decodeIfPresent(Float.self, forKey: .softness) ?? d.softness
        color = try c.decodeIfPresent(RGB.self, forKey: .color)?.color ?? d.color
        intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? d.intensity
        let falloff = try c.decodeIfPresent([Float].self, forKey: .falloff) ?? []
        falloffTop = falloff.count == 2 ? falloff[0] : d.falloffTop
        falloffBottom = falloff.count == 2 ? falloff[1] : d.falloffBottom
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(finite(azimuth), forKey: .azimuth)
        try c.encodeIfPresent(finite(elevation), forKey: .elevation)
        try c.encodeIfPresent(finite(width), forKey: .width)
        try c.encodeIfPresent(finite(height), forKey: .height)
        try c.encodeIfPresent(finite(roll), forKey: .roll)
        try c.encode(shape, forKey: .shape)
        try c.encodeIfPresent(finite(softness), forKey: .softness)
        try c.encode(RGB(color), forKey: .color)
        try c.encodeIfPresent(finite(intensity), forKey: .intensity)
        try c.encode([listed(falloffTop), listed(falloffBottom)], forKey: .falloff)
    }

    public static func == (a: Self, b: Self) -> Bool { sameJSON(a, b) }
    public func hash(into hasher: inout Hasher) { hasher.combine(jsonOf(self)) }
}

/// A light that shines on the badge, from where `azimuth` and `elevation`
/// say. With no `distance` it is so far that its light is parallel; with
/// one, in lengths of the badge's longer side, it stands that far from the
/// badge's centre, and with a `cone` as well (a half-angle) it is a spot
/// aimed at it. `intensity` is its brightness at the badge's centre, however
/// far it stands: the lamps' lighting has a key of 110 and a fill of 60.
public struct LusterLamp: Sendable, Hashable, Codable {
    public var azimuth: Float
    public var elevation: Float
    /// Linear RGB, 0 to 1 a channel.
    public var color: LusterColor
    public var intensity: Float
    public var distance: Float?
    public var cone: Float?
    /// How much of the cone fades to its edge.
    public var coneSoftness: Float
    /// Rides on the camera, placed by its view rather than the studio's, and
    /// not turned by the lighting's rotation.
    public var followsCamera: Bool

    public init(
        azimuth: Float = 0, elevation: Float = 0,
        color: LusterColor = LusterColor(red: 1, green: 1, blue: 1),
        intensity: Float = 110, distance: Float? = nil, cone: Float? = nil,
        coneSoftness: Float = 0.2, followsCamera: Bool = false
    ) {
        self.azimuth = azimuth
        self.elevation = elevation
        self.color = color
        self.intensity = intensity
        self.distance = distance
        self.cone = cone
        self.coneSoftness = coneSoftness
        self.followsCamera = followsCamera
    }

    private enum Keys: String, CodingKey {
        case azimuth, elevation, color, intensity, distance, cone, coneSoftness, followsCamera
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = LusterLamp()
        azimuth = try c.decodeIfPresent(Float.self, forKey: .azimuth) ?? d.azimuth
        elevation = try c.decodeIfPresent(Float.self, forKey: .elevation) ?? d.elevation
        color = try c.decodeIfPresent(RGB.self, forKey: .color)?.color ?? d.color
        intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? d.intensity
        distance = try c.decodeIfPresent(Float.self, forKey: .distance)
        cone = try c.decodeIfPresent(Float.self, forKey: .cone)
        coneSoftness = try c.decodeIfPresent(Float.self, forKey: .coneSoftness) ?? d.coneSoftness
        followsCamera = try c.decodeIfPresent(Bool.self, forKey: .followsCamera) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(finite(azimuth), forKey: .azimuth)
        try c.encodeIfPresent(finite(elevation), forKey: .elevation)
        try c.encode(RGB(color), forKey: .color)
        try c.encodeIfPresent(finite(intensity), forKey: .intensity)
        try c.encodeIfPresent(distance.flatMap(finite), forKey: .distance)
        try c.encodeIfPresent(cone.flatMap(finite), forKey: .cone)
        try c.encodeIfPresent(finite(coneSoftness), forKey: .coneSoftness)
        try c.encode(followsCamera, forKey: .followsCamera)
    }

    public static func == (a: Self, b: Self) -> Bool { sameJSON(a, b) }
    public func hash(into hasher: inout Hasher) { hasher.combine(jsonOf(self)) }
}

/// The surround's colour at an elevation; between stops it is graded.
public struct LusterSurroundStop: Sendable, Hashable, Codable {
    public var elevation: Float
    /// Linear RGB, its radiance.
    public var color: LusterColor

    public init(elevation: Float, color: LusterColor) {
        self.elevation = elevation
        self.color = color
    }

    private enum Keys: String, CodingKey {
        case elevation, color
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        elevation = try c.decodeIfPresent(Float.self, forKey: .elevation) ?? 0
        color =
            try c.decodeIfPresent(RGB.self, forKey: .color)?.color
            ?? LusterColor(red: 0, green: 0, blue: 0)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(finite(elevation), forKey: .elevation)
        try c.encode(RGB(color), forKey: .color)
    }

    public static func == (a: Self, b: Self) -> Bool { sameJSON(a, b) }
    public func hash(into hasher: inout Hasher) { hasher.combine(jsonOf(self)) }
}

/// A colour as the JSON writes it: `[r, g, b]`.
private struct RGB: Codable {
    var color: LusterColor

    init(_ color: LusterColor) { self.color = color }

    init(from decoder: any Decoder) throws {
        let v = try [Float](from: decoder)
        guard v.count == 3 else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "a colour is [r, g, b]"))
        }
        color = LusterColor(red: v[0], green: v[1], blue: v[2])
    }

    func encode(to encoder: any Encoder) throws {
        try [listed(color.red), listed(color.green), listed(color.blue)].encode(to: encoder)
    }
}

/// A number JSON can hold: none for a NaN, to take the field's default,
/// and one past any range for an infinity.
private func finite(_ v: Float) -> Float? {
    if v.isNaN { return nil }
    if v.isInfinite { return v < 0 ? -1e30 : 1e30 }
    return v
}

/// The same in a list, where nothing can be left out: a NaN is 1, the
/// default of every list's numbers (colours, falloffs).
private func listed(_ v: Float) -> Float {
    finite(v) ?? 1
}

private func jsonOf(_ value: some Encodable) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return (try? encoder.encode(value)) ?? Data()
}

private func sameJSON<T: Encodable>(_ a: T, _ b: T) -> Bool {
    jsonOf(a) == jsonOf(b)
}
