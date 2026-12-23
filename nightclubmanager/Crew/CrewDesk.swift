import SwiftUI

extension View {
    func crewPage(_ title: String) -> some View {
        self.navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background { RoomPaper() }
            .foregroundStyle(RoomInk.ink)
            .tint(RoomInk.darkOrange)
    }
}

/// The binding belongs to the operations workspace. Each commit moves a
/// complete value across its save and undo boundary, never individual rows.
struct CrewDesk: View {
    @Binding var book: CrewBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var cleanup: Cleanup?

    private enum Cleanup: String {
        case truncate = "Release later hours", clear = "Clear movable posts"
    }

    var body: some View {
        let outlook = CrewOutlook(book.sheet, plan: plan)
        List {
            overview(outlook)
            if book.sheet.members.isEmpty { starterPool() }
            Section("Schedule") {
                NavigationLink {
                    CrewPool(sheet: $book.sheet, plan: plan)
                } label: {
                    Label("Crew pool (\(book.sheet.members.count))", systemImage: "person.3")
                }.accessibilityIdentifier("crew.pool")
                NavigationLink {
                    CrewRulesView(sheet: $book.sheet, plan: plan)
                } label: {
                    Label("Targets, pay & breaks", systemImage: "slider.horizontal.3")
                }.accessibilityIdentifier("crew.rules")
                if !book.sheet.members.isEmpty { planningLinks(outlook) }
            }
            if !book.sheet.members.isEmpty { analysisLinks(outlook) }
            versions(outlook)
            if !book.sheet.duties.isEmpty { housekeeping(outlook) }
        }
        .crewPage("Crew planner")
        .confirmationDialog(cleanup?.rawValue ?? "Edit rota",
                            isPresented: Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } }),
                            presenting: cleanup) { operation in
            Button(operation.rawValue, role: .destructive) { clean(operation) }
        } message: { operation in
            Text(operation == .truncate
                 ? "All posts after closing will be removed, including pins."
                 : "The active rota will keep only pinned posts. Later hours are untouched.")
        }
    }

    private func overview(_ report: CrewOutlook) -> some View {
        Section {
            VStack(alignment: .leading, spacing: RoomSpace.s12) {
                RoomCaption(title: "\(report.demand.clock(0)) – \(report.demand.clock(plan.durationHours))")
                Text(plan.title).font(.title2.bold())
                Text("\(report.coverage)% covered").font(.roomDisplay(32)).foregroundStyle(RoomInk.teal)
                ProgressView(value: Double(report.coverage), total: 100).tint(RoomInk.teal)
                Text("\(report.gaps)h open · \(report.assigned)h assigned · $\(report.payroll.total) crew cost")
                    .font(.subheadline.monospacedDigit())
                if let peak = report.demand.peak() {
                    Text("Busiest staffing target at \(report.demand.clock(peak.id))").font(.footnote)
                }
            }
            .padding(.vertical, RoomSpace.s8)
        } footer: {
            Text("Times follow opening on the desk. +1 means the next day. Edits here stay local to the rota until you propose crew counts.")
        }
        .listRowBackground(RoomInk.mist)
    }

    private func starterPool() -> some View {
        Section {
            Button { book.sheet.members = CrewMember.house(for: plan) } label: {
                Label("Add house crew", systemImage: "person.2.badge.plus")
            }.accessibilityIdentifier("crew.house")
        } footer: {
            Text("Creates a fictional team from the three desk counts plus two relief workers. You can also add individual call signs in Crew pool.")
        }
    }

    @ViewBuilder private func planningLinks(_ report: CrewOutlook) -> some View {
        NavigationLink {
            CrewDrafts(sheet: $book.sheet, plan: plan)
        } label: {
            Label("Build a rota", systemImage: "calendar.badge.clock")
        }.accessibilityIdentifier("crew.build")
        NavigationLink {
            CrewHours(sheet: $book.sheet, plan: plan)
        } label: {
            Label("Hourly board", systemImage: "clock")
        }.accessibilityIdentifier("crew.board")
        if let largest = report.deficitOrder().first {
            NavigationLink {
                CrewHours(sheet: $book.sheet, plan: plan, startingAt: largest.hour)
            } label: {
                Label("Largest gap · \(largest.role.rawValue) at \(report.demand.clock(largest.hour))", systemImage: "person.crop.circle.badge.exclamationmark")
            }.accessibilityIdentifier("crew.gap")
        }
    }

    private func analysisLinks(_ report: CrewOutlook) -> some View {
        Section("Review") {
            NavigationLink {
                CrewPayroll(sheet: $book.sheet, plan: plan)
            } label: {
                Label("Timecards & payroll", systemImage: "list.bullet.rectangle")
            }.accessibilityIdentifier("crew.pay")
            NavigationLink {
                CrewHandoff(sheet: $book.sheet, plan: plan, propose: propose)
            } label: {
                Label("Propose desk counts", systemImage: "arrow.up.forward.square")
            }.accessibilityIdentifier("crew.propose")
            if report.assigned > 0 {
                NavigationLink {
                    CrewStandby(sheet: $book.sheet, plan: plan)
                } label: {
                    Label("Standby & skills", systemImage: "person.badge.plus")
                }.accessibilityIdentifier("crew.standby")
                ShareLink(item: report.callSheet()) { Label("Share call sheet", systemImage: "square.and.arrow.up") }
            }
        }
    }

    private func versions(_ report: CrewOutlook) -> some View {
        Section {
            NavigationLink {
                CrewVersions(book: $book, plan: plan)
            } label: {
                Label("Saved rotas (\(book.copies.count))", systemImage: "square.stack.3d.up")
            }.accessibilityIdentifier("crew.versions")
        } footer: {
            Text(report.assigned == 0 ? "Capture a team before allocating posts." : "Save the current assignments and compare versions.")
        }
    }

    private func housekeeping(_ report: CrewOutlook) -> some View {
        Section {
            if report.hidden > 0 {
                Button("Release \(report.hidden)h after close", role: .destructive) { cleanup = .truncate }
            }
            if report.sheet.duties.contains(where: { !$0.pinned && $0.hour < plan.durationHours }) {
                Button("Clear movable posts", role: .destructive) { cleanup = .clear }
            }
        } footer: {
            if report.hidden > 0 {
                Text("The shorter night leaves \(report.hidden) duties out of payroll. They still count toward each person's availability and hours limit.")
            }
        }
    }

    private func clean(_ operation: Cleanup) {
        switch operation {
        case .truncate: book.sheet.releaseLaterHours(plan.durationHours)
        case .clear: book.sheet.clearUnpinned(duration: plan.durationHours)
        }
    }
}

private struct CrewRulesView: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @State private var draft: CrewRules
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    init(sheet: Binding<CrewSheet>, plan: RoomtonePlan) {
        self._sheet = sheet
        self.plan = plan
        self._draft = State(initialValue: sheet.wrappedValue.rules)
    }

    var body: some View {
        let demand = CrewDemand(plan: plan, rules: draft)
        Form {
            targets(demand)
            Section("Rotation") {
                Picker("Priority", selection: $draft.priority) {
                    ForEach(CrewPriority.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Stepper("Break after \(draft.maxStreak)h", value: $draft.maxStreak, in: 2...10)
                Text("A break takes one whole hour. Unassign conflicting posts before reducing the work limit.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            }
            compensation()
            if let issue { Text(issue).foregroundStyle(RoomInk.destructive) }
            Button("Apply crew rules") { commit() }.disabled(draft == sheet.rules)
                .accessibilityIdentifier("crew.rules.apply")
        }
        .crewPage("Crew rules")
    }

    private func targets(_ demand: CrewDemand) -> some View {
        Section {
            Picker("Coverage", selection: $draft.basis) {
                ForEach(CrewBasis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if draft.basis == .reserve {
                Stepper("Reserve \(draft.reservePercent)%", value: $draft.reservePercent, in: 0...50, step: 5)
            }
            ForEach(CrewRole.allCases, id: \.self) { role in
                LabeledContent(role.rawValue, value: "\(demand.total(role: role)) staff hours")
            }
        } header: {
            Text("Required cover")
        } footer: {
            Text("Desk counts stay constant. Hourly load uses forecast arrivals, completed serves and peak occupancy. Reserve adds a buffer. Each post needs at least one person.")
        }
    }

    private func compensation() -> some View {
        Section {
            Stepper("Budget $\(draft.budget)", value: $draft.budget, in: 100...40_000, step: 100)
            Toggle("Limit automatic spending", isOn: $draft.capSpending)
            Stepper("Overtime after \(draft.overtimeAfter)h", value: $draft.overtimeAfter, in: 1...10)
            Stepper("Midnight bonus +$\(draft.nightBonus)/h", value: $draft.nightBonus, in: 0...20)
        } header: { Text("Game budget") } footer: {
            Text("Overtime adds half the base rate. Night bonus applies from 00:00 to 06:00. The automatic spending limit never removes manual assignments or pins.")
        }
    }

    private func commit() {
        var proposal = sheet
        proposal.rules = draft
        do {
            try proposal.validate()
            sheet = proposal
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

private struct CrewDrafts: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @Environment(\.dismiss) private var dismiss
    @State private var mode: CrewBuildMode = .refill
    @State private var absent: UUID?
    @State private var swaps = true
    @State private var preview: [CrewOutlook] = []
    @State private var pending: CrewPriority?
    @State private var current: CrewTrial?
    @State private var problem: String?

    var body: some View {
        let trial = CrewTrial(original: sheet, plan: plan, mode: mode, absent: absent, swaps: swaps)
        List {
            options()
            if let current, current == trial, !preview.isEmpty {
                let base = CrewOutlook(sheet, plan: plan)
                ForEach(preview, id: \.sheet.rules.priority) { result in
                    version(result, versus: base)
                }
            } else if let problem {
                Text(problem).foregroundStyle(RoomInk.destructive)
            } else {
                ProgressView("Comparing three rotations…")
            }
        }
        .crewPage("Build a rota")
        .task(id: trial) { await compare(trial) }
        .confirmationDialog("Adopt this rota?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { priority in
            Button("Use \(priority.rawValue.lowercased())") { adopt(priority, trial: trial) }
        } message: { _ in
            Text("This replaces the current rota and sets your preferred priority. A selected absence updates the person's availability.")
        }
    }

    private func options() -> some View {
        Section {
            Picker("Start", selection: $mode) {
                ForEach(CrewBuildMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Allow post exchanges", isOn: $swaps)
            Picker("Simulate absence", selection: $absent) {
                Text("Full team").tag(nil as UUID?)
                ForEach(sheet.members) { Text($0.name).tag(Optional($0.id)) }
            }
        } footer: {
            Text("Ranked by open hours, then cost. Rebuilding keeps pins. An absence releases even pinned posts for that person. Exchanges can move unpinned posts to reduce gaps.")
        }
    }

    private func version(_ report: CrewOutlook, versus base: CrewOutlook) -> some View {
        let priority = report.sheet.rules.priority
        return Section {
            CrewComparison(before: base, after: report)
            if report.budgetLeft < 0 {
                Text("Over budget by $\(-report.budgetLeft)").foregroundStyle(RoomInk.destructive)
            }
            NavigationLink("Inspect timecards") { CrewReadOnly(report: report) }
            Button("Use this rota") { pending = priority }
                .disabled(report.sheet == sheet)
                .accessibilityIdentifier("crew.adopt." + priority.rawValue)
        } header: {
            Text(priority.rawValue + (priority == sheet.rules.priority ? " · preferred" : ""))
        }
    }

    private func compare(_ trial: CrewTrial) async {
        problem = nil
        do {
            try await Task.sleep(for: .milliseconds(130))
            let options = try await trial.ranked()
            try Task.checkCancellation()
            preview = options
            current = trial
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
    }

    private func adopt(_ priority: CrewPriority, trial: CrewTrial) {
        guard current == trial, sheet == trial.original, plan == trial.plan,
              let choice = preview.first(where: { $0.sheet.rules.priority == priority }) else { return }
        sheet = choice.sheet
        dismiss()
    }
}

struct CrewComparison: View {
    let before: CrewOutlook
    let after: CrewOutlook
    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s6) {
            LabeledContent("Open", value: "\(before.gaps)h → \(after.gaps)h")
            LabeledContent("Assigned", value: "\(before.assigned)h → \(after.assigned)h")
            LabeledContent("Payroll", value: "$\(before.payroll.total) → $\(after.payroll.total)")
            Text("\(after.changedPosts(from: before)) changed person-hours")
                .font(.footnote).foregroundStyle(RoomInk.teal)
        }
        .monospacedDigit()
    }
}
