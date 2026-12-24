import SwiftUI

struct TableRunnerView: View {
    let plan: RoomtonePlan
    let book: TableBook
    @State private var strategy: TableRouting = .load
    @State private var count = 1
    @State private var limit = 5
    @State private var fixed: [UUID: Int] = [:]
    @State private var selected = 0

    var body: some View {
        let planner = TableRunnerPlanner(book: book, plan: plan)
        let team = planner.assign(strategy, count: count, overrides: fixed)
        List {
            settings()
            coverage(planner, team)
            assignments(team)
            if let runner = team.first(where: { $0.id == selected }) {
                runnerDetails(runner, team: team)
                peaks(runner)
            }
            handoff(planner, team)
        }
        .tablePage("Service runners")
        .onChange(of: count) { adjustSelection() }
    }

    private func settings() -> some View {
        Section {
            Picker("Routing", selection: $strategy) {
                ForEach(TableRouting.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            Stepper("Runners · \(count) of \(plan.floorCrew)", value: $count, in: 1...plan.floorCrew)
            Stepper("Target · \(limit) tasks / 15 min", value: $limit, in: 1...24)
            if !fixed.isEmpty { Button("Release \(fixed.count) fixed assignments") { fixed.removeAll() } }
        } header: {
            Text("Team preview")
        } footer: {
            Text(strategy.detail() + " Changes only affect this preview. Share a copy before leaving.")
        }.listRowBackground(RoomInk.surface)
    }

    private func adjustSelection() {
        selected = min(selected, count - 1)
        fixed = fixed.filter { $0.value < count }
    }

    private func coverage(_ planner: TableRunnerPlanner, _ team: [TableRunner]) -> some View {
        Section {
            Text(planner.pressure(team, limit: limit)).font(.headline)
                .foregroundStyle(team.contains { $0.peak > limit } ? RoomInk.darkOrange : RoomInk.teal)
            if fixed.isEmpty {
                if let size = planner.recommendedCount(strategy, limit: limit) {
                    recommendation(size)
                } else {
                    Text("No team size in the desk roster meets this target. Try another routing method.")
                        .font(.subheadline)
                }
            }
        } footer: {
            Text("Estimates count one check per four guests in each quarter, one greeting per party and one task per reset quarter. Open orders appear separately.")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func recommendation(_ size: Int) -> some View {
        if size == count {
            Text("Smallest team within target for this route.").foregroundStyle(RoomInk.muted)
        } else {
            Button("Use smallest team within target · \(size)") { count = size }
        }
    }

    private func assignments(_ team: [TableRunner]) -> some View {
        Section("Choose a runner") {
            ForEach(team) { runner in
                Button { selected = runner.id } label: { workload(runner) }
                    .accessibilityAddTraits(selected == runner.id ? .isSelected : [])
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func workload(_ runner: TableRunner) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(runner.name, systemImage: runner.id == selected ? "checkmark.circle.fill" : "circle")
                Spacer()
                Text("\(runner.total) tasks").font(.footnote.monospacedDigit())
            }
            Text(runner.summary()).foregroundStyle(RoomInk.muted)
            ProgressView(value: Double(min(limit, runner.peak)), total: Double(limit))
                .tint(runner.peak > limit ? RoomInk.darkOrange : RoomInk.teal)
            Text(runner.busiest(plan)).font(.footnote.monospacedDigit())
                .foregroundStyle(runner.peak > limit ? RoomInk.darkOrange : RoomInk.teal)
        }.padding(.vertical, 4)
    }

    private func runnerDetails(_ runner: TableRunner, team: [TableRunner]) -> some View {
        Section {
            if runner.tables.isEmpty { Text("No tables assigned.").foregroundStyle(RoomInk.muted) }
            ForEach(runner.tables) { duty in
                HStack {
                    dutyDetails(duty)
                    Spacer()
                    routeMenu(duty, team: team)
                }
            }
        } header: {
            Text(runner.name)
        } footer: {
            Text("Pin a table to keep it on a runner’s route. Changes rebalance the remaining tables.")
        }.listRowBackground(RoomInk.surface)
    }

    private func dutyDetails(_ duty: TableDuty) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(duty.table.name).font(.headline)
            Text(duty.serviceNote(plan)).font(.footnote).foregroundStyle(RoomInk.muted)
            ForEach(duty.pendingLines()) { line in
                Text("\(line.quantity) × \(line.name) · \(line.stage.rawValue)").font(.subheadline)
                    .foregroundStyle(RoomInk.teal)
            }
        }.padding(.vertical, 4)
    }

    private func routeMenu(_ duty: TableDuty, team: [TableRunner]) -> some View {
        Menu {
            ForEach(team) { member in
                Button("Pin to \(member.name)") { fixed[duty.id] = member.id; selected = member.id }
            }
            if fixed[duty.id] != nil { Button("Unpin table") { fixed[duty.id] = nil } }
        } label: {
            Image(systemName: fixed[duty.id] == nil ? "arrow.left.arrow.right" : "pin.fill")
                .frame(width: 44, height: 44)
        }.accessibilityLabel("Assign \(duty.table.name)")
    }

    @ViewBuilder private func peaks(_ runner: TableRunner) -> some View {
        let hot = runner.overloads(limit: limit)
        if !hot.isEmpty {
            Section("Above target · \(runner.name)") {
                ForEach(hot, id: \.self) { quarter in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(plan.clock(at: quarter), value: "\(runner.tasks[quarter]) tasks")
                        Text(contributors(runner, at: quarter)).font(.footnote).foregroundStyle(RoomInk.muted)
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func contributors(_ runner: TableRunner, at slot: Int) -> String {
        runner.tables.filter { $0.tasks[slot] > 0 }
            .sorted { $0.tasks[slot] > $1.tasks[slot] }
            .map { "\($0.table.name) × \($0.tasks[slot])" }
            .joined(separator: ", ")
    }

    private func handoff(_ planner: TableRunnerPlanner, _ team: [TableRunner]) -> some View {
        Section {
            if let runner = team.first(where: { $0.id == selected }), !runner.tables.isEmpty {
                ShareLink(item: runner.brief(plan)) {
                    Label("Share \(runner.name) route", systemImage: "person")
                }
            }
            ShareLink(item: planner.routeBrief(team, limit: limit)) {
                Label("Share all routes", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Handoffs include table names, times, party sizes and open items. They omit labels, service notes and payment amounts.")
        }.listRowBackground(RoomInk.surface)
    }
}
