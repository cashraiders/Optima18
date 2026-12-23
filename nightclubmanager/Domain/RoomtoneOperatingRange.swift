import Foundation

/// A change to one selected crowd or disruption need not rerun this sweep.
/// Both axes are sampled exhaustively for the requested adjustment.
nonisolated struct RoomtoneSweepRequest: Equatable, Sendable {
    let plan: RoomtonePlan
    let response: RoomtoneResponse
}

/// Local descriptive analysis of scenario coverage. Every combination has
/// equal weight. Counts describe sensitivity, not empirical probabilities.
nonisolated struct RoomtoneOperatingRange: Equatable, Sendable {
    struct Counts: Equatable, Sendable {
        private(set) var manageableWait = 0
        private(set) var strongMood = 0
        private(set) var costCovered = 0
        private(set) var allTargets = 0

        mutating func observe(_ forecast: RoomtoneForecast) {
            let timely = forecast.waitMinutes <= 15
            let happy = forecast.satisfaction >= 80
            let covered = forecast.net >= 0
            if timely { manageableWait += 1 }
            if happy { strongMood += 1 }
            if covered { costCovered += 1 }
            if timely && happy && covered { allTargets += 1 }
        }
    }

    let request: RoomtoneSweepRequest
    private(set) var baseline = Counts()
    private(set) var revised = Counts()
    private(set) var trials = 0

    /// A full comparison evaluates up to 180 trajectories. The result is a
    /// value snapshot, so the task retains neither the view nor the studio.
    @concurrent static func evaluate(_ request: RoomtoneSweepRequest) async -> Self? {
        var summary = Self(request: request)
        let revisedPlan = request.response.adaptPlan(request.plan)
        let unchanged = revisedPlan == request.plan
        for demand in RoomtoneDemand.allCases {
            guard !Task.isCancelled else { return nil }
            for constraint in RoomtoneFriction.allCases {
                let inputs = demand.conditions(with: constraint)
                let current = RoomtoneProjection.calculate(request.plan, under: inputs)
                let updated = unchanged ? current : RoomtoneProjection.calculate(revisedPlan, under: inputs)
                summary.trials += 1
                summary.baseline.observe(current)
                summary.revised.observe(updated)
            }
        }
        return summary
    }
}
