import Foundation

nonisolated enum CrewBuildMode: String, CaseIterable {
    case refill = "Fill openings", rebuild = "Rebuild around pins"
}

nonisolated enum CrewBlock: String, CaseIterable {
    case untrained = "Missing skill", scheduled = "Already working"
    case absent = "Unavailable", limit = "Hours limit", rest = "Break needed", budget = "Over budget"
}

nonisolated struct CrewOffer {
    let member: UUID
    let cost: Int
    let preference: Int
}

/// Deterministic greedy allocator. At each hour it gives first refusal to
/// the scarcest role. A second pass tries a same-hour reassignment where a
/// qualified colleague can backfill the old post. This is a feasible draft,
/// not an optimality claim. The decision trace uses the same eligibility
/// rules as the automatic builder.
nonisolated struct CrewBuilder {
    let demand: CrewDemand
    let pool: [CrewMember]
    private var calendar: [UUID: [CrewDuty]]
    private var charged: [UUID: Int]
    private var filled: [[CrewRole: Int]]
    private var cost: Int
    private var reserved: Int { demand.rules.budget - cost }

    init(_ sheet: CrewSheet, plan: RoomtonePlan, mode: CrewBuildMode = .refill) {
        var base = sheet
        if mode == .rebuild { base.clearUnpinned(duration: plan.durationHours) }
        let outlook = CrewOutlook(base, plan: plan)
        demand = outlook.demand
        pool = base.members
        calendar = Dictionary(grouping: base.duties, by: \.member)
        charged = Dictionary(uniqueKeysWithValues: outlook.lines.map { ($0.id, $0.pay.total) })
        cost = outlook.payroll.total
        filled = Array(repeating: [:], count: plan.durationHours)
        for station in outlook.stations { filled[station.hour][station.role] = station.filled }
    }

    private func vacancy(_ role: CrewRole, at hour: Int) -> Int {
        max(0, demand.targets[hour][role, default: 0] - filled[hour][role, default: 0])
    }

    /// Reprice all calls for one person. Inserting a cheaper post early in
    /// the night can move a costlier late post into overtime.
    private func difference(_ member: CrewMember, with calls: [CrewDuty]) -> Int {
        let revised = CrewPay.price(calls, for: member, demand: demand)
        return revised.total - charged[member.id, default: 0]
    }

    private func blocked(_ member: CrewMember, at hour: Int, role: CrewRole) -> CrewBlock? {
        guard member.roles.contains(role) else { return .untrained }
        guard member.available.contains(hour) else { return .absent }
        let calls = calendar[member.id, default: []]
        guard !calls.contains(where: { $0.hour == hour }) else { return .scheduled }
        guard calls.count < member.limit else { return .limit }
        let occupied = Set(calls.map(\.hour)).union([hour])
        if CrewSheet.longestRun(occupied) > demand.rules.maxStreak { return .rest }
        return nil
    }

    private func rank(_ member: CrewMember, hour: Int, role: CrewRole, delta: Int) -> Int {
        let active = calendar[member.id, default: []].filter { $0.hour < demand.plan.durationHours }
        let last = active.first { $0.hour == hour - 1 }
        let sameStation = last?.role == role
        let mismatch = member.primary == role ? 0 : 1
        switch demand.rules.priority {
        case .economy: return 100 * delta + mismatch * 10 + active.count
        case .fairness: return 1_000 * active.count + mismatch * 100 + delta
        case .continuity: return (sameStation ? 0 : 1_000) + (last == nil ? 150 : 0) + mismatch * 100 + delta
        }
    }

    private func offer(_ member: CrewMember, hour: Int, role: CrewRole, credit: Int = 0) -> CrewOffer? {
        guard blocked(member, at: hour, role: role) == nil else { return nil }
        let call = CrewDuty(member: member.id, hour: hour, role: role)
        let cost = difference(member, with: calendar[member.id, default: []] + [call])
        guard !demand.rules.capSpending || cost <= reserved + credit else { return nil }
        return CrewOffer(member: member.id, cost: cost, preference: rank(member, hour: hour, role: role, delta: cost))
    }

    /// Cost of removing one post, including any resulting drop in overtime.
    func refund(_ duty: CrewDuty, for member: CrewMember) -> Int {
        let reduced = calendar[member.id, default: []].filter { $0 != duty }
        return -difference(member, with: reduced)
    }

    /// For an unqualified but otherwise available reserve, price a hypothetical
    /// new skill against exactly the same spending and rest constraints.
    func relief(_ person: CrewMember, for duty: CrewDuty, credit: Int) -> CrewOffer? {
        guard duty.member != person.id, duty.hour < demand.plan.durationHours else { return nil }
        var trained = person
        if person.primary != duty.role { trained.extra.insert(duty.role) }
        return offer(trained, hour: duty.hour, role: duty.role, credit: credit)
    }

    func shortlist(_ role: CrewRole, at hour: Int) -> [CrewOffer] {
        let choices = pool.compactMap { offer($0, hour: hour, role: role) }
        return choices.sorted { $0.preference < $1.preference }
    }

    func blockers(_ role: CrewRole, at hour: Int) -> [String] {
        var causes = [CrewBlock: Int]()
        for member in pool {
            if let cause = blocked(member, at: hour, role: role) { causes[cause, default: 0] += 1 }
            else if offer(member, hour: hour, role: role) == nil { causes[.budget, default: 0] += 1 }
        }
        return CrewBlock.allCases.compactMap { reason in
            causes[reason].map { "\(reason.rawValue) × \($0)" }
        }
    }

    private mutating func accept(_ offer: CrewOffer, role: CrewRole, hour: Int) {
        let call = CrewDuty(member: offer.member, hour: hour, role: role)
        calendar[offer.member, default: []].append(call)
        charged[offer.member, default: 0] += offer.cost
        cost += offer.cost
        filled[hour][role, default: 0] += 1
    }

    /// Smaller candidate surplus comes first. Equal values retain station
    /// order, and equal candidate scores retain the user's crew order.
    private func stationOrder(_ hour: Int) -> [CrewRole] {
        let open = CrewRole.allCases.filter { vacancy($0, at: hour) > 0 }
        let options = open.map { role in
            (role, shortlist(role, at: hour).count - vacancy(role, at: hour))
        }
        return options.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private mutating func dispatch(_ hour: Int, role: CrewRole) {
        let ranked = shortlist(role, at: hour)
        for choice in ranked.prefix(vacancy(role, at: hour)) {
            if demand.rules.capSpending && choice.cost > reserved { continue }
            accept(choice, role: role, hour: hour)
        }
    }

    private mutating func move(_ person: CrewMember, from old: CrewDuty, to role: CrewRole) -> Bool {
        guard var calls = calendar[person.id],
              let index = calls.firstIndex(of: old), !old.pinned, person.roles.contains(role) else { return false }
        calls[index].role = role
        let delta = difference(person, with: calls)
        guard !demand.rules.capSpending || delta <= reserved else { return false }
        calendar[person.id] = calls
        charged[person.id, default: 0] += delta
        cost += delta
        filled[old.hour][old.role, default: 0] -= 1
        filled[old.hour][role, default: 0] += 1
        return true
    }

    /// An exchange commits both sides together. Existing anchors and frozen
    /// hours can never be moved by a repair.
    private mutating func repair(_ hour: Int, missing: CrewRole) -> Bool {
        for member in pool where member.roles.contains(missing) {
            guard let post = calendar[member.id]?.first(where: { $0.hour == hour }),
                  post.role != missing, !post.pinned else { continue }
            var trial = self
            guard trial.move(member, from: post, to: missing) else { continue }
            if trial.vacancy(post.role, at: hour) > vacancy(post.role, at: hour) {
                guard let alternate = trial.shortlist(post.role, at: hour).first else { continue }
                trial.accept(alternate, role: post.role, hour: hour)
            }
            self = trial
            return true
        }
        return false
    }

    mutating func build(allowSwaps: Bool) -> CrewSheet {
        for hour in demand.targets.indices {
            for role in stationOrder(hour) {
                dispatch(hour, role: role)
            }
            if allowSwaps {
                for role in stationOrder(hour) {
                    for _ in 0..<vacancy(role, at: hour) {
                        if !repair(hour, missing: role) { break }
                    }
                }
            }
        }
        let duties = pool.flatMap { calendar[$0.id, default: []].sorted { $0.hour < $1.hour } }
        return CrewSheet(members: pool, duties: duties, rules: demand.rules)
    }
}

/// A trial keeps the original rota untouched until accepted. Removing a
/// worker is an explicit scenario, so even their pins are released.
nonisolated struct CrewTrial: Equatable, Sendable {
    let original: CrewSheet
    let plan: RoomtonePlan
    var mode: CrewBuildMode = .refill
    var absent: UUID?
    var swaps = true

    func preview(priority: CrewPriority) -> CrewOutlook {
        var base = original
        base.rules.priority = priority
        if let absent, let index = base.members.firstIndex(where: { $0.id == absent }) {
            let duration = plan.durationHours
            base.members[index].available.subtract(0..<duration)
            base.duties.removeAll { $0.member == absent && $0.hour < duration }
        }
        var solver = CrewBuilder(base, plan: plan, mode: mode)
        return CrewOutlook(solver.build(allowSwaps: swaps), plan: plan)
    }

    @concurrent func ranked() async throws -> [CrewOutlook] {
        var choices = [CrewOutlook]()
        for priority in CrewPriority.allCases {
            try Task.checkCancellation()
            let result = preview(priority: priority)
            try result.sheet.validate()
            choices.append(result)
        }
        return choices.sorted {
            if $0.gaps != $1.gaps { return $0.gaps < $1.gaps }
            return $0.payroll.total < $1.payroll.total
        }
    }
}
