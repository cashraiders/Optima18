import Foundation

nonisolated struct ShowIssue: Identifiable {
    let time: Int
    let setID: UUID?
    let reason: String
    var critical = true
    var id: String { "\(time)-\(setID?.uuidString ?? "gap")-\(reason)" }
}

nonisolated struct ShowCast: Equatable {
    var dj: RoomtoneDJ
    var artist: RoomtoneArtist

    func performer(_ role: ShowRole) -> String {
        switch role {
        case .host: dj.title
        case .guest: artist == .resident ? "Guest needed" : artist.title
        }
    }

    func fits(_ role: ShowRole, music: RoomtoneMusic) -> Bool {
        switch role {
        case .host: dj.specialty == music
        case .guest: artist != .resident && artist.suits(music)
        }
    }

    func fee(for sets: [ShowSet]) -> Int {
        dj.fee + (sets.contains { $0.role == .guest } ? artist.fee : 0)
    }
}

/// Read-only index over a draft. The selected desk supplies the clock and
/// crowd projection, so the same running order can be rehearsed on another date.
nonisolated struct ShowNight {
    let plan: RoomtonePlan
    let cast: ShowCast
    let sets: [ShowSet]
    let forecast: RoomtoneForecast
    let occupancy: [Int]
    let slots: Int
    let assignments: [[Int]]

    init(plan: RoomtonePlan, book: ProgramBook) {
        self.plan = plan
        cast = ShowCast(dj: book.dj ?? plan.dj, artist: book.artist ?? plan.artist)
        let sorted = book.ordered()
        sets = sorted
        slots = plan.durationHours * 4
        var rows = [[Int]](repeating: [], count: slots)
        for (index, set) in sorted.enumerated() {
            for time in set.span where rows.indices.contains(time) { rows[time].append(index) }
        }
        assignments = rows
        let result = RoomtoneProjection.calculate(plan)
        forecast = result
        occupancy = Self.interpolate(result.hours)
    }

    /// Interpolation between hourly peaks estimates the shape of the room,
    /// not actual attendance. Each hour ends at its published peak.
    private static func interpolate(_ hours: [RoomtoneHour]) -> [Int] {
        var series = [Int]()
        for (index, hour) in hours.enumerated() {
            let from = index == 0 ? 0 : hours[index - 1].occupancy
            for point in 1...4 {
                series.append(from + (hour.occupancy - from) * point / 4)
            }
        }
        return series
    }

    func interval(_ span: Range<Int>) -> String {
        "\(plan.clock(at: span.lowerBound)) – \(plan.clock(at: span.upperBound)) · \(span.count * 15) min"
    }

    func covering(_ slot: Int) -> [ShowSet] {
        guard assignments.indices.contains(slot) else { return [] }
        return assignments[slot].map { sets[$0] }
    }

    func before(_ set: ShowSet) -> ShowSet? {
        covering(set.start - 1).first { $0.id != set.id && $0.end == set.start }
    }

    func after(_ set: ShowSet) -> ShowSet? {
        covering(set.end).first { $0.start == set.end }
    }

    func matches(_ text: String, role: ShowRole?) -> [ShowSet] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return sets.filter { set in
            guard role == nil || set.role == role else { return false }
            let terms = [cast.performer(set.role), set.music.title, set.note, plan.clock(at: set.start), set.opening.light.title]
                + set.cues.flatMap { [$0.note, $0.look.light.title] }
            return query.isEmpty || terms.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Treat a run of empty or overlapping slots as one actionable interval.
    func windows(where test: (Int) -> Bool) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start: Int?
        for time in assignments.indices {
            if test(assignments[time].count) {
                if start == nil { start = time }
            } else if let lower = start {
                result.append(lower..<time)
                start = nil
            }
        }
        if let lower = start { result.append(lower..<slots) }
        return result
    }

    func available(for length: Int, ignoring id: UUID? = nil) -> [Int] {
        guard length > 0, length <= slots else { return [] }
        return (0...(slots - length)).filter { start in
            (start..<(start + length)).allSatisfy { t in
                assignments[t].allSatisfy { sets[$0].id == id }
            }
        }
    }

    func conflicts(_ set: ShowSet) -> [ShowSet] {
        sets.filter { $0.id != set.id && $0.span.overlaps(set.span) }
    }

    func preflight() -> [ShowIssue] {
        var issues = windows { $0 == 0 }.map { gap in
            ShowIssue(time: gap.lowerBound, setID: nil, reason: "\(gap.count * 15) minutes without a set.")
        }
        for conflict in windows(where: { $0 > 1 }) {
            issues.append(.init(time: conflict.lowerBound, setID: covering(conflict.lowerBound).last?.id,
                                reason: "Multiple acts share the booth for \(conflict.count * 15) minutes."))
        }
        for item in sets {
            if item.end > slots {
                issues.append(.init(time: item.start, setID: item.id, reason: "This set runs past closing time."))
            }
            if item.role == .guest && cast.artist == .resident {
                issues.append(.init(time: item.start, setID: item.id, reason: "Choose an artist for the guest slot."))
            }
            if let previous = before(item), let reason = item.transitionWarning(after: previous) {
                issues.append(.init(time: item.start, setID: item.id, reason: reason, critical: false))
            }
        }
        return issues.sorted { $0.time < $1.time }
    }

    /// Only fields represented by the single setup on the desk are proposed.
    /// The rest of the timetable belongs to the stage team.
    func recommendation() -> RoomtonePlan {
        var output = plan
        output.dj = cast.dj
        output.artist = sets.contains { $0.role == .guest } ? cast.artist : .resident
        let music = Dictionary(grouping: sets, by: \.music).mapValues { $0.reduce(0) { $0 + $1.length } }
        if let winner = dominant(music, keep: plan.music) { output.music = winner }
        if let winner = dominant(lightingTime(), keep: plan.lighting) { output.lighting = winner }
        return output
    }

    private func dominant<T: RoomtoneChoice>(_ times: [T: Int], keep existing: T) -> T? {
        guard let maximum = times.values.max() else { return nil }
        if times[existing] == maximum { return existing }
        return T.allCases.first { times[$0] == maximum }
    }

    func lightingTime() -> [RoomtoneLighting: Int] {
        sets.reduce(into: [:]) { totals, set in
            totals.merge(set.durations(), uniquingKeysWith: +)
        }
    }

    func runningTime(_ role: ShowRole) -> Int {
        sets.reduce(0) { $0 + ($1.role == role ? $1.length * 15 : 0) }
    }

    func bestSlot(in span: Range<Int>) -> Int? {
        span.filter { occupancy.indices.contains($0) }.max { occupancy[$0] < occupancy[$1] }
    }

    func audience(in span: Range<Int>) -> Int {
        span.reduce(0) { result, time in
            result + (occupancy.indices.contains(time) ? occupancy[time] * 15 : 0)
        }
    }

    /// The reference curve rises with the forecast crowd and softens over
    /// the last half hour. A late wave can still keep the closer energetic.
    func target(at slot: Int) -> Int {
        guard occupancy.indices.contains(slot) else { return 1 }
        let fraction = Double(occupancy[slot]) / Double(max(forecast.peakOccupancy, 1))
        let windDown = max(0, slot - slots + 3)
        return max(1, 2 + Int((7 * fraction).rounded()) - windDown * 2)
    }

    func alignment(_ set: ShowSet) -> Int {
        var good = 0, total = 0
        for slot in set.span where occupancy.indices.contains(slot) {
            let weight = max(1, occupancy[slot])
            if set.look(at: slot).meets(target(at: slot)) { good += weight }
            total += weight
        }
        return total == 0 ? 0 : good * 100 / total
    }

    func energyScore() -> Int {
        let total = max(1, occupancy.reduce(0, +))
        let aligned = assignments.indices.reduce(0) { matched, time in
            guard assignments[time].count == 1, let set = covering(time).first,
                  set.look(at: time).meets(target(at: time)) else { return matched }
            return matched + occupancy[time]
        }
        return aligned * 100 / total
    }

    func fitScore(for cast: ShowCast) -> Int {
        var points = 0, possible = 0
        for set in sets {
            let weight = audience(in: set.span)
            if cast.fits(set.role, music: set.music) { points += weight }
            possible += weight
        }
        return points * 100 / max(1, possible)
    }

    func strongestGenre(for role: ShowRole) -> RoomtoneMusic {
        let music = sets.filter { $0.role == role }
        let weights = Dictionary(grouping: music, by: \.music).mapValues { items in
            items.reduce(0) { $0 + audience(in: $1.span) }
        }
        return dominant(weights, keep: plan.music) ?? plan.music
    }

    func orderCast(ceiling: Int, onlyNative: Bool) -> [ShowCast] {
        let hasGuest = sets.contains { $0.role == .guest }
        let artists: [RoomtoneArtist] = hasGuest ? RoomtoneArtist.allCases.filter { $0 != .resident } : [.resident]
        var eligible: [(choice: ShowCast, score: Int, fee: Int)] = []
        for dj in RoomtoneDJ.allCases {
            for artist in artists {
                let choice = ShowCast(dj: dj, artist: artist)
                let cost = choice.fee(for: sets)
                guard cost <= ceiling else { continue }
                if onlyNative && !plan.theme.accentMusic.contains(dj.specialty) { continue }
                eligible.append((choice, fitScore(for: choice), cost))
            }
        }
        return eligible.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.fee < b.fee
        }.map(\.choice)
    }

    func eventTimes() -> [Int] {
        var events = Set([0, slots])
        for set in sets {
            events.insert(set.start)
            events.insert(set.end)
            for cue in set.cues { events.insert(cue.offset + set.start) }
        }
        return events.filter { $0 <= slots }.sorted()
    }

    func breakdown(at index: Int) -> String {
        guard index < slots else { return "Close the room and clear the booth." }
        let playing = covering(index)
        if playing.isEmpty { return "No set scheduled. Hold the house lights." }
        if playing.count > 1 { return "Conflicting sets. Check the stage order." }
        let set = playing[0]
        if index == set.start {
            let cue = before(set) == nil ? "Open set" : set.handoff.rawValue
            return [cue, set.note].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let cue = set.cues.first(where: { $0.offset == index - set.start }) {
            return cue.note.isEmpty ? "Change to \(cue.look.light.title)" : cue.note
        }
        return "Hold the current look."
    }
}
