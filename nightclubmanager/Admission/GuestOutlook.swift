import Foundation

/// A quarter ledger keeps the group order stable when two releases start
/// together. Admissions consume this same order at the modeled door.
nonisolated struct GuestWave: Equatable, Sendable {
    let count: Int
    let price: Int
    let group: UUID
}

nonisolated struct GuestOutlook: Sendable {
    let plan: RoomtonePlan
    let batches: [[GuestWave]]
    let forecast: RoomtoneForecast
    let income: Int
    let entered: [UUID: Int]
    let totals: [Int]
    let doors: Int
    var turnout: Int { totals.reduce(0, +) }
    var net: Int { forecast.net - doors * 12 + income }

    init(_ book: GuestBook, plan: RoomtonePlan, variation: Int = 0) throws {
        try book.validate()
        guard plan.isValidForDesk, (-100...100).contains(variation) else { throw DoorIssue.values }
        guard !book.groups.isEmpty else { throw DoorIssue.empty }
        guard book.outOfHours(plan).isEmpty else { throw DoorIssue.unplaced }
        self.plan = plan
        batches = Self.arrange(book.groups, slots: plan.durationHours * 4, variation: variation)
        totals = batches.map { $0.reduce(0) { $0 + $1.count } }
        var conditions = RoomtoneConditions()
        conditions.invitations = totals
        forecast = RoomtoneProjection.calculate(plan, under: conditions)
        doors = forecast.hours.reduce(0) { $0 + $1.admitted }
        (income, entered) = Self.settle(batches, limit: doors)
    }

    private static func arrange(_ groups: [GuestGroup], slots: Int, variation: Int) -> [[GuestWave]] {
        var schedule = [[GuestWave]](repeating: [], count: slots)
        for group in groups {
            for (offset, number) in group.distribution(adjusting: variation).enumerated() where number > 0 {
                schedule[group.start + offset].append(.init(count: number, price: group.price, group: group.id))
            }
        }
        return schedule
    }

    private static func settle(_ schedule: [[GuestWave]], limit: Int) -> (Int, [UUID: Int]) {
        var places = limit, cash = 0
        var entries: [UUID: Int] = [:]
        for batch in schedule.joined() {
            if places == 0 { break }
            let accepted = min(places, batch.count)
            cash += accepted * batch.price
            entries[batch.group, default: 0] += accepted
            places -= accepted
        }
        return (cash, entries)
    }

    /// The desk accepts four arrival families. Compare cumulative head counts
    /// so the fitted curve minimizes how long arrivals are shifted in time.
    func closestPlan() -> RoomtonePlan {
        var candidate = plan
        candidate.expectedGuests = min(1200, max(40, turnout))
        var best = Int.max, match = candidate.arrival
        for pattern in RoomtoneArrival.allCases {
            candidate.arrival = pattern
            let estimate = RoomtoneProjection.distributeAdmissions(candidate)
            var deviation = 0, distance = 0
            for (actual, modeled) in zip(totals, estimate) {
                deviation += actual - modeled
                distance += abs(deviation)
            }
            if distance < best { best = distance; match = pattern }
        }
        candidate.arrival = match
        return candidate
    }

    func busiestWindow(quarters: Int) -> (start: Int, guests: Int)? {
        guard quarters > 0, quarters <= totals.count, turnout > 0 else { return nil }
        var count = totals.prefix(quarters).reduce(0,+)
        var peak = (0, count)
        for slot in quarters..<totals.count {
            count += totals[slot] - totals[slot - quarters]
            if count > peak.1 { peak = (slot - quarters + 1, count) }
        }
        return peak
    }

    func doorAlternative(maximumWait: Int) -> RoomtonePlan? {
        var candidate = plan
        var terms = RoomtoneConditions()
        terms.invitations = totals
        for hosts in 1...10 {
            candidate.doorCrew = hosts
            let run = RoomtoneProjection.calculate(candidate, under: terms)
            if run.waitMinutes <= maximumWait, run.hours.reduce(0, { $0 + $1.admitted }) == turnout {
                return candidate
            }
        }
        return nil
    }

    func doorBrief(_ book: GuestBook) -> String {
        var rows = ["\(plan.title) · Guest windows", "\(turnout) expected · \(doors) admitted · \(forecast.waitMinutes) min peak wait"]
        let ordered = book.list(query: "", channel: nil, pending: false)
        for group in ordered {
            rows.append("\(group.bookingWindow(plan)) · \(group.label) · \(entered[group.id, default: 0]) projected entries")
        }
        rows.append("Simulated door income $\(income) · margin $\(net)")
        return rows.joined(separator: "\n")
    }

    func namedArrivals(slot: Int, book: GuestBook) -> [(String, Int)] {
        guard batches.indices.contains(slot) else { return [] }
        return batches[slot].compactMap { batch in
            guard let item = book.groups.first(where: { $0.id == batch.group }) else { return nil }
            return (item.label, batch.count)
        }
    }
}

/// Greedy interval placement accounts for queue carry, not just the largest
/// batch. Arrived and pinned groups are never displaced. Keep the original
/// timings when the full rehearsal shows no benefit.
nonisolated enum DoorBalancer {
    private static func queueCost(_ loads: [Int], rate: Int) -> Int {
        var backlog = 0, peak = 0, total = 0
        for load in loads {
            backlog = max(0, backlog + load - rate)
            peak = max(peak, backlog)
            total += backlog
        }
        return backlog * 5000 + peak * 50 + total
    }

    private static func chooseSlot(_ group: GuestGroup, over occupied: [Int], rate: Int) -> Int {
        let expected = group.distribution()
        var winner = group.start, best = Int.max
        for slot in 0...(occupied.count - expected.count) {
            var next = occupied
            for (position, value) in expected.enumerated() { next[slot + position] += value }
            let cost = queueCost(next, rate: rate) * 100 + abs(group.start - slot)
            if cost < best { best = cost; winner = slot }
        }
        return winner
    }

    static func balance(_ book: GuestBook, plan: RoomtonePlan) throws -> GuestBook {
        let original = try GuestOutlook(book, plan: plan)
        var proposal = book
        var load = Array(repeating: 0, count: plan.durationHours * 4)
        let order = book.groups.sorted { a, b in
            let fixedA = a.pinned || a.arrived > 0, fixedB = b.pinned || b.arrived > 0
            if fixedA != fixedB { return fixedA }
            return a.issued == b.issued ? a.label < b.label : a.issued > b.issued
        }
        for var group in order {
            if !group.pinned && group.arrived == 0 {
                group.start = chooseSlot(group, over: load, rate: plan.doorCrew * 6)
                try proposal.save(group)
            }
            for (index, count) in group.distribution().enumerated() { load[group.start + index] += count }
        }
        let revised = try GuestOutlook(proposal, plan: plan)
        let first = (original.turnout - original.doors, original.forecast.waitMinutes, original.forecast.maxQueue)
        let second = (revised.turnout - revised.doors, revised.forecast.waitMinutes, revised.forecast.maxQueue)
        return second < first ? proposal : book
    }
}

