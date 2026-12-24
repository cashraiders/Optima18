import XCTest
@testable import nightclubmanager

@MainActor
final class HandoverTests: XCTestCase {
    let plan = RoomtonePlan()

    func testPacksAreRepeatableAcrossNightLengths() throws {
        for hours in 3...10 {
            var night = plan
            night.durationHours = hours
            night.zones = Set(RoomtoneZone.allCases)
            let packs = Set(HandoverPack.allCases)
            var book = HandoverBook()
            book.checks = try book.checks.adding(packs, plan: night, staff: true)
            try book.validate(for: night)
            XCTAssertGreaterThan(book.checks.tasks.count, 20)
            XCTAssertEqual(book.checks, try book.checks.adding(packs, plan: night, staff: true))
            for task in book.checks.tasks where task.post != nil {
                XCTAssertTrue(book.checks.conflicting(with: task).isEmpty)
            }
        }
    }

    func testChecksRespectPrerequisitesAndTimeOrder() throws {
        let first = HandoverTask(title: "Prepare")
        let second = HandoverTask(title: "Count", start: 1, after: first.id)
        var board = HandoverBoard(tasks: [first, second])
        XCTAssertEqual(board.blocking(second), first)
        XCTAssertThrowsError(try board.toggle(second.id, at: 2))
        XCTAssertThrowsError(try board.remove(first.id))
        try board.toggle(first.id, at: 2)
        XCTAssertThrowsError(try board.toggle(second.id, at: 1))
        try board.toggle(second.id, at: 2)
        XCTAssertThrowsError(try board.toggle(first.id, at: 2))
        try board.validate()
    }

    func testCoverageFillsUrgentFirstAndFindsLaterOpening() throws {
        var night = plan
        night.doorCrew = 1
        let first = HandoverTask(title: "Count")
        let second = HandoverTask(title: "Brief", priority: .urgent, length: 2)
        let board = HandoverBoard(tasks: [first, second]).allocating(night, rebuild: true)
        XCTAssertEqual(board.task(second.id)?.post, 1)
        XCTAssertNil(board.task(first.id)?.post)
        XCTAssertNotNil(board.warning(first, plan: night))
        XCTAssertEqual(board.nextOpening(for: first, plan: night)?.start, 2)
        XCTAssertEqual(board.peak(for: .door, plan: night)?.count, 2)
        XCTAssertEqual(board.matches(.init(status: .gap), plan: night, now: 0), [first])
    }

    func testTimedRepeatsAreIndependent() throws {
        let first = HandoverTask(title: "Walk", post: 2, start: -2, length: 2, completed: 0)
        var board = HandoverBoard(tasks: [first])
        XCTAssertThrowsError(try board.repeatCheck(first, step: 1, through: 12))
        try board.repeatCheck(first, step: 3, through: 12)
        XCTAssertEqual(board.tasks.map(\.start), [-2, 1, 4, 7, 10])
        XCTAssertTrue(board.tasks.dropFirst().allSatisfy { $0.completed == nil && $0.post == nil })
        try board.validate()
    }

    func testBatchIncludesTransitiveDependentsAndRejectsBrokenChains() throws {
        let first = HandoverTask(title: "Open", post: 1)
        let second = HandoverTask(title: "Count", start: 1, after: first.id)
        let third = HandoverTask(title: "Close", start: 2, after: second.id)
        let book = HandoverBook(checks: .init(tasks: [third, first, second]))
        let clock = HandoverClock(plan: plan)
        var batch = HandoverBatch(ids: [first.id], offset: 2)
        XCTAssertThrowsError(try batch.preview(book, clock: clock))
        batch.includeLater(in: book.checks)
        XCTAssertEqual(batch.ids.count, 3)
        let next = try batch.preview(book, clock: clock)
        XCTAssertEqual(next.task(first.id)?.start, 2)
        XCTAssertNil(next.task(first.id)?.post)
        XCTAssertEqual(book.checks.task(first.id)?.post, 1)
        batch.offset = 100
        XCTAssertThrowsError(try batch.preview(book, clock: clock))
        batch.action = .finish
        let done = try batch.preview(book, clock: clock)
        XCTAssertTrue(done.tasks.allSatisfy { $0.completed == book.now })
    }

    func testIssueLifecycleFollowUpAndResponse() throws {
        let ticket = HandoverTicket(title: "Restock")
        var book = HandoverBook(now: -2)
        var first = ticket.draft(.new, now: book.now)
        XCTAssertEqual(first.time, -2)
        first.review = 0
        first.note = "Order new cups"
        try book.log.record(ticket, initial: first)
        XCTAssertEqual(book.nextMilestone(after: -2, plan: plan), 0)
        XCTAssertEqual(book.log.filtered(.review, category: nil, text: "cups", now: 0).count, 1)
        XCTAssertThrowsError(try book.log.append(.init(time: -3, state: .active, note: "Early"), to: ticket.id))
        try book.log.append(.init(time: 1, state: .closed, note: "Stocked"), to: ticket.id)
        XCTAssertTrue(book.log.open.isEmpty)
        XCTAssertThrowsError(try book.log.append(.init(time: 2, state: .closed, note: "Again"), to: ticket.id))
        try book.log.append(.init(time: 3, state: .active, note: "More cups needed"), to: ticket.id)
        let audit = HandoverAudit(clock: .init(plan: plan), book: book, role: nil)
        XCTAssertEqual(audit.responseMinutes(), [45])
        XCTAssertEqual(audit.reopened(), 1)
        XCTAssertTrue(audit.resolutionMinutes().isEmpty)
        XCTAssertEqual(book.timeline(source: .ticket, role: nil).keys.sorted(), [-2, 1, 3])
    }

    func testEquipmentInspectionAndIssueLinks() throws {
        var book = HandoverBook()
        let asset = HandoverAsset(name: "Scanner", tag: "SC-1", role: .door, inspection: -4, interval: 4)
        try book.workshop.save(asset)
        XCTAssertThrowsError(try book.workshop.save(.init(name: "Other", tag: "sc-1")))
        XCTAssertEqual(book.workshop.rounds(through: 4).keys.sorted(), [-4, 0, 4])
        try book.workshop.service(asset.id, entry: .init(time: -2, condition: .out, note: "Crack", cost: 5))
        XCTAssertEqual(book.workshop.rounds(through: 4).keys.sorted(), [2])
        let ticket = book.workshop.assets[0].ticket()
        XCTAssertEqual(ticket.priority, .urgent)
        try book.log.record(ticket, initial: .init(time: -2, state: .new, note: "Replace"))
        XCTAssertThrowsError(try book.removeAsset(asset.id))
        try book.workshop.service(asset.id, entry: .init(time: 0, note: "Replaced", cost: 60))
        XCTAssertEqual(book.workshop.spending(role: .door), 65)
        book.checks = try book.workshop.nextChecks(board: book.checks, through: 10)
        XCTAssertEqual(book.checks.tasks.first?.start, 4)
        XCTAssertEqual(try book.workshop.nextChecks(board: book.checks, through: 10), book.checks)
        let audit = HandoverAudit(clock: .init(plan: plan), book: book, role: .door)
        XCTAssertEqual(audit.assetChanges().recovered, 1)
        try book.validate(for: plan)
    }

    func testPropertyPairsCloseAtomicallyAndInventoryTracksReturns() throws {
        var records = HandoverProperty()
        var lost = records.newRecord(.lost, time: 0)
        lost.item = .bag
        lost.detail = "Green striped bag"
        var found = records.newRecord(.found, time: 2)
        found.item = .bag
        found.detail = "Striped backpack"
        found.storage = "Shelf A"
        try records.save(lost)
        try records.save(found)
        XCTAssertEqual(records.candidates(for: lost), [found])
        XCTAssertTrue(lost.similarities(found).contains("Description"))
        try records.pair(lost.id, with: found.id)
        XCTAssertEqual(records.filtered(.paired).count, 1)
        XCTAssertThrowsError(try records.remove(lost.id))
        let before = records
        XCTAssertThrowsError(try records.close(lost.id, at: 1))
        XCTAssertEqual(before, records)
        try records.close(found.id, at: 3)
        XCTAssertTrue(records.inventory().isEmpty)
        XCTAssertEqual(records.filtered(.closed).count, 2)
        records.reopen(found.id)
        XCTAssertEqual(records.inventory()["shelf a"]?.count, 1)
        records.separate(lost.id)
        try records.remove(lost.id)
        try records.validate()
    }

    func testBriefFiltersSensitiveDetailsAndSurvivesPersistence() throws {
        var book = HandoverBook()
        let item = HandoverTask(title: "Sweep", note: "Private instructions", role: .floor)
        try book.checks.save(item)
        try book.property.save(.init(kind: .found, time: 1, detail: "Red keys", storage: "Shelf A", reference: "A"))
        var brief = HandoverBrief(book: book, clock: .init(plan: plan))
        XCTAssertFalse(brief.text().contains("Private"))
        XCTAssertFalse(brief.text().contains("Red keys"))
        brief.options.includeNotes = true
        XCTAssertTrue(brief.text().contains("Private"))
        let receipt = HandoverReceipt(sender: "Ash", receiver: "Blue", note: "Ready", body: brief.text())
        try book.capture(receipt)
        book.acknowledge(receipt.id)
        try book.checks.remove(item.id)
        XCTAssertTrue(book.history("Sweep", pending: true).isEmpty)
        XCTAssertEqual(book.history("Sweep", pending: false).count, 1)
        let decoded = try JSONDecoder().decode(HandoverBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(decoded, book)
        try decoded.validate(for: plan)
    }

    func testClockWrapAndCorruptInput() throws {
        var early = plan
        early.openingHour = 0
        let clock = HandoverClock(plan: early)
        XCTAssertEqual(clock.label(-1), "23:45 −1")
        XCTAssertEqual(HandoverClock(plan: plan).label(8), "00:00 +1")
        var book = HandoverBook(now: 48)
        XCTAssertThrowsError(try book.validate(for: plan))
        book.now = 0
        book.checks.tasks = [.init(title: "Invalid", start: Int.max, length: Int.max)]
        XCTAssertThrowsError(try book.validate())
        book.checks.tasks = [.init(title: "Missing prerequisite", after: UUID())]
        XCTAssertThrowsError(try book.validate())
    }

    func testReviewCountsDelaysAndRoleFiltering() throws {
        var book = HandoverBook()
        try book.checks.save(.init(title: "Stock", role: .bar, start: 0, completed: 1))
        try book.checks.save(.init(title: "Count", role: .bar, start: 2, completed: 6))
        try book.checks.save(.init(title: "Sign", role: .floor, start: 4))
        let audit = HandoverAudit(clock: .init(plan: plan), book: book, role: .bar)
        XCTAssertEqual(audit.hours().map(\.planned), [2, 0])
        XCTAssertEqual(audit.hours().map(\.completed), [1, 1])
        XCTAssertEqual(audit.lateChecks().map(\.title), ["Count"])
        XCTAssertEqual(audit.onTimeRate(), "50%")
        XCTAssertEqual(audit.medianLabel([30, 15]), "22.5 min")
        XCTAssertEqual(audit.medianLabel([]), "—")
        XCTAssertEqual(audit.unstaffedMinutes(), 30)
    }

    func testPlanEquipmentAddsOnlyMissingTagsAndOptionalChecks() throws {
        var night = plan
        night.zones = Set(RoomtoneZone.allCases)
        let kit = HandoverKit(plan: night)
        var book = HandoverBook()
        try book.workshop.save(.init(name: "House scanner", tag: "scan-1", role: .door))
        let teams = Set(CrewRole.allCases)
        let additions = kit.additions(to: book.workshop, teams: teams)
        XCTAssertFalse(additions.contains { $0.tag == "SCAN-1" })
        XCTAssertTrue(additions.contains { $0.tag == "SIDE-COOL" })
        let result = try kit.installing(in: book, teams: teams, checks: true)
        XCTAssertEqual(result.checks.tasks.count, additions.count)
        XCTAssertTrue(kit.additions(to: result.workshop, teams: teams).isEmpty)
        XCTAssertThrowsError(try kit.installing(in: result, teams: teams, checks: true))
        night.doorCrew += 1
        let refreshed = HandoverKit(plan: night)
        let next = try refreshed.installing(in: result, teams: [.door], checks: false)
        XCTAssertEqual(next.workshop.assets.count, result.workshop.assets.count + 1)
        XCTAssertEqual(next.checks, result.checks)
        try next.validate(for: night)
    }

    func testInspectionRoundLeavesExceptionsAndFutureChecksAlone() throws {
        let ready = HandoverAsset(name: "Scanner", tag: "A", role: .door, inspection: -4, interval: 8)
        let pending = HandoverAsset(name: "Scanner", tag: "B", role: .door, inspection: 2)
        let broken = HandoverAsset(name: "Radio", tag: "C", initial: .out, inspection: -1)
        let workshop = HandoverWorkshop(assets: [ready, pending, broken])
        var round = HandoverInspection(time: 0)
        XCTAssertEqual(round.eligible(in: workshop, team: .door), [ready])
        XCTAssertEqual(round.exceptions(in: workshop), [broken])
        round.toggle(ready.id)
        XCTAssertThrowsError(try round.record(in: workshop))
        round.note = "Checked"
        round.toggle(broken.id)
        XCTAssertThrowsError(try round.record(in: workshop))
        round.toggle(broken.id)
        XCTAssertEqual(round.nextRounds(in: workshop)[8], [ready])
        let updated = try round.record(in: workshop)
        XCTAssertEqual(updated.assets[0].nextDue, 8)
        XCTAssertEqual(updated.assets[1], pending)
        XCTAssertEqual(updated.assets[2], broken)
        XCTAssertThrowsError(try round.record(in: updated))
    }
}
