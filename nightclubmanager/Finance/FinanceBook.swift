import Foundation

/// Dollar inputs are stored as integer cents, including the per-ticket fee.
/// Limits also bound all intermediate products used for percentages and shares.
nonisolated enum ClubMoney {
    static let maximum = 99_999_999

    static func parse(_ raw: String) -> Int? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard parts.count <= 2, !parts.isEmpty,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let dollars = Int(parts[0]), dollars <= maximum / 100 else { return nil }
        guard parts.count == 2 else { return dollars * 100 }
        guard (1...2).contains(parts[1].count), let cents = Int(parts[1]) else { return nil }
        return dollars * 100 + cents * (parts[1].count == 1 ? 10 : 1)
    }

    static func input(_ amount: Int) -> String {
        if amount < 0 { return "" }
        return amount % 100 == 0 ? "\(amount / 100)" : String(format: "%d.%02d", amount / 100, amount % 100)
    }

    static func display(_ amount: Int) -> String {
        (Double(amount) / 100).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(amount % 100 == 0 ? 0 : 2)))
    }

    static func percent(_ value: Int, of total: Int) -> String {
        guard total > 0 else { return "—" }
        return (Double(value) / Double(total)).formatted(.percent.precision(.fractionLength(1)))
    }

    static func portion(_ amount: Int, percent: Int) -> Int {
        (amount * percent + 50) / 100
    }
}

nonisolated struct FinanceError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }

    static func title(_ text: String, max: Int = 64) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.count <= max, text.utf8.count <= max * 4,
              text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw FinanceError("Enter a name between 1 and \(max) characters on one line.")
        }
    }

    static func values(_ amounts: Int...) throws {
        guard amounts.allSatisfy({ (0...ClubMoney.maximum).contains($0) }) else {
            throw FinanceError("Enter a dollar amount from 0 to 999999.99 with up to two decimal places.")
        }
    }

    static func records<T: Identifiable>(_ items: [T], limit: Int, label: String) throws {
        guard items.count <= limit else { throw FinanceError("Keep at most \(limit) \(label).") }
        guard Set(items.map(\.id)).count == items.count else {
            throw FinanceError("Duplicate records in \(label).")
        }
    }

    static func unique(_ names: [String]) throws {
        let keys = names.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
        }
        guard Set(keys).count == keys.count else { throw FinanceError("Use a different name for each row.") }
    }
}

nonisolated enum FinanceCategory: String, CaseIterable, Codable, Sendable {
    case admission = "Tickets", bar = "Bar", partners = "Sponsorship", otherSales = "Other sales"
    case crew = "Crew", talent = "Artists", room = "Production", fee = "Fees"
    case supplies = "Supplies", promotion = "Promotion", otherCost = "Other costs"
    case deposit = "Cash added", drop = "Cash removed"

    enum Kind: String, CaseIterable {
        case sales = "Sales", costs = "Costs", transfers = "Drawer"
    }

    func kind() -> Kind {
        switch self {
        case .admission, .bar, .partners, .otherSales: .sales
        case .deposit, .drop: .transfers
        default: .costs
        }
    }

    static func group(_ kind: Kind) -> [Self] {
        allCases.filter { $0.kind() == kind }
    }

    func symbol() -> String {
        switch self {
        case .admission: "ticket"
        case .bar: "cup.and.saucer"
        case .partners: "person.2"
        case .otherSales: "bag"
        case .crew: "person.3"
        case .talent: "music.mic"
        case .room: "lightbulb"
        case .fee: "percent"
        case .supplies: "shippingbox"
        case .promotion: "megaphone"
        case .otherCost: "doc.plaintext"
        case .deposit: "arrow.down.to.line"
        case .drop: "arrow.up.to.line"
        }
    }
}

nonisolated struct FinanceTier: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var quantity = 50
    var price = 1_200
    var discount = 0

    func validate() throws {
        try FinanceError.title(name)
        try FinanceError.values(price)
        guard (1...1_200).contains(quantity), (0...100).contains(discount) else {
            throw FinanceError("Use 1–1,200 places and a discount from 0 to 100%.")
        }
    }

    func unitPrice() -> Int {
        ClubMoney.portion(price, percent: 100 - discount)
    }
}

nonisolated struct FinanceExtra: Codable, Equatable, Identifiable, Sendable {
    enum Basis: String, CaseIterable, Codable, Sendable {
        case flat = "Per night", guest = "Per admission", drink = "Per serve", hour = "Per hour"
    }

    var id = UUID()
    var name = ""
    var category: FinanceCategory = .promotion
    var basis: Basis = .flat
    var rate = 0

    func validate() throws {
        try FinanceError.title(name)
        try FinanceError.values(rate)
        guard category.kind() != .transfers, rate > 0 else {
            throw FinanceError("Budget items need a nonzero sales or cost rate.")
        }
    }

    func units(guests: Int, serves: Int, hours: Int) -> Int {
        switch basis {
        case .flat: 1
        case .guest: guests
        case .drink: serves
        case .hour: hours
        }
    }

    func signedTotal(guests: Int, serves: Int, hours: Int) -> Int {
        let quantity = units(guests: guests, serves: serves, hours: hours)
        return rate * quantity * (category.kind() == .sales ? 1 : -1)
    }
}

nonisolated struct FinanceBudget: Codable, Equatable, Sendable {
    var doorPrice = 1_200
    var barPrice: Int?
    var feePercent = 0
    var target = 0
    var tiers: [FinanceTier] = []
    var extras: [FinanceExtra] = []

    func validate() throws {
        try FinanceError.values(doorPrice, barPrice ?? 0, target)
        guard (0...100).contains(feePercent) else { throw FinanceError("Check the admission fee percentage.") }
        try FinanceError.records(tiers, limit: 12, label: "ticket tiers")
        try FinanceError.records(extras, limit: 36, label: "budget items")
        try tiers.forEach { try $0.validate() }
        try extras.forEach { try $0.validate() }
        try FinanceError.unique(tiers.map(\.name) + ["Walk-up", "Bar serve"])
        try FinanceError.unique(extras.map(\.name))
    }

    mutating func save(_ tier: FinanceTier) throws {
        var copy = self
        if let i = tiers.firstIndex(where: { $0.id == tier.id }) { copy.tiers[i] = tier }
        else { copy.tiers.append(tier) }
        try copy.validate()
        self = copy
    }

    mutating func save(_ extra: FinanceExtra) throws {
        var copy = self
        if let i = extras.firstIndex(where: { $0.id == extra.id }) { copy.extras[i] = extra }
        else { copy.extras.append(extra) }
        try copy.validate()
        self = copy
    }

    func barRate(_ plan: RoomtonePlan) -> Int {
        barPrice ?? plan.bar.grossPerServe * 100
    }

    /// The last tier is open-ended. Fees round once per ticket, even for
    /// small amounts, so splitting the sales into hours never changes net.
    func tickets(from start: Int = 0, count: Int) -> [FinanceBatch] {
        var position = 0
        var result: [FinanceBatch] = []
        for tier in tiers {
            let end = position + tier.quantity
            let sold = max(0, min(start + count, end) - max(position, start))
            result.append(FinanceBatch(name: tier.name, places: tier.quantity, sold: sold,
                                       price: tier.unitPrice(), base: tier.price, feePercent: feePercent))
            position = end
        }
        let remaining = max(0, start + count - max(position, start))
        result.append(FinanceBatch(name: "Walk-up", places: nil, sold: remaining,
                                   price: doorPrice, base: doorPrice, feePercent: feePercent))
        return result
    }

    func priced(at rate: Int) -> Self {
        var copy = self
        copy.doorPrice = rate
        return copy
    }
}

nonisolated struct FinanceBatch: Sendable {
    let name: String
    let places: Int?
    let sold: Int
    let price: Int
    let base: Int
    let feePercent: Int
    var gross: Int { sold * price }
    var fees: Int { sold * ClubMoney.portion(price, percent: feePercent) }
    var savings: Int { sold * (base - price) }
}

nonisolated struct FinancePreset: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var name: String
    var budget: FinanceBudget
}

nonisolated struct FinanceBook: Equatable, Codable, Sendable {
    var budget = FinanceBudget()
    var ledger: [FinanceEntry] = []
    var till = FinanceTill()
    var distribution = FinanceSplit()
    var presets: [FinancePreset] = []
    var history: [FinanceCloseout] = []

    func validate() throws {
        try budget.validate()
        try till.validate()
        try distribution.validate()
        try validateLedger()
        try FinanceError.records(presets, limit: 8, label: "saved budgets")
        try FinanceError.unique(presets.map(\.name))
        for item in presets {
            try FinanceError.title(item.name)
            try item.budget.validate()
        }
        try FinanceError.records(history, limit: 24, label: "closeouts")
        try history.forEach { try $0.validate() }
    }

    mutating func capture(_ name: String) throws {
        try FinanceError.title(name)
        let item = FinancePreset(name: name, budget: budget)
        let selection = presets + [item]
        try FinanceError.records(selection, limit: 8, label: "saved budgets")
        try FinanceError.unique(selection.map(\.name))
        presets = selection
    }
}
