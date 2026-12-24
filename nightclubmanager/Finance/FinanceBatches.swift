import Foundation

/// A single sale can mix cash and card and can incur a ticket fee. Keep the
/// cards and drawer amounts separate so later reconciliation still works.
nonisolated struct FinanceSale: Sendable {
    enum Product: Hashable, Sendable {
        case walkUp, tier(UUID), bar

        func price(plan: RoomtonePlan, budget: FinanceBudget) throws -> Int {
            switch self {
            case .walkUp: return budget.doorPrice
            case .bar: return budget.barRate(plan)
            case .tier(let id):
                guard let tier = budget.tiers.first(where: { $0.id == id }) else {
                    throw FinanceError("Choose an active ticket tier.")
                }
                return tier.unitPrice()
            }
        }

        func name(_ budget: FinanceBudget) -> String {
            switch self {
            case .walkUp: "Walk-up"
            case .bar: "Bar"
            case .tier(let id): budget.tiers.first(where: { $0.id == id })?.name ?? "Unknown tier"
            }
        }
    }

    enum Payment: String, CaseIterable, Sendable {
        case cash = "Cash", card = "Card", split = "Split"
    }

    var product = Product.walkUp
    var quantity = 1
    var hour = 0
    var payment = Payment.cash
    var card = 0
    var tendered: Int?
    var pending = false

    func validate(_ plan: RoomtonePlan) throws {
        guard (1...1_200).contains(quantity), (0..<plan.durationHours).contains(hour) else {
            throw FinanceError("Check the group size and shift hour.")
        }
        if payment == .split { try FinanceError.values(card) }
        if payment != .card, let tendered { try FinanceError.values(tendered) }
    }

    func gross(plan: RoomtonePlan, budget: FinanceBudget) throws -> Int {
        let unit = try product.price(plan: plan, budget: budget)
        guard (1...1_200).contains(quantity), unit > 0 else {
            throw FinanceError("Choose a paid item and at least one unit.")
        }
        let gross = unit * quantity
        guard gross <= ClubMoney.maximum else { throw FinanceError("Split sales over $999,999.99 into smaller groups.") }
        return gross
    }

    func fee(plan: RoomtonePlan, budget: FinanceBudget) throws -> Int {
        if product == .bar { return 0 }
        let unit = try product.price(plan: plan, budget: budget)
        return quantity * ClubMoney.portion(unit, percent: budget.feePercent)
    }

    func cashDue(_ gross: Int) throws -> Int {
        switch payment {
        case .cash: return gross
        case .card: return 0
        case .split:
            guard card > 0, card < gross else { throw FinanceError("Enter a card portion smaller than the full sale.") }
            return gross - card
        }
    }

    func change(_ gross: Int) throws -> Int {
        guard payment != .card, let tendered else { return 0 }
        let due = try cashDue(gross)
        guard tendered >= due else { throw FinanceError("Cash received is below the amount due.") }
        return tendered - due
    }

    func journalEntries(plan: RoomtonePlan, budget: FinanceBudget) throws -> [FinanceEntry] {
        try validate(plan)
        let gross = try gross(plan: plan, budget: budget)
        let cash = try cashDue(gross)
        _ = try change(gross)
        let fee = try fee(plan: plan, budget: budget)
        let label = "\(product.name(budget)) × \(quantity)"
        let category: FinanceCategory = product == .bar ? .bar : .admission
        var rows: [FinanceEntry] = []
        if cash > 0 {
            rows.append(FinanceEntry(name: label, account: .cash, category: category, amount: cash,
                                     hour: hour, pending: pending))
        }
        if gross > cash {
            rows.append(FinanceEntry(name: label, account: .card, category: category, amount: gross - cash,
                                     hour: hour, pending: pending))
        }
        if fee > 0 {
            rows.append(FinanceEntry(name: "Fee · " + label, account: .bank, category: .fee, amount: fee,
                                     hour: hour, pending: pending))
        }
        return rows
    }

    func receipt(plan: RoomtonePlan, budget: FinanceBudget) throws -> String {
        let entries = try journalEntries(plan: plan, budget: budget)
        let gross = try gross(plan: plan, budget: budget)
        let change = try change(gross)
        let description = "\(quantity) × \(product.name(budget)) · \(ClubMoney.display(gross))"
        var lines = [plan.title, plan.clock(at: hour * 4), description]
        lines += entries.filter { $0.category.kind() == .sales }.map { "\($0.account.rawValue) · \(ClubMoney.display($0.amount))" }
        if payment != .card, tendered != nil { lines.append("Change · \(ClubMoney.display(change))") }
        lines.append("Sale preview · No payment processed")
        return lines.joined(separator: "\n")
    }
}

nonisolated struct FinanceCharge: Sendable, Identifiable {
    let id: String
    let name: String
    let category: FinanceCategory
    let amount: Int

    func matches(_ item: FinanceEntry) -> Bool {
        item.category == category && item.name == name && item.amount == amount && item.reversalOf == nil
    }

    func staging(_ account: FinanceAccount, hour: Int) -> FinanceEntry {
        FinanceEntry(name: name, account: account, category: category, amount: amount, hour: hour, pending: true)
    }

    static func wages(_ plan: RoomtonePlan) -> [Self] {
        CrewRole.allCases.map { role in
            Self(id: "crew." + role.rawValue, name: role.rawValue + " crew", category: .crew,
                 amount: role.staffing(in: plan) * role.basePay * plan.durationHours * 100)
        }
    }

    static func artists(_ plan: RoomtonePlan) -> [Self] {
        var items = [Self(id: "resident", name: plan.dj.title, category: .talent, amount: plan.dj.fee * 100)]
        if plan.artist.fee > 0 {
            items.append(Self(id: "artist", name: plan.artist.title, category: .talent, amount: plan.artist.fee * 100))
        }
        return items
    }

    static func production(_ plan: RoomtonePlan) -> [Self] {
        var items = [
            Self(id: "floor", name: plan.floor.title, category: .room, amount: plan.floor.dressingCost * 100),
            Self(id: "lighting", name: plan.lighting.title, category: .room, amount: plan.lighting.setupCost * 100)
        ]
        for zone in RoomtoneZone.allCases where plan.zones.contains(zone) {
            items.append(Self(id: "zone." + zone.id, name: zone.title, category: .room, amount: zone.openingCost * 100))
        }
        return items
    }

    static func fixedExtras(_ budget: FinanceBudget) -> [Self] {
        budget.extras.filter { $0.category.kind() == .costs && $0.basis == .flat }.map { item in
            Self(id: item.id.uuidString, name: "Extra · " + item.name, category: item.category, amount: item.rate)
        }
    }

    static func options(_ plan: RoomtonePlan, budget: FinanceBudget) -> [Self] {
        wages(plan) + artists(plan) + production(plan) + fixedExtras(budget)
    }
}

extension FinanceBook {
    nonisolated func availableCharges(_ plan: RoomtonePlan) -> [FinanceCharge] {
        let reversed = Set(ledger.compactMap(\.reversalOf))
        let active = ledger.filter { !reversed.contains($0.id) }
        return FinanceCharge.options(plan, budget: budget).filter { row in
            !active.contains(where: row.matches)
        }
    }

    nonisolated mutating func recordBatch(_ entries: [FinanceEntry]) throws {
        guard !entries.isEmpty else { throw FinanceError("Select at least one entry.") }
        var copy = self
        copy.ledger += entries
        try copy.validateLedger()
        self = copy
    }

    nonisolated mutating func stageCharges(_ ids: Set<String>, plan: RoomtonePlan,
                                           account: FinanceAccount, hour: Int) throws {
        let options = availableCharges(plan).filter { ids.contains($0.id) }
        guard options.count == ids.count else { throw FinanceError("Some costs changed. Make a new selection.") }
        try recordBatch(options.map { $0.staging(account, hour: hour) })
    }
}
