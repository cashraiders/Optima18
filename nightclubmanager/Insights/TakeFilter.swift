import Foundation

nonisolated struct TakeFilter: Equatable, Sendable {
    enum Status: String, CaseIterable {
        case all = "All", hit = "Met targets", missed = "Missed"
        func includes(_ forecast: RoomtoneForecast, targets: TakeTargets) -> Bool {
            switch self {
            case .all: true
            case .hit: targets.meets(forecast)
            case .missed: !targets.meets(forecast)
            }
        }
    }

    var term = ""
    var status = Status.all
    var theme: RoomtoneTheme?
    var menu: RoomtoneBar?
    var dateRange: ClosedRange<Date>?
    var useEventDate = false
    var minimum = 40
    var maximum = 1200
    var distinct = false

    func matches(_ plan: RoomtonePlan, words: [Substring]) -> Bool {
        guard plan.expectedGuests >= minimum, plan.expectedGuests <= maximum,
              theme == nil || plan.theme == theme, menu == nil || plan.bar == menu else { return false }
        let fields = [plan.title, plan.theme.title, plan.music.title, plan.dj.title, plan.artist.title,
                      plan.floor.title, plan.bar.title, plan.arrival.title] + plan.zones.map(\.title)
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(String(word)) } }
    }

    func contains(_ run: RoomtoneRun, calendar: Calendar) -> Bool {
        guard let dateRange else { return true }
        let date = useEventDate ? run.plan.eventDate : run.date
        return calendar.compare(date, to: dateRange.lowerBound, toGranularity: .day) != .orderedAscending &&
            calendar.compare(date, to: dateRange.upperBound, toGranularity: .day) != .orderedDescending
    }

    /// The archive is newest first. The most recent matching rehearsal wins
    /// when the same plan was run repeatedly. Charts read in recording order.
    func samples(_ runs: [RoomtoneRun], targets: TakeTargets, calendar: Calendar = .current) -> [RoomtoneRun] {
        let words = term.split(whereSeparator: \.isWhitespace)
        var seen = Set<RoomtonePlan>()
        return runs.filter { run in
            status.includes(run.forecast, targets: targets) && contains(run, calendar: calendar) &&
            matches(run.plan, words: words) && (!distinct || seen.insert(run.plan).inserted)
        }.reversed()
    }

    mutating func setStart(_ date: Date) {
        dateRange = date...max(dateRange?.upperBound ?? date, date)
    }

    mutating func setEnd(_ date: Date) {
        dateRange = min(dateRange?.lowerBound ?? date, date)...date
    }

    func summary() -> String {
        var labels = [status.rawValue, "\(minimum)–\(maximum) guests"]
        if !term.isEmpty { labels.append("“\(term)”") }
        if let theme { labels.append(theme.title) }
        if let menu { labels.append(menu.title) }
        if let dates = dateRange {
            labels.append((useEventDate ? "Event " : "Saved ") + dates.lowerBound.formatted(RoomClock.eventDay) +
                          " – " + dates.upperBound.formatted(RoomClock.eventDay))
        }
        if distinct { labels.append("Unique plans") }
        return labels.joined(separator: " · ")
    }
}

nonisolated enum TakeOrder: String, CaseIterable {
    case newest = "Newest first", oldest = "Oldest first", high = "Highest first", low = "Lowest first"
    func sorted(_ chronological: [RoomtoneRun], measure: TakeMeasure) -> [RoomtoneRun] {
        switch self {
        case .oldest: chronological
        case .newest: chronological.reversed()
        case .high: chronological.sorted { measure.read($0) > measure.read($1) }
        case .low: chronological.sorted { measure.read($0) < measure.read($1) }
        }
    }
}

extension RoomCSVDocument {
    enum TakeScope: String, CaseIterable {
        case totals = "Rehearsal totals", hours = "Hourly results", groups = "Group averages"
    }

    init(cohort: TakeCohort, scope: TakeScope, targets: TakeTargets, group: TakeGroup, measure: TakeMeasure) {
        let rows: [String]
        switch scope {
        case .totals: rows = Self.totals(cohort.runs, targets: targets)
        case .hours: rows = Self.hourly(cohort.runs)
        case .groups: rows = Self.groups(group.groups(cohort.runs, by: measure), group: group, targets: targets)
        }
        self.init(rows: rows)
    }

    private static func identity(_ run: RoomtoneRun) -> [String] {
        [run.id.uuidString, text(run.plan.title), run.date.ISO8601Format(), text(run.plan.eventDate.formatted(RoomClock.eventDay))]
    }

    private static func totals(_ runs: [RoomtoneRun], targets: TakeTargets) -> [String] {
        let header = ["Take", "Name", "Recorded UTC", "Event day", "Expected guests", "Targets met"] + TakeMeasure.allCases.map { $0.csvName() }
        var result = [header.joined(separator: ",")]
        for run in runs {
            var cells = identity(run) + [String(run.plan.expectedGuests), targets.meets(run.forecast) ? "Yes" : "No"]
            cells += TakeMeasure.allCases.map { String($0.read(run)) }
            result.append(cells.joined(separator: ","))
        }
        return result
    }

    private static func hourly(_ runs: [RoomtoneRun]) -> [String] {
        let header = ["Take", "Name", "Recorded UTC", "Event day", "Hour from doors", "Clock"] + HourMeasure.allCases.map(\.rawValue)
        var result = [header.joined(separator: ",")]
        for run in runs {
            let profile = HourProfile(plan: run.plan, forecast: run.forecast)
            let prefix = identity(run)
            for row in profile.rows {
                var cells = prefix + [String(row.id + 1), text(row.hour.clock)]
                cells += HourMeasure.allCases.map { String($0.read(row)) }
                result.append(cells.joined(separator: ","))
            }
        }
        return result
    }

    private static func groups(_ sets: [TakeCohort], group: TakeGroup, targets: TakeTargets) -> [String] {
        let header = [group.rawValue, "Takes", "Met targets"] + TakeMeasure.allCases.map { "Mean " + $0.csvName() }
        var result = [header.joined(separator: ",")]
        for cohort in sets {
            var cells = [text(cohort.id), String(cohort.runs.count), String(cohort.hits(targets))]
            cells += TakeMeasure.allCases.map { String(cohort.average($0)) }
            result.append(cells.joined(separator: ","))
        }
        return result
    }
}
