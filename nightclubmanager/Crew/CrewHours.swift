import SwiftUI

struct CrewHours: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @State private var offset: Int
    @State private var selected: CrewMember?
    @State private var requested: CrewRole?
    @State private var copyTarget: Int?
    @State private var issue: String?

    init(sheet: Binding<CrewSheet>, plan: RoomtonePlan, startingAt hour: Int = 0) {
        self._sheet = sheet
        self.plan = plan
        self._offset = State(initialValue: hour)
    }

    var body: some View {
        let hour = min(offset, plan.durationHours - 1)
        let report = CrewOutlook(sheet, plan: plan)
        let allocator = CrewBuilder(sheet, plan: plan)
        List {
            timeline(report, hour: hour)
            rosterTools(hour: hour, demand: report.demand)
            forStations(report, hour: hour, allocator: allocator)
            handover(report, hour: hour)
        }
        .crewPage("Hourly board")
        .sheet(item: $selected) { member in
            NavigationStack {
                CrewAssignment(sheet: $sheet, plan: plan, member: member, hour: hour, suggestion: requested)
            }
        }
        .confirmationDialog("Copy staff to another hour?", isPresented: Binding(
            get: { copyTarget != nil }, set: { if !$0 { copyTarget = nil } }
        ), presenting: copyTarget) { target in
            Button("Copy to \(report.demand.clock(target))") { copy(hour, to: target) }
        } message: { _ in
            Text("This replaces movable posts in the target hour. Pinned posts there are kept.")
        }
        .alert("Cannot copy hour", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) { Button("OK") { issue = nil } } message: { Text(issue ?? "") }
    }

    private func timeline(_ report: CrewOutlook, hour: Int) -> some View {
        Section {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RoomSpace.s8) {
                        ForEach(0..<plan.durationHours, id: \.self) { position in
                            clockButton(position, selected: position == hour, report: report).id(position)
                        }
                    }
                }
                .onAppear { reader.scrollTo(hour, anchor: .center) }
                .onChange(of: hour) { _, value in reader.scrollTo(value, anchor: .center) }
            }
            Text("Budget left $\(report.budgetLeft) · \(report.gaps)h open across the shift")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(report.budgetLeft < 0 ? RoomInk.destructive : RoomInk.teal)
        }
    }

    private func clockButton(_ index: Int, selected: Bool, report: CrewOutlook) -> some View {
        let short = report.stations.filter { $0.hour == index }.reduce(0) { $0 + $1.short }
        return Button { offset = index } label: {
            VStack(spacing: RoomSpace.s5) {
                Text(report.demand.clock(index)).font(.headline.monospacedDigit())
                Text(short == 0 ? "Covered" : "\(short) open").font(.footnote)
            }
            .padding(RoomSpace.s10)
            .foregroundStyle(selected ? RoomInk.onAccent : RoomInk.ink)
            .background(selected ? RoomInk.orange : RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("crew.hour." + String(index))
    }

    private func rosterTools(hour: Int, demand: CrewDemand) -> some View {
        Section {
            Menu("Edit a person") {
                ForEach(sheet.members) { member in
                    Button(member.name) { edit(member, suggested: nil) }
                }
            }
            Menu("Copy this hour") {
                ForEach(demand.targets.indices, id: \.self) { hourIndex in
                    if hour != hourIndex {
                        Button(demand.clock(hourIndex)) { copyTarget = hourIndex }
                    }
                }
            }
            .disabled(!sheet.duties.contains { $0.hour == hour })
        } footer: {
            Text("Tap an assignment to change, swap or release it. Pins protect posts during automatic scheduling.")
        }
    }

    private func forStations(_ report: CrewOutlook, hour: Int, allocator: CrewBuilder) -> some View {
        ForEach(report.stations.filter { $0.hour == hour }) { station in
            Section {
                Text(station.explain()).font(.footnote).foregroundStyle(RoomInk.muted)
                ForEach(sheet.team(at: hour, role: station.role)) { person in
                    call(person, hour: hour)
                }
                if station.short > 0 { recruit(station, allocator: allocator) }
            } header: {
                Label("\(station.role.rawValue) · \(station.filled) of \(station.needed)", systemImage: station.role.symbol)
                    .foregroundStyle(station.short > 0 ? RoomInk.darkOrange : RoomInk.teal)
            }
        }
        .buttonStyle(.borderless)
    }

    private func call(_ person: CrewMember, hour: Int) -> some View {
        let pinned = sheet.duties.contains { $0.member == person.id && $0.hour == hour && $0.pinned }
        return HStack {
            Button { edit(person, suggested: nil) } label: {
                Text(person.name).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            Button { sheet.togglePin(person.id, hour: hour) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 44, height: 44)
            }.accessibilityLabel((pinned ? "Unpin " : "Pin ") + person.name)
        }
    }

    @ViewBuilder private func recruit(_ station: CrewStation, allocator: CrewBuilder) -> some View {
        let ranked = allocator.shortlist(station.role, at: station.hour)
        if ranked.isEmpty {
            Text("No free cover").foregroundStyle(RoomInk.destructive)
            Text(allocator.blockers(station.role, at: station.hour).joined(separator: " · "))
                .font(.footnote).foregroundStyle(RoomInk.muted)
        } else {
            Menu("Choose cover (\(ranked.count))") {
                ForEach(ranked, id: \.member) { offer in
                    if let person = sheet.members.first(where: { $0.id == offer.member }) {
                        Button("\(person.name) · +$\(offer.cost)") { edit(person, suggested: station.role) }
                    }
                }
            }.accessibilityIdentifier("crew.cover." + station.role.rawValue)
        }
    }

    @ViewBuilder private func handover(_ report: CrewOutlook, hour: Int) -> some View {
        let changes = report.turnover(at: hour)
        if !changes.isEmpty {
            Section("Handover at " + report.demand.clock(hour)) {
                ForEach(changes, id: \.self) { Text($0) }
            }
        }
    }

    private func edit(_ person: CrewMember, suggested: CrewRole?) {
        requested = suggested
        selected = person
    }

    private func copy(_ source: Int, to destination: Int) {
        var proposal = sheet
        do {
            try proposal.copyHour(source, to: destination)
            sheet = proposal
            offset = destination
        } catch { issue = error.localizedDescription }
    }
}

private struct CrewAssignment: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    let member: CrewMember
    let hour: Int
    @State private var end: Int
    @State private var post: CrewRole?
    @State private var pinned: Bool
    @State private var other: UUID?
    @Environment(\.dismiss) private var dismiss

    init(sheet: Binding<CrewSheet>, plan: RoomtonePlan, member: CrewMember, hour: Int, suggestion: CrewRole?) {
        self._sheet = sheet
        self.plan = plan
        self.member = member
        self.hour = hour
        let prior = sheet.wrappedValue.duties.first { $0.member == member.id && $0.hour == hour }
        self._post = State(initialValue: suggestion ?? prior?.role ?? member.primary)
        self._pinned = State(initialValue: prior?.pinned ?? true)
        self._end = State(initialValue: hour)
    }

    var body: some View {
        let report = CrewOutlook(sheet, plan: plan)
        let original = sheet.duties.first { $0.member == member.id && $0.hour == hour }
        Form {
            if let original, !original.pinned { exchange() }
            if other == nil { job(report.demand) }
            switch preview() {
            case .success(let revised): changes(revised, from: report)
            case .failure(let issue):
                Text(issue.localizedDescription).foregroundStyle(RoomInk.destructive)
            }
        }
        .crewPage(member.name)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
    }

    private func exchange() -> some View {
        Section {
            Picker("Swap with", selection: $other) {
                Text("No swap").tag(nil as UUID?)
                ForEach(sheet.members.filter { $0.id != member.id }) { candidate in
                    let post = sheet.duties.first { $0.member == candidate.id && $0.hour == hour }
                    Text("\(candidate.name) · \(post?.role.rawValue ?? "Off duty")").tag(Optional(candidate.id))
                }
            }
        } footer: {
            Text("Exchange posts for one hour or hand off to someone off duty.")
        }
    }

    private func job(_ demand: CrewDemand) -> some View {
        Section {
            Picker("Post", selection: $post) {
                Text("Off duty").tag(nil as CrewRole?)
                ForEach(CrewRole.allCases.filter { member.roles.contains($0) }, id: \.self) {
                    Text($0.rawValue).tag(Optional($0))
                }
            }
            Stepper("\(demand.clock(hour)) – \(demand.clock(end + 1))", value: $end, in: hour...max(hour, plan.durationHours - 1))
            if post != nil { Toggle("Pin assignment", isOn: $pinned) }
        } footer: {
            Text("A manual edit replaces all selected hours, including pins. Spending limits only apply to automatic cover.")
        }
    }

    private func preview() -> Result<CrewSheet, Error> {
        Result {
            var next = sheet
            if let other {
                try next.swap(member.id, with: other, hour: hour)
            } else {
                try next.assign(member.id, hours: hour..<(end + 1), to: post, pinned: pinned)
            }
            return next
        }
    }

    @ViewBuilder private func changes(_ revised: CrewSheet, from original: CrewOutlook) -> some View {
        let after = CrewOutlook(revised, plan: plan)
        CrewComparison(before: original, after: after)
        if after.budgetLeft < 0 { Text("Over budget by $\(-after.budgetLeft)").foregroundStyle(RoomInk.destructive) }
        Button("Save assignment") {
            sheet = revised
            dismiss()
        }
        .disabled(Set(revised.duties) == Set(sheet.duties))
        .accessibilityIdentifier("crew.assign")
    }
}
