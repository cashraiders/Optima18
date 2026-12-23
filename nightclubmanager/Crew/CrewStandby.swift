import SwiftUI

/// A stress check for losing a single assigned hour. No standby is booked by
/// the check. Relief lists for two calls can name the same person, so they
/// are explicitly alternatives and never counted as simultaneous capacity.
nonisolated struct CrewRelief: Identifiable {
    let owner: CrewMember
    let duty: CrewDuty
    let refund: Int
    var names = [UUID: String]()
    var rates = [CrewOffer]()
    var learners = [CrewOffer]()
    var id: String { "\(owner.id)-\(duty.hour)" }

    mutating func classify(_ member: CrewMember, offer: CrewOffer) {
        names[member.id] = member.name
        if member.roles.contains(duty.role) { rates.append(offer) }
        else { learners.append(offer) }
    }

    func alternatives() -> [String] {
        rates.sorted { $0.cost < $1.cost }.compactMap { choice in
            guard let name = names[choice.member] else { return nil }
            let delta = choice.cost - refund
            let change = delta == 0 ? "Same cost" : delta < 0 ? "Save $\(-delta)" : "Add $\(delta)"
            return "\(name) · \(change)"
        }
    }

    func severity() -> String {
        if rates.isEmpty { return learners.isEmpty ? "No free cover" : "Needs training" }
        if rates.count == 1 { return "One backup" }
        return "\(rates.count) backups"
    }
}

nonisolated struct CrewUpgrade: Identifiable {
    let member: CrewMember
    let role: CrewRole
    let calls: [CrewRelief]
    var id: String { "\(member.id)-\(role.rawValue)" }

    func distinctHours() -> [Int] {
        Set(calls.map(\.duty.hour)).sorted()
    }

    func apply(to source: CrewSheet) throws -> CrewSheet {
        guard source.members.contains(member), !member.roles.contains(role) else {
            throw CrewIssue("This option changed. Review the current standby list.")
        }
        var result = source
        var trained = member
        trained.extra.insert(role)
        try result.save(trained)
        return result
    }
}

nonisolated struct CrewStandbyRequest: Equatable, Sendable {
    let sheet: CrewSheet
    let plan: RoomtonePlan

    @concurrent func assess() async throws -> CrewRisk {
        let scheduler = CrewBuilder(sheet, plan: plan)
        let active = sheet.duties.filter { $0.hour < plan.durationHours }
        let directory = Dictionary(uniqueKeysWithValues: sheet.members.map { ($0.id, $0) })
        var details = [CrewRelief]()
        for duty in active {
            try Task.checkCancellation()
            guard let owner = directory[duty.member] else { continue }
            let credit = scheduler.refund(duty, for: owner)
            var slot = CrewRelief(owner: owner, duty: duty, refund: credit)
            for person in sheet.members {
                if let replacement = scheduler.relief(person, for: duty, credit: credit) {
                    slot.classify(person, offer: replacement)
                }
            }
            details.append(slot)
        }
        return CrewRisk(request: self, demand: scheduler.demand, details: details)
    }
}

nonisolated struct CrewRisk {
    let request: CrewStandbyRequest
    let demand: CrewDemand
    let details: [CrewRelief]

    func sorted(role: CrewRole?, showAll: Bool) -> [CrewRelief] {
        details.filter { slot in
            (role == nil || slot.duty.role == role) && (showAll || slot.rates.isEmpty)
        }.sorted {
            if $0.rates.count != $1.rates.count { return $0.rates.count < $1.rates.count }
            if $0.duty.hour != $1.duty.hour { return $0.duty.hour < $1.duty.hour }
            return $0.owner.name < $1.owner.name
        }
    }

    /// Rank cross-training by the number of originally exposed posts that
    /// could be covered in independent one-hour cases.
    func upgrades(for role: CrewRole?) -> [CrewUpgrade] {
        let open = sorted(role: role, showAll: false)
        var choices = [CrewUpgrade]()
        for target in CrewRole.allCases {
            let opportunities = open.filter { $0.duty.role == target }
            guard !opportunities.isEmpty else { continue }
            for person in request.sheet.members where !person.roles.contains(target) {
                let posts = opportunities.filter { slot in
                    slot.learners.contains { $0.member == person.id }
                }
                if !posts.isEmpty { choices.append(CrewUpgrade(member: person, role: target, calls: posts)) }
            }
        }
        return choices.sorted {
            if $0.calls.count != $1.calls.count { return $0.calls.count > $1.calls.count }
            if $0.member.premium != $1.member.premium { return $0.member.premium < $1.member.premium }
            return $0.member.name < $1.member.name
        }
    }

    func reliance() -> [(String, Int)] {
        let solo = details.filter { $0.rates.count == 1 }.compactMap { slot in
            slot.rates.first.flatMap { slot.names[$0.member] }
        }
        return Dictionary(grouping: solo, by: { $0 }).map { ($0.key, $0.value.count) }.sorted {
            $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1
        }
    }

    func vulnerableHours() -> [Int] {
        let exposed = details.filter { $0.rates.isEmpty }
        let frequency = Dictionary(grouping: exposed, by: \.duty.hour)
        let highest = frequency.values.map(\.count).max()
        return frequency.filter { $0.value.count == highest }.keys.sorted()
    }

    func reserveBrief() -> String {
        var lines = [request.plan.title, "Independent one-hour cover · +1 is next day"]
        let calls = details.sorted { $0.duty.hour < $1.duty.hour }
        for item in calls {
            let shift = "\(demand.clock(item.duty.hour)) \(item.duty.role.rawValue) · \(item.owner.name)"
            let names = item.rates.compactMap { item.names[$0.member] }.sorted()
            lines.append(shift + "\n" + (names.isEmpty ? item.severity() : names.joined(separator: " or ")))
        }
        return lines.joined(separator: "\n\n")
    }
}

struct CrewStandby: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @State private var report: CrewRisk?
    @State private var role: CrewRole?
    @State private var all = false
    @State private var choice: CrewUpgrade?
    @State private var message: String?

    var body: some View {
        let source = CrewStandbyRequest(sheet: sheet, plan: plan)
        List {
            if let report, report.request == source {
                exposure(report)
                filters()
                recommendations(report)
                calls(report)
                ShareLink(item: report.reserveBrief()) {
                    Label("Share full standby list", systemImage: "square.and.arrow.up")
                }
            } else if let message { Text(message).foregroundStyle(RoomInk.destructive) }
            else { ProgressView("Checking relief options…") }
        }
        .crewPage("Standby & skills")
        .task(id: source) { await refresh(source) }
        .confirmationDialog("Add a new skill?", isPresented: Binding(
            get: { choice != nil }, set: { if !$0 { choice = nil } }
        ), presenting: choice) { training in
            Button("Train \(training.member.name) on \(training.role.rawValue.lowercased())") { train(training) }
        } message: { _ in
            Text("Adds this skill to the fictional profile. Assignments and pay stay unchanged until you schedule a new post.")
        }
    }

    private func exposure(_ report: CrewRisk) -> some View {
        let uncovered = report.details.filter { $0.rates.isEmpty }.count
        let peak = report.vulnerableHours()
        return Section {
            Text("\(uncovered) of \(report.details.count) posts lack backup")
                .font(.title2.bold()).foregroundStyle(uncovered == 0 ? RoomInk.teal : RoomInk.darkOrange)
            if !peak.isEmpty {
                Text("Most exposed at " + peak.map { report.demand.clock($0) }.joined(separator: ", "))
            }
            let reliance = report.reliance()
            if !reliance.isEmpty {
                Text("Only option for").font(.headline)
                ForEach(reliance, id: \.0) { entry in
                    LabeledContent(entry.0, value: "\(entry.1) posts")
                }
            }
            if let message { Text(message).foregroundStyle(RoomInk.teal) }
        } header: { Text("Whole night") } footer: {
            Text("Tests one missed hour at a time, including pins. A reserve may cover different cases, never two at once. Your hours, breaks and automatic spending rules apply.")
        }
    }

    private func filters() -> some View {
        Section("Explore") {
            Picker("Post", selection: $role) {
                Text("All").tag(nil as CrewRole?)
                ForEach(CrewRole.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Toggle("Include posts with backup", isOn: $all)
        }
    }

    private func recommendations(_ report: CrewRisk) -> some View {
        let list = report.upgrades(for: role)
        return Section {
            if list.isEmpty {
                Text("No single extra skill would cover another exposed post. Check crew availability and spending limits.")
            }
            ForEach(list) { option in
                Button { choice = option } label: { trainingLabel(option, demand: report.demand) }
            }
        } header: { Text("Cross-training options") }
    }

    private func trainingLabel(_ option: CrewUpgrade, demand: CrewDemand) -> some View {
        let clocks = option.distinctHours().map { demand.clock($0) }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: RoomSpace.s5) {
            Label("\(option.member.name) · \(option.role.rawValue)", systemImage: "plus.circle")
            Text("\(option.calls.count) additional cases at \(clocks)").font(.footnote).foregroundStyle(RoomInk.muted)
        }
    }

    private func calls(_ report: CrewRisk) -> some View {
        let filtered = report.sorted(role: role, showAll: all)
        return Section("Posts") {
            if filtered.isEmpty { Text("No posts match these filters.") }
            ForEach(filtered) { item in
                let alternatives = item.alternatives()
                if alternatives.isEmpty { callLabel(item, demand: report.demand) }
                else {
                    DisclosureGroup {
                        ForEach(alternatives, id: \.self) { Text($0) }
                    } label: { callLabel(item, demand: report.demand) }
                }
            }
        }
    }

    private func callLabel(_ item: CrewRelief, demand: CrewDemand) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s4) {
            Text("\(demand.clock(item.duty.hour)) · \(item.duty.role.rawValue) · \(item.owner.name)")
            Text(item.severity()).font(.footnote)
                .foregroundStyle(item.rates.isEmpty ? RoomInk.darkOrange : RoomInk.teal)
        }
    }

    private func refresh(_ source: CrewStandbyRequest) async {
        do {
            let analysis = try await source.assess()
            try Task.checkCancellation()
            report = analysis
        } catch is CancellationError {} catch { message = error.localizedDescription }
    }

    private func train(_ option: CrewUpgrade) {
        guard let report, report.request.sheet == sheet, report.request.plan == plan else {
            message = "Roster changed. Check the latest options."
            return
        }
        do {
            sheet = try option.apply(to: sheet)
            message = "Added \(option.role.rawValue) to \(option.member.name)."
        } catch { message = error.localizedDescription }
    }
}
