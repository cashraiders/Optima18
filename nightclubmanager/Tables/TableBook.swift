import Foundation

nonisolated struct TableBook: Equatable, Codable, Sendable {
    private(set) var stations: [TableStation] = []
    private(set) var parties: [TableParty] = []

    func summary() -> String {
        if stations.isEmpty { return "Set up tables and take reservations" }
        return "\(stations.count) tables · \(count(.seated)) seated · \(count(.waiting)) waiting"
    }

    func count(_ status: TableStatus) -> Int {
        parties.count { $0.status == status }
    }

    func validate(for plan: RoomtonePlan) throws {
        try validate()
        guard (3...10).contains(plan.durationHours),
              parties.allSatisfy({ $0.request.end <= plan.durationHours * 4 }) else { throw TableIssue.hours }
    }

    func validate() throws {
        guard stations.count <= 48, parties.count <= 128,
              Set(stations.map(\.id)).count == stations.count,
              Set(parties.map(\.id)).count == parties.count else { throw TableIssue.limit }
        for item in stations { try item.validate() }
        for party in parties {
            try party.validate()
            if let id = party.stationID {
                guard let table = station(id) else { throw TableIssue.missing }
                guard table.fits(party.request), !table.paused || party.status == .closed else { throw TableIssue.mismatch }
            }
        }
        try checkNames()
        for table in stations { try checkTurns(at: table) }
    }

    private func checkNames() throws {
        guard Set(stations.map { $0.name.lowercased() }).count == stations.count,
              Set(parties.map { $0.request.label.lowercased() }).count == parties.count else {
            throw TableIssue.duplicate
        }
    }

    private func checkTurns(at table: TableStation) throws {
        let turns = visits(at: table.id)
        guard turns.count(where: { $0.status == .seated }) <= 1 else { throw TableIssue.occupied }
        for (first, next) in zip(turns, turns.dropFirst()) {
            if first.overlaps(next.request, reset: table.reset) { throw TableIssue.overlap }
        }
    }

    func station(_ id: UUID?) -> TableStation? {
        stations.first { $0.id == id }
    }

    func party(_ id: UUID) -> TableParty? {
        parties.first { $0.id == id }
    }

    private func index(_ id: UUID) throws -> Int {
        guard let index = parties.firstIndex(where: { $0.id == id }) else { throw TableIssue.missing }
        return index
    }

    func visits(at id: UUID) -> [TableParty] {
        parties.filter { $0.stationID == id }.sorted { $0.scheduledBefore($1) }
    }

    func search(_ query: String, status: TableStatus?) -> [TableParty] {
        parties.filter { (status == nil || status == $0.status) && $0.search(query, station: station($0.stationID)) }
            .sorted { $0.scheduledBefore($1) }
    }

    func newStation(room: TableRoom = .main) -> TableStation {
        TableStation(name: TableText.available("Table", excluding: stations.map(\.name)), room: room)
    }

    func newRequest(for table: TableStation? = nil, start: Int = 0, plan: RoomtonePlan) -> TableRequest {
        let slot = min(max(0, start), plan.durationHours * 4 - 1)
        return TableRequest(label: TableText.available("Party", excluding: parties.map(\.request.label)),
                            size: min(4, table?.seats ?? 4), start: slot,
                            span: min(4, plan.durationHours * 4 - slot))
    }

    /// Keep composite edits atomic. The caller only receives a new value when
    /// IDs, linked checks and every station's turnover constraints still hold.
    private mutating func commit(_ edit: (inout Self) throws -> Void) throws {
        var next = self
        try edit(&next)
        try next.validate()
        self = next
    }

    mutating func install(_ layout: TableLayout, plan: RoomtonePlan) throws {
        guard stations.isEmpty else { throw TableIssue.locked }
        try commit { $0.stations = layout.stations(for: plan) }
    }

    mutating func save(_ value: TableStation) throws {
        var table = value
        table.name = table.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try commit { next in
            if let i = next.stations.firstIndex(where: { $0.id == table.id }) {
                if next.stations[i].room != table.room && !next.visits(at: table.id).isEmpty { throw TableIssue.locked }
                next.stations[i] = table
            } else {
                next.stations.append(table)
            }
        }
    }

    mutating func removeStation(_ id: UUID) throws {
        guard station(id) != nil else { throw TableIssue.missing }
        guard visits(at: id).isEmpty else { throw TableIssue.locked }
        stations.removeAll { $0.id == id }
    }

    mutating func saveRequest(_ input: TableRequest, editing id: UUID? = nil,
                              at choice: TableChoice?, plan: RoomtonePlan) throws {
        var request = input
        request.clean()
        try request.validate()
        guard request.end <= plan.durationHours * 4 else { throw TableIssue.hours }
        var entry = try id.map { parties[try index($0)] } ?? TableParty(request: request)
        guard entry.status.editable else { throw TableIssue.locked }
        if let choice {
            guard request.eligibleStarts(in: plan).contains(choice.start) else { throw TableIssue.hours }
            guard choice.station.serving(plan), station(choice.station.id) == choice.station else { throw TableIssue.stale }
            if entry.stationID != choice.station.id { entry.minimum = choice.station.minimum }
            request.start = choice.start
            request.flexibility = 0
            entry.stationID = choice.station.id
            entry.status = .reserved
        } else if entry.status == .reserved {
            try entry.returnToQueue()
        }
        entry.request = request
        try commit { next in
            if let id { let i = try next.index(id); next.parties[i] = entry }
            else { next.parties.append(entry) }
        }
    }

    mutating func drop(_ id: UUID) throws {
        let i = try index(id)
        guard parties[i].status == .waiting else { throw TableIssue.locked }
        parties.remove(at: i)
    }

    mutating func change(_ id: UUID, _ action: (inout TableParty) throws -> Void) throws {
        let i = try index(id)
        try commit { try action(&$0.parties[i]) }
    }

    mutating func seat(_ id: UUID, plan: RoomtonePlan) throws {
        let entry = parties[try index(id)]
        guard entry.status == .reserved else { throw TableIssue.locked }
        guard let table = station(entry.stationID), table.serving(plan) else { throw TableIssue.closedRoom }
        guard entry.request.end <= plan.durationHours * 4 else { throw TableIssue.hours }
        try change(id) { $0.status = .seated }
    }

    /// A seated move carries the original minimum and deposit. The visit
    /// occupies the target for its whole planned window, including reset.
    mutating func move(_ id: UUID, to target: UUID, plan: RoomtonePlan) throws {
        guard let destination = station(target), destination.serving(plan) else { throw TableIssue.closedRoom }
        try change(id) { entry in
            guard entry.status == .seated, entry.stationID != target else { throw TableIssue.locked }
            entry.stationID = target
        }
    }

    mutating func extend(_ id: UUID, by quarters: Int, plan: RoomtonePlan) throws {
        try change(id) { entry in
            guard entry.status == .seated, (1...40).contains(quarters),
                  entry.request.end + quarters <= plan.durationHours * 4 else { throw TableIssue.hours }
            entry.request.span += quarters
        }
    }

    mutating func moveOrder(_ line: UUID, from source: UUID, to target: UUID) throws {
        let from = try index(source), to = try index(target)
        guard from != to, parties[from].status == .seated, parties[to].status == .seated,
              !parties[from].locked, !parties[to].locked,
              let i = parties[from].orders.firstIndex(where: { $0.id == line && $0.stage != .void }) else {
            throw TableIssue.order
        }
        try commit { next in
            let item = next.parties[from].orders.remove(at: i)
            next.parties[to].orders.append(item)
        }
    }

    mutating func finishBatch(at stage: TableOrderStage, course: TableCourse?) throws {
        guard stage == .queued || stage == .ready else { throw TableIssue.order }
        let tickets = docket(stage: stage, course: course)
        try commit { next in
            for ticket in tickets {
                let i = try next.index(ticket.party.id)
                try next.parties[i].advance(ticket.order.id, to: stage == .queued ? .ready : .delivered)
            }
        }
    }
}
