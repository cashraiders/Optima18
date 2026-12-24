import SwiftUI

struct HandoverEquipment: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var filter = HandoverWorkshop.Filter.all
    @State private var query = ""
    @State private var draft: HandoverAsset?

    var body: some View {
        List {
            tools()
            inventory()
            spending()
        }
        .handoverPage("Equipment")
        .sheet(item: $draft) { item in HandoverAssetForm(clock: clock, book: $book, draft: item) }
    }

    private func tools() -> some View {
        Section {
            Button(action: create) { Label("Add equipment", systemImage: "plus.circle") }
                .accessibilityIdentifier("handover.newAsset")
            NavigationLink { HandoverKitPicker(clock: clock, book: $book) } label: {
                Label("Add from plan", systemImage: "wand.and.stars")
            }
            NavigationLink { HandoverRounds(clock: clock, book: $book) } label: {
                Label("Inspection rounds", systemImage: "calendar.badge.clock")
            }
            TextField("Search equipment, tags or teams", text: $query)
            Picker("Show", selection: $filter) {
                ForEach(HandoverWorkshop.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func create() {
        query = ""
        filter = .all
        draft = HandoverAsset(inspection: book.now)
    }

    private func inventory() -> some View {
        let items = book.workshop.filtered(filter, text: query, now: book.now)
        return Section("Inventory · \(items.count)") {
            if items.isEmpty {
                ContentUnavailableView("No assets here", systemImage: "wrench.and.screwdriver",
                                       description: Text("Add equipment or change the search."))
            }
            ForEach(items) { asset in
                NavigationLink { HandoverAssetDetail(clock: clock, book: $book, id: asset.id) } label: { row(asset) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func row(_ asset: HandoverAsset) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RoomCaption(title: asset.tag + " · " + asset.condition.rawValue,
                        color: asset.condition == .ready ? RoomInk.teal : RoomInk.darkOrange)
            Text(asset.name).font(.headline)
            Text("\(asset.role.rawValue) · \(asset.visits.count) service entries").font(.subheadline).foregroundStyle(RoomInk.muted)
            if asset.nextDue <= clock.span.upperBound {
                Label("Check \(clock.label(asset.nextDue))", systemImage: "clock")
                    .foregroundStyle(asset.nextDue <= book.now ? RoomInk.darkOrange : RoomInk.muted).font(.caption)
            }
        }.padding(.vertical, 4)
    }

    private func spending() -> some View {
        Section {
            ForEach(CrewRole.allCases, id: \.self) { team in
                LabeledContent(team.rawValue, value: "$\(book.workshop.spending(role: team))")
            }
            LabeledContent("Total", value: "$\(book.workshop.spending())").font(.headline)
        } header: { Text("Service costs · all assets") } footer: {
            Text("Service costs are local estimates. Enter expenses in the financial desk separately.")
        }.listRowBackground(RoomInk.surface)
    }
}

struct HandoverAssetDetail: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var editing: HandoverAsset?
    @State private var servicing: HandoverAsset?
    @State private var ticket: HandoverTicket?
    @State private var removing = false
    @State private var message: String?

    var body: some View {
        List {
            if let asset = book.workshop.assets.first(where: { $0.id == id }) {
                overview(asset)
                actions(asset)
                issues(asset)
                history(asset)
                Section {
                    Button("Remove equipment", role: .destructive) { removing = true }
                }.listRowBackground(RoomInk.surface)
            }
        }
        .handoverPage("Asset details").handoverWarning($message)
        .sheet(item: $editing) { item in HandoverAssetForm(clock: clock, book: $book, draft: item) }
        .sheet(item: $servicing) { item in serviceForm(item) }
        .sheet(item: $ticket) { item in
            HandoverTicketForm(clock: clock, book: $book, draft: item, entry: item.draft(.new, now: book.now))
        }
        .confirmationDialog("Remove asset and service entries?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove equipment", role: .destructive, action: remove)
        }
    }

    private func overview(_ item: HandoverAsset) -> some View {
        Section {
            Text(item.name).font(.title2.bold())
            LabeledContent("Tag", value: item.tag)
            LabeledContent("Team", value: item.role.rawValue)
            LabeledContent("Condition", value: item.condition.rawValue)
                .foregroundStyle(item.condition == .ready ? RoomInk.teal : RoomInk.darkOrange)
            LabeledContent("Next check", value: item.nextDue <= clock.span.upperBound ? clock.label(item.nextDue) : "After shift")
            LabeledContent("Service costs", value: "$\(item.cost())")
        }.listRowBackground(RoomInk.night)
    }

    private func actions(_ item: HandoverAsset) -> some View {
        Section {
            Button { servicing = item } label: { Label("Log inspection or service", systemImage: "wrench") }
            Button { ticket = item.ticket() } label: { Label("Report equipment issue", systemImage: "exclamationmark.bubble") }
            Button("Edit equipment") { editing = item }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func issues(_ item: HandoverAsset) -> some View {
        let tickets = book.log.related(to: item.id)
        if !tickets.isEmpty {
            Section("Linked issues") {
                ForEach(tickets) { value in
                    NavigationLink { HandoverTicketDetail(clock: clock, book: $book, id: value.id) } label: {
                        handoverLabel(value.title, value.state.rawValue, symbol: "text.bubble")
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    @ViewBuilder private func history(_ item: HandoverAsset) -> some View {
        if !item.visits.isEmpty {
            Section("Service history") {
                ForEach(item.visits.reversed()) { visit in
                    VStack(alignment: .leading, spacing: 4) {
                        RoomCaption(title: "\(clock.label(visit.time)) · \(visit.condition.rawValue) · $\(visit.cost)", color: RoomInk.teal)
                        Text(visit.note)
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func serviceForm(_ item: HandoverAsset) -> some View {
        let time = max(book.now, item.visits.last?.time ?? book.now)
        return HandoverServiceForm(clock: clock, book: $book, asset: item, draft: .init(time: time, condition: item.condition))
    }

    private func remove() {
        do { try book.removeAsset(id); dismiss() } catch { message = error.localizedDescription }
    }
}

private func conditionPicker(_ binding: Binding<HandoverCondition>) -> some View {
    Picker("Condition", selection: binding) {
        ForEach(HandoverCondition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }
}

private struct HandoverAssetForm: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var draft: HandoverAsset

    var body: some View {
        HandoverForm(title: "Equipment", save: save) {
            identity()
            timing()
        }
    }

    private func identity() -> some View {
        Section {
            TextField("Equipment name", text: $draft.name)
            TextField("Unique tag", text: $draft.tag).textInputAutocapitalization(.characters)
            handoverTeam($draft.role)
            if draft.visits.isEmpty { conditionPicker($draft.initial) }
        } footer: { Text("Use the tag to distinguish similar items. Logging service updates the condition.") }
    }

    private func timing() -> some View {
        Section {
            if draft.visits.isEmpty { HandoverTime(title: "First check", clock: clock, time: $draft.inspection) }
            Stepper("Check every \(draft.interval * 15) min", value: $draft.interval, in: 1...48)
            let count = draft.schedule(through: clock.span.upperBound).count
            LabeledContent("Checks remaining", value: "\(count)")
        } footer: { Text("Each service entry restarts the interval from the recorded time.") }
    }

    private func save() throws {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.tag = draft.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        try book.workshop.save(draft)
    }
}

private struct HandoverServiceForm: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let asset: HandoverAsset
    @State var draft: HandoverService

    var body: some View {
        HandoverForm(title: "Service entry", save: save) {
            Section {
                Text(asset.name).font(.headline)
                let start = asset.visits.last?.time ?? clock.span.lowerBound
                HandoverTime(title: "Time", clock: clock, time: $draft.time, bounds: start...clock.span.upperBound)
                conditionPicker($draft.condition)
                TextField("Service note", text: $draft.note, axis: .vertical)
                LabeledContent("Cost (USD)") {
                    TextField("Cost", value: $draft.cost, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
            } footer: { Text("This updates the equipment register. Complete any related checklist entries separately.") }
        }
    }

    private func save() throws {
        draft.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        try book.workshop.service(asset.id, entry: draft)
    }
}

private struct HandoverRounds: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var message: String?

    var body: some View {
        let slots = book.workshop.rounds(through: clock.span.upperBound)
        List {
            tools()
            if slots.isEmpty {
                ContentUnavailableView("No rounds due", systemImage: "clock.badge.checkmark")
            }
            ForEach(slots.keys.sorted(), id: \.self) { slot in
                round(slot, items: slots[slot] ?? [])
            }
        }.handoverPage("Inspection rounds").handoverWarning($message)
    }

    private func tools() -> some View {
        Section {
            NavigationLink { HandoverInspectionDesk(clock: clock, book: $book, inspection: .init(time: book.now)) } label: {
                Label("Log round at " + clock.label(book.now), systemImage: "checkmark.circle")
            }
            Button(action: install) { Label("Add next checks to board", systemImage: "checklist") }
        } footer: {
            Text("Adds one unassigned check per asset with time for a 15-minute inspection. Changes to the register leave scheduled checks in place.")
        }.listRowBackground(RoomInk.surface)
    }

    private func round(_ time: Int, items: [HandoverAsset]) -> some View {
        Section(clock.label(time)) {
            ForEach(items) { item in
                NavigationLink { HandoverAssetDetail(clock: clock, book: $book, id: item.id) } label: {
                    handoverLabel(item.name, item.tag + " · " + item.role.rawValue, symbol: "wrench",
                                  accent: time <= book.now ? RoomInk.darkOrange : RoomInk.teal)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func install() {
        do {
            let next = try book.workshop.nextChecks(board: book.checks, through: clock.span.upperBound)
            let added = next.tasks.count - book.checks.tasks.count
            book.checks = next
            message = added > 0 ? "Added \(added) checks. Assign posts from the board." : "No new inspections to add."
        } catch { message = error.localizedDescription }
    }
}
