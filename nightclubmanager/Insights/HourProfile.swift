import Foundation

nonisolated enum HourMeasure: String, CaseIterable, Identifiable {
    case arrivals = "Arrivals", admitted = "Admitted", queue = "Peak queue"
    case occupancy = "Peak floor", serves = "Bar serves", mood = "Guest mood"
    case stock = "Stock left", balance = "Running margin", outside = "Waiting at hour end"
    var id: Self { self }

    func read(_ row: ServiceHour) -> Int {
        switch self {
        case .arrivals: row.hour.arrivals
        case .admitted: row.hour.admitted
        case .queue: row.hour.queue
        case .occupancy: row.hour.occupancy
        case .serves: row.hour.serves
        case .mood: row.hour.satisfaction
        case .stock: row.stock
        case .balance: row.balance
        case .outside: row.outside
        }
    }

    func format(_ value: Int) -> String {
        switch self {
        case .balance: shiftMoney(value)
        case .mood: "\(value)%"
        default: value.formatted()
        }
    }

    func change(from a: ServiceHour, to b: ServiceHour) -> String {
        let amount = read(b) - read(a)
        let sign = amount > 0 ? "+" : ""
        switch self {
        case .mood: return "\(sign)\(amount) pts"
        default: return sign + format(amount)
        }
    }

    func summary(_ hours: [ServiceHour]) -> String {
        guard let last = hours.last else { return "—" }
        switch self {
        case .arrivals, .admitted, .serves: return "Total " + format(hours.map(read).reduce(0, +))
        case .queue, .occupancy: return "Peak " + format(hours.map(read).max() ?? 0)
        case .mood: return "Low " + format(hours.map(read).min() ?? 0)
        case .stock, .balance, .outside: return "End " + format(read(last))
        }
    }

    func description(for plan: RoomtonePlan) -> String {
        switch self {
        case .arrivals: "Expected arrivals in each hour, including people who join the queue."
        case .admitted: "People who entered in this hour. Includes those waiting from earlier hours."
        case .queue: "Largest line after admissions in any quarter of the hour."
        case .occupancy: "Highest number inside in any quarter. Guests can span several hours."
        case .serves: "Orders filled in the hour, including orders carried over."
        case .mood: "Each quarter contributes in proportion to the crowd inside and waiting."
        case .stock: "Unused portions at the end of each hour, after any delivery shortfall."
        case .balance: "All setup fees and wages deducted at opening. Adds $12 per admission and $\(plan.bar.grossPerServe) per serve."
        case .outside: "Cumulative arrivals less cumulative admissions. The last bar shows the line at closing."
        }
    }
}

nonisolated struct ServiceHour: Identifiable, Equatable, Sendable {
    let hour: RoomtoneHour
    let outside: Int
    let stock: Int
    let balance: Int
    var id: Int { hour.id }

    func interval(in plan: RoomtonePlan) -> String {
        let end = plan.clock(at: (id + 1) * 4)
        return "\(hour.clock) – \(end)" + (plan.openingHour + id + 1 >= 24 ? " (+1)" : "")
    }

    func occupancyRate(capacity: Int) -> Int {
        Int((Double(hour.occupancy) * 100 / Double(max(1, capacity))).rounded())
    }

    func doorFlow() -> String {
        let diff = hour.arrivals - hour.admitted
        if diff > 0 { return "The line grew by \(diff) guests." }
        if diff < 0 { return "The team cleared \(-diff) guests from the earlier line." }
        return outside == 0 ? "The line cleared by the end of this hour." : "The line ended at its starting size."
    }

    func signals(_ plan: RoomtonePlan, capacity: Int) -> [String] {
        var lines = [doorFlow()]
        if hour.occupancy == capacity { lines.append("The room reached modeled capacity.") }
        if hour.occupancy > plan.floorCrew * 65 { lines.append("Peak attendance exceeded the model’s floor crew coverage.") }
        if stock == 0 { lines.append("The bar has no stock left.") }
        if hour.satisfaction < 80 { lines.append("Guest mood fell below 80.") }
        return lines
    }
}

nonisolated struct HourProfile: Sendable {
    let plan: RoomtonePlan
    let forecast: RoomtoneForecast
    let rows: [ServiceHour]
    let openingCost: Int

    init(plan: RoomtonePlan, forecast: RoomtoneForecast, conditions: RoomtoneConditions = .init()) {
        self.plan = plan
        self.forecast = forecast
        // Preserve the saved closing margin even for older cost schedules.
        let income = forecast.hours.reduce(0) { $0 + Self.contribution($1, bar: plan.bar) }
        openingCost = income - forecast.net
        var waiting = 0, stock = Int(Double(plan.stock) * conditions.availableStock), balance = -openingCost
        rows = forecast.hours.map { hour in
            waiting += hour.arrivals - hour.admitted
            stock -= hour.serves
            balance += Self.contribution(hour, bar: plan.bar)
            return ServiceHour(hour: hour, outside: waiting, stock: stock, balance: balance)
        }
    }

    static func contribution(_ hour: RoomtoneHour, bar: RoomtoneBar) -> Int {
        hour.admitted * 12 + hour.serves * bar.grossPerServe
    }

    func extreme(_ measure: HourMeasure, high: Bool) -> ServiceHour? {
        rows.min { a, b in high ? measure.read(a) > measure.read(b) : measure.read(a) < measure.read(b) }
    }

    func breakEven() -> String {
        guard let first = rows.first(where: { $0.balance >= 0 }) else { return "Still below cost at close" }
        return "By " + plan.clock(at: (first.id + 1) * 4)
    }

    func firstStockout() -> String {
        guard let first = rows.first(where: { $0.stock == 0 }) else { return "\(rows.last?.stock ?? plan.stock) left at close" }
        return "Empty by " + plan.clock(at: (first.id + 1) * 4)
    }

    func busiestWindow(width: Int) -> ArraySlice<ServiceHour>? {
        guard (1...rows.count).contains(width) else { return nil }
        var best = rows.prefix(width)
        var total = best.reduce(0) { $0 + $1.hour.arrivals }
        var peak = total
        for end in width..<rows.count {
            total += rows[end].hour.arrivals - rows[end - width].hour.arrivals
            if total > peak {
                peak = total
                best = rows[(end - width + 1)...end]
            }
        }
        return best
    }

    func windowLabel(_ hours: ArraySlice<ServiceHour>) -> String {
        guard let start = hours.first, let end = hours.last else { return "No hours" }
        let count = hours.reduce(0) { $0 + $1.hour.arrivals }
        return "\(start.hour.clock) – \(plan.clock(at: (end.id + 1) * 4)) · \(count) arrivals"
    }

    func windowSummary(_ range: ClosedRange<Int>) -> [String] {
        let slice = rows.filter { range.contains($0.id) }
        guard let a = slice.first, let b = slice.last else { return [] }
        let margin = b.balance - (a.id == 0 ? -openingCost : rows[a.id - 1].balance)
        return [windowLabel(slice[...]), "Contribution \(shiftMoney(margin))"]
            + [HourMeasure.admitted, .occupancy, .queue, .serves, .mood, .outside].map {
                "\($0.rawValue) · \($0.summary(slice))"
            }
    }

    func brief(_ range: ClosedRange<Int>) -> String {
        let detail = rows.filter { range.contains($0.id) }.map { row in
            "\(row.hour.clock) · \(row.hour.admitted) in · \(row.outside) waiting at hour end · \(row.hour.serves) serves · \(row.hour.satisfaction)% mood"
        }
        return ([plan.title, "Hourly projection"] + windowSummary(range) + detail).joined(separator: "\n")
    }
}
