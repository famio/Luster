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
    /// been engraved once already (see `engrave`), so neither can keep the
    /// badge from being struck.
    @Published private(set) var backLogo: SVGDrop.Item?
    @Published private(set) var backText = ""
    /// How many times its usual size each is.
    @Published var backLogoScale: Float = 1
    @Published var backTextScale: Float = 1
    /// Whether the text comes before the logo, and how the two are set.
    @Published var backTextFirst = false
    @Published var backArrangement = LusterArrangement.automatic
    /// The text as it is typed.
    @Published var backTextTyped = "" {
        didSet { if backTextTyped != oldValue { waitForBackText() } }
    }
    /// Why the text last typed is not the one engraved, if it is not.
    @Published private(set) var backTextProblem: String?
    private var backTextTried = ""
    private var backTextTyping: Task<Void, Never>?
    private var backTextTrial: Task<Void, Never>?
    private var backLogoTrial: Task<Void, Never>?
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
    private var turningOver: Task<Void, Never>?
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
            failureTold = false
            let has = badge != nil
            guard has != hasBadge else { return }
            Task { @MainActor in self.hasBadge = self.badge != nil }
        }
    }
    /// Whether the failure of the file on stage has been told: each setting
    /// changed tries it again.
    private var failureTold = false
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

    /// Rests the badge on the side that is not showing, whichever a drag or
    /// its own turning has left it on.
    func turnOver() {
        turningOver?.cancel()
        let resting = restingSpin
        let isBack = { (spin: Float) in cos(spin) < 0 }
        let showing = isBack(pose.pose?.y ?? resting)
        restingSpin += resting > 0 ? -.pi : .pi
        guard showing != isBack(resting) else { return }
        // It rests on that side already, and only a new pose turns the badge:
        // put back a frame later, so the view sees the other before it.
        turningOver = Task {
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            restingSpin = resting
        }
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
            message: error.reason)
    }

    /// Engraves the text once the typing pauses, and not while a date in
    /// Japanese is still letters to convert.
    private func waitForBackText() {
        backTextTyping?.cancel()
        backTextTyping = Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            } while (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
            engraveBackText()
        }
    }

    /// Engraves the text at once, the field tidied: as it is left, or Return
    /// pressed.
    func finishBackText() {
        let text = EngravedText.plain(backTextTyped)
        if backTextTyped != text { backTextTyped = text }
        engraveBackText()
    }

    /// Engraves what is typed, or says why it cannot be and leaves what was
    /// there.
    private func engraveBackText() {
        backTextTyping?.cancel()
        let text = EngravedText.plain(backTextTyped)
        guard text != backTextTried else { return }
        backTextTried = text
        backTextTrial?.cancel()
        backTextTrial = Task {
            let problem = await Self.problem(engraving: text)
            guard !Task.isCancelled else { return }
            backTextProblem = problem
            if problem == nil { backText = text }
        }
    }

    private static func problem(engraving text: String) async -> String? {
        if text.isEmpty { return nil }
        if text.unicodeScalars.count > 100 { return String(localized: "At most 100 characters.") }
        do {
            try await engrave(.text(text))
            return nil
        } catch LusterError.unsupportedText(let characters) {
            let each = characters.map(String.init).joined(separator: " ")
            return String(localized: "Can’t engrave \(each)")
        } catch {
            return error.reason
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
            failureTold = false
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
        guard !failureTold else { return }
        failureTold = true
        fileName = BadgeFileName.failureCaption(for: fileName)
        alert = AppAlert(
            title: String(localized: "Couldn’t Make the Badge"),
            message: error.reason)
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
            // With the text just typed. Struck already, unless a setting has
            // only now changed: then the stage's badge is a moment behind.
            engraveBackText()
            await backTextTrial?.value
            var writing = badge
            if let svgData,
                let asked = try? await LusterEngine.mint(.data(svgData), options: options)
            {
                writing = asked
            }
            // The engine writes the file's bytes off the main actor; only the
            // panels and the alert belong here.
            let glb = await writing.glb(metal: metal)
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

extension Error {
    /// What went wrong, for a person to read. The engine's errors in English
    /// for now.
    var reason: String {
        guard let error = self as? LusterError else { return localizedDescription }
        switch error {
        case .invalidSVG(let reason): return "Not an SVG: \(reason)"
        case .inputTooComplex(let reason): return "Too complex: \(reason)"
        case .nothingToMint: return "The SVG draws nothing to make a badge of."
        case .unsupportedText(let characters): return "Can’t engrave \(characters)"
        case .tooLarge(let bytes): return "Too large: \(bytes / 1024) KB."
        case .unreadableSource(let reason): return "Couldn’t read it: \(reason)"
        case .engineFailure(let reason): return "The engine went wrong: \(reason)"
        case .invalidLighting(let reason): return "Not a lighting: \(reason)"
        }
    }
}
