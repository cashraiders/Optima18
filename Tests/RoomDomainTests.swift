import Combine
import Foundation
import XCTest
@testable import nightclubmanager

/// Compare the published summary with independent hourly conservation rules.
final class RoomtoneProjectionTests: XCTestCase {
    func testOpeningExampleAndMidnightRollover() {
        let reading = RoomtoneProjection.calculate(RoomtonePlan())
        XCTAssertEqual(reading.peakOccupancy, 143)
        XCTAssertEqual(reading.capacity, 245)
        XCTAssertEqual(reading.maxQueue, 4)
        XCTAssertEqual(reading.waitMinutes, 15)
        XCTAssertEqual(reading.satisfaction, 94)
        XCTAssertEqual(reading.barServes, 389)
        XCTAssertEqual(reading.hours.map(\.clock), ["22:00", "23:00", "00:00", "01:00", "02:00", "03:00"])
        XCTAssertEqual(reading.hours.map(\.id), Array(0...5))
        XCTAssertEqual(reading.notes.count, 3)
    }

    func testEveryArrivalCurveConservesIntegerAttendance() {
        for arrival in RoomtoneArrival.allCases {
            for duration in 3...10 {
                for guests in [40, 41, 211, 327, 1199, 1200] {
                    var plan = RoomtonePlan()
                    plan.durationHours = duration
                    plan.arrival = arrival
                    plan.expectedGuests = guests
                    let result = RoomtoneProjection.calculate(plan)
                    XCTAssertEqual(result.hours.count, duration)
                    XCTAssertEqual(result.hours.reduce(0) { $0 + $1.arrivals }, guests)
                    checkLedger(result)
                }
            }
        }
    }

    func testRoomCapacityAndContributionUseActualAdmissions() {
        var plan = RoomtonePlan()
        plan.expectedGuests = 1200
        plan.durationHours = 3
        plan.floor = .islands
        plan.zones = Set(RoomtoneZone.allCases)
        plan.artist = .relay
        plan.dj = .moss
        plan.lighting = .prism
        plan.doorCrew = 1
        plan.stock = 40
        let result = RoomtoneProjection.calculate(plan)
        XCTAssertEqual(result.capacity, 160 + 45 + 35 + 75 + 20)
        let admitted = result.hours.reduce(0) { $0 + $1.admitted }
        XCTAssertEqual(admitted, 72)
        let wages = 3 * (22 + 3 * 24 + 3 * 20)
        let venue = 130 + 110 + 85 + 180 + 120 + 95
        XCTAssertEqual(result.net, admitted * 12 + result.barServes * 7 - wages - venue - 780 - 200)
        XCTAssertTrue(result.notes[0].contains("1128 guests"))
        XCTAssertLessThanOrEqual(result.barServes, plan.stock)
    }

    func testQuietSmallRoomAndBackloggedBarBuildDifferentNotes() {
        var plan = RoomtonePlan()
        plan.expectedGuests = 40
        plan.zones = []
        let quiet = RoomtoneProjection.calculate(plan)
        XCTAssertEqual(quiet.waitMinutes, 0)
        XCTAssertTrue(quiet.notes[0].contains("admits all 40"))
        XCTAssertTrue(quiet.notes[2].contains("1 space."))
        plan.expectedGuests = 860
        plan.barCrew = 1
        plan.stock = 40
        let empty = RoomtoneProjection.calculate(plan)
        XCTAssertEqual(empty.barServes, 40)
        XCTAssertTrue(empty.notes[1].contains("uses all 40"))
        plan.stock = 3000
        let understaffed = RoomtoneProjection.calculate(plan)
        XCTAssertTrue(understaffed.notes[1].contains("orders remain"))
    }

    func testEveryLabEntryMatchesExplicitCompositionAtBothExtremes() {
        var large = RoomtonePlan()
        large.expectedGuests = 1200
        large.durationHours = 10
        large.doorCrew = 10
        large.barCrew = 12
        large.floorCrew = 12
        large.floor = .islands
        large.zones = []
        large.bar = .fullMenu
        large.arrival = .lateWave
        large.stock = 3000
        var checked = 0
        for plan in [RoomtonePlan(), large] {
            for crowd in RoomtoneDemand.allCases {
                for friction in RoomtoneFriction.allCases {
                    var conditions = RoomtoneConditions()
                    crowd.applyDemand(to: &conditions)
                    friction.applyFriction(to: &conditions)
                    for response in RoomtoneResponse.allCases {
                        let adjusted = response.adaptPlan(plan)
                        let actual = crowd.calculation(friction: friction, response: response)(plan)
                        let direct = RoomtoneProjection.calculate(adjusted, under: conditions)
                        XCTAssertEqual(actual, direct, "\(crowd.title), \(friction.title), \(response.title)")
                        XCTAssertLessThanOrEqual(actual.barServes, Int(Double(adjusted.stock) * conditions.availableStock))
                        checkLedger(actual)
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 1620)
    }

    func testOperatingRangeSeparatesStaffingEffectFromBackgroundDemand() async throws {
        let plan = RoomtonePlan()
        let fixed = await RoomtoneOperatingRange.evaluate(.init(plan: plan, response: .hold))
        let staffed = await RoomtoneOperatingRange.evaluate(.init(plan: plan, response: .doorHost))
        let baseline = try XCTUnwrap(fixed)
        let adjusted = try XCTUnwrap(staffed)
        XCTAssertEqual(baseline.trials, 90)
        XCTAssertEqual(baseline.baseline, baseline.revised)
        XCTAssertEqual(baseline.baseline, adjusted.baseline)
        XCTAssertGreaterThan(adjusted.revised.manageableWait, baseline.baseline.manageableWait)
        XCTAssertLessThanOrEqual(adjusted.revised.strongMood, 90)
        XCTAssertLessThanOrEqual(adjusted.revised.costCovered, 90)
    }

    func testJointTargetsAreMetWithinTheSameTrialForEveryResponse() async throws {
        var plan = RoomtonePlan()
        plan.expectedGuests = 246
        plan.doorCrew = 3
        plan.stock = 310
        plan.artist = .relay
        plan.zones = Set(RoomtoneZone.allCases)
        for response in RoomtoneResponse.allCases {
            let result = await RoomtoneOperatingRange.evaluate(.init(plan: plan, response: response))
            let summary = try XCTUnwrap(result)
            var matches = 0
            for crowd in RoomtoneDemand.allCases {
                for disruption in RoomtoneFriction.allCases {
                    let trial = crowd.calculation(friction: disruption, response: response)(plan)
                    if trial.waitMinutes <= 15 && trial.satisfaction >= 80 && trial.net >= 0 { matches += 1 }
                }
            }
            XCTAssertEqual(summary.revised.allTargets, matches, response.title)
            XCTAssertLessThanOrEqual(matches, summary.revised.costCovered)
            XCTAssertLessThanOrEqual(matches, summary.revised.strongMood)
            XCTAssertLessThanOrEqual(matches, summary.revised.manageableWait)
            if response.adaptPlan(plan) == plan { XCTAssertEqual(summary.revised, summary.baseline) }
        }
    }

    func testCancelledSweepReturnsNoPartialTotals() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await RoomtoneOperatingRange.evaluate(.init(plan: RoomtonePlan(), response: .doorHost))
        }
        let result = await task.value
        XCTAssertNil(result)
    }

    func testEveryProgramChoiceCanRoundTripItsStableIdentity() throws {
        try assertChoices(RoomtoneFloor.self)
        try assertChoices(RoomtoneLighting.self)
        try assertChoices(RoomtoneMusic.self)
        try assertChoices(RoomtoneDJ.self)
        try assertChoices(RoomtoneArtist.self)
        try assertChoices(RoomtoneTheme.self)
        try assertChoices(RoomtoneZone.self)
        try assertChoices(RoomtoneArrival.self)
        try assertChoices(RoomtoneBar.self)
        XCTAssertEqual(Set(RoomtoneDJ.allCases.map(\.specialty)), Set(RoomtoneMusic.allCases))
        for theme in RoomtoneTheme.allCases {
            XCTAssertTrue(theme.dwellHours > 0)
            XCTAssertTrue(theme.serviceFactor > 0)
            XCTAssertFalse(theme.accentMusic.isEmpty)
        }
        for artist in RoomtoneArtist.allCases {
            XCTAssertTrue(RoomtoneMusic.allCases.contains(where: artist.suits))
        }
    }

    private func assertChoices<Option: RoomtoneChoice>(_ type: Option.Type) throws {
        let values = Array(type.allCases)
        XCTAssertEqual(values.count, Set(values.map(\.id)).count)
        for option in values {
            XCTAssertFalse(option.title.isEmpty)
            XCTAssertFalse(option.detail.isEmpty)
            let data = try JSONEncoder().encode(option)
            XCTAssertEqual(try JSONDecoder().decode(type, from: data), option)
        }
    }

    private func checkLedger(_ forecast: RoomtoneForecast, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(forecast.hours.map(\.occupancy).max(), forecast.peakOccupancy, file: file, line: line)
        XCTAssertEqual(forecast.hours.map(\.queue).max(), forecast.maxQueue, file: file, line: line)
        XCTAssertEqual(forecast.hours.reduce(0) { $0 + $1.serves }, forecast.barServes, file: file, line: line)
        XCTAssertTrue((0...100).contains(forecast.satisfaction), file: file, line: line)
        var waiting = 0
        for hour in forecast.hours {
            waiting += hour.arrivals - hour.admitted
            XCTAssertTrue((0...hour.queue).contains(waiting), file: file, line: line)
            XCTAssertTrue((0...forecast.capacity).contains(hour.occupancy), file: file, line: line)
            XCTAssertTrue((0...100).contains(hour.satisfaction), file: file, line: line)
        }
    }
}

final class RoomtonePlanDocumentTests: XCTestCase {
    func testShiftJSONPreservesVenueDayAndEveryDepartment() throws {
        var plan = RoomtonePlan()
        plan.title = "Broken Rhythm / Vol. 12"
        plan.zones = Set(RoomtoneZone.allCases)
        plan.openingHour = 0
        plan.durationHours = 10
        plan.expectedGuests = 1200
        plan.theme = .warehouse
        plan.floor = .runway
        plan.lighting = .dusk
        plan.music = .techno
        plan.dj = .vela
        plan.artist = .sable
        plan.arrival = .earlyRush
        plan.bar = .zeroProof
        plan.stock = 3000
        let encoded = try RoomtonePlanTransfer.encode(plan)
        XCTAssertEqual(try RoomtonePlanTransfer.decode(encoded), plan)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(envelope.keys), ["format", "version", "plan"])
        let body = try XCTUnwrap(envelope["plan"] as? [String: Any])
        let eventDay = try XCTUnwrap(body["eventDate"] as? String)
        XCTAssertEqual(eventDay.count, 10)
    }

    func testTransferRejectsWrongVersionsAndOversizedData() throws {
        let newer = try modifiedDocument { $0["version"] = 2 }
        XCTAssertThrowsError(try RoomtonePlanTransfer.decode(newer)) {
            XCTAssertEqual($0 as? RoomtoneTransferIssue, .version)
        }
        let oversized = Data(repeating: 0, count: RoomtonePlanTransfer.byteLimit + 1)
        XCTAssertThrowsError(try RoomtonePlanTransfer.decode(oversized)) {
            XCTAssertEqual($0 as? RoomtoneTransferIssue, .length)
        }
        XCTAssertThrowsError(try RoomtonePlanTransfer.decode(Data()))
        let extra = try modifiedDocument { $0["history"] = [] }
        XCTAssertThrowsError(try RoomtonePlanTransfer.decode(extra))
    }

    func testTransferRejectsOutOfRangeAndAmbiguousValues() throws {
        let invalid: [(String, Any)] = [
            ("title", ""), ("title", "   "), ("title", String(repeating: "A", count: 65)),
            ("title", "Two\nlines"), ("eventDate", "2026-02-29"), ("eventDate", "2027-01-00"),
            ("openingHour", 24), ("durationHours", 2), ("expectedGuests", 1201), ("stock", 39),
            ("floorCrew", 13), ("barCrew", 0), ("doorCrew", 11), ("zones", ["lounge", "lounge"]),
            ("zones", ["annex"]), ("floor", "missing"), ("unexpected", "field"), ("dj", NSNull())
        ]
        for (field, value) in invalid {
            let data = try modifiedDocument { envelope in
                var body = try XCTUnwrap(envelope["plan"] as? [String: Any])
                body[field] = value
                envelope["plan"] = body
            }
            XCTAssertThrowsError(try RoomtonePlanTransfer.decode(data), field)
        }
    }

    func testInteractiveNormalizationPreservesValidBoundaries() {
        var plan = RoomtonePlan()
        plan.title = "  "
        plan.durationHours = Int.max
        plan.openingHour = -1
        plan.expectedGuests = Int.min
        plan.doorCrew = 0
        plan.barCrew = 13
        plan.floorCrew = -1
        plan.stock = Int.max
        XCTAssertFalse(plan.isValidForDesk)
        plan.normalizeWorkspace()
        XCTAssertTrue(plan.isValidForDesk)
        XCTAssertEqual(plan.title, "Untitled session")
        XCTAssertEqual([plan.durationHours, plan.openingHour, plan.expectedGuests], [10, 0, 40])
        XCTAssertEqual([plan.doorCrew, plan.barCrew, plan.floorCrew, plan.stock], [1, 12, 1, 3000])
    }

    private func modifiedDocument(_ mutate: (inout [String: Any]) throws -> Void) throws -> Data {
        let bytes = try RoomtonePlanTransfer.encode(RoomtonePlan())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        try mutate(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }
}

@MainActor
final class RoomtoneWorkspaceTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "Roomtone.Workspace.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testCommitPublishesOnceAndNoOpDoesNotInvalidateRedo() throws {
        let studio = RoomtoneStudio(defaults: try isolatedDefaults())
        let starting = studio.plan
        var notifications = 0
        let observer = studio.objectWillChange.sink { notifications += 1 }
        defer { observer.cancel() }
        studio.editPlan { $0.expectedGuests = 519 }
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(studio.forecast, RoomtoneProjection.calculate(studio.plan))
        studio.undoLastEdit()
        XCTAssertEqual(studio.plan, starting)
        studio.editPlan { $0.title = starting.title }
        XCTAssertTrue(studio.canRedo)
        XCTAssertEqual(notifications, 2)
        studio.redoLastEdit()
        XCTAssertEqual(studio.plan.expectedGuests, 519)
        XCTAssertEqual(notifications, 3)
    }

    func testUndoAndRedoSurviveLaunchAndBranchOnANewEdit() throws {
        let defaults = try isolatedDefaults()
        let studio = RoomtoneStudio(defaults: defaults)
        studio.editPlan { $0.title = "Arc" }
        studio.editPlan { $0.artist = .relay }
        studio.undoLastEdit()
        let reopened = RoomtoneStudio(defaults: defaults)
        XCTAssertTrue(reopened.canUndo)
        XCTAssertTrue(reopened.canRedo)
        XCTAssertEqual(reopened.plan.title, "Arc")
        reopened.redoLastEdit()
        XCTAssertEqual(reopened.plan.artist, .relay)
        reopened.undoLastEdit()
        reopened.editPlan { $0.stock = 916 }
        XCTAssertFalse(reopened.canRedo)
        reopened.redoLastEdit()
        XCTAssertEqual(reopened.plan.artist, .resident)
        XCTAssertEqual(reopened.plan.stock, 916)
    }

    func testCommandHistoryHasABoundedFootprint() throws {
        let defaults = try isolatedDefaults()
        let studio = RoomtoneStudio(defaults: defaults)
        for index in 1...40 {
            studio.editPlan { $0.title = "Session \(index)" }
        }
        let reopened = RoomtoneStudio(defaults: defaults)
        for _ in 1...35 { reopened.undoLastEdit() }
        XCTAssertEqual(reopened.plan.title, "Session 8")
        XCTAssertFalse(reopened.canUndo)
        for _ in 1...35 { reopened.redoLastEdit() }
        XCTAssertEqual(reopened.plan.title, "Session 40")
        XCTAssertFalse(reopened.canRedo)
    }

    func testImportIsOneUndoableCommandAndFailedImportIsAtomic() throws {
        let studio = RoomtoneStudio(defaults: try isolatedDefaults())
        studio.editPlan { $0.title = "Market hall" }
        let exported = try studio.exportPlan()
        studio.editPlan { $0.title = "Sound room" }
        let current = studio.plan
        XCTAssertThrowsError(try studio.importPlan(Data("{}".utf8)))
        XCTAssertEqual(studio.plan, current)
        try studio.importPlan(exported)
        XCTAssertEqual(studio.plan.title, "Market hall")
        studio.undoLastEdit()
        XCTAssertEqual(studio.plan, current)
        studio.redoLastEdit()
        XCTAssertEqual(studio.plan.title, "Market hall")
    }

    func testArchivePagesRemainStableAcrossInsertionAndDeletion() throws {
        let defaults = try isolatedDefaults()
        let writer = RoomtoneStudio(defaults: defaults)
        let receipts = (0..<47).map { _ in writer.runRehearsal().id }
        let reopened = RoomtoneStudio(defaults: defaults)
        XCTAssertEqual(reopened.runs.count, 20)
        XCTAssertEqual(reopened.totalRunCount, 47)
        XCTAssertTrue(reopened.hasOlderRuns)
        let latest = reopened.runRehearsal()
        reopened.removeRun(receipts[42])
        reopened.removeRun(receipts[2])
        reopened.loadEarlierRuns()
        reopened.loadEarlierRuns()
        XCTAssertFalse(reopened.hasOlderRuns)
        let remaining = receipts.reversed().filter { $0 != receipts[42] && $0 != receipts[2] }
        XCTAssertEqual(reopened.runs.map(\.id), [latest.id] + remaining)
        XCTAssertEqual(reopened.totalRunCount, 46)
        XCTAssertEqual(RoomtoneStudio(defaults: defaults).runs.first, latest)
    }

    func testRestorationUsesFrozenSetupAndLeavesSnapshotUnchanged() throws {
        let studio = RoomtoneStudio(defaults: try isolatedDefaults())
        let take = studio.runRehearsal()
        studio.editPlan { $0.expectedGuests = 1001 }
        let fresh = studio.plan
        studio.restorePlan(from: take)
        XCTAssertEqual(studio.plan, take.plan)
        XCTAssertEqual(studio.forecast, take.forecast)
        studio.undoLastEdit()
        XCTAssertEqual(studio.plan, fresh)
        XCTAssertEqual(studio.runs, [take])
    }

    func testLegacyPlanAndArchiveIndexMigrateWithoutDuplicateRows() throws {
        let defaults = try isolatedDefaults()
        var old = RoomtonePlan()
        old.dj = .vela
        old.stock = 999
        defaults.set(try JSONEncoder().encode(old), forKey: "roomtone.workspace.plan.v1")
        let run = RoomtoneRun(id: UUID(), date: Date(), plan: old, forecast: RoomtoneProjection.calculate(old))
        let id = run.id.uuidString
        defaults.set(try JSONEncoder().encode(run), forKey: "roomtone.rehearsals." + id)
        defaults.set([UUID().uuidString, id, id, "bad-id"], forKey: "roomtone.rehearsals.index.v1")
        let studio = RoomtoneStudio(defaults: defaults)
        XCTAssertEqual(studio.plan, old)
        XCTAssertEqual(studio.runs, [run])
        XCTAssertEqual(studio.totalRunCount, 1)
        studio.editPlan { $0.floor = .islands }
        let relaunched = RoomtoneStudio(defaults: defaults)
        relaunched.undoLastEdit()
        XCTAssertEqual(relaunched.plan, old)
    }

    func testInterruptedArchiveWriteIsRecoveredFromStoredReceipts() throws {
        let defaults = try isolatedDefaults()
        let writer = RoomtoneStudio(defaults: defaults)
        let saved = writer.runRehearsal()
        defaults.set(true, forKey: "roomtone.rehearsals.pending.v1")
        defaults.removeObject(forKey: "roomtone.rehearsals.index.v1")
        let recovered = RoomtoneStudio(defaults: defaults)
        XCTAssertEqual(recovered.runs, [saved])
        XCTAssertNil(defaults.object(forKey: "roomtone.rehearsals.pending.v1"))
    }

    func testResetClearsEveryPageAndCommandButRespectsOtherPreferences() throws {
        let defaults = try isolatedDefaults()
        defaults.set(42, forKey: "another.setting")
        let studio = RoomtoneStudio(defaults: defaults)
        studio.editPlan { $0.title = "House closing" }
        for _ in 0..<24 { studio.runRehearsal() }
        studio.resetWorkspace()
        XCTAssertEqual(studio.plan, RoomtonePlan())
        XCTAssertFalse(studio.canUndo)
        XCTAssertFalse(studio.canRedo)
        XCTAssertTrue(studio.runs.isEmpty)
        let relaunched = RoomtoneStudio(defaults: defaults)
        XCTAssertEqual(relaunched.totalRunCount, 0)
        XCTAssertEqual(relaunched.plan, RoomtonePlan())
        XCTAssertEqual(defaults.integer(forKey: "another.setting"), 42)
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("roomtone.rehearsals.") })
    }

    func testFailedCommandsNeverReachPublishedState() throws {
        let storage = RoomtoneWriteGate(defaults: try isolatedDefaults())
        let studio = RoomtoneStudio(repository: storage)
        let first = studio.runRehearsal()
        let originalPlan = studio.plan
        let originalProjection = studio.forecast
        storage.readOnly = true
        studio.editPlan { $0.expectedGuests = 900 }
        XCTAssertEqual(studio.plan, originalPlan)
        XCTAssertEqual(studio.forecast, originalProjection)
        XCTAssertFalse(studio.canUndo)
        XCTAssertNotNil(studio.storageNotice)
        studio.storageNotice = nil
        studio.runRehearsal()
        XCTAssertEqual(studio.runs, [first])
        XCTAssertNotNil(studio.storageNotice)
        studio.storageNotice = nil
        studio.removeRun(first.id)
        XCTAssertEqual(studio.runs, [first])
        XCTAssertNotNil(studio.storageNotice)
        storage.readOnly = false
        studio.removeRun(first.id)
        XCTAssertTrue(studio.runs.isEmpty)
    }

    func testInterruptedResetResumesBeforeAnyRecordsAreExposed() throws {
        let defaults = try isolatedDefaults()
        let writer = RoomtoneStudio(defaults: defaults)
        writer.editPlan { $0.title = "Recorded before reset" }
        writer.runRehearsal()
        defaults.set(true, forKey: "roomtone.workspace.reset.v1")
        let reopened = RoomtoneStudio(defaults: defaults)
        XCTAssertEqual(reopened.plan, RoomtonePlan())
        XCTAssertFalse(reopened.canUndo)
        XCTAssertEqual(reopened.totalRunCount, 0)
        XCTAssertNil(defaults.object(forKey: "roomtone.workspace.reset.v1"))
    }

    func testStudioAndInjectedRepositoryAreReleasedAfterObservation() throws {
        let defaults = try isolatedDefaults()
        weak var releasedStudio: RoomtoneStudio?
        weak var releasedStorage: RoomtoneDefaultsRepository?
        autoreleasepool {
            let storage = RoomtoneDefaultsRepository(defaults: defaults)
            let studio = RoomtoneStudio(repository: storage)
            releasedStudio = studio
            releasedStorage = storage
            var events = 0
            let subscription = studio.objectWillChange.sink { events += 1 }
            studio.editPlan { $0.floorCrew = 5 }
            subscription.cancel()
            XCTAssertEqual(events, 1)
        }
        XCTAssertNil(releasedStudio)
        XCTAssertNil(releasedStorage)
    }
}

/// Reproduce a write failure at the repository boundary while exercising the
/// same load, pagination and reset implementations as the shipping app.
@MainActor
private final class RoomtoneWriteGate: RoomtoneWorkspaceRepository {
    private let storage: RoomtoneDefaultsRepository
    var readOnly = false

    init(defaults: UserDefaults) {
        storage = RoomtoneDefaultsRepository(defaults: defaults)
    }

    var totalRunCount: Int { storage.totalRunCount }
    var hasOlderRuns: Bool { storage.hasOlderRuns }

    func loadLedger() -> RoomtoneEditLedger { storage.loadLedger() }
    func takeStorageNotice() -> String? { storage.takeStorageNotice() }
    func loadEarlierRuns() -> [RoomtoneRun] { storage.loadEarlierRuns() }
    func resetWorkspace() { storage.resetWorkspace() }

    func saveLedger(_ ledger: RoomtoneEditLedger) throws {
        if readOnly { throw CocoaError(.fileWriteNoPermission) }
        try storage.saveLedger(ledger)
    }

    func append(_ run: RoomtoneRun) throws {
        if readOnly { throw CocoaError(.fileWriteNoPermission) }
        try storage.append(run)
    }

    func removeRun(_ id: UUID) throws {
        if readOnly { throw CocoaError(.fileWriteNoPermission) }
        try storage.removeRun(id)
    }
}
