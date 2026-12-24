import SwiftUI
import UniformTypeIdentifiers

struct TakeInsights: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @State private var filter = TakeFilter()
    @State private var targets = TakeTargets()
    @State private var measure: TakeMeasure = .margin
    @State private var group: TakeGroup = .theme
    @State private var editing = false
    @State private var document: RoomCSVDocument?
    @State private var exporting = false
    @State private var failure: String?

    var body: some View {
        let runs = filter.samples(studio.runs, targets: targets)
        let cohort = TakeCohort(id: filter.summary(), runs: runs)
        List {
            desk()
            selection(cohort)
            if let stats = TakeDistribution(runs.map(measure.read)) {
                highlights(cohort, stats)
                analysisLinks(cohort)
                groups(cohort)
                exportActions(cohort)
            } else {
                empty()
            }
        }
        .insightPage("Rehearsal insights")
        .sheet(isPresented: $editing) {
            TakeFilterEditor(filter: filter, targets: targets, runs: studio.runs) { settings, goals in
                filter = settings
                targets = goals
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: "Roomtone Rehearsals") { result in
            document = nil
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
        .opsWarning($failure)
    }

    private func desk() -> some View {
        Section {
            NavigationLink {
                NightOutlook(plan: studio.plan, forecast: studio.forecast).id(studio.plan)
            } label: {
                Label("Hourly forecast", systemImage: "chart.bar.xaxis")
            }.accessibilityIdentifier("insights.hourly")
            Button { studio.runRehearsal() } label: {
                Label("Save current rehearsal", systemImage: "waveform.badge.plus")
            }.accessibilityIdentifier("insights.save")
        } header: { Text("Desk · " + studio.plan.title) }
        .listRowBackground(RoomInk.night)
    }

    private func selection(_ cohort: TakeCohort) -> some View {
        Section {
            Button { editing = true } label: {
                Label {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Filters & targets").font(.headline)
                        Text(filter.summary()).font(.footnote).foregroundStyle(RoomInk.muted)
                    }
                } icon: { Image(systemName: "line.3.horizontal.decrease.circle") }
            }.accessibilityIdentifier("insights.filters")
            measurementPicker("Measure", $measure)
            if studio.hasOlderRuns { Button("Load earlier takes") { studio.loadEarlierRuns() } }
        } header: { Text("\(cohort.runs.count) matching · \(studio.runs.count) of \(studio.totalRunCount) loaded") }
        footer: { Text("Charts and exports use only matching, loaded rehearsals. \(targets.summary()).") }
        .listRowBackground(RoomInk.surface)
    }

    private func highlights(_ cohort: TakeCohort, _ stats: TakeDistribution) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                RoomCaption(title: "Average " + measure.rawValue, color: RoomInk.teal)
                Text(measure.display(stats.mean)).font(.roomDisplay(34)).monospacedDigit()
                Text(cohort.trend(measure)).font(.subheadline)
            }.padding(.vertical, 5)
            LabeledContent("Median", value: measure.display(stats.quantile(0.5)))
            LabeledContent("Met all targets", value: "\(cohort.hits(targets)) of \(cohort.runs.count)")
            NavigationLink {
                TakeRanking(cohort: cohort, targets: targets, measure: measure)
            } label: {
                Label("Rank & compare", systemImage: "list.number")
            }.accessibilityIdentifier("insights.rank")
        }.listRowBackground(RoomInk.night)
    }

    private func analysisLinks(_ cohort: TakeCohort) -> some View {
        Section("Explore") {
            NavigationLink {
                TakeTrend(cohort: cohort, measure: measure)
            } label: { Label("Trends & distribution", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationLink {
                TakeScatter(cohort: cohort, vertical: measure, horizontal: measure == .wait ? .mood : .wait)
            } label: { Label("Compare two measures", systemImage: "chart.dots.scatter") }
            NavigationLink {
                TakeHourGrid(cohort: cohort)
            } label: { Label("Patterns by hour", systemImage: "square.grid.3x3") }
        }.listRowBackground(RoomInk.surface)
    }

    private func groups(_ cohort: TakeCohort) -> some View {
        Section {
            Picker("Group by", selection: $group) {
                ForEach(TakeGroup.allCases) { Text($0.rawValue).tag($0) }
            }
            ForEach(group.groups(cohort.runs, by: measure)) { subset in
                NavigationLink {
                    TakeRanking(cohort: subset, targets: targets, measure: measure)
                } label: {
                    groupRow(subset)
                }
            }
        } header: { Text("Average " + measure.rawValue.lowercased()) }
        footer: { Text("Groups show the selected takes. Other settings can vary between them.") }
        .listRowBackground(RoomInk.surface)
    }

    private func groupRow(_ subset: TakeCohort) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(subset.id, value: measure.display(subset.average(measure))).font(.headline)
            Text("\(subset.hits(targets)) of \(subset.runs.count) met targets").font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    }

    private func exportActions(_ cohort: TakeCohort) -> some View {
        Section {
            ShareLink(item: cohort.summary(targets)) { Label("Share averages", systemImage: "square.and.arrow.up") }
            Menu {
                ForEach(RoomCSVDocument.TakeScope.allCases, id: \.self) { scope in
                    Button(scope.rawValue) { export(cohort, scope: scope) }
                }
            } label: { Label("Export CSV", systemImage: "tablecells") }
        } footer: {
            Text("Individual results include plan names and dates. Group averages use the grouping selected above.")
        }.listRowBackground(RoomInk.surface)
    }

    private func export(_ cohort: TakeCohort, scope: RoomCSVDocument.TakeScope) {
        document = RoomCSVDocument(cohort: cohort, scope: scope, targets: targets, group: group, measure: measure)
        exporting = true
    }

    private func empty() -> some View {
        Section {
            if studio.runs.isEmpty {
                ContentUnavailableView("No saved takes", systemImage: "chart.xyaxis.line",
                                       description: Text("Save the current rehearsal to start a comparison."))
            } else {
                Button("No matching takes · Clear filters") { filter = TakeFilter() }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

extension View {
    func insightPage(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(RoomPaper())
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .tint(RoomInk.darkOrange)
    }
}

func measurementPicker(_ label: String, _ key: Binding<TakeMeasure>, excluding: TakeMeasure? = nil) -> some View {
    Picker(label, selection: key) {
        ForEach(TakeMeasure.allCases.filter { $0 != excluding }) { Text($0.rawValue).tag($0) }
    }
}

struct TargetControls: View {
    @Binding var targets: TakeTargets

    var body: some View {
        Stepper("Mood at least \(targets.mood)%", value: $targets.mood, in: 0...100, step: 5)
        Stepper("Wait up to \(targets.wait) min", value: $targets.wait, in: 0...240, step: 5)
        Stepper("Margin from \(shiftMoney(targets.margin))", value: $targets.margin, in: -5000...25000, step: 250)
        Stepper("At close up to \(targets.maxOutside) waiting", value: $targets.maxOutside, in: 0...1200, step: 10)
        Button("Reset targets") { targets = TakeTargets() }
    }
}

private struct TakeFilterEditor: View {
    @State var filter: TakeFilter
    @State var targets: TakeTargets
    let runs: [RoomtoneRun]
    let apply: (TakeFilter, TakeTargets) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            search()
            dates()
            turnout()
            Section("Targets") { TargetControls(targets: $targets) }
            Button("Reset filters") { filter = TakeFilter() }
        }
        .safeAreaInset(edge: .top) { actions() }
        .scrollContentBackground(.hidden).background(RoomPaper())
    }

    private func actions() -> some View {
        HStack {
            Button("Cancel") { dismiss() }
            Spacer()
            Text("\(filter.samples(runs, targets: targets).count) matching").font(.headline)
            Spacer()
            Button("Apply") { apply(filter, targets); dismiss() }.fontWeight(.semibold)
        }.padding().background(.bar)
    }

    private func search() -> some View {
        Section("Saved plans") {
            TextField("Title, artist, genre, room…", text: $filter.term)
            Picker("Results", selection: $filter.status) {
                ForEach(TakeFilter.Status.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Picker("Theme", selection: $filter.theme) {
                Text("Any theme").tag(RoomtoneTheme?.none)
                ForEach(RoomtoneTheme.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Picker("Bar", selection: $filter.menu) {
                Text("Any menu").tag(RoomtoneBar?.none)
                ForEach(RoomtoneBar.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Toggle("Latest take per identical setup", isOn: $filter.distinct)
        }
    }

    private func dates() -> some View {
        Section {
            Toggle("Limit dates", isOn: Binding(get: { filter.dateRange != nil }, set: { enabled in
                let today = Date()
                filter.dateRange = enabled ? today...today : nil
            }))
            if let range = filter.dateRange {
                Toggle("Use event date", isOn: $filter.useEventDate)
                DatePicker("From", selection: Binding(get: { range.lowerBound }, set: { filter.setStart($0) }),
                           displayedComponents: .date)
                DatePicker("Through", selection: Binding(get: { range.upperBound }, set: { filter.setEnd($0) }),
                           displayedComponents: .date)
            }
        } footer: { Text("Dates include both days. By default the filter uses the date a rehearsal was saved.") }
    }

    private func turnout() -> some View {
        Section("Expected guests") {
            Stepper("At least \(filter.minimum)", value: $filter.minimum, in: 40...filter.maximum, step: 20)
            Stepper("Up to \(filter.maximum)", value: $filter.maximum, in: filter.minimum...1200, step: 20)
        }
    }
}
