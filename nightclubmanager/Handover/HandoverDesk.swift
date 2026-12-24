import SwiftUI

extension View {
    func handoverPage(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(RoomPaper())
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline).tint(RoomInk.darkOrange)
    }

    func handoverWarning(_ message: Binding<String?>) -> some View {
        alert("Shift handover", isPresented: Binding(get: { message.wrappedValue != nil },
                                                      set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}

struct HandoverForm<Content: View>: View {
    let title: String
    let save: () throws -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form(content: content)
                .handoverPage(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: commit).accessibilityIdentifier("handover.save") }
                }
                .handoverWarning($message)
        }
    }

    private func commit() {
        do { try save(); dismiss() } catch { message = error.localizedDescription }
    }
}

struct HandoverTime: View {
    let title: String
    let clock: HandoverClock
    @Binding var time: Int
    var bounds: ClosedRange<Int>? = nil

    var body: some View {
        Picker(title, selection: $time) {
            ForEach(Array(bounds ?? clock.span), id: \.self) { slot in
                Text(clock.label(slot)).tag(slot)
            }
        }
    }
}

func handoverRoleFilter(_ binding: Binding<CrewRole?>) -> some View {
    Picker("Team", selection: binding) {
        Text("All teams").tag(nil as CrewRole?)
        ForEach(CrewRole.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
    }
}

func handoverTeam(_ binding: Binding<CrewRole>, title: String = "Team") -> some View {
    Picker(title, selection: binding) {
        ForEach(CrewRole.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
    }
}

func handoverPriority(_ binding: Binding<HandoverPriority>) -> some View {
    Picker("Priority", selection: binding) {
        ForEach(HandoverPriority.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }
}

func handoverLabel(_ title: String, _ detail: String, symbol: String, accent: Color = RoomInk.darkOrange) -> some View {
    Label {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).foregroundStyle(RoomInk.ink)
            Text(detail).font(.subheadline).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    } icon: { Image(systemName: symbol).foregroundStyle(accent) }
}

struct HandoverDesk: View {
    let plan: RoomtonePlan
    @Binding var book: HandoverBook
    private var clock: HandoverClock { HandoverClock(plan: plan) }

    var body: some View {
        List {
            clockPanel()
            attention()
            checklist()
            registers()
            handover()
        }
        .handoverPage("Shift handover")
    }

    private func clockPanel() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                RoomCaption(title: clock.phase(book.now).rawValue + " · Manual clock", color: RoomInk.teal)
                Stepper(value: $book.now, in: clock.span) {
                    Text(clock.label(book.now)).font(.roomDisplay(36)).monospacedDigit()
                }
                Text(clock.offset(book.now)).font(.subheadline).foregroundStyle(RoomInk.muted)
            }.padding(.vertical, 5)
            HandoverTime(title: "Jump to time", clock: clock, time: $book.now)
            if let time = book.nextMilestone(after: book.now, plan: plan) {
                Button { book.now = time } label: { Label("Next milestone · \(clock.label(time))", systemImage: "forward.end") }
            }
        } footer: {
            Text("Move in 15-minute steps to review due work and timestamp entries. The desk and live shift keep their own clocks.")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func attention() -> some View {
        let due = book.checks.matches(.init(status: .due), plan: plan, now: book.now)
        let reviews = book.log.open.filter { $0.needsReview(at: book.now) }
        let inspections = book.workshop.filtered(.due, text: "", now: book.now)
        if !due.isEmpty || !reviews.isEmpty || !inspections.isEmpty {
            Section("Due now") {
                if !due.isEmpty {
                    NavigationLink {
                        HandoverChecks(clock: clock, book: $book, filter: .init(status: .due))
                    } label: { Label("\(due.count) pending checks", systemImage: "clock") }
                }
                if !reviews.isEmpty {
                    NavigationLink {
                        HandoverIssues(clock: clock, book: $book, scope: .review)
                    } label: { Label("\(reviews.count) follow-ups", systemImage: "bubble.left.and.exclamationmark.bubble.right") }
                }
                if !inspections.isEmpty {
                    NavigationLink {
                        HandoverEquipment(clock: clock, book: $book, filter: .due)
                    } label: { Label("\(inspections.count) inspections", systemImage: "wrench.and.screwdriver") }
                }
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func checklist() -> some View {
        let tasks = book.checks.tasks
        let complete = tasks.filter { $0.completed != nil }.count
        let gaps = book.checks.matches(.init(status: .gap), plan: plan, now: book.now).count
        return Section("Shift board") {
            if tasks.isEmpty {
                NavigationLink { HandoverStarter(clock: clock, book: $book) } label: {
                    handoverLabel("Build a checklist", "Start with the plan and hourly forecast.", symbol: "wand.and.stars", accent: RoomInk.teal)
                }.accessibilityIdentifier("handover.packs")
            }
            NavigationLink { HandoverChecks(clock: clock, book: $book) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    handoverLabel("Checklist", tasks.isEmpty ? "Create a check from scratch" : "\(complete) of \(tasks.count) complete", symbol: "checklist")
                    if !tasks.isEmpty {
                        ProgressView(value: Double(complete), total: Double(tasks.count)).tint(RoomInk.teal)
                    }
                }
            }.accessibilityIdentifier("handover.checks")
            NavigationLink { HandoverCoverage(clock: clock, book: $book) } label: {
                handoverLabel("Post coverage", "\(gaps) checks need cover", symbol: "person.2")
            }
            NavigationLink { HandoverDiary(clock: clock, book: $book) } label: {
                handoverLabel("Timeline", "Browse events by time and team", symbol: "clock.arrow.circlepath")
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func registers() -> some View {
        let items = book.property.filtered(.stored).count
        let urgent = book.log.open.filter { $0.priority == .urgent }.count
        return Section("Registers") {
            NavigationLink { HandoverIssues(clock: clock, book: $book) } label: {
                handoverLabel("Issue log", "\(book.log.open.count) open · \(urgent) urgent", symbol: "exclamationmark.bubble")
            }.accessibilityIdentifier("handover.issues")
            NavigationLink { HandoverEquipment(clock: clock, book: $book) } label: {
                handoverLabel("Equipment", "\(book.workshop.assets.count) assets · $\(book.workshop.spending()) spent", symbol: "wrench.and.screwdriver")
            }.accessibilityIdentifier("handover.equipment")
            NavigationLink { HandoverLostFound(clock: clock, book: $book) } label: {
                handoverLabel("Lost & found", "\(items) in storage · \(book.property.filtered(.missing).count) missing",
                              symbol: "bag.badge.questionmark")
            }.accessibilityIdentifier("handover.property")
        }.listRowBackground(RoomInk.surface)
    }

    private func handover() -> some View {
        Section("Pass the shift") {
            NavigationLink { HandoverReview(clock: clock, book: $book) } label: {
                handoverLabel("Shift review", "Check completion, response times and costs", symbol: "chart.bar.xaxis")
            }.accessibilityIdentifier("handover.review")
            NavigationLink { HandoverComposer(clock: clock, book: $book) } label: {
                handoverLabel("Handover brief", "Review open work and save a copy", symbol: "doc.text", accent: RoomInk.teal)
            }.accessibilityIdentifier("handover.brief")
            NavigationLink { HandoverArchive(book: $book) } label: {
                Label("Saved briefs · \(book.reports.count)", systemImage: "tray.full")
            }
        }.listRowBackground(RoomInk.surface)
    }
}
