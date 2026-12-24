import Foundation

/// One hypothetical party profile applied to every gap. This scan does not
/// move bookings or apply a demand forecast. Its totals assume full take-up.
nonisolated struct TableSearchProfile: Equatable {
    var size = 4
    var duration = 4
    var from = 0
    var room: TableRoom?
    var stepFree = false
    var budget = 200
    var capped = false

    func accepts(_ table: TableStation) -> Bool {
        table.seats >= size && (!stepFree || table.stepFree)
            && (room == nil || room == table.room) && (!capped || table.minimum <= budget)
    }

    func windows(in row: TableTimeline) -> [TableOpening] {
        guard accepts(row.station), (1...40).contains(duration), (0..<40).contains(from) else { return [] }
        return row.gaps().compactMap { gap in
            let first = max(gap.lowerBound, from)
            guard gap.upperBound - first >= duration else { return nil }
            return TableOpening(station: row.station, window: first..<gap.upperBound, profile: self)
        }
    }

    func description(_ plan: RoomtonePlan) -> String {
        var fields = ["From \(plan.clock(at: from))", "\(size) guests", "\(duration * 15) min", room?.name ?? "Any room"]
        if stepFree { fields.append("Step-free") }
        if capped { fields.append("Up to \(shiftMoney(budget))") }
        return fields.joined(separator: " · ")
    }
}

nonisolated struct TableOpening: Identifiable {
    struct Key: Hashable {
        let table: UUID
        let first: Int
    }
    let station: TableStation
    let window: Range<Int>
    let profile: TableSearchProfile
    var id: Key { Key(table: station.id, first: window.lowerBound) }
    var latest: Int { window.upperBound - profile.duration }
    var turns: Int { (window.count + station.reset) / (profile.duration + station.reset) }
    var potential: Int { station.minimum * turns }

    func packedStarts() -> [Int] {
        (0..<turns).map { window.lowerBound + $0 * (profile.duration + station.reset) }
    }

    func unusedMinutes() -> Int {
        let booked = profile.duration * turns + station.reset * max(0, turns - 1)
        return (window.count - booked) * 15
    }

    func options(_ plan: RoomtonePlan) -> String {
        let start = plan.clock(at: window.lowerBound)
        return latest == window.lowerBound ? "Start at \(start)" : "Start \(start) – \(plan.clock(at: latest))"
    }

    func brief(_ plan: RoomtonePlan) -> String {
        let starts = packedStarts().map { plan.clock(at: $0) }.joined(separator: ", ")
        return "\(station.name) · \(shiftMoney(station.minimum)) each · \(starts)"
    }

    func request(at slot: Int, in book: TableBook, plan: RoomtonePlan) throws -> TableRequest {
        guard (window.lowerBound...latest).contains(slot), book.station(station.id) == station else {
            throw TableIssue.stale
        }
        var request = book.newRequest(for: station, start: slot, plan: plan)
        request.size = profile.size
        request.span = profile.duration
        request.room = profile.room
        request.stepFree = profile.stepFree
        return request
    }
}

nonisolated enum TableOpeningOrder: String, CaseIterable {
    case start = "Earliest", spend = "Lowest minimum", fit = "Fewest spare seats", yield = "Most potential"

    func precedes(_ a: TableOpening, _ b: TableOpening) -> Bool {
        switch self {
        case .spend where a.station.minimum != b.station.minimum: return a.station.minimum < b.station.minimum
        case .fit where a.station.seats != b.station.seats: return a.station.seats < b.station.seats
        case .yield where a.potential != b.potential: return a.potential > b.potential
        default:
            if a.window.lowerBound != b.window.lowerBound { return a.window.lowerBound < b.window.lowerBound }
            return a.station.sortedBefore(b.station)
        }
    }
}

nonisolated struct TableOpportunities {
    let plan: RoomtonePlan
    let profile: TableSearchProfile
    let gaps: [TableOpening]

    init(book: TableBook, plan: RoomtonePlan, profile: TableSearchProfile) {
        self.plan = plan
        self.profile = profile
        gaps = book.floor(plan, room: profile.room, query: "").flatMap { profile.windows(in: $0) }
    }

    func sorted(by order: TableOpeningOrder) -> [TableOpening] {
        gaps.sorted(by: order.precedes)
    }

    func summary() -> String {
        let stations = Set(gaps.map(\.station.id)).count
        let turns = gaps.reduce(0) { $0 + $1.turns }
        return "\(stations) tables · \(turns) turns · \(turns * profile.size) guests"
    }

    func potential() -> String {
        let total = gaps.reduce(0) { $0 + $1.potential }
        return shiftMoney(total) + " in minimums"
    }

    func simultaneous(at slot: Int) -> Int {
        gaps.count { $0.window.lowerBound <= slot && $0.latest >= slot }
    }

    func widestChoice() -> (slot: Int, count: Int)? {
        let times = Set(gaps.map(\.window.lowerBound))
        return times.sorted().map { (slot: $0, count: simultaneous(at: $0)) }.max { $0.count < $1.count }
    }

    func shiftBrief() -> String {
        var lines = ["\(plan.title) · Hypothetical seating", profile.description(plan), summary(), potential()]
        lines += sorted(by: .start).map { $0.brief(plan) }
        lines.append("All suggested turns assume full demand. No holds were created.")
        return lines.joined(separator: "\n")
    }
}
