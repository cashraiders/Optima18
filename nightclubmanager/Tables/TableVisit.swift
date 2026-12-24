import Foundation

nonisolated enum TableCourse: String, Codable, CaseIterable, Sendable {
    case water = "Water", soft = "Soft drinks", plates = "Small plates", packages = "Packages", other = "Other"

    func suggestions(_ plan: RoomtonePlan) -> [(String, Int)] {
        switch self {
        case .water: [("Still water", 4), ("Sparkling water", 6)]
        case .soft: [("Citrus soda", 7), ("House cooler", plan.bar.grossPerServe + 3)]
        case .plates: [("Fruit plate", 16), ("Sharing board", 28)]
        case .packages: [("Welcome tray", 60), ("Booth package", 180)]
        case .other: []
        }
    }
}

nonisolated enum TableOrderStage: String, Codable, CaseIterable, Sendable {
    case queued = "Queued", ready = "Ready", delivered = "Delivered", void = "Void"

    func permits(_ stage: Self) -> Bool {
        switch (self, stage) {
        case (.queued, .ready), (.ready, .delivered), (.ready, .queued): return true
        case (.queued, .void), (.ready, .void), (.delivered, .void): return true
        default: return false
        }
    }
}

nonisolated struct TableOrder: Equatable, Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var course: TableCourse
    var quantity: Int
    var price: Int
    var stage: TableOrderStage = .queued
    var active: Bool { stage == .queued || stage == .ready }
    var amount: Int { stage == .void ? 0 : quantity * price }

    func validate() throws {
        try TableText.validate(name, limit: 32)
        guard (1...24).contains(quantity), (0...5_000).contains(price) else { throw TableIssue.order }
    }

    func repeated() -> Self {
        TableOrder(name: name, course: course, quantity: quantity, price: price)
    }

    func ticket() -> String {
        "\(quantity) × \(name) · \(shiftMoney(amount)) · \(stage.rawValue)"
    }
}

nonisolated enum TableTender: String, Codable, CaseIterable, Sendable {
    case cash = "Cash", card = "Card", house = "House account"
}

nonisolated struct TablePayment: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let method: TableTender
    let amount: Int
}

nonisolated enum TableStatus: String, Codable, CaseIterable, Sendable {
    case waiting = "Waiting", reserved = "Reserved", seated = "Seated", closed = "Closed"
    case cancelled = "Cancelled", missed = "No-show"

    var blocksWindow: Bool { self == .reserved || self == .seated || self == .closed }
    var editable: Bool { self == .waiting || self == .reserved }
    var inactive: Bool { self == .missed || self == .cancelled }
}

/// All amounts are whole simulated dollars. A deposit is part of the minimum,
/// and cancellation retains only the deposit explicitly marked as forfeited.
nonisolated struct TableParty: Equatable, Identifiable, Codable, Sendable {
    var id = UUID()
    var request: TableRequest
    var stationID: UUID?
    var status: TableStatus = .waiting
    var minimum = 0
    var deposit = 0
    var forfeited = false
    var orders: [TableOrder] = []
    var payments: [TablePayment] = []
    var attended: Bool { status == .seated || status == .closed }
    var locked: Bool { !payments.isEmpty || status == .closed }
    var subtotal: Int { orders.reduce(0) { $0 + $1.amount } }
    var topUp: Int { max(0, minimum - subtotal) }
    var bill: Int { status.inactive ? (forfeited ? deposit : 0) : subtotal + topUp }
    var credited: Int { status.inactive && !forfeited ? 0 : deposit }
    var paid: Int { credited + payments.reduce(0) { $0 + $1.amount } }
    var balance: Int { bill - paid }

    func validate() throws {
        try request.validate()
        guard (0...10_000).contains(minimum), (0...minimum).contains(deposit) else { throw TableIssue.deposit }
        if !status.blocksWindow {
            guard stationID == nil, !forfeited || (status.inactive && deposit > 0) else { throw TableIssue.invalid }
            if status == .waiting && minimum != 0 { throw TableIssue.invalid }
        } else {
            guard stationID != nil, !forfeited, request.flexibility == 0 else { throw TableIssue.invalid }
        }
        try validateCheck()
    }

    private func validateCheck() throws {
        guard orders.count <= 24, Set(orders.map(\.id)).count == orders.count,
              orders.isEmpty || attended else { throw TableIssue.order }
        for item in orders { try item.validate() }
        guard payments.count <= 16, Set(payments.map(\.id)).count == payments.count,
              payments.isEmpty || attended,
              payments.allSatisfy({ (1...2_880_000).contains($0.amount) }),
              balance >= 0, payments.count < 16 || balance == 0 else { throw TableIssue.tender }
        if locked && orders.contains(where: \.active) { throw TableIssue.unfinished }
        if status == .closed && balance > 0 { throw TableIssue.unpaid }
    }

    func overlaps(_ other: TableRequest, reset: Int) -> Bool {
        request.start < other.end + reset && other.start < request.end + reset
    }

    func search(_ query: String, station: TableStation?) -> Bool {
        TableText.matches(query, in: [request.label, request.note, status.rawValue, request.requirements(),
                                      station?.name ?? "", station?.room.name ?? ""])
    }

    func scheduledBefore(_ other: Self) -> Bool {
        if request.start != other.request.start { return request.start < other.request.start }
        return request.label.localizedStandardCompare(other.request.label) == .orderedAscending
    }

    mutating func setDeposit(_ value: Int) throws {
        guard status == .reserved, (0...minimum).contains(value) else { throw TableIssue.deposit }
        deposit = value
    }

    mutating func cancel(missed: Bool, keepDeposit: Bool) throws {
        guard status.editable, status == .reserved || !missed else { throw TableIssue.locked }
        status = missed ? .missed : .cancelled
        forfeited = keepDeposit && deposit > 0
        stationID = nil
    }

    mutating func returnToQueue() throws {
        guard status == .reserved, deposit == 0 else { throw TableIssue.locked }
        minimum = 0
        stationID = nil
        status = .waiting
    }

    mutating func queue(_ order: TableOrder) throws {
        guard status == .seated, !locked, orders.count < 24, order.stage == .queued,
              !orders.contains(where: { $0.id == order.id }) else { throw TableIssue.order }
        var item = order
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try item.validate()
        orders.append(item)
    }

    mutating func advance(_ id: UUID, to next: TableOrderStage) throws {
        guard !locked, let index = orders.firstIndex(where: { $0.id == id }),
              orders[index].stage.permits(next) else { throw TableIssue.order }
        orders[index].stage = next
    }

    mutating func charge(_ method: TableTender, amount: Int) throws {
        guard status == .seated, amount > 0, amount <= balance,
              payments.count < 15 || (payments.count == 15 && amount == balance) else { throw TableIssue.tender }
        guard !orders.contains(where: \.active) else { throw TableIssue.unfinished }
        payments.append(TablePayment(method: method, amount: amount))
    }

    mutating func reverse(_ id: UUID) throws {
        guard status == .seated, let index = payments.firstIndex(where: { $0.id == id }) else { throw TableIssue.tender }
        payments.remove(at: index)
    }

    func shares(for count: Int) -> [Int] {
        guard count > 0, count <= request.size, balance > 0 else { return [] }
        let base = balance / count
        return (0..<count).map { base + ($0 < balance % count ? 1 : 0) }
    }

    mutating func close() throws {
        guard status == .seated else { throw TableIssue.locked }
        guard !orders.contains(where: \.active) else { throw TableIssue.unfinished }
        guard balance == 0 else { throw TableIssue.unpaid }
        status = .closed
    }

    func receipt(station: TableStation, plan: RoomtonePlan) -> String {
        var lines = ["\(plan.title) · Simulated check", "\(station.name) · \(request.label) · \(request.size) guests",
                     request.window(plan), status.rawValue]
        lines.append(contentsOf: orders.map { $0.ticket() })
        lines.append("Ordered \(shiftMoney(subtotal)) · Minimum \(shiftMoney(minimum))")
        if topUp > 0 { lines.append("Minimum adjustment \(shiftMoney(topUp))") }
        lines.append("Total \(shiftMoney(bill)) · Deposit \(shiftMoney(credited))")
        lines.append(contentsOf: payments.map { "\($0.method.rawValue) \(shiftMoney($0.amount))" })
        lines.append("Balance \(shiftMoney(balance))")
        return lines.joined(separator: "\n")
    }
}
