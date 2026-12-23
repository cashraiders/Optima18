import Foundation

/// All times in a rota are offsets from doors. Changing the date or crossing
/// midnight never changes which shift hour a person has agreed to work.
nonisolated enum CrewRole: String, Codable, Hashable, CaseIterable, Sendable {
    case door = "Door", bar = "Bar", floor = "Floor"

    var basePay: Int {
        switch self { case .door: 22; case .bar: 24; case .floor: 20 }
    }

    var symbol: String {
        switch self { case .door: "door.left.hand.open"; case .bar: "cup.and.saucer"; case .floor: "square.grid.2x2" }
    }

    func staffing(in plan: RoomtonePlan) -> Int {
        switch self { case .door: plan.doorCrew; case .bar: plan.barCrew; case .floor: plan.floorCrew }
    }

    func staff(_ plan: inout RoomtonePlan, count: Int) {
        switch self {
        case .door: plan.doorCrew = min(10, max(1, count))
        case .bar: plan.barCrew = min(12, max(1, count))
        case .floor: plan.floorCrew = min(12, max(1, count))
        }
    }

    func capacity(_ count: Int, plan: RoomtonePlan) -> Int {
        switch self {
        case .door: count * 24
        case .bar: count * plan.bar.hourlyServes * (plan.zones.contains(.sideBar) ? 6 : 5) / 5
        case .floor: count * 65
        }
    }

    func load(_ hour: RoomtoneHour) -> Int {
        switch self {
        case .door: hour.arrivals
        case .bar: hour.serves
        case .floor: hour.occupancy
        }
    }
}

nonisolated struct CrewIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }

    static func checkLabel(_ text: String) throws {
        guard !text.isEmpty, text.count <= 40, text.utf8.count <= 160,
              text == text.trimmingCharacters(in: .whitespacesAndNewlines),
              text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CrewIssue("Use a short name of up to 40 characters without line breaks.")
        }
    }
}

nonisolated struct CrewMember: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var primary: CrewRole = .door
    var extra = Set<CrewRole>()
    var available = Set(0..<10)
    var limit = 8
    var premium = 0

    var roles: Set<CrewRole> { extra.union([primary]) }

    func validate() throws {
        try CrewIssue.checkLabel(name)
        guard !extra.contains(primary), available.isSubset(of: 0..<10),
              (1...10).contains(limit), (0...40).contains(premium) else {
            throw CrewIssue("Check the skills, availability and hourly premium for \(name).")
        }
    }

    mutating func promote(_ role: CrewRole) {
        guard primary != role else { return }
        extra.remove(role)
        extra.insert(primary)
        primary = role
    }

    func availabilitySummary(duration: Int) -> String {
        let open = available.filter { $0 < duration }.count
        if open == 0 { return "Off tonight" }
        return "\(min(open, limit))h available · +$\(premium)/h"
    }

    /// The starter pool uses fictional call signs. Primary roles match the
    /// working plan, with two relief workers in addition to the base team.
    static func house(for plan: RoomtonePlan) -> [Self] {
        let names = ["Blue", "Copper", "Rain", "Wave", "Lemon", "Glow", "Wind", "Iris", "Silver", "Cloud", "Leaf", "Ice"]
        var staff = [Self]()
        for (index, role) in CrewRole.allCases.enumerated() {
            let neighbor = CrewRole.allCases[(index + 1) % CrewRole.allCases.count]
            for seat in 0..<role.staffing(in: plan) {
                let extra: Set<CrewRole> = seat.isMultiple(of: 3) ? [neighbor] : []
                staff.append(Self(name: "\(names[seat]) \(role.rawValue)", primary: role, extra: extra))
            }
        }
        staff.append(Self(name: "Nova", primary: .floor, extra: [.bar, .door], premium: 4))
        staff.append(Self(name: "Lumen", primary: .door, extra: [.bar, .floor], premium: 3))
        return staff
    }
}

nonisolated enum CrewBasis: String, Codable, CaseIterable, Sendable {
    case desk = "Desk counts", hourly = "Hourly load", reserve = "Load plus reserve"
}

nonisolated enum CrewPriority: String, Codable, CaseIterable, Sendable {
    case fairness = "Even hours", economy = "Lower cost", continuity = "Fewer handovers"
}

/// Budget and pay settings are game rules. All prices are simulated dollars.
nonisolated struct CrewRules: Codable, Equatable, Sendable {
    var basis: CrewBasis = .hourly
    var priority: CrewPriority = .fairness
    var reservePercent = 15
    var maxStreak = 4
    var overtimeAfter = 6
    var nightBonus = 2
    var budget = 1_800
    var capSpending = false

    func validate() throws {
        guard (0...50).contains(reservePercent), (2...10).contains(maxStreak),
              (1...10).contains(overtimeAfter), (0...20).contains(nightBonus),
              (100...40_000).contains(budget) else {
            throw CrewIssue("The crew budget or shift limits are out of range.")
        }
    }
}

nonisolated struct CrewDuty: Codable, Hashable, Sendable {
    let member: UUID
    let hour: Int
    var role: CrewRole
    var pinned = false
}

/// A saved sheet can contain off-screen hours if the night is shortened.
/// They stay available for a later extension unless explicitly discarded.
nonisolated struct CrewSheet: Codable, Equatable, Sendable {
    static let poolLimit = 48
    var members = [CrewMember]()
    var duties = [CrewDuty]()
    var rules = CrewRules()

    func validate() throws {
        try rules.validate()
        guard members.count <= Self.poolLimit, duties.count <= members.count * 10,
              Set(members.map(\.id)).count == members.count,
              Set(members.map { $0.name.lowercased() }).count == members.count else {
            throw CrewIssue("Use distinct crew names and a maximum of \(Self.poolLimit) people.")
        }
        for member in members { try member.validate() }
        let teams = Dictionary(grouping: duties, by: \.member)
        for (id, calls) in teams {
            guard let person = members.first(where: { $0.id == id }) else {
                throw CrewIssue("The rota refers to a person outside this crew.")
            }
            try check(person, calls: calls)
        }
    }

    func check(_ person: CrewMember, calls: [CrewDuty]) throws {
        let hours = Set(calls.map(\.hour))
        guard hours.count == calls.count else { throw CrewIssue("\(person.name) already has a post in this hour.") }
        guard hours.isSubset(of: person.available) else { throw CrewIssue("\(person.name) is off in this hour.") }
        guard calls.allSatisfy({ person.roles.contains($0.role) }) else {
            throw CrewIssue("\(person.name) needs a different skill for this post.")
        }
        guard calls.count <= person.limit else { throw CrewIssue("\(person.name) is over the hours limit.") }
        guard Self.longestRun(hours) <= rules.maxStreak else {
            throw CrewIssue("\(person.name) needs a break after \(rules.maxStreak) hours.")
        }
    }

    static func longestRun(_ hours: Set<Int>) -> Int {
        var streak = 0, longest = 0
        for offset in 0..<10 {
            streak = hours.contains(offset) ? streak + 1 : 0
            longest = max(longest, streak)
        }
        return longest
    }

    mutating func save(_ person: CrewMember) throws {
        try person.validate()
        guard !members.contains(where: { $0.name.lowercased() == person.name.lowercased() && $0.id != person.id }) else {
            throw CrewIssue("That name is already on the team.")
        }
        if let index = members.firstIndex(where: { $0.id == person.id }) {
            try check(person, calls: duties.filter { $0.member == person.id })
            members[index] = person
        } else {
            guard members.count < Self.poolLimit else { throw CrewIssue("The crew pool is full.") }
            members.append(person)
        }
    }

    mutating func remove(_ id: UUID) {
        members.removeAll { $0.id == id }
        duties.removeAll { $0.member == id }
    }

    mutating func clearUnpinned(duration: Int) {
        duties.removeAll { $0.hour < duration && !$0.pinned }
    }

    mutating func releaseLaterHours(_ duration: Int) {
        duties.removeAll { $0.hour >= duration }
    }

    func team(at hour: Int, role: CrewRole) -> [CrewMember] {
        let working = Set(duties.lazy.filter { $0.hour == hour && $0.role == role }.map(\.member))
        return members.filter { working.contains($0.id) }
    }

    func shifts(for person: UUID, duration: Int) -> [CrewDuty] {
        duties.filter { $0.member == person && $0.hour < duration }.sorted { $0.hour < $1.hour }
    }

    /// A manual edit explicitly replaces any existing post, including a pin.
    /// No part of a range edit is applied if even one hour cannot be staffed.
    mutating func assign(_ id: UUID, hours: Range<Int>, to post: CrewRole?, pinned: Bool) throws {
        guard let person = members.first(where: { $0.id == id }), !hours.isEmpty,
              hours.lowerBound >= 0, hours.upperBound <= 10 else { throw CrewIssue("Select an active person and valid hours.") }
        var proposed = duties.filter { $0.member != id || !hours.contains($0.hour) }
        if let post {
            proposed += hours.map { CrewDuty(member: id, hour: $0, role: post, pinned: pinned) }
            try check(person, calls: proposed.filter { $0.member == id })
        }
        duties = proposed
    }

    mutating func swap(_ first: UUID, with second: UUID, hour: Int) throws {
        guard first != second, members.contains(where: { $0.id == second }),
              let original = duties.first(where: { $0.member == first && $0.hour == hour }) else {
            throw CrewIssue("Choose a shift and a different crew member.")
        }
        let other = duties.first { $0.member == second && $0.hour == hour }
        guard !original.pinned, other?.pinned != true else { throw CrewIssue("Unpin both posts before swapping.") }
        var draft = self
        let span = hour..<(hour + 1)
        try draft.assign(first, hours: span, to: other?.role, pinned: false)
        try draft.assign(second, hours: span, to: original.role, pinned: false)
        self = draft
    }

    mutating func togglePin(_ id: UUID, hour: Int) {
        if let index = duties.firstIndex(where: { $0.member == id && $0.hour == hour }) {
            duties[index].pinned.toggle()
        }
    }

    /// Keep target-hour pins and copy everyone else as movable duties.
    mutating func copyHour(_ hour: Int, to destination: Int) throws {
        guard hour != destination, (0..<10).contains(destination), (0..<10).contains(hour) else {
            throw CrewIssue("Choose two different hours.")
        }
        var draft = self
        draft.duties.removeAll { $0.hour == destination && !$0.pinned }
        let locked = Set(draft.duties.lazy.filter { $0.hour == destination }.map(\.member))
        for call in duties where call.hour == hour && !locked.contains(call.member) {
            draft.duties.append(CrewDuty(member: call.member, hour: destination, role: call.role))
        }
        try draft.validate()
        self = draft
    }

    func filtered(search: String, skill: CrewRole?, onlyFreeAt hour: Int?) -> [CrewMember] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let busy = Set(duties.lazy.filter { $0.hour == hour }.map(\.member))
        return members.filter { person in
            if !term.isEmpty && !person.name.localizedCaseInsensitiveContains(term) { return false }
            if let skill, !person.roles.contains(skill) { return false }
            if let hour, !person.available.contains(hour) || busy.contains(person.id) { return false }
            return true
        }
    }
}

nonisolated struct CrewCopy: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let name: String
    let date: Date
    let sheet: CrewSheet
    let plan: RoomtonePlan
}

/// Captures are independent of undo. Their original night is retained to make
/// the effect of comparing different desk forecasts explicit.
nonisolated struct CrewBook: Codable, Equatable, Sendable {
    var sheet = CrewSheet()
    var copies = [CrewCopy]()
    static let copyLimit = 6

    func validate() throws {
        try sheet.validate()
        guard copies.count <= Self.copyLimit, Set(copies.map(\.id)).count == copies.count,
              Set(copies.map { $0.name.lowercased() }).count == copies.count else {
            throw CrewIssue("Invalid saved crew versions.")
        }
        for copy in copies {
            try CrewIssue.checkLabel(copy.name)
            try copy.sheet.validate()
            guard copy.plan.isValidForDesk, (-62_135_596_800..<253_402_300_800).contains(copy.date.timeIntervalSince1970) else {
                throw CrewIssue("A saved crew version has an invalid night.")
            }
        }
    }

    mutating func capture(_ name: String, for plan: RoomtonePlan) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try CrewIssue.checkLabel(title)
        guard copies.count < Self.copyLimit else { throw CrewIssue("Delete a version before saving another.") }
        guard !copies.contains(where: { $0.name.lowercased() == title.lowercased() }) else {
            throw CrewIssue("Use a different version name.")
        }
        copies.insert(CrewCopy(id: UUID(), name: title, date: Date(), sheet: sheet, plan: plan), at: 0)
    }

    mutating func restore(_ id: UUID) throws {
        guard let copy = copies.first(where: { $0.id == id }) else { throw CrewIssue("That crew version was removed.") }
        try copy.sheet.validate()
        sheet = copy.sheet
    }
}
