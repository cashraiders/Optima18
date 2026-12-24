import Charts
import SwiftUI

struct TakeTrend: View {
    let cohort: TakeCohort
    @State var measure: TakeMeasure
    @State private var width = 3
    @State private var selection: Int?

    var body: some View {
        List {
            measurementPicker("Measure", $measure)
            if let stats = TakeDistribution(cohort.runs.map(measure.read)) {
                trend()
                distribution(stats)
                buckets(stats)
                outliers(stats)
            }
        }.insightPage("Trends & distribution")
    }

    private func trend() -> some View {
        let series = cohort.movingAverage(measure, width: width)
        return Section {
            Stepper("Moving average · \(width) takes", value: $width, in: 2...12)
            Chart(Array(cohort.runs.indices), id: \.self) { i in
                PointMark(x: .value("Take", i + 1), y: .value(measure.rawValue, measure.read(cohort.runs[i])))
                    .foregroundStyle(RoomInk.teal)
                LineMark(x: .value("Take", i + 1), y: .value("Moving average", series[i]))
                    .foregroundStyle(RoomInk.orange)
                if i + 1 == selection {
                    RuleMark(x: .value("Selection", i + 1)).foregroundStyle(RoomInk.muted)
                }
            }.chartXSelection(value: $selection).frame(height: 200)
            selectedTake(series)
        } header: { Text("Oldest to newest · \(cohort.runs.count) takes") } footer: {
            Text("Dots show each rehearsal. The line averages the current and preceding takes, using the available history at the start.")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func selectedTake(_ series: [Double]) -> some View {
        let i = min(max((selection ?? series.count) - 1, 0), series.count - 1)
        if series.indices.contains(i) {
            let run = cohort.runs[i]
            VStack(alignment: .leading, spacing: 5) {
                Text("#\(i + 1) · \(run.plan.title)").font(.headline)
                LabeledContent(measure.rawValue, value: measure.display(measure.read(run)))
                LabeledContent("Moving average", value: measure.display(series[i]))
            }
        }
    }

    private func distribution(_ stats: TakeDistribution) -> some View {
        Section("Distribution") {
            percentile("Minimum", 0, stats)
            percentile("Lower quartile", 0.25, stats)
            percentile("Median", 0.5, stats)
            percentile("Upper quartile", 0.75, stats)
            percentile("90th percentile", 0.9, stats)
            percentile("Maximum", 1, stats)
            LabeledContent("Standard deviation", value: measure.display(stats.deviation()))
        }.listRowBackground(RoomInk.surface)
    }

    private func percentile(_ title: String, _ fraction: Double, _ stats: TakeDistribution) -> some View {
        LabeledContent(title, value: measure.display(stats.quantile(fraction))).monospacedDigit()
    }

    private func buckets(_ stats: TakeDistribution) -> some View {
        let bands = stats.histogram()
        return Section {
            ForEach(bands) { band in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(bucketLabel(band), value: "\(band.count)")
                    ProgressView(value: Double(band.count), total: Double(cohort.runs.count)).tint(RoomInk.teal)
                }
            }
        } header: { Text("Takes by range") } footer: {
            Text("Each range starts at its lower bound. Only the last range includes its upper bound.")
        }.listRowBackground(RoomInk.surface)
    }

    private func bucketLabel(_ band: TakeDistribution.Bucket) -> String {
        if band.lower == band.upper { return measure.display(band.lower) }
        return measure.display(band.lower) + " – " + measure.display(band.upper)
    }

    private func outliers(_ stats: TakeDistribution) -> some View {
        let flagged = cohort.runs.filter { stats.outlier(measure.read($0)) }
        return Section {
            if flagged.isEmpty { Text("No outliers").foregroundStyle(RoomInk.muted) }
            ForEach(flagged) { run in
                NavigationLink {
                    NightOutlook(plan: run.plan, forecast: run.forecast)
                } label: { takeResult(run, measure) }
            }
        } header: { Text("Outliers") } footer: {
            Text("With at least four takes, this flags values more than 1.5 interquartile ranges beyond either quartile.")
        }.listRowBackground(RoomInk.surface)
    }
}

struct TakeScatter: View {
    let cohort: TakeCohort
    @State var vertical: TakeMeasure
    @State var horizontal: TakeMeasure
    @State private var x: Double?
    @State private var y: Double?

    var body: some View {
        List {
            Section {
                measurementPicker("Horizontal", $horizontal, excluding: vertical)
                measurementPicker("Vertical", $vertical, excluding: horizontal)
                Button("Swap axes") { (vertical, horizontal) = (horizontal, vertical) }
            }
            graph()
            if let match = closest() { selected(match) }
            correlation()
        }
        .insightPage("Compare measures")
        .onChange(of: horizontal) { reset() }
        .onChange(of: vertical) { reset() }
    }

    private func reset() {
        x = nil
        y = nil
    }

    private func graph() -> some View {
        Section {
            Chart(cohort.runs) { run in
                PointMark(x: .value(horizontal.rawValue, horizontal.read(run)),
                          y: .value(vertical.rawValue, vertical.read(run)))
                    .symbolSize(55)
                    .foregroundStyle(RoomInk.teal.opacity(0.8))
                    .accessibilityLabel(run.plan.title)
            }
            .chartXAxisLabel(horizontal.csvName()).chartYAxisLabel(vertical.csvName())
            .chartXSelection(value: $x).chartYSelection(value: $y)
            .frame(height: 260)
        } footer: { Text("Choose a point to inspect the nearest rehearsal. Coincident points share a position.") }
        .listRowBackground(RoomInk.night)
    }

    private func spread(_ measure: TakeMeasure) -> Double {
        let values = cohort.runs.map(measure.read)
        let range = (values.max() ?? 0) - (values.min() ?? 0)
        return range > 0 ? range : 1
    }

    private func closest() -> RoomtoneRun? {
        guard let x, let y else { return cohort.runs.last }
        let dx = spread(horizontal), dy = spread(vertical)
        func distance(_ run: RoomtoneRun) -> Double {
            hypot((horizontal.read(run) - x) / dx, (vertical.read(run) - y) / dy)
        }
        return cohort.runs.min { distance($0) < distance($1) }
    }

    private func selected(_ run: RoomtoneRun) -> some View {
        Section {
            NavigationLink {
                NightOutlook(plan: run.plan, forecast: run.forecast)
            } label: { Text(run.plan.title).font(.headline) }
            LabeledContent(horizontal.rawValue, value: horizontal.display(horizontal.read(run)))
            LabeledContent(vertical.rawValue, value: vertical.display(vertical.read(run)))
        }.listRowBackground(RoomInk.surface)
    }

    private func correlation() -> some View {
        Section {
            if let r = cohort.correlation(horizontal, vertical) {
                LabeledContent("Pearson correlation", value: r.formatted(.number.precision(.fractionLength(3))))
            } else {
                Text("Choose at least three takes with variation on both axes.")
            }
        } footer: {
            Text("Values near +1 move together and values near −1 move in opposite directions. Other plan settings may affect both measures.")
        }.listRowBackground(RoomInk.surface)
    }
}

struct TakeHourGrid: View {
    let cohort: TakeCohort
    @State private var measure: HourMeasure = .queue
    @State private var wallTime = false

    struct Slot: Identifiable {
        let id: Int
        let observations: [ServiceHour]
        let stats: TakeDistribution
    }

    var body: some View {
        let slots = aggregate()
        List {
            Section {
                Picker("Measure", selection: $measure) {
                    ForEach(HourMeasure.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Group by clock time", isOn: $wallTime)
            }
            plot(slots)
            ForEach(slots) { slot in detail(slot) }
        }.insightPage("Patterns by hour")
    }

    private func aggregate() -> [Slot] {
        var byHour: [Int: [ServiceHour]] = [:]
        for run in cohort.runs {
            let rows = HourProfile(plan: run.plan, forecast: run.forecast).rows
            for row in rows {
                let key = wallTime ? (run.plan.openingHour + row.id) % 24 : row.id
                byHour[key, default: []].append(row)
            }
        }
        return byHour.keys.sorted().compactMap { key in
            guard let hours = byHour[key], let stats = TakeDistribution(hours.map { Double(measure.read($0)) }) else { return nil }
            return Slot(id: key, observations: hours, stats: stats)
        }
    }

    private func label(_ slot: Slot) -> String {
        wallTime ? RoomClock.label(slot.id) : "Hour \(slot.id + 1)"
    }

    private func plot(_ slots: [Slot]) -> some View {
        Section {
            Chart(slots) { slot in
                BarMark(x: .value("Slot", label(slot)), y: .value("Average", slot.stats.mean))
                    .foregroundStyle(RoomInk.teal)
            }.frame(height: 170)
        } header: { Text("Average " + measure.rawValue.lowercased()) } footer: {
            Text("Only nights open during each hour count toward it. Hours before opening or after closing are omitted.")
        }.listRowBackground(RoomInk.night)
    }

    private func detail(_ slot: Slot) -> some View {
        Section {
            LabeledContent("Average", value: formatted(slot.stats.mean))
            LabeledContent("Median", value: formatted(slot.stats.quantile(0.5)))
            LabeledContent("Range", value: formatted(slot.stats.quantile(0)) + " – " + formatted(slot.stats.quantile(1)))
        } header: { Text("\(label(slot)) · \(slot.observations.count) takes") }
        .listRowBackground(RoomInk.surface)
    }

    private func formatted(_ amount: Double) -> String {
        if measure == .balance { return amount.formatted(.currency(code: "USD").locale(RoomClock.locale)) }
        return amount.formatted(.number.precision(.fractionLength(0...1))) + (measure == .mood ? "%" : "")
    }
}
