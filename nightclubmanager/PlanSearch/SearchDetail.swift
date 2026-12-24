import SwiftUI

struct SearchDetail: View {
    let results: PlanSearchResults
    let setup: SearchSetup
    @Binding var pins: Set<Int>
    let finish: () -> Void
    @EnvironmentObject private var studio: RoomtoneStudio
    @State private var confirming = false
    @State private var failure: String?

    var body: some View {
        List {
            overview()
            targetSummary()
            if setup.edits > 0 { changes() }
            costBreakdown()
            ForEach(results.request.scenarios()) { scenario in trial(scenario) }
            actions()
        }
        .insightPage(setup.edits > 0 ? "Review setup" : "Current setup")
        .opsWarning($failure)
        .alert("Apply this setup to the desk?", isPresented: $confirming) {
            Button("Apply", action: commit)
            Button("Cancel", role: .cancel) {}
        } message: { Text("Changes save as one undoable edit. Temporary conditions, live shifts, crew assignments and night files stay unchanged.") }
    }

    private func overview() -> some View {
        Section {
            Text(setup.plan.title).font(.roomDisplay(25))
            Text(setup.setupLabel())
            Text(setup.worst.synopsis()).foregroundStyle(RoomInk.muted).font(.subheadline)
            if setup.edits > 0 { shortlistAction() }
            ShareLink(item: setup.brief(results.request)) { Label("Share test results", systemImage: "square.and.arrow.up") }
        }.listRowBackground(RoomInk.night)
    }

    private func shortlistAction() -> some View {
        let saved = pins.contains(setup.id)
        return Button {
            if saved { pins.remove(setup.id) }
            else if pins.count < 8 { pins.insert(setup.id) }
            else { failure = "Remove a shortlisted setup first. Up to eight can be compared." }
        } label: {
            Label(saved ? "Remove from shortlist" : "Add to shortlist", systemImage: saved ? "star.slash" : "star")
        }
    }

    private func targetSummary() -> some View {
        Section {
            ForEach(SearchLimit.allCases) { key in score(key) }
        } header: { Text("Worst result per measure") } footer: {
            if setup.failed.isEmpty { Text("All targets met.") }
            else { Text("Targets this setup can meet · " + setup.worst.relaxed(results.request.targets).summary()) }
        }.listRowBackground(RoomInk.surface)
    }

    private func score(_ key: SearchLimit) -> some View {
        let difference = key.excess(setup.worst, results.request.targets)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(key.rawValue, value: key.outcome(setup.worst))
            Text("Current setup · " + key.outcome(results.baseline.worst)).font(.caption).foregroundStyle(RoomInk.muted)
            if difference > 0 {
                Text(key.shortfall(difference)).font(.caption).foregroundStyle(RoomInk.darkOrange)
            }
        }
    }

    private func changes() -> some View {
        let offer = DeskProposal(prior: results.request.source, next: setup.plan, revision: 0)
        return Section("Desk changes") {
            ForEach(offer.differences()) { field in
                LabeledContent(field.id, value: field.old + " → " + field.new)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func costBreakdown() -> some View {
        let a = NightCharges(results.request.source), b = NightCharges(setup.plan)
        return Section("Opening cost") {
            expense("Crew", a.wages, b.wages)
            expense("Room", a.room, b.room)
            expense("Bookings", a.bookings, b.bookings)
            expense("Total", a.total, b.total)
            LabeledContent("Unused allowance", value: shiftMoney(a.total + results.request.allowance - b.total))
        }.listRowBackground(RoomInk.surface)
    }

    private func expense(_ name: String, _ a: Int, _ b: Int) -> some View {
        LabeledContent(name, value: a == b ? shiftMoney(b) : shiftMoney(a) + " → " + shiftMoney(b))
            .monospacedDigit()
    }

    private func trial(_ condition: SearchScenario) -> some View {
        let projected = condition.forecast(setup.plan)
        let baseline = condition.forecast(results.request.source)
        let issues = results.request.targets.misses(projected)
        return Section(condition.caption()) {
            LabeledContent("Margin", value: shiftMoney(baseline.net) + " → " + shiftMoney(projected.net))
            LabeledContent("Mood", value: "\(baseline.satisfaction)% → \(projected.satisfaction)%")
            LabeledContent("Wait", value: "\(baseline.waitMinutes) → \(projected.waitMinutes) min")
            LabeledContent("Bar serves", value: "\(baseline.barServes) → \(projected.barServes)")
            if issues.isEmpty { Label("Passed", systemImage: "checkmark.circle").foregroundStyle(RoomInk.teal) }
            else { ForEach(issues, id: \.self) { Text($0).font(.subheadline).foregroundStyle(RoomInk.darkOrange) } }
            NavigationLink {
                NightOutlook(plan: setup.plan, forecast: projected,
                             conditions: condition.demand.conditions(with: condition.friction))
            } label: { Label("Hourly forecast", systemImage: "chart.bar.xaxis") }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func actions() -> some View {
        if setup.edits > 0 {
            Section {
                Button { confirming = true } label: {
                    RoomActionLabel(title: "Apply to desk", symbol: "checkmark")
                }.buttonStyle(.plain).accessibilityIdentifier("search.apply")
            } footer: {
                if !setup.failed.isEmpty { Text("This setup misses one or more targets. Review the tests before applying.") }
            }.listRowBackground(Color.clear)
        }
    }

    private func commit() {
        guard studio.plan == results.request.source else { failure = OperationsIssue.stale.localizedDescription; return }
        studio.editPlan { $0 = setup.plan }
        guard studio.plan == setup.plan else { failure = OperationsIssue.write.localizedDescription; return }
        finish()
    }
}
