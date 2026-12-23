import SwiftUI

struct ShowReport: View {
    let night: ShowNight
    @State private var section = Page.crowd
    @State private var lead = 2
    @State private var riskyOnly = false
    @State private var position = 0

    private enum Page: String, CaseIterable {
        case crowd = "Crowd", booth = "Booth", light = "Lights"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s18) {
                Picker("Report", selection: $section) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if night.preflight().contains(where: \.critical) {
                    Label("Draft figures include all scheduled sets. Double bookings can inflate totals.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(RoomInk.darkOrange)
                }
                switch section {
                case .crowd: crowd()
                case .booth: booth()
                case .light: lighting()
                }
            }.padding(RoomInk.gutter)
        }
        .background(RoomPaper())
        .navigationTitle("Show report")
    }

    private func crowd() -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s14) {
            ShowGraph(night: night, marker: position)
            Text("We interpolate the floor from hourly rehearsal peaks. The energy target follows that curve, then dips toward closing.")
                .font(.footnote).foregroundStyle(RoomInk.muted)
            scorecards()
            inspection()
            if let weak = night.weakestStretch() { weakness(weak) }
            BenchHeading("Set by set", caption: "Energy within one point of target, weighted by the projected crowd.")
            ForEach(night.sets) { set in
                alignment(set)
            }
        }
    }

    private func scorecards() -> some View {
        let fit = night.fitScore(for: night.cast)
        return ViewThatFits(in: .horizontal) {
            HStack {
                BenchValueCard(label: "Energy match", value: "\(night.energyScore())%", symbol: "waveform.path.ecg")
                BenchValueCard(label: "Style fit", value: "\(fit)%", symbol: "record.circle")
            }
            Text("Energy match \(night.energyScore())% · Style fit \(fit)%")
        }
    }

    private func inspection() -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s6) {
            Stepper("Inspect \(night.plan.clock(at: position))", value: $position, in: 0...(night.slots - 1))
            LabeledContent("Estimated floor", value: "\(night.occupancy[position])")
            LabeledContent("Energy target", value: "\(night.target(at: position))/10")
            Text(night.advice(at: position)).foregroundStyle(RoomInk.lime).font(.subheadline)
        }.padding(RoomSpace.s14).background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
    }

    private func weakness(_ span: Range<Int>) -> some View {
        let focus = night.bestSlot(in: span) ?? span.lowerBound
        return Button {
            position = focus
        } label: {
            BenchModuleRow(title: "Biggest energy gap",
                           subtitle: "\(night.interval(span)) · inspect the busiest moment",
                           symbol: "waveform.path.ecg")
        }.buttonStyle(.plain)
    }

    private func alignment(_ set: ShowSet) -> some View {
        let mark = night.alignment(set)
        let fits = night.cast.fits(set.role, music: set.music)
        return VStack(alignment: .leading, spacing: RoomSpace.s6) {
            LabeledContent("\(night.plan.clock(at: set.start)) · \(night.cast.performer(set.role))", value: "\(mark)%")
            ProgressView(value: Double(mark), total: 100)
                .tint(mark >= 75 ? RoomInk.teal : RoomInk.darkOrange)
            Text(fits ? "Within preferred style" : "Outside preferred style")
                .font(.caption).foregroundStyle(RoomInk.muted)
        }.accessibilityElement(children: .combine)
    }

    private func booth() -> some View {
        let changes = night.transitions()
        return VStack(alignment: .leading, spacing: RoomSpace.s14) {
            BenchHeading("Performer calls", caption: "Set how far ahead to call each performer for soundcheck.")
            Stepper("Lead time \(lead * 15) min", value: $lead, in: 1...8)
            ForEach(ShowRole.allCases) { role in
                if let time = night.soundcheck(role, lead: lead) { call(role, time: time) }
            }
            if let busiest = night.busiestChange() {
                Text("Busiest act change at \(night.plan.clock(at: busiest.time)) with about \(night.occupancy[busiest.time]) on the floor.")
                    .foregroundStyle(RoomInk.teal).font(.subheadline)
            }
            transitions(changes)
        }
    }

    private func call(_ role: ShowRole, time: String) -> some View {
        let rest = night.restWindows(role)
        return VStack(alignment: .leading, spacing: RoomSpace.s6) {
            Text(night.cast.performer(role)).font(.headline)
            LabeledContent("Check in", value: time)
            LabeledContent("Scheduled", value: "\(night.runningTime(role)) min")
            ForEach(rest, id: \.lowerBound) { gap in
                LabeledContent("Break", value: night.interval(gap)).font(.footnote)
            }
        }.padding(RoomSpace.s14).background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
    }

    private func transitions(_ changes: [ShowChange]) -> some View {
        let shown = changes.filter { !riskyOnly || $0.warning != nil }
        return VStack(alignment: .leading, spacing: RoomSpace.s10) {
            BenchHeading("Handoffs", caption: "Adjacent sets with a single performer on each side.")
            Toggle("Warnings only", isOn: $riskyOnly)
            if shown.isEmpty {
                Text(riskyOnly ? "No flagged handoffs." : "No adjacent sets.").foregroundStyle(RoomInk.muted)
            }
            ForEach(shown) { item in handoff(item) }
        }
    }

    private func handoff(_ change: ShowChange) -> some View {
        let tempo = change.bpmChange.formatted(.number.sign(strategy: .always()))
        let energy = change.energyChange.formatted(.number.sign(strategy: .always()))
        return VStack(alignment: .leading, spacing: RoomSpace.s6) {
            Text("\(night.plan.clock(at: change.time))  ·  \(change.style.rawValue)").font(.headline)
            Text("\(tempo) BPM · \(energy) energy").font(.subheadline.monospacedDigit())
            if let warning = change.warning { Text(warning).foregroundStyle(RoomInk.darkOrange) }
            Divider()
        }
    }

    private func lighting() -> some View {
        let times = night.lightingTime()
        let changes = night.lightingChanges()
        let total = times.values.reduce(0, +)
        return VStack(alignment: .leading, spacing: RoomSpace.s14) {
            BenchHeading("Color time", caption: "The desk uses the longest lighting look. Ties favor the existing setup.")
            ForEach(RoomtoneLighting.allCases) { light in
                if let slots = times[light] { lightingBar(light, slots: slots, total: total) }
            }
            BenchHeading("Color changes", caption: "Only consecutive intervals with a color change are counted.")
            if changes.isEmpty { Text("No color changes.").foregroundStyle(RoomInk.muted) }
            ForEach(changes, id: \.self) { time in
                changeDetails(at: time)
            }
        }
    }

    private func lightingBar(_ style: RoomtoneLighting, slots: Int, total: Int) -> some View {
        ProgressView(value: Double(slots), total: Double(max(1, total))) {
            LabeledContent(style.title, value: "\(slots * 15) min")
        }.tint(Color(uiColor: HallStyle.gel(style)))
    }

    private func changeDetails(at time: Int) -> some View {
        let previous = night.covering(time - 1).first?.look(at: time - 1)
        let current = night.covering(time).first?.look(at: time)
        return HStack(alignment: .top) {
            Text(night.plan.clock(at: time)).font(.callout.monospacedDigit()).foregroundStyle(RoomInk.teal)
            if let previous, let current {
                Text("\(previous.light.title) → \(current.light.title)")
            }
        }
    }
}
