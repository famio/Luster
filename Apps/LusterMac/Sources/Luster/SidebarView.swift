import Luster
import LusterMacKit
import SwiftUI

/// The controls column: metal, lighting, lines, the badge's back, its angle,
/// motion and entrance, and export; or, while the custom studio is edited, its
/// editor.
struct SidebarView: View, SidebarPieces {
    @ObservedObject var model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive
    @FocusState private var typingBackText: Bool

    var body: some View {
        if model.studio.editing {
            StudioSidebar(model: model)
        } else {
            settings
        }
    }

    private var settings: some View {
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

                    lightingSection

                    hairline

                    section {
                        label("Lines")
                        switchRow("Lines and edge top in metal", isOn: $model.metalLines)
                    }

                    hairline
                    backSection
                    hairline
                    angleSection
                    hairline
                    motionSection
                    hairline
                    entranceSection
                }
            }
            // Where scroll bars take room of their own, one that came as the
            // settings grew longer would push the column aside; it scrolls
            // with the wheel or trackpad all the same.
            .scrollIndicators(.never)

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

    // MARK: Lighting

    /// Showcase, Off, or a studio of one's own, edited in place of the
    /// sidebar.
    private var lightingSection: some View {
        section {
            label("Lighting")
            Picker("Lighting", selection: $model.lightingChoice) {
                // The engine's names, in English in every language.
                Text(verbatim: "Showcase").tag(LightingChoice.showcase)
                Text(verbatim: "Off").tag(LightingChoice.off)
                Text("Custom").tag(LightingChoice.custom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .modifier(FillWidth())
            Text(lightingNote)
                .font(.system(size: 11))
                .foregroundStyle(Palette.fileText)
                .fixedSize(horizontal: false, vertical: true)
            if model.lightingChoice == .custom {
                customCard
            }
        }
    }

    private var lightingNote: LocalizedStringKey {
        switch model.lightingChoice {
        case .showcase: "Shine and reflections: the studio the badge is made for."
        case .off: "Lamps alone, nothing shines: for checking the shape."
        case .custom: "A studio of your own, kept on this Mac."
        }
    }

    private var customCard: some View {
        let studio = model.studio.studio
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Custom studio")
                    .font(.system(size: 11.5, weight: .medium))
                Text(verbatim: StudioSidebar.summary(of: studio))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.fileText)
            }
            Spacer()
            Button("Edit") { model.studio.setEditing(true) }
                .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
    }

    // MARK: Back

    /// A field with its own frame and ring: the window turns the system's focus
    /// ring off for all it holds. Laid over the frame, so that what the field
    /// asks for as it is typed in never moves the column.
    private var backTextField: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color(nsColor: .textBackgroundColor))
            .strokeBorder(Color(nsColor: .separatorColor))
            .frame(height: 22)
            .onTapGesture { typingBackText = true }
            .overlay {
                TextField("Text", text: $model.backTextTyped, prompt: Text(verbatim: "2026.12.29"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .autocorrectionDisabled()
                    .focused($typingBackText)
                    .onSubmit(model.finishBackText)
                    .onChange(of: typingBackText) {
                        if !typingBackText { model.finishBackText() }
                    }
                    .padding(.horizontal, 6)
            }
            .overlay {
                if typingBackText, appearsActive {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                        .padding(-1)
                        .allowsHitTesting(false)
                }
            }
    }

    /// A logo and a text engraved on the badge's back.
    private var backSection: some View {
        section {
            HStack {
                label("Back")
                Spacer()
                Button("Turn over") { model.turnOver() }
                    .controlSize(.small)
            }
            .frame(height: 16)
            HStack(spacing: 6) {
                Text("Logo").font(.system(size: 11))
                Spacer(minLength: 4)
                Group {
                    if let logo = model.backLogo {
                        Text(verbatim: logo.name)
                    } else {
                        Text("None")
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.fileText)
                .lineLimit(1)
                .truncationMode(.middle)
                if model.backLogo != nil {
                    Button("Remove") { model.removeBackLogo() }
                        .controlSize(.small)
                        .accessibilityLabel(Text("Remove the logo"))
                }
                Button("Choose…") { model.pickBackLogo() }
                    .controlSize(.small)
                    .accessibilityLabel(Text("Choose a logo…"))
            }
            sliderRow(
                "Logo size", value: $model.backLogoScale, in: 0.1...3, step: 0.1,
                describe: Self.times
            )
            .disabled(model.backLogo == nil)
            HStack(spacing: 8) {
                Text("Text").font(.system(size: 11))
                backTextField
            }
            Group {
                if let problem = model.backTextProblem {
                    Text(verbatim: problem).foregroundStyle(Palette.error)
                } else {
                    Text("Plain letters, digits, symbols and 年月日.")
                        .foregroundStyle(Palette.fileText)
                }
            }
            .font(.system(size: 11))
            .fixedSize(horizontal: false, vertical: true)
            sliderRow(
                "Text size", value: $model.backTextScale, in: 0.1...3, step: 0.1,
                describe: Self.times
            )
            .disabled(model.backText.isEmpty)
            // Which comes first and how they are set takes both.
            Group {
                Picker("Order", selection: $model.backTextFirst) {
                    Text("Logo first").tag(false)
                    Text("Text first").tag(true)
                }
                Picker("Arrangement", selection: $model.backArrangement) {
                    Text("Automatic").tag(LusterArrangement.automatic)
                    Text("Vertical").tag(LusterArrangement.vertical)
                    Text("Horizontal").tag(LusterArrangement.horizontal)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .modifier(FillWidth())
            .disabled(model.backLogo == nil || model.backText.isEmpty)
        }
    }

    private static func times(_ value: Float) -> String {
        String(localized: "\(String(format: "%.1f", value))×")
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
