import Luster
import Observation
import RealityKit
import SwiftUI

/// The live state behind a badge view: the scene on stage, the pose, the drag
/// momentum, and how close a pinch has brought the badge.
@MainActor @Observable
final class LusterStage {
    /// Added to the RealityView once; scenes come and go beneath it.
    @ObservationIgnored let root = Entity()
    private(set) var state = LusterState.idle {
        didSet { change &+= 1 }
    }
    /// Moves on every time the state is set, so a view watching it hears of a
    /// new badge even when it looks like the last one, or of a second failure
    /// worded as the first was. Setting the same state again counts: a second
    /// `.minting` is a second mint.
    private(set) var change = 0
    @ObservationIgnored private(set) var scene: LusterScene?
    /// Whether a badge is in the scene. A view with none shows its
    /// placeholder.
    private(set) var showing = false
    /// The source and options `state` is about, once a load has begun.
    @ObservationIgnored private var loaded: (source: LusterSource, options: LusterOptions)?
    /// The appearance last asked for, which a badge still being struck has to
    /// arrive in.
    @ObservationIgnored private var appearance = LusterAppearance()
    @ObservationIgnored var updates: LusterSubscription?

    /// Tilt (about x) and spin (about y), radians. Kept across badges.
    @ObservationIgnored private(set) var pose = LusterScene.restingPose
    @ObservationIgnored private(set) var velocity: Float = 0
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var lastTranslation = CGSize.zero
    @ObservationIgnored var momentumEnabled = true
    /// Whether a drag turns the badge; turned off, one under way ends and a
    /// flick stops.
    @ObservationIgnored var rotationEnabled = true {
        didSet {
            guard !rotationEnabled else { return }
            dragging = false
            touching = false
            velocity = 0
            // No drag is left to end a pinch that is over.
            if pinch == nil { pinched = false }
        }
    }
    /// Whether the badge keeps turning on its own, at `autoRotationSpeed`,
    /// until a touch stops it.
    @ObservationIgnored var autoRotationEnabled = false {
        // Turned on again, it turns again after a touch.
        didSet { if autoRotationEnabled && !oldValue { autoRotationHalted = false } }
    }
    /// A touch has stopped the badge turning on its own, until it is turned
    /// on again: whoever touched it wants to look.
    @ObservationIgnored private(set) var autoRotationHalted = false
    /// How fast it turns on its own, radians a second. A new one sets which
    /// way it turns by its sign, below zero the other way, until a flick.
    @ObservationIgnored var autoRotationSpeed = LusterScene.autoRotationSpeed {
        didSet {
            guard autoRotationSpeed != oldValue else { return }
            // A new speed starts it again after a touch.
            autoRotationHalted = false
            if autoRotationSpeed != 0 { autoRotationDirection = autoRotationSpeed < 0 ? -1 : 1 }
        }
    }
    /// Which way the badge turns on its own: the way it was last flicked.
    @ObservationIgnored private var autoRotationDirection: Float = 1
    /// The view's size, points.
    @ObservationIgnored var size = CGSize(width: 1, height: 1) {
        didSet { scene?.aspectRatio = aspectRatio }
    }
    private var aspectRatio: Float { Float(size.width / max(size.height, 1)) }

    /// Whether a pinch brings the badge closer; turned off, it is put back.
    @ObservationIgnored var zoomEnabled = true {
        didSet {
            guard !zoomEnabled else { return }
            pinch = nil
            see(.atRest)
        }
    }
    /// How close a pinch has brought the badge, and where it looks. Kept
    /// across badges, as the pose is.
    @ObservationIgnored private(set) var look = LusterLook.atRest
    /// The zoom and the point of the badge between the fingers as a pinch
    /// began.
    @ObservationIgnored private var pinch: (zoom: Float, point: SIMD2<Float>)?
    /// A pinch was made since the fingers came down: the one left behind
    /// does not turn the badge.
    @ObservationIgnored private var pinched = false
    /// A finger or the pointer is down, dragging.
    @ObservationIgnored private var touching = false

    private static let handling = LusterHandling.standard
    static let spinPerPoint = handling.spinPerPoint
    static let tiltPerPoint = handling.tiltPerPoint
    static let tiltLimit = handling.tiltLimit

    /// How a new badge is brought on.
    @ObservationIgnored var entrance = LusterEntrance.none {
        didSet {
            // A new one is shown at once on the badge on screen.
            if entrance != oldValue, entrance != .none, scene != nil { enter() }
        }
    }
    /// Whether the system asks for reduced motion: no entrance plays, and
    /// one under way ends where it was going.
    @ObservationIgnored var reducesMotion = false {
        didSet {
            guard reducesMotion, entering != nil else { return }
            entering = nil
            turnScene()
        }
    }
    /// How long an entrance takes, seconds.
    @ObservationIgnored var entranceDuration = LusterScene.entranceDuration
    /// The entrance under way, and how far into it the badge is, seconds.
    @ObservationIgnored private(set) var entering: (kind: LusterEntrance, elapsed: TimeInterval)?
    /// Whether any of the view is on the screen: an entrance moves on only
    /// then, so that it is not played out unseen.
    @ObservationIgnored var onScreen = true
    /// A frame slower than this moves an entrance on by one frame at 60 Hz
    /// only: frames that slow are a view not yet drawing at its pace, which
    /// would leave the entrance unseen.
    static let slowFrame: TimeInterval = 0.05

    /// What is left of the entrance: a flip about the badge's own x, and a
    /// spin to add to the pose's.
    private var entranceLeft: SIMD2<Float> {
        guard let entering else { return .zero }
        let progress = Float(entering.elapsed / max(entranceDuration, 0.001))
        return LusterHandling.entrance(entering.kind, progress: progress)
    }

    /// The pose on screen: the pose, and as much of the entrance's spin as is
    /// left. What is left of a flip is turned after it, as `shownFlip`.
    var shownPose: SIMD2<Float> { pose + SIMD2(0, entranceLeft.y) }

    /// What is left of a flip entrance, about the badge's own x.
    var shownFlip: Float { entranceLeft.x }

    /// Turns the badge on screen to the pose and what is left of the entrance.
    private func turnScene() {
        let left = entranceLeft
        scene?.pose = pose + SIMD2(0, left.y)
        scene?.flip = left.x
    }

    private func enter() {
        entering = entrance == .none || reducesMotion || entranceDuration <= 0 ? nil : (entrance, 0)
        turnScene()
    }

    /// A touch ends a spin entrance where it is, the spin kept in the pose.
    /// A flip, which no tilt and spin can hold, runs on to its end under the
    /// finger.
    private func settleEntrance() {
        guard let entering, entering.kind == .spinLeft || entering.kind == .spinRight else {
            return
        }
        pose.y += entranceLeft.y
        self.entering = nil
        turnScene()
    }

    /// The pose last asked for by `rest(at:)`.
    @ObservationIgnored private var restingPose = LusterScene.restingPose

    /// Turns the badge to `pose` (tilt, spin; radians), where it stops: the
    /// pose a view opens on, or a new one it is given. The same one again
    /// does nothing, so a view coming back on screen keeps the badge where it
    /// was left. The tilt is kept within the limit a drag has.
    func rest(at pose: SIMD2<Float>) {
        guard pose != restingPose else { return }
        restingPose = pose
        velocity = 0
        self.pose = SIMD2(min(Self.tiltLimit, max(-Self.tiltLimit, pose.x)), pose.y)
        turnScene()
    }

    func load(
        _ source: LusterSource?, options: LusterOptions,
        appearance: LusterAppearance
    ) async {
        guard let source else {
            loaded = nil
            show(nil)
            state = .idle
            return
        }
        self.appearance = appearance
        loaded = (source, options)
        state = .minting
        // The studio's shared resources are made while the badge is struck,
        // if the app has not made them already.
        LusterEngine.prewarm()
        do {
            let badge = try await LusterEngine.mint(source, options: options)
            // The badge on stage already, as when a view comes back on screen:
            // kept, rather than built again.
            if let scene, scene.badge == badge {
                while scene.appearance != self.appearance {
                    await scene.apply(self.appearance)
                }
                try Task.checkCancellation()
                state = .ready(badge)
                return
            }
            let scene = try await LusterScene.make(badge, appearance: self.appearance)
            // The appearance may have changed while the scene was built.
            while scene.appearance != self.appearance {
                await scene.apply(self.appearance)
            }
            // A newer source may have taken over while this one was built.
            try Task.checkCancellation()
            show(scene)
            state = .ready(badge)
        } catch is CancellationError {
            // Superseded: the newer load reports its own state.
        } catch _ where Task.isCancelled {
            // Superseded too, failing as its loader was stopped: a loader
            // may say so in its own words.
        } catch {
            state = .failed(error)
        }
    }

    func apply(_ appearance: LusterAppearance) async {
        self.appearance = appearance
        await scene?.apply(appearance)
    }

    /// What a placeholder for `source` and `options` is told: their failure
    /// once they have failed, and `.minting` until then, before their load
    /// has begun too.
    func placeholderState(for source: LusterSource?, options: LusterOptions) -> LusterState {
        if case .failed = state, let loaded, loaded.source == source, loaded.options == options {
            return state
        }
        return .minting
    }

    private func show(_ scene: LusterScene?) {
        self.scene?.root.removeFromParent()
        self.scene = scene
        showing = scene != nil
        guard let scene else {
            entering = nil
            return
        }
        scene.aspectRatio = aspectRatio
        scene.look = look
        enter()
        root.addChild(scene.root)
    }

    // MARK: Interaction

    func dragChanged(_ translation: CGSize) {
        guard rotationEnabled else { return }
        touching = true
        guard !pinched else { return }
        if !dragging {
            settleEntrance()
            dragging = true
            // A touch before a badge is on screen leaves the one to come
            // turning.
            if scene != nil { autoRotationHalted = true }
            velocity = 0
            lastTranslation = .zero
        }
        let dx = Float(translation.width - lastTranslation.width)
        let dy = Float(translation.height - lastTranslation.height)
        lastTranslation = translation
        pose.y += dx * Self.spinPerPoint
        // Screen y grows downward: dragging down tips the badge's top toward
        // the viewer.
        pose.x = min(Self.tiltLimit, max(-Self.tiltLimit, pose.x + dy * Self.tiltPerPoint))
        turnScene()
    }

    func dragEnded(velocity: CGSize) {
        guard rotationEnabled else { return }
        dragging = false
        self.velocity = momentumEnabled && !pinched ? Float(velocity.width) * Self.spinPerPoint : 0
        if self.velocity != 0 { autoRotationDirection = self.velocity < 0 ? -1 : 1 }
        pinched = false
        touching = false
    }

    // MARK: Bringing it closer

    /// Two fingers or a trackpad pinch at `location`, points in the view.
    /// The drag gives way to it, without a flick.
    func pinchBegan(at location: CGPoint) {
        guard zoomEnabled, scene != nil else { return }
        settleEntrance()
        pinched = true
        autoRotationHalted = true
        dragging = false
        velocity = 0
        pinch = (look.zoom, look.under(fraction(location)))
    }

    /// The pinch is `scale` times its spread as it began, between the
    /// fingers at `location`: the point of the badge that was there stays
    /// there.
    func pinchChanged(scale: CGFloat, at location: CGPoint) {
        guard let pinch else { return }
        see(
            LusterHandling.look(
                pinch.zoom * Float(scale), point: pinch.point, at: fraction(location)))
    }

    func pinchEnded() {
        pinch = nil
        // A trackpad's pinch comes with no drag to end it.
        if !touching { pinched = false }
    }

    /// The fingers are off the view, however their gestures ended: one
    /// cancelled tells neither its end nor the drag's.
    func touchesEnded() {
        if touching { dragEnded(velocity: .zero) }
        pinchEnded()
    }

    #if canImport(AppKit) && !canImport(UIKit)
    /// The same as `pinchChanged`, from a gesture that gives no beginning of
    /// its own.
    func pinch(scale: CGFloat, at location: CGPoint) {
        if pinch == nil { pinchBegan(at: location) }
        pinchChanged(scale: scale, at: location)
    }

    /// Whether a slide would move the badge: it is brought closer.
    var canSlide: Bool { zoomEnabled && scene != nil && look.zoom > 1 }

    /// Moves the badge brought closer by `delta` points, as a trackpad's
    /// two fingers slide; false at its size, where the slide is not its.
    func slide(by delta: CGSize) -> Bool {
        guard canSlide else { return false }
        autoRotationHalted = true
        let frame = SIMD2(Float(size.width), Float(size.height)) * look.zoom
        let middle = SIMD2(look.x, look.y) - SIMD2(Float(delta.width), Float(delta.height)) / frame
        see(LusterHandling.look(look.zoom, point: middle, at: .zero))
        return true
    }
    #endif

    /// Back at its size, in the middle: a double tap.
    func putBack() {
        see(.atRest)
    }

    private func see(_ look: LusterLook) {
        self.look = look
        scene?.look = look
    }

    /// A point in the view, in fractions of it from its middle.
    private func fraction(_ location: CGPoint) -> SIMD2<Float> {
        SIMD2(
            Float(location.x / max(size.width, 1)) - 0.5,
            Float(location.y / max(size.height, 1)) - 0.5)
    }

    /// Advances the entrance, momentum, or the badge's turning on its own,
    /// by `dt` seconds; called every frame. A flick slower than the turn on
    /// its own gives way to it, rather than coming to rest first.
    func step(_ dt: TimeInterval) {
        var moved = false
        if var entering, onScreen {
            entering.elapsed += dt > Self.slowFrame ? 1.0 / 60 : dt
            self.entering = entering.elapsed < entranceDuration ? entering : nil
            moved = true
        }
        if !dragging, !touching {
            let speed = abs(autoRotationSpeed)
            if autoRotationEnabled, !autoRotationHalted, speed > 0, pinch == nil,
                abs(velocity) <= speed
            {
                velocity = 0
                pose.y += autoRotationDirection * speed * Float(dt)
                moved = true
            } else if velocity != 0 {
                let coast = LusterHandling.coast(velocity, dt: Float(dt))
                pose.y += coast.turn
                velocity = coast.velocity
                moved = true
            }
        }
        if moved { turnScene() }
        if let onPose, shownPose != reportedPose {
            reportedPose = shownPose
            onPose(shownPose)
        }
    }

    /// Told the pose on screen once a frame when it has changed, for an
    /// editor that follows the badge; not part of the API.
    @ObservationIgnored var onPose: (@MainActor (SIMD2<Float>) -> Void)?
    @ObservationIgnored private var reportedPose: SIMD2<Float>?
}

/// A subscription cancelled when it is let go.
final class LusterSubscription: Sendable {
    nonisolated(unsafe) private let subscription: EventSubscription
    init(_ subscription: EventSubscription) { self.subscription = subscription }
    deinit { subscription.cancel() }
}
