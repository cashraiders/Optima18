import Foundation

nonisolated enum HandoverCondition: String, Codable, CaseIterable, Sendable {
    case ready = "Ready", watch = "Monitor", out = "Out of use"
}

nonisolated struct HandoverService: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var time: Int
    var condition: HandoverCondition = .ready
    var note = ""
    var cost = 0

    func validate() throws {
        try HandoverFault.check(note, "a service note", limit: 200)
        guard HandoverClock.limits.contains(time), (0...50_000).contains(cost) else {
            throw HandoverFault("Check the service time and enter a cost up to $50,000.")
        }
    }
}

nonisolated struct HandoverAsset: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var tag = ""
    var role: CrewRole = .floor
    var initial: HandoverCondition = .ready
    var inspection = 0
    var interval = 8
    var visits = [HandoverService]()

    var condition: HandoverCondition { visits.last?.condition ?? initial }
    var nextDue: Int { visits.last.map { $0.time + interval } ?? inspection }

    func validate() throws {
        try HandoverFault.check(name, "the equipment name")
        try HandoverFault.check(tag, "an inventory tag", limit: 24)
        try HandoverFault.collection(visits, "service entries per asset", max: 24)
        guard HandoverClock.limits.contains(inspection), (1...48).contains(interval) else {
            throw HandoverFault("Choose a valid first check and service interval.")
        }
        for visit in visits { try visit.validate() }
        guard zip(visits, visits.dropFirst()).allSatisfy({ $0.time <= $1.time }) else {
            throw HandoverFault("Add service entries in time order.")
        }
    }

    func schedule(through end: Int) -> [Int] {
        guard nextDue <= end else { return [] }
        return Array(stride(from: nextDue, through: end, by: interval))
    }

    func cost() -> Int {
        visits.reduce(0) { $0 + $1.cost }
    }

    func ticket() -> HandoverTicket {
        HandoverTicket(title: "Service \(name) · \(tag)", category: .equipment, priority: condition == .out ? .urgent : .standard,
                       role: role, asset: id)
    }
}

nonisolated struct HandoverWorkshop: Codable, Equatable, Sendable {
    enum Filter: String, CaseIterable {
        case all = "All equipment", due = "Inspection due", watch = "Monitor", out = "Out of use", ready = "Ready"
    }
    var assets = [HandoverAsset]()

    func validate() throws {
        try HandoverFault.collection(assets, "assets", max: 60)
        guard Set(assets.map { $0.tag.lowercased() }).count == assets.count else { throw HandoverFault("Use a unique tag for each asset.") }
        for asset in assets { try asset.validate() }
    }

    func filtered(_ filter: Filter, text: String, now: Int) -> [HandoverAsset] {
        assets.filter { item in
            if !text.isEmpty && ![item.name, item.tag, item.role.rawValue].contains(where: { $0.localizedCaseInsensitiveContains(text) }) {
                return false
            }
            switch filter {
            case .all: return true
            case .due: return item.nextDue <= now
            case .ready: return item.condition == .ready
            case .watch: return item.condition == .watch
            case .out: return item.condition == .out
            }
        }.sorted { $0.nextDue < $1.nextDue }
    }

    mutating func save(_ item: HandoverAsset) throws {
        var draft = self
        if let index = assets.firstIndex(where: { $0.id == item.id }) { draft.assets[index] = item }
        else { draft.assets.append(item) }
        try draft.validate()
        self = draft
    }

    mutating func service(_ id: UUID, entry: HandoverService) throws {
        guard var asset = assets.first(where: { $0.id == id }) else { throw HandoverFault("Select an existing asset.") }
        asset.visits.append(entry)
        try save(asset)
    }

    func spending(role: CrewRole? = nil) -> Int {
        assets.filter { role == nil || role == $0.role }.reduce(0) { $0 + $1.cost() }
    }

    func rounds(through end: Int) -> [Int:[HandoverAsset]] {
        var schedule = [Int:[HandoverAsset]]()
        for asset in assets {
            for time in asset.schedule(through: end) { schedule[time, default: []].append(asset) }
        }
        return schedule
    }

    func nextChecks(board: HandoverBoard, through end: Int) throws -> HandoverBoard {
        var draft = board
        for item in assets where item.nextDue < end {
            let title = "Inspect \(item.name) · \(item.tag)"
            if draft.tasks.contains(where: { $0.title == title && $0.start == item.nextDue }) { continue }
            let priority: HandoverPriority = item.condition == .out ? .urgent : .standard
            draft.tasks.append(HandoverTask(title: title, role: item.role, priority: priority, start: item.nextDue))
        }
        try draft.validate()
        return draft
    }
}
