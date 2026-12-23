import XCTest

@MainActor
final class RoomtoneOperationsFlow: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")

    private func openBooks(firstLaunch: Bool = true) {
        app.launch()
        if firstLaunch {
            XCTAssertTrue(app.buttons["Skip guide"].waitForExistence(timeout: 18))
            app.buttons["Skip guide"].tap()
        }
        let work = app.tabBars.buttons["Workbench"]
        XCTAssertTrue(work.waitForExistence(timeout: 20))
        work.tap()
        tap("workbench.operations")
        XCTAssertTrue(app.buttons["ops.calendar"].waitForExistence(timeout: 15))
    }

    private func tap(_ id: String) {
        let button = app.buttons[id].firstMatch
        for _ in 0..<4 {
            if button.waitForExistence(timeout: 3), button.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable, "Could not reach \(id)")
        button.tap()
    }

    private func back() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
    }

    private func photo(_ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "StoreOps-" + name
        capture.lifetime = .keepAlways
        add(capture)
    }

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator) || !DEBUG
        throw XCTSkip("Operations scenarios require a private simulator workspace.")
        #else
        continueAfterFailure = false
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #endif
    }

    func testCalendarAndGuestCounterSurviveReopen() {
        openBooks()
        photo("Books")
        tap("ops.calendar")
        tap("season.schedule")
        XCTAssertTrue(app.buttons["season.save"].waitForExistence(timeout: 10))
        photo("NewNight")
        tap("season.save")
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Agenda · 1 night'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        tap("season.forecast")
        XCTAssertTrue(app.staticTexts["Minimum float"].waitForExistence(timeout: 10))
        photo("Cashflow")
        back()
        photo("Calendar")
        back()
        tap("ops.guests")
        tap("guests.useDesk")
        tap("guests.counter")
        tap("counter.admit")
        let total = app.staticTexts["counter.total"]
        XCTAssertEqual(total.label, "1 checked in")
        photo("Counter")
        app.terminate()
        openBooks(firstLaunch: false)
        tap("ops.guests")
        tap("guests.counter")
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        XCTAssertEqual(total.label, "1 checked in")
        back()
        tap("guests.outlook")
        let margin = app.staticTexts["guests.margin"]
        XCTAssertTrue(margin.waitForExistence(timeout: 15))
        photo("Forecast")
        XCTAssertEqual(margin.label, "Projected margin · $4816")
    }

    func testDecisionCardFollowsTheLiveCue() {
        openBooks()
        tap("ops.done")
        app.tabBars.buttons["Reports"].tap()
        tap("reports.decisions")
        XCTAssertTrue(app.staticTexts["replay.outcome"].waitForExistence(timeout: 10))
        photo("Decisions")
        tap("replay.optimize")
        tap("replay.compare")
        XCTAssertTrue(app.staticTexts["replay.best"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["replay.best"].label.contains("$4804"))
        photo("Search")
        back()
        tap("replay.inspect")
        XCTAssertTrue(app.staticTexts["replay.time"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["replay.time"].label, "22:15")
        photo("Replay")
        back()
        tap("replay.seeds")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Against free responses'")).firstMatch.waitForExistence(timeout: 12))
        photo("Seeds")
        back()
        tap("replay.save")
        tap("Done")
        app.tabBars.buttons["Desk"].tap()
        tap("desk.live")
        tap("live.start")
        tap("live.step")
        let card = app.descendants(matching: .any)["live.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("Use the lobby"), card.label)
        photo("Card")
    }

    func testRotaShowAndShelfProposal() {
        openBooks()
        tap("ops.crew")
        tap("crew.house")
        XCTAssertFalse(app.buttons["crew.house"].exists)
        photo("Team")
        back()
        tap("ops.undo")
        tap("ops.crew")
        XCTAssertTrue(app.buttons["crew.house"].waitForExistence(timeout: 10))
        back()
        tap("ops.redo")
        tap("ops.program")
        tap("program.arrange")
        XCTAssertTrue(app.buttons["program.apply"].waitForExistence(timeout: 10))
        photo("Arrange")
        tap("program.apply")
        XCTAssertTrue(app.buttons["program.run"].waitForExistence(timeout: 10))
        photo("Program")
        back()
        tap("ops.supply")
        tap("supply.delivery")
        photo("Order")
        tap("supply.receive")
        tap("Receive cases")
        tap("supply.propose")
        XCTAssertTrue(app.staticTexts["480 → 389"].waitForExistence(timeout: 10))
        photo("Proposal")
        tap("ops.apply")
        XCTAssertTrue(app.buttons["desk.undo"].waitForExistence(timeout: 15))
        app.buttons["desk.undo"].tap()
        XCTAssertTrue(app.buttons["desk.redo"].waitForExistence(timeout: 8))
    }
}

