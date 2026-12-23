import Foundation
import XCTest
@testable import nightclubmanager

@MainActor
final class LiveShiftTests: XCTestCase {
    private func testDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testOpeningSeed17EndsAtFourAndFundsNextNight() throws {
        let directory = try testDirectory()
        let store = LiveShiftStore(directory: directory)
        let plan = RoomtonePlan()
        XCTAssertEqual(store.suggestedSeed, 17)
        store.start(plan: plan, seed: store.suggestedSeed)
        store.step()
        let first = try XCTUnwrap(store.current)
        XCTAssertEqual(first.clock, "22:15")
        XCTAssertEqual(first.cue, .rain)
        XCTAssertEqual(first.inside, 11)
        XCTAssertEqual(first.forecast, RoomtoneProjection.calculate(plan))
        store.step(choice: 0)
        XCTAssertEqual(store.current?.clock, "22:30")
        XCTAssertEqual(store.current?.reserve, 155)
        XCTAssertEqual(store.current?.inside, 24)
        store.jump()
        XCTAssertEqual(store.current, first.preview(choice: 0))
        for _ in 1..<plan.durationHours {
            store.step(choice: 1)
            store.jump()
        }
        let result = try XCTUnwrap(store.current)
        XCTAssertTrue(result.isClosed)
        XCTAssertEqual(result.clock, "04:00")
        XCTAssertEqual(result.net, 4666)
        XCTAssertEqual(result.served, 372)
        XCTAssertEqual(result.satisfaction, 89)
        XCTAssertEqual(result.nextBudget, 357)
        XCTAssertFalse(store.isActive)
        store.step()
        store.jump()
        XCTAssertEqual(store.completedCount, 1)
        let reopened = LiveShiftStore(directory: directory)
        XCTAssertEqual(reopened.current, result)
        XCTAssertEqual(reopened.history, [result])
        reopened.returnToSetup()
        XCTAssertEqual(reopened.suggestedSeed, 18)
        reopened.start(plan: plan, seed: 18)
        XCTAssertEqual(reopened.current?.reserve, 357)
        XCTAssertEqual(LiveShiftStore(directory: directory).history, [result])
    }

    func testPauseRelaunchAndUndoRestoreTheWholeCheckpoint() throws {
        let directory = try testDirectory()
        let store = LiveShiftStore(directory: directory)
        var plan = RoomtonePlan()
        store.start(plan: plan, seed: 7)
        plan.title = "An edited setup"
        store.start(plan: plan, seed: 8)
        XCTAssertNotEqual(store.current?.plan.title, plan.title)
        store.play()
        store.pause()
        store.pulse()
        XCTAssertEqual(store.current?.tick, 0)
        store.play()
        store.pulse()
        XCTAssertFalse(store.isRunning)
        let choicePoint = try XCTUnwrap(store.current)
        store.play()
        store.jump()
        store.step()
        store.step(choice: 99)
        XCTAssertFalse(store.isRunning)
        XCTAssertEqual(store.current, choicePoint)
        store.step(choice: 0)
        store.play()
        store.pulse()
        XCTAssertTrue(store.isRunning)
        let restored = LiveShiftStore(directory: directory)
        XCTAssertFalse(restored.isRunning)
        XCTAssertEqual(restored.current, store.current)
        restored.undoDecision()
        XCTAssertEqual(restored.current, choicePoint)
        restored.step(choice: 1)
        restored.jump()
        XCTAssertEqual(restored.current, choicePoint.preview(choice: 1))
        restored.returnToSetup()
        XCTAssertTrue(restored.history.isEmpty)
        XCTAssertNil(LiveShiftStore(directory: directory).current)
    }

    func testConservationCapacityAndReplayAcrossAllArrivalPatterns() throws {
        for arrival in RoomtoneArrival.allCases {
            for guests in [40, 327, 1200] {
                var plan = RoomtonePlan()
                plan.durationHours = guests == 40 ? 3 : 10
                plan.arrival = arrival
                plan.expectedGuests = guests
                plan.stock = 40
                plan.doorCrew = 1
                plan.barCrew = 1
                plan.floorCrew = 1
                var shift = LiveShiftSession(plan: plan, seed: guests % 999 + 1, budget: 120)
                var purchased = 0
                var declined = false
                for index in 0..<shift.duration {
                    if let cue = shift.cue {
                        let affordable = cue.responses[0].cost <= shift.reserve
                        let checkpoint = shift
                        XCTAssertEqual(shift.advance(choice: 0), affordable)
                        if !affordable {
                            XCTAssertEqual(shift, checkpoint)
                            XCTAssertTrue(shift.advance(choice: 1))
                            declined = true
                        } else {
                            purchased += cue.responses[0].stock
                        }
                    } else {
                        XCTAssertTrue(shift.advance())
                    }
                    XCTAssertEqual(shift.tick, index + 1)
                    XCTAssertTrue((0...shift.forecast.capacity).contains(shift.inside))
                    XCTAssertTrue((0...100).contains(shift.mood))
                    XCTAssertGreaterThanOrEqual(shift.reserve, 0)
                    XCTAssertGreaterThanOrEqual(shift.orders, 0)
                    XCTAssertEqual(shift.served + shift.stock, plan.stock + purchased)
                    if shift.tick.isMultiple(of: 4) {
                        let total = shift.forecast.hours.prefix(shift.tick / 4).reduce(0) { $0 + $1.arrivals }
                        XCTAssertEqual(shift.queue + shift.admitted, total)
                    }
                }
                XCTAssertTrue(declined)
                XCTAssertEqual(shift.admitted + shift.queue, guests)
                XCTAssertEqual(shift.ticket.replay(), shift)
                XCTAssertFalse(shift.advance())
            }
        }
    }

    func testDeckIsDeterministicWithoutImmediateRepeats() {
        let first = ShiftCue.schedule(seed: 17, hours: 10)
        XCTAssertEqual(first, ShiftCue.schedule(seed: 17, hours: 10))
        XCTAssertNotEqual(first, ShiftCue.schedule(seed: 18, hours: 10))
        XCTAssertEqual(Set(first.prefix(8)).count, 8)
        for seed in 1...999 {
            let deck = ShiftCue.schedule(seed: seed, hours: 10)
            XCTAssertFalse(zip(deck, deck.dropFirst()).contains { $0 == $1 })
        }
    }

    func testInvalidDecisionRecordsCannotManufactureProgress() {
        var ticket = LiveShiftSession(plan: .init(), seed: 4).ticket
        ticket.tick = 2
        XCTAssertNil(ticket.replay())
        ticket.choices = [-1]
        XCTAssertNil(ticket.replay())
        ticket.choices = [0, 1]
        XCTAssertNil(ticket.replay())
        ticket.tick = Int.max
        XCTAssertNil(ticket.replay())
    }

    func testCorruptFileFallsBackWithoutReplacingValidBackup() throws {
        let directory = try testDirectory()
        let store = LiveShiftStore(directory: directory)
        store.start(plan: .init(), seed: 17)
        store.jump()
        let before = store.current
        store.step(choice: 0)
        let journal = ShiftJournal(defaults: .standard, directory: directory)
        try Data("damaged".utf8).write(to: journal.primary)
        let recovered = LiveShiftStore(directory: directory)
        XCTAssertEqual(recovered.current, before)
        XCTAssertNotNil(recovered.notice)
        XCTAssertFalse(recovered.blocked)
        recovered.step(choice: 1)
        XCTAssertNil(recovered.notice)
        try Data("damaged".utf8).write(to: journal.primary)
        XCTAssertEqual(LiveShiftStore(directory: directory).current, before)
    }

    func testUnknownVersionAndDoubleCorruptionRequireExplicitReset() throws {
        let directory = try testDirectory()
        let journal = ShiftJournal(defaults: .standard, directory: directory)
        let store = LiveShiftStore(directory: directory)
        store.start(plan: .init(), seed: 1)
        let future = Data(#"{"schema":999}"#.utf8)
        try future.write(to: journal.primary)
        let blocked = LiveShiftStore(directory: directory)
        XCTAssertTrue(blocked.blocked)
        blocked.start(plan: .init(), seed: 9)
        XCTAssertNil(blocked.current)
        XCTAssertEqual(try Data(contentsOf: journal.primary), future)
        try Data().write(to: journal.primary)
        try Data().write(to: journal.backup)
        blocked.reload()
        XCTAssertTrue(blocked.blocked)
        XCTAssertTrue(blocked.reset())
        XCTAssertFalse(blocked.blocked)
        XCTAssertEqual(try Data(contentsOf: journal.primary), try Data(contentsOf: journal.backup))
        XCTAssertNil(LiveShiftStore(directory: directory).current)
    }

    func testFailedWritePausesClockAndRetainsLastCheckpoint() throws {
        let directory = try testDirectory()
        let store = LiveShiftStore(directory: directory)
        store.start(plan: .init(), seed: 17)
        let checkpoint = store.current
        let journal = ShiftJournal(defaults: .standard, directory: directory)
        let before = try Data(contentsOf: journal.primary)
        try FileManager.default.removeItem(at: journal.backup)
        try FileManager.default.createDirectory(at: journal.backup, withIntermediateDirectories: false)
        store.play()
        store.pulse()
        XCTAssertEqual(store.current, checkpoint)
        XCTAssertFalse(store.isRunning)
        XCTAssertNotNil(store.notice)
        XCTAssertEqual(try Data(contentsOf: journal.primary), before)
        try FileManager.default.removeItem(at: journal.backup)
        store.step()
        XCTAssertEqual(store.current?.tick, 1)
        XCTAssertNil(store.notice)
    }

    func testReceiptsRemainBoundedAndBudgetChainSurvivesRollOver() throws {
        let directory = try testDirectory()
        let journal = ShiftJournal(defaults: .standard, directory: directory)
        var book = ShiftBook()
        for seed in 1...(ShiftBook.historyLimit + 2) {
            var session = LiveShiftSession(plan: .init(), seed: seed, budget: book.budget)
            session.advanceToCue()
            for _ in 0..<session.plan.durationHours {
                session.advance(choice: 1)
                session.advanceToCue()
            }
            book.record(session)
        }
        try journal.save(book)
        let restored = try journal.load().book
        XCTAssertEqual(restored.completedCount, ShiftBook.historyLimit + 2)
        XCTAssertEqual(restored.receipts.count, ShiftBook.historyLimit)
        XCTAssertEqual(restored.receipts, book.receipts)
        XCTAssertEqual(restored.budget, book.budget)
    }
}
