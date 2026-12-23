import Foundation

/// A refill rehearsal always uses the same admission and service model as the
/// night desk. Removing its stock constraint exposes the demand the team could
/// actually serve. Sales beyond the desk ceiling are not promised.
nonisolated struct SupplyDemand: Sendable {
    let plan: RoomtonePlan
    let forecast: RoomtoneForecast
    let mix: SupplyMix
    let pattern: [SupplyDrink]
    let hours: [Range<Int>]
    let needed: SupplyUnits

    init(plan: RoomtonePlan, mix: SupplyMix) {
        self.plan = plan
        self.mix = mix
        var uncapped = plan
        uncapped.stock = 3000
        forecast = RoomtoneProjection.calculate(uncapped)
        var start = 0
        hours = forecast.hours.map { hour in
            defer { start += hour.serves }
            return start..<(start + hour.serves)
        }
        pattern = mix.cycle()
        needed = Self.portions(for: Self.counts(0..<start, pattern: pattern))
    }

    /// Whole cycles are counted in bulk. Only the tail depends on the hour's
    /// offset, so hourly and full-shift requests add up without rounding drift.
    static func counts(_ span: Range<Int>, pattern: [SupplyDrink]) -> [SupplyDrink: Int] {
        let (cycles, tail) = span.count.quotientAndRemainder(dividingBy: pattern.count)
        var amounts: [SupplyDrink: Int] = [:]
        if cycles > 0 {
            for drink in pattern { amounts[drink, default: 0] += cycles }
        }
        for i in 0..<tail { amounts[pattern[(span.lowerBound + i) % pattern.count], default: 0] += 1 }
        return amounts
    }

    static func portions(for quantities: [SupplyDrink: Int]) -> SupplyUnits {
        var units: SupplyUnits = [:]
        for (drink, count) in quantities { units.add(drink.recipe, times: count) }
        return units
    }

    func hourSheet(_ hour: Int) -> SupplyUnits {
        Self.portions(for: Self.counts(hours[hour], pattern: pattern))
    }

    func target(reserve: Int) -> SupplyUnits {
        var target = needed
        for item in needed.items {
            target[item] += (needed[item] * reserve + 99) / 100
        }
        return target
    }

    func firstShortage(of item: SupplyItem, from shelf: SupplyUnits) -> RoomtoneHour? {
        var balance = shelf[item]
        for index in hours.indices {
            balance -= hourSheet(index)[item]
            if balance < 0 { return forecast.hours[index] }
        }
        return nil
    }

    func peakPrep(for item: SupplyItem) -> (label: String, units: Int)? {
        let slots = hours.indices.map { (forecast.hours[$0].clock, hourSheet($0)[item]) }
        guard let best = slots.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best
    }

    func costBreakdown() -> [(SupplyItem, Int)] {
        needed.items.map { ($0, needed[$0] * $0.specification.cents) }.sorted { $0.1 > $1.1 }
    }

    /// Find a full-case purchase that covers the longest uninterrupted run
    /// of exact orders under the budget. Its cumulative cost never decreases.
    func affordableOrder(from shelf: SupplyUnits, budget: Int) -> SupplyUnits {
        var low = 0, high = forecast.barServes
        var best: SupplyUnits = [:]
        while low < high {
            let count = (low + high + 1) / 2
            let portions = Self.portions(for: Self.counts(0..<count, pattern: pattern))
            let order = shelf.shortfall(against: portions).caseOrder()
            if order.unpacked().cost() <= budget {
                best = order
                low = count
            } else {
                high = count - 1
            }
        }
        return best
    }

    /// Compare the selected menu with the closest feasible coverage in each
    /// staffing level. Venue staffing and side bar rules stay in the projection.
    func staffingOptions(shelf: SupplyUnits) -> [SupplyCoverage] {
        let crew = max(1, plan.barCrew - 2)...min(12, plan.barCrew + 2)
        return crew.map { count in
            var candidate = plan
            candidate.barCrew = count
            let demand = count == plan.barCrew ? self : Self(plan: candidate, mix: mix)
            return SupplyService(demand: demand, opening: shelf).coverage()
        }
    }
}

nonisolated struct SupplyHour: Identifiable, Sendable {
    let slot: RoomtoneHour
    let requested: [SupplyDrink: Int]
    var poured: [SupplyDrink: Int] = [:]
    var rejected: [SupplyDrink: Int] = [:]
    var swaps: [SupplyDrink: Int] = [:]
    var id: Int { slot.id }
    var filled: Int { poured.values.reduce(0, +) }
    var substitutes: Int { swaps.values.reduce(0, +) }
    var missed: Int { slot.serves - filled }
    var used: SupplyUnits { SupplyDemand.portions(for: poured) }

    func message() -> String {
        if slot.serves == 0 { return "No service planned" }
        if missed > 0 { return "\(missed) missed · \(substitutes) switched" }
        return substitutes > 0 ? "\(substitutes) switched · none missed" : "All orders matched"
    }

    mutating func record(_ order: SupplyDrink, replacement: SupplyDrink?) {
        guard let replacement else {
            rejected[order, default: 0] += 1
            return
        }
        if replacement != order { swaps[order, default: 0] += 1 }
        poured[replacement, default: 0] += 1
    }
}

/// A preview consumes a value copy only. Accepting it appends exactly one stock
/// journal entry, even when service crosses midnight or a substitute is used.
nonisolated struct SupplyService: Sendable {
    let demand: SupplyDemand
    let opening: SupplyUnits
    let remaining: SupplyUnits
    let report: [SupplyHour]
    var used: SupplyUnits { remaining.adjustment(to: opening) }
    var filled: Int { report.reduce(0) { $0 + $1.filled } }
    var substitutes: Int { report.reduce(0) { $0 + $1.substitutes } }
    var missed: Int { demand.forecast.barServes - filled }

    init(demand: SupplyDemand, opening: SupplyUnits) {
        self.demand = demand
        self.opening = opening
        let recipes = Dictionary(uniqueKeysWithValues: demand.mix.drinks.map { ($0, $0.recipe) })
        let choices = Dictionary(uniqueKeysWithValues: demand.mix.drinks.map { ($0, demand.mix.alternatives(for: $0)) })
        var stock = opening
        var parts: [SupplyHour] = []
        for (index, span) in demand.hours.enumerated() {
            let requests = SupplyDemand.counts(span, pattern: demand.pattern)
            var hour = SupplyHour(slot: demand.forecast.hours[index], requested: requests)
            // Enough for every recipe implies that order cannot matter.
            // Otherwise process requests in order, never borrowing from a future hour.
            if stock.take(SupplyDemand.portions(for: requests)) {
                hour.poured = requests
            } else {
                Self.serveShortHour(&hour, in: span, pattern: demand.pattern,
                                    choices: choices, recipes: recipes, stock: &stock)
            }
            parts.append(hour)
        }
        remaining = stock
        report = parts
    }

    private static func serveShortHour(_ hour: inout SupplyHour, in span: Range<Int>, pattern: [SupplyDrink],
                                       choices: [SupplyDrink: [SupplyDrink]], recipes: [SupplyDrink: SupplyUnits],
                                       stock: inout SupplyUnits) {
        // Once a recipe is unavailable it stays unavailable until a delivery.
        // Short-circuit an empty shelf instead of retrying every remaining order.
        var exhausted = Set<SupplyDrink>()
        for i in span {
            let order = pattern[i % pattern.count]
            var replacement: SupplyDrink?
            for candidate in choices[order] ?? [] where !exhausted.contains(candidate) {
                if let recipe = recipes[candidate], stock.take(recipe) {
                    replacement = candidate
                    break
                }
                exhausted.insert(candidate)
            }
            hour.record(order, replacement: replacement)
        }
    }

    func stockAfter(_ slot: Int) -> SupplyUnits {
        var balance = opening
        for hour in report where hour.id <= slot { balance.add(hour.used, times: -1) }
        return balance
    }

    func sold(_ drink: SupplyDrink) -> Int {
        report.reduce(0) { $0 + ($1.poured[drink] ?? 0) }
    }

    func mixSummary() -> String {
        demand.mix.drinks.compactMap { drink -> String? in
            let count = sold(drink)
            return count > 0 ? "\(drink.title) × \(count)" : nil
        }.joined(separator: " · ")
    }

    func contribution() -> Int {
        filled * demand.plan.bar.grossPerServe * 100 - used.cost()
    }

    func guidance() -> String {
        if let first = report.first(where: { $0.missed > 0 }) {
            return "The first missed order is in the \(first.slot.clock) hour. Review the delivery list."
        }
        if substitutes > 0 {
            return "All requests can be filled with \(substitutes) switches. Order the missing ingredients to avoid substitutions."
        }
        return "The shelves cover the full mix. Extra reserve stays available for the next practice."
    }

    /// The desk accepts only a total serve cap. It does not model which
    /// ingredients ran short in a particular hour, shown separately here.
    func coverage() -> SupplyCoverage {
        var proposal = demand.plan
        proposal.stock = filled
        return SupplyCoverage(plan: proposal, target: demand.forecast.barServes,
                              switches: substitutes, ingredientCost: used.cost())
    }

    func serviceBrief() -> String {
        var rows = [demand.plan.title, demand.plan.bar.title,
                    "\(filled) filled · \(substitutes) switched · \(missed) missed", mixSummary()]
        for hour in report {
            rows.append("\(hour.slot.clock) · \(hour.filled) served · \(hour.message())")
            if !hour.used.isEmpty { rows.append(hour.used.summary()) }
        }
        rows.append("Closing balance · " + (remaining.isEmpty ? "Empty" : remaining.summary()))
        return rows.joined(separator: "\n")
    }
}

nonisolated struct SupplyCoverage: Sendable {
    let plan: RoomtonePlan
    let target: Int
    let switches: Int
    let ingredientCost: Int
    var eligible: Bool { plan.stock >= 40 }

    func deskMargin() -> Int? {
        guard eligible else { return nil }
        return RoomtoneProjection.calculate(plan).net
    }

    func estimatedReturn() -> Int {
        let crew = plan.barCrew * 24 * plan.durationHours
        return (plan.stock * plan.bar.grossPerServe - crew) * 100 - ingredientCost
    }

    func summary() -> String {
        if !eligible { return "Needs \(40 - plan.stock) more serves to reach the desk minimum" }
        if switches > 0 { return "\(switches) substitutions · \(target - plan.stock) missed" }
        return target == plan.stock ? "Full mix covered" : "\(target - plan.stock) missed"
    }
}

nonisolated struct SupplyOrder: Equatable, Sendable {
    var cases: SupplyUnits = [:]
    var cost: Int { cases.unpacked().cost() }

    mutating func setCases(_ count: Int, for item: SupplyItem, from balance: SupplyUnits) {
        cases[item] = max(0, min(balance.caseCapacity(for: item), count))
    }

    func received(at balance: SupplyUnits) -> SupplyUnits {
        var after = balance
        after.add(cases.unpacked())
        return after
    }

    func check(at balance: SupplyUnits, budget: Int) throws {
        try cases.validate()
        guard !cases.isEmpty else { throw SupplyProblem.quantity }
        guard cost <= budget * 100 else { throw SupplyProblem.budget }
        if cases.items.contains(where: { cases[$0] > balance.caseCapacity(for: $0) }) {
            throw SupplyProblem.overflow
        }
    }

    func packingList(title: String) -> String {
        let lines = cases.items.map { item in
            "\(item.title) · \(cases[item]) cases · \(item.measure(cases.unpacked()[item]))"
        }
        return ([title, "Practice delivery"] + lines + ["Total · " + supplyMoney(cost)]).joined(separator: "\n")
    }
}

nonisolated func supplyMoney(_ cents: Int) -> String {
    (Decimal(cents) / 100).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
}
