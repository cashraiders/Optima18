import Foundation

nonisolated enum RouteGoal: String, CaseIterable, Identifiable, Sendable {
    case earnings = "Margin", comfort = "Mood", fund = "Next fund", queue = "Short queue"

    var id: String { rawValue }

    /// Lexicographic ranking avoids inventing exchange rates for dollars,
    /// satisfaction and queue lengths. Lower spend breaks otherwise equal ties.
    func ranks(_ lhs: LiveShiftSession, before rhs: LiveShiftSession) -> Bool {
        switch self {
        case .earnings:
            return (lhs.net, lhs.satisfaction, -lhs.spent) > (rhs.net, rhs.satisfaction, -rhs.spent)
        case .comfort:
            return (lhs.satisfaction, lhs.net, -lhs.spent) > (rhs.satisfaction, rhs.net, -rhs.spent)
        case .fund:
            return (lhs.nextBudget, lhs.net, -lhs.spent) > (rhs.nextBudget, rhs.net, -rhs.spent)
        case .queue:
            return (lhs.peakQueue, lhs.queue, -lhs.net, lhs.spent) < (rhs.peakQueue, rhs.queue, -rhs.net, rhs.spent)
        }
    }

    func outcome(_ route: LiveShiftSession) -> String {
        switch self {
        case .earnings: shiftMoney(route.net)
        case .comfort: "\(route.satisfaction)%"
        case .fund: "$\(route.nextBudget)"
        case .queue: "\(route.peakQueue) peak"
        }
    }
}

nonisolated struct RouteLimits: Sendable, Equatable {
    var goal = RouteGoal.earnings
    var reserve = 0
    var mood = 0
    var breakEven = false
    var pins = Set<Int>()

    func permits(_ result: LiveShiftSession) -> Bool {
        result.satisfaction >= mood && result.reserve >= reserve && (!breakEven || result.net >= 0)
    }

    func responses(for state: LiveShiftSession, original: [Int]) -> [Int] {
        let hour = state.tick / 4
        guard let cue = state.cue, original.indices.contains(hour) else { return [] }
        return cue.responses.indices.filter { index in
            (!pins.contains(hour) || original[hour] == index) && state.reserve - cue.responses[index].cost >= reserve
        }
    }
}

/// Explore decision branches only at cue boundaries. The maximum is ten cues
/// with two options each. Pruning never uses a guessed future mood or margin.
nonisolated struct DecisionSearch: Sendable {
    let tape: DecisionTape
    let limits: RouteLimits
    private(set) var winner: LiveShiftSession?
    private(set) var eligible = 0
    private(set) var complete = 0
    private(set) var minimum = Int.max
    private(set) var maximum = Int.min

    @concurrent func solve() async throws -> Self {
        var search = DecisionSearch(tape: tape, limits: limits)
        guard limits.pins.allSatisfy(tape.choices.indices.contains) else { throw TapeError.choice }
        var first = tape.frames[0]
        first.advanceToCue()
        try search.visit(first)
        guard search.winner != nil else { throw TapeError.pinned }
        return search
    }

    private mutating func visit(_ current: LiveShiftSession) throws {
        try Task.checkCancellation()
        if current.isClosed {
            complete += 1
            if limits.permits(current) { consider(current) }
            return
        }
        let options = limits.responses(for: current, original: tape.choices)
        for choice in options {
            if let next = current.preview(choice: choice) { try visit(next) }
        }
    }

    private mutating func consider(_ closing: LiveShiftSession) {
        eligible += 1
        minimum = min(minimum, closing.net)
        maximum = max(maximum, closing.net)
        if let prior = winner, !limits.goal.ranks(closing, before: prior) {
            guard !limits.goal.ranks(prior, before: closing), edits(closing) < edits(prior) else { return }
        }
        winner = closing
    }

    private func edits(_ candidate: LiveShiftSession) -> Int {
        zip(tape.choices, candidate.ticket.choices).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
    }

    func summary() -> String {
        guard let winner else { return "No matching route" }
        return "\(eligible) of \(complete) affordable routes meet the targets. Best \(limits.goal.rawValue.lowercased()) · \(limits.goal.outcome(winner))."
    }
}

nonisolated enum DecisionPolicy: String, CaseIterable, Identifiable, Sendable {
    case free = "No spend", events = "Repeat by cue", next = "Next-stop margin", protect = "Protect mood"
    var id: String { rawValue }

    var explanation: String {
        switch self {
        case .free: "Take the free response at every decision."
        case .events: "Repeat your first response to the same event. Use a free response for new or unaffordable cues."
        case .next: "Select the largest margin at the next pause. Spend less on ties."
        case .protect: "Choose the best satisfaction at the next pause. Save at least $10 per remaining cue when possible."
        }
    }

    func choose(at current: LiveShiftSession, preferred: [ShiftCue: Int]) throws -> Int {
        guard let cue = current.cue,
              let basic = cue.responses.firstIndex(where: { $0.cost == 0 }) else { throw TapeError.choice }
        switch self {
        case .free: return basic
        case .events:
            guard let choice = preferred[cue], cue.responses.indices.contains(choice),
                  cue.responses[choice].cost <= current.reserve else { return basic }
            return choice
        case .next, .protect:
            let future = current.schedule.count - current.ticket.choices.count - 1
            var best = basic
            guard var projection = current.preview(choice: basic) else { throw TapeError.choice }
            for index in cue.responses.indices where index != basic {
                guard let trial = current.preview(choice: index) else { continue }
                if self == .protect, trial.reserve < 10 * future { continue }
                let improved = self == .protect
                    ? (trial.satisfaction, trial.net) > (projection.satisfaction, projection.net)
                    : (trial.net, trial.reserve) > (projection.net, projection.reserve)
                if improved { best = index; projection = trial }
            }
            return best
        }
    }
}

nonisolated struct TrialNight: Identifiable, Sendable {
    let seed: Int
    let baseline: LiveShiftSession
    let closing: LiveShiftSession
    var id: Int { seed }
    var gain: Int { closing.net - baseline.net }
    var metTarget: Bool { closing.net >= 0 && closing.satisfaction >= 85 }

    func result() -> String {
        "\(TapeMetric.margin.label(closing.net)) · \(closing.satisfaction)% · \(closing.peakQueue) peak"
    }
}

/// Compare paired runs on identical seeds, starting budgets and attendance.
/// The baseline always takes the free path, so differences are attributable
/// to the policy rather than to different event orders.
nonisolated struct PolicyTrial: Sendable {
    let policy: DecisionPolicy
    let rows: [TrialNight]

    @concurrent static func run(_ tape: DecisionTape, policy: DecisionPolicy, count: Int) async throws -> Self {
        guard (1...64).contains(count) else { throw TapeError.start }
        let preferences = Dictionary(zip(tape.end.schedule, tape.choices), uniquingKeysWith: { first, _ in first })
        let ticket = tape.end.ticket
        var rows: [TrialNight] = []
        for offset in 0..<count {
            try Task.checkCancellation()
            let seed = (ticket.seed - 1 + offset) % 999 + 1
            let free = try DecisionTape.freeRoute(plan: ticket.plan, seed: seed, fund: ticket.budget)
            var shift = free.frames[0]
            shift.advanceToCue()
            while !shift.isClosed {
                let option = try policy.choose(at: shift, preferred: preferences)
                guard shift.advance(choice: option) else { throw TapeError.choice }
                shift.advanceToCue()
            }
            rows.append(TrialNight(seed: seed, baseline: free.end, closing: shift))
        }
        return Self(policy: policy, rows: rows)
    }

    func sorted(by goal: RouteGoal) -> [TrialNight] {
        rows.sorted { a, b in
            if goal.ranks(a.closing, before: b.closing) { return true }
            if goal.ranks(b.closing, before: a.closing) { return false }
            return a.seed < b.seed
        }
    }

    func medianMargin() -> Int {
        let values = rows.map(\.closing.net).sorted()
        guard !values.isEmpty else { return 0 }
        return (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
    }

    func targetRate() -> String {
        let wins = rows.filter(\.metTarget).count
        let ratio = (100 * wins + rows.count / 2) / max(1, rows.count)
        return "\(wins) of \(rows.count) · \(ratio)%"
    }

    func comparison() -> String {
        let better = rows.filter { $0.gain > 0 }.count
        let worse = rows.filter { $0.gain < 0 }.count
        let mean = rows.reduce(0) { $0 + $1.gain } / max(1, rows.count)
        return "\(better) higher · \(worse) lower · \(rows.count - better - worse) tied. Mean change \(TapeMetric.margin.label(mean))."
    }

    func exportTable() -> String {
        var text = ["Roomtone · \(policy.rawValue)", "Seed,Margin,No-spend margin,Mood,Peak queue,Next fund"]
        text += rows.map { row in
            [row.seed, row.closing.net, row.baseline.net, row.closing.satisfaction, row.closing.peakQueue, row.closing.nextBudget]
                .map(String.init).joined(separator: ",")
        }
        return text.joined(separator: "\n")
    }
}

