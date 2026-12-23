import XCTest

@MainActor
final class RoomtoneShiftFlow: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator) || !DEBUG
        throw XCTSkip("Live shift tests require an isolated debug simulator suite.")
        #else
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if app.buttons["Skip guide"].waitForExistence(timeout: 10) {
            app.buttons["Skip guide"].tap()
        }
        tap("desk.live")
        #endif
    }

    func testOpeningToNextNightWithCheckpointRestore() {
        expect("live.fund", "$200")
        capture("StoreShift01-Briefing")
        tap("live.start")
        expect("live.clock", "22:00")
        expect("live.inside", "0")
        capture("StoreShift02-Doors")
        tap("live.step")
        expect("live.clock", "22:15")
        expect("live.inside", "11")
        XCTAssertTrue(app.staticTexts["Rain at the door"].exists)
        capture("StoreShift03-Decision")
        tap("live.option.0")
        expect("live.clock", "22:30")
        expect("live.inside", "24")
        expect("live.reserve", "$155")

        app.terminate()
        app.launch()
        tap("desk.live")
        expect("live.clock", "22:30")
        expect("live.reserve", "$155")
        tap("live.jump")
        expect("live.clock", "23:15")
        for hour in 1...5 {
            tap("live.option.1")
            if hour == 2 {
                expect("live.clock", "00:30")
                expect("live.queue", "9")
                expect("live.inside", "107")
                capture("StoreShift04-Midnight")
            }
            tap("live.jump")
        }

        expect("live.clock", "04:00")
        expect("live.net", "$4666")
        expect("live.satisfaction", "89%")
        expect("live.nextBudget", "$357")
        capture("StoreShift05-Report")
        tap("live.next")
        expect("live.fund", "$357")
        tap("live.start")
        expect("live.clock", "22:00")
        expect("live.reserve", "$357")
        tap("live.history")
        XCTAssertTrue(app.navigationBars["Shift history"].waitForExistence(timeout: 5))
        let report = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Afterhours Assembly")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(report.label.contains("89%"))
        capture("StoreShift06-History")
        tap("Done")
        expect("live.reserve", "$357")
    }

    func testAutomaticStopUndoAndDiscard() {
        tap("live.start")
        tap("live.play")
        XCTAssertTrue(app.buttons["live.option.0"].waitForExistence(timeout: 8))
        expect("live.clock", "22:15")
        tap("live.option.0")
        expect("live.reserve", "$155")
        tap("live.menu")
        let undo = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "live.undo", "Undo last decision")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        expect("live.clock", "22:15")
        expect("live.reserve", "$200")
        tap("live.option.1")
        expect("live.reserve", "$200")
        tap("live.menu")
        tap("Discard shift")
        XCTAssertTrue(app.alerts.buttons["Discard shift"].waitForExistence(timeout: 4))
        app.alerts.buttons["Discard shift"].tap()
        expect("live.fund", "$200")
        XCTAssertFalse(app.buttons["live.history"].exists)
    }

    private func tap(_ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.exists || button.waitForExistence(timeout: 15), "Missing button \(id)")
        button.tap()
    }

    private func expect(_ id: String, _ value: String) {
        let field = app.staticTexts[id]
        XCTAssertTrue(field.exists || field.waitForExistence(timeout: 5), "Missing reading \(id)")
        XCTAssertEqual(field.label, value, id)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
