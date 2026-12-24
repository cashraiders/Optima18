import Foundation

nonisolated enum SearchRanking: String, CaseIterable, Identifiable {
    case net = "Highest margin", mood = "Best mood", line = "Shortest wait"
    case spend = "Lowest opening cost", changes = "Fewest changes"
    var id: Self { self }

    func priority(_ setup: SearchSetup) -> Int {
        switch self {
        case .net: -setup.worst.margin
        case .mood: -setup.worst.mood
        case .line: setup.worst.wait
        case .spend: setup.cost
        case .changes: setup.edits
        }
    }

    /// Keep a strict, stable ordering when two service menus produce the
    /// same forecast. Meeting more targets always takes precedence.
    func precedes(_ a: SearchSetup, _ b: SearchSetup) -> Bool {
        if a.failed.count != b.failed.count { return a.failed.count < b.failed.count }
        if priority(a) != priority(b) { return priority(a) < priority(b) }
        if a.worst.margin != b.worst.margin { return a.worst.margin > b.worst.margin }
        if a.edits != b.edits { return a.edits < b.edits }
        return a.id < b.id
    }

    func score(_ setup: SearchSetup) -> String {
        switch self {
        case .net: shiftMoney(setup.worst.margin)
        case .mood: "\(setup.worst.mood)% mood"
        case .line: "\(setup.worst.wait) min wait"
        case .spend: shiftMoney(setup.cost) + " to open"
        case .changes: "\(setup.edits) changed fields"
        }
    }
}

nonisolated struct PlanSearchResults: Sendable {
    let request: PlanSearchRequest
    let baseline: SearchSetup
    let setups: [SearchSetup]
    let excluded: Int
    let passing: Int

    @concurrent static func evaluate(_ request: PlanSearchRequest) async throws -> Self {
        guard request.source.isValidForDesk, request.allowance >= 0 else { throw OperationsIssue.invalidPlan }
        let options = request.serviceOptions()
        let scenarios = request.scenarios()
        let base = SearchSetup(id: -1, plan: request.source, request: request, scenarios: scenarios)
        var excluded = 0, passing = 0
        var results = [SearchSetup]()
        for team in request.allocations() {
            for option in options {
                try Task.checkCancellation()
                let next = option.apply(to: team)
                guard next != request.source else { continue }
                if NightCharges(next).total - base.cost > request.allowance {
                    excluded += 1
                    continue
                }
                let setup = SearchSetup(id: results.count, plan: next, request: request, scenarios: scenarios)
                results.append(setup)
                if setup.failed.isEmpty { passing += 1 }
            }
        }
        try Task.checkCancellation()
        return Self(request: request, baseline: base, setups: results, excluded: excluded, passing: passing)
    }

    func ranked(by preference: SearchRanking, onlyPassing: Bool, pins: Set<Int>? = nil) -> [SearchSetup] {
        setups.filter { item in
            (!onlyPassing || item.failed.isEmpty) && (pins?.contains(item.id) ?? true)
        }.sorted(by: preference.precedes)
    }

    func failures(for limit: SearchLimit) -> Int {
        setups.count { $0.failed.contains(limit) }
    }

    func nearest(_ limit: SearchLimit) -> SearchSetup? {
        setups.filter { $0.failed == [limit] }.min {
            let a = limit.excess($0.worst, request.targets)
            let b = limit.excess($1.worst, request.targets)
            return a == b ? SearchRanking.net.precedes($0, $1) : a < b
        }
    }

    func bestByMenu(_ preference: SearchRanking) -> [SearchSetup] {
        let groups = Dictionary(grouping: setups, by: \.plan.bar)
        return RoomtoneBar.allCases.compactMap { groups[$0]?.min(by: preference.precedes) }
    }

    /// At each payroll level keep the strongest passing margin, then remove
    /// entries that can be equalled or beaten with a lower opening cost.
    func costFrontier() -> [SearchSetup] {
        let eligible = ranked(by: .spend, onlyPassing: true)
        var best = Int.min
        return eligible.filter { candidate in
            guard candidate.worst.margin > best else { return false }
            best = candidate.worst.margin
            return true
        }
    }

    func explanation() -> String {
        if setups.isEmpty {
            return excluded > 0 ? "All changes exceed the spending allowance. Raise it or allow staff reassignments."
                : "All inputs are fixed. Enable a menu, arrival or crew change."
        }
        if passing == 0 { return "No change met every target. Check the closest alternatives before adjusting the limits." }
        return "\(passing) changes met every target in all \(request.scenarios().count) conditions."
    }

    func shortlist(_ pins: Set<Int>, order: SearchRanking) -> String {
        let list = ranked(by: order, onlyPassing: false, pins: pins)
        let notes = list.enumerated().map { index, setup in
            "\(index + 1). \(setup.setupLabel())\n\(setup.worst.synopsis()) · opening cost \(shiftMoney(setup.cost))"
        }
        return ([request.source.title, "Shortlist · " + order.rawValue, request.targets.summary()] + notes).joined(separator: "\n\n")
    }
}
