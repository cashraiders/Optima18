import Foundation

nonisolated enum CrewTransfer: String, CaseIterable {
    case load = "Busiest hour", core = "Always covered", average = "Average team"
}

/// These are staffing targets against the real rehearsal, not a second
/// simulation. The bar target describes serves in that rehearsal, so it
/// excludes orders that the menu or inventory prevented the bar from filling.
nonisolated struct CrewDemand: Sendable {
    let plan: RoomtonePlan
    let forecast: RoomtoneForecast
    let rules: CrewRules
    let targets: [[CrewRole: Int]]

    init(plan: RoomtonePlan, rules: CrewRules) {
        self.plan = plan
        self.rules = rules
        let projection = RoomtoneProjection.calculate(plan)
        forecast = projection
        targets = projection.hours.map { hour in
            Dictionary(uniqueKeysWithValues: CrewRole.allCases.map { role in
                (role, Self.required(role, hour: hour, plan: plan, rules: rules))
            })
        }
    }

    /// Use integer capacity for the entire station, including the side bar
    /// bonus. Several workers can share throughput below one whole serve.
    static func required(_ role: CrewRole, hour: RoomtoneHour, plan: RoomtonePlan, rules: CrewRules) -> Int {
        if rules.basis == .desk { return role.staffing(in: plan) }
        let reserve = rules.basis == .reserve ? rules.reservePercent : 0
        let load = (role.load(hour) * (100 + reserve) + 99) / 100
        var workers = 1
        while role.capacity(workers, plan: plan) < load { workers += 1 }
        return workers
    }

    func total(role: CrewRole? = nil) -> Int {
        targets.reduce(0) { count, hour in
            if let role { return count + hour[role, default: 0] }
            return count + hour.values.reduce(0, +)
        }
    }

    func peak() -> RoomtoneHour? {
        let totals = targets.map { $0.values.reduce(0, +) }
        guard let high = totals.max(), let index = totals.firstIndex(of: high) else { return nil }
        return forecast.hours[index]
    }

    func clock(_ offset: Int) -> String {
        let dayMarker = plan.openingHour + offset >= 24 ? " +1" : ""
        return plan.clock(at: offset * 4) + dayMarker
    }

    func targetPlan() -> RoomtonePlan {
        var result = plan
        for role in CrewRole.allCases {
            role.staff(&result, count: targets.map { $0[role, default: 0] }.max() ?? 1)
        }
        return result
    }
}

nonisolated struct CrewPay: Equatable, Sendable {
    var straight = 0
    var extra = 0
    var night = 0
    var overtime = 0
    var total: Int { straight + extra + night + overtime }

    /// Overtime adds half the base post rate after the configured threshold.
    /// Midnight through 05:59 earns the night bonus. Premiums never compound.
    mutating func record(_ call: CrewDuty, for member: CrewMember, at position: Int, demand: CrewDemand) {
        straight += call.role.basePay
        extra += member.premium
        if (demand.plan.openingHour + call.hour) % 24 < 6 { night += demand.rules.nightBonus }
        if position >= demand.rules.overtimeAfter { overtime += call.role.basePay / 2 }
    }

    mutating func combine(_ line: CrewPay) {
        straight += line.straight
        extra += line.extra
        night += line.night
        overtime += line.overtime
    }

    static func price(_ calls: [CrewDuty], for member: CrewMember, demand: CrewDemand) -> CrewPay {
        var amount = CrewPay()
        for (index, call) in calls.filter({ $0.hour < demand.plan.durationHours })
            .sorted(by: { $0.hour < $1.hour }).enumerated() {
            amount.record(call, for: member, at: index, demand: demand)
        }
        return amount
    }
}

nonisolated struct CrewLine: Identifiable {
    let person: CrewMember
    let hours: [CrewDuty]
    let pay: CrewPay
    var id: UUID { person.id }

    func pauseHours() -> [Int] {
        guard let start = hours.first?.hour, let end = hours.last?.hour, start < end else { return [] }
        let booked = Set(hours.map(\.hour))
        return (start..<end).filter { !booked.contains($0) }
    }

    func rotations() -> Int {
        zip(hours, hours.dropFirst()).reduce(0) { count, pair in
            count + (pair.0.role != pair.1.role && pair.0.hour + 1 == pair.1.hour ? 1 : 0)
        }
    }

    func roleSummary() -> String {
        let mix = Dictionary(grouping: hours, by: \.role)
        let labels = CrewRole.allCases.compactMap { role in
            mix[role].map { "\(role.rawValue) \($0.count)h" }
        }
        return labels.isEmpty ? "Off duty" : labels.joined(separator: " · ")
    }

    /// Collapse contiguous posts, keeping breaks visible as gaps in time.
    func itinerary(_ demand: CrewDemand) -> String {
        var labels = [String]()
        var start = 0
        for index in hours.indices {
            let call = hours[index]
            if index + 1 < hours.count, hours[index + 1].hour == call.hour + 1, hours[index + 1].role == call.role {
                continue
            }
            labels.append("\(call.role.rawValue) \(demand.clock(hours[start].hour))–\(demand.clock(call.hour + 1))")
            start = index + 1
        }
        return labels.joined(separator: "\n")
    }
}

nonisolated struct CrewStation: Identifiable {
    let hour: Int
    let role: CrewRole
    let needed: Int
    let filled: Int
    let load: Int
    let throughput: Int
    var id: String { "\(hour)-\(role.rawValue)" }
    var short: Int { max(0, needed - filled) }
    var spare: Int { max(0, filled - needed) }

    func explain() -> String {
        let unit: String
        switch role { case .door: unit = "arrivals"; case .bar: unit = "serves"; case .floor: unit = "peak guests" }
        let suffix = throughput < load ? " · \(load - throughput) above capacity" : ""
        return "\(load) \(unit) · Capacity \(throughput)\(suffix)"
    }
}

nonisolated struct CrewOutlook {
    let sheet: CrewSheet
    let demand: CrewDemand
    let lines: [CrewLine]
    let stations: [CrewStation]
    let payroll: CrewPay
    var assigned: Int { lines.reduce(0) { $0 + $1.hours.count } }
    var gaps: Int { stations.reduce(0) { $0 + $1.short } }
    var spare: Int { stations.reduce(0) { $0 + $1.spare } }
    var budgetLeft: Int { demand.rules.budget - payroll.total }
    var coverage: Int { 100 * (demand.total() - gaps) / max(1, demand.total()) }
    var hidden: Int { sheet.duties.count - assigned }

    init(_ sheet: CrewSheet, plan: RoomtonePlan) {
        self.sheet = sheet
        let demand = CrewDemand(plan: plan, rules: sheet.rules)
        self.demand = demand
        let timecards = sheet.members.map { member in
            let calls = sheet.shifts(for: member.id, duration: plan.durationHours)
            return CrewLine(person: member, hours: calls, pay: CrewPay.price(calls, for: member, demand: demand))
        }
        lines = timecards
        payroll = timecards.reduce(into: CrewPay()) { $0.combine($1.pay) }
        stations = Self.measure(sheet, demand: demand)
    }

    private static func measure(_ sheet: CrewSheet, demand: CrewDemand) -> [CrewStation] {
        var result = [CrewStation]()
        let byHour = Dictionary(grouping: sheet.duties, by: \.hour)
        for hour in demand.forecast.hours {
            let calls = Dictionary(grouping: byHour[hour.id] ?? [], by: \.role)
            for role in CrewRole.allCases {
                let count = calls[role]?.count ?? 0
                result.append(CrewStation(hour: hour.id, role: role, needed: demand.targets[hour.id][role, default: 0],
                                          filled: count, load: role.load(hour), throughput: role.capacity(count, plan: demand.plan)))
            }
        }
        return result
    }

    func costByRole() -> [CrewRole: Int] {
        var cost = [CrewRole: Int]()
        for line in lines {
            for (index, call) in line.hours.enumerated() {
                var charge = CrewPay()
                charge.record(call, for: line.person, at: index, demand: demand)
                cost[call.role, default: 0] += charge.total
            }
        }
        return cost
    }

    func roleTotals(_ role: CrewRole) -> String {
        let group = stations.filter { $0.role == role }
        let short = group.reduce(0) { $0 + $1.short }
        let extra = group.reduce(0) { $0 + $1.spare }
        return "\(demand.total(role: role))h target · \(short)h open · \(extra)h extra"
    }

    func deficitOrder() -> [CrewStation] {
        stations.filter { $0.short > 0 }.sorted {
            if $0.short != $1.short { return $0.short > $1.short }
            return $0.hour < $1.hour
        }
    }

    func scorecard() -> String {
        let idle = lines.filter { $0.hours.isEmpty }.count
        let changes = lines.reduce(0) { $0 + $1.rotations() }
        let offRole = lines.reduce(0) { sum, line in
            sum + line.hours.filter { $0.role != line.person.primary }.count
        }
        return "\(idle) off duty · \(changes) changes of post · \(offRole)h outside primary roles"
    }

    func turnover(at hour: Int) -> [String] {
        guard hour > 0 else { return [] }
        return lines.compactMap { line in
            let left = line.hours.first { $0.hour == hour - 1 }?.role
            let right = line.hours.first { $0.hour == hour }?.role
            guard left != right else { return nil }
            return "\(line.person.name) · \(left?.rawValue ?? "Off") → \(right?.rawValue ?? "Off")"
        }
    }

    func changedPosts(from previous: CrewOutlook) -> Int {
        let duration = max(demand.plan.durationHours, previous.demand.plan.durationHours)
        let ids = Set(lines.map(\.id) + previous.lines.map(\.id))
        return ids.reduce(0) { total, id in
            let before = previous.lines.first { $0.id == id }?.hours ?? []
            let after = lines.first { $0.id == id }?.hours ?? []
            return total + (0..<duration).filter { hour in
                before.first { $0.hour == hour }?.role != after.first { $0.hour == hour }?.role
            }.count
        }
    }

    /// The desk accepts one constant headcount per role. Present each
    /// reduction policy independently and never mutate the detailed rota.
    func proposal(_ policy: CrewTransfer) -> RoomtonePlan {
        var proposed = demand.plan
        for role in CrewRole.allCases {
            let counts = stations.filter { $0.role == role }.map(\.filled)
            let count: Int
            switch policy {
            case .load: count = counts.max() ?? 0
            case .core: count = counts.min() ?? 0
            case .average: count = (counts.reduce(0, +) + counts.count - 1) / max(1, counts.count)
            }
            role.staff(&proposed, count: count)
        }
        return proposed
    }

    func callSheet() -> String {
        var rows = [demand.plan.title, "\(demand.plan.eventDate.formatted(date: .abbreviated, time: .omitted)) · +1 is next day"]
        for line in lines where !line.hours.isEmpty {
            rows.append("\(line.person.name)\n\(line.itinerary(demand))")
        }
        let open = deficitOrder().map { "\(demand.clock($0.hour)) \($0.role.rawValue) × \($0.short)" }
        if !open.isEmpty { rows.append("Unfilled posts\n" + open.joined(separator: "\n")) }
        return rows.joined(separator: "\n\n")
    }

    func paySummary() -> String {
        var totals = ["\(demand.plan.title) · Simulated crew costs"]
        for line in lines where !line.hours.isEmpty {
            totals.append("\(line.person.name) · \(line.hours.count)h · $\(line.pay.total)")
        }
        totals.append("Total $\(payroll.total) · Budget $\(sheet.rules.budget)")
        return totals.joined(separator: "\n")
    }

    func sortedLines(by order: CrewSort) -> [CrewLine] {
        lines.sorted { lhs, rhs in
            switch order {
            case .hours where lhs.hours.count != rhs.hours.count: lhs.hours.count > rhs.hours.count
            case .cost where lhs.pay.total != rhs.pay.total: lhs.pay.total > rhs.pay.total
            default: lhs.person.name.localizedStandardCompare(rhs.person.name) == .orderedAscending
            }
        }
    }
}

nonisolated enum CrewSort: String, CaseIterable {
    case name = "Name", cost = "Cost", hours = "Hours"
}
