import LusterUI
import SwiftUI
import UniformTypeIdentifiers

/// The demo: the badge above, drawn by `LusterView`, and below it a table of
/// rows that open an SVG, set the lines, the metal, the light, the pose, the
/// entrance, the turning and the back's engraving, and save the badge as a
/// GLB. A badge that cannot be made says why in its place, or in a passing
/// note while another is there, and so does a save; the status line is there
/// with `-status`. The UIKit app is the same with
/// `LusterUIView`.
struct DemoView: View {
    @State private var settings = DemoSettings()
    @State private var status = "idle"
    @State private var importing = false
    /// Whether the file being picked is the back's logo, not the badge.
    @State private var importsBackLogo = false
    /// The badge on screen, once it is ready: what the GLB row writes out.
    @State private var badge: LusterBadge?
    /// Whether the view has a badge up: one stays there while another is
    /// struck, and when that fails.
    @State private var showsBadge = false
    @State private var glb: GLBFile?
    @State private var exporting = false
    @State private var monitor = FrameMonitor()
    @State private var started = Date()
    /// The window's bottom safe area: the table runs on into it.
    @State private var bottomInset: CGFloat = 0
    /// The passing note, while it shows.
    @State private var note: String?

    var body: some View {
        VStack(spacing: 0) {
            LusterView(
                source: settings.source, options: settings.options,
                appearance: settings.appearance, restingTilt: settings.restingTilt,
                restingSpin: settings.restingSpin,
                autoRotationEnabled: settings.autoRotationSpeed != 0,
                autoRotationSpeed: settings.autoRotationSpeed,
                entrance: settings.entrance,
                entranceDuration: TimeInterval(settings.entranceDuration),
                onStateChange: report
            ) { state in
                switch state {
                case .minting: ProgressView().controlSize(.large)
                case .failed(let error): FailureView(error: error)
                case .idle, .ready: EmptyView()
                }
            }
            // Made anew for each entrance picked, to come on as in an app.
            .id(settings.entrancePicks)
            .onChange(of: settings.entrancePicks) { showsBadge = false }
            // A square as wide as the window (as tall as it, in landscape);
            // the table scrolls in what is left.
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .layoutPriority(1)
            VStack(alignment: .leading, spacing: 8) {
                DemoMenuTable(
                    settings: $settings,
                    open: {
                        importsBackLogo = false
                        importing = true
                    },
                    openBackLogo: {
                        importsBackLogo = true
                        importing = true
                    },
                    export: badge.map { badge in { export(badge) } },
                    bottomInset: Feedback.showsStatus ? 0 : bottomInset)
                if Feedback.showsStatus {
                    Text(status).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal)
                        .accessibilityIdentifier("status")
                }
            }
            .padding(.top, 12)
            .padding(.bottom, Feedback.showsStatus ? 8 : 0)
            .frame(maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            // Not on the same view as the importer: SwiftUI shows one file
            // panel per view.
            .fileExporter(
                isPresented: $exporting, document: glb, contentType: .glb,
                defaultFilename: settings.exportName
            ) { result in
                switch result {
                case .success:
                    if let glb {
                        status = DemoSettings.exported(glb.data, as: settings.exportName)
                        note = Feedback.saved(glb.data, as: settings.exportName)
                    }
                case .failure(CocoaError.userCancelled):
                    status = DemoSettings.notSaved
                    note = Feedback.notSaved
                case .failure(let error):
                    status = "failed: \(error.localizedDescription)"
                    note = Feedback.notSaved(error)
                }
                glb = nil
            }
            // Swiping the sheet away closes it without a word to the handler
            // above. A save may be told of after the sheet closes, so only a
            // sheet still waiting is taken as dismissed.
            .onChange(of: exporting) {
                if !exporting, status == DemoSettings.saving(as: settings.exportName) {
                    status = DemoSettings.notSaved
                    note = Feedback.notSaved
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.safeAreaInsets.bottom
        } action: {
            bottomInset = $0
        }
        .overlay(alignment: .bottom) {
            if let note {
                Text(note).font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.opacity)
                    .accessibilityIdentifier("note")
            }
        }
        .animation(.easeInOut(duration: 0.25), value: note)
        .task(id: note) {
            guard note != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            note = nil
        }
        .onAppear { monitor.start() }
        .task {
            if Benchmark.requested {
                await Benchmark.run(monitor: monitor) { settings.show($0, titled: $1) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.svg]) { result in
            guard case .success(let url) = result else { return }
            if importsBackLogo { settings.openBackLogo(url) } else { settings.open(url) }
        }
    }

    /// What the view reports: the status line, and the badge to write out.
    private func report(_ state: LusterState) {
        badge = nil
        switch state {
        case .idle: status = "idle"
        case .minting:
            monitor.reset()
            started = Date()
            status = "minting…"
        case .ready(let badge):
            self.badge = badge
            showsBadge = true
            let ms = Date().timeIntervalSince(started) * 1000
            status = String(
                format: "ready %@ · %.0f ms · longest frame gap %.0f ms",
                String(badge.designKey.prefix(6)), ms, monitor.longestGap)
        case .failed(let error):
            status = "failed: \(error)"
            if showsBadge { note = Feedback.failed(error) }
        }
    }

    /// Writes `badge` out, then asks where to save it.
    private func export(_ badge: LusterBadge) {
        Task {
            glb = GLBFile(await settings.glb(of: badge))
            status = DemoSettings.saving(as: settings.exportName)
            exporting = true
        }
    }
}

/// Where the badge would be, when none could be made: what went wrong.
struct FailureView: View {
    let error: any Error

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(Feedback.failureTitle).font(.headline)
            Text(Feedback.describe(error)).font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("failure")
    }
}

/// The demo's settings as a table, a row for each: the row that opens an SVG,
/// showing the one on the badge, then a row for each menu, showing what it
/// has set and opening its choices, for each slider, and for the back's text,
/// which a dialog sets, then the row that saves a GLB. The rows scroll when
/// there is not room for them all.
struct DemoMenuTable: View {
    @Binding var settings: DemoSettings
    let open: () -> Void
    /// Asks for the back's logo; nil leaves that choice out.
    let openBackLogo: (() -> Void)?
    /// Nil until there is a badge to save.
    let export: (() -> Void)?
    /// How much of the table's bottom the home indicator would cover, for the
    /// rows to run on under it and still scroll clear of it; 0 keeps them
    /// above it.
    var bottomInset: CGFloat = 0
    @State private var editingBackText = false
    /// The back's text as it is typed: engraved once it is done, not letter by
    /// letter.
    @State private var backTextDraft = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(DemoRow.all) { row in
                    switch row {
                    case .open:
                        Button(action: open) {
                            self.row(
                                DemoMenu.openSymbol, DemoMenu.openTitle, settings.sourceTitle,
                                .opens)
                        }
                        .accessibilityIdentifier(DemoMenu.openTitle)
                    case .menu(let menu):
                        divider
                        menuRow(menu)
                    case .slider(let slider):
                        divider
                        sliderRow(slider)
                    case .backText:
                        divider
                        Button {
                            backTextDraft = settings.backText
                            editingBackText = true
                        } label: {
                            self.row(
                                DemoBackText.symbol, DemoBackText.title,
                                DemoBackText.current(settings), .opens)
                        }
                        .accessibilityIdentifier(DemoBackText.title)
                    case .export:
                        divider
                        Button {
                            export?()
                        } label: {
                            self.row(DemoMenu.exportSymbol, DemoMenu.exportTitle, nil, nil)
                        }
                        .disabled(export == nil)
                        .accessibilityIdentifier(DemoMenu.exportTitle)
                    }
                }
            }
            .buttonStyle(.plain)
            .background(Self.fill, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)
        }
        .alert(DemoBackText.title, isPresented: $editingBackText) {
            TextField(DemoBackText.example, text: $backTextDraft)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("OK") { settings.backText = DemoBackText.plain(backTextDraft) }
        } message: {
            Text(DemoBackText.hint)
        }
        .scrollBounceBehavior(.basedOnSize)
        // The rows run on under the home indicator, and can be scrolled
        // clear of it; the status line, when there is one, stays above.
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .ignoresSafeArea(.container, edges: bottomInset > 0 ? .bottom : [])
    }

    /// A menu's row: what it has set, opening its choices.
    private func menuRow(_ menu: DemoMenu) -> some View {
        Menu {
            Section(menu.title) {
                ForEach(menu.items.filter { !$0.opensFile || openBackLogo != nil }) { item in
                    Button {
                        if item.opensFile { openBackLogo?() } else { item.apply(&settings) }
                    } label: {
                        if item.isOn(settings) {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            }
        } label: {
            row(menu.symbol, menu.title, menu.current(settings), .picks)
        }
        .menuStyle(.button)
        .accessibilityIdentifier(menu.title)
    }

    /// A slider's row: the value, which can be copied into an app, over the
    /// slider that sets it.
    private func sliderRow(_ slider: DemoSlider) -> some View {
        VStack(spacing: 4) {
            let current = settings[keyPath: slider.value]
            row(slider.symbol, slider.title, slider.describe(current), nil)
                .monospacedDigit()
            // The ↺ under the icon, always there so nothing moves when the
            // value comes off or back to where the demo opens.
            HStack(spacing: 12) {
                Button {
                    settings[keyPath: slider.value] = slider.reset
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(!slider.isMoved(current))
                .accessibilityLabel(slider.resetTitle)
                .accessibilityIdentifier(slider.resetTitle)
                Slider(
                    value: $settings[dynamicMember: slider.value], in: slider.range,
                    step: slider.step
                ) {
                    Text(slider.title)
                }
                .accessibilityIdentifier(slider.title)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    /// The mark at a row's end: it opens something, or offers choices.
    private enum Accessory: String {
        case opens = "chevron.right"
        case picks = "chevron.up.chevron.down"
    }

    /// The table's rows are drawn on this, over the grouped background.
    private static let fill = Color(uiColor: .secondarySystemGroupedBackground)

    /// A row: the icon and the name, then what is set, then a mark of what a
    /// tap does.
    private func row(_ symbol: String, _ title: String, _ value: String?, _ accessory: Accessory?)
        -> some View
    {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 24)
            Text(title)
            Spacer(minLength: 8)
            if let value {
                Text(value).foregroundStyle(.secondary).lineLimit(1)
            }
            if let accessory {
                Image(systemName: accessory.rawValue)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// The line between rows, from under the names to the edge.
    private var divider: some View {
        Divider().padding(.leading, 52)
    }
}
