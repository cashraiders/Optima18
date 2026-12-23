import SwiftUI

struct CrewPool: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @State private var skill: CrewRole?
    @State private var hour: Int?
    @State private var search = ""
    @State private var editing: CrewMember?
    @State private var removing: CrewMember?

    var body: some View {
        let list = sheet.filtered(search: search, skill: skill, onlyFreeAt: hour)
        List {
            filters()
            if list.isEmpty {
                ContentUnavailableView("No crew here", systemImage: "person.2",
                                       description: Text("Add a call sign or try different filters."))
            }
            ForEach(list) { member in
                person(member)
            }
        }
        .crewPage("Crew pool")
        .searchable(text: $search, prompt: "Find a call sign")
        .toolbar {
            Button("Add crew", systemImage: "plus") { editing = CrewMember(primary: skill ?? .door) }
                .disabled(sheet.members.count >= CrewSheet.poolLimit)
                .accessibilityIdentifier("crew.add")
        }
        .sheet(item: $editing) { member in
            NavigationStack { CrewProfile(sheet: $sheet, plan: plan, member: member) }
        }
        .confirmationDialog("Remove from crew?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { member in
            Button("Remove \(member.name)", role: .destructive) { sheet.remove(member.id) }
        } message: { member in
            Text("All assignments for \(member.name) will be removed, including pins. Saved versions stay intact.")
        }
    }

    private func filters() -> some View {
        Section {
            Picker("Skill", selection: $skill) {
                Text("Any post").tag(nil as CrewRole?)
                ForEach(CrewRole.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Picker("Available and off duty", selection: $hour) {
                Text("Any status").tag(nil as Int?)
                ForEach(0..<plan.durationHours, id: \.self) {
                    Text(RoomClock.label(plan.openingHour + $0)).tag(Optional($0))
                }
            }
        } footer: {
            Text("Use fictional call signs. Edit a person to set their rates, skills and hours. Swipe for copy and removal.")
        }
    }

    private func person(_ member: CrewMember) -> some View {
        let hours = sheet.shifts(for: member.id, duration: plan.durationHours).count
        return Button { editing = member } label: {
            VStack(alignment: .leading, spacing: RoomSpace.s5) {
                Label(member.name, systemImage: member.primary.symbol).font(.headline)
                let roles = CrewRole.allCases.filter { member.roles.contains($0) }.map(\.rawValue)
                Text(roles.joined(separator: " + ") + " · \(hours)h assigned").foregroundStyle(RoomInk.ink)
                Text(member.availabilitySummary(duration: plan.durationHours)).font(.footnote).foregroundStyle(RoomInk.muted)
            }
        }
        .swipeActions {
            Button("Remove", role: .destructive) { removing = member }
            if sheet.members.count < CrewSheet.poolLimit {
                Button("Copy") { clone(member) }.tint(RoomInk.stone)
            }
        }
    }

    private func clone(_ source: CrewMember) {
        var next = source
        next.id = UUID()
        next.name = ""
        editing = next
    }
}

private struct CrewProfile: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    let original: CrewMember
    let isNew: Bool
    @State private var person: CrewMember
    @State private var fault: String?
    @Environment(\.dismiss) private var dismiss

    init(sheet: Binding<CrewSheet>, plan: RoomtonePlan, member: CrewMember) {
        self._sheet = sheet
        self.plan = plan
        self.original = member
        self.isNew = !sheet.wrappedValue.members.contains { $0.id == member.id }
        self._person = State(initialValue: member)
    }

    var body: some View {
        Form {
            Section {
                TextField("Call sign", text: $person.name).textInputAutocapitalization(.words)
                    .accessibilityIdentifier("crew.name")
                Stepper("Premium +$\(person.premium)/h", value: $person.premium, in: 0...40)
                Stepper("Work up to \(person.limit)h", value: $person.limit, in: 1...10)
            } footer: {
                Text("Use a fictional name. All rates are game values.")
            }
            skills()
            availability()
        }
        .crewPage(isNew ? "Add to crew" : "Crew profile")
        .alert("Cannot save profile", isPresented: Binding(
            get: { fault != nil }, set: { if !$0 { fault = nil } }
        )) { Button("OK") { fault = nil } } message: { Text(fault ?? "") }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { commit() }.disabled(person == original || person.name.isEmpty)
                    .accessibilityIdentifier("crew.profile.save")
            }
        }
    }

    private func skills() -> some View {
        Section {
            Picker("Preferred post", selection: Binding(get: { person.primary }, set: { person.promote($0) })) {
                ForEach(CrewRole.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            ForEach(CrewRole.allCases, id: \.self) { role in
                Toggle("\(role.rawValue) · $\(role.basePay + person.premium)/h",
                       isOn: Binding(get: { person.roles.contains(role) }, set: { editSkill(role, enabled: $0) }))
                .disabled(role == person.primary)
            }
        } header: { Text("Qualified posts") }
    }

    private func editSkill(_ role: CrewRole, enabled: Bool) {
        guard person.primary != role else { return }
        if enabled { person.extra.insert(role) }
        else { person.extra.remove(role) }
    }

    private func availability() -> some View {
        Section {
            Menu("Set availability") {
                Button("All ten hours") { person.available = Set(0..<10) }
                Button("Opening half") { person.available = Set(0..<((plan.durationHours + 1) / 2)) }
                Button("Closing half") { person.available = Set((plan.durationHours / 2)..<plan.durationHours) }
                Button("Off duty") { person.available.removeAll() }
            }
            ForEach(0..<10, id: \.self) { offset in
                Toggle(availabilityLabel(offset), isOn: Binding(get: { person.available.contains(offset) },
                                                                set: { change(offset, active: $0) }))
            }
        } header: { Text("Available hours") } footer: {
            Text("Later hours apply if you extend the night. To change a booked hour, first release the post on the hourly board.")
        }
    }

    private func availabilityLabel(_ hour: Int) -> String {
        var text = "\(RoomClock.label(plan.openingHour + hour)) · Hour \(hour + 1)"
        if hour >= plan.durationHours { text += " · Later" }
        if let duty = sheet.duties.first(where: { $0.member == person.id && $0.hour == hour }) {
            text += " · \(duty.role.rawValue)"
        }
        return text
    }

    private func change(_ hour: Int, active: Bool) {
        if active { person.available.insert(hour) }
        else { person.available.remove(hour) }
    }

    private func commit() {
        var updated = sheet
        var record = person
        record.name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !isNew && !sheet.members.contains(original) { throw CrewIssue("The crew pool changed. Reopen this profile.") }
            try updated.save(record)
            sheet = updated
            dismiss()
        } catch { fault = error.localizedDescription }
    }
}
