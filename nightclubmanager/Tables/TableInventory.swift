import Foundation

nonisolated enum TableIssue: LocalizedError, Equatable {
    case label, duplicate, limit, missing, occupied, overlap, mismatch, hours, invalid, locked, closedRoom
    case order, tender, unpaid, unfinished, deposit, stale

    var errorDescription: String? {
        switch self {
        case .label: "Use a short name without line breaks. Notes can be up to 100 characters."
        case .duplicate: "Use a unique table or party name."
        case .limit: "One night can hold 48 tables and 128 parties."
        case .missing: "This table or party is no longer available."
        case .occupied: "Close the party already seated here first."
        case .overlap: "Leave time for the previous party and the table reset."
        case .mismatch: "Check seats, room and step-free access for this party."
        case .hours: "Set a service window within the current night."
        case .invalid: "Check the table settings and group size."
        case .locked: "This change would affect a recorded visit. Use another table or revise the booking first."
        case .closedRoom: "Choose an open room with a table in service."
        case .order: "Check item quantity, price and status. Each party can have up to 24 lines."
        case .tender: "Use a positive amount up to the balance. Each party can record 16 payments."
        case .unpaid: "Clear the balance before closing the visit."
        case .unfinished: "Deliver or void every open order first."
        case .deposit: "The deposit cannot exceed the agreed minimum."
        case .stale: "The book has changed. Check the latest details and try again."
        }
    }
}

nonisolated enum TableText {
    static func validate(_ text: String, limit: Int, optional: Bool = false) throws {
        guard optional || !text.isEmpty, text.count <= limit, text.utf8.count <= limit * 4,
              text.trimmingCharacters(in: .whitespacesAndNewlines) == text,
              text.rangeOfCharacter(from: .controlCharacters) == nil else { throw TableIssue.label }
    }

    static func matches(_ query: String, in fields: [String]) -> Bool {
        let combined = fields.joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            combined.localizedStandardContains(String($0))
        }
    }

    static func available(_ prefix: String, excluding used: [String]) -> String {
        let names = Set(used.map { $0.lowercased() })
        var serial = 1
        while names.contains("\(prefix) \(serial)".lowercased()) { serial += 1 }
        return "\(prefix) \(serial)"
    }

    static func window(_ plan: RoomtonePlan, start: Int, end: Int) -> String {
        let suffix = plan.openingHour * 4 + end >= 96 ? " +1d" : ""
        return "\(plan.clock(at: start)) – \(plan.clock(at: end))" + suffix
    }
}

nonisolated enum TableRoom: String, Codable, CaseIterable, Sendable {
    case main, lounge, terrace, secondRoom, sideBar

    var zone: RoomtoneZone? { RoomtoneZone(rawValue: rawValue) }
    var name: String { zone?.title ?? "Main floor" }

    func isOpen(in plan: RoomtonePlan) -> Bool {
        guard let zone else { return true }
        return plan.zones.contains(zone)
    }

    func capacity(_ plan: RoomtonePlan) -> Int {
        guard isOpen(in: plan) else { return 0 }
        return zone?.places ?? plan.floor.places
    }

    static func openRooms(_ plan: RoomtonePlan) -> [Self] {
        allCases.filter { $0.isOpen(in: plan) }
    }
}

nonisolated struct TableStation: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var room: TableRoom = .main
    var seats = 4
    var minimum = 100
    var reset = 1
    var stepFree = false
    var paused = false

    func validate() throws {
        try TableText.validate(name, limit: 28)
        guard (1...24).contains(seats), (0...10_000).contains(minimum),
              (0...4).contains(reset) else { throw TableIssue.invalid }
    }

    func fits(_ request: TableRequest) -> Bool {
        seats >= request.size && (!request.stepFree || stepFree)
            && (request.room == nil || request.room == room)
    }

    func serving(_ plan: RoomtonePlan) -> Bool {
        !paused && room.isOpen(in: plan)
    }

    func matches(_ query: String) -> Bool {
        TableText.matches(query, in: [room.name, name, stepFree ? "step-free" : "", paused ? "paused" : ""])
    }

    func features() -> String {
        var fields = ["\(seats) seats", "\(shiftMoney(minimum)) min"]
        if stepFree { fields.append("Step-free") }
        if reset > 0 { fields.append("\(reset * 15) min reset") }
        return fields.joined(separator: " · ")
    }

    func sortedBefore(_ other: Self) -> Bool {
        if room != other.room { return room.name < other.room.name }
        return name.localizedStandardCompare(other.name) == .orderedAscending
    }
}

nonisolated enum TableLayout: String, CaseIterable {
    case social = "Social pairs", booths = "Party booths", mixed = "Mixed seating"

    func stations(for plan: RoomtonePlan) -> [TableStation] {
        var result: [TableStation] = []
        for room in TableRoom.openRooms(plan) {
            let sizes = seatCounts(in: room)
            for (index, seats) in sizes.enumerated() {
                result.append(TableStation(name: "\(room.name) \(index + 1)", room: room,
                                           seats: seats, minimum: seats * 25, stepFree: index == 0))
            }
        }
        return result
    }

    private func seatCounts(in room: TableRoom) -> [Int] {
        let main = room == .main
        switch self {
        case .social: return main ? [2, 2, 2, 2, 4, 4] : [2, 2, 4]
        case .booths: return main ? [6, 8, 8, 10] : [6, 8]
        case .mixed: return main ? [2, 4, 4, 6, 8] : [2, 4, 6]
        }
    }

    func preview(_ plan: RoomtonePlan) -> String {
        let rows = stations(for: plan)
        let seats = rows.reduce(0) { $0 + $1.seats }
        return "\(rows.count) tables · \(seats) seats · \(shiftMoney(seats * 25)) per full turn"
    }
}

/// Times are relative to doors, so a change to the desk clock moves the entire
/// schedule together. A party can opt into a later start while on the waitlist.
nonisolated struct TableRequest: Equatable, Codable, Sendable {
    var label: String
    var size = 4
    var start = 0
    var span = 4
    var flexibility = 0
    var room: TableRoom?
    var stepFree = false
    var note = ""
    var end: Int { start + span }

    func validate() throws {
        try TableText.validate(label, limit: 36)
        try TableText.validate(note, limit: 100, optional: true)
        guard (1...24).contains(size), (0...12).contains(flexibility) else { throw TableIssue.invalid }
        guard (0..<40).contains(start), (1...40).contains(span), end <= 40 else { throw TableIssue.hours }
    }

    mutating func clean() {
        label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func eligibleStarts(in plan: RoomtonePlan) -> Range<Int> {
        let last = min(start + flexibility, plan.durationHours * 4 - span)
        return start..<max(start, last + 1)
    }

    func window(_ plan: RoomtonePlan) -> String {
        TableText.window(plan, start: start, end: end)
    }

    func requirements() -> String {
        var tags = ["\(size) guests", room?.name ?? "Any room"]
        if stepFree { tags.append("Step-free") }
        if flexibility > 0 { tags.append("Up to \(flexibility * 15) min later") }
        return tags.joined(separator: " · ")
    }
}
