import SwiftUI

/// The venue renderer receives the same frozen plan and counters as the
/// controls. All actions remain usable while the model is loading or offline.
struct LiveShiftView<Venue: View>: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var store: LiveShiftStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var seed: Int?
    @State private var showArchive = false
    @State private var confirmDiscard = false
    @State private var confirmReset = false
    @AppStorage(DecisionCard.key) private var savedCard = Data()
    @State private var card: DecisionCard?

    private let venue: (RoomtonePlan, Int, Int, Int) -> Venue

    init(@ViewBuilder venue: @escaping (RoomtonePlan, Int, Int, Int) -> Venue) {
        self.venue = venue
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s15) {
                    Color.clear.frame(height: RoomSpace.s0).id("top")
                    if let notice = store.notice {
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(RoomInk.destructive)
                            .accessibilityIdentifier("live.notice")
                    }
                    if store.blocked {
                        recovery
                    } else if let session = store.current {
                        board(session)
                    } else {
                        briefing
                    }
                    if typeSize.isAccessibilitySize { controls }
                }
                .padding(.horizontal, RoomInk.gutter)
                .padding(.bottom, RoomSpace.s20)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: store.current?.id) { reader.scrollTo("top", anchor: .top) }
            .onChange(of: store.current?.isClosed) { reader.scrollTo("top", anchor: .top) }
            .onChange(of: store.notice) { reader.scrollTo("top", anchor: .top) }
        }
        .safeAreaInset(edge: .bottom, spacing: RoomSpace.s0) {
            if !typeSize.isAccessibilitySize && !store.blocked {
                controls.padding(.horizontal, RoomInk.gutter).padding(.vertical, RoomSpace.s10)
                    .background(RoomInk.slate)
                    .overlay(alignment: .top) { Divider().overlay(RoomInk.line) }
            }
        }
        .background(RoomPaper())
        .foregroundStyle(RoomInk.ink)
        .navigationTitle("Live shift")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { actions }
        .sheet(isPresented: $showArchive) {
            ShiftHistorySheet { session in
                studio.editPlan { $0 = session.plan }
                if studio.plan == session.plan {
                    if store.current != nil { store.returnToSetup() }
                    seed = session.ticket.seed
                    showArchive = false
                }
            }
        }
        .alert("Discard this shift?", isPresented: $confirmDiscard) {
            Button("Discard shift", role: .destructive) { store.returnToSetup() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your current decisions. Your desk plan, completed shifts and opening fund will stay intact.")
        }
        .alert("Reset live shifts?", isPresented: $confirmReset) {
            Button("Reset live shifts", role: .destructive) { store.reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces both checkpoints and clears all live shift history. Your desk plan and rehearsals are safe.")
        }
        .task(id: store.isRunning) {
            while store.isRunning {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled, phase == .active else { return }
                store.pulse()
            }
        }
        .onChange(of: phase) { if phase != .active { store.pause() } }
        .onChange(of: savedCard, initial: true) { card = try? DecisionCard.restore(savedCard) }
        .onDisappear { store.pause() }
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !store.history.isEmpty {
                Button {
                    store.pause()
                    showArchive = true
                } label: { Label("Shift history", systemImage: "clock.arrow.circlepath") }
                    .accessibilityIdentifier("live.history")
            }
            if store.isActive {
                Menu {
                    Button {
                        store.undoDecision()
                    } label: { Label("Undo last decision", systemImage: "arrow.uturn.backward") }
                    .disabled(store.current?.ticket.choices.isEmpty != false)
                    .accessibilityIdentifier("live.undo")
                    Button(role: .destructive) {
                        store.pause()
                        confirmDiscard = true
                    } label: { Label("Discard shift", systemImage: "trash") }
                } label: { Label("Shift options", systemImage: "ellipsis.circle") }
                .accessibilityIdentifier("live.menu")
            }
        }
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            Button("Try again") { store.reload() }.buttonStyle(.bordered)
            Button("Reset live shifts", role: .destructive) { confirmReset = true }
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder private var briefing: some View {
        let plan = studio.plan
        let forecast = studio.forecast
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            RoomCaption(title: "Night \(store.completedCount + 1)  /  Rehearsal peaks", color: RoomInk.darkOrange)
            Text(plan.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text("\(RoomClock.label(plan.openingHour)) – \(RoomClock.label(plan.openingHour + plan.durationHours))   ·   \(plan.expectedGuests) guests")
                .font(.subheadline.monospacedDigit()).foregroundStyle(RoomInk.muted)
        }
        venue(plan, forecast.peakOccupancy, forecast.maxQueue, 0)
        ShiftMetricStrip(values: [
            ("Inside", "\(forecast.peakOccupancy)", "live.peak"),
            ("Queue", "\(forecast.maxQueue)", "live.peakQueue"),
            ("Mood", "\(forecast.satisfaction)%", "live.forecast"),
            ("Fund", "$\(store.openingBudget)", "live.fund")
        ])
        Stepper(value: Binding(get: { seed ?? store.suggestedSeed }, set: { seed = $0 }), in: 1...999) {
            Text("Event seed \(seed ?? store.suggestedSeed)").font(.headline.monospacedDigit())
        }.accessibilityIdentifier("live.seed")
        if let card, card.alignment(plan: plan, budget: store.openingBudget) {
            if card.ticket.seed != (seed ?? store.suggestedSeed) {
                Button("Use decision card seed \(card.ticket.seed)") { seed = card.ticket.seed }
                    .frame(minHeight: 44)
            } else {
                Label("Decision card ready", systemImage: "bookmark.fill").foregroundStyle(RoomInk.teal)
            }
        }
        Text("Each hour brings a decision. Aim for 85% satisfaction and a positive margin. Use the same seed to replay the same events.")
            .font(.callout).foregroundStyle(RoomInk.muted)
        DisclosureGroup("How the shift works") {
            VStack(alignment: .leading, spacing: RoomSpace.s10) {
                Text("Play advances 15 minutes every two seconds and stops at each decision. Next cue skips quiet periods. Leaving pauses the clock.")
                Text("A response lasts 45 minutes. Added stock stays until closing. Response costs come from the fund and reduce your margin.")
                Text("Each admission earns $12 and each drink adds $\(plan.bar.grossPerServe). The margin includes your full staffing and setup costs from the start.")
                Text("Your plan is fixed at opening. Roomtone saves each step and keeps your last \(ShiftBook.historyLimit) finished shifts on this device.")
            }
            .padding(.top, RoomSpace.s8).font(.callout).foregroundStyle(RoomInk.muted)
        }
    }

    @ViewBuilder private func board(_ shift: LiveShiftSession) -> some View {
        ShiftClockHeader(shift: shift, running: store.isRunning)
        if shift.isClosed {
            ShiftReport(shift: shift)
        } else {
            ShiftMetricStrip(values: [
                ("Inside", "\(shift.inside)", "live.inside"),
                ("Queue", "\(shift.queue)", "live.queue"),
                ("Orders", "\(shift.orders)", "live.orders"),
                ("Mood", shift.tick == 0 ? "—" : "\(shift.mood)%", "live.mood")
            ])
            venue(shift.plan, shift.inside, shift.queue, shift.orders)
            if let cue = shift.cue {
                if let response = card?.instruction(for: shift) {
                    Label("Decision card · " + response.title, systemImage: "bookmark.fill")
                        .foregroundStyle(RoomInk.teal).accessibilityIdentifier("live.card")
                }
                ShiftPreview(shift: shift, cue: cue)
            } else if let response = shift.activeResponse {
                Label("\(response.title) until \(shift.plan.clock(at: shift.tick / 4 * 4 + 4))",
                      systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(RoomInk.teal)
            } else {
                Text("Next decision at \(shift.plan.clock(at: shift.tick + 1)). Play advances 15 minutes every two seconds.")
                    .font(.callout).foregroundStyle(RoomInk.muted)
            }
            ShiftMetricStrip(values: [
                ("Stock", "\(shift.stock)", "live.stock"),
                ("Served", "\(shift.served)", "live.served"),
                ("Admitted", "\(shift.admitted)", "live.admitted"),
                ("Margin", shiftMoney(shift.net), "live.net")
            ])
            Text(shift.plan.title).font(.headline)
            Text("Room capacity \(shift.forecast.capacity) · Seed \(shift.ticket.seed) · \(shift.plan.durationHours) hours")
                .font(.subheadline).foregroundStyle(RoomInk.muted)
            if shift.plan != studio.plan {
                Text("The desk changed after opening. This shift still uses the original plan.")
                    .font(.callout).foregroundStyle(RoomInk.darkOrange)
            }
            ShiftLog(shift: shift)
        }
    }

    @ViewBuilder private var controls: some View {
        if store.blocked {
            EmptyView()
        } else if let shift = store.current {
            if shift.isClosed {
                Button {
                    seed = nil
                    store.returnToSetup()
                } label: { RoomActionLabel(title: "Plan next night", symbol: "moon.stars") }
                    .buttonStyle(.plain).accessibilityIdentifier("live.next")
            } else if let cue = shift.cue {
                ShiftChoices(shift: shift, cue: cue)
            } else {
                ShiftTransport(shift: shift)
            }
        } else {
            Button {
                store.start(plan: studio.plan, seed: seed ?? store.suggestedSeed)
            } label: { RoomActionLabel(title: "Open doors", symbol: "door.left.hand.open") }
                .buttonStyle(.plain).accessibilityIdentifier("live.start")
        }
    }
}
