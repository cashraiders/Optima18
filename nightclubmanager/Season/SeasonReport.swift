import Foundation

/// Shared cost basis for projections, live play and calendar estimates.
nonisolated struct NightCharges: Sendable {
    let wages: Int
    let bookings: Int
    let room: Int
    var total: Int { wages + bookings + room }

    init(_ plan: RoomtonePlan) {
        let hourly = CrewRole.allCases.reduce(0) { $0 + $1.staffing(in: plan) * $1.basePay }
        wages = hourly * plan.durationHours
        bookings = plan.dj.fee + plan.artist.fee
        room = plan.floor.dressingCost + plan.lighting.setupCost + plan.zones.reduce(0) { $0 + $1.openingCost }
    }
}

nonisolated struct SeasonLine: Identifiable, Sendable {
    let event: ClubBooking
    let forecast: RoomtoneForecast
    let costs: NightCharges
    let entries: Int
    var id: UUID { event.id }
    var contribution: Int { forecast.net + costs.total }

    init(_ booking: ClubBooking, turnout: Int) {
        event = booking
        costs = NightCharges(booking.plan)
        var change = RoomtoneConditions()
        change.attendance = Double(turnout) / 100
        forecast = RoomtoneProjection.calculate(booking.plan, under: change)
        entries = forecast.hours.reduce(0) { $0 + $1.admitted }
    }

    func narrative() -> String {
        if forecast.net < 0 { return "Short by \(abs(forecast.net)) at this turnout. Review production costs." }
        let left = forecast.hours.reduce(0) { $0 + $1.arrivals } - entries
        if left > 0 { return "\(left) guests still outside at closing. Test a wider arrival wave." }
        if forecast.waitMinutes > 15 { return "Allow \(forecast.waitMinutes) minutes at the door." }
        if forecast.barServes >= event.plan.stock { return "No spare stock. Check the delivery plan." }
        return "All arrivals admitted with \(event.plan.stock - forecast.barServes) serves left."
    }
}

nonisolated struct SeasonCash: Identifiable, Sendable {
    let id: UUID
    let balance: Int
    let low: Int
    let net: Int
}

nonisolated struct SeasonReport: Sendable {
    let lines: [SeasonLine]
    let reserve: Int
    let overhead: Int
    let turnout: Int

    @concurrent static func forecast(events: [ClubBooking], reserve: Int, overhead: Int, turnout: Int) async throws -> Self {
        guard (0...100_000).contains(reserve), (0...5000).contains(overhead),
              (50...150).contains(turnout) else { throw SeasonIssue.invalid }
        try SeasonBook(bookings: events).validate()
        var lines: [SeasonLine] = []
        for booking in events.sorted(by: SeasonBook.chronological) {
            try Task.checkCancellation()
            lines.append(SeasonLine(booking, turnout: turnout))
        }
        return Self(lines: lines, reserve: reserve, overhead: overhead, turnout: turnout)
    }

    /// The expense is settled before doors and revenue lands after the show.
    /// A profitable season may still run short on an earlier date.
    func cashFlow() -> [SeasonCash] {
        var carry = reserve
        return lines.map { line in
            let low = carry - line.costs.total - overhead
            carry = low + line.contribution
            return SeasonCash(id: line.id, balance: carry, low: low, net: line.forecast.net - overhead)
        }
    }

    func requiredFloat() -> Int {
        let trough = cashFlow().map(\.low).min() ?? reserve
        return max(0, reserve - trough)
    }

    func costSplit() -> [(String, Int)] {
        let charges = lines.map(\.costs)
        return [("Crew", charges.reduce(0) { $0 + $1.wages }),
                ("Artists", charges.reduce(0) { $0 + $1.bookings }),
                ("Production", charges.reduce(0) { $0 + $1.room }),
                ("Other expenses", lines.count * overhead)]
    }

    func rankByContribution() -> [(RoomtoneTheme, Int)] {
        let themes = Dictionary(grouping: lines) { $0.event.plan.theme }
        return themes.map { key, group in
            (key, group.reduce(0) { $0 + $1.forecast.net - overhead })
        }.sorted { $0.1 == $1.1 ? $0.0.rawValue < $1.0.rawValue : $0.1 > $1.1 }
    }

    func guestScore() -> Int? {
        let total = lines.reduce(0) { $0 + $1.entries }
        guard total > 0 else { return nil }
        let weighted = lines.reduce(0) { $0 + $1.entries * $1.forecast.satisfaction }
        return (weighted + total / 2) / total
    }

    func shareSummary() -> String {
        var output = ["Roomtone · Season sheet", "\(turnout)% turnout · $\(overhead) overhead per show"]
        let flows = cashFlow()
        for (line, flow) in zip(lines, flows) {
            let item = line.event
            let day = String(format: "%04d-%02d-%02d", item.day.year, item.day.month, item.day.day)
            output.append("\(day) · \(item.confirmed ? "Booked" : "Hold") · \(item.plan.title)")
            output.append("\(line.entries) admitted · \(flow.net) net · \(flow.balance) closing balance")
        }
        output.append("Minimum opening float $\(requiredFloat()). All values simulated in USD.")
        return output.joined(separator: "\n")
    }
}

