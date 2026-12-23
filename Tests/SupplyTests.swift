import XCTest
@testable import nightclubmanager

final class SupplyTests: XCTestCase {
    func testFreshShelvesAndDefaultOrder() throws {
        var book = SupplyBook()
        let plan = RoomtonePlan()
        let demand = book.demand(for: plan)
        let empty = SupplyService(demand: demand, opening: book.balance)
        XCTAssertEqual(empty.filled, 0)
        XCTAssertFalse(empty.coverage().eligible)
        XCTAssertThrowsError(try book.finish(empty, plan: plan))
        let order = SupplyOrderMethod.reserve.build(for: demand, book: book)
        XCTAssertTrue(order.cost <= book.budget * 100)
        try book.receive(order)
        let loaded = SupplyService(demand: demand, opening: book.balance)
        XCTAssertEqual(loaded.filled, 389)
        XCTAssertEqual(loaded.missed, 0)
        XCTAssertEqual(loaded.used, demand.needed)
        XCTAssertEqual(loaded.coverage().plan.stock, loaded.filled)
        XCTAssertNotNil(loaded.coverage().deskMargin())
        XCTAssertEqual(book.balance, order.cases.unpacked())
        try book.finish(loaded, plan: plan)
        XCTAssertEqual(book.balance, loaded.remaining)
        XCTAssertThrowsError(try book.finish(loaded, plan: plan))
        XCTAssertEqual(book.weightedFill(), 100)
        XCTAssertEqual(book.netAfterLosses(), loaded.contribution())
        try book.validate()
    }

    func testMenuCyclesAndHourlyPrepAddUp() throws {
        for style in RoomtoneBar.allCases {
            var plan = RoomtonePlan()
            plan.bar = style
            plan.stock = 40
            let mix = SupplyMix.standard(style)
            let cycle = mix.cycle()
            XCTAssertEqual(cycle.count, mix.total)
            XCTAssertEqual(SupplyDemand.counts(0..<cycle.count, pattern: cycle), mix.weights)
            let demand = SupplyDemand(plan: plan, mix: mix)
            var usage: SupplyUnits = [:]
            for slot in demand.hours.indices { usage.add(demand.hourSheet(slot)) }
            XCTAssertEqual(usage, demand.needed)
            let service = SupplyService(demand: demand, opening: usage)
            XCTAssertTrue(service.remaining.isEmpty)
            XCTAssertEqual(service.substitutes, 0)
            XCTAssertGreaterThan(service.filled, plan.stock)
            XCTAssertEqual(service.report.map(\.slot.serves), service.report.map(\.filled))
            XCTAssertEqual(service.stockAfter(plan.durationHours - 1), service.remaining)
        }
    }

    func testFallbackPreservesServingsAndNeverPartiallyChargesARecipe() throws {
        let plan = RoomtonePlan()
        var book = SupplyBook()
        let demand = book.demand(for: plan)
        let opening = SupplyDrink.cloud.batch(demand.forecast.barServes)
        var trial = opening
        XCTAssertFalse(trial.take(SupplyDrink.lime.recipe))
        XCTAssertEqual(trial, opening)
        try book.recount(from: [:], to: opening)
        let switched = SupplyService(demand: demand, opening: opening)
        XCTAssertGreaterThan(switched.substitutes, 0)
        XCTAssertEqual(switched.filled, switched.sold(.cloud))
        XCTAssertEqual(switched.remaining, [:])
        var exact = demand.mix
        exact.fallback = .none
        try book.save(exact, for: plan.bar)
        XCTAssertThrowsError(try book.finish(switched, plan: plan))
        let strict = SupplyService(demand: book.demand(for: plan), opening: opening)
        XCTAssertEqual(strict.missed, switched.substitutes)
        XCTAssertEqual(strict.substitutes, 0)
        try book.finish(strict, plan: plan)
        try book.validate()
    }

    func testFairPatternAndMenuLimits() throws {
        var mix = SupplyMix(weights: [.breeze: 1])
        mix.setWeight(0, for: .breeze)
        XCTAssertEqual(mix.drinks, [.breeze])
        mix.setWeight(11, for: .lime)
        XCTAssertEqual(mix.weights[.lime], 10)
        mix.setWeight(3, for: .sunset)
        mix.fallback = .thrift
        XCTAssertEqual(mix.alternatives(for: .sunset), [.sunset, .lime, .breeze])
        let repeated = Array(repeating: mix.cycle(), count: 4).flatMap { $0 }
        let expected = Dictionary(grouping: repeated[3..<39], by: { $0 }).mapValues(\.count)
        XCTAssertEqual(SupplyDemand.counts(3..<39, pattern: mix.cycle()), expected)
        XCTAssertThrowsError(try SupplyMix(weights: [:]).validate())
        XCTAssertThrowsError(try SupplyMix(weights: [.cloud: Int.max]).validate())
    }

    func testAffordablePacksMaximizeUninterruptedService() {
        var book = SupplyBook()
        let demand = book.demand(for: RoomtonePlan())
        for limit in [0, 25, 50, 100, 1000] {
            book.budget = limit
            let order = SupplyOrderMethod.affordable.build(for: demand, book: book)
            let supplied = order.cases.unpacked()
            XCTAssertLessThanOrEqual(order.cost, limit * 100)
            var expected: SupplyUnits = [:]
            for i in 0..<demand.forecast.barServes {
                expected.add(demand.pattern[i % demand.pattern.count].recipe)
                if expected.caseOrder().unpacked().cost() > limit * 100 { break }
                XCTAssertTrue(supplied.shortfall(against: expected).isEmpty)
            }
        }
    }

    func testStockValidationRejectsOverflowAndNoOpWithoutPosting() throws {
        var book = SupplyBook()
        try book.recount(from: [:], to: [.ice: 25_000])
        let saved = book
        XCTAssertThrowsError(try book.receive(SupplyOrder(cases: [.ice: 1])))
        XCTAssertThrowsError(try book.receive(SupplyOrder(cases: [.tea: 1000])))
        XCTAssertThrowsError(try book.receive(SupplyOrder(cases: [.glass: Int.max])))
        XCTAssertThrowsError(try book.recount(from: book.balance, to: book.balance))
        XCTAssertThrowsError(try book.discard([.glass: 1], reason: .spill))
        XCTAssertEqual(book, saved)
    }

    func testCountsDistinguishZeroFromBlankAndRejectStaleInput() throws {
        var book = SupplyBook()
        try book.recount(from: [:], to: [.tea: 70, .ice: 20])
        var counts = SupplyCountSheet(mode: .count, opening: book.balance)
        counts.fields = [.tea: "0", .ice: "", .mint: "2.5"]
        XCTAssertEqual(counts.invalidItems(), [.mint])
        XCTAssertThrowsError(try counts.applied(to: book))
        counts.fields[.mint] = ""
        book = try counts.applied(to: book)
        XCTAssertEqual(book.balance, [.ice: 20])
        XCTAssertThrowsError(try counts.applied(to: book))
        var loss = SupplyCountSheet(mode: .waste, opening: book.balance)
        loss.fields[.ice] = "21"
        XCTAssertThrowsError(try loss.applied(to: book))
        loss.fields[.ice] = "3"
        book = try loss.applied(to: book)
        XCTAssertEqual(book.balance[.ice], 17)
        XCTAssertEqual(book.wasteByCause().first?.1, 12)
        XCTAssertEqual(book.turnover(of: .ice).lost, 3)
    }

    func testRolloverAndClockRollbackPreserveReplay() throws {
        var book = SupplyBook()
        let plan = RoomtonePlan()
        for i in 0..<40 {
            try book.receive(.init(cases: [.tea: 1]), at: Date(timeIntervalSince1970: Double(40 - i)))
        }
        let demand = book.demand(for: plan)
        try book.receive(SupplyOrderMethod.exact.build(for: demand, book: book))
        let service = SupplyService(demand: demand, opening: book.balance)
        try book.finish(service, plan: plan)
        try book.validate()
        let data = try JSONEncoder().encode(book)
        let restored = try JSONDecoder().decode(SupplyBook.self, from: data)
        XCTAssertEqual(book, restored)
        XCTAssertEqual(restored.entries.count, 32)
        XCTAssertEqual(restored.checkpoint[.tea], 160)
        let entry = try XCTUnwrap(restored.activity(kind: .service, text: plan.title).first)
        let replay = try XCTUnwrap(entry.ticket).replay(from: restored.priorBalance(for: entry))
        XCTAssertEqual(replay.remaining, book.balance)
        XCTAssertEqual(restored.recentPar(last: 5), service.used)
        XCTAssertEqual(restored.popularDrinks().reduce(0) { $0 + $1.1 }, service.filled)
        XCTAssertEqual(SupplyPerformance.grouped(book.entries).first?.proceeds, service.contribution())
    }

    func testTamperedReceiptFailsEvenIfDebitsBalance() throws {
        var book = SupplyBook()
        let plan = RoomtonePlan()
        let demand = book.demand(for: plan)
        try book.receive(SupplyOrderMethod.exact.build(for: demand, book: book))
        try book.finish(SupplyService(demand: demand, opening: book.balance), plan: plan)
        let data = try JSONEncoder().encode(book)
        let text = String(decoding: data, as: UTF8.self)
        let forged = text.replacingOccurrences(of: "\"swaps\":0", with: "\"swaps\":1")
        XCTAssertNotEqual(text, forged)
        let imported = try JSONDecoder().decode(SupplyBook.self, from: Data(forged.utf8))
        XCTAssertThrowsError(try imported.validate())
    }

    func testCoverageOffersReflectLimitsAndNeverEditTheDesk() throws {
        var plan = RoomtonePlan()
        plan.barCrew = 12
        plan.stock = 250
        var book = SupplyBook()
        let demand = book.demand(for: plan)
        try book.receive(SupplyOrderMethod.exact.build(for: demand, book: book))
        XCTAssertEqual(demand.staffingOptions(shelf: book.balance).map(\.plan.barCrew), [10, 11, 12])
        XCTAssertEqual(book.menuOptions(for: plan).map(\.plan.bar), RoomtoneBar.allCases)
        XCTAssertEqual(plan.stock, 250)
    }
}
