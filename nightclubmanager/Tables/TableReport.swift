import Foundation

nonisolated struct TableLoad: Identifiable {
    let slot: Int
    let tables: Int
    let seats: Int
    let guests: Int
    let resets: Int
    let starts: Int
    var id: Int { slot }

    func narrative(_ plan: RoomtonePlan) -> String {
        "\(plan.clock(at: slot)) · \(tables) tables · \(guests)/\(seats) seats used · \(resets) resets · \(starts) arrivals"
    }
}

nonisolated struct TableSales: Identifiable {
    let course: TableCourse
    let quantity: Int
    let revenue: Int
    let voided: Int
    var id: TableCourse { course }

    func averagePrice() -> String {
        guard quantity > 0 else { return "No deliveries" }
        return "\(shiftMoney((revenue + quantity / 2) / quantity)) per item"
    }
}

nonisolated struct TableReport {
    let book: TableBook
    let plan: RoomtonePlan
    let rows: [TableTimeline]

    init(book: TableBook, plan: RoomtonePlan) {
        self.book = book
        self.plan = plan
        self.rows = book.floor(plan, room: nil, query: "")
    }

    var capacity: Int { rows.reduce(0) { $0 + ($1.station.serving(plan) ? $1.station.seats : 0) } }
    var checks: [TableParty] { book.parties.filter(\.attended) }
    var received: Int { book.parties.reduce(0) { $0 + $1.paid } }
    var expected: Int { book.parties.reduce(0) { $0 + $1.bill } }

    func guests(_ status: TableStatus) -> Int {
        book.parties.reduce(0) { $0 + ($1.status == status ? $1.request.size : 0) }
    }

    func coverage() -> String {
        let planned = guests(.reserved) + guests(.seated) + guests(.closed)
        let share = planned * 100 / max(1, plan.expectedGuests)
        return "\(planned) of \(plan.expectedGuests) guests · \(share)%"
    }

    func paymentTotal(_ method: TableTender) -> Int {
        checks.flatMap(\.payments).reduce(0) { $0 + ($1.method == method ? $1.amount : 0) }
    }

    func depositTotals() -> (applied: Int, pending: Int, refunded: Int, kept: Int) {
        var applied = 0, pending = 0, refunded = 0, kept = 0
        for party in book.parties {
            if party.attended { applied += party.deposit }
            else if party.forfeited { kept += party.deposit }
            else if party.status.inactive { refunded += party.deposit }
            else { pending += party.deposit }
        }
        return (applied, pending, refunded, kept)
    }

    func openBalances() -> [TableParty] {
        checks.filter { $0.balance > 0 }.sorted { $0.balance > $1.balance }
    }

    func averageSpend() -> String {
        let guests = guests(.closed)
        let sales = checks.filter { $0.status == .closed }.reduce(0) { $0 + $1.bill }
        guard guests > 0 else { return "No closed checks" }
        return shiftMoney((sales + guests / 2) / guests)
    }

    func courseSales() -> [TableSales] {
        let orders = Dictionary(grouping: checks.flatMap(\.orders), by: \.course)
        return TableCourse.allCases.compactMap { course in
            guard let lines = orders[course] else { return nil }
            let sold = lines.filter { $0.stage == .delivered }
            let voids = lines.filter { $0.stage == .void }
            guard !sold.isEmpty || !voids.isEmpty else { return nil }
            return TableSales(course: course, quantity: sold.reduce(0) { $0 + $1.quantity },
                              revenue: sold.reduce(0) { $0 + $1.amount },
                              voided: voids.reduce(0) { $0 + $1.quantity })
        }.sorted { $0.revenue > $1.revenue }
    }

    func load(at slot: Int) -> TableLoad {
        var active = 0, guests = 0, seats = 0, resets = 0, starts = 0
        for row in rows {
            switch row.occupancy(at: slot) {
            case .booked(let party):
                active += 1
                guests += party.request.size
                seats += row.station.seats
                if party.request.start == slot { starts += 1 }
            case .reset: resets += 1
            case .free, .unavailable: break
            }
        }
        return TableLoad(slot: slot, tables: active, seats: seats, guests: guests, resets: resets, starts: starts)
    }

    func timeline() -> [TableLoad] {
        (0..<plan.durationHours * 4).map { load(at: $0) }
    }

    func peak() -> TableLoad? {
        timeline().filter { $0.guests > 0 }.max { $0.guests < $1.guests }
    }

    func utilization(in room: TableRoom? = nil) -> Int {
        let matching = rows.filter { (room == nil || $0.station.room == room) && $0.station.serving(plan) }
        let available = matching.count * plan.durationHours * 4
        let reserved = matching.reduce(0) { $0 + $1.busyQuarters() }
        return (reserved * 100 + available / 2) / max(1, available)
    }

    func excessSeats() -> [String] {
        TableRoom.openRooms(plan).compactMap { room in
            let seats = rows.filter { $0.station.room == room && !$0.station.paused }
                .reduce(0) { $0 + $1.station.seats }
            let over = seats - room.capacity(plan)
            return over > 0 ? "\(room.name) exceeds the desk layout by \(over) seats." : nil
        }
    }

    func affectedVisits() -> [TableParty] {
        book.parties.filter { item in
            if item.status.inactive || item.status == .closed { return false }
            if item.request.end > plan.durationHours * 4 { return true }
            if let assigned = book.station(item.stationID) { return !assigned.serving(plan) }
            return item.request.room?.isOpen(in: plan) == false
        }
    }

    func warnings() -> [String] {
        var issues = excessSeats()
        let outside = affectedVisits().count
        if outside > 0 { issues.append("\(outside) parties need a new room or time.") }
        if guests(.reserved) + guests(.seated) + guests(.closed) > plan.expectedGuests {
            issues.append("Reservations exceed the desk guest count.")
        }
        return issues
    }

    func roomSummary(_ room: TableRoom) -> String {
        let tables = rows.filter { $0.station.room == room && $0.station.serving(plan) }
        let seats = tables.reduce(0) { $0 + $1.station.seats }
        return "\(tables.count) tables · \(seats)/\(room.capacity(plan)) places · \(utilization(in: room))% reserved"
    }

    func seatingBrief() -> String {
        var lines = ["\(plan.title) · Table service", coverage(), "\(capacity) seats · \(utilization())% of table time reserved"]
        lines += warnings()
        for row in rows {
            lines.append("\n\(row.station.name) · \(row.station.room.name) · \(row.station.seats) seats")
            if !row.station.serving(plan) { lines.append("Off floor") }
            for item in row.visits {
                lines.append("\(item.request.window(plan)) · \(item.request.label) · \(item.request.size) guests · \(item.status.rawValue)")
            }
        }
        lines.append("\nWaiting · \(book.count(.waiting)) parties · \(guests(.waiting)) guests")
        return lines.joined(separator: "\n")
    }

    func closeoutBrief() -> String {
        let deposits = depositTotals()
        var lines = ["\(plan.title) · Simulated table totals", "Closed visits · \(book.count(.closed))",
                     "Current checks and reservations · \(shiftMoney(expected))",
                     "Received · \(shiftMoney(received))", "Balance · \(shiftMoney(expected - received))"]
        for method in TableTender.allCases { lines.append("\(method.rawValue) · \(shiftMoney(paymentTotal(method)))") }
        lines.append("Deposits applied \(shiftMoney(deposits.applied)) · held \(shiftMoney(deposits.pending))")
        lines.append("Deposits refunded \(shiftMoney(deposits.refunded)) · forfeited \(shiftMoney(deposits.kept))")
        for sale in courseSales() {
            lines.append("\(sale.course.rawValue) · \(sale.quantity) delivered · \(shiftMoney(sale.revenue))")
        }
        return lines.joined(separator: "\n")
    }
}
