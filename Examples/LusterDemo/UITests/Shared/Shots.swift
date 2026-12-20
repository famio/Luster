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
    /// Moves the Resting spin slider, sees its ↺ come on, taps it, and sees
    /// the slider back where the demo opens and the ↺ off again.
    @MainActor
    func moveAndReset(_ app: XCUIApplication) {
        let slider = app.sliders["Resting spin"]
        // A table makes a row only as it comes on screen: below the
        // lighting's rows, the slider may be further down than one screen.
        _ = slider.waitForExistence(timeout: 10)
        for _ in 0..<3 where !slider.exists {
            app.swipeUp()
            _ = slider.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(slider.exists, "no Resting spin slider")
        // Clear of the screen's bottom, where a drag on the slider can miss.
        app.swipeUp()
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
