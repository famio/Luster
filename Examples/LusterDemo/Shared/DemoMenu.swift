import Foundation
import LusterUI

/// Everything the demo's menus set.
struct DemoSettings: Equatable {
    /// `-url <url>` opens on a document on the web instead of the first sample.
    var source: LusterSource? =
        DemoSettings.startingURL.map { .url($0) }
        ?? Sample.first.map { .url($0.url) }
    /// What the SVG row shows: the name of the document on the badge.
    var sourceTitle =
        DemoSettings.startingURL.map { $0.deletingPathExtension().lastPathComponent }
        ?? Sample.first?.title ?? "—"

    private static var startingURL: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "-url"), index + 1 < arguments.endIndex
        else { return nil }
        return URL(string: arguments[index + 1])
    }
    /// The lines and the edge's top left in the metal rather than plated in
    /// the art's colours. `-metal-lines` opens on it, for screenshots.
    var metalLines = CommandLine.arguments.contains("-metal-lines")
    /// The metal, the light and the grey. `-lighting off` opens on the lamps'
    /// light and `-grayscale 1` on a grey badge, for screenshots.
    var appearance = LusterAppearance(
        lighting: DemoSettings.startingLighting,
        grayscale: UserDefaults.standard.float(forKey: "grayscale"))

    /// The lighting picked from the menu, before the two sliders below
    /// bring it up or turn it: those keep their values when another is
    /// picked.
    var lighting: LusterLighting {
        get {
            var picked = appearance.lighting
            picked.exposure = 0
            picked.rotation = 0
            return picked
        }
        set {
            let (exposure, rotation) = (lightingExposure, lightingRotation)
            appearance.lighting = newValue
            appearance.lighting.exposure = exposure
            appearance.lighting.rotation = rotation
        }
    }
    /// Stops brighter, or darker below zero, than the lighting picked.
    var lightingExposure: Float {
        get { appearance.lighting.exposure }
        set { appearance.lighting.exposure = newValue }
    }
    /// How far the lighting is turned about the vertical, radians.
    var lightingRotation: Float {
        get { appearance.lighting.rotation }
        set { appearance.lighting.rotation = newValue }
    }

    private static var startingLighting: LusterLighting {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "-lighting"), index + 1 < arguments.endIndex
        else { return .showcase }
        return LusterLighting(named: arguments[index + 1]) ?? .showcase
    }

    /// How fast the badge turns on its own, radians a second; 0, it does
    /// not. Negative turns it the other way.
    var autoRotationSpeed: Float = 0
    /// The pose the badge opens on, and is turned to when another is set.
    var restingTilt = LusterView.restingTilt
    var restingSpin = LusterView.restingSpin
    /// How a new badge is brought on.
    var entrance = LusterEntrance.none
    /// How long it takes, seconds.
    var entranceDuration = Float(LusterView.entranceDuration)
    /// Counts the entrances picked: each makes the view anew, so that it is
    /// seen as an app would show it, coming on at its resting pose.
    var entrancePicks = 0

    /// The logo engraved on the badge's back, if any, and what its row calls
    /// it.
    var backLogo: LusterSource?
    var backLogoTitle = DemoSettings.noLogo
    /// How many times its usual size it is.
    var backLogoScale: Float = 1
    /// The text engraved on the back; empty, there is none.
    var backText = ""
    /// How many times its usual size it is.
    var backTextScale: Float = 1
    /// Whether the text comes before the logo rather than after it.
    var backTextFirst = false
    /// Whether the two are one under the other or side by side.
    var backArrangement = LusterArrangement.automatic

    /// What the Back logo row shows when there is none.
    static let noLogo = "None"

    /// What is engraved on the badge's back.
    var back: LusterBack {
        var parts: [LusterBackPart] = []
        if let backLogo { parts.append(.logo(backLogo, scale: backLogoScale)) }
        if !backText.isEmpty { parts.append(.text(backText, scale: backTextScale)) }
        // Nothing to arrange: the badge is the one with a plain back.
        guard !parts.isEmpty else { return LusterBack() }
        if backTextFirst { parts.reverse() }
        return LusterBack(parts, arrangement: backArrangement)
    }

    var options: LusterOptions { LusterOptions(metalLines: metalLines, back: back) }

    /// Puts `source` on the badge, under `title`.
    mutating func show(_ source: LusterSource, titled title: String) {
        self.source = source
        sourceTitle = title
    }

    /// Puts a file the user picked on the badge, under its name.
    mutating func open(_ url: URL) {
        show(.url(url), titled: url.deletingPathExtension().lastPathComponent)
    }

    /// Engraves a file the user picked on the badge's back.
    mutating func openBackLogo(_ url: URL) {
        backLogo = .url(url)
        backLogoTitle = url.deletingPathExtension().lastPathComponent
    }
}

/// One of the demo's menus: what it is called, its choices, and which one is
/// set. Each is called after the argument it sets, and its choices after the
/// values, so that a row reads as the code that would set it. The SVG and the GLB are not menus: one has a row that opens a
/// file, the other a row that saves one. Nor is the turning: its row has a
/// slider for the speed.
struct DemoMenu: Identifiable {
    struct Item: Identifiable {
        let title: String
        let isOn: (DemoSettings) -> Bool
        let apply: (inout DemoSettings) -> Void
        /// Whether picking it asks for a file, which is then what is set,
        /// rather than applying a value.
        var opensFile = false
        var id: String { title }
    }

    let title: String
    let symbol: String
    let items: [Item]
    /// What the menu's row shows, where that is not the title of the choice
    /// that is set.
    var value: ((DemoSettings) -> String)?
    var id: String { title }

    /// What the menu's row shows: the choice that is set.
    func current(_ settings: DemoSettings) -> String {
        value?(settings) ?? items.first { $0.isOn(settings) }?.title ?? "—"
    }

    /// The row before the menus, which opens an SVG file: `source`.
    static let openTitle = "Source"
    static let openSymbol = "folder"

    /// The row after the menus, which saves the badge as a GLB.
    static let exportTitle = "Export GLB"
    static let exportSymbol = "square.and.arrow.up"

    @MainActor static let lines = choices(
        "Metal lines", "scribble.variable", \.metalLines,
        [("Off", false), ("On", true)])

    @MainActor static let metal = choices(
        "Metal", "paintpalette", \.appearance.metal,
        [
            ("Gold", .gold),
            ("Silver", .silver),
            ("Copper", .copper),
        ])

    @MainActor static let light = choices(
        "Lighting", "lightbulb", \.lighting,
        [("Showcase", .showcase), ("Off", .off)])

    /// Picking one, even the one set, makes the view anew to show it.
    @MainActor static let intro = DemoMenu(
        title: "Entrance", symbol: "sparkles",
        items: [
            ("None", LusterEntrance.none),
            ("Spin left", .spinLeft),
            ("Spin right", .spinRight),
            ("Flip up", .flipUp),
            ("Flip down", .flipDown),
        ].map { name, value in
            Item(
                title: name, isOn: { $0.entrance == value },
                apply: {
                    $0.entrance = value
                    $0.entrancePicks += 1
                })
        })

    /// A sample mark, or a file of the user's own.
    @MainActor static let backLogo = DemoMenu(
        title: "Back logo", symbol: "seal",
        items: ([(DemoSettings.noLogo, nil), ("Star", star)] as [(String, LusterSource?)]).map {
            name, logo in
            Item(
                title: name, isOn: { $0.backLogo == logo },
                apply: {
                    $0.backLogo = logo
                    $0.backLogoTitle = name
                })
        } + [
            Item(
                title: "Open SVG…", isOn: { $0.backLogo != nil && $0.backLogo != star },
                apply: { _ in }, opensFile: true)
        ],
        value: \.backLogoTitle)

    private static let star = LusterSource.svg(
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><polygon points="12,1 \
        14.8,8.1 22.5,8.6 16.6,13.5 18.5,20.9 12,16.8 5.5,20.9 7.4,13.5 1.5,8.6 9.2,8.1"/></svg>
        """)

    /// Which of the logo and the text comes first.
    @MainActor static let backOrder = choices(
        "Back order", "arrow.up.arrow.down", \.backTextFirst,
        [("Logo first", false), ("Text first", true)])

    @MainActor static let backArrangement = choices(
        "Back arrangement", "rectangle.split.1x2", \.backArrangement,
        [("Automatic", .automatic), ("Vertical", .vertical), ("Horizontal", .horizontal)])

    @MainActor private static func choices<Value: Equatable>(
        _ title: String, _ symbol: String,
        _ path: WritableKeyPath<DemoSettings, Value>,
        _ values: [(String, Value)]
    ) -> DemoMenu {
        DemoMenu(
            title: title, symbol: symbol,
            items: values.map { name, value in
                Item(
                    title: name, isOn: { $0[keyPath: path] == value },
                    apply: { $0[keyPath: path] = value })
            })
    }
}

/// One of the demo's sliders, for an argument that is a number: what it is
/// called, its ends and step, and how its value reads.
struct DemoSlider: Identifiable {
    let title: String
    let symbol: String
    let range: ClosedRange<Float>
    let step: Float
    let value: WritableKeyPath<DemoSettings, Float>
    /// What the row's ↺ puts back: the value the demo opens on.
    let reset: Float
    let describe: (Float) -> String
    var id: String { title }

    /// The name of the row's ↺, for VoiceOver and the UI tests.
    var resetTitle: String { "Reset \(title)" }

    /// Stops up or down: +1 is twice as bright.
    @MainActor static let lightingExposure = DemoSlider(
        title: "Lighting exposure", symbol: "sun.max", range: -2...2, step: 0.1,
        value: \.lightingExposure, reset: 0,
        describe: { String(format: "%+.1f EV", $0) })

    /// Counterclockwise seen from above, as a positive auto rotation turns the badge.
    @MainActor static let lightingRotation = DemoSlider(
        title: "Lighting rotation", symbol: "arrow.counterclockwise.circle", range: -3.14...3.14,
        step: 0.01, value: \.lightingRotation, reset: 0,
        describe: { String(format: "%+.2f rad", $0) })

    /// 1 takes all the colour out, for a badge not earned yet.
    @MainActor static let grayscale = DemoSlider(
        title: "Grayscale", symbol: "circle.lefthalf.filled", range: 0...1, step: 0.01,
        value: \.appearance.grayscale, reset: 0,
        describe: { String(format: "%.2f", $0) })

    /// Within the limit a drag has.
    @MainActor static let restingTilt = DemoSlider(
        title: "Resting tilt", symbol: "arrow.up.and.down.circle", range: -0.55...0.55,
        step: 0.01, value: \.restingTilt, reset: LusterView.restingTilt,
        describe: { String(format: "%+.2f rad", $0) })

    @MainActor static let restingSpin = DemoSlider(
        title: "Resting spin", symbol: "arrow.left.and.right.circle", range: -3.14...3.14,
        step: 0.01, value: \.restingSpin, reset: LusterView.restingSpin,
        describe: { String(format: "%+.2f rad", $0) })

    /// 0 is off; to the right the face moves right.
    @MainActor static let autoRotationSpeed = DemoSlider(
        title: "Auto rotation speed", symbol: "arrow.triangle.2.circlepath", range: -3...3,
        step: 0.05, value: \.autoRotationSpeed, reset: 0,
        describe: { $0 == 0 ? "Off" : String(format: "%+.2f rad/s", $0) })

    @MainActor static let entranceDuration = DemoSlider(
        title: "Entrance duration", symbol: "timer", range: 0.2...3, step: 0.1,
        value: \.entranceDuration, reset: Float(LusterView.entranceDuration),
        describe: { String(format: "%.1f s", $0) })

    /// Times the size the logo usually has on the badge.
    @MainActor static let backLogoScale = backScale("Back logo scale", \.backLogoScale)

    /// Times the size the text usually has on the badge.
    @MainActor static let backTextScale = backScale("Back text scale", \.backTextScale)

    @MainActor private static func backScale(
        _ title: String, _ value: WritableKeyPath<DemoSettings, Float>
    ) -> DemoSlider {
        DemoSlider(
            title: title, symbol: "arrow.up.left.and.arrow.down.right", range: 0.1...3, step: 0.1,
            value: value, reset: 1, describe: { String(format: "%.1f", $0) })
    }

    /// Whether `value` is off the one the ↺ puts back, by more than the
    /// slider's steps can miss it.
    func isMoved(_ value: Float) -> Bool { abs(value - reset) > step / 2 }

    /// The value nearest `raw` on the slider's steps.
    func snapped(_ raw: Float) -> Float {
        min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
    }
}

/// The row that sets what is engraved on the badge's back as text, in a dialog.
enum DemoBackText {
    static let title = "Back text"
    static let symbol = "textformat"
    /// What the dialog's empty field shows.
    static let example = "2026.12.29"
    static let hint = "ASCII characters and 年月日, at most 100. Leave it empty for no text."

    /// `typed` with the quotes and dashes the keyboard makes of the plain ones
    /// put back: only ASCII can be engraved.
    static func plain(_ typed: String) -> String {
        typed.replacing(/[‘’]/, with: "'").replacing(/[“”]/, with: "\"")
            .replacing("—", with: "--").replacing("–", with: "-")
    }

    /// What the row shows.
    static func current(_ settings: DemoSettings) -> String {
        settings.backText.isEmpty ? "None" : settings.backText
    }
}

/// The demo's table, top to bottom.
enum DemoRow: Identifiable {
    case open
    case menu(DemoMenu)
    case slider(DemoSlider)
    case backText
    case export

    var id: String {
        switch self {
        case .open: DemoMenu.openTitle
        case .menu(let menu): menu.title
        case .slider(let slider): slider.title
        case .backText: DemoBackText.title
        case .export: DemoMenu.exportTitle
        }
    }

    @MainActor static let all: [DemoRow] = [
        .open, .menu(DemoMenu.lines), .menu(DemoMenu.metal), .menu(DemoMenu.light),
        .slider(.lightingExposure), .slider(.lightingRotation), .slider(.grayscale),
        .slider(.restingTilt), .slider(.restingSpin), .slider(.autoRotationSpeed),
        .menu(DemoMenu.intro), .slider(.entranceDuration),
        .menu(DemoMenu.backLogo), .slider(.backLogoScale), .backText, .slider(.backTextScale),
        .menu(DemoMenu.backOrder), .menu(DemoMenu.backArrangement), .export,
    ]
}
