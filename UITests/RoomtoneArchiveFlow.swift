import XCTest

@MainActor
final class RoomtoneArchiveFlow: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if app.buttons["Skip guide"].waitForExistence(timeout: 12) {
            app.buttons["Skip guide"].tap()
        }
        XCTAssertTrue(app.buttons["desk.plan"].waitForExistence(timeout: 8))
    }

    func testCueRunThroughAndSourceValidation() throws {
        app.tabBars.buttons["Library"].tap()
        let shelf = app.buttons["library.source"]
        XCTAssertTrue(shelf.waitForExistence(timeout: 5))
        shelf.tap()
        let address = app.textFields["library.source.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        replace(address, with: "http://localhost")
        app.buttons["library.source.load"].tap()
        let validation = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Enter the HTTPS address")).firstMatch
        XCTAssertTrue(validation.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        let search = app.textFields["library.search"]
        search.tap()
        search.typeText("booth\n")
        let handover = app.buttons["library.card.booth-change"]
        XCTAssertTrue(handover.waitForExistence(timeout: 5))
        handover.tap()
        let cue = app.buttons["library.card.cue.0"]
        XCTAssertTrue(cue.waitForExistence(timeout: 5))
        let wasChecked = cue.value as? String == "Complete"
        if !wasChecked { cue.tap() }
        XCTAssertEqual(cue.value as? String, "Complete")
        app.buttons["Done"].tap()
        XCTAssertTrue(handover.waitForExistence(timeout: 5))
        handover.tap()
        XCTAssertTrue(cue.waitForExistence(timeout: 5))
        XCTAssertEqual(cue.value as? String, "Complete")
        XCTAssertTrue(app.buttons["Reset this run-through"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Store05-Cue"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        if !wasChecked { cue.tap() }
        app.buttons["Done"].tap()
    }

    func testTwoTakesRestoreCancelShareAndDelete() throws {
        let marker = UUID().uuidString.prefix(8)
        let first = "Floor A \(marker)"
        let second = "Floor B \(marker)"
        app.buttons["desk.plan"].tap()
        let nameField = app.textFields["Name this night"]
        let original = try XCTUnwrap(nameField.value as? String)
        replace(nameField, with: first)
        saveAndRun()
        app.buttons["Done"].tap()

        app.buttons["desk.plan"].tap()
        replace(nameField, with: second)
        nameField.typeText("\n")
        let attendance = app.sliders["Expected guests"]
        reveal(attendance)
        attendance.adjust(toNormalizedSliderPosition: 0.64)
        saveAndRun()
        app.buttons["Done"].tap()
        app.tabBars.buttons["Reports"].tap()

        let comparison = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Latest vs previous take")).firstMatch
        XCTAssertTrue(comparison.exists)
        let compare = app.buttons["reports.compare"]
        compare.tap()
        app.buttons["Highest mood"].tap()
        let mood = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Latest vs highest mood")).firstMatch
        XCTAssertTrue(mood.waitForExistence(timeout: 4))
        openTake(first)
        let share = app.buttons["Share shift brief"]
        XCTAssertTrue(share.waitForExistence(timeout: 4))
        share.tap()
        let brief = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", first, "Rehearsal brief")).firstMatch
        XCTAssertTrue(brief.waitForExistence(timeout: 8))
        let dismissRegion = app.otherElements["PopoverDismissRegion"]
        if dismissRegion.exists {
            dismissRegion.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85)).tap()
        } else if app.buttons["Close"].exists {
            app.buttons["Close"].tap()
        } else {
            app.swipeDown()
        }

        let restore = app.buttons["Restore this setup to the desk"]
        reveal(restore)
        restore.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        app.alerts.buttons["Restore setup"].tap()
        let deskPlan = app.buttons["desk.plan"]
        XCTAssertTrue(deskPlan.waitForExistence(timeout: 7))
        XCTAssertTrue(deskPlan.label.contains(first))

        // Only the title differs from the original setup after restoring the first take.
        deskPlan.tap()
        replace(nameField, with: original)
        app.buttons["department.save"].tap()
        app.tabBars.buttons["Reports"].tap()
        for title in [first, second] {
            openTake(title)
            let remove = app.buttons["Delete saved take"]
            reveal(remove)
            remove.tap()
            app.alerts.buttons["Cancel"].tap()
            XCTAssertTrue(remove.isHittable)
            remove.tap()
            app.alerts.buttons["Delete"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 6))
            XCTAssertFalse(takeButton(title).exists)
        }
    }

    private func replace(_ field: XCUIElement, with text: String) {
        let length = (field.value as? String)?.count ?? 0
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        if length > 0 {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length))
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    private func saveAndRun() {
        app.buttons["department.save"].tap()
        let run = app.buttons["desk.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 6))
        run.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 6))
    }

    private func takeButton(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func openTake(_ title: String) {
        let row = takeButton(title)
        reveal(row)
        row.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
    }

    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let scroll = app.scrollViews.firstMatch
        guard scroll.exists else { return }
        for _ in 0..<4 where !element.isHittable { scroll.swipeUp() }
        XCTAssertTrue(element.isHittable, "Control is available", file: file, line: line)
    }
}
