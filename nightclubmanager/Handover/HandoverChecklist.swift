import SwiftUI

struct HandoverChecks: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var filter = HandoverFilter()
    @State private var draft: HandoverTask?
    @State private var message: String?

    var body: some View {
        let items = book.checks.matches(filter, plan: clock.plan, now: book.now)
        List {
            tools()
            filters()
            results(items)
        }.handoverPage("Checklist")
            .handoverWarning($message)
            .sheet(item: $draft) { item in HandoverCheckForm(clock: clock, book: $book, draft: item) }
    }

    private func tools() -> some View {
        Section {
            Button(action: create) { Label("New check", systemImage: "plus.circle") }.accessibilityIdentifier("handover.newCheck")
            NavigationLink { HandoverStarter(clock: clock, book: $book) } label: {
                Label("Add from forecast", systemImage: "wand.and.stars")
            }
            NavigationLink { HandoverCoverage(clock: clock, book: $book) } label: {
                Label("Review post coverage", systemImage: "person.2")
            }
            if book.checks.tasks.contains(where: { $0.completed == nil }) {
                NavigationLink { HandoverBatchPicker(clock: clock, book: $book) } label: {
                    Label("Edit multiple checks", systemImage: "checklist.checked")
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func create() {
        let start = min(book.now, clock.span.upperBound - 1)
        draft = HandoverTask(role: filter.role ?? .door, start: start)
        filter = .init()
    }

    private func filters() -> some View {
        Section {
            TextField("Search checks and notes", text: $filter.text)
            Picker("Status", selection: $filter.status) {
                ForEach(HandoverFilter.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            DisclosureGroup("More filters") {
                handoverRoleFilter($filter.role)
                Picker("Phase", selection: $filter.phase) {
                    Text("All phases").tag(nil as HandoverPhase?)
                    ForEach(HandoverPhase.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
            }
            if filter != HandoverFilter() { Button("Clear filters") { filter = HandoverFilter() } }
        }.listRowBackground(RoomInk.surface)
    }

    private func results(_ items: [HandoverTask]) -> some View {
        Section("Checks · \(items.count) · \(clock.label(book.now))") {
            if items.isEmpty {
                ContentUnavailableView("No checks here", systemImage: "checklist", description: Text("Add a check or change the filters."))
            }
            ForEach(items) { item in
                NavigationLink { HandoverCheckDetail(clock: clock, book: $book, id: item.id) } label: {
                    checkRow(item)
                }
                .swipeActions(edge: .leading) {
                    Button(item.completed == nil ? "Done" : "Reopen") { toggle(item) }.tint(RoomInk.mist)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func checkRow(_ item: HandoverTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RoomCaption(title: clock.label(item.start) + " · " + item.status(at: book.now),
                        color: item.completed != nil ? RoomInk.teal : RoomInk.darkOrange)
            Text(item.title).font(.headline).strikethrough(item.completed != nil)
            Text("\(item.owner) · \(item.priority.rawValue)").font(.subheadline).foregroundStyle(RoomInk.muted)
            if let prior = book.checks.blocking(item) {
                Label("After \(prior.title)", systemImage: "lock").font(.caption)
            }
            if let issue = book.checks.warning(item, plan: clock.plan) {
                Text(issue).font(.caption).foregroundStyle(RoomInk.darkOrange)
            }
        }.padding(.vertical, 4)
    }

    private func toggle(_ item: HandoverTask) {
        do { try book.checks.toggle(item.id, at: book.now) } catch { message = error.localizedDescription }
    }
}

struct HandoverCheckDetail: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HandoverTask?
    @State private var repeating: HandoverTask?
    @State private var removing = false
    @State private var message: String?

    var body: some View {
        List {
            if let task = book.checks.task(id) {
                status(task)
                prerequisites(task)
                if task.completed == nil { coverage(task) }
                actions(task)
            }
        }
        .handoverPage("Check details")
        .handoverWarning($message)
        .sheet(item: $draft) { item in HandoverCheckForm(clock: clock, book: $book, draft: item) }
        .sheet(item: $repeating) { item in HandoverRepeat(clock: clock, book: $book, item: item, end: clock.span.upperBound) }
        .confirmationDialog("Remove check?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove check", role: .destructive, action: remove)
        }
    }

    private func status(_ item: HandoverTask) -> some View {
        Section {
            Text(item.title).font(.title2.bold())
            LabeledContent("Time", value: "\(clock.label(item.start)) – \(clock.label(item.end))")
            LabeledContent("Post", value: item.owner)
            LabeledContent("Priority", value: item.priority.rawValue)
            if !item.note.isEmpty { Text(item.note).foregroundStyle(RoomInk.muted) }
            if let time = item.completed {
                Label("\(item.status(at: book.now)) · \(clock.label(time))", systemImage: "checkmark.circle").foregroundStyle(RoomInk.teal)
            }
            Button(item.completed == nil ? "Complete at \(clock.label(book.now))" : "Reopen check", action: toggle)
                .accessibilityIdentifier("handover.complete")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func prerequisites(_ item: HandoverTask) -> some View {
        let later = book.checks.dependents(of: id)
        if let prior = item.after.flatMap(book.checks.task) {
            Section("Prerequisite") {
                NavigationLink { HandoverCheckDetail(clock: clock, book: $book, id: prior.id) } label: {
                    Label(prior.title, systemImage: prior.completed == nil ? "lock" : "checkmark.circle")
                }
            }.listRowBackground(RoomInk.surface)
        }
        if !later.isEmpty {
            Section("Unblocks") {
                ForEach(later) { Text($0.title) }
            }.listRowBackground(RoomInk.surface)
        }
    }

    @ViewBuilder private func coverage(_ item: HandoverTask) -> some View {
        if let issue = book.checks.warning(item, plan: clock.plan) {
            Section("Cover") {
                Text(issue).foregroundStyle(RoomInk.darkOrange)
                if let post = book.checks.candidates(item, plan: clock.plan).first {
                    Button("Assign \(post.id)") {
                        var revised = item
                        revised.post = post.number
                        save(revised)
                    }
                } else if let next = book.checks.nextOpening(for: item, plan: clock.plan) {
                    Button("Move to \(clock.label(next.start)) · \(next.owner)") { save(next) }
                } else {
                    Text("No free post at this time. Edit the start time or choose another team.").font(.footnote)
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func actions(_ item: HandoverTask) -> some View {
        Section {
            Button("Edit check") { draft = item }
            Button("Duplicate check") { draft = item.copy(for: min(item.end, clock.span.upperBound - item.length)) }
            Button("Repeat check") { repeating = item }.disabled(item.end + item.length > clock.span.upperBound)
            Button("Remove check", role: .destructive) { removing = true }
        }.listRowBackground(RoomInk.surface)
    }

    private func toggle() {
        do { try book.checks.toggle(id, at: book.now) } catch { message = error.localizedDescription }
    }

    private func save(_ item: HandoverTask) {
        do { try book.checks.save(item) } catch { message = error.localizedDescription }
    }

    private func remove() {
        do { try book.checks.remove(id); dismiss() } catch { message = error.localizedDescription }
    }
}

private struct HandoverCheckForm: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var draft: HandoverTask

    var body: some View {
        HandoverForm(title: book.checks.task(draft.id) == nil ? "New check" : "Edit check", save: save) {
            Section {
                TextField("Check name", text: $draft.title).accessibilityIdentifier("handover.checkName")
                TextField("Note", text: $draft.note, axis: .vertical)
                handoverPriority($draft.priority)
            }
            timing()
            team()
            dependency()
        }
    }

    private func timing() -> some View {
        Section("Schedule") {
            HandoverTime(title: "Start", clock: clock, time: $draft.start, bounds: clock.span.lowerBound...(clock.span.upperBound - 1))
            Stepper("Duration · \(draft.length * 15) min", value: $draft.length, in: 1...8)
            LabeledContent("Ends", value: clock.label(draft.end))
            if draft.end > clock.span.upperBound {
                Text("Choose an earlier time or shorten this check.").foregroundStyle(RoomInk.destructive)
            }
        }
    }

    private func team() -> some View {
        let available = book.checks.candidates(draft, plan: clock.plan)
        return Section {
            handoverTeam($draft.role).onChange(of: draft.role) { draft.post = nil }
            Picker("Post", selection: $draft.post) {
                Text("Unassigned").tag(nil as Int?)
                ForEach(HandoverPost.roster(clock.plan, role: draft.role)) { post in
                    Text(post.id + (available.contains(post) ? "" : " · busy")).tag(Optional(post.number))
                }
            }
            if let first = available.first, draft.post != first.number {
                Button("Use lightest post · \(first.id)") { draft.post = first.number }
            }
            if let conflict = book.checks.conflicting(with: draft).first {
                Label("Overlaps \(conflict.title)", systemImage: "exclamationmark.triangle").foregroundStyle(RoomInk.darkOrange)
            }
        } footer: { Text("Numbers refer to the crew counts in this file. Overlapping assignments are flagged for review.") }
    }

    private func dependency() -> some View {
        Section {
            Picker("Prerequisite", selection: $draft.after) {
                Text("None").tag(nil as UUID?)
                ForEach(book.checks.prerequisites(for: draft)) { Text($0.title).tag(Optional($0.id)) }
            }
            .onChange(of: draft.start) {
                if let id = draft.after, let prior = book.checks.task(id), prior.end > draft.start { draft.after = nil }
            }
        } footer: { Text("Only checks ending before this one starts are available. Moving it earlier can clear the prerequisite.") }
    }

    private func save() throws {
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft.end <= clock.span.upperBound else { throw HandoverFault("Keep checks inside the shift window.") }
        try book.checks.save(draft)
    }
}

private struct HandoverRepeat: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let item: HandoverTask
    @State var end: Int
    @State private var step = 4

    var body: some View {
        HandoverForm(title: "Repeat check", save: save) {
            Section {
                Text(item.title).font(.headline)
                Stepper("Every \(step * 15) min", value: $step, in: item.length...40)
                HandoverTime(title: "Until", clock: clock, time: $end, bounds: item.end...clock.span.upperBound)
            } footer: { Text("New copies keep the original prerequisite and start unassigned.") }
            preview()
        }.onAppear { step = max(step, item.length) }
    }

    private func preview() -> some View {
        let slots = Array(stride(from: item.start + step, through: end - item.length, by: step))
        return Section("New checks · \(slots.count)") {
            ForEach(slots, id: \.self) { Text(clock.label($0)) }
        }
    }

    private func save() throws {
        try book.checks.repeatCheck(item, step: step, through: end)
    }
}
