import XCTest

/// A clean, simulator-only suite makes the reset flow repeatable and isolated.
@MainActor
final class RoomtoneVenueFlow: XCTestCase {
    func testReplayAndFilePickers() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let skip = app.buttons["Skip guide"]
        func skipGuide() {
            XCTAssertTrue(skip.waitForExistence(timeout: 30))
            skip.tap()
            XCTAssertTrue(skip.waitForNonExistence(timeout: 20))
        }
        skipGuide()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let replay = app.buttons["Replay the guide"]
        XCTAssertTrue(replay.waitForExistence(timeout: 15))
        replay.tap()
        skipGuide()
        XCTAssertTrue(replay.waitForExistence(timeout: 15))
        for id in ["settings.export", "settings.import"] {
            let action = app.buttons[id]
            XCTAssertTrue(action.isHittable)
            action.tap()
            let cancel = app.buttons.matching(NSPredicate(
                format: "identifier == 'Cancel' OR label IN %@",
                ["Cancel", "Отменить", "Отмена"]
            )).firstMatch
            // The Files extension launches out of process on a cold simulator.
            XCTAssertTrue(cancel.waitForExistence(timeout: 90), "Expected a native Files sheet for " + id)
            let sheet = XCTAttachment(screenshot: app.screenshot())
            sheet.name = id == "settings.export" ? "Store28-Export" : "Store29-Import"
            sheet.lifetime = .keepAlways
            add(sheet)
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 15))
            XCTAssertTrue(action.waitForExistence(timeout: 10))
        }
    }

    func testGuideTemplateUndoRedoAndReset() throws {
        #if !targetEnvironment(simulator) || !DEBUG
        throw XCTSkip("Reset coverage requires an isolated debug simulator suite.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let next = app.buttons["guide.advance"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.tap()
        XCTAssertTrue(app.staticTexts["Read the rush."].waitForExistence(timeout: 4))
        next.tap()
        let sleeve = app.buttons["desk.plan"]
        XCTAssertTrue(sleeve.waitForExistence(timeout: 6))
        let openingTitle = sleeve.label
        app.tabBars.buttons["Library"].tap()
        app.buttons["library.templates"].tap()
        let first = app.buttons["library.template.listening"]
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        let templates = XCTAttachment(screenshot: app.screenshot())
        templates.name = "Store06-Templates"
        templates.lifetime = .keepAlways
        add(templates)
        first.tap()
        let apply = app.buttons["library.template.apply"]
        if !apply.isHittable { app.scrollViews.firstMatch.swipeUp() }
        apply.tap()
        app.alerts.buttons["Apply template"].tap()
        XCTAssertTrue(sleeve.waitForExistence(timeout: 6))
        XCTAssertTrue(sleeve.label.contains("Low Light Listening"))
        app.buttons["desk.undo"].tap()
        XCTAssertEqual(sleeve.label, openingTitle)
        app.buttons["desk.redo"].tap()
        XCTAssertTrue(sleeve.label.contains("Low Light Listening"))

        app.terminate()
        app.launch()
        XCTAssertTrue(sleeve.waitForExistence(timeout: 8))
        XCTAssertTrue(sleeve.label.contains("Low Light Listening"))
        app.tabBars.buttons["Settings"].tap()
        let reset = app.buttons["settings.reset"]
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        app.alerts.buttons["Cancel"].tap()
        reset.tap()
        app.alerts.buttons["Reset local data"].tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        app.buttons["Skip guide"].tap()
        XCTAssertTrue(sleeve.waitForExistence(timeout: 5))
        XCTAssertEqual(sleeve.label, openingTitle)
        XCTAssertFalse(app.buttons["desk.undo"].exists)
        #endif
    }
}
