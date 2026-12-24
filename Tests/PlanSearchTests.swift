import XCTest
@testable import nightclubmanager

@MainActor
final class PlanSearchTests: XCTestCase {
    func testLockedCrewAndInclusiveBoundaries() {
        var plan = RoomtonePlan()
        plan.doorCrew = 10
        plan.barCrew = 1
        var request = PlanSearchRequest(source: plan)
        request.useExistingTeam()
        request.fixed.insert(.floor)
        XCTAssertEqual(request.staffing(.door), 8...10)
        XCTAssertEqual(request.staffing(.bar), 1...3)
        XCTAssertEqual(request.allocations().count, 3)
        for option in request.allocations() {
            XCTAssertEqual(option.doorCrew + option.barCrew, 11)
            XCTAssertTrue(option.isValidForDesk)
        }
        request.freezeStaffing()
        XCTAssertEqual(request.allocations(), [plan])
    }

    func testExhaustiveCandidatesAreUniqueAndRespectBudget() async throws {
        let plan = RoomtonePlan()
        var request = PlanSearchRequest(source: plan)
        request.allowance = 0
        request.compareSideBar = true
        let result = try await PlanSearchResults.evaluate(request)
        XCTAssertEqual(result.excluded + result.setups.count + 1, request.allocations().count * request.serviceOptions().count)
        XCTAssertEqual(Set(result.setups.map(\.plan)).count, result.setups.count)
        XCTAssertTrue(result.setups.allSatisfy { $0.plan != plan && $0.cost <= NightCharges(plan).total })
        XCTAssertTrue(result.setups.allSatisfy { $0.edits > 0 && $0.plan.isValidForDesk })
        XCTAssertEqual(result.baseline.plan, plan)
    }

    func testWorstOutcomesAndMissedTargetsMatchAllTrials() async throws {
        var request = PlanSearchRequest(source: RoomtonePlan())
        request.freezeStaffing()
        request.useBusyNight()
        let results = try await PlanSearchResults.evaluate(request)
        XCTAssertEqual(request.scenarios().count, 4)
        for choice in results.setups {
            let outcomes = request.scenarios().map { $0.forecast(choice.plan) }
            XCTAssertEqual(choice.worst.mood, outcomes.map(\.satisfaction).min())
            XCTAssertEqual(choice.worst.wait, outcomes.map(\.waitMinutes).max())
            XCTAssertEqual(choice.worst.margin, outcomes.map(\.net).min())
            XCTAssertEqual(choice.failed.isEmpty, outcomes.allSatisfy(request.targets.meets))
            let relaxed = choice.worst.relaxed(request.targets)
            XCTAssertTrue(outcomes.allSatisfy(relaxed.meets))
        }
    }

    func testNoChangesSingleLimitAndFrontier() async throws {
        var request = PlanSearchRequest(source: RoomtonePlan())
        request.freezeStaffing()
        request.compareMenus = false
        let empty = try await PlanSearchResults.evaluate(request)
        XCTAssertTrue(empty.setups.isEmpty)
        request.compareMenus = true
        request.targets = TakeTargets(mood: 0, wait: 10000, margin: 25000, maxOutside: 1200)
        let misses = try await PlanSearchResults.evaluate(request)
        XCTAssertEqual(misses.failures(for: .margin), 3)
        XCTAssertEqual(misses.nearest(.margin)?.worst.margin, misses.setups.map { $0.worst.margin }.max())
        XCTAssertTrue(misses.costFrontier().isEmpty)
        request.targets.margin = -5000
        request.fixed = [.floor]
        let all = try await PlanSearchResults.evaluate(request)
        let efficient = all.costFrontier()
        XCTAssertFalse(efficient.isEmpty)
        for pair in zip(efficient, efficient.dropFirst()) {
            XCTAssertLessThan(pair.0.cost, pair.1.cost)
            XCTAssertLessThan(pair.0.worst.margin, pair.1.worst.margin)
        }
        XCTAssertEqual(all.bestByMenu(.line).count, 4)
        XCTAssertEqual(all.ranked(by: .spend, onlyPassing: true, pins: [0]).map(\.id), [0])
    }
}
