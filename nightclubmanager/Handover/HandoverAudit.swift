import Foundation

/// A retrospective uses the complete record, independently of the clock position.
/// Only waiting times of still-open issues are measured against the manual clock.
nonisolated struct HandoverAudit {
    let clock: HandoverClock
    let book: HandoverBook
    let role: CrewRole?
    let tasks: [HandoverTask]
    let tickets: [HandoverTicket]
    let records: [HandoverRecord]
    let equipment: [HandoverAsset]

    init(clock: HandoverClock, book: HandoverBook, role: CrewRole?) {
        self.clock = clock
        self.book = book
        self.role = role
        tasks = book.checks.tasks.filter { role == nil || $0.role == role }
        tickets = book.log.tickets.filter { role == nil || $0.role == role }
        records = book.property.records.filter { role == nil || $0.area == role }
        equipment = book.workshop.assets.filter { role == nil || $0.role == role }
    }

    struct Interval: Identifiable {
        let start: Int
        let planned: Int
        let completed: Int
        let reports: Int
        var id: Int { start }
    }

    func hours() -> [Interval] {
        stride(from: clock.span.lowerBound, through: clock.span.upperBound, by: 4).map { hour in
            let window = hour..<(hour + 4)
            let planned = tasks.filter { window.contains($0.start) }.count
            let completed = tasks.compactMap(\.completed).filter(window.contains).count
            let reports = tickets.compactMap { $0.entries.first?.time }.filter(window.contains).count
            return Interval(start: hour, planned: planned, completed: completed, reports: reports)
        }.filter { $0.planned + $0.completed + $0.reports > 0 }
    }

    func progress(_ phase: HandoverPhase) -> (done: Int, total: Int) {
        let matching = tasks.filter { clock.phase($0.start) == phase }
        return (matching.filter { $0.completed != nil }.count, matching.count)
    }

    func onTimeRate() -> String {
        let completed = tasks.filter { $0.completed != nil }
        let onTime = completed.filter { ($0.completed ?? $0.end) <= $0.end }
        return ratio(onTime.count, of: completed.count)
    }

    func lateChecks() -> [HandoverTask] {
        tasks.filter { ($0.completed ?? $0.end) > $0.end }.sorted {
            ($0.completed ?? 0) - $0.end > ($1.completed ?? 0) - $1.end
        }
    }

    func minutesByPost() -> [(post: HandoverPost, assigned: Int, done: Int)] {
        HandoverPost.roster(clock.plan, role: role).map { post in
            let calls = book.checks.assigned(to: post)
            let planned = calls.reduce(0) { $0 + $1.length * 15 }
            let done = calls.filter { $0.completed != nil }.reduce(0) { $0 + $1.length * 15 }
            return (post: post, assigned: planned, done: done)
        }.filter { $0.assigned > 0 }.sorted { $0.assigned > $1.assigned }
    }

    func unstaffedMinutes() -> Int {
        tasks.filter { ($0.post ?? 0) == 0 || ($0.post ?? 0) > $0.role.staffing(in: clock.plan) }.reduce(0) {
            $0 + $1.length * 15
        }
    }

    func responseMinutes() -> [Int] {
        tickets.compactMap { item in
            guard item.entries.count > 1 else { return nil }
            return (item.entries[1].time - item.entries[0].time) * 15
        }
    }

    func resolutionMinutes() -> [Int] {
        tickets.filter { $0.state == .closed }.map { $0.age(at: book.now) }
    }

    func reopened() -> Int {
        tickets.filter { item in item.entries.dropLast().contains { $0.state == .closed } }.count
    }

    func longestWait() -> HandoverTicket? {
        tickets.filter { $0.entries.count == 1 && $0.timestamp <= book.now }.max { $0.age(at: book.now) < $1.age(at: book.now) }
    }

    func categories() -> [(topic: HandoverCategory, total: Int, pending: Int)] {
        HandoverCategory.allCases.compactMap { topic in
            let items = tickets.filter { $0.category == topic }
            guard !items.isEmpty else { return nil }
            return (topic, items.count, items.filter { $0.state != .closed }.count)
        }
    }

    func assetChanges() -> (recovered: Int, failed: Int) {
        let restored = equipment.filter { asset in
            asset.condition == .ready && (asset.initial == .out || asset.visits.contains { $0.condition == .out })
        }
        let unavailable = equipment.filter { $0.condition == .out }
        return (restored.count, unavailable.count)
    }

    func topCosts() -> [HandoverAsset] {
        Array(equipment.filter { $0.cost() > 0 }.sorted { $0.cost() > $1.cost() }.prefix(5))
    }

    func turnaroundMinutes() -> [Int] {
        records.filter { $0.kind == .found }.compactMap { item in item.closed.map { ($0 - item.time) * 15 } }
    }

    func returns() -> String {
        let found = records.filter { $0.kind == .found }
        return ratio(found.filter { $0.closed != nil }.count, of: found.count)
    }

    func waitingProperty() -> (stored: Int, missing: Int) {
        let open = records.filter { $0.closed == nil }
        return (open.filter { $0.kind == .found }.count, open.filter { $0.kind == .lost }.count)
    }

    func medianLabel(_ values: [Int]) -> String {
        guard !values.isEmpty else { return "—" }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        let sum = sorted[middle] + sorted[(sorted.count - 1) / 2]
        return sum.isMultiple(of: 2) ? "\(sum / 2) min" : "\(sum / 2).5 min"
    }

    private func ratio(_ count: Int, of total: Int) -> String {
        guard total > 0 else { return "—" }
        return "\((count * 100 + total / 2) / total)%"
    }

    func summary() -> String {
        let scope = role?.rawValue ?? "All teams"
        var lines = ["\(clock.plan.title) · \(scope)", "Shift review · \(clock.label(book.now))"]
        for phase in HandoverPhase.allCases {
            let value = progress(phase)
            if value.total > 0 { lines.append("\(phase.rawValue) · \(value.done) of \(value.total) checks done") }
        }
        lines.append("On time · \(onTimeRate()) of completed checks")
        lines.append("Issues · \(tickets.count) logged · \(resolutionMinutes().count) closed · \(reopened()) reopened")
        lines.append("Median reply · \(medianLabel(responseMinutes()))")
        lines.append("Median resolution · \(medianLabel(resolutionMinutes()))")
        lines.append("Service · $\(book.workshop.spending(role: role)) spent · \(assetChanges().failed) out of use")
        let outstanding = waitingProperty()
        lines.append("Property · \(outstanding.stored) stored · \(outstanding.missing) missing")
        return lines.joined(separator: "\n")
    }
}
