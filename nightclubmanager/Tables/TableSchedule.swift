import Foundation

nonisolated struct TableChoice: Equatable, Identifiable {
    let station: TableStation
    let start: Int
    var id: UUID { station.id }

    /// Keep step-free seats available when an equivalent standard table fits.
    func preferred(to other: Self, for request: TableRequest) -> Bool {
        if start != other.start { return start < other.start }
        if !request.stepFree && station.stepFree != other.station.stepFree { return !station.stepFree }
        if station.seats != other.station.seats { return station.seats < other.station.seats }
        if station.minimum != other.station.minimum { return station.minimum < other.station.minimum }
        return station.sortedBefore(other.station)
    }

    func display(for request: TableRequest, plan: RoomtonePlan) -> String {
        let delay = start - request.start
        let timing = delay == 0 ? "" : " · \(plan.clock(at: start)) (+\(delay * 15) min)"
        return station.name + timing
    }
}

nonisolated enum TableQueueOrder: String, CaseIterable {
    case arrival = "First added", tight = "Fewest options", guests = "Largest party"

    func sorted(_ book: TableBook, plan: RoomtonePlan) -> [TableParty] {
        let queue = book.parties.filter { $0.status == .waiting }
        switch self {
        case .arrival: return queue
        case .guests: return queue.sorted { $0.request.size > $1.request.size }
        case .tight:
            let counts = queue.map { ($0, book.choices(for: $0.request, plan: plan).count) }
            return counts.sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    func proposal(in book: TableBook, plan: RoomtonePlan) throws -> TableProposal {
        var next = book
        var assigned: [TableAllocation] = []
        var remaining: [TableParty] = []
        for party in sorted(book, plan: plan) {
            if let pick = next.choices(for: party.request, plan: plan).first {
                try next.saveRequest(party.request, editing: party.id, at: pick, plan: plan)
                assigned.append(TableAllocation(party: party, pick: pick))
            } else {
                remaining.append(party)
            }
        }
        return TableProposal(source: book, result: next, assigned: assigned, remaining: remaining)
    }
}

nonisolated struct TableAllocation: Identifiable {
    let party: TableParty
    let pick: TableChoice
    var id: UUID { party.id }

    func description(_ plan: RoomtonePlan) -> String {
        let window = TableText.window(plan, start: pick.start, end: pick.start + party.request.span)
        return "\(pick.station.name) · \(window) · \(shiftMoney(pick.station.minimum))"
    }
}

nonisolated struct TableProposal {
    let source: TableBook
    let result: TableBook
    let assigned: [TableAllocation]
    let remaining: [TableParty]

    func summary() -> String {
        let guests = assigned.reduce(0) { $0 + $1.party.request.size }
        let minimum = assigned.reduce(0) { $0 + $1.pick.station.minimum }
        let delayed = assigned.count { $0.pick.start > $0.party.request.start }
        return "\(guests) guests · \(shiftMoney(minimum)) minimum · \(delayed) later starts"
    }

    func apply(to book: inout TableBook) throws {
        guard source == book else { throw TableIssue.stale }
        book = result
    }
}

nonisolated enum TableOccupancy: Equatable {
    case unavailable, reset, free
    case booked(TableParty)

    func label() -> String {
        switch self {
        case .unavailable: "Off floor"
        case .free: "Available"
        case .reset: "Reset"
        case .booked(let party): "\(party.request.label) · \(party.status.rawValue)"
        }
    }
}

nonisolated struct TableTimeline: Identifiable {
    let station: TableStation
    let visits: [TableParty]
    let plan: RoomtonePlan
    var id: UUID { station.id }
    var end: Int { plan.durationHours * 4 }

    func occupancy(at slot: Int) -> TableOccupancy {
        guard (0..<end).contains(slot), station.serving(plan) else { return .unavailable }
        for item in visits where item.request.start <= slot {
            if slot < item.request.end { return .booked(item) }
            if slot < item.request.end + station.reset { return .reset }
        }
        return .free
    }

    func firstOpening(for request: TableRequest) -> TableChoice? {
        guard station.serving(plan), station.fits(request) else { return nil }
        for start in request.eligibleStarts(in: plan) {
            var shifted = request
            shifted.start = start
            if !visits.contains(where: { $0.overlaps(shifted, reset: station.reset) }) {
                return TableChoice(station: station, start: start)
            }
        }
        return nil
    }

    /// A new turn must clear its own reset before the following booking.
    /// No post-close cleanup needs to fit inside the operating window.
    func gaps() -> [Range<Int>] {
        guard station.serving(plan) else { return [] }
        var cursor = 0
        var result: [Range<Int>] = []
        for visit in visits {
            let limit = min(end, visit.request.start - station.reset)
            if cursor < limit { result.append(cursor..<limit) }
            cursor = visit.request.end + station.reset
        }
        if cursor < end { result.append(cursor..<end) }
        return result
    }

    func vacantSpan(at slot: Int) -> Int {
        guard let gap = gaps().first(where: { $0.contains(slot) }) else { return 0 }
        return gap.upperBound - slot
    }

    func busyQuarters() -> Int {
        guard station.serving(plan) else { return 0 }
        return visits.reduce(0) { $0 + max(0, min(end, $1.request.end) - $1.request.start) }
    }

    func nextTurn(from slot: Int) -> TableParty? {
        visits.first { $0.request.start > slot }
    }

    func lastExtension(for party: TableParty) -> Int {
        let bound = nextTurn(from: party.request.start).map { $0.request.start - station.reset } ?? end
        return max(0, min(bound, end) - party.request.end)
    }

    func status(at slot: Int) -> String {
        let state = occupancy(at: slot)
        if state == .free {
            let minutes = vacantSpan(at: slot) * 15
            return minutes > 0 ? "Open · \(minutes) min" : "Held for reset"
        }
        return state.label()
    }
}

nonisolated struct TableTicket: Identifiable {
    struct Key: Hashable {
        let partyID: UUID
        let orderID: UUID
    }
    let party: TableParty
    let station: TableStation
    let order: TableOrder
    var id: Key { Key(partyID: party.id, orderID: order.id) }

    func line() -> String {
        "\(station.name) · \(party.request.label) · \(order.ticket())"
    }
}

nonisolated extension TableBook {
    func timeline(_ station: TableStation, plan: RoomtonePlan) -> TableTimeline {
        TableTimeline(station: station, visits: visits(at: station.id), plan: plan)
    }

    func floor(_ plan: RoomtonePlan, room: TableRoom?, query: String) -> [TableTimeline] {
        stations.filter { (room == nil || room == $0.room) && $0.matches(query) }
            .sorted { $0.sortedBefore($1) }
            .map { timeline($0, plan: plan) }
    }

    func choices(for request: TableRequest, excluding id: UUID? = nil, plan: RoomtonePlan) -> [TableChoice] {
        guard (try? request.validate()) != nil else { return [] }
        let booked = Dictionary(grouping: parties.filter { $0.id != id && $0.stationID != nil }, by: \.stationID)
        return stations.compactMap { station -> TableChoice? in
            TableTimeline(station: station, visits: booked[station.id] ?? [], plan: plan).firstOpening(for: request)
        }.sorted { $0.preferred(to: $1, for: request) }
    }

    func transferOptions(for party: TableParty, plan: RoomtonePlan) -> [TableStation] {
        choices(for: party.request, excluding: party.id, plan: plan).map(\.station).filter { table in
            table.id != party.stationID && !parties.contains { $0.stationID == table.id && $0.status == .seated }
        }
    }

    func orderTargets(from party: TableParty) -> [TableParty] {
        parties.filter { $0.id != party.id && $0.status == .seated && !$0.locked && $0.orders.count < 24 }
    }

    func reasonWaiting(_ request: TableRequest, plan: RoomtonePlan) -> String {
        if request.end > plan.durationHours * 4 { return "The visit ends after close." }
        let serving = stations.filter { $0.serving(plan) }
        if serving.isEmpty { return "No tables are in service." }
        if !serving.contains(where: { $0.fits(request) }) { return "No table fits the party and room requirements." }
        return "Other visits or resets occupy this window."
    }

    func docket(stage: TableOrderStage, course: TableCourse?) -> [TableTicket] {
        var tickets: [TableTicket] = []
        let active = parties.filter { $0.status == .seated }.sorted { $0.scheduledBefore($1) }
        for party in active {
            guard let station = station(party.stationID) else { continue }
            for item in party.orders where item.stage == stage && (course == nil || course == item.course) {
                tickets.append(TableTicket(party: party, station: station, order: item))
            }
        }
        return tickets
    }
}
