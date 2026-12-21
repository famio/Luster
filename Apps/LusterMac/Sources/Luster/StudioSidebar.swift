import AppKit
import Luster
import LusterMacKit
import SwiftUI

/// The custom studio's editor, in place of the sidebar's settings: the
/// whole studio and its lights listed, or one light's fields. Its words are
/// the API's, in English in every language.
struct StudioSidebar: View, SidebarPieces {
    @ObservedObject var model: AppModel
    @State private var surroundOpen = false

    private var editor: StudioEditor { model.studio }
    private var studio: EditedStudio { editor.studio }

    var body: some View {
        VStack(spacing: 0) {
            head
            Rectangle().fill(Palette.hairline).frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    switch editor.picked {
                    case .panel(let i) where studio.panels.indices.contains(i): panelFields(i)
                    case .lamp(let i) where studio.lamps.indices.contains(i): lampFields(i)
                    default: list
                    }
                }
            }
            // Where scroll bars take room of their own, one that came as the
            // settings grew longer would push the column aside; it scrolls
            // with the wheel or trackpad all the same.
            .scrollIndicators(.never)
        }
        .frame(width: Palette.sidebarWidth)
        .background(Palette.sidebar)
    }

    /// "2 panels · 1 lamp · polished", for the card.
    static func summary(of studio: EditedStudio) -> String {
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        return
            "\(count(studio.panels.count, "panel")) · \(count(studio.lamps.count, "lamp")) · \(studio.surfaces.rawValue)"
    }

    private func name(_ light: PickedLight) -> String {
        switch light {
        case .panel(let i): "Panel \(i + 1)"
        case .lamp(let i): "Lamp \(i + 1)"
        }
    }

    // MARK: Head

    private var head: some View {
        HStack(spacing: 8) {
            Button {
                if editor.picked == nil {
                    editor.setEditing(false)
                } else {
                    editor.picked = nil
                }
            } label: {
                Text(verbatim: editor.picked == nil ? "‹ Done" : "‹ Lights")
            }
            .controlSize(.small)
            Spacer()
            Group {
                if let picked = editor.picked {
                    Text(verbatim: name(picked))
                } else {
                    Text("Custom studio")
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            Spacer()
            fileMenu
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private var fileMenu: some View {
        Menu {
            Button("Open JSON…") {
                run(failing: String(localized: "Couldn’t Open the File")) { try editor.openJSON() }
            }
            Button("Save JSON…") {
                run(failing: String(localized: "Couldn’t Save the File")) { try editor.saveJSON() }
            }
            Button("Copy JSON") { editor.copyJSON() }
            Divider()
            Button("Start again from Showcase") { editor.startAgain(from: .showcase) }
            Button("Start again from Off") { editor.startAgain(from: .off) }
            Button("Start again from an empty room") { editor.startAgain(from: nil) }
        } label: {
            Text(verbatim: "File")
        }
        .menuStyle(.button)
        .controlSize(.small)
        .fixedSize()
    }

    private func run(failing title: String, _ file: () throws -> Void) {
        do {
            try file()
        } catch {
            model.alert = AppAlert(title: title, message: error.localizedDescription)
        }
    }

    // MARK: The whole studio and its lights

    private var list: some View {
        VStack(spacing: 0) {
            section {
                label("Whole studio")
                Picker("surfaces", selection: field(\.surfaces)) {
                    ForEach(LusterSurfaces.allCases, id: \.self) {
                        Text(verbatim: $0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .modifier(FillWidth())
                sliderRow(
                    "exposure", value: field(\.exposure), in: -5...5, step: 0.1,
                    describe: { "\($0 > 0 ? "+" : "")\(String(format: "%.1f", $0)) EV" })
                sliderRow(
                    "rotation", value: degrees(field(\.rotation)), in: -180...180, step: 1,
                    describe: signedDegrees)
                surround
            }
            hairline
            section {
                listHead(
                    "Panels · reflected \(studio.panels.count)/\(EditedStudio.maxPanels)",
                    add: "Add a panel", full: studio.panels.count >= EditedStudio.maxPanels,
                    action: editor.addPanel)
                ForEach(studio.panels.indices, id: \.self) { i in
                    lightRow(
                        .panel(i), color: studio.panels[i].light.color, round: false,
                        detail: Self.figure(studio.panels[i].light.intensity),
                        shown: studio.panels[i].shown)
                }
            }
            hairline
            section {
                listHead(
                    "Lamps · shade \(studio.lamps.count)/\(EditedStudio.maxLamps)",
                    add: "Add a lamp", full: studio.lamps.count >= EditedStudio.maxLamps,
                    action: editor.addLamp)
                ForEach(studio.lamps.indices, id: \.self) { i in
                    let lamp = studio.lamps[i].light
                    lightRow(
                        .lamp(i), color: lamp.color, round: true,
                        detail: lamp.followsCamera
                            ? "camera"
                            : LampKind(distance: lamp.distance, cone: lamp.cone).rawValue,
                        shown: studio.lamps[i].shown)
                }
            }
        }
    }

    private var surround: some View {
        DisclosureGroup(isExpanded: $surroundOpen) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(studio.surround.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        ColorPicker(
                            selection: color(
                                get: { editor.studio.surround[safe: i]?.color },
                                set: {
                                    if editor.studio.surround.indices.contains(i) {
                                        editor.studio.surround[i].color = $0
                                    }
                                }, shownBrighter: 20),
                            supportsOpacity: false
                        ) { Text(verbatim: "stop \(i + 1) colour, shown twenty times brighter") }
                        .labelsHidden()
                        Slider(
                            value: degrees(
                                Binding(
                                    get: { editor.studio.surround[safe: i]?.elevation ?? 0 },
                                    set: {
                                        if editor.studio.surround.indices.contains(i) {
                                            editor.studio.surround[i].elevation = $0
                                        }
                                        editor.edited()
                                    })), in: -90...90
                        ) { Text(verbatim: "stop \(i + 1) elevation") }
                        .labelsHidden()
                        Text(verbatim: signedDegrees(studio.surround[i].elevation * 180 / .pi))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Palette.fileText)
                            .frame(width: 36, alignment: .trailing)
                        Button {
                            editor.removeStop(i)
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text(verbatim: "Remove stop \(i + 1)"))
                    }
                }
                Button {
                    editor.addStop()
                } label: {
                    Text(verbatim: "Add a stop")
                }
                .controlSize(.small)
                .disabled(studio.surround.count >= EditedStudio.maxStops)
                Text(verbatim: "Colours shown twenty times brighter than they light.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.fileText)
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: "surround").font(.system(size: 11))
                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            stops: surroundStops, startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.swatchEdge))
            }
        }
    }

    /// The surround floor to ceiling, left to right, twenty times brighter.
    private var surroundStops: [Gradient.Stop] {
        let stops = studio.surround.sorted { $0.elevation < $1.elevation }
        guard !stops.isEmpty else {
            return [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        }
        return stops.map {
            .init(
                color: Self.swatch($0.color, brighter: 20),
                location: CGFloat(($0.elevation * 180 / .pi + 90) / 180))
        }
    }

    private func listHead(_ title: String, add: String, full: Bool, action: @escaping () -> Void)
        -> some View
    {
        HStack {
            Text(verbatim: title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(1.4)
                .foregroundStyle(Palette.sectionLabel)
            Spacer()
            Button(action: action) { Image(systemName: "plus") }
                .controlSize(.small)
                .disabled(full)
                .accessibilityLabel(Text(verbatim: add))
        }
        .frame(height: 16)
    }

    private func lightRow(
        _ light: PickedLight, color: LusterColor, round: Bool, detail: String, shown: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Button {
                editor.picked = light
            } label: {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: round ? 7 : 3)
                        .fill(Self.swatch(color))
                        .overlay(
                            RoundedRectangle(cornerRadius: round ? 7 : 3).strokeBorder(
                                Palette.swatchEdge)
                        )
                        .frame(width: 14, height: 14)
                    Text(verbatim: name(light))
                        .font(.system(size: 11.5))
                    Spacer()
                    Text(verbatim: detail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Palette.fileText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.sectionLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(shown ? 1 : 0.45)
            Button {
                editor.toggleShown(light)
            } label: {
                Image(systemName: shown ? "eye" : "eye.slash")
                    .frame(width: 20)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: "\(shown ? "Hide" : "Show") \(name(light))"))
        }
        .frame(height: 22)
    }

    // MARK: A panel

    private func panelFields(_ i: Int) -> some View {
        let p = { (path: WritableKeyPath<LusterPanel, Float>) in panel(i, path) }
        return VStack(spacing: 0) {
            section {
                label("Place and size")
                sliderRow(
                    "azimuth", value: degrees(p(\.azimuth)), in: -180...180, step: 1,
                    describe: signedDegrees)
                sliderRow(
                    "elevation", value: degrees(p(\.elevation)), in: -90...90, step: 1,
                    describe: signedDegrees)
                sliderRow(
                    "width", value: degrees(p(\.width)), in: 0.6...171, step: 0.5,
                    describe: { "\(Int($0.rounded()))°" })
                sliderRow(
                    "height", value: degrees(p(\.height)), in: 0.6...171, step: 0.5,
                    describe: { "\(Int($0.rounded()))°" })
                sliderRow(
                    "roll", value: degrees(p(\.roll)), in: -90...90, step: 1,
                    describe: signedDegrees)
                Picker(
                    "shape",
                    selection: Binding(
                        get: { editor.studio.panels[safe: i]?.light.shape ?? .rectangle },
                        set: {
                            if editor.studio.panels.indices.contains(i) {
                                editor.studio.panels[i].light.shape = $0
                            }
                            editor.commit()
                        })
                ) {
                    ForEach(LusterPanelShape.allCases, id: \.self) {
                        Text(verbatim: $0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .modifier(FillWidth())
            }
            hairline
            section {
                label("Light")
                colorRow(
                    get: { editor.studio.panels[safe: i]?.light.color },
                    set: {
                        if editor.studio.panels.indices.contains(i) {
                            editor.studio.panels[i].light.color = $0
                        }
                    })
                intensityRow(p(\.intensity))
                sliderRow(
                    "softness", value: p(\.softness), in: 0...1, step: 0.01,
                    describe: { String(format: "%.2f", $0) })
                sliderRow(
                    "falloff top", value: p(\.falloffTop), in: 0...4, step: 0.05,
                    describe: { "×\(String(format: "%.2f", $0))" })
                sliderRow(
                    "falloff bottom", value: p(\.falloffBottom), in: 0...4, step: 0.05,
                    describe: { "×\(String(format: "%.2f", $0))" })
            }
            hairline
            itemButtons
        }
    }

    private func panel(_ i: Int, _ path: WritableKeyPath<LusterPanel, Float>) -> Binding<Float> {
        Binding(
            get: { editor.studio.panels[safe: i]?.light[keyPath: path] ?? 0 },
            set: {
                guard editor.studio.panels.indices.contains(i) else { return }
                editor.studio.panels[i].light[keyPath: path] = $0
                editor.edited()
            })
    }

    // MARK: A lamp

    private static let kindNotes: [LampKind: String] = [
        .directional: "Parallel light from far away, like the sun.",
        .point: "A bulb at a distance: the near side of the badge is brighter.",
        .spot: "A bulb aimed at the badge, its light kept to a cone.",
    ]

    private func lampFields(_ i: Int) -> some View {
        let lamp = studio.lamps[i].light
        let kind = LampKind(distance: lamp.distance, cone: lamp.cone)
        let l = { (path: WritableKeyPath<LusterLamp, Float>) in self.lamp(i, path) }
        return VStack(spacing: 0) {
            section {
                Picker(
                    "kind",
                    selection: Binding(get: { kind }, set: { editor.setKind($0, of: i) })
                ) {
                    ForEach(LampKind.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // Sized by its words: segments made equal, each as wide as
                // "Directional", would be wider than the column.
                .frame(maxWidth: .infinity)
                note(Self.kindNotes[kind] ?? "")
                sliderRow(
                    "azimuth", value: degrees(l(\.azimuth)), in: -180...180, step: 1,
                    describe: signedDegrees)
                sliderRow(
                    "elevation", value: degrees(l(\.elevation)), in: -90...90, step: 1,
                    describe: signedDegrees)
                intensityRow(l(\.intensity))
                if kind != .directional {
                    sliderRow(
                        "distance",
                        value: Binding(
                            get: { editor.studio.lamps[safe: i]?.light.distance ?? 3 },
                            set: {
                                if editor.studio.lamps.indices.contains(i) {
                                    editor.studio.lamps[i].light.distance = $0
                                }
                                editor.edited()
                            }), in: 0.6...50, step: 0.1,
                        describe: { "\(String(format: "%.1f", $0)) × badge" })
                }
                if kind == .spot {
                    sliderRow(
                        "cone",
                        value: degrees(
                            Binding(
                                get: { editor.studio.lamps[safe: i]?.light.cone ?? 0.5 },
                                set: {
                                    if editor.studio.lamps.indices.contains(i) {
                                        editor.studio.lamps[i].light.cone = $0
                                    }
                                    editor.edited()
                                })), in: 2...85, step: 1,
                        describe: { "\(Int($0.rounded()))°" })
                    sliderRow(
                        "cone softness", value: l(\.coneSoftness), in: 0...1, step: 0.01,
                        describe: { String(format: "%.2f", $0) })
                }
                colorRow(
                    get: { editor.studio.lamps[safe: i]?.light.color },
                    set: {
                        if editor.studio.lamps.indices.contains(i) {
                            editor.studio.lamps[i].light.color = $0
                        }
                    })
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "followsCamera").font(.system(size: 11))
                        note("Rides on the camera; not turned by rotation.")
                    }
                    Spacer()
                    Toggle(
                        "followsCamera",
                        isOn: Binding(
                            get: { editor.studio.lamps[safe: i]?.light.followsCamera ?? false },
                            set: {
                                if editor.studio.lamps.indices.contains(i) {
                                    editor.studio.lamps[i].light.followsCamera = $0
                                }
                                editor.commit()
                            })
                    )
                    .toggleStyle(.switch)
                    .tint(Palette.accent)
                    .labelsHidden()
                }
            }
            hairline
            itemButtons
        }
    }

    private func lamp(_ i: Int, _ path: WritableKeyPath<LusterLamp, Float>) -> Binding<Float> {
        Binding(
            get: { editor.studio.lamps[safe: i]?.light[keyPath: path] ?? 0 },
            set: {
                guard editor.studio.lamps.indices.contains(i) else { return }
                editor.studio.lamps[i].light[keyPath: path] = $0
                editor.edited()
            })
    }

    // MARK: Pieces

    private var itemButtons: some View {
        section {
            HStack {
                Button {
                    editor.duplicate()
                } label: {
                    Text(verbatim: "Duplicate").frame(maxWidth: .infinity)
                }
                .disabled(!editor.canDuplicate)
                Button(role: .destructive) {
                    editor.delete()
                } label: {
                    Text(verbatim: "Delete").frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 10.5))
            .foregroundStyle(Palette.fileText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Intensity on a slider of five decades, and typed.
    private func intensityRow(_ value: Binding<Float>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(verbatim: "intensity").font(.system(size: 11))
                Spacer()
                TextField(
                    "intensity, typed",
                    value: Binding(
                        get: { Double(value.wrappedValue) },
                        set: {
                            value.wrappedValue = Float(min(1000, max(0, $0)))
                            editor.commit()
                        }),
                    format: .number.precision(.significantDigits(1...4))
                )
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .font(.system(size: 10.5, design: .monospaced))
                .frame(width: 64)
            }
            Slider(
                value: Binding(
                    get: { IntensityScale.slider(Double(value.wrappedValue)) },
                    set: { value.wrappedValue = Float(IntensityScale.intensity($0)) }),
                in: 0...1
            ) { Text(verbatim: "intensity") }
            .labelsHidden()
        }
    }

    private func colorRow(get: @escaping () -> LusterColor?, set: @escaping (LusterColor) -> Void)
        -> some View
    {
        HStack {
            Text(verbatim: "color").font(.system(size: 11))
            Spacer()
            ColorPicker(selection: color(get: get, set: set), supportsOpacity: false) {
                Text(verbatim: "color")
            }
            .labelsHidden()
        }
    }

    /// A linear colour in an sRGB colour well; the surround's are shown
    /// brighter than they light, or they would all look black.
    private func color(
        get: @escaping () -> LusterColor?, set: @escaping (LusterColor) -> Void,
        shownBrighter brighter: Float = 1
    ) -> Binding<Color> {
        Binding(
            get: {
                Self.swatch(get() ?? LusterColor(red: 0, green: 0, blue: 0), brighter: brighter)
            },
            set: { picked in
                guard get() != nil, let c = NSColor(picked).usingColorSpace(.sRGB) else { return }
                let linear = { (v: CGFloat) in Float(LinearColor.linear(Double(v))) / brighter }
                set(
                    LusterColor(
                        red: linear(c.redComponent), green: linear(c.greenComponent),
                        blue: linear(c.blueComponent)))
                editor.edited()
            })
    }

    static func swatch(_ color: LusterColor, brighter: Float = 1) -> Color {
        let srgb = { (v: Float) in LinearColor.srgb(Double(v * brighter)) }
        return Color(.sRGB, red: srgb(color.red), green: srgb(color.green), blue: srgb(color.blue))
    }

    /// Up to three figures: 3.5, 110.
    static func figure(_ v: Float) -> String {
        v.formatted(.number.precision(.significantDigits(1...3)))
    }

    private func field<V>(_ path: WritableKeyPath<EditedStudio, V>) -> Binding<V> {
        Binding(
            get: { editor.studio[keyPath: path] },
            set: {
                editor.studio[keyPath: path] = $0
                editor.edited()
            })
    }

    /// Radians as degrees, for a slider.
    private func degrees(_ radians: Binding<Float>) -> Binding<Float> {
        Binding(
            get: { radians.wrappedValue * 180 / .pi },
            set: { radians.wrappedValue = $0 * .pi / 180 })
    }

    private func signedDegrees(_ value: Float) -> String {
        let whole = Int(value.rounded())
        return whole > 0 ? "+\(whole)°" : whole < 0 ? "\u{2212}\(-whole)°" : "0°"
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
