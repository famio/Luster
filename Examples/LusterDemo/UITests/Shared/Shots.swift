import XCTest

extension XCTestCase {
    /// Attaches a screenshot of `app` to the result bundle as `name`, and
    /// writes it to $LUSTER_SHOTS as well when that is set and reachable: on a
    /// device the runner cannot reach the Mac's filesystem, so the still rides
    /// home in the result bundle.
    @MainActor
    func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["LUSTER_SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }
}

extension XCTestCase {
    /// Taps `glb` once the badge is ready, sees the save sheet come up, then
    /// swipes it away and sees that nothing was saved.
    @MainActor
    func saveAndDismiss(_ app: XCUIApplication, glb: XCUIElement) {
        XCTAssertTrue(glb.waitForExistence(timeout: 5), "no GLB row")
        wait(
            for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: glb)],
            timeout: 60)
        glb.tap()
        // The sheet is another process's and not in the app's tree, so the
        // demo's status line is what says it is up.
        let status = app.staticTexts.matching(identifier: "status").firstMatch
        wait(
            for: [
                expectation(
                    for: NSPredicate(format: "label == 'saving Namiura.glb…'"),
                    evaluatedWith: status)
            ], timeout: 10)
        sleep(2)
        shot(app, "glb")
        // Swipe the sheet away; one that is still loading can ignore it. The
        // note is up only for a moment, so it is looked for after each swipe.
        let note = app.descendants(matching: .any).matching(identifier: "note").firstMatch
        for _ in 0..<5 where !note.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(
                    forDuration: 0.1,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            _ = note.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(note.exists, "the save sheet did not go away")
        XCTAssertEqual(note.label, "Not saved")
        XCTAssertEqual(status.label, "not saved")
    }
}

extension XCTestCase {
    /// Turns the badge round with the Resting spin slider, engraves a date on
    /// its back in the dialog the row opens, and sees the row show it and the
    /// badge struck with it.
    @MainActor
    func engraveTheBack(_ app: XCUIApplication, row: XCUIElement) {
        let status = app.staticTexts.matching(identifier: "status").firstMatch
        let ready = NSPredicate(format: "label BEGINSWITH 'ready'")
        wait(for: [expectation(for: ready, evaluatedWith: status)], timeout: 60)
        let struck = status.label.prefix(12)

        let slider = app.sliders["Resting spin"]
        scroll(app, to: slider)
        // Clear of the screen's bottom, where a drag on the slider can miss.
        scrollRows(app)
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertGreaterThan(slider.normalizedSliderPosition, 0.9, "the badge is not turned")
        scroll(app, to: row)
        row.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no dialog for the back's text")
        field.typeText("2026.12.29")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5), "the dialog stays")

        // Another badge: its key, after "ready", is not the plain one's.
        let engraved = NSPredicate(
            format: "label BEGINSWITH 'ready' AND NOT label BEGINSWITH %@", String(struck))
        wait(for: [expectation(for: engraved, evaluatedWith: status)], timeout: 60)
        // On the row itself in SwiftUI, on what is within it in UIKit.
        let text = NSPredicate(format: "label CONTAINS '2026.12.29'")
        XCTAssertTrue(
            text.evaluate(with: row)
                || row.descendants(matching: .any).matching(text).firstMatch.exists,
            "the row does not show the text")
        sleep(2)
        shot(app, "back")
    }

    /// Scrolls the table down until `element` can be tapped.
    @MainActor
    fileprivate func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            scrollRows(app)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not on screen")
    }

    /// Scrolls the table by a row or two and no further: held at the end, so
    /// that it does not run on, and over the icons, clear of the sliders.
    @MainActor
    fileprivate func scrollRows(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.85))
            .press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.7)),
                withVelocity: .slow, thenHoldForDuration: 0.2)
    }
}

extension XCTestCase {
    /// Moves the Resting spin slider, sees its ↺ come on, taps it, and sees
    /// the slider back where the demo opens and the ↺ off again.
    @MainActor
    func moveAndReset(_ app: XCUIApplication) {
        let slider = app.sliders["Resting spin"]
        _ = slider.waitForExistence(timeout: 10)
        scroll(app, to: slider)
        // Clear of the screen's bottom, where a drag on the slider can miss.
        scrollRows(app)
        let reset = app.buttons["Reset Resting spin"]
        XCTAssertTrue(reset.exists, "no ↺ beside the slider")
        XCTAssertFalse(reset.isEnabled, "the ↺ is on before the slider moved")
        let opened = slider.normalizedSliderPosition
        slider.adjust(toNormalizedSliderPosition: 0.8)
        wait(
            for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: reset)],
            timeout: 5)
        reset.tap()
        wait(
            for: [
                expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: reset)
            ],
            timeout: 5)
        XCTAssertEqual(slider.normalizedSliderPosition, opened, accuracy: 0.01)
    }
}
