import AppKit
import Luster
import LusterMacKit
import SwiftUI
import UniformTypeIdentifiers

/// Lighting's three choices: the engine's two, and a studio of one's own.
enum LightingChoice: String, CaseIterable {
    case showcase, off, custom
}

/// A light in the studio being edited, and whether it is shown: hidden for a
/// while, it is left out of what the badge is lit by and of the JSON.
struct Shown<Light: Hashable>: Hashable {
    var light: Light
    var shown = true
}

/// The studio being edited, in the API's own units. It goes by the API's
/// shape but keeps a surround always, `[]` for none: nil would be the
/// showcase's.
struct EditedStudio: Hashable {
    var panels: [Shown<LusterPanel>] = []
    var lamps: [Shown<LusterLamp>] = []
    var surround: [LusterSurroundStop] = []
    var surfaces = LusterSurfaces.polished
    var exposure: Float = 0
    var rotation: Float = 0

    static let maxPanels = 32
    static let maxLamps = 8
    static let maxStops = 8

    init() {}

    /// A lighting as the engine reads it, every light shown.
    init(_ lighting: LusterLighting) {
        panels = lighting.panels.map { Shown(light: $0) }
        lamps = lighting.lamps.map { Shown(light: $0) }
        surround = lighting.surround ?? LusterLighting.showcase.surround ?? []
        surfaces = lighting.surfaces
        exposure = lighting.exposure
        rotation = lighting.rotation
    }

    /// What the badge is lit by, and what the JSON holds: the lights hidden
    /// for now left out.
    var lighting: LusterLighting {
        LusterLighting(
            panels: panels.filter(\.shown).map(\.light),
            lamps: lamps.filter(\.shown).map(\.light),
            surround: surround, surfaces: surfaces, exposure: exposure, rotation: rotation)
    }
}

/// Which light the sidebar shows: none for the list.
enum PickedLight: Hashable {
    case panel(Int)
    case lamp(Int)
}

/// The custom studio and its editor: what is being edited and what is
/// picked, undo through the window's undo manager, and keeping the studio
/// between launches.
@MainActor
final class StudioEditor: ObservableObject {
    @Published var studio = EditedStudio()
    @Published var editing = false
    @Published var picked: PickedLight?
    @Published var mapOpen = true
    /// Up while the Compare button is held: the badge in the showcase.
    @Published var comparing = false

    /// The studio as last kept: what an undo goes back to.
    private var committed = EditedStudio()
    /// The window's, handed over by the views.
    weak var undoManager: UndoManager?

    private static let storeKey = "customStudio"

    init() {
        studio = Self.kept() ?? EditedStudio(.showcase)
        committed = studio
    }

    // MARK: Keeping and undo

    /// Shows a studio without keeping it: the one kept from the editor
    /// stays until this one is edited.
    func show(_ lighting: LusterLighting) {
        studio = EditedStudio(lighting)
        committed = studio
    }

    func setEditing(_ on: Bool) {
        commit()
        // Its steps are undone only while it is shown: ⌘Z anywhere else
        // would change the studio out of sight.
        if !on { undoManager?.removeAllActions(withTarget: self) }
        editing = on
        picked = nil
        comparing = false
    }

    /// A change from a control that runs on, a slider or a colour well:
    /// kept as one step once it rests. The step is registered as the run
    /// starts, so that ⌘Z pressed before it rests undoes this run alone.
    func edited() {
        // A control that sets the value it already holds makes no step: one
        // would undo nothing, and take the redo away.
        if !running, studio != committed {
            running = true
            let before = committed
            undoManager?.registerUndo(withTarget: self) { $0.restore(before) }
        }
        pendingCommit?.cancel()
        pendingCommit = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.commit()
        }
    }

    private var pendingCommit: Task<Void, Never>?
    /// A run of `edited()` changes is under way, its undo step registered.
    private var running = false

    /// Keeps what has changed since the last commit as one step to undo.
    func commit() {
        pendingCommit?.cancel()
        pendingCommit = nil
        let before = committed
        let registered = running
        running = false
        guard before != studio else { return }
        committed = studio
        save()
        if !registered {
            undoManager?.registerUndo(withTarget: self) { $0.restore(before) }
        }
    }

    private func restore(_ earlier: EditedStudio) {
        pendingCommit?.cancel()
        pendingCommit = nil
        running = false
        let now = studio
        studio = earlier
        committed = earlier
        if let picked, !exists(picked) { self.picked = nil }
        save()
        // Registered while undoing, it is the redo.
        undoManager?.registerUndo(withTarget: self) { $0.restore(now) }
    }

    /// Kept as the lighting's JSON, which the engine reads again on launch,
    /// and which lights are hidden.
    private func save() {
        let all = EditedStudio.all(studio)
        let kept = Kept(
            lighting: String(decoding: all.json(), as: UTF8.self),
            hiddenPanels: studio.panels.indices.filter { !studio.panels[$0].shown },
            hiddenLamps: studio.lamps.indices.filter { !studio.lamps[$0].shown })
        if let data = try? JSONEncoder().encode(kept) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    /// The studio kept from the last launch, read as the engine reads one,
    /// so that a field it lacks or holds out of range can't break it.
    private static func kept() -> EditedStudio? {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
            let kept = try? JSONDecoder().decode(Kept.self, from: data),
            let lighting = try? LusterLighting(json: Data(kept.lighting.utf8))
        else { return nil }
        var studio = EditedStudio(lighting)
        for i in kept.hiddenPanels where studio.panels.indices.contains(i) {
            studio.panels[i].shown = false
        }
        for i in kept.hiddenLamps where studio.lamps.indices.contains(i) {
            studio.lamps[i].shown = false
        }
        return studio
    }

    private struct Kept: Codable {
        var lighting: String
        var hiddenPanels: [Int]
        var hiddenLamps: [Int]
    }

    // MARK: Editing

    func exists(_ light: PickedLight) -> Bool {
        switch light {
        case .panel(let i): studio.panels.indices.contains(i)
        case .lamp(let i): studio.lamps.indices.contains(i)
        }
    }

    func addPanel() {
        guard studio.panels.count < EditedStudio.maxPanels else { return }
        studio.panels.append(
            Shown(light: LusterPanel(width: radians(30), height: radians(30), softness: 0.4)))
        picked = .panel(studio.panels.count - 1)
        commit()
    }

    func addLamp() {
        guard studio.lamps.count < EditedStudio.maxLamps else { return }
        studio.lamps.append(Shown(light: LusterLamp(elevation: radians(30))))
        picked = .lamp(studio.lamps.count - 1)
        commit()
    }

    var canDuplicate: Bool {
        switch picked {
        case .panel: studio.panels.count < EditedStudio.maxPanels
        case .lamp: studio.lamps.count < EditedStudio.maxLamps
        case nil: false
        }
    }

    /// A copy beside it, ten degrees round.
    func duplicate() {
        guard canDuplicate, let picked else { return }
        let step = radians(10)
        switch picked {
        case .panel(let i):
            var copy = studio.panels[i]
            copy.light.azimuth = wrapped(copy.light.azimuth + step)
            studio.panels.append(copy)
            self.picked = .panel(studio.panels.count - 1)
        case .lamp(let i):
            var copy = studio.lamps[i]
            copy.light.azimuth = wrapped(copy.light.azimuth + step)
            studio.lamps.append(copy)
            self.picked = .lamp(studio.lamps.count - 1)
        }
        commit()
    }

    func delete() {
        guard let light = picked, exists(light) else { return }
        switch light {
        case .panel(let i): studio.panels.remove(at: i)
        case .lamp(let i): studio.lamps.remove(at: i)
        }
        picked = nil
        commit()
    }

    func toggleShown(_ light: PickedLight) {
        guard exists(light) else { return }
        switch light {
        case .panel(let i): studio.panels[i].shown.toggle()
        case .lamp(let i): studio.lamps[i].shown.toggle()
        }
        commit()
    }

    func addStop() {
        guard studio.surround.count < EditedStudio.maxStops else { return }
        studio.surround.append(
            LusterSurroundStop(elevation: 0, color: LusterColor(red: 0.02, green: 0.02, blue: 0.02))
        )
        commit()
    }

    func removeStop(_ i: Int) {
        guard studio.surround.indices.contains(i) else { return }
        studio.surround.remove(at: i)
        commit()
    }

    /// A lamp's kind, set: a distance for a point, and a cone for a spot.
    func setKind(_ kind: LampKind, of i: Int) {
        guard studio.lamps.indices.contains(i) else { return }
        var lamp = studio.lamps[i].light
        switch kind {
        case .directional:
            lamp.distance = nil
            lamp.cone = nil
        case .point:
            lamp.distance = lamp.distance ?? 3
            lamp.cone = nil
        case .spot:
            lamp.distance = lamp.distance ?? 3
            lamp.cone = lamp.cone ?? 0.5
        }
        studio.lamps[i].light = lamp
        commit()
    }

    // MARK: Files

    func startAgain(from lighting: LusterLighting?) {
        if let lighting {
            studio = EditedStudio(lighting)
        } else {
            studio = EditedStudio()
        }
        picked = nil
        commit()
    }

    /// The JSON written, in the API's own shape: the lights hidden for now
    /// left out.
    var json: Data { studio.lighting.json() }

    func copyJSON() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: json, as: UTF8.self), forType: .string)
    }

    func saveJSON() throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "studio.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try json.write(to: url)
    }

    func openJSON() throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lighting = try LusterLighting(json: Data(contentsOf: url))
        startAgain(from: lighting)
    }

    private func radians(_ degrees: Float) -> Float { degrees * .pi / 180 }

    private func wrapped(_ azimuth: Float) -> Float {
        Float(StudioGeometry.wrap(Double(azimuth) * 180 / .pi)) * .pi / 180
    }
}

extension EditedStudio {
    /// Every light, hidden or not: what is kept between launches.
    fileprivate static func all(_ studio: EditedStudio) -> LusterLighting {
        LusterLighting(
            panels: studio.panels.map(\.light), lamps: studio.lamps.map(\.light),
            surround: studio.surround, surfaces: studio.surfaces, exposure: studio.exposure,
            rotation: studio.rotation)
    }
}
