import SwiftUI
import Charts

struct RouteOptimizer: View {
    @ObservedObject var bench: ReplayBench
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let tape = bench.tape {
                targets(tape)
                controls()
                if let result = bench.result, let winner = result.winner {
                    comparison(result, winner: winner)
                    changes(result, winner: winner)
                }
                pins(tape)
            }
        }
        .navigationTitle("Route search").navigationBarTitleDisplayMode(.inline)
        .onDisappear { bench.cancelSearch() }
    }

    private func targets(_ tape: DecisionTape) -> some View {
        Section {
            Picker("Optimize", selection: $bench.limits.goal) {
                ForEach(RouteGoal.allCases) { Text($0.rawValue).tag($0) }
            }
            Stepper("Keep $\(bench.limits.reserve)", value: $bench.limits.reserve, in: 0...tape.end.ticket.budget, step: 5)
            Stepper("Mood floor · \(bench.limits.mood)%", value: $bench.limits.mood, in: 0...100, step: 5)
            Toggle("Require break-even", isOn: $bench.limits.breakEven)
        } footer: {
            Text("Search all affordable responses for this event order. Pins stay fixed. Keeping part of the opening fund may reduce the number of available choices.")
        }
    }

    @ViewBuilder private func controls() -> some View {
        if bench.searching {
            HStack {
                ProgressView("Comparing routes…")
                Spacer()
                Button("Stop", action: bench.cancelSearch)
            }
        } else {
            Button(action: bench.search) {
                RoomActionLabel(title: "Compare routes", symbol: "point.3.connected.trianglepath.dotted")
            }.buttonStyle(.plain).accessibilityIdentifier("replay.compare")
        }
    }

    private func comparison(_ result: DecisionSearch, winner: LiveShiftSession) -> some View {
        let start = result.tape.end
        return Section("Best eligible route") {
            Text(result.summary()).font(.headline).accessibilityIdentifier("replay.best")
            LabeledContent("Margin", value: "\(shiftMoney(start.net)) → \(shiftMoney(winner.net))")
            LabeledContent("Mood", value: "\(start.satisfaction)% → \(winner.satisfaction)%")
            LabeledContent("Peak queue", value: "\(start.peakQueue) → \(winner.peakQueue)")
            LabeledContent("Next fund", value: "$\(start.nextBudget) → $\(winner.nextBudget)")
            Text("Eligible margins run from \(shiftMoney(result.minimum)) to \(shiftMoney(result.maximum)).")
                .font(.footnote).foregroundStyle(RoomInk.muted)
            if start.ticket.choices == winner.ticket.choices {
                Label("Your current route is optimal for these targets.", systemImage: "checkmark.circle")
            } else {
                Button("Use in draft") {
                    bench.adopt()
                    if bench.tape?.choices == winner.ticket.choices { dismiss() }
                }.accessibilityIdentifier("replay.adopt")
            }
        }
    }

    private func changes(_ result: DecisionSearch, winner: LiveShiftSession) -> some View {
        let old = result.tape.choices
        let changed = old.indices.filter { old[$0] != winner.ticket.choices[$0] }
        return Section("Suggested changes · \(changed.count)") {
            ForEach(changed, id: \.self) { hour in
                let cue = winner.schedule[hour]
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(winner.plan.clock(at: hour * 4 + 1)) · \(cue.title)").font(.headline)
                    Text(cue.responses[old[hour]].title).strikethrough().foregroundStyle(RoomInk.muted)
                    Text(cue.responses[winner.ticket.choices[hour]].title).foregroundStyle(RoomInk.teal)
                }
            }
        }
    }

    private func pins(_ tape: DecisionTape) -> some View {
        Section("Keep these decisions") {
            ForEach(tape.choices.indices, id: \.self) { hour in
                if let item = tape.segment(hour) {
                    let pinned = bench.limits.pins.contains(hour)
                    Button { bench.togglePin(hour) } label: {
                        Label(item.first.clock + " · " + item.response.title, systemImage: pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? RoomInk.teal : RoomInk.ink)
                    }.accessibilityAddTraits(pinned ? .isSelected : [])
                }
            }
            if !bench.limits.pins.isEmpty { Button("Release pins") { bench.limits.pins.removeAll() } }
        }
    }
}

struct QuarterInspector: View {
    let tape: DecisionTape
    let reference: DecisionTape
    @State private var cursor = 1
    @State private var metric = TapeMetric.queue
    @State private var compare = false

    var body: some View {
        let route = compare ? reference : tape
        let sample = route.frames[cursor]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                timeBar(sample)
                ShiftHall(state: HallState(plan: sample.plan, inside: sample.inside, queue: sample.queue, orders: sample.orders))
                scrubber(route)
                numbers(sample)
                timeline(route)
                observation(route)
            }.padding(RoomInk.gutter)
        }.background(RoomPaper())
            .navigationTitle("Quarter review").navigationBarTitleDisplayMode(.inline)
    }

    private func timeBar(_ sample: LiveShiftSession) -> some View {
        HStack {
            Text(sample.clock).font(.roomDisplay(31)).monospacedDigit().accessibilityIdentifier("replay.time")
            Spacer()
            if tape.choices != reference.choices {
                Picker("Route", selection: $compare) {
                    Text("Draft").tag(false)
                    Text("Original").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 200)
            }
        }
    }

    private func scrubber(_ route: DecisionTape) -> some View {
        let selected = route.frames[cursor]
        return VStack(alignment: .leading, spacing: 5) {
            Slider(value: Binding(get: { Double(cursor) }, set: { cursor = Int($0) }),
                   in: 0...Double(route.end.duration), step: 1)
                .accessibilityLabel("Quarter").accessibilityValue(selected.clock)
            Stepper(value: $cursor, in: 0...route.end.duration) {
                Text(selected.cue?.title ?? selected.activeResponse?.title ?? (selected.isClosed ? "Closing" : "Open floor"))
                    .font(.headline)
            }
        }
    }

    private func numbers(_ sample: LiveShiftSession) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 94))], alignment: .leading, spacing: 9) {
            ForEach(TapeMetric.allCases) { field in
                Button { metric = field } label: {
                    VStack(alignment: .leading) {
                        Text(field.rawValue).font(.caption).foregroundStyle(RoomInk.muted)
                        Text(field.label(field.read(sample))).font(.headline).monospacedDigit()
                    }.frame(maxWidth: .infinity, minHeight: 55, alignment: .leading)
                        .padding(.horizontal, 8)
                        .background(field == metric ? RoomInk.mist : RoomInk.surface, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).accessibilityAddTraits(field == metric ? .isSelected : [])
            }
        }
    }

    private func timeline(_ route: DecisionTape) -> some View {
        Chart {
            ForEach(route.frames.indices, id: \.self) { tick in
                LineMark(x: .value("Minutes", tick * 15), y: .value(metric.rawValue, metric.read(route.frames[tick])))
                    .foregroundStyle(RoomInk.teal)
            }
            RuleMark(x: .value("Selected minute", cursor * 15)).foregroundStyle(RoomInk.orange)
        }
        .frame(height: 140)
        .chartXSelection(value: Binding<Int?>(get: { cursor * 15 }, set: { minute in
            if let minute { cursor = max(0, min(route.end.duration, (minute + 7) / 15)) }
        }))
        .accessibilityLabel(metric.rawValue + " by minute from doors")
    }

    private func observation(_ route: DecisionTape) -> some View {
        let peak = route.peak(metric)
        return VStack(alignment: .leading, spacing: 8) {
            Button("Jump to peak · \(metric.label(metric.read(peak))) at \(peak.clock)") { cursor = peak.tick }
                .buttonStyle(.bordered)
            Text(route.strain())
            if let time = route.breakEven() { Text("Stayed above break-even from \(time).") }
            else { Text("Closed below break-even.") }
        }.font(.subheadline)
    }
}

struct PolicyLab: View {
    let tape: DecisionTape
    @State private var policy = DecisionPolicy.events
    @State private var count = 12
    @State private var rank = RouteGoal.earnings
    @State private var output: PolicyTrial?
    @State private var error: String?

    private struct Input: Equatable {
        let policy: DecisionPolicy
        let count: Int
    }

    var body: some View {
        let input = Input(policy: policy, count: count)
        List {
            settings()
            if let output, output.policy == policy, output.rows.count == count {
                results(output)
                scatter(output)
                ranking(output)
                ShareLink(item: output.exportTable()) { Label("Share results", systemImage: "square.and.arrow.up") }
            } else if let error { Text(error) }
            else { ProgressView("Testing event orders…") }
        }
        .navigationTitle("Across seeds").navigationBarTitleDisplayMode(.inline)
        .task(id: input) { await evaluate(input) }
    }

    private func settings() -> some View {
        Section {
            Picker("Policy", selection: $policy) {
                ForEach(DecisionPolicy.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(policy.explanation).font(.subheadline).foregroundStyle(RoomInk.muted)
            Stepper("\(count) event orders", value: $count, in: 4...64, step: 4)
        } footer: {
            Text("Each run uses the same opening plan and fund. Consecutive seeds start at \(tape.end.ticket.seed) and wrap from 999 to 1.")
        }
    }

    private func evaluate(_ request: Input) async {
        output = nil
        error = nil
        do {
            let comparison = try await PolicyTrial.run(tape, policy: request.policy, count: request.count)
            try Task.checkCancellation()
            output = comparison
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func results(_ result: PolicyTrial) -> some View {
        Section {
            LabeledContent("Median margin", value: shiftMoney(result.medianMargin()))
                .accessibilityIdentifier("policy.median")
            LabeledContent("Hit both targets", value: result.targetRate())
            Text("Against free responses · " + result.comparison())
        } footer: { Text("The targets are a nonnegative margin and at least 85% guest satisfaction.") }
    }

    private func scatter(_ result: PolicyTrial) -> some View {
        Section("Mood and margin") {
            Chart(result.rows) { row in
                PointMark(x: .value("Mood", row.closing.satisfaction), y: .value("Margin", row.closing.net))
                    .foregroundStyle(row.metTarget ? RoomInk.teal : RoomInk.orange)
                    .accessibilityLabel("Seed \(row.seed)")
                    .accessibilityValue(row.result())
            }.frame(height: 165)
        }
    }

    private func ranking(_ result: PolicyTrial) -> some View {
        Section("Ranked outcomes") {
            Picker("Order by", selection: $rank) {
                ForEach(RouteGoal.allCases) { Text($0.rawValue).tag($0) }
            }
            ForEach(result.sorted(by: rank)) { row in
                NavigationLink {
                    if let tape = try? DecisionTape.review(row.closing),
                       let baseline = try? DecisionTape.review(row.baseline) {
                        QuarterInspector(tape: tape, reference: baseline)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Seed \(row.seed)").font(.headline)
                        Text(row.result()).font(.subheadline)
                        Text("Against free responses · \(shiftMoney(row.gain))").font(.caption).foregroundStyle(RoomInk.muted)
                    }
                }
            }
        }
    }
}

