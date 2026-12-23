import XCTest

@MainActor
final class RoomtoneScrollPerformance: XCTestCase {
    func testLibraryScrollOnDevice() {
        let app = XCUIApplication(bundleIdentifier: "Valery.nightclubmanager")
        app.launchEnvironment["ROOMTONE_TEST_SUITE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if app.buttons["Skip guide"].waitForExistence(timeout: 12) {
            app.buttons["Skip guide"].tap()
        }
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        library.tap()
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        let settings = XCTMeasureOptions()
        settings.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: settings) {
            scroll.swipeUp(velocity: .fast)
            scroll.swipeDown(velocity: .fast)
        }
    }
}
