import Foundation

nonisolated struct FinancePartner: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var name = ""
    var percent = 10

    func validate() throws {
        try FinanceError.title(name)
        guard (1...100).contains(percent) else { throw FinanceError("Choose a share from 1 to 100%.") }
    }
}

nonisolated struct FinancePayment: Codable, Equatable, Sendable, Identifiable {
    let partner: FinancePartner
    let cents: Int
    var id: UUID { partner.id }
}

nonisolated struct FinanceSplit: Codable, Equatable, Sendable {
    var reserve = 0
    var partners: [FinancePartner] = []

    func validate() throws {
        try FinanceError.values(reserve)
        try FinanceError.records(partners, limit: 12, label: "partners")
        try partners.forEach { try $0.validate() }
        try FinanceError.unique(partners.map(\.name))
        guard unassigned() >= 0 else { throw FinanceError("Partner shares exceed 100%. Lower one of the percentages.") }
    }

    mutating func save(_ item: FinancePartner) throws {
        var next = self
        if let index = partners.firstIndex(where: { $0.id == item.id }) { next.partners[index] = item }
        else { next.partners.append(item) }
        try next.validate()
        self = next
    }

    mutating func equalize() {
        guard !partners.isEmpty else { return }
        let base = 100 / partners.count, extra = 100 % partners.count
        for index in partners.indices {
            partners[index].percent = base + (index < extra ? 1 : 0)
        }
    }

    func unassigned() -> Int {
        100 - partners.reduce(0) { $0 + $1.percent }
    }

    func pool(_ net: Int) -> Int {
        max(0, net - reserve)
    }

    /// Keep the house share intact and distribute leftover cents by fractional
    /// remainder. Tied partners retain the order in which they were entered.
    func payouts(_ net: Int) -> [FinancePayment] {
        let amount = pool(net)
        let products = partners.map { amount * $0.percent }
        let total = amount * (100 - unassigned()) / 100
        let extra = total - products.reduce(0) { $0 + $1 / 100 }
        let order = products.indices.sorted { products[$0] % 100 > products[$1] % 100 }
        let winners = Set(order.prefix(extra))
        return partners.indices.map { index in
            FinancePayment(partner: partners[index], cents: products[index] / 100 + (winners.contains(index) ? 1 : 0))
        }
    }

    func house(_ net: Int) -> Int {
        net - payouts(net).reduce(0) { $0 + $1.cents }
    }

    func statement(_ net: Int, title: String) -> String {
        var rows = [title, "Margin \(ClubMoney.display(net))",
                    "Reserve target \(ClubMoney.display(reserve)) · Pool \(ClubMoney.display(pool(net)))"]
        rows += payouts(net).map { "\($0.partner.name) · \($0.partner.percent)% · \(ClubMoney.display($0.cents))" }
        rows.append("House · \(ClubMoney.display(house(net)))")
        return rows.joined(separator: "\n")
    }
}

/// A shift can have several readings. They are snapshots, never additive
/// transactions, and leave the underlying journal available for correction.
nonisolated struct FinanceCloseout: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    let name: String
    let captured: Date
    let entries: Int
    let sales: Int
    let costs: Int
    let forecast: Int
    let cash: Int
    let counted: Int
    let split: FinanceSplit
    var net: Int { sales - costs }
    var variance: Int { counted - cash }

    func validate() throws {
        try FinanceError.title(name)
        guard (1...400).contains(entries),
              (0...40_000_000_000).contains(sales), (0...40_000_000_000).contains(costs),
              (-20_000_000_000_000...20_000_000_000_000).contains(forecast),
              (-41_000_000_000...41_000_000_000).contains(cash), (0...20_000_000).contains(counted),
              (-62_135_596_800..<253_402_300_800).contains(captured.timeIntervalSince1970) else {
            throw FinanceError("Check closeout date, journal figures and count.")
        }
        try split.validate()
    }

    func movement(from other: Self) -> [(String, Int)] {
        [("Sales", sales - other.sales), ("Costs", costs - other.costs),
         ("Net change", net - other.net), ("Drawer difference", variance - other.variance)]
    }

    func brief() -> String {
        [name, captured.formatted(date: .abbreviated, time: .shortened), "\(entries) posted entries",
         "Sales \(ClubMoney.display(sales)) · Costs \(ClubMoney.display(costs))",
         "Expected cash \(ClubMoney.display(cash)) · Counted \(ClubMoney.display(counted))",
         "Difference \(ClubMoney.display(variance))",
         split.statement(net, title: "Settlement estimate")].joined(separator: "\n")
    }
}

extension FinanceBook {
    nonisolated func reading(name: String, plan: RoomtonePlan, now: Date = Date()) throws -> FinanceCloseout {
        guard !ledger.isEmpty else { throw FinanceError("Post an entry before saving a closeout.") }
        guard !ledger.contains(where: \.pending) else { throw FinanceError("Post or discard pending entries first.") }
        guard till.counted else { throw FinanceError("Confirm the cash count first, even if the drawer is empty.") }
        let report = FinanceForecast(plan: plan, budget: budget)
        let posted = actual()
        let item = FinanceCloseout(name: name, captured: now, entries: ledger.count,
                                   sales: posted.sales, costs: posted.costs, forecast: report.totals.net,
                                   cash: till.expected(actual(.cash)), counted: till.countedTotal(), split: distribution)
        try item.validate()
        return item
    }

    nonisolated mutating func saveCloseout(_ item: FinanceCloseout, plan: RoomtonePlan) throws {
        let current = try reading(name: item.name, plan: plan, now: item.captured)
        var copy = current
        copy.id = item.id
        guard copy == item else { throw FinanceError("Figures changed. Review the closeout again.") }
        try FinanceError.records(history + [item], limit: 24, label: "closeouts")
        history.insert(item, at: 0)
    }
}
