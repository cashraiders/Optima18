import Foundation

nonisolated struct HandoverReceipt: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var sender: String
    var receiver: String
    var note: String
    let body: String
    var acknowledged: Date?

    func validate() throws {
        try HandoverFault.check(sender, "the outgoing crew alias", limit: 40)
        try HandoverFault.check(receiver, "the incoming crew alias", limit: 40)
        try HandoverFault.check(note, "a handover note", limit: 300, optional: true)
        try HandoverFault.checkDate(date)
        if let acknowledged { try HandoverFault.checkDate(acknowledged) }
        guard !body.isEmpty, body.utf8.count <= 48_000 else {
            throw HandoverFault("This brief is too large. Pick fewer sections or one team.")
        }
    }

    func text() -> String {
        var lines = ["\(sender) → \(receiver)"]
        if !note.isEmpty { lines.append(note) }
        lines.append(body)
        return lines.joined(separator: "\n\n")
    }

    func contains(_ query: String) -> Bool {
        query.isEmpty || [sender, receiver, note, body].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

nonisolated enum HandoverTopic: String, CaseIterable {
    case overview = "Overview", checks = "Open checks", issues = "Open issues", service = "Equipment", property = "Lost & found"
}

nonisolated struct HandoverOptions {
    var topics = Set(HandoverTopic.allCases)
    var role: CrewRole?
    var includeNotes = false

    mutating func toggle(_ topic: HandoverTopic) {
        if topics.contains(topic) { topics.remove(topic) }
        else { topics.insert(topic) }
    }

    func includes(_ value: CrewRole) -> Bool {
        role == nil || value == role
    }
}

nonisolated struct HandoverBrief {
    let book: HandoverBook
    let clock: HandoverClock
    var options = HandoverOptions()

    func text() -> String {
        let sections = HandoverTopic.allCases.filter(options.topics.contains).map { topic in
            let lines = content(topic)
            return topic.rawValue.uppercased() + "\n" + (lines.isEmpty ? "None" : lines.joined(separator: "\n"))
        }
        let scope = options.role.map { $0.rawValue + " team" } ?? "All teams"
        let heading = "\(clock.plan.title) · \(clock.label(book.now)) · \(scope)"
        return ([heading] + sections).joined(separator: "\n\n")
    }

    func content(_ topic: HandoverTopic) -> [String] {
        switch topic {
        case .overview: overview()
        case .checks: checkLines()
        case .issues: issueLines()
        case .service: assetLines()
        case .property: propertyLines()
        }
    }

    private func overview() -> [String] {
        let tasks = book.checks.tasks.filter { options.includes($0.role) }
        let urgent = book.log.open.filter { options.includes($0.role) && $0.priority == .urgent }
        let gaps = tasks.filter { book.checks.warning($0, plan: clock.plan) != nil }
        return ["\(tasks.filter { $0.completed != nil }.count) of \(tasks.count) checks done",
                "\(gaps.count) coverage gaps · \(urgent.count) urgent issues",
                "Service spend · $\(book.workshop.spending(role: options.role))"]
    }

    private func checkLines() -> [String] {
        let items = book.checks.matches(.init(status: .open, role: options.role), plan: clock.plan, now: book.now)
        return items.map { item in
            var line = "\(clock.label(item.start)) · \(item.owner) · \(item.title)"
            if item.priority == .urgent { line += " [urgent]" }
            if let prior = book.checks.blocking(item) { line += " · after \(prior.title)" }
            if options.includeNotes && !item.note.isEmpty { line += " — " + item.note }
            return line
        }
    }

    private func issueLines() -> [String] {
        book.log.open.filter { options.includes($0.role) }.map { item in
            var line = "\(item.priority.rawValue) · \(item.role.rawValue) · \(item.title) · \(item.state.rawValue)"
            if let time = item.review { line += " · review \(clock.label(time))" }
            if options.includeNotes, let update = item.entries.last {
                if !update.owner.isEmpty { line += " · \(update.owner)" }
                line += " — " + update.note
            }
            return line
        }
    }

    private func assetLines() -> [String] {
        book.workshop.assets.filter { options.includes($0.role) && ($0.nextDue <= book.now || $0.condition != .ready) }.map {
            var line = "\($0.tag) · \($0.name) · \($0.condition.rawValue)"
            if $0.nextDue <= book.now { line += " · check due \(clock.label($0.nextDue))" }
            return line
        }
    }

    private func propertyLines() -> [String] {
        let open = book.property.filtered(.open).filter { options.includes($0.area) }
        let stored = open.filter { $0.kind == .found }
        return ["\(open.count - stored.count) missing reports · \(stored.count) items in storage"]
    }
}

extension HandoverBook {
    nonisolated mutating func capture(_ receipt: HandoverReceipt) throws {
        try receipt.validate()
        try HandoverFault.collection(reports + [receipt], "saved handovers", max: 12)
        reports.insert(receipt, at: 0)
    }

    nonisolated mutating func acknowledge(_ id: UUID) {
        if let index = reports.firstIndex(where: { $0.id == id && $0.acknowledged == nil }) {
            reports[index].acknowledged = Date()
        }
    }

    nonisolated func history(_ query: String, pending: Bool) -> [HandoverReceipt] {
        reports.filter { $0.contains(query) && (!pending || $0.acknowledged == nil) }
    }
}
