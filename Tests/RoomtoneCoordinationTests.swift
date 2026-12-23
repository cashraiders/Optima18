import XCTest
@testable import nightclubmanager

@MainActor
final class RoomtoneCoordinationTests: XCTestCase {
    private func isolatedVenue() throws -> RoomtoneVenueContainer {
        let suite = "Roomtone.Coordination." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return RoomtoneVenueContainer(defaults: defaults)
    }

    func testEveryEditorHasUniqueIdentityAndReportsKeepTheirTake() throws {
        let venue = try isolatedVenue()
        let router = venue.router
        var routes = Set<String>()
        for section in RoomDepartment.allCases {
            router.edit(section)
            guard case .editor(let routed) = router.presentation else { return XCTFail("Missing department route") }
            XCTAssertEqual(routed, section)
            XCTAssertTrue(routes.insert(try XCTUnwrap(router.presentation?.id)).inserted)
        }
        let take = venue.studio.runRehearsal()
        router.showRun(take)
        guard case .report(let report) = router.presentation else { return XCTFail("Missing report") }
        XCTAssertEqual(take, report)
        XCTAssertEqual(router.presentation?.id, take.id.uuidString)
        router.presentation = .lab
        XCTAssertEqual(router.presentation?.id, "lab")
        router.tab = .reports
        router.returnToDesk()
        XCTAssertEqual(router.tab, .desk)
        XCTAssertNil(router.presentation)
    }

    func testResetInvalidatesBothStoresAndReturnsToFirstUse() throws {
        let venue = try isolatedVenue()
        let defaults = venue.defaults
        defaults.set(true, forKey: RoomtoneCoordinator.guideKey)
        defaults.set("Keep me", forKey: "outside.the.desk")
        let card = try XCTUnwrap(venue.library.deck.cards.first)
        let step = try XCTUnwrap(card.cues.first)
        venue.library.togglePin(card)
        venue.library.toggleCue(step, in: card)
        venue.studio.editPlan { $0.title = "West entrance" }
        venue.router.showRun(venue.studio.runRehearsal())
        venue.router.tab = .settings
        venue.resetVenue()
        let reopened = RoomtoneVenueContainer(defaults: defaults)
        for instance in [venue, reopened] {
            XCTAssertFalse(instance.library.isPinned(card))
            XCTAssertEqual(instance.library.checkedCount(in: card), 0)
            XCTAssertEqual(instance.studio.totalRunCount, 0)
            XCTAssertFalse(instance.studio.canUndo)
            XCTAssertFalse(instance.studio.canRedo)
            XCTAssertEqual(instance.studio.plan.title, RoomtonePlan().title)
            XCTAssertEqual(instance.router.tab, .desk)
            XCTAssertNil(instance.router.presentation)
        }
        XCTAssertEqual(defaults.string(forKey: "outside.the.desk"), "Keep me")
        XCTAssertFalse(defaults.bool(forKey: RoomtoneCoordinator.guideKey))
    }

    func testFilePreviewAndImportUseIdenticalSnapshot() async throws {
        let venue = try isolatedVenue()
        let exchange = RoomtoneExchangeModel()
        venue.studio.editPlan { $0.title = "Midnight matinee" }
        exchange.prepareExport(from: venue.studio)
        let bytes = try XCTUnwrap(exchange.exportFile?.contents)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        venue.studio.editPlan { $0.title = "Other setup" }
        exchange.incomingURL = url
        await exchange.readSelection()
        let preview = try XCTUnwrap(exchange.reviewing)
        XCTAssertEqual(preview.preview.title, "Midnight matinee")
        XCTAssertEqual(venue.studio.plan.title, "Other setup")
        try Data().write(to: url)
        exchange.commit(preview, to: venue.studio)
        XCTAssertEqual(venue.studio.plan.title, "Midnight matinee")
        venue.studio.undoLastEdit()
        XCTAssertEqual(venue.studio.plan.title, "Other setup")
        XCTAssertNil(exchange.reviewing)
    }

    func testOversizedFileIsRejectedBeforePresentation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 1, count: RoomtonePlanTransfer.byteLimit * 2).write(to: url)
        let model = RoomtoneExchangeModel()
        model.incomingURL = url
        await model.readSelection()
        XCTAssertNil(model.reviewing)
        XCTAssertNil(model.incomingURL)
        XCTAssertNotNil(model.message)
    }

    func testComparisonObservesRemovalAndExcludesTheCurrentTake() throws {
        let venue = try isolatedVenue()
        let studio = venue.studio
        let live = venue.benchmarks
        let first = studio.runRehearsal()
        XCTAssertNil(live.pair)
        studio.editPlan { $0.expectedGuests = 1100; $0.doorCrew = 1 }
        let crowded = studio.runRehearsal()
        let last = studio.runRehearsal()
        XCTAssertEqual(live.pair?.reference.id, crowded.id)
        live.strategy = .quickest
        XCTAssertEqual(live.pair?.reference.id, first.id)
        live.strategy = .happiest
        XCTAssertEqual(live.pair?.reference.id, first.id)
        live.strategy = .mostServed
        XCTAssertEqual(live.pair?.latest.id, last.id)
        XCTAssertNotEqual(live.pair?.reference.id, last.id)
        studio.removeRun(crowded.id)
        XCTAssertEqual(live.pair?.reference.id, first.id)
        studio.removeRun(first.id)
        XCTAssertNil(live.pair)
    }

    func testContainerAndRoutesReleaseTogether() throws {
        var venue: RoomtoneVenueContainer? = try isolatedVenue()
        weak let comparisons = venue?.benchmarks
        weak let coordinator = venue?.router
        weak let studio = venue?.studio
        weak let library = venue?.library
        if let venue { venue.router.showRun(venue.studio.runRehearsal()) }
        venue = nil
        XCTAssertNil(comparisons)
        XCTAssertNil(coordinator)
        XCTAssertNil(studio)
        XCTAssertNil(library)
    }
}
