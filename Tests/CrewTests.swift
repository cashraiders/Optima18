import XCTest
@testable import nightclubmanager

@MainActor
final class CrewTests: XCTestCase {
    private let plan = RoomtonePlan()

    func testHousePoolAndPeakDemandRespectLimits() throws {
        var night = plan
        night.doorCrew = 10
        night.floorCrew = 12
        night.barCrew = 12
        night.expectedGuests = 1_200
        night.durationHours = 3
        night.arrival = .headliner
        let people = CrewMember.house(for: night)
        XCTAssertEqual(people.count, 36)
        let sheet = CrewSheet(members: people)
        try sheet.validate()
        let demand = CrewDemand(plan: night, rules: .init(basis: .reserve, reservePercent: 50))
        XCTAssertGreaterThan(demand.total(role: .door), 30)
        XCTAssertEqual(demand.targetPlan().doorCrew, 10)
        XCTAssertTrue(demand.targetPlan().isValidForDesk)
        XCTAssertEqual(demand.peak()?.id, 1)
        XCTAssertEqual(demand.clock(3), "01:00 +1")
    }

    func testCoverageUsesForecastAndIntegerSharedBarThroughput() {
        var night = plan
        night.zones.insert(.sideBar)
        night.bar = .highballs
        let sample = RoomtoneHour(id: 0, clock: "22:00", arrivals: 24, admitted: 24, occupancy: 66,
                                  queue: 0, serves: 69, satisfaction: 90)
        let rules = CrewRules()
        XCTAssertEqual(CrewRole.bar.capacity(2, plan: night), 69)
        XCTAssertEqual(CrewDemand.required(.bar, hour: sample, plan: night, rules: rules), 2)
        XCTAssertEqual(CrewDemand.required(.door, hour: sample, plan: night, rules: rules), 1)
        XCTAssertEqual(CrewDemand.required(.floor, hour: sample, plan: night, rules: rules), 2)
        let reserved = CrewRules(basis: .reserve, reservePercent: 1)
        XCTAssertEqual(CrewDemand.required(.bar, hour: sample, plan: night, rules: reserved), 3)
        let report = CrewOutlook(CrewSheet(), plan: night)
        XCTAssertEqual(report.gaps, report.demand.total())
        XCTAssertEqual(report.demand.forecast, RoomtoneProjection.calculate(night))
    }

    func testInvalidProfileEditsAreAtomic() throws {
        var sheet = CrewSheet()
        var person = CrewMember(name: "Ash")
        person.promote(.floor)
        XCTAssertEqual(person.roles, [.door, .floor])
        try sheet.save(person)
        try sheet.assign(person.id, hours: 2..<4, to: .door, pinned: true)
        let before = sheet
        person.extra.remove(.door)
        XCTAssertThrowsError(try sheet.save(person))
        person = before.members[0]
        person.available.remove(2)
        XCTAssertThrowsError(try sheet.save(person))
        XCTAssertThrowsError(try sheet.save(CrewMember(name: "ASH")))
        XCTAssertThrowsError(try sheet.save(CrewMember(name: "\n")))
        XCTAssertThrowsError(try sheet.assign(person.id, hours: 0..<5, to: .floor, pinned: false))
        XCTAssertEqual(sheet, before)
    }

    func testCopyPreservesPinsAndSwapRollsBackOnConflict() throws {
        let one = CrewMember(name: "One", primary: .floor, extra: [.bar])
        let two = CrewMember(name: "Two", primary: .bar)
        var sheet = CrewSheet(members: [one, two])
        try sheet.assign(one.id, hours: 1..<2, to: .floor, pinned: false)
        try sheet.assign(one.id, hours: 2..<3, to: .bar, pinned: true)
        try sheet.assign(two.id, hours: 1..<2, to: .bar, pinned: false)
        try sheet.copyHour(1, to: 2)
        XCTAssertEqual(sheet.team(at: 2, role: .bar).count, 2)
        let before = sheet
        XCTAssertThrowsError(try sheet.swap(one.id, with: two.id, hour: 2))
        XCTAssertThrowsError(try sheet.swap(one.id, with: two.id, hour: 1))
        XCTAssertEqual(sheet, before)
        sheet.togglePin(one.id, hour: 2)
        try sheet.assign(two.id, hours: 2..<3, to: nil, pinned: false)
        try sheet.swap(one.id, with: two.id, hour: 2)
        XCTAssertEqual(sheet.team(at: 2, role: .bar), [two])
        try sheet.validate()
    }

    func testShorterNightKeepsFuturePostsAndTheirConstraints() throws {
        let person = CrewMember(name: "Blue", limit: 3)
        var sheet = CrewSheet(members: [person])
        try sheet.assign(person.id, hours: 5..<8, to: .door, pinned: true)
        let report = CrewOutlook(sheet, plan: plan)
        XCTAssertEqual(report.hidden, 2)
        XCTAssertEqual(report.payroll.total, 24)
        XCTAssertThrowsError(try sheet.assign(person.id, hours: 0..<1, to: .door, pinned: false))
        var allocator = CrewBuilder(sheet, plan: plan, mode: .rebuild)
        XCTAssertEqual(allocator.build(allowSwaps: true).duties, sheet.duties)
        sheet.releaseLaterHours(6)
        try sheet.assign(person.id, hours: 0..<1, to: .door, pinned: false)
        sheet.clearUnpinned(duration: 6)
        XCTAssertEqual(sheet.duties.count, 1)
        XCTAssertTrue(sheet.duties[0].pinned)
    }

    func testPayrollRepricesOvertimeWhenEarlyCallIsAdded() throws {
        let person = CrewMember(name: "Mix", primary: .floor, extra: [.bar], premium: 3)
        var sheet = CrewSheet(members: [person], rules: CrewRules(overtimeAfter: 1))
        try sheet.assign(person.id, hours: 2..<3, to: .bar, pinned: false)
        let allocator = CrewBuilder(sheet, plan: plan)
        let offer = try XCTUnwrap(allocator.shortlist(.floor, at: 0).first)
        XCTAssertEqual(offer.cost, 35) // $20 + $3 and a late $12 overtime premium
        try sheet.assign(person.id, hours: 0..<1, to: .floor, pinned: false)
        let report = CrewOutlook(sheet, plan: plan)
        XCTAssertEqual(report.payroll, CrewPay(straight: 44, extra: 6, night: 2, overtime: 12))
        XCTAssertEqual(report.costByRole(), [.floor: 23, .bar: 41])
        XCTAssertEqual(report.lines[0].pauseHours(), [1])
        XCTAssertEqual(report.lines[0].rotations(), 0)
        XCTAssertTrue(report.callSheet().contains("00:00 +1"))
        XCTAssertTrue(report.paySummary().contains("$64"))
    }

    func testAllBuildModesAreDeterministicAndConserveHours() throws {
        for priority in CrewPriority.allCases {
            for mode in CrewBuildMode.allCases {
                var sheet = CrewSheet(members: CrewMember.house(for: plan))
                sheet.rules.priority = priority
                sheet.rules.budget = 800
                sheet.rules.capSpending = true
                try sheet.assign(sheet.members[0].id, hours: 3..<4, to: .door, pinned: true)
                var first = CrewBuilder(sheet, plan: plan, mode: mode)
                var second = first
                let result = first.build(allowSwaps: true)
                try result.validate()
                XCTAssertEqual(result, second.build(allowSwaps: true))
                XCTAssertTrue(result.duties.contains(sheet.duties[0]))
                let report = CrewOutlook(result, plan: plan)
                XCTAssertGreaterThan(report.assigned, 1)
                XCTAssertGreaterThanOrEqual(report.budgetLeft, 0)
                XCTAssertEqual(report.assigned + report.gaps - report.spare, report.demand.total())
                XCTAssertEqual(report.costByRole().values.reduce(0, +), report.payroll.total)
                XCTAssertEqual(report.changedPosts(from: report), 0)
            }
        }
    }

    func testRepairBackfillsASwitchedPost() throws {
        let flexible = CrewMember(name: "Mix", extra: [.floor], available: [0])
        let standIn = CrewMember(name: "Cover", available: [0])
        var sheet = CrewSheet(members: [flexible, standIn])
        try sheet.assign(flexible.id, hours: 0..<1, to: .door, pinned: false)
        // At opening both posts can be covered when the door requires one person.
        var night = plan
        night.expectedGuests = 40
        var plain = CrewBuilder(sheet, plan: night)
        var relocatable = plain
        let first = plain.build(allowSwaps: false)
        let second = relocatable.build(allowSwaps: true)
        XCTAssertEqual(first.duties.count, 1)
        XCTAssertEqual(second.team(at: 0, role: .door), [standIn])
        XCTAssertEqual(second.team(at: 0, role: .floor), [flexible])
        try second.validate()
    }

    func testAbsentWorkerReleasesPinsOnlyInDraft() async throws {
        var pool = CrewSheet(members: CrewMember.house(for: plan))
        let out = pool.members[0]
        try pool.assign(out.id, hours: 0..<1, to: .door, pinned: true)
        let trial = CrewTrial(original: pool, plan: plan, absent: out.id)
        let results = try await trial.ranked()
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(results.map(\.gaps), results.map(\.gaps).sorted())
        for result in results {
            try result.sheet.validate()
            XCTAssertFalse(result.sheet.duties.contains { $0.member == out.id })
            XCTAssertTrue(result.sheet.members[0].available.isDisjoint(with: 0..<plan.durationHours))
        }
        XCTAssertEqual(pool.duties.count, 1)
        XCTAssertTrue(pool.duties[0].pinned)
    }

    func testTrainingCreatesBackupWithoutChangingPayroll() async throws {
        let owner = CrewMember(name: "Ice")
        let learner = CrewMember(name: "Fire", primary: .bar)
        var sheet = CrewSheet(members: [owner, learner])
        try sheet.assign(owner.id, hours: 0..<2, to: .door, pinned: false)
        let check = try await CrewStandbyRequest(sheet: sheet, plan: plan).assess()
        XCTAssertEqual(check.vulnerableHours(), [0, 1])
        let upgrade = try XCTUnwrap(check.upgrades(for: .door).first)
        XCTAssertEqual(upgrade.member, learner)
        XCTAssertEqual(upgrade.distinctHours(), [0, 1])
        let revised = try upgrade.apply(to: sheet)
        XCTAssertEqual(sheet.duties, revised.duties)
        XCTAssertThrowsError(try upgrade.apply(to: revised))
        let after = try await CrewStandbyRequest(sheet: revised, plan: plan).assess()
        XCTAssertTrue(after.vulnerableHours().isEmpty)
        XCTAssertEqual(after.reliance().first?.1, 2)
        XCTAssertTrue(after.reserveBrief().contains("Fire"))
    }

    func testProposalsDoNotMoveTheDeskOrExceedRoleCaps() throws {
        var sheet = CrewSheet()
        for index in 0..<13 {
            let member = CrewMember(name: "Door \(index)")
            try sheet.save(member)
            try sheet.assign(member.id, hours: 0..<1, to: .door, pinned: false)
        }
        let report = CrewOutlook(sheet, plan: plan)
        XCTAssertEqual(report.proposal(.load).doorCrew, 10)
        XCTAssertEqual(report.proposal(.average).doorCrew, 3)
        XCTAssertEqual(report.proposal(.core).doorCrew, 1)
        XCTAssertEqual(report.demand.plan, plan)
    }

    func testVersionRoundTripAndInvalidReferences() throws {
        var book = CrewBook()
        book.sheet.members = CrewMember.house(for: plan)
        let person = book.sheet.members[0]
        try book.sheet.assign(person.id, hours: 0..<2, to: .door, pinned: false)
        try book.capture("First", for: plan)
        XCTAssertThrowsError(try book.capture("first", for: plan))
        let original = book.sheet
        book.sheet.remove(person.id)
        XCTAssertTrue(book.sheet.duties.isEmpty)
        let data = try JSONEncoder().encode(book)
        var restored = try JSONDecoder().decode(CrewBook.self, from: data)
        try restored.validate()
        try restored.restore(restored.copies[0].id)
        XCTAssertEqual(restored.sheet, original)
        restored.sheet.duties.append(original.duties[0])
        XCTAssertThrowsError(try restored.validate())
        restored.sheet.duties = [CrewDuty(member: UUID(), hour: 4, role: .door)]
        XCTAssertThrowsError(try restored.validate())
    }
}
