import XCTest

@MainActor
final class NightToolsFlow: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator) || !DEBUG
        throw XCTSkip("Night tools use a private simulator workspace.")
        #else
        continueAfterFailure = false
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tap("Skip guide")
        #endif
    }

    private func tap(_ key: String) {
        let button = app.buttons[key].firstMatch
        for _ in 0..<6 {
            if button.waitForExistence(timeout: 1.5), button.isHittable { break }
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            bottom.press(forDuration: 0.1, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(button.isHittable, "Could not reach \(key)")
        button.tap()
    }

    private func back() {
        let button = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 6))
        button.tap()
    }

    private func enterShelf() {
        let workbench = app.tabBars.buttons["Workbench"]
        XCTAssertTrue(workbench.waitForExistence(timeout: 8))
        workbench.tap()
        tap("workbench.nights")
    }

    func testBooksReopenAndCanUndoLayout() {
        enterShelf()
        tap("nights.start")
        tap("night.Table service")
        tap("tables.layout.Mixed seating")
        XCTAssertTrue(app.buttons["tables.newParty"].waitForExistence(timeout: 6))
        back()
        tap("night.undo")
        tap("night.Table service")
        XCTAssertTrue(app.buttons["tables.layout.Mixed seating"].waitForExistence(timeout: 6))
        back()
        tap("night.redo")
        tap("night.Financial desk")
        XCTAssertTrue(app.buttons["finance.sale"].waitForExistence(timeout: 6))
        back()
        tap("night.Shift handover")
        XCTAssertTrue(app.buttons["handover.packs"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        enterShelf()
        tap("nights.file")
        tap("night.Table service")
        XCTAssertTrue(app.buttons["tables.newParty"].waitForExistence(timeout: 6))
    }

    func testReportsCanSaveAndCompare() {
        let reports = app.tabBars.buttons["Reports"]
        XCTAssertTrue(reports.waitForExistence(timeout: 8))
        reports.tap()
        tap("reports.insights")
        tap("insights.hourly")
        XCTAssertTrue(app.staticTexts["Break-even"].waitForExistence(timeout: 5))
        back()
        tap("insights.save")
        tap("insights.rank")
        XCTAssertTrue(app.navigationBars["Rank & compare"].waitForExistence(timeout: 6))
    }

    func testPlanSearchFindsAlternatives() {
        app.tabBars.buttons["Workbench"].tap()
        tap("workbench.search")
        tap("search.start")
        XCTAssertTrue(app.staticTexts["search.count"].waitForExistence(timeout: 12))
        tap("search.setup.-1")
        XCTAssertTrue(app.navigationBars["Current setup"].waitForExistence(timeout: 6))
    }
}
