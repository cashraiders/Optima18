import SwiftUI

struct TableDraft: Identifiable {
    let id = UUID()
    var request: TableRequest
    var stationID: UUID?
    var original: TableParty?
    var wait = false

    mutating func fit(to plan: RoomtonePlan) {
        let end = plan.durationHours * 4
        request.span = min(request.span, end)
        request.start = min(request.start, end - request.span)
        request.flexibility = min(request.flexibility, end - request.end)
    }

    func minimum(for choice: TableChoice) -> Int {
        guard let original, original.stationID == choice.id else { return choice.station.minimum }
        return original.minimum
    }
}

struct TableRequestEditor: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State var draft: TableDraft
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss
    private var end: Int { plan.durationHours * 4 }
    private var original: TableParty? { draft.original }

    var body: some View {
        let options = book.choices(for: cleanRequest(), excluding: original?.id, plan: plan)
        let selected = selection(options)
        Form {
            identity()
            timing()
            preferences()
            allocation(options, selected)
        }
        .onAppear { draft.fit(to: plan) }
        .tableEditor(original == nil ? "New party" : "Edit party",
                     action: draft.wait ? "Join waitlist" : "Reserve", cancel: { dismiss() }) {
            save(selected)
        }.opsWarning($warning)
    }

    private func cleanRequest() -> TableRequest {
        var request = draft.request
        request.clean()
        return request
    }

    private func selection(_ choices: [TableChoice]) -> TableChoice? {
        guard !draft.wait else { return nil }
        guard let id = draft.stationID else { return choices.first }
        return choices.first { $0.station.id == id }
    }

    private func identity() -> some View {
        Section {
            TextField("Party label", text: $draft.request.label)
                .accessibilityIdentifier("tables.partyName")
            Stepper("Guests · \(draft.request.size)", value: $draft.request.size, in: 1...24)
            TextField("Service note", text: $draft.request.note)
        } footer: {
            Text("Use an anonymous label of up to 36 characters. Avoid personal details in notes.")
        }
    }

    private func timing() -> some View {
        let last = max(0, end - draft.request.span)
        return Section {
            Stepper("Start · \(plan.clock(at: draft.request.start))", value: $draft.request.start, in: 0...last)
            Stepper("Stay · \(draft.request.span * 15) min", value: $draft.request.span, in: 1...max(1, end - draft.request.start))
            Stepper("Can wait · \(draft.request.flexibility * 15) min", value: $draft.request.flexibility,
                    in: 0...max(0, min(12, end - draft.request.end)))
        } header: {
            Text(draft.request.window(plan))
        } footer: {
            Text("Allow later starts to find more options. The selected start becomes fixed when reserved.")
        }
        .onChange(of: draft.request.end) { draft.fit(to: plan) }
    }

    private func preferences() -> some View {
        Section("Required features") {
            Picker("Room", selection: $draft.request.room) {
                Text("Any room").tag(TableRoom?.none)
                ForEach(TableRoom.openRooms(plan), id: \.self) { room in Text(room.name).tag(Optional(room)) }
                if let room = draft.request.room, !room.isOpen(in: plan) {
                    Text(room.name + " · closed").tag(Optional(room))
                }
            }
            Toggle("Step-free access", isOn: $draft.request.stepFree)
        }
    }

    private func allocation(_ choices: [TableChoice], _ selected: TableChoice?) -> some View {
        Section("Placement") {
            if (original?.deposit ?? 0) == 0 { Toggle("Waitlist only", isOn: $draft.wait) }
            if draft.wait { Text("No table or minimum will be held.").foregroundStyle(RoomInk.muted) }
            else if choices.isEmpty { noMatch() }
            else {
                if draft.stationID != nil {
                    Button("Use first match") { draft.stationID = nil }
                }
                if selected == nil { Text("Choose a different table.").foregroundStyle(RoomInk.darkOrange) }
                ForEach(choices) { option in choiceRow(option, selected: option == selected) }
            }
        }
    }

    @ViewBuilder private func noMatch() -> some View {
        if let message = validationMessage() { Text(message).foregroundStyle(RoomInk.darkOrange) }
        else {
            Text(book.reasonWaiting(draft.request, plan: plan))
            if (original?.deposit ?? 0) == 0 { Button("Keep on waitlist") { draft.wait = true } }
            else { Text("Return the deposit before moving to the waitlist.").foregroundStyle(RoomInk.muted) }
        }
    }

    private func validationMessage() -> String? {
        do { try cleanRequest().validate(); return nil }
        catch { return error.localizedDescription }
    }

    private func choiceRow(_ option: TableChoice, selected: Bool) -> some View {
        Button { draft.stationID = option.id } label: {
            HStack {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.display(for: draft.request, plan: plan)).font(.headline)
                    Text("\(option.station.room.name) · \(option.station.seats) seats · \(shiftMoney(draft.minimum(for: option))) min")
                        .foregroundStyle(RoomInk.muted).font(.footnote)
                }
            }
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save(_ choice: TableChoice?) {
        do {
            try cleanRequest().validate()
            guard draft.wait || choice != nil else {
                warning = "Select a matching table or join the waitlist."
                return
            }
            try $book.applyToTables { current in
                if let original, current.party(original.id) != original { throw TableIssue.stale }
                try current.saveRequest(draft.request, editing: original?.id, at: choice, plan: plan)
            }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

struct TableWaitlist: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var strategy: TableQueueOrder = .arrival
    @State private var proposal: TableProposal?
    @State private var warning: String?
    @State private var draft: TableDraft?
    @State private var confirming = false

    var body: some View {
        List {
            if book.count(.waiting) == 0 { empty() }
            else {
                matching()
                if let proposal {
                    assignments(proposal)
                    unresolved(proposal)
                }
            }
        }
        .tablePage("Match waitlist")
        .toolbar {
            Button { draft = TableDraft(request: book.newRequest(plan: plan), wait: true) } label: {
                Label("Add to waitlist", systemImage: "plus")
            }.disabled(book.parties.count >= 128)
        }
        .sheet(item: $draft) { item in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: item) }
        }
        .onChange(of: strategy, initial: true) { prepare() }
        .onChange(of: book) { prepare() }
        .confirmationDialog("Reserve all proposed tables?", isPresented: $confirming) {
            Button("Apply reservations", action: apply)
        }
        .opsWarning($warning)
    }

    private func empty() -> some View {
        ContentUnavailableView("No one waiting", systemImage: "person.2",
                               description: Text("Use + to add a party, then review possible placements."))
            .listRowBackground(RoomInk.surface)
    }

    private func matching() -> some View {
        Section {
            Picker("Priority", selection: $strategy) {
                ForEach(TableQueueOrder.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }
            if let proposal {
                Text(proposal.summary()).font(.subheadline.monospacedDigit())
                Button("Reserve \(proposal.assigned.count) parties") { confirming = true }
                    .disabled(proposal.assigned.isEmpty)
            }
        } footer: {
            Text("Each party gets its earliest match in priority order. Existing reservations stay fixed.")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func assignments(_ result: TableProposal) -> some View {
        if !result.assigned.isEmpty {
            Section("Proposed · \(result.assigned.count)") {
                ForEach(result.assigned) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        TablePartyLink(plan: plan, book: $book, party: item.party)
                        Text(item.description(plan)).font(.footnote).foregroundStyle(RoomInk.teal)
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    @ViewBuilder private func unresolved(_ result: TableProposal) -> some View {
        if !result.remaining.isEmpty {
            Section("Still waiting · \(result.remaining.count)") {
                ForEach(result.remaining) { party in
                    VStack(alignment: .leading, spacing: 5) {
                        TablePartyLink(plan: plan, book: $book, party: party)
                        Text(result.result.reasonWaiting(party.request, plan: plan))
                            .font(.footnote).foregroundStyle(RoomInk.muted)
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func prepare() {
        proposal = nil
        guard book.count(.waiting) > 0 else { return }
        do { proposal = try strategy.proposal(in: book, plan: plan) }
        catch { warning = error.localizedDescription }
    }

    private func apply() {
        guard let proposal else { return }
        do { try $book.applyToTables { try proposal.apply(to: &$0) } }
        catch { warning = error.localizedDescription }
    }
}
