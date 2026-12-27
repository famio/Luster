import Foundation
import Testing

@testable import LusterUI

/// Momentum has to feel the same on a 60 Hz screen and a 120 Hz one, so it
/// decays by the time passed rather than by the frame.
@MainActor
@Test func momentumFadesAtTheSameRateAtAnyRefreshRate() {
    func spin(frames: Int, per step: Double) -> Float {
        let stage = LusterStage()
        stage.dragChanged(CGSize(width: 40, height: 0))
        stage.dragEnded(velocity: CGSize(width: 900, height: 0))
        for _ in 0..<frames { stage.step(step) }
        return stage.pose.y
    }
    let sixty = spin(frames: 60, per: 1.0 / 60)
    let hundredAndTwenty = spin(frames: 120, per: 1.0 / 120)
    #expect(abs(sixty - hundredAndTwenty) < 0.001)
}

@MainActor
@Test func momentumStops() {
    let stage = LusterStage()
    stage.dragChanged(CGSize(width: 10, height: 0))
    stage.dragEnded(velocity: CGSize(width: 900, height: 0))
    for _ in 0..<600 { stage.step(1.0 / 60) }
    #expect(stage.velocity == 0)
}

@MainActor
@Test func aDragTipsTheBadgeNoFurtherThanTheLimit() {
    let stage = LusterStage()
    stage.dragChanged(CGSize(width: 0, height: 5000))
    #expect(stage.pose.x == LusterStage.tiltLimit)
    stage.dragChanged(CGSize(width: 0, height: -5000))
    #expect(stage.pose.x == -LusterStage.tiltLimit)
}

@MainActor
@Test func turningOffMomentumLeavesTheBadgeWhereItWasLet() {
    let stage = LusterStage()
    stage.momentumEnabled = false
    stage.dragChanged(CGSize(width: 30, height: 0))
    let rested = stage.pose
    stage.dragEnded(velocity: CGSize(width: 1200, height: 0))
    for _ in 0..<30 { stage.step(1.0 / 60) }
    #expect(stage.pose == rested)
}

/// With rotation off a drag neither turns the badge nor stops it turning on
/// its own.
@MainActor
@Test func turningOffRotationLeavesADragToOthers() async throws {
    let stage = LusterStage()
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    stage.rotationEnabled = false
    let start = stage.pose
    stage.dragChanged(CGSize(width: 40, height: 20))
    stage.dragEnded(velocity: CGSize(width: 900, height: 0))
    stage.step(1.0 / 60)
    #expect(stage.pose == start)

    stage.autoRotationEnabled = true
    stage.dragChanged(CGSize(width: 40, height: 20))
    stage.step(1.0 / 60)
    #expect(!stage.autoRotationHalted)
    #expect(stage.pose.x == start.x)
    #expect(stage.pose.y > start.y)
}

/// Turned off under a finger or in a flick, the badge stops where it is.
@MainActor
@Test func turningOffRotationStopsTheBadgeWhereItIs() {
    let stage = LusterStage()
    stage.dragChanged(CGSize(width: 40, height: 0))
    stage.rotationEnabled = false
    let held = stage.pose
    stage.dragChanged(CGSize(width: 80, height: 0))
    stage.dragEnded(velocity: CGSize(width: 900, height: 0))
    stage.step(1.0 / 60)
    #expect(stage.pose == held)

    stage.rotationEnabled = true
    stage.dragChanged(CGSize(width: 40, height: 0))
    stage.dragEnded(velocity: CGSize(width: 900, height: 0))
    stage.rotationEnabled = false
    let flicked = stage.pose
    stage.step(1.0 / 60)
    #expect(stage.pose == flicked)
}

/// Turned off with a finger left from a pinch, the next drag turns the badge
/// once it is on again.
@MainActor
@Test func turningOffRotationAfterAPinchLeavesTheNextDrag() async throws {
    let stage = LusterStage()
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    stage.dragChanged(.zero)
    stage.pinchBegan(at: .zero)
    stage.pinchEnded()
    stage.rotationEnabled = false
    stage.dragEnded(velocity: .zero)
    stage.rotationEnabled = true
    let start = stage.pose
    stage.dragChanged(CGSize(width: 40, height: 0))
    #expect(stage.pose.y > start.y)
}

/// A pinch still brings the badge closer with rotation off.
@MainActor
@Test func aPinchStillWorksWithRotationOff() async throws {
    let stage = LusterStage()
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    stage.rotationEnabled = false
    stage.pinchBegan(at: .zero)
    stage.pinchChanged(scale: 2, at: .zero)
    stage.pinchEnded()
    #expect(stage.look.zoom == 2)
}

@MainActor
@Test func aBadgeTurnsOnItsOwnOnlyWhenAskedTo() {
    let stage = LusterStage()
    let start = stage.pose
    for _ in 0..<60 { stage.step(1.0 / 60) }
    #expect(stage.pose == start)
    stage.autoRotationEnabled = true
    for _ in 0..<60 { stage.step(1.0 / 60) }
    #expect(abs(stage.pose.y - start.y - LusterView.autoRotationSpeed) < 0.001)
    #expect(stage.pose.x == start.x)
}

@MainActor
@Test func aBadgeTurnsOnItsOwnAtTheSpeedItIsGiven() {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.autoRotationSpeed = 2
    let start = stage.pose
    for _ in 0..<60 { stage.step(1.0 / 60) }
    #expect(abs(stage.pose.y - start.y - 2) < 0.001)
}

@MainActor
@Test func aSpeedBelowZeroTurnsTheBadgeTheOtherWayUntilAFlick() {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.autoRotationSpeed = -1
    let start = stage.pose.y
    for _ in 0..<60 { stage.step(1.0 / 60) }
    #expect(abs(stage.pose.y - start + 1) < 0.001)
    stage.dragChanged(CGSize(width: 10, height: 0))
    stage.dragEnded(velocity: CGSize(width: 900, height: 0))
    for _ in 0..<600 { stage.step(1.0 / 60) }
    stage.autoRotationEnabled = false
    stage.autoRotationEnabled = true
    let before = stage.pose.y
    stage.step(1.0 / 60)
    #expect(stage.pose.y > before)
}

@MainActor
@Test func aFingerOnTheBadgeStopsItTurningOnItsOwn() {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.dragChanged(.zero)
    let held = stage.pose
    for _ in 0..<30 { stage.step(1.0 / 60) }
    #expect(stage.pose == held)
}

/// A touch before a badge is on screen, on the placeholder, leaves the
/// badge to come turning.
@MainActor
@Test func aTouchBeforeTheBadgeLeavesItTurning() async throws {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.dragChanged(.zero)
    stage.dragEnded(velocity: .zero)
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    let start = stage.pose
    stage.step(1.0 / 60)
    #expect(stage.pose != start)
}

/// At a speed of nought it turns no way, and the scene is left alone.
@MainActor
@Test func aSpeedOfNoughtLeavesTheBadgeStill() {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.autoRotationSpeed = 0
    let start = stage.pose
    for _ in 0..<10 { stage.step(1.0 / 60) }
    #expect(stage.pose == start)
}

/// Whoever touched the badge wants to look at it: it stays where it was let
/// go until it is turned on again.
@MainActor
@Test func aTouchStopsTheBadgeTurningOnItsOwnUntilItIsTurnedOnAgain() async throws {
    let stage = LusterStage()
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    stage.autoRotationEnabled = true
    stage.dragChanged(.zero)
    stage.dragEnded(velocity: .zero)
    let letGo = stage.pose
    for _ in 0..<60 { stage.step(1.0 / 60) }
    #expect(stage.pose == letGo)
    stage.autoRotationEnabled = false
    stage.autoRotationEnabled = true
    stage.step(1.0 / 60)
    #expect(stage.pose != letGo)
}

/// A flick the other way turns it the other way once the flick has slowed.
@MainActor
@Test func aBadgeTurnsOnItsOwnTheWayItWasLastFlicked() {
    let stage = LusterStage()
    stage.autoRotationEnabled = true
    stage.dragChanged(CGSize(width: -10, height: 0))
    stage.dragEnded(velocity: CGSize(width: -900, height: 0))
    for _ in 0..<600 { stage.step(1.0 / 60) }
    #expect(stage.velocity == 0)
    // A touch stops it; turned on again, it turns the way it was flicked.
    stage.autoRotationEnabled = false
    stage.autoRotationEnabled = true
    let before = stage.pose.y
    stage.step(1.0 / 60)
    #expect(stage.pose.y < before)
}

@MainActor
@Test func aRestingPoseTurnsTheBadgeAndKeepsItsTiltWithinTheLimit() {
    let stage = LusterStage()
    stage.rest(at: SIMD2(0, 1))
    #expect(stage.pose == SIMD2(0, 1))
    stage.rest(at: SIMD2(10, 0))
    #expect(stage.pose == SIMD2(LusterStage.tiltLimit, 0))
}

/// The same pose again, as a view coming back on screen asks for, leaves
/// the badge where it was turned to.
@MainActor
@Test func theSameRestingPoseAgainLeavesTheBadgeWhereItIs() {
    let stage = LusterStage()
    stage.rest(at: SIMD2(0.2, 0.3))
    stage.dragChanged(CGSize(width: 50, height: 0))
    stage.dragEnded(velocity: .zero)
    let turned = stage.pose
    stage.rest(at: SIMD2(0.2, 0.3))
    #expect(stage.pose == turned)
}

/// A new badge comes on turned by the entrance, and ends at its pose.
@MainActor
@Test func aNewBadgeComesOnByItsEntranceAndEndsAtItsPose() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .spinRight
    await stage.load(.data(data), options: .init(), appearance: .init())
    #expect(stage.entering != nil)
    #expect(stage.scene?.pose != stage.pose)
    for _ in 0..<70 { stage.step(1.0 / 60) }
    #expect(stage.entering == nil)
    #expect(stage.scene?.pose == stage.pose)
}

/// A frame too slow to be at pace moves an entrance on by one frame at 60 Hz
/// only, so that it is not played out unseen; frames at pace keep its time.
@MainActor
@Test func aSlowFrameMovesAnEntranceOnByOneFrame() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .flipUp
    await stage.load(.data(data), options: .init(), appearance: .init())
    for _ in 0..<7 { stage.step(0.117) }
    #expect(abs(stage.entering!.elapsed - 7.0 / 60) < 1e-9)
    stage.step(1.0 / 30)
    #expect(abs(stage.entering!.elapsed - 9.0 / 60) < 1e-9)
}

/// A touch ends the entrance where it has the badge, rather than jumping.
@MainActor
@Test func aTouchEndsTheEntranceWhereItIs() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .spinRight
    await stage.load(.data(data), options: .init(), appearance: .init())
    for _ in 0..<10 { stage.step(1.0 / 60) }
    let shown = stage.shownPose
    stage.dragChanged(.zero)
    #expect(stage.entering == nil)
    #expect(stage.pose == shown)
}

/// An entrance waits while the view is off the screen, and plays once it is
/// on.
@MainActor
@Test func anEntranceWaitsOffTheScreen() async throws {
    let stage = LusterStage()
    stage.entrance = .spinLeft
    stage.onScreen = false
    await stage.load(.data(try sampleBadge()), options: .init(), appearance: .init())
    for _ in 0..<30 { stage.step(1.0 / 60) }
    #expect(stage.entering?.elapsed == 0)
    stage.onScreen = true
    stage.step(1.0 / 60)
    #expect(stage.entering?.elapsed == 1.0 / 60)
}

/// A flip, which no tilt and spin can hold, runs on to its end under a
/// touch.
@MainActor
@Test func aFlipRunsOnUnderATouch() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .flipDown
    await stage.load(.data(data), options: .init(), appearance: .init())
    for _ in 0..<10 { stage.step(1.0 / 60) }
    let pose = stage.pose
    let flip = stage.shownFlip
    stage.dragChanged(.zero)
    #expect(stage.pose == pose)
    #expect(stage.shownFlip == flip)
    for _ in 0..<70 { stage.step(1.0 / 60) }
    #expect(stage.entering == nil)
}

/// No entrance plays while the system asks for reduced motion; asked for
/// midway, the one under way ends; and when it no longer asks, none plays
/// again on the badge on screen.
@MainActor
@Test func reducedMotionPlaysNoEntrance() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .flipUp
    stage.reducesMotion = true
    await stage.load(.data(data), options: .init(), appearance: .init())
    #expect(stage.entering == nil)
    stage.reducesMotion = false
    #expect(stage.entering == nil)

    let midway = LusterStage()
    midway.entrance = .spinLeft
    await midway.load(.data(data), options: .init(), appearance: .init())
    midway.step(1.0 / 60)
    midway.reducesMotion = true
    #expect(midway.entering == nil)
    #expect(midway.scene?.pose == midway.pose)
}

/// A flip is shown as a turn after the pose, about the badge's own axis, and
/// ends with the pose as it was.
@MainActor
@Test func aFlipTurnsTheBadgeOverAfterItsPose() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    stage.entrance = .flipDown
    stage.rest(at: SIMD2(0.12, 1.3))
    await stage.load(.data(data), options: .init(), appearance: .init())
    #expect(stage.scene?.flip != 0)
    #expect(stage.scene?.pose == stage.pose)
    for _ in 0..<70 { stage.step(1.0 / 60) }
    #expect(stage.scene?.flip == 0)
    #expect(stage.scene?.pose == SIMD2(0.12, 1.3))
}

/// An appearance chosen while a badge is being struck is the one it arrives in,
/// not the one the strike started with.
@MainActor
@Test func anAppearanceChosenWhileMintingIsTheOneTheBadgeArrivesIn() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    let shown = LusterAppearance(lighting: .showcase)
    let shape = LusterAppearance(lighting: .off)
    let load = Task { await stage.load(.data(data), options: .init(), appearance: shown) }
    // What `.task(id: appearance)` does when the lighting changes mid-mint.
    while true {
        if case .minting = stage.state { break }
        await Task.yield()
    }
    await stage.apply(shape)
    await load.value
    #expect(stage.scene?.appearance == shape)
}

/// Two badges struck in turn from the same document with different options are
/// two changes, even if nothing but the options tells them apart and the view
/// only looks once both have happened.
@MainActor
@Test func aNewBadgeFromTheSameDocumentIsAChange() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    await stage.load(.data(data), options: .init(metalLines: false), appearance: .init())
    let first = (change: stage.change, key: stage.state.badge?.designKey)
    await stage.load(.data(data), options: .init(metalLines: true), appearance: .init())
    #expect(stage.change != first.change)
    #expect(stage.state.badge?.designKey != first.key)
}

/// Loading the badge already on stage, as a view coming back on screen does,
/// keeps its scene, and is still a change: the view hears it is ready.
@MainActor
@Test func theBadgeOnStageIsKeptWhenItIsLoadedAgain() async throws {
    let data = try sampleBadge()
    let stage = LusterStage()
    await stage.load(.data(data), options: .init(), appearance: .init())
    let first = (scene: try #require(stage.scene), change: stage.change)
    await stage.load(.data(data), options: .init(), appearance: .init(metal: .silver))
    #expect(stage.scene === first.scene)
    #expect(stage.scene?.appearance == .init(metal: .silver))
    #expect(stage.change != first.change)
    #expect(stage.state.badge?.designKey == first.scene.badge.designKey)
}

/// The placeholder is up while a source has no badge on screen, and is told
/// of a failure only for the source that failed: a new source after a
/// failure is still being struck, though its load has not begun.
@MainActor
@Test func thePlaceholderIsToldOfTheFailureOfItsOwnSource() async throws {
    let broken = LusterSource.svg("<svg xmlns='http://www.w3.org/2000/svg'/>")
    let stage = LusterStage()
    #expect(!stage.showing)
    await stage.load(broken, options: .init(), appearance: .init())
    #expect(!stage.showing)
    guard case .failed = stage.placeholderState(for: broken, options: .init()) else {
        Issue.record("the failure was not passed on")
        return
    }

    let data = try sampleBadge()
    let next = LusterSource.data(data)
    guard case .minting = stage.placeholderState(for: next, options: .init()) else {
        Issue.record("a new source was told of the last one's failure")
        return
    }
    guard case .minting = stage.placeholderState(for: broken, options: .init(metalLines: true))
    else {
        Issue.record("new options were told of the last ones' failure")
        return
    }
    await stage.load(next, options: .init(), appearance: .init())
    #expect(stage.showing)
    await stage.load(nil, options: .init(), appearance: .init())
    #expect(!stage.showing)
}

/// The sample badge, marked with the test asking for it, so that no other
/// test's badge, kept or being struck, is taken for it.
private func sampleBadge(for test: String = #function) throws -> Data {
    let here = URL(fileURLWithPath: #filePath)
    var data = try Data(
        contentsOf: here.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/svg/sample-badge.svg"))
    data.append(contentsOf: Array("<!-- \(test) -->".utf8))
    return data
}
