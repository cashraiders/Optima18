import XCTest
@testable import nightclubmanager

@MainActor
final class TakeInsightsTests: XCTestCase {
    private func run(_ plan: RoomtonePlan, offset: Int = 0) -> RoomtoneRun {
        RoomtoneRun(id: UUID(), date: Date(timeIntervalSince1970: Double(offset)), plan: plan,
                    forecast: RoomtoneProjection.calculate(plan))
    }

    func testRollingBalancesAndWaitsAgreeWithTheProjection() throws {
        for menu in RoomtoneBar.allCases {
            for length in [3, 10] {
                var plan = RoomtonePlan()
                plan.durationHours = length
                plan.expectedGuests = 900
                plan.stock = 115
                plan.bar = menu
                plan.doorCrew = 2
                let forecast = RoomtoneProjection.calculate(plan)
                let series = HourProfile(plan: plan, forecast: forecast)
                XCTAssertEqual(series.openingCost, NightCharges(plan).total)
                XCTAssertEqual(series.rows.last?.balance, forecast.net)
                XCTAssertEqual(series.rows.last?.stock, plan.stock - forecast.barServes)
                XCTAssertEqual(series.rows.last?.outside, plan.expectedGuests - TakeMeasure.admissions(forecast))
                XCTAssertEqual(series.extreme(.queue, high: true)?.hour.queue, forecast.maxQueue)
                let busiest = try XCTUnwrap(series.busiestWindow(width: 2))
                let peak = zip(forecast.hours, forecast.hours.dropFirst()).map { $0.arrivals + $1.arrivals }.max()
                XCTAssertEqual(busiest.reduce(0) { $0 + $1.hour.arrivals }, peak)
                XCTAssertNil(series.busiestWindow(width: length + 1))
            }
        }
    }

    func testDeliveryShortfallIsReflectedInRemainingStock() {
        let plan = RoomtonePlan()
        let conditions = RoomtoneDemand.quietBar.conditions(with: .partialDelivery)
        let forecast = RoomtoneProjection.calculate(plan, under: conditions)
        let profile = HourProfile(plan: plan, forecast: forecast, conditions: conditions)
        XCTAssertEqual(profile.rows.last?.stock, Int(Double(plan.stock) * 0.65) - forecast.barServes)
    }

    func testPercentilesTiesAndOutliers() throws {
        XCTAssertNil(TakeDistribution([]))
        XCTAssertNil(TakeDistribution([3, .infinity]))
        let sample = try XCTUnwrap(TakeDistribution([8, 1, 3, 2]))
        XCTAssertEqual(sample.quantile(0.5), 2.5)
        XCTAssertEqual(sample.quantile(0.25), 1.75)
        XCTAssertEqual(sample.histogram().reduce(0) { $0 + $1.count }, 4)
        let same = try XCTUnwrap(TakeDistribution([7, 7, 7, 7]))
        XCTAssertEqual(same.histogram().map(\.count), [4])
        XCTAssertEqual(same.rank(of: 7), 50)
        XCTAssertEqual(same.deviation(), 0)
        let skew = try XCTUnwrap(TakeDistribution([2, 2, 2, 3, 60]))
        XCTAssertTrue(skew.outlier(60))
        XCTAssertFalse(skew.outlier(3))
    }

    func testFilterDeduplicatesUsingNewestAndOrdersByInsertion() {
        var plan = RoomtonePlan()
        let first = run(plan, offset: 25)
        let repeatRun = run(plan, offset: 5)
        plan.expectedGuests = 1000
        let changed = run(plan, offset: 1)
        let runs = [changed, repeatRun, first]
        var filter = TakeFilter()
        filter.term = "orbIt house"
        filter.distinct = true
        XCTAssertEqual(filter.samples(runs, targets: .init()), [repeatRun, changed])
        filter.maximum = 500
        XCTAssertEqual(filter.samples(runs, targets: .init()), [repeatRun])
        filter.setStart(Date(timeIntervalSince1970: 100_000))
        XCTAssertEqual(filter.samples(runs, targets: .init()), [])
        filter.setEnd(Date(timeIntervalSince1970: 5))
        XCTAssertEqual(filter.samples(runs, targets: .init()), [repeatRun])
    }

    func testGroupsAveragesCorrelationsAndTrend() throws {
        let samples = [80, 120, 180, 260].map { guests -> RoomtoneRun in
            var plan = RoomtonePlan()
            plan.doorCrew = 10
            plan.expectedGuests = guests
            plan.theme = guests < 150 ? .disco : .listening
            return run(plan)
        }
        let cohort = TakeCohort(id: "All", runs: samples)
        XCTAssertEqual(cohort.movingAverage(.entry, width: 2), [80, 100, 150, 220])
        XCTAssertEqual(cohort.average(.entry), 160)
        XCTAssertEqual(try XCTUnwrap(cohort.correlation(.entry, .entry)), 1, accuracy: 1e-8)
        XCTAssertNil(cohort.correlation(.wages, .entry))
        XCTAssertEqual(TakeGroup.theme.groups(samples, by: .entry).map(\.id), ["Listening session", "Disco social"])
    }

    func testClockComparisonMatchesAcrossMidnightAndReconcilesMargin() {
        let before = run(RoomtonePlan())
        var plan = before.plan
        plan.bar = .fullMenu
        plan.openingHour = 0
        plan.durationHours = 5
        plan.doorCrew = 2
        let after = run(plan)
        let pair = TakeDifference(reference: before, run: after)
        XCTAssertEqual(pair.hourPairs(wallTime: false).count, 5)
        XCTAssertEqual(pair.hourPairs(wallTime: true).count, 4)
        XCTAssertEqual(pair.hourPairs(wallTime: true).first?.0.id, 2)
        XCTAssertEqual(pair.bridge().reduce(0) { $0 + $1.1 }, after.forecast.net - before.forecast.net)
    }

    func testExportEscapesTextAndOmitsPlanNamesInGroupSummary() throws {
        var plan = RoomtonePlan()
        plan.title = "=A1,\"Test\""
        let cohort = TakeCohort(id: "All", runs: [run(plan)])
        for scope in RoomCSVDocument.TakeScope.allCases {
            let csv = RoomCSVDocument(cohort: cohort, scope: scope, targets: .init(), group: .menu, measure: .margin)
            let data = try XCTUnwrap(String(data: csv.bytes, encoding: .utf8))
            XCTAssertEqual(data.components(separatedBy: "\r\n").count, scope == .hours ? 8 : 3)
            XCTAssertEqual(data.contains("\"'=A1,\"\"Test\"\"\""), scope != .groups)
        }
    }
}
