import Foundation

nonisolated enum SupplyLoss: String, Codable, CaseIterable, Sendable {
    case spill = "Spilled", damaged = "Damaged", unused = "End of night"
}

nonisolated enum SupplyActivity: String, CaseIterable, Sendable {
    case receipt = "Delivery", service = "Practice", count = "Recount", waste = "Waste"
}

/// A receipt keeps the layout and recipe rules that were in force when it
/// closed. Reopening its prep plan does not put consumed stock back.
nonisolated struct SupplyTicket: Codable, Equatable, Sendable {
    let plan: RoomtonePlan
    let mix: SupplyMix
    let sold: [SupplyDrink: Int]
    let swaps: Int
    let missed: Int
    var filled: Int { sold.values.reduce(0, +) }

    init(service: SupplyService) {
        plan = service.demand.plan
        mix = service.demand.mix
        sold = Dictionary(uniqueKeysWithValues: mix.drinks.map { ($0, service.sold($0)) })
        swaps = service.substitutes
        missed = service.missed
    }

    /// Check imported counts and the material balance without trusting stored
    /// financial totals. The monetary values are derived from this snapshot.
    func checkDebit(_ change: SupplyUnits) throws {
        guard plan.isValidForDesk else { throw SupplyProblem.journal }
        try mix.validate()
        guard Set(sold.keys) == Set(mix.drinks),
              sold.values.allSatisfy({ (0...3000).contains($0) }),
              filled > 0, (0...filled).contains(swaps), (0...3000).contains(missed),
              swaps == 0 || mix.fallback != .none else { throw SupplyProblem.journal }
        let demand = SupplyDemand(plan: plan, mix: mix)
        guard filled + missed == demand.forecast.barServes else { throw SupplyProblem.journal }
        var balance = change
        balance.add(SupplyDemand.portions(for: sold))
        guard balance.isEmpty else { throw SupplyProblem.journal }
    }

    func scorecard() -> String {
        let rate = 100 * filled / max(1, filled + missed)
        return "\(rate)% filled · \(swaps) switched · \(missed) missed"
    }

    func replay(from opening: SupplyUnits) throws -> SupplyService {
        let service = SupplyService(demand: SupplyDemand(plan: plan, mix: mix), opening: opening)
        guard SupplyTicket(service: service) == self else { throw SupplyProblem.journal }
        return service
    }
}

nonisolated struct SupplyEntry: Codable, Equatable, Identifiable, Sendable {
    enum Action: Codable, Equatable, Sendable {
        case receipt
        case waste(SupplyLoss)
        case count
        case practice(SupplyTicket)
    }
    let id: UUID
    let date: Date
    let action: Action
    let delta: SupplyUnits

    var activity: SupplyActivity {
        switch action {
        case .receipt: .receipt
        case .waste: .waste
        case .count: .count
        case .practice: .service
        }
    }

    var ticket: SupplyTicket? {
        if case let .practice(receipt) = action { return receipt }
        return nil
    }

    func validate() throws {
        guard (-62_135_596_800..<253_402_300_800).contains(date.timeIntervalSince1970),
              !delta.isEmpty else { throw SupplyProblem.journal }
        let limit = SupplyUnits.shelfLimit
        switch action {
        case .receipt:
            try delta.validate()
            guard delta.caseOrder().unpacked() == delta else { throw SupplyProblem.journal }
        case .waste:
            try delta.validate(in: -limit ... -1)
        case .count:
            try delta.validate(in: -limit...limit)
        case .practice(let ticket):
            try delta.validate(in: -limit ... -1)
            try ticket.checkDebit(delta)
        }
    }

    func title() -> String {
        switch action {
        case .receipt: "Received \(delta.caseOrder().total) cases"
        case .count: "Counted \(delta.items.count) shelves"
        case .waste(let reason): reason.rawValue + " · \(abs(delta.total)) portions"
        case .practice(let ticket): ticket.plan.title + " · \(ticket.filled) served"
        }
    }

    func matches(_ text: String, item: SupplyItem?, activity: SupplyActivity?) -> Bool {
        if let item, delta[item] == 0 { return false }
        if let activity, activity != self.activity { return false }
        let words = [title(), delta.summary(), self.activity.rawValue, ticket?.plan.bar.title ?? ""]
        let haystack = words.joined(separator: " ")
        return text.split(whereSeparator: \.isWhitespace).allSatisfy {
            haystack.localizedCaseInsensitiveContains(String($0))
        }
    }

    func changeLabel(for item: SupplyItem) -> String {
        let count = delta[item]
        let sign = count > 0 ? "+" : "−"
        return sign + item.measure(abs(count))
    }
}

/// The checkpoint includes the effects of retired entries. Insertion order,
/// independent of the system clock, determines the balance at every step.
nonisolated struct SupplyBook: Codable, Equatable, Sendable {
    static let historyLimit = 32
    var selected: RoomtoneBar?
    var menus: [RoomtoneBar: SupplyMix] = [:]
    var reserve = 10
    var budget = 650
    private(set) var checkpoint: SupplyUnits = [:]
    private(set) var entries: [SupplyEntry] = []

    var balance: SupplyUnits {
        var stock = checkpoint
        for line in entries { stock.add(line.delta) }
        return stock
    }

    func validate() throws {
        guard (0...50).contains(reserve), (0...10_000).contains(budget),
              entries.count <= Self.historyLimit,
              Set(entries.map(\.id)).count == entries.count else { throw SupplyProblem.journal }
        for menu in menus.values { try menu.validate() }
        var stock = checkpoint
        try stock.validate()
        for line in entries {
            try line.validate()
            if let ticket = line.ticket {
                // A plausible beverage count alone cannot prove substitutions.
                // Verify that this exact opening shelf could produce the receipt.
                _ = try ticket.replay(from: stock)
            }
            stock.add(line.delta)
            try stock.validate()
        }
    }

    func menu(for style: RoomtoneBar) -> SupplyMix {
        menus[style] ?? .standard(style)
    }

    mutating func save(_ mix: SupplyMix, for style: RoomtoneBar) throws {
        try mix.validate()
        menus[style] = mix == .standard(style) ? nil : mix
    }

    mutating func restoreMenu(_ ticket: SupplyTicket) throws {
        try save(ticket.mix, for: ticket.plan.bar)
        selected = ticket.plan.bar
    }

    func demand(for plan: RoomtonePlan, using style: RoomtoneBar? = nil) -> SupplyDemand {
        var adjusted = plan
        adjusted.bar = style ?? selected ?? plan.bar
        return SupplyDemand(plan: adjusted, mix: menu(for: adjusted.bar))
    }

    func menuOptions(for plan: RoomtonePlan) -> [SupplyCoverage] {
        let shelf = balance
        return RoomtoneBar.allCases.map { style in
            SupplyService(demand: demand(for: plan, using: style), opening: shelf).coverage()
        }
    }

    private mutating func post(_ action: SupplyEntry.Action, delta: SupplyUnits, date: Date) throws {
        let line = SupplyEntry(id: UUID(), date: date, action: action, delta: delta)
        try line.validate()
        var newBalance = balance
        newBalance.add(delta)
        guard !SupplyItem.allCases.contains(where: { newBalance[$0] < 0 }) else {
            throw SupplyProblem.unavailable
        }
        try newBalance.validate()
        entries.append(line)
        if entries.count > Self.historyLimit { checkpoint.add(entries.removeFirst().delta) }
    }

    mutating func receive(_ order: SupplyOrder, at date: Date = Date()) throws {
        try order.check(at: balance, budget: budget)
        try post(.receipt, delta: order.cases.unpacked(), date: date)
    }

    mutating func discard(_ amounts: SupplyUnits, reason: SupplyLoss, at date: Date = Date()) throws {
        try amounts.validate()
        var delta: SupplyUnits = [:]
        delta.add(amounts, times: -1)
        try post(.waste(reason), delta: delta, date: date)
    }

    mutating func recount(from previous: SupplyUnits, to count: SupplyUnits, at date: Date = Date()) throws {
        guard previous == balance else { throw SupplyProblem.stale }
        try count.validate()
        try post(.count, delta: previous.adjustment(to: count), date: date)
    }

    mutating func finish(_ service: SupplyService, plan: RoomtonePlan, at date: Date = Date()) throws {
        let expected = demand(for: plan)
        guard expected.plan == service.demand.plan, expected.mix == service.demand.mix,
              service.opening == balance else { throw SupplyProblem.stale }
        guard service.filled > 0 else { throw SupplyProblem.service }
        try post(.practice(SupplyTicket(service: service)), delta: balance.adjustment(to: service.remaining), date: date)
    }

    func priorBalance(for entry: SupplyEntry) throws -> SupplyUnits {
        var stock = checkpoint
        for line in entries {
            if line == entry { return stock }
            stock.add(line.delta)
        }
        throw SupplyProblem.stale
    }

    func activity(for item: SupplyItem? = nil, kind: SupplyActivity? = nil, text: String = "") -> [SupplyEntry] {
        entries.reversed().filter { $0.matches(text, item: item, activity: kind) }
    }

    func spending(by kind: SupplyActivity) -> Int {
        let signed = entries.reduce(0) { $0 + ($1.activity == kind ? $1.delta.cost() : 0) }
        return kind == .service || kind == .waste ? -signed : signed
    }

    func wasteByCause() -> [(SupplyLoss, Int)] {
        var totals: [SupplyLoss: Int] = [:]
        for entry in entries {
            if case let .waste(reason) = entry.action { totals[reason, default: 0] -= entry.delta.cost() }
        }
        return SupplyLoss.allCases.compactMap { key in totals[key].map { (key, $0) } }
            .sorted { $0.1 > $1.1 }
    }

    func turnover(of item: SupplyItem) -> (incoming: Int, poured: Int, lost: Int, correction: Int) {
        var incoming = 0, poured = 0, lost = 0, correction = 0
        for entry in entries {
            switch entry.activity {
            case .receipt: incoming += entry.delta[item]
            case .service: poured -= entry.delta[item]
            case .waste: lost -= entry.delta[item]
            case .count: correction += entry.delta[item]
            }
        }
        return (incoming, poured, lost, correction)
    }

    /// Stock for one typical practice. Zeros count as real observations.
    func recentPar(last count: Int) -> SupplyUnits {
        let sessions = activity(kind: .service).prefix(count)
        guard !sessions.isEmpty else { return [:] }
        var result: SupplyUnits = [:]
        for item in SupplyItem.allCases {
            let consumed = sessions.reduce(0) { $0 - $1.delta[item] }
            result[item] = (consumed + sessions.count - 1) / sessions.count
        }
        return result
    }

    func popularDrinks() -> [(SupplyDrink, Int)] {
        var sales: [SupplyDrink: Int] = [:]
        for ticket in entries.compactMap(\.ticket) {
            for (drink, count) in ticket.sold where count > 0 { sales[drink, default: 0] += count }
        }
        return SupplyDrink.allCases.compactMap { drink in sales[drink].map { (drink, $0) } }
            .sorted { $0.1 > $1.1 }
    }

    func weightedFill() -> Int? {
        let tickets = entries.compactMap(\.ticket)
        let filled = tickets.reduce(0) { $0 + $1.filled }
        let requested = tickets.reduce(filled) { $0 + $1.missed }
        return requested > 0 ? 100 * filled / requested : nil
    }

    func netAfterLosses() -> Int {
        let gross = entries.compactMap(\.ticket).reduce(0) { $0 + $1.filled * $1.plan.bar.grossPerServe * 100 }
        return gross - spending(by: .service) - spending(by: .waste)
    }

    func ledgerBrief() -> String {
        let lines = entries.map { line in
            let stamp = line.date.formatted(.iso8601)
            return "\(stamp) · \(line.title())\n\(line.delta.summary())"
        }
        let opening = checkpoint.isEmpty ? "Empty" : checkpoint.summary()
        let closing = balance.isEmpty ? "Empty" : balance.summary()
        return (["Roomtone • Stock journal", "Opening · " + opening] + lines + ["Current · " + closing])
            .joined(separator: "\n\n")
    }
}

nonisolated enum SupplyOrderMethod: String, CaseIterable, Sendable {
    case reserve = "With reserve", exact = "Full service", affordable = "Within budget", previous = "Recent average"

    func build(for demand: SupplyDemand, book: SupplyBook) -> SupplyOrder {
        let shelf = book.balance
        let target: SupplyUnits
        switch self {
        case .reserve: target = demand.target(reserve: book.reserve)
        case .exact: target = demand.needed
        case .previous: target = book.recentPar(last: 5)
        case .affordable:
            let cases = demand.affordableOrder(from: shelf, budget: book.budget * 100)
            return SupplyOrder(cases: cases)
        }
        return SupplyOrder(cases: shelf.shortfall(against: target).caseOrder())
    }

    func explanation(in book: SupplyBook) -> String {
        switch self {
        case .reserve: "Cover every recipe and add \(book.reserve)% spare portions, rounded up to full cases."
        case .exact: "Buy enough cases for every requested drink, using what is already on hand."
        case .affordable: "Cover the longest run of exact orders from doors open within \(supplyMoney(book.budget * 100))."
        case .previous: "Top up to average use across the last five practices, or all available if fewer."
        }
    }
}
