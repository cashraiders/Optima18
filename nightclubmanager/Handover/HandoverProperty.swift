import Foundation

nonisolated enum HandoverKind: String, Codable, CaseIterable, Sendable {
    case lost = "Missing", found = "Found"
}

nonisolated enum HandoverItem: String, Codable, CaseIterable, Sendable {
    case phone = "Phone", bag = "Bag", wallet = "Wallet", clothing = "Clothing", accessory = "Accessory"
    case keys = "Keys", glasses = "Glasses", other = "Other"
}

nonisolated struct HandoverRecord: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var kind: HandoverKind
    var item: HandoverItem = .other
    var time: Int
    var area: CrewRole = .floor
    var color = ""
    var detail = ""
    var storage = ""
    var reference = ""
    var match: UUID?
    var closed: Int?

    func validate() throws {
        try HandoverFault.check(reference, "a case reference", limit: 32)
        try HandoverFault.check(detail, "an item description", limit: 160)
        try HandoverFault.check(color, "a color", limit: 32, optional: true)
        try HandoverFault.check(storage, "a storage location", limit: 40, optional: kind == .lost)
        guard HandoverClock.limits.contains(time), kind != .lost || storage.isEmpty,
              closed.map({ HandoverClock.limits.contains($0) && $0 >= time }) ?? true else {
            throw HandoverFault("Check the record time, storage and return time.")
        }
    }

    var state: String {
        if closed != nil { return match != nil || kind == .found ? "Returned" : "Withdrawn" }
        return match == nil ? kind.rawValue : "Paired"
    }

    func matches(_ text: String) -> Bool {
        text.isEmpty || [reference, item.rawValue, color, detail, storage, area.rawValue].contains {
            $0.localizedCaseInsensitiveContains(text)
        }
    }

    func compatible(with other: Self) -> Bool {
        kind != other.kind && item == other.item && closed == nil && other.closed == nil && match == nil && other.match == nil
    }

    /// Signals suggest a review only. A human must still verify ownership.
    func similarities(_ other: Self) -> [String] {
        var signals = [String]()
        if !color.isEmpty && color.caseInsensitiveCompare(other.color) == .orderedSame { signals.append("Color") }
        if area == other.area { signals.append("Area") }
        if abs(time - other.time) <= 4 { signals.append("Within an hour") }
        let words = Set(detail.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 })
        let shared = words.intersection(other.detail.lowercased().split { !$0.isLetter && !$0.isNumber })
        if !shared.isEmpty { signals.append("Description") }
        return signals
    }
}

nonisolated struct HandoverProperty: Equatable, Codable, Sendable {
    enum Scope: String, CaseIterable {
        case open = "Open", missing = "Missing", stored = "In storage", paired = "Paired", closed = "Closed", all = "All"
    }
    var records = [HandoverRecord]()

    func validate() throws {
        try HandoverFault.collection(records, "lost and found records", max: 160)
        guard Set(records.map { $0.reference.lowercased() }).count == records.count else {
            throw HandoverFault("Each report needs its own case reference.")
        }
        let lookup = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        for item in records {
            try item.validate()
            if let id = item.match {
                guard let partner = lookup[id], partner.match == item.id, partner.kind != item.kind,
                      partner.item == item.item, partner.closed == item.closed else {
                    throw HandoverFault("Both halves of a pair must agree on category and return time.")
                }
            }
        }
    }

    func filtered(_ scope: Scope, query: String = "") -> [HandoverRecord] {
        records.filter { item in
            guard item.matches(query) else { return false }
            switch scope {
            case .open: return item.closed == nil
            case .missing: return item.closed == nil && item.kind == .lost
            case .stored: return item.closed == nil && item.kind == .found
            case .paired: return item.closed == nil && item.kind == .lost && item.match != nil
            case .closed: return item.closed != nil
            case .all: return true
            }
        }.sorted { $0.time > $1.time }
    }

    func candidates(for item: HandoverRecord) -> [HandoverRecord] {
        records.filter(item.compatible).sorted {
            let lhs = item.similarities($0).count, rhs = item.similarities($1).count
            return lhs == rhs ? abs($0.time - item.time) < abs($1.time - item.time) : lhs > rhs
        }
    }

    func inventory() -> [String:[HandoverRecord]] {
        Dictionary(grouping: filtered(.stored), by: { $0.storage.lowercased() })
    }

    func newRecord(_ kind: HandoverKind, time: Int) -> HandoverRecord {
        let prefix = kind == .lost ? "M" : "F"
        var next = 1
        let reserved = Set(records.map { $0.reference.uppercased() })
        while reserved.contains(prefix + String(next)) { next += 1 }
        return HandoverRecord(kind: kind, time: time, reference: prefix + String(next))
    }

    mutating func save(_ item: HandoverRecord) throws {
        var draft = self
        if let index = records.firstIndex(where: { $0.id == item.id }) { draft.records[index] = item }
        else { draft.records.insert(item, at: 0) }
        try draft.validate()
        self = draft
    }

    mutating func pair(_ id: UUID, with candidate: UUID) throws {
        guard let a = records.firstIndex(where: { $0.id == id }), let b = records.firstIndex(where: { $0.id == candidate }),
              records[a].compatible(with: records[b]) else {
            throw HandoverFault("Select an unpaired missing and found report of the same type.")
        }
        records[a].match = candidate
        records[b].match = id
    }

    mutating func separate(_ id: UUID) {
        for index in records.indices where records[index].closed == nil && (records[index].match == id || records[index].id == id) {
            records[index].match = nil
        }
    }

    mutating func close(_ id: UUID, at time: Int) throws {
        guard let item = records.first(where: { $0.id == id && $0.closed == nil }) else {
            throw HandoverFault("Select an open property record.")
        }
        var draft = self
        for index in records.indices where records[index].id == id || records[index].id == item.match {
            draft.records[index].closed = time
        }
        try draft.validate()
        self = draft
    }

    mutating func reopen(_ id: UUID) {
        for index in records.indices where records[index].id == id || records[index].match == id {
            records[index].closed = nil
        }
    }

    mutating func remove(_ id: UUID) throws {
        guard !records.contains(where: { $0.id == id && $0.match != nil }) else {
            throw HandoverFault("Reopen and unpair the property before removing a record.")
        }
        records.removeAll { $0.id == id }
    }
}
