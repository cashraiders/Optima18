import Foundation

/// All costs use integer cents. A unit is an inventory portion, and quantities
/// for unopened cases are rounded up independently for each ingredient.
nonisolated enum SupplyItem: String, Codable, CaseIterable, Identifiable, Sendable {
    case glass, ice, soda, tea, mango, berry, citrus, mint
    var id: Self { self }

    var specification: (title: String, unit: String, pack: Int, cents: Int) {
        switch self {
        case .glass: ("Cups", "cup", 50, 9)
        case .ice: ("Ice", "scoop", 40, 4)
        case .soda: ("Sparkling water", "pour", 24, 21)
        case .tea: ("Cold tea", "pour", 16, 29)
        case .mango: ("Mango nectar", "shot", 20, 33)
        case .berry: ("Berry syrup", "shot", 32, 24)
        case .citrus: ("Lime", "wedge", 25, 16)
        case .mint: ("Mint", "sprig", 12, 14)
        }
    }

    var title: String { specification.title }
    var casePrice: Int { specification.cents * specification.pack }

    func measure(_ n: Int) -> String {
        let noun = specification.unit
        return "\(n) \(noun)" + (abs(n) == 1 ? "" : "s")
    }

    func splitCases(_ n: Int) -> String {
        let (boxes, loose) = n.quotientAndRemainder(dividingBy: specification.pack)
        if boxes == 0 { return measure(loose) }
        let label = "\(boxes) " + (boxes == 1 ? "case" : "cases")
        return loose == 0 ? label : "\(label) + \(measure(loose))"
    }
}

/// Sparse and canonical. Inventory and requests are nonnegative, whereas
/// changes in the journal can have either sign.
nonisolated struct SupplyUnits: Codable, Equatable, Sendable, ExpressibleByDictionaryLiteral {
    private var values: [String: Int] = [:]
    static let shelfLimit = 25_000
    var isEmpty: Bool { values.isEmpty }
    var total: Int { values.values.reduce(0, +) }
    var items: [SupplyItem] { SupplyItem.allCases.filter { self[$0] != 0 } }

    init(dictionaryLiteral elements: (SupplyItem, Int)...) {
        for (item, count) in elements { self[item] = count }
    }

    subscript(item: SupplyItem) -> Int {
        get { values[item.rawValue] ?? 0 }
        set { values[item.rawValue] = newValue == 0 ? nil : newValue }
    }

    func validate(in range: ClosedRange<Int> = 1...Self.shelfLimit) throws {
        for (key, value) in values {
            guard SupplyItem(rawValue: key) != nil, value != 0, range.contains(value) else {
                throw SupplyProblem.quantity
            }
        }
    }

    mutating func add(_ units: Self, times scale: Int = 1) {
        for (item, count) in units.values {
            let new = (values[item] ?? 0) + count * scale
            values[item] = new == 0 ? nil : new
        }
    }

    /// Reserve a complete recipe or batch atomically. A failed reservation
    /// must leave every portion available to the fallback recipe.
    mutating func take(_ batch: Self) -> Bool {
        for (key, units) in batch.values where (values[key] ?? 0) < units { return false }
        add(batch, times: -1)
        return true
    }

    /// The signed delta that takes this balance to a new physical count.
    func adjustment(to target: Self) -> Self {
        var result = target
        result.add(self, times: -1)
        return result
    }

    func shortfall(against required: Self) -> Self {
        var result: Self = [:]
        for item in required.items { result[item] = max(0, required[item] - self[item]) }
        return result
    }

    func capacity(for portions: Self) -> Int {
        portions.values.map { (values[$0.key] ?? 0) / $0.value }.min() ?? 0
    }

    func caseOrder() -> Self {
        var result: Self = [:]
        for item in items {
            let size = item.specification.pack
            result[item] = (self[item] + size - 1) / size
        }
        return result
    }

    func unpacked() -> Self {
        var result: Self = [:]
        for item in items { result[item] = self[item] * item.specification.pack }
        return result
    }

    func caseCapacity(for item: SupplyItem) -> Int {
        let openSlots = max(Self.shelfLimit - self[item], 0)
        return openSlots / item.specification.pack
    }

    func cost() -> Int {
        items.reduce(0) { $0 + self[$1] * $1.specification.cents }
    }

    func summary() -> String {
        items.map { "\($0.title) × \(self[$0])" }.joined(separator: " · ")
    }
}

nonisolated enum SupplyDrink: String, Codable, CaseIterable, Identifiable, Sendable {
    case lime, sunset, cloud, ripple, bloom, breeze
    var id: Self { self }

    var title: String {
        switch self {
        case .lime: "Lime light"
        case .sunset: "Mango dusk"
        case .cloud: "Cold front"
        case .ripple: "Berry ripple"
        case .bloom: "Night bloom"
        case .breeze: "Mint breeze"
        }
    }

    var recipe: SupplyUnits {
        switch self {
        case .lime: [.glass: 1, .ice: 1, .soda: 1, .citrus: 1]
        case .sunset: [.glass: 1, .ice: 2, .mango: 2, .citrus: 1, .tea: 1]
        case .cloud: [.glass: 1, .ice: 1, .tea: 2]
        case .ripple: [.glass: 1, .ice: 2, .soda: 1, .berry: 1]
        case .bloom: [.glass: 1, .ice: 1, .tea: 1, .mint: 1, .berry: 2]
        case .breeze: [.glass: 1, .ice: 1, .soda: 2, .mint: 2]
        }
    }

    /// Show all simultaneous bottlenecks, including tied ingredients.
    func limits(in stock: SupplyUnits) -> [SupplyItem] {
        let batch = recipe
        let capacity = stock.capacity(for: batch)
        return batch.items.filter { stock[$0] / batch[$0] == capacity }
    }

    func batch(_ count: Int) -> SupplyUnits {
        var quantities: SupplyUnits = [:]
        quantities.add(recipe, times: count)
        return quantities
    }
}

nonisolated enum SupplyFallback: String, Codable, CaseIterable, Sendable {
    case none = "Exact orders only", match = "Closest recipe", thrift = "Lowest cost"
}

/// Relative weights define demand, independent of the order in which the user
/// adjusts sliders. At least one drink must remain on each menu.
nonisolated struct SupplyMix: Codable, Sendable, Equatable {
    var weights: [SupplyDrink: Int]
    var fallback: SupplyFallback = .match

    var drinks: [SupplyDrink] { SupplyDrink.allCases.filter { weights[$0] != nil } }
    var total: Int { weights.values.reduce(0, +) }

    static func standard(_ style: RoomtoneBar) -> Self {
        switch style {
        case .shortList: .init(weights: [.lime: 3, .cloud: 2])
        case .highballs: .init(weights: [.ripple: 4, .lime: 3, .breeze: 2])
        case .zeroProof: .init(weights: [.sunset: 3, .cloud: 4, .bloom: 2])
        case .fullMenu: .init(weights: [.lime: 4, .sunset: 2, .cloud: 2, .ripple: 3, .bloom: 2, .breeze: 2])
        }
    }

    func validate() throws {
        guard !weights.isEmpty, weights.values.allSatisfy({ (1...10).contains($0) }) else {
            throw SupplyProblem.weights
        }
    }

    mutating func setWeight(_ value: Int, for drink: SupplyDrink) {
        if value == 0 && weights.count == 1 && weights[drink] != nil { return }
        weights[drink] = value <= 0 ? nil : min(value, 10)
    }

    func averageCost() -> Int {
        let totalCost = weights.reduce(0) { $0 + $1.value * $1.key.recipe.cost() }
        return (totalCost + total / 2) / total
    }

    /// Preserve the source recipe as first choice. Stable case order breaks
    /// ties so an archived service can be replayed after relaunch.
    func alternatives(for request: SupplyDrink) -> [SupplyDrink] {
        guard fallback != .none else { return [request] }
        let ranked = drinks.filter { $0 != request }.enumerated().map { index, drink in
            let score: Int
            switch fallback {
            case .match: score = SupplyItem.allCases.reduce(0) { $0 + abs(drink.recipe[$1] - request.recipe[$1]) }
            case .thrift: score = drink.recipe.cost()
            case .none: score = 0
            }
            return (score, index, drink)
        }
        return [request] + ranked.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    /// Weighted fair scheduling. Every completed cycle contains exactly the
    /// requested number of each drink. Partial cycles avoid front-loading one SKU.
    func cycle() -> [SupplyDrink] {
        let order = drinks
        var gaps = [Int](repeating: 0, count: order.count)
        var requests: [SupplyDrink] = []
        let period = total
        for _ in 0..<period {
            for index in order.indices { gaps[index] += weights[order[index]] ?? 0 }
            guard let largest = gaps.indices.max(by: { gaps[$0] < gaps[$1] }) else { break }
            requests.append(order[largest])
            gaps[largest] -= period
        }
        return requests
    }
}

nonisolated enum SupplyProblem: LocalizedError {
    case weights, quantity, journal, stale, unavailable, budget, overflow, service
    var errorDescription: String? {
        switch self {
        case .weights: "Keep one or more drinks with weights between 1 and 10."
        case .quantity: "Check the amount. Use whole portions within the shelf limit."
        case .journal: "This supply record does not match the balance. Check the original file."
        case .stale: "The desk or inventory changed. Return to the bar for a fresh preview."
        case .unavailable: "There are too few portions to make that change."
        case .budget: "The order exceeds the delivery budget. Reduce the cases or raise the limit."
        case .overflow: "A shelf would exceed 25,000 portions. Reduce the order first."
        case .service: "There are no drinks to serve. Receive a delivery or change the mix."
        }
    }
}
