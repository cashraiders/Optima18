import Foundation

nonisolated enum FinanceAccount: String, Codable, CaseIterable, Sendable {
    case cash = "Cash", card = "Card", bank = "Bank"

    func symbol() -> String {
        switch self {
        case .cash: "banknote"
        case .card: "creditcard"
        case .bank: "building.columns"
        }
    }
}

nonisolated struct FinanceEntry: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var name = ""
    var account: FinanceAccount = .cash
    var category: FinanceCategory = .admission
    var amount = 0
    var hour = 0
    var pending = false
    var reversalOf: UUID?

    func validate() throws {
        try FinanceError.title(name, max: 96)
        try FinanceError.values(amount)
        guard amount > 0 else { throw FinanceError("Enter an amount above zero.") }
        guard (-1...10).contains(hour) else { throw FinanceError("Choose a shift hour.") }
        if category.kind() == .transfers && account != .cash {
            throw FinanceError("Drawer movements must use cash.")
        }
        if reversalOf != nil && pending { throw FinanceError("A reversal must be posted.") }
    }

    func signed() -> Int {
        let debit = category.kind() == .costs || category == .drop
        return debit == (reversalOf != nil) ? amount : -amount
    }

    func time(_ plan: RoomtonePlan) -> String {
        if hour < 0 { return "Setup" }
        if hour == 10 { return "Close" }
        return plan.clock(at: hour * 4) + (hour >= plan.durationHours ? " · after close" : "")
    }

    func reversed() -> Self {
        var item = self
        item.id = UUID()
        item.reversalOf = id
        return item
    }

    func repeated() -> Self {
        var item = self
        item.id = UUID()
        item.reversalOf = nil
        return item
    }
}

nonisolated struct FinanceQuery: Equatable {
    enum Status: String, CaseIterable {
        case all = "All", posted = "Posted", pending = "Pending", reversed = "Reversed"
    }
    enum Order: String, CaseIterable {
        case recent = "Newest first", hour = "Shift hour", value = "Largest amount", title = "Name"
    }
    var search = ""
    var status = Status.all
    var order = Order.recent
    var account: FinanceAccount?
    var category: FinanceCategory?
    var hour: Int?

    func matches(_ item: FinanceEntry, reversed: Set<UUID>) -> Bool {
        guard account == nil || account == item.account, category == nil || category == item.category,
              hour == nil || hour == item.hour else { return false }
        switch status {
        case .posted where item.pending: return false
        case .pending where !item.pending: return false
        case .reversed where item.reversalOf == nil && !reversed.contains(item.id): return false
        default: break
        }
        let haystack = [item.name, item.category.rawValue, item.account.rawValue].joined(separator: " ")
        return search.split(whereSeparator: \.isWhitespace).allSatisfy {
            haystack.localizedStandardContains(String($0))
        }
    }

    func results(_ entries: [FinanceEntry]) -> [FinanceEntry] {
        let reversed = Set(entries.compactMap(\.reversalOf))
        let items = entries.filter { matches($0, reversed: reversed) }
        switch order {
        case .recent: return items.reversed()
        case .hour: return items.sorted { $0.hour < $1.hour }
        case .value: return items.sorted { $0.amount > $1.amount }
        case .title: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func active() -> Int {
        [!search.isEmpty, status != .all, account != nil, category != nil, hour != nil].filter { $0 }.count
    }
}

extension FinanceBook {
    nonisolated func summary() -> String {
        if !ledger.isEmpty {
            return "\(ledger.count) entries · \(ClubMoney.display(actual().net)) net"
        }
        if !history.isEmpty { return "\(history.count) saved closeouts" }
        if budget != FinanceBudget() { return "Walk-up · \(ClubMoney.display(budget.doorPrice))" }
        return "Set prices, track sales and close the till"
    }

    nonisolated func validateLedger() throws {
        try FinanceError.records(ledger, limit: 400, label: "journal entries")
        var originals: [UUID: FinanceEntry] = [:]
        for item in ledger {
            try item.validate()
            if let source = item.reversalOf {
                guard let original = originals.removeValue(forKey: source),
                      !original.pending, original.amount == item.amount,
                      original.category == item.category, original.account == item.account,
                      original.name == item.name, original.hour == item.hour else {
                    throw FinanceError("A reversal must match a single posted entry.")
                }
            } else { originals[item.id] = item }
        }
    }

    nonisolated func isLocked(_ entry: FinanceEntry) -> Bool {
        entry.reversalOf != nil || ledger.contains { $0.reversalOf == entry.id }
    }

    nonisolated mutating func record(_ item: FinanceEntry, replacing original: FinanceEntry? = nil) throws {
        var copy = self
        if let original {
            guard item.id == original.id, let index = ledger.firstIndex(of: original), !isLocked(original) else {
                throw FinanceError("This entry is locked or has changed. Reopen the journal and try again.")
            }
            copy.ledger[index] = item
        } else {
            copy.ledger.append(item)
        }
        try copy.validateLedger()
        self = copy
    }

    nonisolated mutating func reverse(_ item: FinanceEntry) throws {
        guard ledger.contains(item), !isLocked(item), !item.pending else {
            throw FinanceError("Only a posted entry can be reversed once.")
        }
        try record(item.reversed())
    }

    nonisolated mutating func settle(_ ids: Set<UUID>) throws {
        let indexes = ledger.indices.filter { ledger[$0].pending && ids.contains(ledger[$0].id) }
        guard indexes.count == ids.count else { throw FinanceError("Check your selection. Some entries have changed.") }
        for index in indexes { ledger[index].pending = false }
    }

    nonisolated mutating func discard(_ item: FinanceEntry) throws {
        guard item.pending, let index = ledger.firstIndex(of: item) else {
            throw FinanceError("Only an unchanged pending entry can be discarded.")
        }
        ledger.remove(at: index)
    }

    nonisolated func actual(_ account: FinanceAccount? = nil, includePending: Bool = false) -> FinanceTotals {
        var totals = FinanceTotals()
        for item in ledger where (includePending || !item.pending) && (account == nil || account == item.account) {
            totals.record(item.category, item.signed())
        }
        return totals
    }

    nonisolated func postedHours(_ plan: RoomtonePlan) -> [FinanceHour] {
        let grouped = Dictionary(grouping: ledger.filter { !$0.pending && $0.category.kind() != .transfers }, by: \.hour)
        var balance = 0
        return grouped.keys.sorted().compactMap { key in
            guard let lines = grouped[key], let first = lines.first else { return nil }
            let net = lines.reduce(0) { $0 + $1.signed() }
            balance += net
            return FinanceHour(id: key, title: first.time(plan), net: net, cumulative: balance, guests: 0, serves: 0)
        }
    }

    nonisolated func duplicates() -> [FinanceEntry] {
        let reversed = Set(ledger.compactMap(\.reversalOf))
        var seen = Set<String>()
        return ledger.filter { item in
            guard item.reversalOf == nil, !reversed.contains(item.id) else { return false }
            let key = "\(item.hour)|\(item.category.rawValue)|\(item.account.rawValue)|\(item.amount)|\(item.name.lowercased())"
            return !seen.insert(key).inserted
        }
    }

    nonisolated func warnings(for plan: RoomtonePlan) -> [String] {
        var results: [String] = []
        let pending = ledger.filter(\.pending).count
        if pending > 0 { results.append("\(pending) pending entries excluded from posted totals.") }
        let duplicates = duplicates().count
        if duplicates > 0 { results.append("\(duplicates) possible duplicate entries. Check the journal.") }
        let late = ledger.filter { $0.hour < 10 && $0.hour >= plan.durationHours }.count
        if late > 0 { results.append("\(late) entries fall outside current shift hours. Totals still include them.") }
        let cash = actual(.cash)
        if till.expected(cash) < 0 { results.append("The cash balance is negative. Check opening cash and drops.") }
        return results
    }
}

nonisolated struct FinanceTill: Equatable, Codable, Sendable {
    static let denominations = [10_000, 5_000, 2_000, 1_000, 500, 200, 100, 25, 10, 5, 1]
    var opening = 0
    var retain = 0
    var counts: [Int: Int] = [:]
    var counted = false

    func validate() throws {
        try FinanceError.values(opening, retain)
        guard counts.allSatisfy({ Self.denominations.contains($0.key) && (1...999).contains($0.value) }),
              counted || counts.isEmpty else { throw FinanceError("Check the denomination count. Use 0–999 of each.") }
    }

    mutating func enter(_ count: Int, for unit: Int) {
        counts[unit] = count == 0 ? nil : count
        counted = true
    }

    mutating func clear() {
        counts.removeAll()
        counted = false
    }

    func countedTotal() -> Int {
        counts.reduce(0) { $0 + $1.key * $1.value }
    }

    func expected(_ cash: FinanceTotals) -> Int {
        opening + cash.net + cash.transfers
    }

    func variance(_ cash: FinanceTotals) -> Int? {
        counted ? countedTotal() - expected(cash) : nil
    }

    func deposit() -> Int? {
        counted ? max(0, countedTotal() - retain) : nil
    }

    func breakdown() -> [String] {
        Self.denominations.compactMap { unit in
            guard let count = counts[unit] else { return nil }
            return "\(count) × \(ClubMoney.display(unit)) = \(ClubMoney.display(unit * count))"
        }
    }
}
