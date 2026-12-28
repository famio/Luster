#if canImport(UIKit)
import Luster
import Combine
import Observation
import RealityKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// `LusterView` for UIKit, as a plain view: RealityKit's `ARView` with no
/// camera, so neither SwiftUI nor a hosting controller is inside it, and it
/// goes wherever a view can.
///
/// On iOS `LusterView` is this view, wrapped for SwiftUI: the same minting,
/// pose, drag, momentum and pinch.
public final class LusterUIView: UIView {
    public var source: LusterSource? {
        didSet {
            // The same source again does nothing, and leaves a placeholder
            // fading out to finish.
            guard source != oldValue else { return }
            reload()
            updatePlaceholder(animated: false)
        }
    }
    public var options = LusterOptions() {
        didSet { if options != oldValue { reload() } }
    }
    /// Named apart from AppKit's `NSView.appearance`, as the macOS view is.
    public var badgeAppearance: LusterAppearance {
        didSet {
            if badgeAppearance.inColor != oldValue.inColor { reapply() }
            if badgeAppearance.shownGrayscale != oldValue.shownGrayscale { gray() }
        }
    }
    /// Whether a flick keeps the badge turning. A flick never does while the
    /// system asks for reduced motion, whatever this says.
    public var momentumEnabled = true {
        didSet { reduceMotionChanged() }
    }
    /// Whether a pinch brings the badge closer. Turned off, the badge is put
    /// back at its size.
    public var zoomEnabled = true {
        didSet {
            stage.zoomEnabled = zoomEnabled
            turning.twoFingers = zoomEnabled
            turning.isEnabled = rotationEnabled || zoomEnabled
        }
    }
    /// Whether a drag turns the badge. Turned off, the badge stops where it is
    /// and a drag is left to what is round the view, such as a scroll view. A
    /// pinch still brings it closer, and it still turns on its own and plays
    /// its entrance, which only a pinch then interrupts.
    public var rotationEnabled = true {
        didSet {
            guard rotationEnabled != oldValue else { return }
            stage.rotationEnabled = rotationEnabled
            // A drag under way is cancelled.
            turning.isEnabled = false
            turning.oneFinger = rotationEnabled
            turning.isEnabled = rotationEnabled || zoomEnabled
        }
    }
    /// How far the badge leans back about the horizontal axis at rest,
    /// radians: `LusterView.restingTilt` unless given. A new one turns the
    /// badge to it. It is kept within the limit a drag has.
    public var restingTilt = LusterView.restingTilt {
        didSet { if restingTilt != oldValue { stage.rest(at: restingPose) } }
    }
    /// How far the badge is turned about the vertical axis at rest, radians:
    /// `LusterView.restingSpin` unless given. A new one turns the badge to it.
    public var restingSpin = LusterView.restingSpin {
        didSet { if restingSpin != oldValue { stage.rest(at: restingPose) } }
    }
    private var restingPose: SIMD2<Float> { SIMD2(restingTilt, restingSpin) }
    /// Whether the badge keeps turning on its own. A touch stops it until this
    /// is turned on again. It never turns while the system asks for reduced
    /// motion, whatever this says.
    public var autoRotationEnabled = false {
        didSet { reduceMotionChanged() }
    }
    /// How fast the badge turns on its own, radians a second: about once in
    /// twelve seconds unless given. Above zero it turns counterclockwise seen
    /// from above, its face moving right, as a drag to the right turns it;
    /// below zero the other way. A flick turns it the way it was flicked.
    public var autoRotationSpeed = LusterView.autoRotationSpeed {
        didSet { stage.autoRotationSpeed = autoRotationSpeed }
    }
    /// How a new badge is brought on: at its pose at once, unless given. A new
    /// one plays at once on the badge on screen, and waits while the view is
    /// off the screen. A touch ends a spin where it is, and a flip runs on to
    /// its end. None plays while the system asks for reduced motion.
    public var entrance = LusterEntrance.none {
        didSet { reduceMotionChanged() }
    }
    /// How long an entrance takes, seconds.
    public var entranceDuration = LusterView.entranceDuration {
        didSet { stage.entranceDuration = entranceDuration }
    }
    public var onStateChange: (@MainActor (LusterState) -> Void)?
    /// Shown over the view while a source is set and no badge is on screen:
    /// while the first is struck, and if it fails. It sits in the middle at
    /// the size it asks for, or covers the view if it asks for none, and fades
    /// as the badge arrives. A badge struck later takes the place of the one
    /// on screen without it. The view shows it and takes it away, so a spinner
    /// can be left turning.
    public var placeholderView: UIView? {
        didSet {
            guard placeholderView !== oldValue else { return }
            if let oldValue, oldValue.superview === placeholderBox {
                oldValue.removeFromSuperview()
                oldValue.translatesAutoresizingMaskIntoConstraints = placedTranslating
            }
            if let placeholderView { place(placeholderView) }
            updatePlaceholder(animated: false)
        }
    }

    /// Never while the placeholder is up: there is no badge to name, and
    /// VoiceOver reaches the placeholder only if the view is not an element
    /// itself.
    public override var isAccessibilityElement: Bool {
        get { super.isAccessibilityElement && !placeholderUp }
        set { super.isAccessibilityElement = newValue }
    }

    /// Holds the placeholder and is what comes and goes, so that the
    /// placeholder's own visibility stays its own: a spinner hides itself
    /// when it stops.
    private let placeholderBox = UIView()
    /// What the placeholder's `translatesAutoresizingMaskIntoConstraints` was
    /// before the view laid it out, to be given back with it.
    private var placedTranslating = true
    /// The view's own: two views never share one, as a lazy container may
    /// keep one view aside while it makes another for the same item.
    private let stage = LusterStage()
    /// Whether `LusterView` shows a placeholder of its own over the view.
    var placeholderOverlaid = false
    /// Told what `LusterView` shows of the stage, each time its state is set.
    var onReport: (@MainActor (LusterReport) -> Void)?
    private let arView = ARView(
        frame: .zero, cameraMode: .nonAR,
        automaticallyConfigureSession: false)
    private var updates: (any Cancellable)?
    /// Lets the pinch and the double tap run with the drag, and leaves a
    /// touch on the placeholder to it.
    private lazy var alongside = Alongside(within: self)
    private let follower = PinchFollower()
    private let turning = DragGestureRecognizer()
    private var loading: Task<Void, Never>?
    private var applying: Task<Void, Never>?

    public convenience init(source: LusterSource? = nil, appearance: LusterAppearance = .init()) {
        self.init(source: source, options: .init(), appearance: appearance)
    }

    /// With `options` from the start, for the first badge to be minted once.
    init(source: LusterSource?, options: LusterOptions, appearance: LusterAppearance) {
        self.source = source
        self.options = options
        self.badgeAppearance = appearance
        super.init(frame: .zero)

        // The badge is drawn over whatever is behind the view.
        backgroundColor = .clear
        arView.backgroundColor = .clear
        arView.environment.background = .color(.clear)
        // Nothing of AR's: no camera grain, motion blur or depth of field,
        // and no extended range, as LusterView keeps to the standard one.
        arView.renderOptions = [
            .disableCameraGrain, .disableMotionBlur, .disableDepthOfField,
            .disableHDR, .disableGroundingShadows,
            .disableAREnvironmentLighting, .disablePersonOcclusion,
            .disableFaceMesh,
        ]
        arView.frame = bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(arView)
        placeholderBox.frame = bounds
        placeholderBox.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        placeholderBox.isHidden = true
        addSubview(placeholderBox)

        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(stage.root)
        arView.scene.addAnchor(anchor)
        let stage = stage
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            MainActor.assumeIsolated {
                stage.onScreen = self?.isOnScreen ?? false
                stage.step(event.deltaTime)
            }
        }

        turning.addTarget(self, action: #selector(drag))
        turning.onTap = { [weak self] in
            guard let self, !self.placeholderUp else { return }
            self.stage.dragChanged(.zero)
            self.stage.dragEnded(velocity: .zero)
        }
        addGestureRecognizer(turning)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        pinch.delegate = alongside
        addGestureRecognizer(pinch)
        alongside.receives = { [weak self] _ in !(self?.placeholderUp ?? false) }
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(putBack))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = alongside
        addGestureRecognizer(doubleTap)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Badge")
        NotificationCenter.default.addObserver(
            self, selector: #selector(reduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        reduceMotionChanged()
        watchState()
        gray()
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        loading?.cancel()
        applying?.cancel()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        stage.size = bounds.size
    }

    /// A new source and options together, minted once.
    func set(source: LusterSource?, options: LusterOptions) {
        guard source != self.source || options != self.options else { return }
        // Neither's own observer mints: the source's would before the options
        // were in.
        settingBoth = true
        self.options = options
        self.source = source
        settingBoth = false
        reload()
        updatePlaceholder(animated: false)
    }
    private var settingBoth = false

    private func reload() {
        guard !settingBoth else { return }
        loading?.cancel()
        let (source, options, appearance) = (source, options, badgeAppearance.inColor)
        loading = Task { [stage] in
            await stage.load(source, options: options, appearance: appearance)
        }
    }

    private func reapply() {
        applying?.cancel()
        let appearance = badgeAppearance.inColor
        applying = Task { [stage] in await stage.apply(appearance) }
    }

    /// Draws the badge as grey as its appearance says. In colour nothing is
    /// put between RealityKit and the screen.
    private func gray() {
        let amount = badgeAppearance.shownGrayscale
        guard amount > 0, let filter = GrayscaleFilter.shared else {
            arView.renderCallbacks.postProcess = nil
            return
        }
        // Called on RealityKit's own thread.
        arView.renderCallbacks.postProcess = { @Sendable context in
            filter.draw(
                context.sourceColorTexture, into: context.targetColorTexture, amount: amount,
                with: context.commandBuffer)
        }
    }

    /// Reports each state the stage takes, as `LusterView` does.
    private func watchState() {
        withObservationTracking {
            _ = stage.change
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.onStateChange?(self.stage.state)
                self.onReport?(self.report)
                // A badge comes and goes only with a new state.
                self.updatePlaceholder(animated: true)
                self.watchState()
            }
        }
    }

    /// What `LusterView` shows of the stage now.
    var report: LusterReport {
        LusterReport(
            state: stage.state, change: stage.change, showing: stage.showing,
            placeholder: stage.placeholderState(for: source, options: options))
    }

    // MARK: The placeholder

    /// In the middle, no larger than the view; as large as it can be if it
    /// has no size of its own.
    private func place(_ placeholder: UIView) {
        let box = placeholderBox
        placedTranslating = placeholder.translatesAutoresizingMaskIntoConstraints
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(placeholder)
        let fill = [
            placeholder.widthAnchor.constraint(equalTo: box.widthAnchor),
            placeholder.heightAnchor.constraint(equalTo: box.heightAnchor),
        ]
        // Under the hugging of a view with a size of its own.
        for each in fill { each.priority = .fittingSizeLevel }
        NSLayoutConstraint.activate(
            fill + [
                placeholder.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                placeholder.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                placeholder.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor),
                placeholder.heightAnchor.constraint(lessThanOrEqualTo: box.heightAnchor),
            ])
    }

    private var placeholderUp: Bool {
        (placeholderView != nil || placeholderOverlaid) && source != nil && !stage.showing
    }

    private func updatePlaceholder(animated: Bool) {
        let box = placeholderBox
        if placeholderUp, placeholderView != nil {
            box.layer.removeAllAnimations()
            box.alpha = 1
            box.isHidden = false
        } else if !box.isHidden {
            guard animated else {
                box.isHidden = true
                return
            }
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseOut) {
                box.alpha = 0
            } completion: { [weak self] _ in
                // Unless it was wanted back meanwhile.
                guard let self, !self.placeholderUp else { return }
                box.isHidden = true
                box.alpha = 1
            }
        }
    }

    // MARK: Turning it

    /// While the placeholder is up there is no badge to turn, and a touch is
    /// left to the placeholder, so that a button in it can be pressed.
    public override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        switch gesture {
        case is DragGestureRecognizer: !placeholderUp
        case is UIPinchGestureRecognizer: zoomEnabled && !placeholderUp
        default: super.gestureRecognizerShouldBegin(gesture)
        }
    }

    @objc private func drag(_ gesture: DragGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            stage.dragChanged(gesture.translation)
        case .ended, .cancelled, .failed:
            stage.dragEnded(velocity: gesture.velocity)
        default:
            break
        }
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        follower.follow(gesture, at: gesture.location(in: self), stage: stage)
    }

    @objc private func putBack() {
        stage.putBack()
    }

    /// Whether any of the view is within its window's bounds.
    private var isOnScreen: Bool {
        guard let window else { return false }
        // Within the window, and within each view round it that clips, as a
        // scroll view does: one scrolled out of a carousel is not seen.
        var visible = convert(bounds, to: window).intersection(window.bounds)
        var next = superview
        while let each = next, each !== window, !visible.isNull {
            if each.clipsToBounds {
                visible = visible.intersection(each.convert(each.bounds, to: window))
            }
            next = each.superview
        }
        return !visible.isNull && !visible.isEmpty
    }

    @objc private func reduceMotionChanged() {
        stage.momentumEnabled = momentumEnabled && !UIAccessibility.isReduceMotionEnabled
        stage.autoRotationEnabled = autoRotationEnabled && !UIAccessibility.isReduceMotionEnabled
        stage.reducesMotion = UIAccessibility.isReduceMotionEnabled
        stage.entrance = entrance
    }
}

/// What `LusterView` shows of a `LusterUIView`'s stage: its state, for
/// `onStateChange`, and whether a badge is on screen, for the placeholder.
struct LusterReport {
    var state = LusterState.idle
    /// Moves on with each state set, as the stage's does.
    var change = 0
    var showing = false
    /// What the placeholder is given.
    var placeholder = LusterState.minting
}

/// SwiftUI's `DragGesture(minimumDistance: 0)` in UIKit: it begins as the
/// finger lands, so a touch stops a turning badge before it moves, and it
/// reports the translation from there, in points. Its velocity at release is
/// the last tenth of a second's, as Android's and Flutter's are: a finger held
/// still before lifting leaves none, where SwiftUI's keeps the last movement's.
///
/// Within a scroll view that can scroll, it waits instead until the finger
/// has moved `slop` and leaves a drag the way the scroll view scrolls to it,
/// so that the page still scrolls under a finger on the badge; the scroll
/// view waits for it to decide. There a tap stops a turning badge, through
/// `onTap`, and a finger that scrolls the page leaves it turning.
///
/// Where two fingers pinch the badge, it begins there as the second lands, if
/// it has not yet decided: a scroll view would otherwise take a pinch whose
/// fingers do not spread evenly. Begun so, it holds the badge still for the
/// pinch and turns nothing. Where one finger does not turn the badge, it
/// begins only so, and leaves any drag of one to others.
private final class DragGestureRecognizer: UIGestureRecognizer {
    private(set) var translation = CGSize.zero
    private(set) var velocity = CGSize.zero
    private var start = CGPoint.zero
    /// Recent positions, for the velocity at release.
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    /// How far back the velocity looks.
    private static let window: TimeInterval = 0.1
    /// How far a finger moves within a scroll view before the drag is the
    /// badge's or the scroll view's, points.
    private static let slop: CGFloat = 10
    /// The scroll views round the view that can scroll, while the drag is
    /// deciding; empty once it has.
    private var scrollers: [UIScrollView] = []
    /// The finger the drag follows: the first down. Any other is the pinch's.
    private var tracked: UITouch?
    /// Told of a tap on the badge within a scroll view, which is no drag but
    /// is a touch: it stops the badge as a drag would.
    var onTap: (() -> Void)?
    /// Whether one finger turns the badge.
    var oneFinger = true
    /// Whether two fingers pinch it.
    var twoFingers = true
    /// Begun by a second finger, for a pinch: it reports no movement.
    private var holding = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, tracked == nil, let touch = touches.first else {
            for touch in touches where touch !== tracked { ignore(touch, for: event) }
            if state == .possible, twoFingers { hold() }
            return
        }
        for other in touches where other !== touch { ignore(other, for: event) }
        tracked = touch
        start = touch.location(in: view)
        translation = .zero
        velocity = .zero
        samples = [(touch.timestamp, start)]
        if twoFingers, touches.count > 1 {
            hold()
            return
        }
        guard oneFinger else { return }
        scrollers = enclosingScrollers()
        if scrollers.isEmpty { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        record(touch)
        guard state == .possible else {
            state = .changed
            return
        }
        guard max(abs(translation.width), abs(translation.height)) >= Self.slop else { return }
        guard oneFinger else {
            state = .failed
            return
        }
        let vertical = abs(translation.height) > abs(translation.width)
        let scrolls = scrollers.contains {
            vertical ? $0.scrollsVertically : $0.scrollsHorizontally
        }
        scrollers = []
        state = scrolls ? .failed : .began
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        // A tap within a scroll view is not a drag, but it stops the badge.
        guard state != .possible else {
            if oneFinger { onTap?() }
            state = .failed
            return
        }
        record(touch)
        // A finger held still before lifting leaves no velocity.
        let recent = samples.filter { touch.timestamp - $0.time <= Self.window }
        if let first = recent.first, let last = recent.last, last.time > first.time {
            let dt = last.time - first.time
            velocity = CGSize(
                width: (last.point.x - first.point.x) / dt,
                height: (last.point.y - first.point.y) / dt)
        } else {
            velocity = .zero
        }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        velocity = .zero
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        scrollers = []
        tracked = nil
        holding = false
    }

    private func hold() {
        holding = true
        translation = .zero
        samples = []
        state = .began
    }

    /// A scroll view round the view waits for the drag to decide.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        guard let scroller = other.view as? UIScrollView, other === scroller.panGestureRecognizer,
            let view
        else { return super.shouldBeRequiredToFail(by: other) }
        return view.isDescendant(of: scroller)
    }

    private func enclosingScrollers() -> [UIScrollView] {
        var found: [UIScrollView] = []
        var next = view?.superview
        while let each = next {
            if let scroller = each as? UIScrollView, scroller.isScrollEnabled,
                scroller.scrollsVertically || scroller.scrollsHorizontally
            {
                found.append(scroller)
            }
            next = each.superview
        }
        return found
    }

    private func record(_ touch: UITouch) {
        guard !holding else { return }
        let point = touch.location(in: view)
        translation = CGSize(width: point.x - start.x, height: point.y - start.y)
        samples.append((touch.timestamp, point))
        samples.removeAll { touch.timestamp - $0.time > Self.window }
    }
}

extension UIScrollView {
    /// Whether a vertical drag scrolls it.
    fileprivate var scrollsVertically: Bool {
        alwaysBounceVertical
            || contentSize.height + adjustedContentInset.top + adjustedContentInset.bottom
                > bounds.height + 0.5
    }

    /// Whether a horizontal drag scrolls it.
    fileprivate var scrollsHorizontally: Bool {
        alwaysBounceHorizontal
            || contentSize.width + adjustedContentInset.left + adjustedContentInset.right
                > bounds.width + 0.5
    }
}
#endif
