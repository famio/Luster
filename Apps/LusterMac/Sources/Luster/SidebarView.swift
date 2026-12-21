import Luster
import LusterMacKit
import SwiftUI

/// The controls column: metal, lighting, lines, the badge's angle, motion
/// and entrance, and export.
struct SidebarView: View {
    @ObservedObject var model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // The settings scroll in a short window; export stays in sight.
            ScrollView {
                VStack(spacing: 0) {
                    section {
                        label("Metal")
                        HStack(spacing: 9) {
                            ForEach(AppModel.metals, id: \.name) { metal in
                                metalSwatch(metal.name, metal.color)
                            }
                        }
                    }

                    hairline

                    section {
                        label("Lighting")
                        // Off is for checking a badge's shape: lamps alone, no
                        // reflections. A studio opened from a file shines unless
                        // it is finished matte.
                        switchRow(
                            "Shine and reflections",
                            isOn: Binding(
                                get: { model.lighting.surfaces == .polished },
                                set: { model.lighting = $0 ? .showcase : .off }))
                    }

                    hairline

                    section {
                        label("Lines")
                        switchRow("Lines and edge top in metal", isOn: $model.metalLines)
                    }

                    hairline
                    angleSection
                    hairline
                    motionSection
                    hairline
                    entranceSection
                }
            }

            hairline

            section {
                Button {
                    model.exportGLB()
                } label: {
                    Text(model.isExporting ? LocalizedStringKey("Exporting…") : "Export GLB")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.isExporting || !model.hasBadge)
            }
        }
        .frame(width: Palette.sidebarWidth)
        .background(Palette.sidebar)
    }

    // MARK: Angle, motion, entrance

    /// The pose the badge rests at, in degrees here and radians to the view.
    private var angleSection: some View {
        section {
            HStack {
                label("Angle")
                Spacer()
                if model.isAngleMoved {
                    Button("Reset") { model.resetAngle() }
                        .controlSize(.small)
                }
            }
            .frame(height: 16)
            // Within the limit a drag has.
            sliderRow(
                "Tilt", value: degrees(\.restingTilt), in: -31...31, step: 1,
                describe: Self.signedDegrees)
            sliderRow(
                "Turn", value: degrees(\.restingSpin), in: -180...180, step: 1,
                describe: Self.signedDegrees)
        }
    }

    private var motionSection: some View {
        section {
            label("Motion")
            switchRow("Turn on its own", isOn: $model.autoRotation)
            Group {
                sliderRow(
                    "Speed", value: $model.rotationSpeed, in: 0.15...2.5, step: 0.05,
                    describe: { speed in
                        let seconds = Int((2 * Float.pi / speed).rounded())
                        return String(localized: "\(seconds) s a turn")
                    })
                Picker("Direction", selection: $model.rotationDirection) {
                    Text("← Left").tag(Float(-1))
                    Text("Right →").tag(Float(1))
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .modifier(FillWidth())
            }
            .disabled(!model.autoRotation)
            if reduceMotion {
                Text("Reduce Motion is on, so the badge won’t turn on its own or play an entrance.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.fileText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A new entrance plays at once on the badge on screen; Replay plays it
    /// again.
    private var entranceSection: some View {
        section {
            HStack {
                label("Entrance")
                Spacer()
                Button("Replay") { model.replayEntrance() }
                    .controlSize(.small)
                    .disabled(model.entrance == .none || model.svgData == nil || reduceMotion)
            }
            .frame(height: 16)
            Picker("Entrance", selection: $model.entrance) {
                ForEach(Self.entrances, id: \.value) { entrance in
                    Text(entrance.name).tag(entrance.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .modifier(FillWidth())
            sliderRow(
                "Duration",
                value: Binding(
                    get: { Float(model.entranceDuration) },
                    set: { model.entranceDuration = TimeInterval($0) }),
                in: 0.2...3, step: 0.1,
                describe: { String(localized: "\(String(format: "%.1f", $0)) s") }
            )
            .disabled(model.entrance == .none)
        }
    }

    private static var entrances: [(name: LocalizedStringKey, value: LusterEntrance)] {
        [
            ("None", .none), ("Spin left", .spinLeft), ("Spin right", .spinRight),
            ("Flip up", .flipUp), ("Flip down", .flipDown),
        ]
    }

    /// A pose in radians, as degrees for a slider.
    private func degrees(_ path: ReferenceWritableKeyPath<AppModel, Float>) -> Binding<Float> {
        Binding(
            get: { (model[keyPath: path] * 180 / .pi).rounded() },
            set: { model[keyPath: path] = $0 * .pi / 180 })
    }

    private static func signedDegrees(_ value: Float) -> String {
        let whole = Int(value.rounded())
        return whole > 0 ? "+\(whole)°" : whole < 0 ? "\u{2212}\(-whole)°" : "0°"
    }

    // MARK: Pieces

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
    }

    private func label(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .kerning(1.4)
            .foregroundStyle(Palette.sectionLabel)
    }

    /// A setting's name with its switch at the column's right edge.
    private func switchRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .tint(Palette.accent)
                .labelsHidden()
        }
    }

    /// A setting's name with its value at the column's right edge, the
    /// slider below them.
    private func sliderRow(
        _ title: LocalizedStringKey, value: Binding<Float>, in range: ClosedRange<Float>,
        step: Float, describe: @escaping (Float) -> String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                Spacer()
                Text(verbatim: describe(value.wrappedValue))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.fileText)
            }
            // Snapped here, not by the slider's own step: a stepped slider
            // draws a tick for each step and leaves its track unfilled.
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { raw in
                        let snapped = min(
                            range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
                        if snapped != value.wrappedValue { value.wrappedValue = snapped }
                    }),
                in: range
            ) { Text(title) }
            .labelsHidden()
            .accessibilityValue(Text(verbatim: describe(value.wrappedValue)))
        }
    }

    private var hairline: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1)
    }

    private func metalSwatch(_ name: String, _ color: LusterColor) -> some View {
        let selected = model.metal == color
        return Button {
            model.metal = color
        } label: {
            Circle()
                .fill(
                    Color(
                        .sRGB, red: Double(color.red), green: Double(color.green),
                        blue: Double(color.blue))
                )
                .overlay(Circle().strokeBorder(Palette.swatchEdge, lineWidth: 1))
                .frame(width: 26, height: 26)
                .overlay {
                    // Selection ring, drawn outside the swatch with a gap.
                    if selected {
                        Circle()
                            .strokeBorder(Palette.accent, lineWidth: 1.5)
                            .padding(-3.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(Text(LocalizedStringKey(name)))
        .accessibilityLabel(Text("Metal \(Text(LocalizedStringKey(name)))"))
    }
}

/// A picker as wide as the column. The current design sizes one to its labels
/// unless asked to stretch; the one before drew it at the column's width.
private struct FillWidth: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonSizing(.flexible)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}
