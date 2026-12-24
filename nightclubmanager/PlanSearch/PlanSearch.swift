import Foundation

/// Search choices are deliberately bounded. With all switches on the largest
/// search covers 5³ crew allocations × 4 menus × 4 waves × 2 side-bar states.
nonisolated struct PlanSearchRequest: Equatable, Sendable {
    let source: RoomtonePlan
    var radius = 1
    var fixed = Set<CrewRole>()
    var keepTeamSize = false
    var allowCuts = true
    var compareMenus = true
    var compareWaves = false
    var compareSideBar = false
    var allowance = 300
    var targets = TakeTargets()
    var demand = RoomtoneDemand.billed
    var friction = RoomtoneFriction.standard

    func staffing(_ role: CrewRole) -> ClosedRange<Int> {
        let baseline = role.staffing(in: source)
        guard !fixed.contains(role) else { return baseline...baseline }
        let range = max(0, min(radius, 2))
        let limit = role == .door ? 10 : 12
        return (allowCuts ? max(1, baseline - range) : baseline)...min(baseline + range, limit)
    }

    func allocations() -> [RoomtonePlan] {
        let team = source.barCrew + source.doorCrew + source.floorCrew
        var results = [RoomtonePlan]()
        for door in staffing(.door) {
            for bar in staffing(.bar) {
                for floor in staffing(.floor) {
                    if keepTeamSize && door + bar + floor != team { continue }
                    var copy = source
                    copy.doorCrew = door
                    copy.barCrew = bar
                    copy.floorCrew = floor
                    results.append(copy)
                }
            }
        }
        return results
    }

    func serviceOptions() -> [ServiceOption] {
        let menus = compareMenus ? RoomtoneBar.allCases : [source.bar]
        let waves = compareWaves ? RoomtoneArrival.allCases : [source.arrival]
        let bars = compareSideBar ? [false, true] : [source.zones.contains(.sideBar)]
        return menus.flatMap { menu in
            waves.flatMap { wave in bars.map { ServiceOption(menu: menu, wave: wave, side: $0) } }
        }
    }

    func scenarios() -> [SearchScenario] {
        var list = [SearchScenario(demand: .billed, friction: .standard)]
        if demand != .billed { list.append(SearchScenario(demand: demand, friction: .standard)) }
        if friction != .standard { list.append(SearchScenario(demand: .billed, friction: friction)) }
        if demand != .billed && friction != .standard { list.append(SearchScenario(demand: demand, friction: friction)) }
        return list
    }

    func scopeSummary() -> String {
        let teams = allocations().count, variants = serviceOptions().count
        return "\(teams * variants) setups before budget · \(scenarios().count) conditions each"
    }

    mutating func freezeStaffing() {
        fixed = Set(CrewRole.allCases)
        keepTeamSize = false
    }

    mutating func useExistingTeam() {
        fixed.removeAll()
        allowCuts = true
        keepTeamSize = true
        radius = 2
    }

    mutating func useBusyNight() {
        demand = .walkup
        friction = .delayedDoor
        compareWaves = true
    }

    struct ServiceOption: Sendable {
        let menu: RoomtoneBar
        let wave: RoomtoneArrival
        let side: Bool

        func apply(to plan: RoomtonePlan) -> RoomtonePlan {
            var next = plan
            next.bar = menu
            next.arrival = wave
            if side { next.zones.insert(.sideBar) } else { next.zones.remove(.sideBar) }
            return next
        }
    }
}

nonisolated struct SearchScenario: Sendable, Identifiable {
    let demand: RoomtoneDemand
    let friction: RoomtoneFriction
    var id: String { "\(demand.rawValue)-\(friction.rawValue)" }

    func caption() -> String {
        if demand == .billed && friction == .standard { return "Desk conditions" }
        if demand == .billed { return friction.title }
        if friction == .standard { return demand.title }
        return demand.title + " · " + friction.title
    }

    func forecast(_ plan: RoomtonePlan) -> RoomtoneForecast {
        RoomtoneProjection.calculate(plan, under: demand.conditions(with: friction))
    }
}

/// Keep only worst-case values in the search index. The detail screen replays
/// the selected candidate, so no hourly trajectories are retained here.
nonisolated struct SearchBounds: Equatable, Sendable {
    var margin = Int.max
    var mood = Int.max
    var wait = 0
    var outside = 0

    mutating func record(_ f: RoomtoneForecast) {
        margin = min(margin, f.net)
        mood = min(mood, f.satisfaction)
        wait = max(wait, f.waitMinutes)
        outside = max(outside, f.hours.reduce(0) { $0 + $1.arrivals - $1.admitted })
    }

    func missed(_ targets: TakeTargets) -> [SearchLimit] {
        SearchLimit.allCases.filter { $0.excess(self, targets) > 0 }
    }

    func relaxed(_ targets: TakeTargets) -> TakeTargets {
        TakeTargets(mood: min(targets.mood, mood), wait: max(targets.wait, wait),
                    margin: min(targets.margin, margin), maxOutside: max(targets.maxOutside, outside))
    }

    func synopsis() -> String {
        "\(shiftMoney(margin)) minimum · \(mood)% mood floor · \(wait) min peak wait · \(outside) left outside"
    }
}

nonisolated enum SearchLimit: String, CaseIterable, Identifiable, Sendable {
    case wait = "Peak wait", mood = "Guest mood", margin = "Margin", outside = "Waiting at close"
    var id: Self { self }

    func excess(_ bounds: SearchBounds, _ targets: TakeTargets) -> Int {
        switch self {
        case .margin: max(0, targets.margin - bounds.margin)
        case .mood: max(0, targets.mood - bounds.mood)
        case .wait: max(0, bounds.wait - targets.wait)
        case .outside: max(0, bounds.outside - targets.maxOutside)
        }
    }

    func outcome(_ bounds: SearchBounds) -> String {
        switch self {
        case .margin: shiftMoney(bounds.margin)
        case .mood: "\(bounds.mood)%"
        case .wait: "\(bounds.wait) min"
        case .outside: "\(bounds.outside) guests"
        }
    }

    func shortfall(_ delta: Int) -> String {
        switch self {
        case .margin: "\(shiftMoney(delta)) short"
        case .mood: "\(delta) pts low"
        case .wait: "\(delta) min over"
        case .outside: "\(delta) over"
        }
    }
}

nonisolated struct SearchSetup: Identifiable, Sendable {
    let id: Int
    let plan: RoomtonePlan
    let cost: Int
    let edits: Int
    let worst: SearchBounds
    let failed: [SearchLimit]

    init(id: Int, plan: RoomtonePlan, request: PlanSearchRequest, scenarios: [SearchScenario]) {
        self.id = id
        self.plan = plan
        self.cost = NightCharges(plan).total
        edits = Self.editCount(plan, from: request.source)
        var bounds = SearchBounds()
        for test in scenarios { bounds.record(test.forecast(plan)) }
        worst = bounds
        failed = bounds.missed(request.targets)
    }

    static func editCount(_ plan: RoomtonePlan, from baseline: RoomtonePlan) -> Int {
        var edits = CrewRole.allCases.count { $0.staffing(in: baseline) != $0.staffing(in: plan) }
        if plan.bar != baseline.bar { edits += 1 }
        if plan.arrival != baseline.arrival { edits += 1 }
        if plan.zones != baseline.zones { edits += 1 }
        return edits
    }

    func setupLabel() -> String {
        let bar = plan.zones.contains(.sideBar) ? " · Side bar" : ""
        return "\(plan.doorCrew) door · \(plan.barCrew) bar · \(plan.floorCrew) floor\n\(plan.bar.title) · \(plan.arrival.title)\(bar)"
    }

    func brief(_ request: PlanSearchRequest) -> String {
        let lines = [plan.title, setupLabel(), "Opening cost \(shiftMoney(cost))", "Targets · " + request.targets.summary()]
        let trials = request.scenarios().map { scenario in
            let f = scenario.forecast(plan)
            let misses = request.targets.misses(f)
            let status = misses.isEmpty ? "All targets met" : misses.joined(separator: ", ")
            return "\(scenario.caption()) · \(shiftMoney(f.net)) · \(f.waitMinutes) min · \(f.satisfaction)% mood · \(status)"
        }
        return (lines + trials).joined(separator: "\n")
    }
}
