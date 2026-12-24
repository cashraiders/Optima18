import SwiftUI

struct PlanSearchDesk: View {
    @State var request: PlanSearchRequest
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var searching = false

    var body: some View {
        List {
            heading()
            quickStarts()
            crew()
            service()
            conditions()
            targets()
            runButton()
        }
        .insightPage("Find a setup")
        .navigationDestination(isPresented: $searching) {
            SearchProgress(request: request, cancel: { searching = false }) { dismiss() }
        }
        .onChange(of: studio.plan) { _, plan in
            if !searching { request = PlanSearchRequest(source: plan) }
        }
        .onChange(of: searching) {
            if !searching && request.source != studio.plan { request = PlanSearchRequest(source: studio.plan) }
        }
    }

    private func heading() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                RoomCaption(title: "Working plan", color: RoomInk.teal)
                Text(request.source.title).font(.roomDisplay(28))
                Text(request.scopeSummary()).font(.subheadline)
                Text("Search locally for a crew and service setup that meets your targets, including on a busier or slower night.")
                    .font(.subheadline).foregroundStyle(RoomInk.muted)
            }
        }.listRowBackground(RoomInk.night)
    }

    private func quickStarts() -> some View {
        Section {
            Menu {
                Button("Keep all staffing fixed") { request.freezeStaffing() }
                Button("Reassign existing team") { request.useExistingTeam() }
                Button("Test a busy opening") { request.useBusyNight() }
                Button("Reset all settings") { request = PlanSearchRequest(source: studio.plan) }
            } label: { Label("Quick settings", systemImage: "slider.horizontal.3") }
            Button("Compare setups") { searching = true }.accessibilityIdentifier("search.start")
        }.listRowBackground(RoomInk.surface)
    }

    private func crew() -> some View {
        Section {
            Stepper("Change up to \(request.radius) per role", value: $request.radius, in: 1...2)
            Toggle("Keep total crew count", isOn: $request.keepTeamSize)
                .onChange(of: request.keepTeamSize) { if request.keepTeamSize { request.allowCuts = true } }
            if !request.keepTeamSize { Toggle("Allow smaller teams", isOn: $request.allowCuts) }
            ForEach(CrewRole.allCases, id: \.self) { role in roleLock(role) }
        } header: { Text("Crew limits") } footer: {
            Text("Lock a role to keep the current number. Crew counts change on the desk only. Named assignments in Operations stay as scheduled.")
        }.listRowBackground(RoomInk.surface)
    }

    private func roleLock(_ role: CrewRole) -> some View {
        let bounds = request.staffing(role)
        let count = bounds.lowerBound == bounds.upperBound ? String(bounds.lowerBound) : "\(bounds.lowerBound)–\(bounds.upperBound)"
        let lock = Binding(get: { request.fixed.contains(role) }, set: { fixed in
            if fixed { request.fixed.insert(role) } else { request.fixed.remove(role) }
        })
        return Toggle(isOn: lock) {
            Label("Lock \(role.rawValue.lowercased()) · \(count)", systemImage: role.symbol)
        }
    }

    private func service() -> some View {
        let base = NightCharges(request.source).total
        return Section {
            Toggle("Try every bar menu", isOn: $request.compareMenus)
            Toggle("Try every arrival wave", isOn: $request.compareWaves)
            Toggle("Compare with and without side bar", isOn: $request.compareSideBar)
            Stepper("Extra cost up to \(shiftMoney(request.allowance))", value: $request.allowance, in: 0...3000, step: 50)
        } header: { Text("Service & cost") } footer: {
            Text("Maximum opening cost \(shiftMoney(base + request.allowance)), including room, bookings and wages. Stock and lineup are fixed.")
        }.listRowBackground(RoomInk.surface)
    }

    private func conditions() -> some View {
        Section {
            Picker("Demand", selection: $request.demand) {
                ForEach(RoomtoneDemand.allCases) { Text($0.title).tag($0) }
            }
            Text(request.demand.detail).font(.footnote).foregroundStyle(RoomInk.muted)
            Picker("Service", selection: $request.friction) {
                ForEach(RoomtoneFriction.allCases) { Text($0.title).tag($0) }
            }
            Text(request.friction.detail).font(.footnote).foregroundStyle(RoomInk.muted)
        } header: { Text("Stress tests") } footer: {
            Text("Every setup runs under normal conditions, each selected change separately and both changes together. Temporary fees affect margin only.")
        }.listRowBackground(RoomInk.surface)
    }

    private func targets() -> some View {
        Section("Required in every test") { TargetControls(targets: $request.targets) }
            .listRowBackground(RoomInk.surface)
    }

    private func runButton() -> some View {
        Section {
            Button { searching = true } label: { RoomActionLabel(title: "Run search", symbol: "magnifyingglass") }
                .buttonStyle(.plain)
        } footer: { Text(request.scopeSummary()) }.listRowBackground(Color.clear)
    }
}

private struct SearchProgress: View {
    let request: PlanSearchRequest
    let cancel: () -> Void
    let finish: () -> Void
    @State private var results: PlanSearchResults?
    @State private var failure: String?

    var body: some View {
        Group {
            if let results { SearchDashboard(results: results, finish: finish) }
            else if let failure {
                ContentUnavailableView("Could not compare", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                VStack(spacing: 16) {
                    ProgressView("Rehearsing setups…")
                    Text(request.scopeSummary()).font(.footnote).foregroundStyle(RoomInk.muted)
                    Button("Cancel", action: cancel)
                }
            }
        }.task(id: request) { await evaluate() }
    }

    private func evaluate() async {
        guard results?.request != request else { return }
        do {
            let comparison = try await PlanSearchResults.evaluate(request)
            try Task.checkCancellation()
            results = comparison
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
