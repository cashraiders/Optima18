import SwiftUI

/// A batch edit is an all-or-nothing preview. Editing a chain of checks together
/// can preserve timing constraints that would fail on an intermediate write.
nonisolated struct HandoverBatch {
    enum Action: String, CaseIterable {
        case move = "Reschedule", team = "Change team", priority = "Set priority"
        case release = "Release posts", finish = "Complete", remove = "Remove"
    }

    var ids = Set<UUID>()
    var action = Action.move
    var offset = 1
    var team = CrewRole.floor
    var priority = HandoverPriority.standard
    var unassign = true

    mutating func toggle(_ id: UUID) {
        if ids.contains(id) { ids.remove(id) }
        else { ids.insert(id) }
    }

    mutating func select(_ tasks: [HandoverTask]) {
        ids.formUnion(tasks.lazy.filter { $0.completed == nil }.map(\.id))
    }

    mutating func includeLater(in board: HandoverBoard) {
        for task in board.tasks.sorted(by: HandoverTask.scheduled) where task.completed == nil {
            if let prior = task.after, ids.contains(prior) { ids.insert(task.id) }
        }
    }

    func items(in board: HandoverBoard) -> [HandoverTask] {
        board.tasks.filter { ids.contains($0.id) }.sorted(by: HandoverTask.scheduled)
    }

    func allowedOffsets(_ board: HandoverBoard, clock: HandoverClock) -> ClosedRange<Int> {
        let selection = items(in: board)
        guard let begin = selection.first?.start, let end = selection.map(\.end).max() else { return 0...0 }
        return (clock.span.lowerBound - begin)...(clock.span.upperBound - end)
    }

    func preview(_ book: HandoverBook, clock: HandoverClock) throws -> HandoverBoard {
        var board = book.checks
        let selection = items(in: board)
        guard !selection.isEmpty, selection.count == ids.count, selection.allSatisfy({ $0.completed == nil }) else {
            throw HandoverFault("Select pending checks from the current board.")
        }
        if action == .move && !allowedOffsets(board, clock: clock).contains(offset) {
            throw HandoverFault("The time change would move some checks outside the night.")
        }
        if action == .remove {
            board.tasks.removeAll { ids.contains($0.id) }
        } else {
            for index in board.tasks.indices where ids.contains(board.tasks[index].id) {
                update(&board.tasks[index], time: book.now)
            }
        }
        try board.validate()
        return board
    }

    private func update(_ task: inout HandoverTask, time: Int) {
        switch action {
        case .move:
            task.start += offset
            if unassign { task.post = nil }
        case .team:
            if task.role != team { task.post = nil }
            task.role = team
        case .release: task.post = nil
        case .priority: task.priority = priority
        case .finish: task.completed = time
        case .remove: break
        }
    }

    func detail(_ original: HandoverTask, revised: HandoverTask?, clock: HandoverClock) -> String {
        guard let revised else { return "Remove · " + clock.label(original.start) }
        switch action {
        case .move: return "\(clock.label(original.start)) → \(clock.label(revised.start)) · \(revised.owner)"
        case .team, .release: return original.owner + " → " + revised.owner
        case .priority: return original.priority.rawValue + " → " + revised.priority.rawValue
        case .finish: return "Completed at " + clock.label(revised.completed ?? original.end)
        case .remove: return original.title
        }
    }
}

struct HandoverBatchPicker: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var edit = HandoverBatch()
    @State private var filter = HandoverFilter(status: .open)
    @State private var reviewing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let tasks = book.checks.matches(filter, plan: clock.plan, now: book.now)
        List {
            filters()
            selection(tasks)
            taskRows(tasks)
        }.handoverPage("Edit multiple checks")
            .sheet(isPresented: $reviewing) {
                HandoverBatchPreview(clock: clock, book: $book, edit: edit) {
                    reviewing = false
                    dismiss()
                }
            }
    }

    private func filters() -> some View {
        Section {
            TextField("Find pending checks", text: $filter.text)
            handoverRoleFilter($filter.role)
            Picker("Phase", selection: $filter.phase) {
                Text("All phases").tag(nil as HandoverPhase?)
                ForEach(HandoverPhase.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func selection(_ tasks: [HandoverTask]) -> some View {
        Section {
            Button("Select all visible") { edit.select(tasks) }.disabled(tasks.isEmpty)
            Button("Include dependent checks") { edit.includeLater(in: book.checks) }.disabled(edit.ids.isEmpty)
            Button("Clear selection") { edit.ids.removeAll() }.disabled(edit.ids.isEmpty)
            Button("Review \(edit.ids.count) selected") { reviewing = true }.disabled(edit.ids.isEmpty)
        } footer: {
            Text("Changing filters keeps earlier selections. Dependent checks include later work across teams.")
        }.listRowBackground(RoomInk.surface)
    }

    private func taskRows(_ tasks: [HandoverTask]) -> some View {
        Section("Pending · \(tasks.count)") {
            ForEach(tasks) { task in
                let selected = edit.ids.contains(task.id)
                Button { edit.toggle(task.id) } label: {
                    handoverLabel(task.title, clock.label(task.start) + " · " + task.owner, symbol: selected ? "checkmark.circle.fill" : "circle")
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.listRowBackground(RoomInk.surface)
    }
}

private struct HandoverBatchPreview: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var edit: HandoverBatch
    let finish: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                settings()
                preview()
            }.handoverPage("Review checks")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .handoverWarning($message)
                .confirmationDialog("Remove all selected checks?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove checks", role: .destructive, action: apply)
                }
        }
    }

    private func settings() -> some View {
        Section("Edit · \(edit.ids.count) checks") {
            Picker("Action", selection: $edit.action) {
                ForEach(HandoverBatch.Action.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            switch edit.action {
            case .move: offsetControls()
            case .priority: handoverPriority($edit.priority)
            case .team:
                handoverTeam($edit.team)
                Text("Changing teams clears the old post assignment.").font(.footnote)
            case .finish: LabeledContent("Complete at", value: clock.label(book.now))
            case .release: Text("These posts return to the pool. Times stay unchanged.").font(.footnote)
            case .remove: Text("Include dependent checks or edit their prerequisites first.").font(.footnote)
            }
        }
    }

    @ViewBuilder private func offsetControls() -> some View {
        let bounds = edit.allowedOffsets(book.checks, clock: clock)
        Stepper("Move by \(edit.offset * 15) min", value: $edit.offset, in: bounds)
            .onAppear { edit.offset = min(bounds.upperBound, max(bounds.lowerBound, edit.offset)) }
        Toggle("Release posts", isOn: $edit.unassign)
    }

    @ViewBuilder private func preview() -> some View {
        let result = Result { try edit.preview(book, clock: clock) }
        switch result {
        case .success(let board):
            Section {
                if edit.action == .remove {
                    Button("Remove selected", role: .destructive) { removing = true }
                } else {
                    Button("Apply changes", action: apply).disabled(board == book.checks)
                }
            }
            changes(board)
        case .failure(let issue):
            Text(issue.localizedDescription).foregroundStyle(RoomInk.destructive)
        }
    }

    private func changes(_ board: HandoverBoard) -> some View {
        Section("Preview") {
            ForEach(edit.items(in: book.checks)) { task in
                let revised = board.task(task.id)
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.headline)
                    Text(edit.detail(task, revised: revised, clock: clock)).font(.subheadline)
                    if let revised, let issue = board.warning(revised, plan: clock.plan) {
                        Text(issue).font(.caption).foregroundStyle(RoomInk.darkOrange)
                    }
                }
            }
        }
    }

    private func apply() {
        do {
            book.checks = try edit.preview(book, clock: clock)
            finish()
        } catch { message = error.localizedDescription }
    }
}
