import Foundation

nonisolated struct HandoverFault: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }

    static func check(_ text: String, _ field: String, limit: Int = 64, optional: Bool = false) throws {
        if optional && text.isEmpty { return }
        guard !text.isEmpty, text.count <= limit, text.utf8.count <= limit * 4,
              text == text.trimmingCharacters(in: .whitespacesAndNewlines),
              text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw HandoverFault("Enter \(field) on one line, up to \(limit) characters.")
        }
    }

    static func collection<T: Identifiable>(_ items: [T], _ name: String, max: Int) throws {
        guard items.count <= max, Set(items.map(\.id)).count == items.count else {
            throw HandoverFault("Use up to \(max) distinct \(name).")
        }
    }

    static func checkDate(_ value: Date) throws {
        guard (-62_135_596_800..<253_402_300_800).contains(value.timeIntervalSince1970) else {
            throw HandoverFault("Choose a valid calendar date.")
        }
    }
}

/// Shared wall clock for the venue log. Quarter zero is doors. The manual clock
/// can move in either direction without changing any saved timestamps.
nonisolated struct HandoverClock {
    let plan: RoomtonePlan
    static let limits = -8...48

    var close: Int { plan.durationHours * 4 }
    var span: ClosedRange<Int> { -8...(close + 8) }

    func label(_ quarter: Int) -> String {
        let local = plan.openingHour * 4 + quarter
        let suffix = local < 0 ? " −1" : (local >= 96 ? " +1" : "")
        return plan.clock(at: quarter) + suffix
    }

    func phase(_ quarter: Int) -> HandoverPhase {
        if quarter < 0 { return .setup }
        if quarter >= close { return .wrap }
        return .service
    }

    func offset(_ quarter: Int) -> String {
        switch quarter {
        case ..<0: "\(-quarter * 15) min until doors"
        case 0: "Doors open"
        case ..<close: "\((close - quarter) * 15) min until close"
        case close: "Doors close"
        default: "\((quarter - close) * 15) min after close"
        }
    }

    func boundaries() -> [Int] {
        Array(Set([span.lowerBound, 0, close, span.upperBound] + Array(stride(from: 4, to: close, by: 4)))).sorted()
    }
}

nonisolated enum HandoverPhase: String, CaseIterable {
    case setup = "Setup", service = "Service", wrap = "Wrap"
}

nonisolated enum HandoverPriority: String, CaseIterable, Codable, Sendable {
    case urgent = "Urgent", standard = "Standard", low = "Low"
    var rank: Int {
        switch self { case .urgent: 0; case .standard: 1; case .low: 2 }
    }
}

nonisolated struct HandoverBook: Codable, Equatable, Sendable {
    var now = -4
    var checks = HandoverBoard()
    var log = HandoverLog()
    var workshop = HandoverWorkshop()
    var property = HandoverProperty()
    var reports = [HandoverReceipt]()

    func validate() throws {
        guard HandoverClock.limits.contains(now) else { throw HandoverFault("The shift clock is outside the venue hours.") }
        try checks.validate()
        try workshop.validate()
        try log.validate(assets: Set(workshop.assets.map(\.id)))
        try property.validate()
        try HandoverFault.collection(reports, "saved handovers", max: 12)
        for receipt in reports { try receipt.validate() }
    }

    func validate(for plan: RoomtonePlan) throws {
        try validate()
        let last = HandoverClock(plan: plan).span.upperBound
        let updates = log.tickets.flatMap(\.entries)
        guard now <= last,
              checks.tasks.allSatisfy({ $0.end <= last && ($0.completed ?? now) <= last }),
              updates.allSatisfy({ ($0.review ?? $0.time) <= last }),
              workshop.assets.allSatisfy({ $0.inspection <= last && ($0.visits.last?.time ?? now) <= last }),
              property.records.allSatisfy({ ($0.closed ?? $0.time) <= last }) else {
            throw HandoverFault("A handover entry falls outside this night's working hours.")
        }
    }

    func summary() -> String {
        if checks.tasks.isEmpty && log.tickets.isEmpty {
            if !reports.isEmpty { return "Saved handovers · \(reports.count)" }
            if !property.records.isEmpty { return "Lost & found · \(property.records.count) records" }
            if !workshop.assets.isEmpty { return "Equipment · \(workshop.assets.count) assets" }
            return "Assign checks and pass on shift notes"
        }
        let count = checks.tasks.filter { $0.completed == nil }.count
        return "\(count) checks left · \(log.open.count) open issues"
    }

    mutating func removeAsset(_ id: UUID) throws {
        guard !log.tickets.contains(where: { $0.asset == id }) else {
            throw HandoverFault("This asset has an issue history. Remove its closed issues first.")
        }
        workshop.assets.removeAll { $0.id == id }
    }

    func nextMilestone(after time: Int, plan: RoomtonePlan) -> Int? {
        let clock = HandoverClock(plan: plan)
        let visits = checks.tasks.filter { $0.completed == nil }.flatMap { [$0.start, $0.end] }
        let reminders = log.open.compactMap(\.review)
        return (clock.boundaries() + visits + reminders).filter { $0 > time && clock.span.contains($0) }.min()
    }
}
