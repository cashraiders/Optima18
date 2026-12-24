import SwiftUI

func takeResult(_ run: RoomtoneRun, _ measure: TakeMeasure) -> some View {
    VStack(alignment: .leading, spacing: 5) {
        Text(run.plan.title).font(.headline)
        Text(run.date.formatted(RoomClock.recorded)).font(.caption).foregroundStyle(RoomInk.muted)
        Text(measure.display(measure.read(run))).font(.body.monospacedDigit()).foregroundStyle(RoomInk.teal)
    }.padding(.vertical, 4)
}

struct TakeRanking: View {
    let cohort: TakeCohort
    let targets: TakeTargets
    @State var measure: TakeMeasure
    @State private var order: TakeOrder = .high
    @State private var baseline: RoomtoneRun?
    @EnvironmentObject private var studio: RoomtoneStudio

    var body: some View {
        let ranked = order.sorted(cohort.runs, measure: measure)
        List {
            controls()
            reference()
            if let distribution = TakeDistribution(ranked.map(measure.read)) {
                ForEach(ranked) { run in
                    row(run, distribution)
                }
            }
        }.insightPage("Rank & compare")
    }

    private func controls() -> some View {
        Section {
            Text(cohort.id).font(.subheadline)
            measurementPicker("Measure", $measure)
            Picker("Order", selection: $order) {
                ForEach(TakeOrder.allCases, id: \.self) { Text($0.rawValue) }
            }
        } footer: {
            Text("Percentiles count lower values and half the ties. Swipe a row to compare other takes against it.")
        }.listRowBackground(RoomInk.surface)
    }

    private func reference() -> some View {
        Section("Reference") {
            if let baseline {
                takeResult(baseline, measure)
                Button("Use working plan") { self.baseline = nil }
            } else {
                LabeledContent("Working plan", value: studio.plan.title)
            }
            if let newest = cohort.runs.last, baseline?.id != newest.id {
                Button("Use latest matching take") { baseline = newest }
            }
        }.listRowBackground(RoomInk.night)
    }

    private func row(_ run: RoomtoneRun, _ stats: TakeDistribution) -> some View {
        NavigationLink {
            TakeComparison(run: run, reference: comparisonBase(), targets: targets)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                takeResult(run, measure)
                Text("\(stats.rank(of: measure.read(run))) percentile · \(measure.change(run, from: comparisonBase()))")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
                if targets.meets(run.forecast) {
                    Label("Met targets", systemImage: "checkmark.circle").font(.caption).foregroundStyle(RoomInk.lime)
                }
                if run.id == baseline?.id { Text("Reference").font(.caption.bold()) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Use as reference") { baseline = run }.tint(RoomInk.darkOrange)
        }
        .accessibilityAction(named: "Use as reference") { baseline = run }
        .listRowBackground(RoomInk.surface)
    }

    private func comparisonBase() -> RoomtoneRun {
        baseline ?? RoomtoneRun(id: studioID, date: studio.plan.eventDate, plan: studio.plan, forecast: studio.forecast)
    }

    private let studioID = UUID()
}

nonisolated struct TakeDifference: Sendable {
    let reference: RoomtoneRun
    let run: RoomtoneRun

    func changes() -> [TakeMeasure] {
        TakeMeasure.allCases.filter { $0.read(run) != $0.read(reference) }
    }

    func hourPairs(wallTime: Bool) -> [(ServiceHour, ServiceHour)] {
        let a = HourProfile(plan: reference.plan, forecast: reference.forecast)
        let b = HourProfile(plan: run.plan, forecast: run.forecast)
        if !wallTime { return Array(zip(a.rows, b.rows)) }
        let clocks = Dictionary(uniqueKeysWithValues: a.rows.map { ((a.plan.openingHour + $0.id) % 24, $0) })
        return b.rows.compactMap { row in
            guard let before = clocks[(b.plan.openingHour + row.id) % 24] else { return nil }
            return (before, row)
        }
    }

    func bridge() -> [(String, Int)] {
        let a = reference.forecast, b = run.forecast
        let tickets = (TakeMeasure.admissions(b) - TakeMeasure.admissions(a)) * 12
        let demand = (b.barServes - a.barServes) * reference.plan.bar.grossPerServe
        let price = b.barServes * (run.plan.bar.grossPerServe - reference.plan.bar.grossPerServe)
        let remainder = b.net - a.net - tickets - demand - price
        return [("Admission income", tickets), ("Serve volume", demand), ("Menu rate", price), ("Opening cost effect", remainder)]
    }

    func summary() -> String {
        var lines = ["Rehearsal comparison", "\(reference.plan.title) → \(run.plan.title)"]
        for key in changes() {
            lines.append("\(key.rawValue) · \(key.display(key.read(reference))) → \(key.display(key.read(run))) (\(key.change(run, from: reference)))")
        }
        if lines.count == 2 { lines.append("All measured outcomes match.") }
        return lines.joined(separator: "\n")
    }
}

private struct TakeComparison: View {
    let run: RoomtoneRun
    let reference: RoomtoneRun
    let targets: TakeTargets
    @EnvironmentObject private var studio: RoomtoneStudio
    @State private var changedOnly = true
    @State private var wallTime = false
    @State private var measure: HourMeasure = .queue
    @State private var restoring = false

    var body: some View {
        let difference = TakeDifference(reference: reference, run: run)
        List {
            header()
            findings()
            results(difference)
            bridge(difference)
            inputs()
            hours(difference)
            actions(difference)
        }
        .insightPage("Compare takes")
        .alert("Replace the working plan?", isPresented: $restoring) {
            Button("Apply setup") { studio.restorePlan(from: run) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The desk will use the selected take. Undo on the desk reverses this edit.") }
    }

    private func header() -> some View {
        Section {
            planLabel(reference.plan, "Reference")
            planLabel(run.plan, "Selected take")
            Text("Recorded " + run.date.formatted(RoomClock.recorded)).font(.footnote)
        }.listRowBackground(RoomInk.night)
    }

    private func planLabel(_ plan: RoomtonePlan, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            RoomCaption(title: label, color: RoomInk.teal)
            Text(plan.title).font(.title3.bold())
            Text(nightSchedule(plan)).font(.subheadline)
        }
    }

    private func findings() -> some View {
        Section("Targets") {
            if targets.meets(run.forecast) {
                Label("All targets met", systemImage: "checkmark.circle").foregroundStyle(RoomInk.lime)
            }
            ForEach(targets.misses(run.forecast), id: \.self) { note in Text(note) }
        }.listRowBackground(RoomInk.surface)
    }

    private func results(_ difference: TakeDifference) -> some View {
        let keys = changedOnly ? difference.changes() : TakeMeasure.allCases
        return Section("Outcomes") {
            Toggle("Only changed values", isOn: $changedOnly)
            if keys.isEmpty { Text("All measured outcomes match.") }
            ForEach(keys) { key in
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent(key.rawValue, value: key.change(run, from: reference))
                    Text(key.display(key.read(reference)) + " → " + key.display(key.read(run)))
                        .font(.subheadline).foregroundStyle(RoomInk.muted)
                }.monospacedDigit()
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func bridge(_ difference: TakeDifference) -> some View {
        Section {
            ForEach(difference.bridge(), id: \.0) { item in
                LabeledContent(item.0, value: TakeMeasure.margin.display(Double(item.1), delta: true))
            }
            LabeledContent("Net change", value: TakeMeasure.margin.change(run, from: reference)).bold()
        } header: { Text("Margin breakdown") } footer: {
            Text("Volume uses the reference menu rate. The rate change uses the selected take’s volume.")
        }.listRowBackground(RoomInk.surface)
    }

    private func inputs() -> some View {
        let delta = DeskProposal(prior: reference.plan, next: run.plan, revision: 0).differences()
        return Section("Setup changes") {
            if delta.isEmpty { Text("Same setup") }
            ForEach(delta) { field in
                LabeledContent(field.id, value: field.old + " → " + field.new)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func hours(_ difference: TakeDifference) -> some View {
        let pairs = difference.hourPairs(wallTime: wallTime)
        return Section {
            Toggle("Match by clock time", isOn: $wallTime)
            Picker("Measure", selection: $measure) {
                ForEach(HourMeasure.allCases) { Text($0.rawValue).tag($0) }
            }
            if pairs.isEmpty { Text("No matching hours") }
            ForEach(pairs, id: \.1.id) { pair in
                hourRow(pair.0, pair.1)
            }
        } header: { Text("Common hours") }
        footer: { Text("By default, the first hours of both plans are compared even if doors opened at different times.") }
        .listRowBackground(RoomInk.surface)
    }

    private func hourRow(_ a: ServiceHour, _ b: ServiceHour) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent("\(a.hour.clock) → \(b.hour.clock)", value: measure.change(from: a, to: b))
            Text(measure.format(measure.read(a)) + " → " + measure.format(measure.read(b)))
                .font(.caption).foregroundStyle(RoomInk.muted)
        }.monospacedDigit()
    }

    private func actions(_ difference: TakeDifference) -> some View {
        Section {
            NavigationLink("Hourly forecast") { NightOutlook(plan: run.plan, forecast: run.forecast) }
            ShareLink(item: difference.summary()) { Label("Share comparison", systemImage: "square.and.arrow.up") }
            if studio.plan != run.plan { Button("Use selected setup on desk") { restoring = true } }
        }.listRowBackground(RoomInk.surface)
    }
}
