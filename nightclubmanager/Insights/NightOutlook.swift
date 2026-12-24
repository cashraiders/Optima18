import Charts
import SwiftUI

struct NightOutlook: View {
    let plan: RoomtonePlan
    let forecast: RoomtoneForecast
    var conditions = RoomtoneConditions()
    @State private var measure: HourMeasure = .arrivals
    @State private var selection: Int?
    @State private var width = 2
    @State private var start = 0
    @State private var last: Int?

    var body: some View {
        let profile = HourProfile(plan: plan, forecast: forecast, conditions: conditions)
        List {
            overview(profile)
            graph(profile)
            inspector(profile)
            rush(profile)
            window(profile)
            hourlyRows(profile)
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .navigationTitle("Hourly forecast").navigationBarTitleDisplayMode(.inline)
        .onChange(of: plan) { resetHours() }
    }

    private func resetHours() {
        selection = nil
        start = 0
        last = nil
        width = 2
    }

    private func overview(_ profile: HourProfile) -> some View {
        Section {
            Text(plan.title).font(.roomDisplay(26))
            Text(nightSchedule(plan)).font(.subheadline.monospacedDigit())
            LabeledContent("Cost at opening", value: shiftMoney(profile.openingCost))
            LabeledContent("Break-even", value: profile.breakEven())
            LabeledContent("Bar stock", value: profile.firstStockout())
        }.listRowBackground(RoomInk.night)
    }

    private func graph(_ profile: HourProfile) -> some View {
        Section {
            Picker("Measure", selection: $measure) {
                ForEach(HourMeasure.allCases) { Text($0.rawValue).tag($0) }
            }
            chart(profile)
            HStack {
                extremeButton("Low", profile.extreme(measure, high: false))
                Spacer()
                extremeButton("High", profile.extreme(measure, high: true))
            }.buttonStyle(.borderless)
        } footer: {
            Text(measure.description(for: plan))
        }.listRowBackground(RoomInk.surface)
    }

    private func chart(_ profile: HourProfile) -> some View {
        Chart(profile.rows) { row in
            BarMark(x: .value("Hour after doors", row.id), y: .value(measure.rawValue, measure.read(row)))
                .foregroundStyle(row.id == (selection ?? 0) ? RoomInk.orange : RoomInk.teal)
                .cornerRadius(4)
                .accessibilityLabel(row.hour.clock)
                .accessibilityValue(measure.format(measure.read(row)))
        }
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, to: plan.durationHours, by: plan.durationHours > 6 ? 2 : 1))) { value in
                AxisValueLabel { if let index = value.as(Int.self) { Text(plan.clock(at: index * 4)) } }
            }
        }
        .frame(height: 180)
    }

    @ViewBuilder private func extremeButton(_ label: String, _ row: ServiceHour?) -> some View {
        if let row {
            Button { selection = row.id } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(label) · \(row.hour.clock)").font(.caption).foregroundStyle(RoomInk.muted)
                    Text(measure.format(measure.read(row))).font(.headline.monospacedDigit())
                }
            }
        }
    }

    private func inspector(_ profile: HourProfile) -> some View {
        let index = min(max(selection ?? 0, 0), profile.rows.count - 1)
        let row = profile.rows[index]
        return Section {
            HStack {
                stepButton(index - 1, icon: "chevron.left", name: "Previous hour")
                Spacer()
                Text(row.interval(in: plan)).font(.headline.monospacedDigit())
                Spacer()
                stepButton(index + 1, icon: "chevron.right", name: "Next hour")
            }.buttonStyle(.borderless)
            ForEach(HourMeasure.allCases) { key in
                measureRow(key, row, previous: index > 0 ? profile.rows[index - 1] : nil)
            }
            LabeledContent("Peak space used", value: "\(row.occupancyRate(capacity: forecast.capacity))%")
            ForEach(row.signals(plan, capacity: forecast.capacity), id: \.self) { text in
                Text(text).font(.subheadline).foregroundStyle(RoomInk.muted)
            }
        } header: { Text("Selected hour · change from previous") }
        .listRowBackground(RoomInk.surface)
    }

    private func stepButton(_ index: Int, icon: String, name: String) -> some View {
        Button { selection = index } label: {
            Image(systemName: icon).frame(width: 44, height: 44)
        }.accessibilityLabel(name).disabled(!forecast.hours.indices.contains(index))
    }

    private func measureRow(_ key: HourMeasure, _ row: ServiceHour, previous: ServiceHour?) -> some View {
        LabeledContent(key.rawValue) {
            VStack(alignment: .trailing) {
                Text(key.format(key.read(row)))
                if let previous { Text(key.change(from: previous, to: row)).font(.caption).foregroundStyle(RoomInk.muted) }
            }.monospacedDigit()
        }
    }

    private func rush(_ profile: HourProfile) -> some View {
        Section("Busiest arrival window") {
            Stepper("\(width) hours", value: $width, in: 1...plan.durationHours)
            if let hours = profile.busiestWindow(width: width) {
                Button(profile.windowLabel(hours)) {
                    start = hours.startIndex
                    last = hours.endIndex - 1
                    selection = start
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func window(_ profile: HourProfile) -> some View {
        let finalIndex = plan.durationHours - 1
        let end = min(last ?? finalIndex, finalIndex)
        let first = min(start, end)
        let range = first...end
        return Section {
            Picker("From", selection: $start) {
                ForEach(0...end, id: \.self) { Text(plan.clock(at: $0 * 4)) }
            }
            Picker("Until", selection: Binding(get: { end }, set: { last = $0 })) {
                ForEach(first..<plan.durationHours, id: \.self) { Text(plan.clock(at: ($0 + 1) * 4)) }
            }
            ForEach(profile.windowSummary(range), id: \.self) { line in Text(line).monospacedDigit() }
            ShareLink(item: profile.brief(range)) { Label("Share window", systemImage: "square.and.arrow.up") }
        } header: { Text("Selected window") } footer: {
            Text("Contribution includes admissions and bar service before the opening cost.")
        }.listRowBackground(RoomInk.surface)
    }

    private func hourlyRows(_ profile: HourProfile) -> some View {
        Section(measure.rawValue + " · " + measure.summary(profile.rows)) {
            ForEach(profile.rows) { row in
                LabeledContent(row.interval(in: plan), value: measure.format(measure.read(row))).monospacedDigit()
            }
        }.listRowBackground(RoomInk.surface)
    }
}
