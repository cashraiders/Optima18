import SwiftUI

struct ShowPreview: View {
    @Binding var book: ProgramBook
    let plan: RoomtonePlan
    let tool: ShowTool?
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = ShowRecipe()
    @State private var preview: ProgramBook?
    @State private var message: String?
    @State private var replacing = false
    @State private var arrival: Int?

    var body: some View {
        let baseline = ShowNight(plan: plan, book: book)
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s18) {
                if let tool {
                    BenchHeading(tool.rawValue, caption: tool.explanation)
                    if tool == .cover { standby(baseline) }
                } else {
                    options(baseline)
                }
                if let preview { comparison(baseline, ShowNight(plan: plan, book: preview)) }
                if let message {
                    Label(message, systemImage: "info.circle").foregroundStyle(RoomInk.darkOrange)
                }
            }.padding(RoomInk.gutter)
        }
        .background(RoomPaper())
        .navigationTitle(tool == nil ? "Arrange the night" : "Repair preview")
        .safeAreaInset(edge: .bottom) {
            if let preview, preview != book { commitBar(preview) }
        }
        .onAppear {
            recipe.rebuild = !baseline.assignments.contains(where: \.isEmpty)
            update()
        }
        .onChange(of: recipe) { _, _ in update() }
        .onChange(of: arrival) { _, _ in update() }
        .onChange(of: book) { _, _ in update() }
        .confirmationDialog("Replace the unlocked sets and their cues?", isPresented: $replacing,
                            titleVisibility: .visible) {
            if let preview {
                Button("Replace unlocked sets", role: .destructive) { accept(preview) }
            }
        }
    }

    @ViewBuilder private func standby(_ night: ShowNight) -> some View {
        if let first = night.sets.first(where: { $0.role == .guest }), first.start < night.slots {
            let time = arrival ?? night.slots
            Picker("Guest available", selection: Binding(
                get: { time }, set: { arrival = $0 }
            )) {
                ForEach((first.start + 1)..<night.slots, id: \.self) { slot in
                    Text(night.plan.clock(at: slot)).tag(slot)
                }
                Text("Cancelled").tag(night.slots)
            }
            let minutes = night.sets.filter { $0.role == .guest }.reduce(0) { count, set in
                count + max(0, min(time, set.end) - set.start) * 15
            }
            Text("\(night.cast.dj.title) covers \(minutes) extra minutes. Check the original cue notes before confirming.")
                .foregroundStyle(RoomInk.muted).font(.footnote)
        } else {
            Text("No guest appears before closing.").foregroundStyle(RoomInk.muted)
        }
    }

    private func options(_ night: ShowNight) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            if !night.sets.isEmpty {
                Toggle("Replace unlocked sets", isOn: $recipe.rebuild)
                Text(recipe.rebuild ? "Locks protect the original times and cues." : "Only fill openings between existing sets.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            }
            Picker("Running order", selection: $recipe.order) {
                ForEach(ShowOrder.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Text(recipe.order.description).font(.subheadline)
            Picker("Energy", selection: $recipe.curve) {
                ForEach(ShowCurve.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Stepper("Aim for \(recipe.length * 15) min sets", value: $recipe.length, in: 2...8)
            Stepper("Check lights every \(recipe.cadence * 15) min", value: $recipe.cadence, in: 1...4)
        }
    }

    private func update() {
        let arranger = ShowArranger(book: book, plan: plan)
        do {
            let result: ProgramBook
            if let tool { result = try arranger.correct(tool, arrival: arrival) }
            else { result = try arranger.arrange(recipe) }
            message = result == book ? "No changes are needed for this selection." : nil
            preview = result
        } catch {
            preview = nil
            message = error.localizedDescription
        }
    }

    private func comparison(_ old: ShowNight, _ next: ShowNight) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            BenchHeading("Preview", caption: "\(next.sets.count) sets · \(next.cast.performer(.host))")
            ShowGraph(night: next)
            comparisonLine("Energy match", old.energyScore(), next.energyScore(), suffix: "%")
            comparisonLine("Booking cost", old.cast.fee(for: old.sets), next.cast.fee(for: next.sets), suffix: " USD")
            let issues = next.preflight()
            comparisonLine("Preflight flags", old.preflight().count, issues.count)
            if let first = issues.first {
                Text("\(next.plan.clock(at: first.time))   \(first.reason)").foregroundStyle(RoomInk.darkOrange)
            }
            ForEach(next.sets) { item in
                changeRow(item, in: next, previous: old.sets.first { $0.id == item.id })
            }
        }
    }

    private func comparisonLine(_ title: String, _ before: Int, _ after: Int, suffix: String = "") -> some View {
        LabeledContent(title) {
            if before == after {
                Text("\(after)\(suffix)").foregroundStyle(RoomInk.muted)
            } else {
                Text("\(before) → \(after)\(suffix)").foregroundStyle(RoomInk.teal)
            }
        }.font(.subheadline.monospacedDigit())
    }

    private func changeRow(_ item: ShowSet, in night: ShowNight, previous: ShowSet?) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s4) {
            Text(night.interval(item.span)).font(.caption.monospacedDigit()).foregroundStyle(RoomInk.teal)
            Text("\(night.cast.performer(item.role)) · \(item.music.title)").font(.headline)
            if let previous {
                Text(changes(previous, item, night: night)).font(.footnote).foregroundStyle(RoomInk.muted)
            } else {
                Text("\(item.bpm) BPM · \(item.opening.light.title) · \(item.cues.count) cues").font(.footnote)
            }
            Divider()
        }
    }

    private func changes(_ old: ShowSet, _ new: ShowSet, night: ShowNight) -> String {
        if old.locked { return "Protected by lock" }
        var changes: [String] = []
        if old.role != new.role { changes.append("Resident cover") }
        if old.span != new.span { changes.append("Previously \(night.interval(old.span))") }
        if old.bpm != new.bpm { changes.append("\(old.bpm) → \(new.bpm) BPM") }
        if old.handoff != new.handoff { changes.append(new.handoff.rawValue) }
        if old.opening != new.opening { changes.append("Opening energy \(new.opening.intensity)") }
        if old.cues != new.cues {
            let adjusted = old.cues.filter { !new.cues.contains($0) }.count
            changes.append("\(adjusted) cues changed")
        }
        return changes.isEmpty ? "Unchanged" : changes.joined(separator: " · ")
    }

    private func commitBar(_ preview: ProgramBook) -> some View {
        Button {
            if tool == nil && recipe.rebuild && book.sets.contains(where: { !$0.locked }) { replacing = true }
            else { accept(preview) }
        } label: { RoomActionLabel(title: "Use this order", symbol: "checkmark") }
        .buttonStyle(.plain)
        .padding(.horizontal, RoomInk.gutter).padding(.vertical, RoomSpace.s8)
        .background(RoomInk.paper)
        .accessibilityIdentifier("program.apply")
    }

    private func accept(_ result: ProgramBook) {
        book = result
        if book == result { dismiss() }
        else { message = "The running order was not saved. Check storage before trying again." }
    }
}

struct ShowCastPicker: View {
    @Binding var book: ProgramBook
    let night: ShowNight
    @Environment(\.dismiss) private var dismiss
    @State private var ceiling = 1150
    @State private var onlyNative = false
    @State private var selected: ShowCast?
    @State private var failure = false

    var body: some View {
        let candidates = night.orderCast(ceiling: ceiling, onlyNative: onlyNative)
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s16) {
                priorities()
                if let selected { selection(selected) }
                if candidates.isEmpty {
                    ContentUnavailableView("No affordable lineup", systemImage: "music.mic",
                                           description: Text("Raise the fee limit or allow more styles."))
                }
                ForEach(candidates, id: \.djKey) { option in
                    castRow(option)
                }
            }.padding(RoomInk.gutter)
        }
        .background(RoomPaper())
        .navigationTitle("Cast the show")
        .onChange(of: candidates) { _, choices in
            if let selected, !choices.contains(selected) { self.selected = nil }
        }
        .toolbar {
            if let selected {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Choose") { choose(selected) }.accessibilityIdentifier("program.chooseCast")
                }
            }
        }
    }

    private func priorities() -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s10) {
            BenchHeading("Style fit", caption: "Ranked by time the crowd hears a performer's preferred style. The desk always books a resident.")
            ForEach(ShowRole.allCases) { role in
                if night.runningTime(role) > 0 {
                    LabeledContent(role.rawValue, value: night.strongestGenre(for: role).title)
                }
            }
            Stepper("Booking limit  $\(ceiling)", value: $ceiling, in: 200...1150, step: 50)
            Toggle("Match resident to theme", isOn: $onlyNative)
            if night.runningTime(.guest) == 0 {
                Text("Assign a guest slot to a set to compare featured artists.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            }
            if failure { Text("The cast was not saved. Check storage and retry.").foregroundStyle(RoomInk.destructive) }
        }
    }

    private func castRow(_ cast: ShowCast) -> some View {
        let title = cast.artist == .resident ? cast.dj.title : "\(cast.dj.title) + \(cast.artist.title)"
        let fee = cast.fee(for: night.sets)
        let score = night.fitScore(for: cast)
        return BenchChoiceRow(title: title, detail: "$\(fee) · \(score)% style fit · \(cast.dj.specialty.title)",
                              selected: (selected ?? night.cast) == cast) {
            selected = cast
        }
    }

    private func selection(_ cast: ShowCast) -> some View {
        let delta = cast.fee(for: night.sets) - night.cast.fee(for: night.sets)
        let compatible = RoomtoneMusic.allCases.filter { cast.artist.suits($0) }
        return VStack(alignment: .leading, spacing: RoomSpace.s6) {
            Text(cast.dj.title).font(.headline)
            Text(cast.dj.detail)
            if cast.artist != .resident {
                Text(cast.artist.title).font(.headline)
                Text(compatible.map(\.title).joined(separator: " · "))
            }
            Text(delta == 0 ? "Same booking cost" : delta < 0 ? "Save $\(-delta)" : "Add $\(delta)")
                .foregroundStyle(RoomInk.teal)
        }
        .padding(RoomSpace.s14).background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
    }

    private func choose(_ cast: ShowCast) {
        var changed = book
        changed.dj = cast.dj
        changed.artist = cast.artist
        book = changed
        if book == changed { dismiss() } else { failure = true }
    }
}

private extension ShowCast {
    var djKey: String { dj.rawValue + "-" + artist.rawValue }
}
