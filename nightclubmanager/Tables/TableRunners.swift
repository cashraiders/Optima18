import Foundation

nonisolated enum TableRouting: String, CaseIterable {
    case load = "Balance workload", room = "Keep rooms together", rotation = "Rotate by table"

    func detail() -> String {
        switch self {
        case .load: "Place the busiest tables first. Prefer lower peak demand, then fewer total tasks."
        case .room: "Keep one runner per room when possible. A large room stays together even during a peak."
        case .rotation: "Cycle through the team in room and table order."
        }
    }

    func batches(_ floor: [TableDuty]) -> [[TableDuty]] {
        switch self {
        case .rotation: return floor.map { [$0] }
        case .load: return floor.sorted { $0.taskCount > $1.taskCount }.map { [$0] }
        case .room:
            let areas = Dictionary(grouping: floor, by: \.table.room)
            let rooms = TableRoom.allCases.compactMap { areas[$0] }
            return rooms.sorted { a, b in
                a.reduce(0) { $0 + $1.taskCount } > b.reduce(0) { $0 + $1.taskCount }
            }
        }
    }
}

/// Workload units are a hosting estimate. One check-in per four guests in
/// each quarter, one greeting per arrival and one reset task per reset slot.
nonisolated struct TableDuty: Identifiable {
    let table: TableStation
    let visits: [TableParty]
    let tasks: [Int]
    var id: UUID { table.id }
    var taskCount: Int { tasks.reduce(0, +) }

    init(_ row: TableTimeline) {
        table = row.station
        visits = row.visits
        tasks = (0..<row.end).map { slot in
            switch row.occupancy(at: slot) {
            case .unavailable, .free: return 0
            case .reset: return 1
            case .booked(let party):
                let greeting = party.request.start == slot ? 1 : 0
                return (party.request.size + 3) / 4 + greeting
            }
        }
    }

    func pendingLines() -> [TableOrder] {
        visits.filter { $0.status == .seated }.flatMap(\.orders).filter(\.active)
    }

    func serviceNote(_ plan: RoomtonePlan) -> String {
        let turns = visits.map { "\(plan.clock(at: $0.request.start)) × \($0.request.size)" }
        return turns.isEmpty ? "No scheduled visits" : turns.joined(separator: " · ")
    }

    func handoff(_ plan: RoomtonePlan) -> [String] {
        var lines = ["\(table.name) · \(table.room.name)", serviceNote(plan)]
        lines += pendingLines().map { "\($0.quantity) × \($0.name) · \($0.stage.rawValue)" }
        return lines
    }
}

nonisolated struct TableRunner: Identifiable {
    let id: Int
    var tasks: [Int]
    var tables: [TableDuty] = []
    var name: String { "Runner \(id + 1)" }
    var peak: Int { tasks.max() ?? 0 }
    var total: Int { tasks.reduce(0, +) }

    mutating func add(_ batch: [TableDuty]) {
        for duty in batch {
            tables.append(duty)
            for i in tasks.indices { tasks[i] += duty.tasks[i] }
        }
    }

    func rank(adding batch: [TableDuty]) -> (Int, Int, Int, Int) {
        var trial = self
        trial.add(batch)
        return (trial.peak, trial.total, trial.tables.count, id)
    }

    func overloads(limit: Int) -> [Int] {
        tasks.indices.filter { tasks[$0] > limit }
    }

    func busiest(_ plan: RoomtonePlan) -> String {
        guard peak > 0, let slot = tasks.firstIndex(of: peak) else { return "No assigned tasks" }
        return "Peak · \(peak) at \(plan.clock(at: slot))"
    }

    func summary() -> String {
        let turns = tables.reduce(0) { $0 + $1.visits.count }
        let pending = tables.reduce(0) { $0 + $1.pendingLines().count }
        return "\(tables.count) tables · \(turns) turns · \(pending) open items"
    }

    func brief(_ plan: RoomtonePlan) -> String {
        let lines = [name, summary(), busiest(plan)] + tables.flatMap { $0.handoff(plan) }
        return lines.joined(separator: "\n")
    }
}

nonisolated struct TableRunnerPlanner {
    let plan: RoomtonePlan
    let duties: [TableDuty]

    init(book: TableBook, plan: RoomtonePlan) {
        self.plan = plan
        self.duties = book.floor(plan, room: nil, query: "").filter { $0.station.serving(plan) }.map(TableDuty.init)
    }

    func assign(_ strategy: TableRouting, count: Int, overrides: [UUID: Int] = [:]) -> [TableRunner] {
        let available = min(plan.floorCrew, max(1, count))
        var team = (0..<available).map { TableRunner(id: $0, tasks: Array(repeating: 0, count: plan.durationHours * 4)) }
        let assignments = overrides.filter { team.indices.contains($0.value) }
        for task in duties {
            if let index = assignments[task.id] { team[index].add([task]) }
        }
        let remaining = duties.filter { assignments[$0.id] == nil }
        for (index, batch) in strategy.batches(remaining).enumerated() {
            if strategy == .rotation { team[index % available].add(batch) }
            else if let best = team.indices.min(by: { team[$0].rank(adding: batch) < team[$1].rank(adding: batch) }) {
                team[best].add(batch)
            }
        }
        return team
    }

    func recommendedCount(_ strategy: TableRouting, limit: Int) -> Int? {
        for size in 1...plan.floorCrew {
            let team = assign(strategy, count: size)
            if team.allSatisfy({ $0.peak <= limit }) { return size }
        }
        return nil
    }

    func pressure(_ team: [TableRunner], limit: Int) -> String {
        let affected = Set(team.flatMap { $0.overloads(limit: limit) })
        guard let first = affected.min() else { return "No quarters over target" }
        return "\(affected.count * 15) min over target · first at \(plan.clock(at: first))"
    }

    func routeBrief(_ team: [TableRunner], limit: Int) -> String {
        let header = "\(plan.title) · \(team.count) runners · target \(limit) tasks per quarter\n" + pressure(team, limit: limit)
        return ([header] + team.map { $0.brief(plan) }).joined(separator: "\n\n")
    }
}
