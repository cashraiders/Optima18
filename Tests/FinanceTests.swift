import XCTest
@testable import nightclubmanager

@MainActor
final class FinanceTests: XCTestCase {
    let plan = RoomtonePlan()

    func testDefaultForecastMatchesDeskAcrossMenusAndAttendance() {
        for menu in RoomtoneBar.allCases {
            for attendance in [40, 320, 1_200] {
                var night = plan
                night.bar = menu
                night.expectedGuests = attendance
                let base = RoomtoneProjection.calculate(night)
                let outlook = FinanceForecast(plan: night, budget: FinanceBudget())
                XCTAssertEqual(outlook.totals.net, base.net * 100)
                XCTAssertEqual(outlook.timeline().last?.cumulative, base.net * 100)
                XCTAssertEqual(outlook.guests, base.hours.reduce(0) { $0 + $1.admitted })
                XCTAssertEqual(outlook.workingCapital(), NightCharges(night).total * 100)
            }
        }
    }

    func testCentInputRejectsPrecisionLossAndOutOfBoundsValues() {
        XCTAssertEqual(ClubMoney.parse(" 5,1 "), 510)
        XCTAssertEqual(ClubMoney.parse("55.09"), 5_509)
        for value in ["", "1000000", "999999.999", "5.5.0", "9e2", "-6", "+3", "0.", "inf", "1,000"] {
            XCTAssertNil(ClubMoney.parse(value))
        }
        for amount in [0, 1, 200, 755, ClubMoney.maximum] {
            XCTAssertEqual(ClubMoney.parse(ClubMoney.input(amount)), amount)
        }
    }

    func testTiersConserveReceiptsAndFeesAcrossHourBoundaries() throws {
        var budget = FinanceBudget(feePercent: 13)
        try budget.save(FinanceTier(name: "Guest", quantity: 36, price: 717, discount: 100))
        try budget.save(FinanceTier(name: "Friends", quantity: 90, price: 755, discount: 15))
        try budget.save(FinanceExtra(name: "Transport", category: .otherCost, basis: .hour, rate: 3_900))
        try budget.save(FinanceExtra(name: "Partner", category: .partners, basis: .guest, rate: 45))
        try budget.save(FinanceExtra(name: "Garnish", category: .supplies, basis: .drink, rate: 30))
        try budget.save(FinanceExtra(name: "Posters", category: .promotion, rate: 5_001))
        let report = FinanceForecast(plan: plan, budget: budget)
        let slice = budget.tickets(from: 30, count: 100)
        XCTAssertEqual(slice.map(\.sold), [6, 90, 4])
        XCTAssertEqual(slice[1].price, 642)
        XCTAssertEqual(slice[1].fees, 90 * 83)
        XCTAssertEqual(report.batches.reduce(0) { $0 + $1.sold }, report.guests)
        XCTAssertEqual(report.timeline().last?.cumulative, report.totals.net)
        XCTAssertEqual(report.openingBalance(), -NightCharges(plan).total * 100 - 5_001)
        XCTAssertEqual(report.timeline().reduce(0) { $0 + $1.serves }, report.model.barServes)
    }

    func testDuplicateTierAndInvalidExtraAreAtomic() throws {
        var budget = FinanceBudget()
        try budget.save(FinanceTier(name: "Early"))
        let old = budget
        XCTAssertThrowsError(try budget.save(FinanceTier(name: " early ")))
        XCTAssertThrowsError(try budget.save(FinanceExtra(name: "Drop", category: .drop, rate: 2)))
        XCTAssertThrowsError(try budget.save(FinanceTier(name: "Other", price: -1)))
        XCTAssertEqual(budget, old)
    }

    func testMinimumWalkUpRateRoundsToFirstQualifyingCent() throws {
        let budget = FinanceBudget(feePercent: 27)
        let report = FinanceForecast(plan: plan, budget: budget)
        let target = 500_000
        let price = try XCTUnwrap(report.requiredRate(for: target))
        XCTAssertGreaterThan(price, 0)
        XCTAssertGreaterThanOrEqual(report.withBudget(budget.priced(at: price)).totals.net, target)
        XCTAssertLessThan(report.withBudget(budget.priced(at: price - 1)).totals.net, target)
        let noWalkUps = FinanceBudget(tiers: [FinanceTier(name: "All", quantity: 1_200, price: 0)])
        XCTAssertNil(report.withBudget(noWalkUps).requiredRate(for: target))
        XCTAssertNil(report.withBudget(FinanceBudget(feePercent: 100)).requiredRate(for: target))
        XCTAssertNil(report.withBudget(FinanceBudget(barPrice: 0)).requiredServes(for: target))
    }

    func testStressCasesUseRehearsalEngineWithoutMutatingSource() {
        let original = FinanceForecast(plan: plan, budget: FinanceBudget())
        let empty = FinanceStress(supply: 0, premium: -25)
        let report = empty.calculate(original)
        XCTAssertEqual(report.model.barServes, 0)
        XCTAssertEqual(report.budget.doorPrice, 0)
        XCTAssertEqual(original.budget, FinanceBudget())
        XCTAssertEqual(FinanceStress().turnoutCurve(original).first(where: { $0.0 == 100 })?.1, original.totals.net)
    }

    func testReversalPairsAreLockedAndNetToZero() throws {
        let original = FinanceEntry(name: "Door", amount: 8_000)
        var book = FinanceBook()
        try book.record(original)
        XCTAssertEqual(book.actual().net, 8_000)
        try book.reverse(original)
        XCTAssertEqual(book.actual().net, 0)
        XCTAssertEqual(book.actual().sales, 0)
        let reversed = try XCTUnwrap(book.ledger.last)
        XCTAssertEqual(reversed.reversalOf, original.id)
        XCTAssertThrowsError(try book.reverse(original))
        XCTAssertThrowsError(try book.reverse(reversed))
        XCTAssertThrowsError(try book.record(original, replacing: original))
        XCTAssertEqual(FinanceQuery(status: .reversed).results(book.ledger).count, 2)
        book.ledger[1].amount += 1
        XCTAssertThrowsError(try book.validate())
    }

    func testPendingSelectionAndStalePost() throws {
        var book = FinanceBook()
        let posted = FinanceEntry(name: "Print", category: .promotion, amount: 500)
        let item = FinanceEntry(name: "Late sale", account: .card, category: .bar, amount: 850, pending: true)
        try book.recordBatch([posted, item])
        XCTAssertEqual(book.actual().net, -500)
        XCTAssertEqual(book.actual(includePending: true).net, 350)
        XCTAssertThrowsError(try book.settle([posted.id, item.id]))
        XCTAssertEqual(book.ledger.last, item)
        XCTAssertEqual(FinanceQuery(search: "card LATE", status: .pending).results(book.ledger), [item])
        try book.settle([item.id])
        XCTAssertEqual(book.actual(.card).net, 850)
        XCTAssertThrowsError(try book.discard(item))
        XCTAssertEqual(book.postedHours(plan).last?.cumulative, 350)
    }

    func testBatchSaleAndDrawerReconciliation() throws {
        var book = FinanceBook(budget: FinanceBudget(feePercent: 4))
        let sale = FinanceSale(quantity: 3, payment: .split, card: 2_500, tendered: 2_000)
        let rows = try sale.journalEntries(plan: plan, budget: book.budget)
        XCTAssertEqual(rows.map { $0.signed() }, [1_100, 2_500, -144])
        XCTAssertEqual(try sale.change(3_600), 900)
        try book.recordBatch(rows)
        try book.record(FinanceEntry(name: "Drop", category: .drop, amount: 500))
        book.till.opening = 100
        book.till.retain = 300
        XCTAssertEqual(book.actual().net, 3_456)
        XCTAssertEqual(book.till.expected(book.actual(.cash)), 700)
        XCTAssertNil(book.till.variance(book.actual(.cash)))
        book.till.enter(1, for: 500)
        book.till.enter(2, for: 100)
        XCTAssertEqual(book.till.variance(book.actual(.cash)), 0)
        XCTAssertEqual(book.till.deposit(), 400)
        try book.validate()
        book.till.clear()
        XCTAssertNil(book.till.deposit())
    }

    func testInvalidGroupSalesRejected() {
        let budget = FinanceBudget()
        let sales = [FinanceSale(quantity: 0), FinanceSale(payment: .split, card: 1_200),
                     FinanceSale(tendered: 1_199), FinanceSale(product: .tier(UUID()))]
        for sale in sales { XCTAssertThrowsError(try sale.journalEntries(plan: plan, budget: budget)) }
    }

    func testStagingUsesBaseCostsOnceAndIgnoresVariableExtras() throws {
        var book = FinanceBook()
        try book.budget.save(FinanceExtra(name: "Rent", category: .room, rate: 18_000))
        try book.budget.save(FinanceExtra(name: "Cups", category: .supplies, basis: .drink, rate: 5))
        let ids = Set(book.availableCharges(plan).map(\.id))
        try book.stageCharges(ids, plan: plan, account: .bank, hour: -1)
        XCTAssertEqual(book.actual().costs, 0)
        XCTAssertEqual(book.actual(includePending: true).costs, NightCharges(plan).total * 100 + 18_000)
        XCTAssertTrue(book.availableCharges(plan).isEmpty)
        let initial = book
        XCTAssertThrowsError(try book.stageCharges(ids, plan: plan, account: .bank, hour: -1))
        XCTAssertEqual(initial, book)
        try book.settle(Set(book.ledger.map(\.id)))
        let original = try XCTUnwrap(book.ledger.first)
        try book.reverse(original)
        XCTAssertEqual(book.availableCharges(plan).count, 1)
    }

    func testSplitReservesLossesAndRounding() throws {
        var split = FinanceSplit(reserve: 1_000)
        for name in ["A", "B", "C"] { try split.save(FinancePartner(name: name)) }
        split.equalize()
        XCTAssertEqual(split.partners.map(\.percent), [34, 33, 33])
        XCTAssertEqual(split.payouts(1_002).map(\.cents), [1, 1, 0])
        XCTAssertEqual(split.house(-80), -80)
        XCTAssertEqual(split.house(1_002), 1_000)
        XCTAssertThrowsError(try split.save(FinancePartner(name: "Extra")))
        for value in 995...1_105 {
            XCTAssertEqual(split.house(value) + split.payouts(value).reduce(0) { $0 + $1.cents }, value)
        }
    }

    func testCloseoutsRequireCountAndKeepFiguresAfterCorrection() throws {
        var book = FinanceBook()
        let sale = FinanceEntry(name: "Door", amount: 1_200)
        try book.record(sale)
        XCTAssertThrowsError(try book.reading(name: "Close", plan: plan))
        book.till.enter(12, for: 100)
        let reading = try book.reading(name: "Close", plan: plan)
        try book.saveCloseout(reading, plan: plan)
        try book.reverse(sale)
        XCTAssertEqual(book.actual().net, 0)
        XCTAssertEqual(book.history.first?.net, 1_200)
        XCTAssertThrowsError(try book.saveCloseout(reading, plan: plan))
        try book.capture("Original")
        let bytes = try JSONEncoder().encode(book)
        let restored = try JSONDecoder().decode(FinanceBook.self, from: bytes)
        try restored.validate()
        XCTAssertEqual(restored, book)
    }

    func testCSVNeutralizesFormulaLabelsAndRetainsSignedAmounts() throws {
        let item = FinanceEntry(name: "=Check \"extra\",1", category: .fee, amount: 13)
        let report = FinanceReport(plan: plan, book: FinanceBook())
        let text = try XCTUnwrap(String(data: report.journal([item]).bytes, encoding: .utf8))
        XCTAssertTrue(text.contains("\"'=Check \"\"extra\"\",1\""))
        XCTAssertTrue(text.contains(",Posted,-13,"))
    }

    func testImportLimitsAndAtomicBatchFailure() throws {
        var book = FinanceBook()
        let sales = (0..<399).map { FinanceEntry(name: "Sale \($0)", amount: 100) }
        try book.recordBatch(sales)
        let original = book
        XCTAssertThrowsError(try book.recordBatch([FinanceEntry(name: "A", amount: 100), FinanceEntry(name: "B", amount: 50)]))
        XCTAssertEqual(book, original)
        book.till.enter(Int.max, for: 1)
        XCTAssertThrowsError(try book.validate())
        book.till.clear()
        book.ledger[0].amount = Int.max
        XCTAssertThrowsError(try book.validate())
    }

    func testReconciliationHonorsCutoffAndValidatesMatchAtCommit() throws {
        let early = FinanceEntry(name: "Tickets", account: .card, amount: 800, hour: 0, pending: true)
        let extra = FinanceEntry(name: "Bar", account: .card, category: .bar, amount: 200, hour: 1, pending: true)
        let late = FinanceEntry(name: "Outside cutoff", account: .card, amount: 1_000, hour: 3, pending: true)
        let bank = FinanceEntry(name: "Other account", account: .bank, amount: 1_000, pending: true)
        let fee = FinanceEntry(name: "Fees", account: .card, category: .fee, amount: 10)
        var book = FinanceBook(ledger: [early, extra, late, bank, fee])
        let statement = FinanceStatement(through: 1, credits: 1_000, debits: 10)
        let credits = statement.breakdown(book.ledger, direction: .credits)
        XCTAssertEqual(credits.suggestions(), [[early, extra]])
        XCTAssertEqual(statement.breakdown(book.ledger, direction: .debits).gap, 0)
        XCTAssertThrowsError(try book.confirmMatch([bank], statement: statement, direction: .credits))
        try book.confirmMatch([early, extra], statement: statement, direction: .credits)
        XCTAssertEqual(statement.breakdown(book.ledger, direction: .credits).gap, 0)
        XCTAssertThrowsError(try book.confirmMatch([early, extra], statement: statement, direction: .credits))
        XCTAssertEqual(book.actual(.card).net, 990)
        try book.reverse(fee)
        XCTAssertEqual(statement.breakdown(book.ledger, direction: .credits).gap, -10)
    }

    func testMatchesAreBoundedAndNeverReuseAnEntry() {
        let rows = (0..<80).map { FinanceEntry(name: "Item \($0)", account: .card, amount: 50, pending: true) }
        let difference = FinanceStatement(credits: 100).breakdown(rows, direction: .credits)
        XCTAssertEqual(difference.suggestions().count, 6)
        for pair in difference.suggestions() { XCTAssertEqual(Set(pair.map(\.id)).count, 2) }
    }
}
