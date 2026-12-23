import XCTest

@MainActor
final class RoomtoneHallFlow: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func button(_ key: String) -> XCUIElement {
        let target = app.buttons[key].firstMatch
        XCTAssertTrue(target.exists || target.waitForExistence(timeout: 8), "Could not find " + key)
        return target
    }

    func testStagePreviewCancellationAndCommit() {
        continueAfterFailure = false
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        button("Skip guide").tap()
        let plan = button("desk.plan")
        XCTAssertTrue((plan.value as? String)?.contains("Amber glow") == true)
        let model = app.descendants(matching: .any)["hall.model"].firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 15))
        capture("StoreHall01-Desk")
        model.coordinate(withNormalizedOffset: .init(dx: 0.57, dy: 0.26)).tap()
        XCTAssertTrue(app.navigationBars["Club setup"].waitForExistence(timeout: 5))
        capture("StoreHall02-Hit")
        button("hall.reset").tap()
        button("hall.Stage").tap()
        button("hall.Lighting").tap()
        button("Prism canopy").tap()
        capture("StoreHall03-Preview")
        button("Cancel").tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 6))
        XCTAssertTrue((plan.value as? String)?.contains("Amber glow") == true)
        button("desk.club").tap()
        button("hall.Dance floor").tap()
        button("hall.Layout").tap()
        button("Lamp islands").tap()
        capture("StoreHall04-Islands")
        let start = model.coordinate(withNormalizedOffset: .init(dx: 0.74, dy: 0.47))
        let end = model.coordinate(withNormalizedOffset: .init(dx: 0.33, dy: 0.47))
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        capture("StoreHall05-Orbit")
        button("hall.save").tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 6))
        XCTAssertTrue((plan.value as? String)?.contains("Lamp islands") == true)
        button("desk.undo").tap()
        XCTAssertTrue((plan.value as? String)?.contains("Halo rings") == true)
        button("desk.redo").tap()
        capture("StoreHall06-Applied")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue((button("desk.plan").value as? String)?.contains("Lamp islands") == true)
    }
}
