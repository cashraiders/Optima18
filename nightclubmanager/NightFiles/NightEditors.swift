import SwiftUI

struct NightDetails: View {
    @ObservedObject var store: NightStore
    @State var draft: NightFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Night") {
                    TextField("Event title", text: $draft.plan.title)
                    DatePicker("Date", selection: $draft.plan.eventDate, displayedComponents: .date)
                }
                Section {
                    TextField("File notes", text: $draft.notes, axis: .vertical).lineLimit(4...12)
                } footer: { Text("\(draft.notes.count) / 1,200 characters · Keep personal details out of shared notes.") }
            }
            .navigationTitle("File details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!valid()) }
            }
            .opsWarning($store.warning)
        }
    }

    private func valid() -> Bool {
        var check = draft.plan
        check.title = check.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return check.isValidForDesk && draft.notes.count <= 1200 && draft.notes.utf8.count <= 8192
    }

    private func save() {
        if store.updateDetails(title: draft.plan.title, date: draft.plan.eventDate, notes: draft.notes) { dismiss() }
    }
}

enum NightCopyAction: String, Identifiable {
    case importFile = "Import", duplicate = "Duplicate", export = "Export"
    var id: Self { self }

    var explanation: String {
        switch self {
        case .importFile: "Import opens a separate file. Existing nights and the desk stay unchanged."
        case .duplicate: "The copy opens as a new night. Included books retain their original records and balances."
        case .export: "The JSON file includes the saved plan and checked records, including any names and financial details. Review your selection before sharing."
        }
    }
}

struct NightCopyPicker: View {
    let source: NightFile
    let action: NightCopyAction
    let complete: (NightFile) -> Void
    @State private var selected = Set(NightDepartment.allCases)
    @State private var notes = false
    @State private var title = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                setup()
                selection()
            }
            .navigationTitle(action.rawValue + " night").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action.rawValue, action: confirm).disabled(!proposedPlan().isValidForDesk)
                }
            }
        }
    }

    private func setup() -> some View {
        Section {
            Text(source.plan.title).font(.headline)
            Text(nightSchedule(source.plan))
            if action != .export { TextField("Optional new title", text: $title) }
        } footer: { Text(action.explanation) }
    }

    private func selection() -> some View {
        Section("Include records") {
            ForEach(NightDepartment.allCases) { section in
                if section.hasRecords(in: source) {
                    Toggle(isOn: includes(section)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.rawValue)
                            Text(section.summary(in: source)).font(.caption).foregroundStyle(RoomInk.muted)
                        }
                    }
                } else { LabeledContent(section.rawValue, value: "Empty") }
            }
            if !source.notes.isEmpty { Toggle("Include file notes", isOn: $notes) }
            Button("Plan only") { selected = []; notes = false }
            Button("Include everything") { selected = Set(NightDepartment.allCases); notes = true }
        }
    }

    private func includes(_ section: NightDepartment) -> Binding<Bool> {
        Binding(get: { selected.contains(section) }, set: { include in
            if include { selected.insert(section) } else { selected.remove(section) }
        })
    }

    private func proposedPlan() -> RoomtonePlan {
        var plan = source.plan
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { plan.title = name }
        return plan
    }

    private func confirm() {
        var copy = source.copy(including: selected, withNotes: notes)
        copy.plan = proposedPlan()
        complete(copy)
    }
}

enum NightPlanAction: String, Identifiable {
    case fromDesk = "Update night file", toDesk = "Apply to desk"
    var id: Self { self }
}

struct NightPlanReview: View {
    @ObservedObject var store: NightStore
    let file: NightFile
    let action: NightPlanAction
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        let changes = proposal()
        NavigationStack {
            List {
                Section("Setup") { comparison(changes.differences()) }
                Section("Forecast") { comparison(changes.effects()) }
                Section {
                    Button(action.rawValue, action: apply).disabled(!compatible())
                } footer: { Text(consequences()) }
            }
            .navigationTitle("Review plan").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .opsWarning($error)
        }
    }

    private func proposal() -> DeskProposal {
        if action == .fromDesk { return DeskProposal(prior: file.plan, next: studio.plan, revision: 0) }
        return DeskProposal(prior: studio.plan, next: file.plan, revision: 0)
    }

    private func comparison(_ fields: [DeskProposal.Difference]) -> some View {
        ForEach(fields) { field in
            VStack(alignment: .leading, spacing: 4) {
                Text(field.id).font(.caption).foregroundStyle(RoomInk.muted)
                Text("\(field.old) → \(field.new)").monospacedDigit()
            }
        }
    }

    private func compatible() -> Bool {
        action == .toDesk || studio.plan.durationHours == file.plan.durationHours
    }

    private func consequences() -> String {
        guard compatible() else { return NightFileIssue.duration.localizedDescription }
        if action == .toDesk { return "Replace the desk setup as one undoable edit. The current live shift stays unchanged." }
        return "Book records stay in place. Times relative to doors follow the new opening hour. Check reservations and balances after changing the setup."
    }

    private func apply() {
        guard file == store.current else { error = NightFileIssue.stale.localizedDescription; return }
        if action == .toDesk {
            studio.editPlan { $0 = file.plan }
            guard studio.plan == file.plan else { error = studio.storageNotice; return }
        } else if !store.refresh(from: studio.plan) {
            error = store.warning
            store.warning = nil
            return
        }
        dismiss()
    }
}
