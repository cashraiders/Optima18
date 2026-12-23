import XCTest

@MainActor
final class RoomtoneFlow: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let advance = app.buttons["guide.advance"]
        if advance.waitForExistence(timeout: 10) {
            capture("Store06-GuidePlan")
            advance.tap()
            XCTAssertTrue(app.staticTexts["Read the rush."].waitForExistence(timeout: 4))
            capture("Store07-GuideReports")
            advance.tap()
        }
        XCTAssertTrue(app.buttons["desk.plan"].waitForExistence(timeout: 8))
    }

    func testPlanRehearsalAndOperations() throws {
        capture("Store01-Desk")
        tapButton("desk.run")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 6))
        app.buttons["Done"].tap()
        app.tabBars.buttons["Workbench"].tap()
        XCTAssertTrue(app.buttons["department.event"].waitForExistence(timeout: 5))
        capture("Store08-Workbench")
        openDepartment("event")
        XCTAssertTrue(app.textFields["Name this night"].exists)
        capture("Store09-NightBrief")
        tapButton("choice.Warehouse night")
        saveDepartment()

        openDepartment("floor")
        capture("Store10-FloorLayout")
        tapButton("choice.Light runway")
        tapButton("Lighting")
        tapButton("choice.Prism canopy")
        capture("Store11-Lighting")
        tapButton("Zones")
        tapButton("choice.Terrace")
        tapButton("floor.bay.1")
        capture("Store02-Floor")
        saveDepartment()

        openDepartment("music")
        capture("Store12-Music")
        tapButton("choice.Dub techno")
        tapButton("Resident DJ")
        tapButton("choice.Vela Arc")
        capture("Store13-ResidentDJ")
        tapButton("Guest artist")
        tapButton("choice.Sable North")
        capture("Store14-GuestArtist")
        saveDepartment()

        openDepartment("team")
        XCTAssertTrue(app.steppers.firstMatch.waitForExistence(timeout: 3))
        let first = app.steppers.firstMatch
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        capture("Store15-ShiftCrew")
        saveDepartment()

        openDepartment("bar")
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.24)
        tapButton("choice.Zero-proof bar")
        capture("Store16-BarService")
        saveDepartment()
        openDepartment("doors")
        tapButton("choice.Doors rush")
        capture("Store17-DoorPolicy")
        saveDepartment()

        app.tabBars.buttons["Desk"].tap()
        tapButton("desk.run")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 6))
        tapButton("Bar")
        capture("Store18-BarReport")
        tapButton("Floor")
        capture("Store19-FloorReport")
        tapButton("Queue")
        tapButton("trace.hour.1")
        XCTAssertTrue(app.buttons["trace.hour.1"].isSelected)
        capture("Store03-Report")
        app.buttons["Done"].tap()

        app.tabBars.buttons["Reports"].tap()
        XCTAssertTrue(app.buttons["reports.compare"].waitForExistence(timeout: 5))
        capture("Store20-RehearsalArchive")
        tapButton("reports.compare")
        tapButton("Highest mood")
        let comparison = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Latest vs highest mood")).firstMatch
        XCTAssertTrue(comparison.waitForExistence(timeout: 4))
        capture("Store21-Comparison")
        tapButton(containing: "What-if lab")
        tapButton("lab.crowd")
        tapButton("Walk-up lift")
        tapButton("lab.conditions")
        tapButton("Slow opening")
        tapButton("lab.adjustment")
        tapButton("Add a door host")
        capture("Store04-Lab")
        let lastTarget = app.staticTexts["All three targets"]
        XCTAssertTrue(lastTarget.waitForExistence(timeout: 4))
        reveal(lastTarget)
        capture("Store22-OperatingRange")
        tapButton("lab.apply")
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Library"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Walk the room")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        capture("Store23-Library")
        tapButton(containing: "Walk the room")
        tapButton(containing: "Cue 1.")
        let pin = app.buttons["Pin cue"]
        if pin.exists { pin.tap() }
        capture("Store05-Cue")
        app.buttons["Done"].tap()
        tapButton("Pinned")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Walk the room")).firstMatch.exists)
        capture("Store24-PinnedCues")
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["About Roomtone"].waitForExistence(timeout: 4))
        capture("Store25-Settings")
        tapButton("About Roomtone")
        XCTAssertTrue(app.staticTexts["Inside the model"].exists)
        capture("Store26-About")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapButton("Privacy summary")
        XCTAssertTrue(app.staticTexts["Your plan stays here."].exists)
        capture("Store27-PrivacySummary")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["Desk"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["desk.plan"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Workbench"].tap()
        let persisted = app.buttons["department.music"]
        reveal(persisted)
        XCTAssertTrue(persisted.label.contains("Vela Arc"))
    }

    private func openDepartment(_ key: String) {
        tapButton("department." + key)
        XCTAssertTrue(app.buttons["department.save"].waitForExistence(timeout: 5))
    }

    private func saveDepartment() {
        app.buttons["department.save"].tap()
        XCTAssertTrue(app.buttons["department.save"].waitForNonExistence(timeout: 5))
    }

    private func tapButton(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[name].firstMatch
        reveal(button)
        XCTAssertTrue(button.isHittable, "Missing button \(name)", file: file, line: line)
        if name.hasPrefix("choice.") {
            if button.value as? String == "Selected" { return }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(button.value as? String, "Selected", "Selection did not register for \(name)", file: file, line: line)
        } else {
            button.tap()
        }
    }

    private func tapButton(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        reveal(button)
        XCTAssertTrue(button.isHittable, "Missing button containing \(text)", file: file, line: line)
        button.tap()
    }

    private func reveal(_ element: XCUIElement) {
        let scroll = app.scrollViews.firstMatch
        let footer = app.buttons["department.save"]
        for attempt in 0..<12 {
            if element.exists {
                let frame = element.frame
                let hasFooter = footer.exists
                let top = hasFooter ? app.navigationBars.firstMatch.frame.maxY : app.frame.minY
                let bottom = hasFooter ? footer.frame.minY - 5 : app.frame.maxY
                if element.isHittable && frame.midY >= top && frame.midY < bottom { return }
                guard scroll.exists else { return }
                if frame.midY < top { scroll.swipeDown() } else { scroll.swipeUp() }
            } else {
                guard scroll.exists else { return }
                if attempt < 6 { scroll.swipeUp() } else { scroll.swipeDown() }
            }
        }
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
