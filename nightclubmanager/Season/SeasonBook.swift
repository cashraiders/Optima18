import Foundation

/// A civil date and an hour on the venue clock. Arithmetic runs on a fixed
/// calendar so a six-hour rehearsal always occupies six planning slots.
nonisolated struct ClubDay: Hashable, Codable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(_ date: Date, zone: TimeZone = .current) {
        let parts = Self.calendar.dateComponents(in: zone, from: date)
        year = parts.year ?? 0
        month = parts.month ?? 0
        day = parts.day ?? 0
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    func date(in zone: TimeZone = .current) -> Date? {
        guard (1900...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let parts = DateComponents(timeZone: zone, year: year, month: month, day: day)
        guard let value = Self.calendar.date(from: parts), Self(value, zone: zone) == self else { return nil }
        return value
    }

    func adding(_ unit: Calendar.Component, _ offset: Int) -> Self? {
        let zone = Self.calendar.timeZone
        guard let anchor = date(in: zone), let next = Self.calendar.date(byAdding: unit, value: offset, to: anchor) else { return nil }
        let result = Self(next, zone: zone)
        return result.date(in: zone) == nil ? nil : result
    }

    func slot(hour: Int) throws -> Int {
        guard let value = date(in: Self.calendar.timeZone) else { throw SeasonIssue.date }
        return Int(value.timeIntervalSince1970 / 3600) + hour
    }

    func matchesMonth(_ other: Self) -> Bool {
        year == other.year && month == other.month
    }

    /// The first column is Monday. Nil slots preserve alignment in partial weeks.
    func grid() -> [Self?] {
        let cal = Self.calendar
        guard let start = adding(.day, 1 - day), let first = start.date(in: cal.timeZone),
              let days = cal.range(of: .day, in: .month, for: first) else { return [] }
        let offset = (cal.component(.weekday, from: first) + 5) % 7
        return (0..<(offset + days.count)).map { $0 < offset ? nil : start.adding(.day, $0 - offset) }
    }
}

nonisolated enum SeasonIssue: LocalizedError, Equatable {
    case date, invalid, limit, missing, locked, closing, overlap(String), grouped, empty, recurrence
    var errorDescription: String? {
        switch self {
        case .date: "Choose an available calendar day between 1900 and 2200."
        case .invalid: "Check the plan, notes and setup hours."
        case .limit: "Make room in your season. Keep up to 128 dates and 60 dark days."
        case .missing: "This night has already been removed."
        case .locked: "Move this booking back to a hold before editing it."
        case .closing: "A dark day blocks part of this booking. Include setup and cleanup when picking a date."
        case .overlap(let title): "This time overlaps “\(title)”, including turnaround. Choose a different slot."
        case .grouped: "Release all confirmed dates in this series before changing the group."
        case .empty: "Select at least one night."
        case .recurrence: "Choose up to 12 dates, spaced one to eight weeks apart."
        }
    }
}

nonisolated struct ClubBooking: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var series: UUID?
    var plan: RoomtonePlan
    var day: ClubDay
    var setup = 1
    var cleanup = 1
    var confirmed = false
    var note = ""

    init(plan: RoomtonePlan) {
        self.plan = plan
        self.day = ClubDay(plan.eventDate)
    }

    /// The civil day is authoritative across time zones. The saved plan retains
    /// its own date for auditing but proposals always use the scheduled day.
    func scheduledPlan() throws -> RoomtonePlan {
        guard let date = day.date() else { throw SeasonIssue.date }
        var result = plan
        result.eventDate = date
        return result
    }

    func window() throws -> Range<Int> {
        guard plan.isValidForDesk, (0...6).contains(setup), (0...6).contains(cleanup),
              note.count <= 200, note.utf8.count <= 1000 else { throw SeasonIssue.invalid }
        let open = try day.slot(hour: plan.openingHour)
        return (open - setup)..<(open + plan.durationHours + cleanup)
    }

    func moved(to target: ClubDay, copying: Bool) throws -> Self {
        guard copying || !confirmed else { throw SeasonIssue.locked }
        var next = self
        next.day = target
        next.plan = try next.scheduledPlan()
        if copying {
            next.id = UUID()
            next.series = nil
            next.confirmed = false
        }
        return next
    }

    func replacingSetup(with desk: RoomtonePlan) throws -> Self {
        guard !confirmed else { throw SeasonIssue.locked }
        var next = self
        next.plan = desk
        next.plan.eventDate = try scheduledPlan().eventDate
        return next
    }

    func repeats(count: Int, every weeks: Int) throws -> [Self] {
        guard (1...12).contains(count), (1...8).contains(weeks) else { throw SeasonIssue.recurrence }
        let key = count > 1 ? UUID() : nil
        return try (0..<count).map { index in
            guard let target = day.adding(.day, 7 * weeks * index) else { throw SeasonIssue.date }
            var item = try moved(to: target, copying: true)
            item.series = key
            item.confirmed = confirmed
            return item
        }
    }
}

nonisolated struct SeasonBook: Codable, Equatable, Sendable {
    var bookings: [ClubBooking] = []
    var dark: [ClubDay] = []

    /// Sort half-open occupancy windows together with closures. Adjacent shifts
    /// may share a boundary but setup can never consume a previous cleanup slot.
    func validate() throws {
        guard bookings.count <= 128, dark.count <= 60 else { throw SeasonIssue.limit }
        guard Set(bookings.map(\.id)).count == bookings.count, Set(dark).count == dark.count else { throw SeasonIssue.invalid }
        var spans = try bookings.map { (try $0.window(), Optional($0.plan.title)) }
        for date in dark {
            let from = try date.slot(hour: 0)
            spans.append((from..<(from + 24), nil))
        }
        spans.sort { $0.0.lowerBound < $1.0.lowerBound }
        for (one, two) in zip(spans, spans.dropFirst()) where one.0.overlaps(two.0) {
            guard let name = one.1, two.1 != nil else { throw SeasonIssue.closing }
            throw SeasonIssue.overlap(name)
        }
    }

    mutating func insert(_ items: [ClubBooking]) throws {
        guard !items.isEmpty else { throw SeasonIssue.empty }
        var proposed = self
        proposed.bookings.append(contentsOf: items)
        try proposed.validate()
        self = proposed
    }

    mutating func update(_ changed: ClubBooking) throws {
        guard let index = bookings.firstIndex(where: { $0.id == changed.id }) else { throw SeasonIssue.missing }
        guard !bookings[index].confirmed else { throw SeasonIssue.locked }
        var proposed = self
        proposed.bookings[index] = changed
        try proposed.validate()
        self = proposed
    }

    mutating func toggleStatus(_ id: UUID) throws {
        guard let index = bookings.firstIndex(where: { $0.id == id }) else { throw SeasonIssue.missing }
        bookings[index].confirmed.toggle()
    }

    mutating func toggleClosure(_ day: ClubDay) throws {
        var changed = self
        if let index = dark.firstIndex(of: day) { changed.dark.remove(at: index) }
        else { changed.dark.append(day) }
        try changed.validate()
        self = changed
    }

    func related(to booking: ClubBooking, wholeSeries: Bool) -> [ClubBooking] {
        guard wholeSeries, let key = booking.series else { return [booking] }
        return bookings.filter { $0.series == key }.sorted(by: Self.chronological)
    }

    mutating func remove(_ booking: ClubBooking, wholeSeries: Bool) throws {
        guard let current = bookings.first(where: { $0.id == booking.id }) else { throw SeasonIssue.missing }
        let group = related(to: current, wholeSeries: wholeSeries)
        guard group.allSatisfy({ !$0.confirmed }) else { throw wholeSeries ? SeasonIssue.grouped : SeasonIssue.locked }
        let removed = Set(group.map(\.id))
        bookings.removeAll { removed.contains($0.id) }
    }

    mutating func shiftSeries(_ item: ClubBooking, by days: Int) throws {
        let family = related(to: item, wholeSeries: true)
        guard item.series != nil, family.count > 1, !family.contains(where: \.confirmed) else { throw SeasonIssue.grouped }
        var proposal = self
        try proposal.remove(item, wholeSeries: true)
        let dates = try family.map { current in
            guard let day = current.day.adding(.day, days) else { throw SeasonIssue.date }
            return try current.moved(to: day, copying: false)
        }
        try proposal.insert(dates)
        self = proposal
    }

    func nextOpening(for item: ClubBooking, after day: ClubDay, copying: Bool) -> ClubDay? {
        var base = self
        if !copying { base.bookings.removeAll { $0.id == item.id } }
        for offset in 1...60 {
            guard let target = day.adding(.day, offset),
                  let candidate = try? item.moved(to: target, copying: copying) else { continue }
            if (try? base.insert([candidate])) != nil { return target }
        }
        return nil
    }

    static func chronological(_ a: ClubBooking, _ b: ClubBooking) -> Bool {
        if a.day != b.day { return a.day < b.day }
        return a.plan.openingHour < b.plan.openingHour
    }

    func search(month: ClubDay?, query: String, confirmedOnly: Bool) -> [ClubBooking] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return bookings.filter { item in
            guard (!confirmedOnly || item.confirmed), month.map({ item.day.matchesMonth($0) }) ?? true else { return false }
            let plan = item.plan
            let text = [plan.title, plan.theme.title, plan.dj.title, plan.artist.title, item.note].joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }.sorted(by: Self.chronological)
    }
}

