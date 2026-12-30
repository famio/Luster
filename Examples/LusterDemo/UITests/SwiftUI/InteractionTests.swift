import XCTest

/// Drives the SwiftUI demo like a user: drag the badge, flick it, pick from
/// the menus, save a GLB. Screenshots are attached to the result bundle, and
/// written to $LUSTER_SHOTS as well when that is set and reachable.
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

        // A slow drag to the right and down: spin and tilt, no momentum.
        let start = badge.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let end = badge.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: 150, thenHoldForDuration: 0.3)
        sleep(1)
        shot(app, "2-dragged")

        // A fast flick: momentum keeps it turning after release.
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 2500, thenHoldForDuration: 0)
        usleep(150_000)
        shot(app, "3-flick-a")
        usleep(300_000)
        shot(app, "3-flick-b")
    }

    /// The demo opens on Namiura with a row for another SVG and the menus;
    /// picking from one shows on its row, and the badge is struck in it.
    func testPickingFromAMenuShowsOnItsRow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        XCTAssertTrue(app.otherElements["Badge"].firstMatch.waitForExistence(timeout: 20))

        let svg = app.buttons.matching(identifier: "Source").firstMatch
        XCTAssertTrue(svg.waitForExistence(timeout: 5), "no SVG button")
        XCTAssertTrue(svg.label.contains("Namiura"), "the SVG button shows \(svg.label)")
        var menus: [String] = []
        for menu in ["Metal lines", "Metal", "Lighting"] {
            let button = app.buttons.matching(identifier: menu).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(menu) menu")
            button.tap()
            sleep(1)
            if menu == "Metal" { shot(app, "menu") }
            let items = app.collectionViews.buttons.allElementsBoundByIndex.map(\.label)
            menus.append("\(menu): \(items.joined(separator: ", "))")
            if menu == "Metal" {
                app.collectionViews.buttons["Silver"].tap()
            } else {
                // Dismiss without choosing.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            }
            sleep(1)
        }
        print("menus:", menus)
        let metal = app.buttons.matching(identifier: "Metal").firstMatch
        XCTAssertTrue(metal.label.contains("Silver"), "the Metal row shows \(metal.label)")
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

    /// The GLB row offers to save the badge once it is ready, and swiping the
    /// save sheet away saves nothing.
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
        saveAndDismiss(app, glb: app.buttons.matching(identifier: "Export GLB").firstMatch)
    }

    /// A text typed in the Back text row's dialog is engraved on the back.
    func testATextIsEngravedOnTheBack() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-status"]
        app.launch()
        engraveTheBack(app, row: app.buttons.matching(identifier: "Back text").firstMatch)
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
