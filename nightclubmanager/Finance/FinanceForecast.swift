import Foundation

nonisolated struct FinanceLine: Identifiable, Sendable {
    let category: FinanceCategory
    let name: String
    let value: Int
    var id: FinanceCategory { category }
}

nonisolated struct FinanceTotals: Sendable {
    private var values: [FinanceCategory: Int] = [:]
    var sales: Int { sum(.sales) }
    var costs: Int { -sum(.costs) }
    var net: Int { sales - costs }
    var transfers: Int { sum(.transfers) }

    mutating func record(_ category: FinanceCategory, _ value: Int) {
        values[category, default: 0] += value
    }

    func sum(_ kind: FinanceCategory.Kind) -> Int {
        values.reduce(0) { $0 + ($1.key.kind() == kind ? $1.value : 0) }
    }

    func lines(_ kind: FinanceCategory.Kind, includeZero: Bool = false) -> [FinanceLine] {
        FinanceCategory.group(kind).compactMap { key in
            let amount = values[key, default: 0]
            guard includeZero || amount != 0 else { return nil }
            return FinanceLine(category: key, name: key.rawValue, value: amount)
        }
    }

    /// Positive deltas improve margin for both income and spending categories.
    func differences(from other: Self) -> [FinanceLine] {
        FinanceCategory.allCases.compactMap { key in
            guard key.kind() != .transfers else { return nil }
            let delta = values[key, default: 0] - other.values[key, default: 0]
            return delta == 0 ? nil : FinanceLine(category: key, name: key.rawValue, value: delta)
        }.sorted { abs($0.value) > abs($1.value) }
    }
}

nonisolated struct FinanceHour: Identifiable, Sendable {
    let id: Int
    let title: String
    let net: Int
    let cumulative: Int
    let guests: Int
    let serves: Int
}

nonisolated struct FinanceForecast: Sendable {
    let plan: RoomtonePlan
    let budget: FinanceBudget
    let model: RoomtoneForecast
    let guests: Int
    let batches: [FinanceBatch]
    let totals: FinanceTotals

    init(plan: RoomtonePlan, budget: FinanceBudget, forecast: RoomtoneForecast? = nil) {
        let model = forecast ?? RoomtoneProjection.calculate(plan)
        let guests = model.hours.reduce(0) { $0 + $1.admitted }
        let batches = budget.tickets(count: guests)
        let costs = NightCharges(plan)
        var totals = FinanceTotals()
        totals.record(.crew, -costs.wages * 100)
        totals.record(.room, -costs.room * 100)
        totals.record(.talent, -costs.bookings * 100)
        totals.record(.bar, model.barServes * budget.barRate(plan))
        for batch in batches {
            totals.record(.admission, batch.gross)
            totals.record(.fee, -batch.fees)
        }
        for item in budget.extras {
            totals.record(item.category, item.signedTotal(guests: guests, serves: model.barServes, hours: plan.durationHours))
        }
        self.plan = plan
        self.budget = budget
        self.model = model
        self.guests = guests
        self.batches = batches
        self.totals = totals
    }

    func withBudget(_ alternative: FinanceBudget) -> Self {
        Self(plan: plan, budget: alternative, forecast: model)
    }

    func amount(_ item: FinanceExtra) -> Int {
        item.signedTotal(guests: guests, serves: model.barServes, hours: plan.durationHours)
    }

    func averageTicket() -> Int? {
        guard guests > 0 else { return nil }
        return (batches.reduce(0) { $0 + $1.gross } + guests / 2) / guests
    }

    func unusedSeats() -> Int {
        batches.reduce(0) { $0 + max(0, ($1.places ?? 0) - $1.sold) }
    }

    func requiredRate(for target: Int) -> Int? {
        guard let last = batches.last else { return nil }
        let base = totals.net - last.gross + last.fees
        if base >= target { return 0 }
        guard last.sold > 0, budget.feePercent < 100 else { return nil }
        // Per-ticket fees round to cents. Binary search finds the cheapest
        // gross price that actually clears the target after this rounding.
        var low = 0, high = ClubMoney.maximum
        while low < high {
            let mid = low + (high - low) / 2
            let take = mid - ClubMoney.portion(mid, percent: budget.feePercent)
            if base + take * last.sold >= target { high = mid }
            else { low = mid + 1 }
        }
        return base + (low - ClubMoney.portion(low, percent: budget.feePercent)) * last.sold >= target ? low : nil
    }

    func requiredServes(for target: Int) -> Int? {
        let rate = budget.barRate(plan) + budget.extras.filter { $0.basis == .drink }
            .reduce(0) { $0 + $1.signedTotal(guests: 0, serves: 1, hours: 0) }
        let gap = target - (totals.net - rate * model.barServes)
        if gap <= 0 { return 0 }
        guard rate > 0 else { return nil }
        return (gap + rate - 1) / rate
    }

    func openingBalance() -> Int {
        let fixed = budget.extras.filter { $0.basis == .flat }.reduce(0) { $0 + amount($1) }
        return fixed - 100 * NightCharges(plan).total
    }

    /// Charge the desk's base costs and flat extras before doors. Attribute
    /// usage-based extras, tier revenue and fees to the hour they occur in.
    func timeline() -> [FinanceHour] {
        var balance = openingBalance(), cursor = 0
        let variable = budget.extras.filter { $0.basis != .flat }
        return model.hours.map { hour in
            let sales = budget.tickets(from: cursor, count: hour.admitted)
            let ticketNet = sales.reduce(0) { $0 + $1.gross - $1.fees }
            let extras = variable.reduce(0) {
                $0 + $1.signedTotal(guests: hour.admitted, serves: hour.serves, hours: 1)
            }
            let net = ticketNet + hour.serves * budget.barRate(plan) + extras
            balance += net
            cursor += hour.admitted
            return FinanceHour(id: hour.id, title: hour.clock, net: net, cumulative: balance,
                               guests: hour.admitted, serves: hour.serves)
        }
    }

    func firstPositiveHour() -> String? {
        if openingBalance() >= 0 { return "Before doors" }
        guard let hour = timeline().first(where: { $0.cumulative >= 0 }) else { return nil }
        return plan.clock(at: (hour.id + 1) * 4)
    }

    func workingCapital() -> Int {
        let low = timeline().map(\.cumulative).min() ?? 0
        return -min(0, low, openingBalance())
    }

    func notes() -> [String] {
        var notes: [String] = []
        if guests < plan.expectedGuests {
            notes.append("Revenue uses \(guests) admissions. Guests still outside at closing pay no cover.")
        }
        if unusedSeats() > 0 {
            notes.append("\(unusedSeats()) tier places go unused. A walk-up price change has no effect at this turnout.")
        }
        if budget.feePercent == 100 { notes.append("All ticket revenue goes to fees.") }
        if let serves = requiredServes(for: budget.target), serves > plan.stock {
            notes.append("Bar sales alone cannot reach your target with opening stock.")
        }
        if totals.net < budget.target {
            notes.append("Short of target by \(ClubMoney.display(budget.target - totals.net)).")
        }
        return notes
    }
}

nonisolated struct FinanceStress: Equatable, Sendable {
    var turnout = 100
    var demand = 100
    var staffSpeed = 100
    var supply = 100
    var premium = 0

    func calculate(_ source: FinanceForecast) -> FinanceForecast {
        var conditions = RoomtoneConditions()
        conditions.attendance = Double(turnout) / 100
        conditions.drinkDemand = Double(demand) / 100
        conditions.doorSpeed = Double(staffSpeed) / 100
        conditions.barSpeed = conditions.doorSpeed
        conditions.availableStock = Double(supply) / 100
        let model = RoomtoneProjection.calculate(source.plan, under: conditions)
        let price = min(ClubMoney.maximum, max(0, source.budget.doorPrice + premium * 100))
        return FinanceForecast(plan: source.plan, budget: source.budget.priced(at: price), forecast: model)
    }

    func turnoutCurve(_ source: FinanceForecast) -> [(Int, Int)] {
        stride(from: 50, through: 150, by: 10).map { point in
            var scenario = self
            scenario.turnout = point
            return (point, scenario.calculate(source).totals.net)
        }
    }

    static func cases() -> [(String, Self)] {
        [("Quiet night", Self(turnout: 70, demand: 80)),
         ("Stock delay", Self(supply: 50)),
         ("Late crew", Self(staffSpeed: 75)),
         ("Full house", Self(turnout: 130, demand: 125)),
         ("Higher cover", Self(turnout: 90, premium: 5))]
    }
}
