import AppKit
import Combine
import Luster
import LusterMacKit
import LusterUI
import SwiftUI
import UniformTypeIdentifiers

/// An error shown to the user as an alert.
struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// The window's state: what to strike, the loaded artwork, and file loading
/// and export. Holds the badge on stage so export can write it out.
@MainActor
final class AppModel: ObservableObject {
    /// Shared so the app delegate can route Finder open requests to the
    /// single window's model.
    static let shared = AppModel()

    /// The metals offered in the sidebar, as the demos name them.
    static let metals: [(name: String, color: LusterColor)] = [
        ("Gold", .gold), ("Silver", .silver), ("Copper", .copper),
    ]

    @Published var metal: LusterColor = .gold
    /// Showcase, Off, or the custom studio.
    @Published var lightingChoice = LightingChoice.showcase
    /// The custom studio and its editor.
    let studio = StudioEditor()
    /// The badge's pose on screen while the studio is edited, for the map's
    /// ring.
    let pose = LivePose()
    private var studioChanges: AnyCancellable?
    /// The lines and the edge's top left in the metal rather than plated in
    /// the art's colours.
    @Published var metalLines = false
    /// The logo engraved on the badge's back, if any, and the text. Both have
    /// been engraved once already (see `engravable`), so neither can keep the
    /// badge from being struck.
    @Published private(set) var backLogo: SVGDrop.Item?
    @Published private(set) var backText = ""
    /// How many times its usual size each is.
    @Published var backLogoScale: Float = 1
    @Published var backTextScale: Float = 1
    /// Whether the text comes before the logo, and how the two are set.
    @Published var backTextFirst = false
    @Published var backArrangement = LusterArrangement.automatic
    /// Why the text last typed is not the one engraved, if it is not.
    @Published private(set) var backTextProblem: String?
    private var backLogoTrial: Task<Void, Never>?
    private var backTextTrial: Task<Void, Never>?
    /// The pose the badge rests at, radians: the engine's unless moved.
    @Published var restingTilt = LusterView.restingTilt
    @Published var restingSpin = LusterView.restingSpin
    /// Whether the badge keeps turning on its own, how fast, radians a
    /// second, and which way its face moves: 1 right, -1 left.
    @Published var autoRotation = false
    @Published var rotationSpeed = abs(LusterView.autoRotationSpeed)
    @Published var rotationDirection: Float = LusterView.autoRotationSpeed < 0 ? -1 : 1
    /// How a new badge comes on, and how long it takes.
    @Published var entrance = LusterEntrance.none {
        didSet { playedEntrance = entrance }
    }
    @Published var entranceDuration = LusterView.entranceDuration
    /// The entrance the view is given: `entrance`, but for a moment none
    /// while Replay asks for it again, since the view plays one only when it
    /// changes. Making the view anew would play it too, at the cost of a new
    /// RealityKit view and the badge's scene struck again.
    @Published private(set) var playedEntrance = LusterEntrance.none
    private var replay: Task<Void, Never>?
    /// The stage caption.
    @Published private(set) var fileName: String = BadgeFileName.placeholder
    /// The source SVG bytes; nil until a file is loaded.
    @Published private(set) var svgData: Data?
    @Published var isExporting = false
    @Published var alert: AppAlert?

    /// The badge on stage, as the view reports it. Not published: it changes
    /// during a view update. Whether there is one is, a moment later.
    var badge: LusterBadge? {
        didSet {
            let has = badge != nil
            guard has != hasBadge else { return }
            Task { @MainActor in self.hasBadge = self.badge != nil }
        }
    }
    /// Whether there is a badge to export: Export is grey until there is.
    @Published private(set) var hasBadge = false

    init() {
        // The stage is lit by the studio as it is edited.
        studioChanges = studio.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    /// The lighting the badge is shown in: the showcase while Compare is
    /// held.
    var lighting: LusterLighting {
        if studio.comparing { return .showcase }
        switch lightingChoice {
        case .showcase: return .showcase
        case .off: return .off
        case .custom: return studio.studio.lighting
        }
    }

    /// What the engine is asked for, from the sidebar's controls.
    var options: LusterOptions {
        LusterOptions(metalLines: metalLines, back: back)
    }

    private var back: LusterBack {
        var parts: [LusterBackPart] = []
        if let backLogo { parts.append(.logo(.data(backLogo.data), scale: backLogoScale)) }
        if !backText.isEmpty { parts.append(.text(backText, scale: backTextScale)) }
        // Nothing to arrange: the badge is the one with a plain back.
        guard !parts.isEmpty else { return LusterBack() }
        if backTextFirst { parts.reverse() }
        return LusterBack(parts, arrangement: backArrangement)
    }

    var appearance: LusterAppearance {
        LusterAppearance(metal: metal, lighting: lighting)
    }

    /// The speed the view is given, its sign the way the face moves.
    var autoRotationSpeed: Float { rotationDirection * rotationSpeed }

    /// Off the engine's pose by more than half a degree, the most the
    /// sliders' whole degrees miss it by: put back on its mark, no Reset.
    var isAngleMoved: Bool {
        let halfDegree = Float.pi / 360
        return abs(restingTilt - LusterView.restingTilt) > halfDegree
            || abs(restingSpin - LusterView.restingSpin) > halfDegree
    }

    func resetAngle() {
        restingTilt = LusterView.restingTilt
        restingSpin = LusterView.restingSpin
    }

    /// Half a turn on, to see the back, or the face again.
    func turnOver() {
        restingSpin += restingSpin > 0 ? -.pi : .pi
    }

    func replayEntrance() {
        guard entrance != .none else { return }
        replay?.cancel()
        playedEntrance = .none
        // A frame later, so the view sees none before the entrance again.
        replay = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(20))
            guard let self, !Task.isCancelled else { return }
            playedEntrance = entrance
        }
    }

    // MARK: The back

    func pickBackLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.svg]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose an SVG to engrave on the back")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        backLogoTrial?.cancel()
        switch SVGDrop.read(contentsOf: url) {
        case .success(let logo):
            backLogoTrial = Task {
                do {
                    try await Self.engrave(.logo(.data(logo.data)))
                    if !Task.isCancelled { backLogo = logo }
                } catch {
                    if !Task.isCancelled { reportBackLogo(error) }
                }
            }
        case .failure(let failure):
            reportBackLogo(failure)
        }
    }

    func removeBackLogo() {
        backLogoTrial?.cancel()
        backLogo = nil
    }

    private func reportBackLogo(_ error: Error) {
        alert = AppAlert(
            title: String(localized: "Couldn’t Engrave the Logo"),
            message: error.localizedDescription)
    }

    /// Engraves `text`, or says why it cannot be and leaves what was there.
    func setBackText(_ text: String) {
        backTextTrial?.cancel()
        guard !text.isEmpty else {
            backText = ""
            backTextProblem = nil
            return
        }
        backTextTrial = Task {
            do {
                try await Self.engrave(.text(text))
                guard !Task.isCancelled else { return }
                backText = text
                backTextProblem = nil
            } catch {
                guard !Task.isCancelled else { return }
                if case LusterError.unsupportedText(let characters) = error {
                    let each = characters.map(String.init).joined(separator: " ")
                    backTextProblem = String(localized: "Can’t engrave \(each)")
                } else {
                    backTextProblem = error.localizedDescription
                }
            }
        }
    }

    /// Tries `part` on a plain disc, so that what cannot be engraved is told
    /// of beside its own control and never stands in the way of the badge.
    private static func engrave(_ part: LusterBackPart) async throws {
        let disc = LusterSource.svg(
            """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">\
            <circle cx="5" cy="5" r="5"/></svg>
            """)
        _ = try await LusterEngine.mint(disc, options: LusterOptions(back: LusterBack([part])))
    }

    // MARK: Loading

    func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.svg]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose an SVG to make into a 3D badge")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url: url)
    }

    func load(url: URL) {
        apply(SVGDrop.read(contentsOf: url))
    }

    /// The stage's drop handler. Returns false when the drop holds nothing
    /// usable, as `onDrop` expects.
    func receive(_ providers: [NSItemProvider]) -> Bool {
        SVGDrop.read(providers) { [weak self] result in
            Task { @MainActor in self?.apply(result) }
        }
    }

    func load(data: Data, name: String) {
        apply(.success(SVGDrop.Item(data: data, name: name)))
    }

    private func apply(_ result: Result<SVGDrop.Item, SVGDrop.Failure>) {
        switch result {
        case .success(let item):
            svgData = item.data
            fileName = item.name
            alert = nil
        case .failure(let failure):
            report(failure)
        }
    }

    /// What the stage could not make of the document. The caption carries it
    /// and the last good badge stays on screen.
    func report(_ error: Error) {
        fileName = BadgeFileName.failureCaption(for: fileName)
        alert = AppAlert(
            title: String(localized: "Couldn’t Make the Badge"),
            message: error.localizedDescription)
    }

    private func report(_ failure: SVGDrop.Failure) {
        if let name = failure.name {
            fileName = BadgeFileName.failureCaption(for: name)
        }
        alert = AppAlert(
            title: String(localized: "Couldn’t Open the File"),
            message: failure.errorDescription ?? "")
    }

    func reset() {
        svgData = nil
        badge = nil
        fileName = BadgeFileName.placeholder
    }

    // MARK: Export

    func exportGLB() {
        guard let badge else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
        panel.nameFieldStringValue = "\(BadgeFileName.exportBase(from: fileName)).glb"
        panel.message = String(localized: "Where to save the GLB")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isExporting = true
        Task {
            // The engine writes the file's bytes off the main actor; only the
            // panels and the alert belong here.
            let glb = await badge.glb(metal: metal)
            do {
                try glb.write(to: url)
            } catch {
                alert = AppAlert(
                    title: String(localized: "Couldn’t Export"),
                    message: error.localizedDescription)
            }
            isExporting = false
        }
    }
}
