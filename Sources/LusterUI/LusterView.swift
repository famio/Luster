import Luster
import RealityKit
import SwiftUI

/// A badge minted from an SVG, lit in the studio. Drag to turn it; it keeps
/// spinning briefly with momentum, and, with `autoRotationEnabled`, goes on
/// turning on its own. Pinch to bring it closer and slide two
/// fingers to look about it; a double tap puts it back.
///
/// Minting runs off the main actor; while it runs the previous badge stays on
/// screen. Changing `source` cancels a mint in flight. Changing `appearance`
/// only re-lights and re-plates.
///
/// Until a badge is on screen the view shows its placeholder, if it is given
/// one:
///
/// ```swift
/// LusterView(source: .url(url)) { state in
///     if case .failed = state { Image(systemName: "exclamationmark.triangle") }
///     else { ProgressView() }
/// }
/// ```
public struct LusterView: View {
    /// The tilt the badge rests at unless told otherwise, radians: slightly
    /// leaned back, so the edge shows depth.
    nonisolated public static let restingTilt = LusterScene.restingPose.x
    /// The spin the badge rests at unless told otherwise, radians: slightly
    /// turned, so the edge shows depth.
    nonisolated public static let restingSpin = LusterScene.restingPose.y
    /// How fast the badge turns on its own unless told otherwise, radians a
    /// second: about once in twelve seconds.
    nonisolated public static let autoRotationSpeed = LusterScene.autoRotationSpeed
    /// How long an entrance takes unless told otherwise, seconds.
    nonisolated public static let entranceDuration = LusterScene.entranceDuration

    public var source: LusterSource?
    public var options: LusterOptions
    public var appearance: LusterAppearance
    /// Whether a flick keeps the badge turning. A flick never does while the
    /// system asks for reduced motion, whatever this says.
    public var momentumEnabled: Bool
    /// Whether a pinch brings the badge closer. Turned off, the badge is put
    /// back at its size.
    public var zoomEnabled: Bool
    /// Whether a drag turns the badge. Turned off, the badge stops where it is
    /// and a drag is left to what is round the view, such as a scroll view. A
    /// pinch still brings it closer, and it still turns on its own and plays
    /// its entrance, which only a pinch then interrupts.
    public var rotationEnabled: Bool
    /// How far the badge leans back about the horizontal axis at rest,
    /// radians: `LusterView.restingTilt` unless given. A new one turns the
    /// badge to it. It is kept within the limit a drag has.
    public var restingTilt: Float
    /// How far the badge is turned about the vertical axis at rest, radians:
    /// `LusterView.restingSpin` unless given. A new one turns the badge to it.
    public var restingSpin: Float
    /// Whether the badge keeps turning on its own. A touch stops it until this
    /// is turned on again. It never turns while the system asks for reduced
    /// motion, whatever this says.
    public var autoRotationEnabled: Bool
    /// How fast the badge turns on its own, radians a second: about once in
    /// twelve seconds unless given. Above zero it turns counterclockwise seen
    /// from above, its face moving right, as a drag to the right turns it;
    /// below zero the other way. A flick turns it the way it was flicked.
    public var autoRotationSpeed: Float
    /// How a new badge is brought on: at its pose at once, unless given. A new
    /// one plays at once on the badge on screen, and waits while the view is
    /// scrolled off the screen. A touch ends a spin where it is, and a flip
    /// runs on to its end. None plays while the system asks for reduced motion.
    public var entrance: LusterEntrance
    /// How long an entrance takes, seconds.
    public var entranceDuration: TimeInterval
    public var onStateChange: (@MainActor (LusterState) -> Void)?
    /// Erased, so that the view's type is the same with a placeholder or
    /// without, whatever the placeholder is.
    let placeholder: ((LusterState) -> AnyView)?
    /// Told whether a placeholder is due, for `LusterNSView`, which shows its
    /// own over the view.
    var onPlaceholderChange: (@MainActor (Bool) -> Void)?

    #if canImport(UIKit)
    /// What the badge view last told of its stage.
    @State private var report = LusterReport()
    #else
    /// See `onPoseChange(_:)`.
    var onPoseChange: (@MainActor (_ tilt: Float, _ spin: Float) -> Void)?
    @State private var stage = LusterStage()
    /// Up while the mouse or a trackpad is on the view: a gesture cancelled
    /// says so only by these going down.
    @GestureState private var dragging = false
    @GestureState private var pinching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif

    public init(
        source: LusterSource?, options: LusterOptions = .init(),
        appearance: LusterAppearance = .init(),
        momentumEnabled: Bool = true,
        zoomEnabled: Bool = true,
        rotationEnabled: Bool = true,
        restingTilt: Float = LusterView.restingTilt,
        restingSpin: Float = LusterView.restingSpin,
        autoRotationEnabled: Bool = false,
        autoRotationSpeed: Float = LusterView.autoRotationSpeed,
        entrance: LusterEntrance = .none,
        entranceDuration: TimeInterval = LusterView.entranceDuration,
        onStateChange: (@MainActor (LusterState) -> Void)? = nil
    ) {
        self.source = source
        self.options = options
        self.appearance = appearance
        self.momentumEnabled = momentumEnabled
        self.zoomEnabled = zoomEnabled
        self.rotationEnabled = rotationEnabled
        self.restingTilt = restingTilt
        self.restingSpin = restingSpin
        self.autoRotationEnabled = autoRotationEnabled
        self.autoRotationSpeed = autoRotationSpeed
        self.entrance = entrance
        self.entranceDuration = entranceDuration
        self.onStateChange = onStateChange
        placeholder = nil
    }

    /// `placeholder` is shown over the view, in the middle, while a source is
    /// set and no badge is on screen: while the first is struck, given
    /// `.minting`, and if it fails, given `.failed`. A badge struck later
    /// takes the place of the one on screen without it.
    public init<Placeholder: View>(
        source: LusterSource?, options: LusterOptions = .init(),
        appearance: LusterAppearance = .init(),
        momentumEnabled: Bool = true,
        zoomEnabled: Bool = true,
        rotationEnabled: Bool = true,
        restingTilt: Float = LusterView.restingTilt,
        restingSpin: Float = LusterView.restingSpin,
        autoRotationEnabled: Bool = false,
        autoRotationSpeed: Float = LusterView.autoRotationSpeed,
        entrance: LusterEntrance = .none,
        entranceDuration: TimeInterval = LusterView.entranceDuration,
        onStateChange: (@MainActor (LusterState) -> Void)? = nil,
        @ViewBuilder placeholder: @escaping (LusterState) -> Placeholder
    ) {
        self.source = source
        self.options = options
        self.appearance = appearance
        self.momentumEnabled = momentumEnabled
        self.zoomEnabled = zoomEnabled
        self.rotationEnabled = rotationEnabled
        self.restingTilt = restingTilt
        self.restingSpin = restingSpin
        self.autoRotationEnabled = autoRotationEnabled
        self.autoRotationSpeed = autoRotationSpeed
        self.entrance = entrance
        self.entranceDuration = entranceDuration
        self.onStateChange = onStateChange
        self.placeholder = { AnyView(placeholder($0)) }
    }

    /// Whether a source is set and no badge is on screen.
    private var placeholderDue: Bool { source != nil && !showing }

    #if canImport(UIKit)
    private var change: Int { report.change }
    private var state: LusterState { report.state }
    private var showing: Bool { report.showing }
    private var placeholderState: LusterState { report.placeholder }
    #else
    private var change: Int { stage.change }
    private var state: LusterState { stage.state }
    private var showing: Bool { stage.showing }
    private var placeholderState: LusterState {
        stage.placeholderState(for: source, options: options)
    }
    #endif

    public var body: some View {
        badge
            .onChange(of: change) {
                onStateChange?(state)
            }
            .onChange(of: placeholderDue, initial: true) { _, due in
                onPlaceholderChange?(due)
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Badge"))
            // Outside the badge's element, so that what it says is heard.
            .overlay {
                if let placeholder {
                    ZStack {
                        if placeholderDue {
                            placeholder(placeholderState)
                                // There from the first frame, and fading as
                                // the badge arrives: the fade covers the frame
                                // or two a badge can take to be drawn.
                                .transition(.asymmetric(insertion: .identity, removal: .opacity))
                        }
                    }
                    .animation(.easeOut(duration: 0.2), value: placeholderDue)
                }
            }
    }

    #if canImport(UIKit)
    /// `LusterUIView`, drawn by an `ARView`: a `RealityView` taken off the
    /// screen slows the whole app on a device for about a second, every other
    /// time, and an `ARView` does not.
    private var badge: some View {
        GreyingBadge(view: self, report: $report, grayscale: appearance.shownGrayscale)
    }
    #else
    private var badge: some View {
        RealityView { content in
            // The studio's values are set against a standard range; letting
            // the view stretch them would light the badge differently from
            // every still taken of it.
            content.renderingEffects.dynamicRange = .standard
            content.add(stage.root)
            // Held weakly, so that the stage, and with it the subscription,
            // goes when the view does.
            stage.updates = LusterSubscription(
                content.subscribe(to: SceneEvents.Update.self) { [weak stage = stage] event in
                    MainActor.assumeIsolated { stage?.step(event.deltaTime) }
                })
        }
        // Weighs the finished picture as LusterSnapshot does a still. There at
        // 0 too: put on and taken off, it would make the view anew.
        .grayscale(Double(appearance.shownGrayscale))
        .onGeometryChange(for: CGSize.self) { geometry in
            geometry.size
        } action: { size in
            stage.size = size
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { stage.dragChanged($0.translation) }
                .onEnded { stage.dragEnded(velocity: $0.velocity) },
            isEnabled: rotationEnabled
        )
        .pinchable(stage, pinching: $pinching)
        .onChange(of: dragging || pinching) { _, down in
            if !down { stage.touchesEnded() }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { stage.putBack() })
        .task(id: Pair(source, options)) {
            await stage.load(source, options: options, appearance: appearance.inColor)
        }
        .task(id: appearance.inColor) {
            await stage.apply(appearance.inColor)
        }
        .onChange(of: !reduceMotion && momentumEnabled, initial: true) { _, momentum in
            stage.momentumEnabled = momentum
        }
        .onChange(of: zoomEnabled, initial: true) { _, zoom in
            stage.zoomEnabled = zoom
        }
        .onChange(of: rotationEnabled, initial: true) { _, rotation in
            stage.rotationEnabled = rotation
        }
        .onChange(of: SIMD2(restingTilt, restingSpin), initial: true) { _, pose in
            stage.rest(at: pose)
        }
        .onChange(of: !reduceMotion && autoRotationEnabled, initial: true) { _, auto in
            stage.autoRotationEnabled = auto
        }
        .onChange(of: autoRotationSpeed, initial: true) { _, speed in
            stage.autoRotationSpeed = speed
        }
        .onChange(of: entranceDuration, initial: true) { _, duration in
            stage.entranceDuration = duration
        }
        .onChange(of: reduceMotion, initial: true) { _, reduce in
            stage.reducesMotion = reduce
        }
        .onChange(of: entrance, initial: true) { _, entrance in
            stage.entrance = entrance
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible in
            stage.onScreen = visible
        }
        .onAppear {
            if let told = onPoseChange {
                stage.onPose = { pose in told(pose.x, pose.y) }
            }
        }
    }
    #endif
}

#if !canImport(UIKit)
extension LusterView {
    /// Tells `action` the badge's pose on screen, tilt and spin in radians,
    /// as it turns: dragged, coasting, turning on its own or put to a new
    /// resting pose. For the Luster app's studio editor, which shows what
    /// the badge's face reflects; not part of the API.
    @_spi(Editor) public func onPoseChange(
        _ action: @escaping @MainActor (_ tilt: Float, _ spin: Float) -> Void
    ) -> LusterView {
        var view = self
        view.onPoseChange = action
        return view
    }
}
#endif

#if canImport(UIKit)
/// The badge with its grey following an animation of SwiftUI's frame by
/// frame, as a modifier's does. A view round `BadgeView`: a representable is
/// not animated itself.
private struct GreyingBadge: View, Animatable {
    let view: LusterView
    @Binding var report: LusterReport
    var grayscale: Float

    nonisolated var animatableData: Float {
        get { grayscale }
        set { grayscale = newValue }
    }

    var body: some View {
        var view = view
        view.appearance.grayscale = grayscale
        return BadgeView(view: view, report: $report)
    }
}

/// `LusterUIView`, given the view's arguments as they change, telling the
/// view of its stage. It sees for itself how large it is, whether it is on
/// the screen and whether the system asks for reduced motion. SwiftUI may
/// hand it to another item, in a lazy grid say: it is then given that item's
/// arguments, and mints its badge.
private struct BadgeView: UIViewRepresentable {
    let view: LusterView
    @Binding var report: LusterReport

    func makeUIView(context: Context) -> LusterUIView {
        LusterUIView(source: view.source, options: view.options, appearance: view.appearance)
    }

    func updateUIView(_ badge: LusterUIView, context: Context) {
        badge.set(source: view.source, options: view.options)
        badge.badgeAppearance = view.appearance
        badge.momentumEnabled = view.momentumEnabled
        badge.zoomEnabled = view.zoomEnabled
        badge.rotationEnabled = view.rotationEnabled
        badge.restingTilt = view.restingTilt
        badge.restingSpin = view.restingSpin
        badge.autoRotationEnabled = view.autoRotationEnabled
        badge.autoRotationSpeed = view.autoRotationSpeed
        badge.entranceDuration = view.entranceDuration
        badge.entrance = view.entrance
        // The placeholder is the view's, over this one; while it is up a
        // touch is left to it.
        badge.placeholderOverlaid = view.placeholder != nil
        // Told later, as the stage's state is set: not while SwiftUI updates.
        let report = $report
        badge.onReport = { report.wrappedValue = $0 }
        // A view handed over from another item tells of its own stage.
        let now = badge.report
        if now.change != self.report.change || now.showing != self.report.showing {
            Task { @MainActor in report.wrappedValue = badge.report }
        }
    }
}
#endif

#if !canImport(UIKit)
/// Two values SwiftUI can watch together.
private struct Pair<A: Hashable & Sendable, B: Hashable & Sendable>: Hashable, Sendable {
    let a: A
    let b: B

    init(_ a: A, _ b: B) {
        self.a = a
        self.b = b
    }
}
#endif

extension Color {
    /// A colour from the engine's palette, in sRGB.
    public init(_ c: LusterColor) {
        self.init(.sRGB, red: Double(c.red), green: Double(c.green), blue: Double(c.blue))
    }
}
