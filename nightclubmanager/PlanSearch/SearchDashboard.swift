import SwiftUI

struct SearchDashboard: View {
    let results: PlanSearchResults
    let finish: () -> Void
    @State private var ranking = SearchRanking.net
    @State private var passingOnly = false
    @State private var pins = Set<Int>()
    @State private var limit = 12

    var body: some View {
        let ranked = results.ranked(by: ranking, onlyPassing: passingOnly)
        List {
            overview()
            if !results.setups.isEmpty {
                sorting()
                tools()
                if !pins.isEmpty { shortlist() }
                listing(ranked)
            }
        }
        .insightPage("Setup results")
        .onChange(of: ranking) { limit = 12 }
        .onChange(of: passingOnly) { limit = 12 }
    }

    private func overview() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                RoomCaption(title: "Changes within budget", color: RoomInk.teal)
                Text("\(results.setups.count) tested").font(.roomDisplay(30))
                    .accessibilityIdentifier("search.count")
                Text(results.explanation()).font(.subheadline)
                if results.excluded > 0 { Text("\(results.excluded) over budget").foregroundStyle(RoomInk.muted) }
            }
            link(results.baseline, title: "Current setup")
        } footer: {
            Text("Each figure shows its worst result across the selected tests. Different conditions can produce the lowest mood and the longest wait.")
        }.listRowBackground(RoomInk.night)
    }

    private func sorting() -> some View {
        Section {
            Picker("Rank by", selection: $ranking) {
                ForEach(SearchRanking.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Only setups meeting all targets", isOn: $passingOnly)
        } footer: { Text("Fewer missed targets come first. The selected measure breaks ties.") }
        .listRowBackground(RoomInk.surface)
    }

    private func tools() -> some View {
        Section("All tested changes") {
            NavigationLink {
                SearchLimitsView(results: results, pins: $pins, finish: finish)
            } label: { Label("Missed targets", systemImage: "scope") }
            NavigationLink {
                alternatives()
            } label: { Label("Cost & menu options", systemImage: "list.bullet.rectangle") }
        }.listRowBackground(RoomInk.surface)
    }

    private func shortlist() -> some View {
        Section {
            ForEach(results.ranked(by: ranking, onlyPassing: false, pins: pins)) { setup in
                link(setup, title: ranking.score(setup))
            }
            ShareLink(item: results.shortlist(pins, order: ranking)) { Label("Share shortlist", systemImage: "square.and.arrow.up") }
            Button("Clear shortlist") { pins.removeAll() }
        } header: { Text("Shortlist · \(pins.count) of 8") } footer: {
            Text("This list lasts until you leave the results. It includes all saved choices, even if a filter hides them below.")
        }.listRowBackground(RoomInk.mist)
    }

    private func listing(_ ranked: [SearchSetup]) -> some View {
        Section {
            if ranked.isEmpty { Button("Show setups with missed targets") { passingOnly = false } }
            ForEach(ranked.prefix(limit)) { setup in
                link(setup, title: ranking.score(setup))
            }
            if limit < ranked.count {
                Button("Show \(min(12, ranked.count - limit)) more") { limit += 12 }
            }
        } header: { Text("Ranked changes · \(ranked.count)") }
        .listRowBackground(RoomInk.surface)
    }

    private func link(_ setup: SearchSetup, title: String) -> some View {
        NavigationLink {
            SearchDetail(results: results, setup: setup, pins: $pins, finish: finish)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.headline)
                    if pins.contains(setup.id) { Image(systemName: "star.fill").foregroundStyle(RoomInk.darkOrange) }
                }
                Text(setup.setupLabel()).font(.subheadline)
                Text(setup.worst.synopsis()).font(.footnote).foregroundStyle(RoomInk.muted)
                targetLabel(setup)
            }.padding(.vertical, 6)
        }.accessibilityIdentifier("search.setup.\(setup.id)")
    }

    @ViewBuilder private func targetLabel(_ setup: SearchSetup) -> some View {
        if setup.failed.isEmpty {
            Label("Meets targets", systemImage: "checkmark.circle").font(.caption).foregroundStyle(RoomInk.lime)
        } else {
            Text("Missed · " + setup.failed.map(\.rawValue).joined(separator: ", ")).font(.caption).foregroundStyle(RoomInk.darkOrange)
        }
    }

    private func alternatives() -> some View {
        let frontier = results.costFrontier()
        return List {
            Section {
                if frontier.isEmpty { Text("No alternatives met all targets.") }
                ForEach(frontier) { setup in
                    link(setup, title: "\(shiftMoney(setup.cost)) → \(shiftMoney(setup.worst.margin))")
                }
            } header: { Text("Opening cost → minimum margin") }
            footer: { Text("These changes meet every target. Each row improves margin over all lower or equal opening costs.") }
            .listRowBackground(RoomInk.surface)
            Section("Highest ranked for each menu · " + ranking.rawValue) {
                ForEach(results.bestByMenu(ranking)) { setup in link(setup, title: setup.plan.bar.title) }
            }.listRowBackground(RoomInk.surface)
        }.insightPage("Cost & menus")
    }
}

private struct SearchLimitsView: View {
    let results: PlanSearchResults
    @Binding var pins: Set<Int>
    let finish: () -> Void

    var body: some View {
        List {
            Section {
                Text(results.request.targets.summary())
                Text("One setup can miss several targets. A closest change appears only when a setup met every other target.")
                    .font(.subheadline).foregroundStyle(RoomInk.muted)
            }
            ForEach(SearchLimit.allCases) { item in diagnostics(item) }
        }.insightPage("Missed targets")
    }

    private func diagnostics(_ item: SearchLimit) -> some View {
        let count = results.failures(for: item)
        return Section(item.rawValue) {
            LabeledContent("Missed", value: "\(count) of \(results.setups.count)")
            ProgressView(value: Double(count), total: Double(max(1, results.setups.count))).tint(RoomInk.orange)
            if let closest = results.nearest(item) { alternative(closest, for: item) }
        }.listRowBackground(RoomInk.surface)
    }

    private func alternative(_ choice: SearchSetup, for item: SearchLimit) -> some View {
        let excess = item.excess(choice.worst, results.request.targets)
        return NavigationLink {
            SearchDetail(results: results, setup: choice, pins: $pins, finish: finish)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text("Closest change · " + item.shortfall(excess)).font(.headline)
                Text(choice.setupLabel()).font(.subheadline)
            }
        }
    }
}
