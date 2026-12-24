import Foundation

/// Every sample represents one saved rehearsal. Quantiles interpolate at
/// p * (n - 1), including for two takes and for repeated values.
nonisolated struct TakeDistribution: Sendable {
    let sorted: [Double]
    let mean: Double

    init?(_ values: [Double]) {
        guard !values.isEmpty, values.allSatisfy(\.isFinite) else { return nil }
        sorted = values.sorted()
        mean = values.reduce(0, +) / Double(values.count)
    }

    func quantile(_ p: Double) -> Double {
        let rank = min(1, max(0, p)) * Double(sorted.count - 1)
        let low = Int(rank)
        let high = min(low + 1, sorted.count - 1)
        return sorted[low] + (sorted[high] - sorted[low]) * (rank - Double(low))
    }

    func deviation() -> Double {
        let squares = sorted.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
        return sqrt(squares / Double(sorted.count))
    }

    func rank(of value: Double) -> Int {
        let lower = sorted.count { $0 < value }
        let equal = sorted.count { $0 == value }
        return Int(((Double(lower) + Double(equal) * 0.5) * 100 / Double(sorted.count)).rounded())
    }

    func outlier(_ value: Double) -> Bool {
        guard sorted.count >= 4 else { return false }
        let q1 = quantile(0.25), q3 = quantile(0.75)
        let padding = (q3 - q1) * 1.5
        return value < q1 - padding || value > q3 + padding
    }

    struct Bucket: Identifiable {
        let id: Int
        let lower: Double, upper: Double
        var count: Int
    }

    func histogram(maximum: Int = 8) -> [Bucket] {
        let a = sorted[0], b = sorted[sorted.count - 1]
        let n = a == b ? 1 : min(max(1, maximum), Int(ceil(sqrt(Double(sorted.count)))))
        let width = (b - a) / Double(n)
        var buckets = (0..<n).map { i in
            Bucket(id: i, lower: a + Double(i) * width, upper: a + Double(i + 1) * width, count: 0)
        }
        for item in sorted {
            let i = width == 0 ? 0 : min(n - 1, Int((item - a) / width))
            buckets[i].count += 1
        }
        return buckets
    }
}

nonisolated enum TakeMeasure: String, CaseIterable, Identifiable, Sendable {
    case margin = "Margin", perGuest = "Margin per entry", perHour = "Margin per hour"
    case wait = "Peak wait", queue = "Peak queue", outside = "Waiting at close"
    case mood = "Guest mood", entry = "Guests admitted", conversion = "Admission rate"
    case floor = "Peak space used", serves = "Bar serves", stock = "Stock used", wages = "Crew cost"
    var id: Self { self }

    func read(_ run: RoomtoneRun) -> Double {
        let f = run.forecast, p = run.plan
        switch self {
        case .margin: return Double(f.net)
        case .perGuest:
            let entries = Self.admissions(f)
            return entries > 0 ? Double(f.net) / Double(entries) : 0
        case .perHour: return Double(f.net) / Double(p.durationHours)
        case .wait: return Double(f.waitMinutes)
        case .queue: return Double(f.maxQueue)
        case .outside: return Double(f.hours.reduce(0) { $0 + $1.arrivals - $1.admitted })
        case .mood: return Double(f.satisfaction)
        case .entry: return Double(Self.admissions(f))
        case .conversion: return Double(Self.admissions(f)) * 100 / Double(p.expectedGuests)
        case .floor: return Double(f.peakOccupancy) * 100 / Double(f.capacity)
        case .serves: return Double(f.barServes)
        case .stock: return Double(f.barServes) * 100 / Double(p.stock)
        case .wages: return Double(NightCharges(p).wages)
        }
    }

    static func admissions(_ forecast: RoomtoneForecast) -> Int {
        forecast.hours.reduce(0) { $0 + $1.admitted }
    }

    func display(_ value: Double, delta: Bool = false) -> String {
        let amount = abs(value).formatted(.number.precision(.fractionLength(0...2)).locale(RoomClock.locale))
        let sign = value < 0 ? "−" : delta && value > 0 ? "+" : ""
        switch self {
        case .margin, .perGuest, .perHour, .wages: return sign + "$" + amount
        case .wait: return sign + amount + " min"
        case .mood, .conversion, .floor, .stock: return sign + amount + (delta ? " pts" : "%")
        default: return sign + amount
        }
    }

    func change(_ run: RoomtoneRun, from baseline: RoomtoneRun) -> String {
        display(read(run) - read(baseline), delta: true)
    }

    func csvName() -> String {
        switch self {
        case .margin, .perGuest, .perHour, .wages: rawValue + " (USD)"
        case .wait: rawValue + " (min)"
        case .mood, .conversion, .floor, .stock: rawValue + " (%)"
        default: rawValue
        }
    }
}

nonisolated struct TakeTargets: Equatable, Sendable {
    var mood = 80
    var wait = 15
    var margin = 0
    var maxOutside = 0

    func meets(_ forecast: RoomtoneForecast) -> Bool {
        forecast.waitMinutes <= wait && forecast.satisfaction >= mood && forecast.net >= margin &&
        forecast.hours.reduce(0) { $0 + $1.arrivals - $1.admitted } <= maxOutside
    }

    func misses(_ forecast: RoomtoneForecast) -> [String] {
        var results: [String] = []
        if forecast.satisfaction < mood { results.append("Mood short by \(mood - forecast.satisfaction) points") }
        if forecast.waitMinutes > wait { results.append("Wait over by \(forecast.waitMinutes - wait) min") }
        if forecast.net < margin { results.append("Margin short by \(shiftMoney(margin - forecast.net))") }
        let outside = forecast.hours.reduce(0) { $0 + $1.arrivals - $1.admitted }
        if outside > maxOutside { results.append("\(outside - maxOutside) too many waiting at close") }
        return results
    }

    func summary() -> String {
        "\(mood)% mood or better · up to \(wait) min wait · \(shiftMoney(margin)) minimum margin · up to \(maxOutside) waiting at close"
    }
}

nonisolated enum TakeGroup: String, CaseIterable, Identifiable, Sendable {
    case theme = "Theme", floor = "Floor plan", music = "Genre", dj = "Resident", artist = "Guest artist"
    case menu = "Menu", arrival = "Arrival wave", length = "Duration", weekday = "Event weekday"
    var id: Self { self }

    func key(for plan: RoomtonePlan) -> String {
        switch self {
        case .theme: plan.theme.title
        case .floor: plan.floor.title
        case .music: plan.music.title
        case .dj: plan.dj.title
        case .artist: plan.artist.title
        case .menu: plan.bar.title
        case .arrival: plan.arrival.title
        case .length: "\(plan.durationHours) hours"
        case .weekday: plan.eventDate.formatted(.dateTime.locale(RoomClock.locale).weekday(.wide))
        }
    }

    func groups(_ runs: [RoomtoneRun], by measure: TakeMeasure) -> [TakeCohort] {
        let sets = Dictionary(grouping: runs) { key(for: $0.plan) }
        return sets.map { TakeCohort(id: $0.key, runs: $0.value) }.sorted {
            let a = $0.average(measure), b = $1.average(measure)
            return a == b ? $0.id < $1.id : a > b
        }
    }
}

nonisolated struct TakeCohort: Identifiable, Sendable {
    let id: String
    let runs: [RoomtoneRun]

    func average(_ measure: TakeMeasure) -> Double {
        runs.reduce(0.0) { $0 + measure.read($1) } / Double(max(1, runs.count))
    }

    func hits(_ targets: TakeTargets) -> Int {
        runs.count { targets.meets($0.forecast) }
    }

    func correlation(_ a: TakeMeasure, _ b: TakeMeasure) -> Double? {
        guard runs.count >= 3 else { return nil }
        let ax = average(a), by = average(b)
        var xx = 0.0, yy = 0.0, xy = 0.0
        for run in runs {
            let x = a.read(run) - ax, y = b.read(run) - by
            xx += x * x
            yy += y * y
            xy += x * y
        }
        guard xx > 0, yy > 0 else { return nil }
        return max(-1, min(1, xy / sqrt(xx * yy)))
    }

    func movingAverage(_ measure: TakeMeasure, width: Int) -> [Double] {
        guard width > 0 else { return [] }
        var sum = 0.0
        return runs.indices.map { index in
            sum += measure.read(runs[index])
            if index >= width { sum -= measure.read(runs[index - width]) }
            return sum / Double(min(width, index + 1))
        }
    }

    func trend(_ measure: TakeMeasure) -> String {
        guard runs.count > 1, let first = runs.first, let last = runs.last else { return "One take" }
        return measure.change(last, from: first) + " from first to last"
    }

    func summary(_ targets: TakeTargets) -> String {
        var lines = ["Roomtone · \(id)", "\(hits(targets)) of \(runs.count) rehearsals met targets", targets.summary()]
        for key in TakeMeasure.allCases { lines.append("Mean \(key.rawValue.lowercased()) · \(key.display(average(key)))") }
        return lines.joined(separator: "\n")
    }
}
