import LusterUI
import SwiftUI
import UIKit

/// `-compare`: LusterView above and LusterUIView below, the same size and
/// the same settings, to see that the two draw and handle alike. The SVG
/// row steps through the bundled samples; `-sample <name>` opens on one.
/// `-only-swiftui` or `-only-uiview` shows one alone, the same size as the
/// other would be: in the simulator, a second RealityKit view on screen is
/// drawn late, whichever kind it is, so stills to compare are taken alone.
struct CompareView: View {
    static var requested: Bool { CommandLine.arguments.contains("-compare") }

    @State private var settings = DemoSettings.compared
    @State private var swiftUIStatus = "idle"
    @State private var uiKitStatus = "idle"

    var body: some View {
        VStack(spacing: 0) {
            let arguments = CommandLine.arguments
            if !arguments.contains("-only-uiview") {
                panel("LusterView (SwiftUI)", status: swiftUIStatus) {
                    LusterView(
                        source: settings.source, options: settings.options,
                        appearance: settings.appearance
                    ) { swiftUIStatus = describe($0) }
                }
            }
            if !arguments.contains("-only-uiview") && !arguments.contains("-only-swiftui") {
                Divider()
            }
            if !arguments.contains("-only-swiftui") {
                panel("LusterUIView (ARView)", status: uiKitStatus) {
                    LusterUIViewPanel(settings: settings) { uiKitStatus = describe($0) }
                }
            }
            DemoMenuTable(settings: $settings, open: nextSample, openBackLogo: nil, export: nil)
                .frame(height: 220)
                .padding(.vertical, 12)
                .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    private func panel(
        _ title: String, status: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading) {
                    Text(title).font(.caption.bold())
                    Text(status).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                .padding(8)
                .allowsHitTesting(false)
            }
    }

    private func nextSample() {
        let samples = Sample.benchmarked
        guard !samples.isEmpty else { return }
        let index = samples.firstIndex { settings.source == .url($0.url) } ?? -1
        let next = samples[(index + 1) % samples.count]
        settings.source = .url(next.url)
        settings.sourceTitle = next.title
    }

    private func describe(_ state: LusterState) -> String {
        switch state {
        case .idle: "idle"
        case .minting: "minting…"
        case .ready(let badge): "ready \(badge.designKey.prefix(6))"
        case .failed(let error): "failed: \(error)"
        }
    }
}

extension DemoSettings {
    /// The demo's settings, opening on `-sample <name>` when it is given.
    static var compared: DemoSettings {
        var settings = DemoSettings()
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "-sample"), index + 1 < arguments.endIndex,
            let sample = Sample.benchmarked.first(where: { $0.name == arguments[index + 1] })
        {
            settings.source = .url(sample.url)
            settings.sourceTitle = sample.title
        }
        return settings
    }
}

/// `LusterUIView` in SwiftUI, set from the demo's settings.
struct LusterUIViewPanel: UIViewRepresentable {
    let settings: DemoSettings
    let onState: @MainActor (LusterState) -> Void

    func makeUIView(context: Context) -> LusterUIView {
        let view = LusterUIView(source: settings.source, appearance: settings.appearance)
        view.options = settings.options
        view.restingTilt = settings.restingTilt
        view.restingSpin = settings.restingSpin
        view.autoRotationEnabled = settings.autoRotationSpeed != 0
        view.autoRotationSpeed = settings.autoRotationSpeed
        view.entrance = settings.entrance
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        view.placeholderView = spinner
        view.onStateChange = report(to: view)
        return view
    }

    func updateUIView(_ view: LusterUIView, context: Context) {
        // Setting what is already set does nothing.
        view.source = settings.source
        view.options = settings.options
        view.badgeAppearance = settings.appearance
        view.restingTilt = settings.restingTilt
        view.restingSpin = settings.restingSpin
        view.autoRotationEnabled = settings.autoRotationSpeed != 0
        view.autoRotationSpeed = settings.autoRotationSpeed
        view.entrance = settings.entrance
        view.onStateChange = report(to: view)
    }

    /// Stops the spinner on a failure, as `LusterView` shows nothing then.
    /// The view itself takes it away as the badge arrives.
    private func report(to view: LusterUIView) -> @MainActor (LusterState) -> Void {
        { [onState, weak view] state in
            if let spinner = view?.placeholderView as? UIActivityIndicatorView {
                switch state {
                case .minting: spinner.startAnimating()
                case .failed: spinner.stopAnimating()
                case .idle, .ready: break
                }
            }
            onState(state)
        }
    }
}
