internal import LusterCore

/// An sRGB color.
public struct LusterColor: Sendable, Hashable {
    public var red: Float
    public var green: Float
    public var blue: Float

    public init(red: Float, green: Float, blue: Float) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The engine's default metal: pale gold.
    public static let gold = LusterColor(LusterCore.defaultGold())
    public static let silver = LusterColor(LusterCore.silver())
    public static let copper = LusterColor(LusterCore.copper())

    init(_ rgba: LusterCore.Rgba) {
        self.init(red: rgba.r, green: rgba.g, blue: rgba.b)
    }

    var core: LusterCore.Rgba { .init(r: red, g: green, b: blue, a: 1) }
}

/// How a view brings a new badge on. Each that turns is named for the way
/// the badge's face moves, as a drag that way would move it: `spinRight`
/// turns as a positive `autoRotationSpeed` does, so with a negative one
/// `spinLeft` carries on into the turning the way it goes.
public enum LusterEntrance: String, Sendable, Hashable, CaseIterable {
    /// Shown at its pose at once.
    case none
    /// Turns in about its own vertical axis, a turn and a quarter, its face
    /// moving left, and slows into its pose.
    case spinLeft
    /// As `spinLeft`, its face moving right.
    case spinRight
    /// Shows its back first, then turns over onto its face about its
    /// own horizontal axis, as a coin does, its face coming up from
    /// below.
    case flipUp
    /// As `flipUp`, its face coming down from above.
    case flipDown
}

/// What to strike. Changing any of it rebuilds the badge.
///
/// A badge is the art's silhouette in metal, its fills set into it as enamel
/// that runs on to the edge, recessed below the metal its lines stand in.
///
/// The metal's colour is not here: it changes no part of the badge, only how
/// it is plated, and belongs to `LusterAppearance` (and to `LusterBadge.glb`,
/// for a file).
public struct LusterOptions: Sendable, Hashable {
    /// Leave out the faces no view can see. Worth it for a badge being sent
    /// somewhere, not for one on screen: the search costs more than the
    /// triangles do.
    public var withoutHiddenFaces: Bool
    /// Leave the lines and the edge's top in the metal. By default they are
    /// plated in the colours the document paints on them, each line in its
    /// stroke colour.
    public var metalLines: Bool
    /// What is engraved on the badge's back: nothing unless given.
    public var reverse: LusterReverse

    public init(
        metalLines: Bool = false, withoutHiddenFaces: Bool = false,
        reverse: LusterReverse = .init()
    ) {
        self.metalLines = metalLines
        self.withoutHiddenFaces = withoutHiddenFaces
        self.reverse = reverse
    }
}

/// What is engraved on a badge's back: cut into the metal, its floor polished
/// where the back is satin.
public struct LusterReverse: Sendable, Hashable {
    /// An SVG, engraved wherever it paints: its colours do not matter, and
    /// what it leaves clear stays standing.
    public var logo: LusterSource?
    /// The date the badge was earned, say. Printable ASCII, spaces, line
    /// breaks and 年月日: any other character fails with
    /// `LusterError.unsupportedText`, and more than 100 of them with
    /// `inputTooComplex`.
    public var text: String
    /// How many times its usual size the logo is, 0.1 to 10. Where the badge
    /// has no room for that, logo and text are made smaller together.
    public var logoScale: Float
    /// As `logoScale`, for the text.
    public var textScale: Float
    /// How the logo and the text are set.
    public var arrangement: LusterArrangement

    public init(
        logo: LusterSource? = nil, text: String = "", logoScale: Float = 1, textScale: Float = 1,
        arrangement: LusterArrangement = .automatic
    ) {
        self.logo = logo
        self.text = text
        // As the engine takes them: a NaN would not equal itself.
        self.logoScale = logoScale.isNaN ? 1 : logoScale
        self.textScale = textScale.isNaN ? 1 : textScale
        self.arrangement = arrangement
    }
}

/// How the logo and the text on a badge's back are set.
public enum LusterArrangement: String, Sendable, Hashable, CaseIterable {
    /// As `vertical`, or as `horizontal` on a badge so low that they are much
    /// larger that way.
    case automatic
    /// The logo over the text.
    case vertical
    /// The logo to the left of the text.
    case horizontal
}

/// How a badge is shown. Changing it never rebuilds the badge's geometry.
public struct LusterAppearance: Sendable, Hashable {
    public var metal: LusterColor
    public var lighting: LusterLighting
    /// How much of the badge's colour is taken out, for one not earned yet
    /// say: 0 leaves it as it is, 1 takes all of it and leaves the gloss and
    /// the reflections. Kept within 0...1. Cheap enough to change every frame,
    /// so it can be animated as the badge is earned.
    public var grayscale: Float

    public init(
        metal: LusterColor = .gold, lighting: LusterLighting = .showcase, grayscale: Float = 0
    ) {
        self.metal = metal
        self.lighting = lighting
        self.grayscale = grayscale
    }

    /// `grayscale` as it is used: within 0...1, and 0 for what is no number.
    package var shownGrayscale: Float {
        grayscale.isNaN ? 0 : min(max(grayscale, 0), 1)
    }

    /// The same in colour: what the scene is dressed by. The grey is a filter
    /// on the finished picture, and the scene has no part in it.
    package var inColor: LusterAppearance {
        LusterAppearance(metal: metal, lighting: lighting)
    }
}
