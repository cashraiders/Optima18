import SwiftUI
import Combine
import Charts

/// Every mutation replaces a full, valid route. Editing during a search cancels
/// its task so a late answer cannot undo a new choice.
@MainActor
final class ReplayBench: ObservableObject {
    @Published private(set) var reference: DecisionTape?
    @Published private(set) var tape: DecisionTape?
    @Published private(set) var result: DecisionSearch?
    @Published private(set) var searching = false
    @Published var warning: String?
    @Published var limits = RouteLimits() {
        didSet { if oldValue != limits { cancelSearch() } }
    }
    private var task: Task<Void, Never>?
    private var undo: [DecisionTape] = []
    private var redo: [DecisionTape] = []
    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }

    func open(_ source: () throws -> DecisionTape) {
        do {
            let item = try source()
            cancelSearch()
            undo.removeAll()
            redo.removeAll()
            limits = RouteLimits()
            reference = item
            tape = item
        } catch { warning = error.localizedDescription }
    }

    private func replace(_ candidate: DecisionTape) {
        guard let tape, candidate.end.ticket.id == tape.end.ticket.id, tape.choices != candidate.choices else { return }
        cancelSearch()
        undo.append(tape)
        if undo.count > 16 { undo.removeFirst() }
        redo.removeAll()
        self.tape = candidate
    }

    func modify(hour: Int, response: Int) {
        guard let tape, !limits.pins.contains(hour) else { return }
        do { replace(try tape.amending(hour: hour, choice: response)) }
        catch { warning = error.localizedDescription }
    }

    func togglePin(_ hour: Int) {
        guard tape?.choices.indices.contains(hour) == true else { return }
        if limits.pins.contains(hour) { limits.pins.remove(hour) }
        else { limits.pins.insert(hour) }
    }

    func stepHistory(back: Bool) {
        guard let current = tape, let source = back ? undo.last : redo.last else { return }
        cancelSearch()
        if back {
            undo.removeLast()
            redo.append(current)
        } else {
            redo.removeLast()
            undo.append(current)
        }
        tape = source
    }

    func resetDraft() {
        guard let reference else { return }
        limits.pins.removeAll()
        replace(reference)
    }

    func search() {
        guard let tape, !searching else { return }
        result = nil
        searching = true
        let request = DecisionSearch(tape: tape, limits: limits)
        task = Task { [weak self] in
            do {
                let response = try await request.solve()
                try Task.checkCancellation()
                self?.result = response
            } catch {
                if Task.isCancelled { return }
                self?.warning = error.localizedDescription
            }
            self?.searching = false
            self?.task = nil
        }
    }

    func cancelSearch() {
        task?.cancel()
        task = nil
        searching = false
        result = nil
    }

    func adopt() {
        guard let result, let winner = result.winner, result.limits == limits,
              result.tape.end.ticket == tape?.end.ticket else { return }
        do {
            let revised = try DecisionTape.review(winner)
            replace(revised)
        } catch { warning = error.localizedDescription }
    }
}

struct DecisionStudio: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var live: LiveShiftStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DecisionCard.key) private var stored = Data()
    @StateObject private var bench = ReplayBench()
    @State private var seed = 17
    @State private var updating = false
    @State private var showingSave = false
    @State private var replacing = false

    var body: some View {
        NavigationStack {
            List {
                inputPanel()
                if let tape = bench.tape {
                    outcome(tape)
                    tools(tape)
                    if !stored.isEmpty { cardPanel() }
                    choices(tape)
                }
            }
            .navigationTitle("Decision studio")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(RoomPaper())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) { historyButtons() }
            }
            .onAppear {
                if bench.tape == nil {
                    seed = live.suggestedSeed
                    startAtDesk()
                }
            }
            .onChange(of: bench.tape?.end.ticket) { showingSave = false }
            .opsWarning($bench.warning)
            .confirmationDialog("Replace the saved decision card?", isPresented: $replacing) {
                Button("Replace card", role: .destructive, action: saveCard)
            }
        }
        .onDisappear { bench.cancelSearch() }
        .tint(RoomInk.darkOrange)
    }

    private func inputPanel() -> some View {
        Section {
            DisclosureGroup("Source & event seed", isExpanded: $updating) {
                Stepper("Desk seed \(seed)", value: $seed, in: 1...999)
                Button("Rebuild from current desk", action: startAtDesk)
                if !live.history.isEmpty {
                    Menu("Study a finished shift") {
                        ForEach(live.history) { shift in
                            Button("\(shift.plan.title) · \(shift.ticket.opened.formatted(RoomClock.recorded)) · \(shiftMoney(shift.net))") {
                                useReceipt(shift)
                            }
                        }
                    }
                }
                Text("Changing source replaces this draft only. Live results and the next fund stay unchanged.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func startAtDesk() {
        bench.open { try DecisionTape.freeRoute(plan: studio.plan, seed: seed, fund: live.openingBudget) }
        updating = false
    }

    private func useReceipt(_ session: LiveShiftSession) {
        bench.open { try DecisionTape.review(session) }
        seed = session.ticket.seed
        updating = false
    }

    private func outcome(_ tape: DecisionTape) -> some View {
        let session = tape.end
        let change = session.net - (bench.reference?.end.net ?? session.net)
        return Section {
            VStack(alignment: .leading, spacing: 9) {
                RoomCaption(title: "Seed \(session.ticket.seed) · \(shiftMoney(session.ticket.budget)) starting fund", color: RoomInk.teal)
                Text(session.plan.title).font(.title2.bold())
                Text("\(shiftMoney(session.net)) · \(session.satisfaction)% mood")
                    .font(.roomDisplay(28)).accessibilityIdentifier("replay.outcome")
                Text("Spent \(shiftMoney(session.spent)) · next fund \(shiftMoney(session.nextBudget))")
                if let baseline = bench.reference {
                    let edits = tape.changedHours(from: baseline)
                    if !edits.isEmpty {
                        Text("\(edits.count) decisions changed · \(shiftMoney(change)) margin change").foregroundStyle(RoomInk.lime)
                    } else {
                        Text("Starting route · \(baseline.end.spent == 0 ? "free responses" : "recorded responses")")
                            .foregroundStyle(RoomInk.muted)
                    }
                }
            }.padding(.vertical, 6)
        }.listRowBackground(RoomInk.night)
    }

    private func tools(_ tape: DecisionTape) -> some View {
        Section {
            NavigationLink { RouteOptimizer(bench: bench) } label: {
                Label("Find a better route", systemImage: "point.3.connected.trianglepath.dotted")
            }.accessibilityIdentifier("replay.optimize")
            NavigationLink { QuarterInspector(tape: tape, reference: bench.reference ?? tape) } label: {
                Label("Inspect the night in 3D", systemImage: "cube")
            }.accessibilityIdentifier("replay.inspect")
            NavigationLink { PolicyLab(tape: tape) } label: {
                Label("Test across seeds", systemImage: "chart.bar.xaxis")
            }.accessibilityIdentifier("replay.seeds")
            Button {
                if stored.isEmpty { saveCard() } else { replacing = true }
            } label: {
                Label(showingSave ? "Saved to live shift" : "Save decision card", systemImage: showingSave ? "checkmark" : "bookmark")
            }.accessibilityIdentifier("replay.save")
            ShareLink(item: tape.notes()) { Label("Share decisions", systemImage: "square.and.arrow.up") }
        } footer: {
            Text("Save one reference card. The next matching live shift can show its responses. Decisions are always yours.")
        }.listRowBackground(RoomInk.surface)
    }

    private func saveCard() {
        guard let tape = bench.tape else { return }
        do {
            stored = try DecisionCard.archive(tape)
            showingSave = true
        } catch { bench.warning = error.localizedDescription }
    }

    private func cardPanel() -> some View {
        Section("Saved decision card") {
            if let card = try? DecisionCard.restore(stored) {
                Text("\(card.ticket.plan.title) · seed \(card.ticket.seed) · $\(card.ticket.budget)")
                if !card.alignment(plan: studio.plan, budget: live.openingBudget) {
                    Text("The desk setup or opening fund changed. Rehearse the same decisions on this desk, then save an updated card.")
                        .font(.footnote).foregroundStyle(RoomInk.muted)
                }
                Button("Try card on current desk") {
                    bench.open { try card.replayOnDesk(studio.plan, budget: live.openingBudget) }
                    seed = card.ticket.seed
                }
                if card.ticket.plan.durationHours != studio.plan.durationHours {
                    Text("The desk needs a \(card.ticket.plan.durationHours)-hour shift for this card.")
                        .font(.footnote)
                }
            } else { Text("Saved card unavailable. Remove it or save a new one.") }
            Button("Remove card", role: .destructive) {
                stored = Data()
                showingSave = false
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func choices(_ tape: DecisionTape) -> some View {
        Section {
            ForEach(tape.choices.indices, id: \.self) { hour in
                if let item = tape.segment(hour) {
                    NavigationLink {
                        CueComparison(bench: bench, hour: hour)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(item.first.clock) · \(item.cue.title)").font(.headline)
                            Text(item.response.title).foregroundStyle(RoomInk.teal)
                            Text(item.summary()).font(.footnote).foregroundStyle(RoomInk.muted)
                            if bench.limits.pins.contains(hour) { Label("Pinned", systemImage: "pin.fill").font(.caption) }
                        }.padding(.vertical, 3)
                    }.accessibilityIdentifier("replay.cue.\(hour)")
                }
            }
            if let reference = bench.reference, reference.choices != tape.choices {
                Button("Reset to starting route", action: bench.resetDraft)
            }
        } header: { Text("Review a decision") }
          footer: { Text("Each response lasts 45 minutes. A pin keeps the current response during a route search.") }
            .listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func historyButtons() -> some View {
        Button { bench.stepHistory(back: true) } label: { Label("Undo decision edit", systemImage: "arrow.uturn.backward") }
            .disabled(!bench.canUndo)
        Button { bench.stepHistory(back: false) } label: { Label("Redo decision edit", systemImage: "arrow.uturn.forward") }
            .disabled(!bench.canRedo)
    }
}

private struct CueComparison: View {
    @ObservedObject var bench: ReplayBench
    let hour: Int

    var body: some View {
        List {
            if let tape = bench.tape, let item = tape.segment(hour) {
                Section {
                    Text(item.cue.title).font(.title2.bold())
                    Text(item.cue.question)
                    LabeledContent("Available at \(item.first.clock)", value: shiftMoney(item.first.reserve))
                    Toggle("Pin this response", isOn: Binding(get: { bench.limits.pins.contains(hour) },
                                                             set: { _ in bench.togglePin(hour) }))
                }
                ForEach(item.cue.responses.indices, id: \.self) { index in
                    option(index, item: item, tape: tape)
                }
            }
        }.navigationTitle("Compare responses").navigationBarTitleDisplayMode(.inline)
    }

    private func option(_ index: Int, item: TapeSegment, tape: DecisionTape) -> some View {
        let option = item.cue.responses[index]
        let preview = Result { try tape.amending(hour: hour, choice: index) }
        return Section {
            Text(option.title).font(.headline)
            Text("\(option.detail) · \(shiftMoney(option.cost))").foregroundStyle(RoomInk.muted)
            switch preview {
            case .success(let revised):
                if let changed = revised.segment(hour) {
                    Text("Through \(changed.last.clock)").font(.caption)
                    ForEach([TapeMetric.queue, .orders, .mood]) { metric in
                        LabeledContent(metric.rawValue, value: changed.change(in: metric))
                    }
                }
                Text("At close · \(shiftMoney(revised.end.net)) · \(revised.end.satisfaction)% mood")
                Button(item.choice == index ? "Selected" : "Use this response") { bench.modify(hour: hour, response: index) }
                    .disabled(item.choice == index || bench.limits.pins.contains(hour))
                    .accessibilityIdentifier("replay.pick.\(index)")
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(RoomInk.darkOrange)
            }
        }
    }
}

