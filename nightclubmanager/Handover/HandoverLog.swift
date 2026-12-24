import Foundation

nonisolated enum HandoverCategory: String, CaseIterable, Codable, Sendable {
    case setup = "Room setup", supply = "Stock", queue = "Queue", service = "Service"
    case equipment = "Equipment", program = "Program", other = "Other"
}

nonisolated enum HandoverStatus: String, CaseIterable, Codable, Sendable {
    case new = "Reported", active = "In progress", waiting = "Waiting", closed = "Closed"

    func actions() -> [Self] {
        switch self {
        case .new: [.active, .waiting, .closed]
        case .active: [.active, .waiting, .closed]
        case .waiting: [.waiting, .active, .closed]
        case .closed: [.active]
        }
    }

    func verb(from previous: Self) -> String {
        if self == previous { return "Add note" }
        switch self {
        case .active: return previous == .closed ? "Reopen" : "Take up"
        case .waiting: return "Put on hold"
        case .closed: return "Resolve"
        case .new: return "Report"
        }
    }
}

nonisolated struct HandoverUpdate: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var time: Int
    var state: HandoverStatus
    var note: String
    var owner = ""
    var review: Int?

    func validate() throws {
        try HandoverFault.check(note, "an update", limit: 240)
        try HandoverFault.check(owner, "a crew alias", limit: 40, optional: true)
        guard HandoverClock.limits.contains(time) else { throw HandoverFault("Choose a valid entry time.") }
        if let review {
            guard state != .closed, review > time, HandoverClock.limits.contains(review) else {
                throw HandoverFault("Choose a follow-up after the entry time for an open issue.")
            }
        }
    }
}

nonisolated struct HandoverTicket: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title = ""
    var category: HandoverCategory = .service
    var priority: HandoverPriority = .standard
    var role: CrewRole = .floor
    var asset: UUID?
    var entries = [HandoverUpdate]()
    var state: HandoverStatus { entries.last?.state ?? .new }
    var owner: String { entries.last?.owner ?? "" }
    var review: Int? { entries.last?.review }
    var timestamp: Int { entries.last?.time ?? 0 }

    func validate() throws {
        try HandoverFault.check(title, "an issue title", limit: 96)
        try HandoverFault.collection(entries, "updates per issue", max: 32)
        guard entries.first?.state == .new, asset == nil || category == .equipment else {
            throw HandoverFault("Check the initial report and equipment category.")
        }
        for item in entries { try item.validate() }
        for (prior, next) in zip(entries, entries.dropFirst()) {
            guard prior.time <= next.time, prior.state.actions().contains(next.state) else {
                throw HandoverFault("Enter issue updates in order, at or after the last entry.")
            }
        }
    }

    func matches(_ text: String) -> Bool {
        if text.isEmpty || title.localizedCaseInsensitiveContains(text) { return true }
        return entries.contains { $0.note.localizedCaseInsensitiveContains(text) || $0.owner.localizedCaseInsensitiveContains(text) }
    }

    func needsReview(at time: Int) -> Bool {
        guard state != .closed, let review else { return false }
        return review <= time
    }

    func age(at time: Int) -> Int {
        let start = entries.first?.time ?? time
        return max(0, (state == .closed ? timestamp : time) - start) * 15
    }

    func draft(_ status: HandoverStatus, now: Int) -> HandoverUpdate {
        let time = entries.isEmpty ? now : max(now, timestamp)
        let keep = status != .closed && (review ?? time) > time
        return HandoverUpdate(time: time, state: status, note: "", owner: owner, review: keep ? review : nil)
    }

    static func triage(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority.rank < rhs.priority.rank }
        if lhs.review != rhs.review { return (lhs.review ?? Int.max) < (rhs.review ?? Int.max) }
        return lhs.timestamp < rhs.timestamp
    }
}

nonisolated struct HandoverLog: Codable, Equatable, Sendable {
    enum Scope: String, CaseIterable {
        case active = "Open", review = "Review due", noOwner = "Unassigned", resolved = "Closed", all = "All"
    }
    var tickets = [HandoverTicket]()
    var open: [HandoverTicket] { tickets.filter { $0.state != .closed }.sorted(by: HandoverTicket.triage) }

    func validate(assets: Set<UUID>) throws {
        try HandoverFault.collection(tickets, "issues", max: 80)
        for ticket in tickets {
            try ticket.validate()
            if let asset = ticket.asset, !assets.contains(asset) { throw HandoverFault("An issue refers to missing equipment.") }
        }
    }

    func filtered(_ scope: Scope, category: HandoverCategory?, text: String, now: Int) -> [HandoverTicket] {
        tickets.filter { ticket in
            if let category, category != ticket.category { return false }
            guard ticket.matches(text) else { return false }
            switch scope {
            case .active: return ticket.state != .closed
            case .review: return ticket.needsReview(at: now)
            case .noOwner: return ticket.owner.isEmpty && ticket.state != .closed
            case .resolved: return ticket.state == .closed
            case .all: return true
            }
        }.sorted(by: HandoverTicket.triage)
    }

    func related(to asset: UUID) -> [HandoverTicket] {
        tickets.filter { $0.asset == asset }.sorted { $0.timestamp > $1.timestamp }
    }

    mutating func record(_ item: HandoverTicket, initial entry: HandoverUpdate) throws {
        var ticket = item
        ticket.entries = [entry]
        try ticket.validate()
        try HandoverFault.collection(tickets + [ticket], "issues", max: 80)
        tickets.insert(ticket, at: 0)
    }

    mutating func append(_ entry: HandoverUpdate, to id: UUID) throws {
        guard let index = tickets.firstIndex(where: { $0.id == id }) else { throw HandoverFault("The issue was removed.") }
        var ticket = tickets[index]
        ticket.entries.append(entry)
        try ticket.validate()
        tickets[index] = ticket
    }

    mutating func changePriority(_ priority: HandoverPriority, id: UUID) {
        if let index = tickets.firstIndex(where: { $0.id == id && $0.state != .closed }) {
            tickets[index].priority = priority
        }
    }

    mutating func removeClosed(_ id: UUID) {
        tickets.removeAll { $0.id == id && $0.state == .closed }
    }
}
