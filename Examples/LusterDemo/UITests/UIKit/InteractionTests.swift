import XCTest

/// Drives the UIKit demo like a user: drag the badge, pick from the menus,
/// save a GLB. Screenshots are attached to the result bundle, and written to
/// $LUSTER_SHOTS as well when that is set and reachable.
@MainActor
final class InteractionTests: XCTestCase {
    func testDragTurnsTheBadge() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        let badge = app.otherElements["Badge"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 20))
        sleep(3)
        shot(app, "1-initial")
        let start = badge.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let end = badge.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: 150, thenHoldForDuration: 0.3)
        sleep(1)
        shot(app, "2-dragged")
    }

    /// Each menu's pop-up button shows what is set; picking from one shows
    /// there, and the badge is struck in it.
    func testPickingFromAMenuShowsOnItsButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        XCTAssertTrue(app.otherElements["Badge"].firstMatch.waitForExistence(timeout: 20))
        let metal = app.buttons.matching(identifier: "Metal").firstMatch
        XCTAssertTrue(metal.waitForExistence(timeout: 5), "no Metal menu")
        XCTAssertTrue(metal.label.contains("Gold"), "the Metal menu shows \(metal.label)")
        metal.tap()
        sleep(1)
        shot(app, "menu")
        app.collectionViews.buttons["Silver"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(metal.label.contains("Silver"), "the Metal menu shows \(metal.label)")
        let status = app.staticTexts.matching(identifier: "status").firstMatch
        wait(
            for: [
                expectation(
                    for: NSPredicate(format: "label BEGINSWITH 'ready'"), evaluatedWith: status)
            ],
            timeout: 60)
        sleep(2)
        shot(app, "silver")
    }

    /// A slider moved off where the demo opens offers ↺, which puts it back.
    func testASlidersResetPutsItBack() throws {
        let app = XCUIApplication()
        app.launch()
        moveAndReset(app)
    }

    func testTheGLBRowOffersToSaveTheBadge() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        XCTAssertTrue(app.otherElements["Badge"].firstMatch.waitForExistence(timeout: 20))
        saveAndDismiss(app, glb: app.cells.matching(identifier: "Export GLB").firstMatch)
    }

    /// A text typed in the Back text row's dialog is engraved on the back.
    func testATextIsEngravedOnTheBack() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        engraveTheBack(app, row: app.cells.matching(identifier: "Back text").firstMatch)
    }

    /// Without `-status` there is no status line, and an SVG that cannot be
    /// had says so where the badge would be.
    func testAFailureShowsInTheBadgesPlace() throws {
        let app = XCUIApplication()
        // Nothing listens on the discard port.
        app.launchArguments = ["-url", "http://127.0.0.1:9/missing.svg"]
        app.launch()
        let failure = app.descendants(matching: .any).matching(identifier: "failure").firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 30), "no failure shown")
        XCTAssertTrue(
            failure.label.contains("Couldn't make a badge"), "the failure says \(failure.label)")
        XCTAssertFalse(app.staticTexts["status"].exists, "the status line is shown")
        shot(app, "failure")
    }
}
