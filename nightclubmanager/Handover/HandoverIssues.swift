import SwiftUI

struct HandoverIssues: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var scope: HandoverLog.Scope = .active
    @State private var category: HandoverCategory?
    @State private var query = ""
    @State private var draft: HandoverTicket?

    var body: some View {
        List {
            filters()
            results(book.log.filtered(scope, category: category, text: query, now: book.now))
        }
        .handoverPage("Issue log")
        .sheet(item: $draft) { item in
            HandoverTicketForm(clock: clock, book: $book, draft: item, entry: item.draft(.new, now: book.now))
        }
    }

    private func filters() -> some View {
        Section {
            Button(action: create) { Label("Report issue", systemImage: "plus.circle") }
                .accessibilityIdentifier("handover.newIssue")
            TextField("Search issues, notes and crew", text: $query)
            Picker("Show", selection: $scope) {
                ForEach(HandoverLog.Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Category", selection: $category) {
                Text("All categories").tag(nil as HandoverCategory?)
                ForEach(HandoverCategory.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func create() {
        draft = HandoverTicket(category: category ?? .service)
        query = ""
        category = nil
        scope = .active
    }

    private func results(_ items: [HandoverTicket]) -> some View {
        Section("Issues · \(items.count)") {
            if items.isEmpty {
                ContentUnavailableView("No issues here", systemImage: "text.bubble",
                                       description: Text("Report an issue or change the filters."))
            }
            ForEach(items) { ticket in
                NavigationLink { HandoverTicketDetail(clock: clock, book: $book, id: ticket.id) } label: { row(ticket) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func row(_ ticket: HandoverTicket) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RoomCaption(title: ticket.priority.rawValue + " · " + ticket.state.rawValue,
                        color: ticket.priority == .urgent ? RoomInk.darkOrange : RoomInk.teal)
            Text(ticket.title).font(.headline)
            Text("\(ticket.role.rawValue) · \(ticket.owner.isEmpty ? "Unassigned" : ticket.owner) · \(ticket.age(at: book.now)) min")
                .font(.subheadline).foregroundStyle(RoomInk.muted)
            if let time = ticket.review {
                Label("Review \(clock.label(time))", systemImage: "clock")
                    .font(.caption).foregroundStyle(ticket.needsReview(at: book.now) ? RoomInk.darkOrange : RoomInk.muted)
            }
        }.padding(.vertical, 4)
    }
}

struct HandoverTicketDetail: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HandoverUpdate?
    @State private var removing = false

    var body: some View {
        List {
            if let ticket = book.log.tickets.first(where: { $0.id == id }) {
                summary(ticket)
                actions(ticket)
                history(ticket)
                if ticket.state == .closed { deletion() }
            }
        }.handoverPage("Issue details")
            .sheet(item: $draft) { value in
                if let ticket = book.log.tickets.first(where: { $0.id == id }) {
                    HandoverTicketForm(clock: clock, book: $book, draft: ticket, entry: value)
                }
            }
            .confirmationDialog("Remove issue and its updates?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove issue", role: .destructive) { book.log.removeClosed(id); dismiss() }
            }
    }

    private func summary(_ ticket: HandoverTicket) -> some View {
        Section {
            Text(ticket.title).font(.title2.bold())
            LabeledContent("Category", value: ticket.category.rawValue)
            LabeledContent("Status", value: ticket.state.rawValue)
            LabeledContent(ticket.role.rawValue + " team", value: ticket.owner.isEmpty ? "Unassigned" : ticket.owner)
            if let id = ticket.asset, let item = book.workshop.assets.first(where: { $0.id == id }) {
                LabeledContent("Equipment", value: "\(item.tag) · \(item.name)")
            }
            if let time = ticket.review { LabeledContent("Review", value: clock.label(time)) }
            if ticket.state != .closed {
                handoverPriority(Binding(get: { ticket.priority }, set: { book.log.changePriority($0, id: ticket.id) }))
            } else { LabeledContent("Priority", value: ticket.priority.rawValue) }
        }.listRowBackground(RoomInk.night)
    }

    private func actions(_ ticket: HandoverTicket) -> some View {
        Section("Update") {
            ForEach(ticket.state.actions(), id: \.self) { status in
                Button(status.verb(from: ticket.state)) { draft = ticket.draft(status, now: book.now) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func history(_ ticket: HandoverTicket) -> some View {
        Section("History · \(ticket.entries.count)") {
            ForEach(ticket.entries.reversed()) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    RoomCaption(title: clock.label(entry.time) + " · " + entry.state.rawValue, color: RoomInk.teal)
                    Text(entry.note)
                    if !entry.owner.isEmpty { Text(entry.owner).font(.caption).foregroundStyle(RoomInk.muted) }
                    if let review = entry.review { Text("Review at \(clock.label(review))").font(.caption) }
                }.padding(.vertical, 4)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func deletion() -> some View {
        Section {
            Button("Remove closed issue", role: .destructive) { removing = true }
        } footer: { Text("Removing this report also clears its updates from the timeline.") }
            .listRowBackground(RoomInk.surface)
    }
}

struct HandoverTicketForm: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var draft: HandoverTicket
    @State var entry: HandoverUpdate
    private var fresh: Bool { draft.entries.isEmpty }

    var body: some View {
        HandoverForm(title: fresh ? "Report issue" : entry.state.verb(from: draft.state), save: save) {
            if fresh { identity() }
            else { Section { Text(draft.title).font(.headline) } }
            details()
            if entry.state != .closed { followUp() }
        }
    }

    private func identity() -> some View {
        Section {
            TextField("Issue title", text: $draft.title).accessibilityIdentifier("handover.issueTitle")
            Picker("Category", selection: $draft.category) {
                ForEach(HandoverCategory.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if draft.category == .equipment { assets() }
            handoverTeam($draft.role)
            handoverPriority($draft.priority)
        }
    }

    private func assets() -> some View {
        Picker("Equipment", selection: $draft.asset) {
            Text("No link").tag(nil as UUID?)
            ForEach(book.workshop.assets) { asset in
                Text("\(asset.tag) · \(asset.name)").tag(Optional(asset.id))
            }
        }.onChange(of: draft.asset) {
            if let item = book.workshop.assets.first(where: { $0.id == draft.asset }) { draft.role = item.role }
        }
    }

    private func details() -> some View {
        let start = fresh ? clock.span.lowerBound : draft.timestamp
        return Section {
            HandoverTime(title: "Entry time", clock: clock, time: $entry.time, bounds: start...clock.span.upperBound)
                .onChange(of: entry.time) { adjustReview() }
            TextField("Crew alias (optional)", text: $entry.owner)
            TextField(entry.state == .closed ? "Resolution" : "What happened?", text: $entry.note, axis: .vertical)
                .lineLimit(2...5).accessibilityIdentifier("handover.issueNote")
        } footer: { Text("Use a short note up to 240 characters. Leave out personal guest details.") }
    }

    @ViewBuilder private func followUp() -> some View {
        if entry.time < clock.span.upperBound {
            Section {
                Toggle("Set follow-up", isOn: Binding(get: { entry.review != nil }, set: {
                    entry.review = $0 ? min(entry.time + 2, clock.span.upperBound) : nil
                }))
                if let time = entry.review {
                    HandoverTime(title: "Review", clock: clock, time: Binding(get: { time }, set: { entry.review = $0 }),
                                 bounds: (entry.time + 1)...clock.span.upperBound)
                }
            } footer: { Text("Follow-ups appear on the board when the manual clock reaches this time.") }
        }
    }

    private func adjustReview() {
        if let time = entry.review, time <= entry.time {
            entry.review = entry.time < clock.span.upperBound ? entry.time + 1 : nil
        }
    }

    private func save() throws {
        entry.note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.owner = entry.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        if fresh {
            draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if draft.category != .equipment { draft.asset = nil }
            try book.log.record(draft, initial: entry)
        } else {
            try book.log.append(entry, to: draft.id)
        }
    }
}
