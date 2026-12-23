import Foundation

nonisolated enum DoorIssue: LocalizedError, Equatable {
    case name, values, missing, attendance, changes, limit, duplicate, split, move, empty, unplaced
    var errorDescription: String? {
        switch self {
        case .name: "Use a group label of 1–40 characters without line breaks."
        case .values: "Check the group size, price and arrival window."
        case .missing: "This guest group no longer exists."
        case .attendance: "Check the admission count against remaining places."
        case .changes: "Reverse recorded arrivals before changing their price, time or group."
        case .limit: "The list can hold 40 groups and up to 1,200 issued places."
        case .duplicate: "Use a distinct group label."
        case .split: "Keep one issued place in each group and clear the waiting list before splitting."
        case .move: "Only unused places can move between groups."
        case .empty: "Issue at least one place first."
        case .unplaced: "Reschedule groups outside the current opening hours."
        }
    }
}

nonisolated enum GuestChannel: String, Codable, CaseIterable, Sendable {
    case advance = "Advance", walkUp = "Walk-up", guest = "Guest list", member = "Members"

    func group(label: String, size: Int, slot: Int) -> GuestGroup {
        let terms: (Int, Int)
        switch self {
        case .advance: terms = (10, 95)
        case .walkUp: terms = (16, 75)
        case .guest: terms = (0, 60)
        case .member: terms = (8, 90)
        }
        return GuestGroup(label: label, channel: self, issued: size, price: terms.0, chance: terms.1, start: slot)
    }
}

/// A batch of anonymous invitations. A reservation is a planning input, never a
/// real ticket. The door counter is an optional rehearsal of actual turnout.
nonisolated struct GuestGroup: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var label: String
    var channel: GuestChannel
    var issued: Int
    var price: Int
    var chance: Int
    var start: Int
    var span = 2
    var waiting = 0
    var arrived = 0
    var pinned = false
    var end: Int { start + span }
    var remaining: Int { issued - arrived }

    func validate() throws {
        guard !label.isEmpty, label.count <= 40, label.utf8.count <= 160,
              label.rangeOfCharacter(from: .controlCharacters) == nil,
              label.trimmingCharacters(in: .whitespacesAndNewlines) == label else { throw DoorIssue.name }
        guard (1...1200).contains(issued), (0...1200).contains(waiting), (0...issued).contains(arrived),
              (0...100).contains(price), (0...100).contains(chance), (0..<40).contains(start),
              (1...40).contains(span), end <= 40 else { throw DoorIssue.values }
    }

    func turnout(adjusting points: Int = 0) -> Int {
        let rate = min(100, max(0, chance + points))
        return max(arrived, (issued * rate + 50) / 100)
    }

    /// Integer cumulative rounding apportions the entire group, even when
    /// individual time windows are larger than the expected guest count.
    func distribution(adjusting points: Int = 0) -> [Int] {
        let total = turnout(adjusting: points)
        return (0..<span).map { ((1 + $0) * total + span / 2) / span - ($0 * total + span / 2) / span }
    }

    func isLocked(against next: Self) -> Bool {
        guard arrived > 0 else { return false }
        return price != next.price || start != next.start || span != next.span || channel != next.channel
    }

    func searchKey() -> String {
        [channel.rawValue, label, pinned ? "fixed" : "flexible", waiting > 0 ? "waitlist" : ""]
            .joined(separator: " ").lowercased()
    }

    func bookingWindow(_ plan: RoomtonePlan) -> String {
        let suffix = plan.openingHour * 4 + end >= 96 ? " +1d" : ""
        return "\(plan.clock(at: start)) – \(plan.clock(at: end))" + suffix
    }
}

nonisolated struct GuestBook: Equatable, Codable, Sendable {
    private(set) var groups: [GuestGroup] = []
    var issued: Int { groups.reduce(0) { $0 + $1.issued } }
    var spare: Int { 1200 - issued }
    var arrived: Int { groups.reduce(0) { $0 + $1.arrived } }

    func validate() throws {
        guard groups.count <= 40, Set(groups.map(\.id)).count == groups.count else { throw DoorIssue.limit }
        for item in groups { try item.validate() }
        guard issued <= 1200 else { throw DoorIssue.limit }
        guard Set(groups.map { $0.label.lowercased() }).count == groups.count else { throw DoorIssue.duplicate }
    }

    func availableLabel(_ prefix: String) -> String {
        let existing = Set(groups.map { $0.label.lowercased() })
        var trimmed = String(prefix.prefix(34))
        while trimmed.utf8.count > 154 { trimmed.removeLast() }
        if trimmed.isEmpty { trimmed = "Group" }
        var number = 1
        while existing.contains("\(trimmed) \(number)".lowercased()) { number += 1 }
        return "\(trimmed) \(number)"
    }

    func list(query: String, channel: GuestChannel?, pending: Bool) -> [GuestGroup] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        return groups.filter { item in
            if let channel, item.channel != channel { return false }
            if pending && item.remaining == 0 { return false }
            let key = item.searchKey()
            return terms.allSatisfy { key.contains($0) }
        }.sorted { $0.start == $1.start ? $0.label < $1.label : $0.start < $1.start }
    }

    func position(_ id: UUID) throws -> Int {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { throw DoorIssue.missing }
        return index
    }

    mutating func save(_ entry: GuestGroup) throws {
        var next = self
        var item = entry
        item.label = entry.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = groups.firstIndex(where: { $0.id == item.id }) {
            let old = groups[index]
            guard !old.isLocked(against: item), old.arrived == item.arrived else { throw DoorIssue.changes }
            next.groups[index] = item
        } else {
            guard item.arrived == 0 else { throw DoorIssue.attendance }
            next.groups.append(item)
        }
        try next.validate()
        self = next
    }

    mutating func drop(_ id: UUID) throws {
        let index = try position(id)
        guard groups[index].arrived == 0 else { throw DoorIssue.changes }
        groups.remove(at: index)
    }

    mutating func checkIn(_ id: UUID, change: Int) throws {
        let index = try position(id)
        let item = groups[index]
        guard change != 0, (-item.arrived...item.remaining).contains(change) else { throw DoorIssue.attendance }
        groups[index].arrived += change
    }

    mutating func releaseWaitlist(_ id: UUID, amount: Int) throws {
        let index = try position(id)
        guard amount > 0, amount <= groups[index].waiting, amount <= spare else { throw DoorIssue.limit }
        groups[index].waiting -= amount
        groups[index].issued += amount
    }

    mutating func transfer(_ count: Int, from origin: UUID, to target: UUID) throws {
        let source = try position(origin), destination = try position(target)
        guard source != destination, count > 0, count <= groups[source].remaining,
              count < groups[source].issued else { throw DoorIssue.move }
        groups[source].issued -= count
        groups[destination].issued += count
    }

    mutating func split(_ id: UUID, count: Int, newStart: Int) throws {
        let index = try position(id)
        var item = groups[index]
        guard item.waiting == 0, count > 0, count < item.issued, count <= item.remaining else { throw DoorIssue.split }
        var copy = self
        copy.groups[index].issued -= count
        item.id = UUID()
        item.label = availableLabel(item.label)
        item.start = newStart
        item.issued = count
        item.arrived = 0
        item.pinned = false
        try copy.save(item)
        self = copy
    }

    mutating func resetCounts() {
        for index in groups.indices where groups[index].arrived != 0 {
            groups[index].arrived = 0
        }
    }

    func outOfHours(_ plan: RoomtonePlan) -> [GuestGroup] {
        groups.filter { $0.end > plan.durationHours * 4 }
    }

    mutating func fitWindows(_ plan: RoomtonePlan) throws {
        let slots = plan.durationHours * 4
        let affected = groups.indices.filter { groups[$0].end > slots }
        guard affected.allSatisfy({ groups[$0].arrived == 0 && !groups[$0].pinned }) else { throw DoorIssue.unplaced }
        for index in affected {
            groups[index].span = min(slots, groups[index].span)
            groups[index].start = slots - groups[index].span
        }
    }

    /// Start with the desk's expected arrival proportions. Four independently
    /// editable blocks retain every guest including the rounding remainder.
    static func fromDesk(_ plan: RoomtonePlan) throws -> Self {
        var book = Self()
        let weights = RoomtoneProjection.distributeAdmissions(plan)
        let names = ["Opening", "Early floor", "Peak", "Late floor"]
        for (index, label) in names.enumerated() {
            let start = index * plan.durationHours
            let count = weights[start..<(start + plan.durationHours)].reduce(0,+)
            guard count > 0 else { continue }
            let item = GuestGroup(label: label, channel: .advance, issued: count, price: 12, chance: 100,
                                  start: start, span: plan.durationHours)
            try book.save(item)
        }
        return book
    }

    func byChannel() -> [(GuestChannel, [GuestGroup])] {
        let buckets = Dictionary(grouping: groups, by: \.channel)
        return GuestChannel.allCases.compactMap { key in
            guard let group = buckets[key] else { return nil }
            return (key, group)
        }
    }
}

