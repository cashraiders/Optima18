import Foundation

nonisolated enum TapeError: LocalizedError, Equatable {
    case start, corrupt, choice, budget(Int), incomplete, pinned, future, stale

    var errorDescription: String? {
        switch self {
        case .start: "Choose an event seed from 1 to 999 and a valid plan."
        case .corrupt: "The decision card could not be read. Remove it to start again."
        case .choice: "This decision no longer matches the event."
        case .budget(let hour): "This route runs out of money at decision \(hour + 1). Choose a lower-cost response first."
        case .incomplete: "Finish the shift before studying this route."
        case .pinned: "No affordable route meets these limits. Release a pin or change the targets."
        case .future: "Update Roomtone before using this decision card."
        case .stale: "The saved card belongs to a different setup or opening fund."
        }
    }
}

nonisolated enum TapeMetric: String, CaseIterable, Identifiable {
    case floor = "Inside", queue = "Queue", orders = "Orders", mood = "Mood", fund = "Fund", margin = "Margin"
    var id: String { rawValue }

    func read(_ frame: LiveShiftSession) -> Int {
        switch self {
        case .floor: frame.inside
        case .queue: frame.queue
        case .orders: frame.orders
        case .mood: frame.mood
        case .fund: frame.reserve
        case .margin: frame.net
        }
    }

    func label(_ value: Int) -> String {
        switch self {
        case .margin, .fund: return shiftMoney(value)
        case .mood: return "\(value)%"
        default: return "\(value)"
        }
    }
}

nonisolated struct TapeSegment: Identifiable {
    let first: LiveShiftSession
    let last: LiveShiftSession
    let cue: ShiftCue
    let choice: Int
    var id: Int { first.tick }
    var duration: Int { (last.tick - first.tick) * 15 }
    var response: ShiftResponse { cue.responses[choice] }

    func change(in metric: TapeMetric) -> String {
        let start = metric.read(first), end = metric.read(last)
        return "\(metric.label(start)) → \(metric.label(end))"
    }

    func summary() -> String {
        let served = last.served - first.served
        let admitted = last.admitted - first.admitted
        return "\(admitted) entries · \(served) serves · \(duration) min"
    }
}

/// A bounded, reproducible timeline. A route is always built by advancing the
/// existing engine, never by rewriting one score in a saved receipt.
nonisolated struct DecisionTape: Sendable {
    let frames: [LiveShiftSession]
    let end: LiveShiftSession
    var choices: [Int] { end.ticket.choices }

    init(start: LiveShiftSession, choices: [Int]) throws {
        guard start.tick == 0, start.plan.isValidForDesk, (1...999).contains(start.ticket.seed),
              (120...360).contains(start.ticket.budget) else { throw TapeError.start }
        guard choices.count == start.plan.durationHours else { throw TapeError.incomplete }
        var copy = start
        var scenes = [start]
        while !copy.isClosed {
            let hour = copy.tick / 4
            if let cue = copy.cue {
                let response = choices[hour]
                guard cue.responses.indices.contains(response) else { throw TapeError.choice }
                guard copy.advance(choice: response) else { throw TapeError.budget(hour) }
            } else if !copy.advance() { throw TapeError.incomplete }
            scenes.append(copy)
        }
        frames = scenes
        end = copy
    }

    static func freeRoute(plan: RoomtonePlan, seed: Int, fund: Int) throws -> Self {
        guard plan.isValidForDesk, (1...999).contains(seed), (120...360).contains(fund) else { throw TapeError.start }
        let start = LiveShiftSession(plan: plan, seed: seed, budget: fund)
        let choices = try start.schedule.map { cue in
            guard let option = cue.responses.firstIndex(where: { $0.cost == 0 }) else { throw TapeError.choice }
            return option
        }
        return try Self(start: start, choices: choices)
    }

    static func review(_ receipt: LiveShiftSession) throws -> Self {
        guard receipt.isClosed else { throw TapeError.incomplete }
        let ticket = receipt.ticket
        let first = LiveShiftSession(plan: ticket.plan, seed: ticket.seed, budget: ticket.budget, id: ticket.id, date: ticket.opened)
        let tape = try Self(start: first, choices: ticket.choices)
        guard tape.end == receipt else { throw TapeError.corrupt }
        return tape
    }

    func amending(hour: Int, choice: Int) throws -> Self {
        guard choices.indices.contains(hour) else { throw TapeError.choice }
        var proposal = choices
        proposal[hour] = choice
        return try Self(start: frames[0], choices: proposal)
    }

    func segment(_ hour: Int) -> TapeSegment? {
        guard choices.indices.contains(hour) else { return nil }
        return TapeSegment(first: frames[hour * 4 + 1], last: frames[hour * 4 + 4],
                           cue: end.schedule[hour], choice: choices[hour])
    }

    func peak(_ metric: TapeMetric) -> LiveShiftSession {
        frames.dropFirst().reduce(frames[0]) { metric.read($1) > metric.read($0) ? $1 : $0 }
    }

    func breakEven() -> String? {
        guard end.net >= 0 else { return nil }
        // An early positive balance can dip below zero after another paid cue.
        let lastLoss = frames.lastIndex { $0.net < 0 }
        return frames[lastLoss.map { $0 + 1 } ?? 0].clock
    }

    func busySpell(_ metric: TapeMetric, above threshold: Int) -> Range<Int>? {
        var current = 0, longest = 0..<0
        for frame in frames.dropFirst() {
            if metric.read(frame) <= threshold { current = 0; continue }
            current += 1
            if current > longest.count { longest = (frame.tick - current)..<frame.tick }
        }
        return longest.isEmpty ? nil : longest
    }

    func strain() -> String {
        let queue = busySpell(.queue, above: 0), orders = busySpell(.orders, above: 0)
        let pressure = [(queue, "entry queue"), (orders, "order backlog")].compactMap { range, title in
            range.map { ($0, title) }
        }.max { $0.0.count < $1.0.count }
        guard let (period, cause) = pressure else { return "No quarter ended with guests or orders waiting." }
        return "Longest \(cause) · \(period.count * 15) min from \(frames[period.lowerBound].clock)"
    }

    func changedHours(from baseline: Self) -> [Int] {
        zip(choices, baseline.choices).enumerated().compactMap { index, pair in
            pair.0 == pair.1 ? nil : index
        }
    }

    func notes() -> String {
        var lines = [end.plan.title, "Seed \(end.ticket.seed) · opening fund $\(end.ticket.budget)"]
        for hour in choices.indices {
            guard let cue = segment(hour) else { continue }
            lines.append("\(cue.first.clock) · \(cue.cue.title) · \(cue.response.title) · $\(cue.response.cost)")
        }
        lines.append("\(end.satisfaction)% mood · \(end.served) serves · \(TapeMetric.margin.label(end.net)) margin")
        lines.append("Next night $\(end.nextBudget) · simulation only")
        return lines.joined(separator: "\n")
    }
}

/// Store a verified command sequence. The card can suggest a response only
/// while the opening inputs and every earlier decision still match.
nonisolated struct DecisionCard: Codable, Sendable {
    static let key = "roomtone.replay.card"
    let schema: Int
    let ticket: ShiftTicket

    static func archive(_ tape: DecisionTape) throws -> Data {
        guard tape.end.isClosed, tape.end.ticket.replay() == tape.end else { throw TapeError.corrupt }
        return try JSONEncoder().encode(Self(schema: 1, ticket: tape.end.ticket))
    }

    static func restore(_ bytes: Data) throws -> Self {
        guard bytes.count <= 64 * 1024, let item = try? JSONDecoder().decode(Self.self, from: bytes) else { throw TapeError.corrupt }
        guard item.schema == 1 else { throw TapeError.future }
        guard item.ticket.replay()?.isClosed == true else { throw TapeError.corrupt }
        return item
    }

    func alignment(plan: RoomtonePlan, budget: Int) -> Bool {
        ticket.plan == plan && ticket.budget == budget
    }

    func instruction(for shift: LiveShiftSession) -> ShiftResponse? {
        let previous = shift.ticket.choices
        guard alignment(plan: shift.plan, budget: shift.ticket.budget), shift.ticket.seed == ticket.seed,
              let cue = shift.cue, ticket.choices.starts(with: previous),
              ticket.choices.indices.contains(previous.count) else { return nil }
        let next = ticket.choices[previous.count]
        guard cue.responses.indices.contains(next), cue.responses[next].cost <= shift.reserve else { return nil }
        return cue.responses[next]
    }

    func replayOnDesk(_ plan: RoomtonePlan, budget: Int) throws -> DecisionTape {
        let baseline = try DecisionTape.freeRoute(plan: plan, seed: ticket.seed, fund: budget)
        guard baseline.choices.count == ticket.choices.count else { throw TapeError.stale }
        return try DecisionTape(start: baseline.frames[0], choices: ticket.choices)
    }
}

