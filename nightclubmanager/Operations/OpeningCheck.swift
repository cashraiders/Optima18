import SwiftUI

/// Merge only the inputs owned by each selected book. Resolve guest timing and
/// programming first. Staff and recipe capacity must reflect the resulting night.
nonisolated struct OpeningPack: Sendable {
    let book: OperationsBook
    let original: RoomtonePlan
    var useList = false
    var useShow = false
    var useTeam = false
    var useShelf = false
    var staffing: CrewTransfer = .average

    struct Finding: Identifiable {
        let id: OpsSection
        let title: String
        let note: String
        let ready: Bool
    }

    func applySelection() throws -> RoomtonePlan {
        var next = original
        if useList {
            let arrivals = try GuestOutlook(book.guests, plan: next)
            guard arrivals.turnout >= 40 else { throw DoorIssue.empty }
            next = arrivals.closestPlan()
        }
        if useShow {
            let show = ShowNight(plan: next, book: book.program)
            guard !show.sets.isEmpty, !show.preflight().contains(where: \.critical) else { throw OperationsIssue.invalidPlan }
            next = show.recommendation()
        }
        if useTeam {
            let crew = CrewOutlook(book.crew.sheet, plan: next)
            guard crew.assigned > 0 else { throw OperationsIssue.invalidPlan }
            next = crew.proposal(staffing)
        }
        if useShelf {
            let coverage = shelf(for: next).coverage()
            guard coverage.eligible else { throw OperationsIssue.invalidPlan }
            next = coverage.plan
        }
        guard next.isValidForDesk else { throw OperationsIssue.invalidPlan }
        return next
    }

    func shelf(for plan: RoomtonePlan) -> SupplyService {
        let demand = book.supply.demand(for: plan, using: useShelf ? nil : plan.bar)
        return SupplyService(demand: demand, opening: book.supply.balance)
    }

    func findings(for plan: RoomtonePlan) -> [Finding] {
        [dates(plan), admissions(plan), lineup(plan), crew(plan), service(plan)]
    }

    private func dates(_ plan: RoomtonePlan) -> Finding {
        let day = ClubDay(plan.eventDate)
        if let match = book.calendar.bookings.first(where: { $0.day == day && $0.plan.openingHour == plan.openingHour }) {
            var scheduled = match.plan
            scheduled.eventDate = plan.eventDate
            let equal = scheduled == plan
            return Finding(id: .calendar, title: match.confirmed ? "Confirmed date" : "Held date",
                           note: equal ? "The booking matches this plan." : "The saved setup differs from this preview.",
                           ready: match.confirmed && equal)
        }
        var calendar = book.calendar
        do {
            try calendar.insert([ClubBooking(plan: plan)])
            return Finding(id: .calendar, title: "Not scheduled", note: "The slot is open with one hour each for setup and cleanup.", ready: false)
        } catch { return Finding(id: .calendar, title: "Date unavailable", note: error.localizedDescription, ready: false) }
    }

    private func admissions(_ plan: RoomtonePlan) -> Finding {
        do {
            let door = try GuestOutlook(book.guests, plan: plan)
            let gap = plan.expectedGuests - door.turnout
            let outside = door.turnout - door.doors
            return Finding(id: .guests, title: "\(door.turnout) on the list",
                           note: "\(abs(gap)) away from the desk count · \(outside) left outside · \(door.forecast.waitMinutes) min wait.",
                           ready: gap == 0 && outside == 0 && door.forecast.waitMinutes <= 15)
        } catch { return Finding(id: .guests, title: "Check guest windows", note: error.localizedDescription, ready: false) }
    }

    private func lineup(_ plan: RoomtonePlan) -> Finding {
        let night = ShowNight(plan: plan, book: book.program)
        let stops = night.preflight().filter(\.critical)
        let matches = !night.sets.isEmpty && night.recommendation() == plan
        return Finding(id: .program, title: "\(night.sets.count) sets · \(stops.count) conflicts",
                       note: stops.first?.reason ?? (matches ? "Performers and dominant styles match." : "Review the lineup against this setup."),
                       ready: stops.isEmpty && matches)
    }

    private func crew(_ plan: RoomtonePlan) -> Finding {
        let team = CrewOutlook(book.crew.sheet, plan: plan)
        let gap = team.deficitOrder().first
        let cost = team.budgetLeft < 0 ? "\(abs(team.budgetLeft)) over budget" : "\(team.budgetLeft) under budget"
        return Finding(id: .crew, title: "\(team.coverage)% coverage · $\(team.payroll.total)",
                       note: "\(gap?.explain() ?? "No missing posts.") \(cost) in simulated dollars.",
                       ready: team.gaps == 0 && team.budgetLeft >= 0 && team.hidden == 0)
    }

    private func service(_ plan: RoomtonePlan) -> Finding {
        let service = shelf(for: plan)
        let meetsPlan = service.filled >= min(plan.stock, service.demand.forecast.barServes)
        return Finding(id: .supply, title: "\(service.filled) serves available",
                       note: service.guidance(), ready: meetsPlan && service.filled >= 40)
    }

    func handover(_ plan: RoomtonePlan) -> String {
        let report = RoomtoneProjection.calculate(plan)
        var lines = [plan.title, "\(plan.durationHours) hours · \(plan.expectedGuests) guests",
                     "Desk margin $\(report.net) · \(report.satisfaction)% mood", "Opening checks"]
        for entry in findings(for: plan) {
            lines.append("\(entry.ready ? "Ready" : "Review") · \(entry.id.rawValue) · \(entry.title)")
            lines.append(entry.note)
        }
        lines.append("Simulation only. Desk projections use standard costs, guest entry and staff counts.")
        return lines.joined(separator: "\n")
    }
}

struct OpeningCheck: View {
    @ObservedObject var store: OperationsStore
    let plan: RoomtonePlan
    @State private var choices: Set<OpsSection> = []
    @State private var staffing = CrewTransfer.average
    @State private var displayModel = false

    private var pack: OpeningPack {
        OpeningPack(book: store.book, original: plan, useList: choices.contains(.guests), useShow: choices.contains(.program),
                    useTeam: choices.contains(.crew), useShelf: choices.contains(.supply), staffing: staffing)
    }

    var body: some View {
        let proposal = try? pack.applySelection()
        let next = proposal ?? plan
        let findings = pack.findings(for: next)
        List {
            readiness(findings, next)
            selection()
            if proposal == nil {
                Section {
                    Text("This combination is unavailable. Check guest timing and the 40-guest minimum, stage conflicts, assigned crew or stock for at least 40 serves. The summary shows the original desk.")
                        .foregroundStyle(RoomInk.darkOrange)
                }
            } else {
                Section {
                    Button("Review combined plan") { store.propose(next, desk: plan) }
                        .disabled(plan == next).accessibilityIdentifier("ops.combined")
                    ShareLink(item: pack.handover(next)) { Label("Share opening notes", systemImage: "square.and.arrow.up") }
                }
            }
            Section("Open a book to make changes") {
                ForEach(findings) { entry in reportRow(entry) }
            }
        }
        .navigationTitle("Opening check").navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.revision) { choices.removeAll() }
    }

    private func readiness(_ findings: [OpeningPack.Finding], _ plan: RoomtonePlan) -> some View {
        let run = RoomtoneProjection.calculate(plan)
        return Section {
            Text("\(findings.filter(\.ready).count) of \(findings.count) ready").font(.roomDisplay(30))
            Text("\(plan.expectedGuests) guests · \(run.satisfaction)% mood · \(shiftMoney(run.net)) margin")
            DisclosureGroup("Preview the room", isExpanded: $displayModel) {
                if displayModel {
                    ShiftHall(state: HallState(plan: plan, forecast: run))
                }
            }
        } footer: {
            Text("Forecast for the selected setup. Readiness also considers exact arrival windows, roster gaps and recipe availability. This is a simulation.")
        }.listRowBackground(RoomInk.surface)
    }

    private func selection() -> some View {
        Section {
            ForEach([OpsSection.guests, .program, .crew, .supply]) { item in
                Toggle(item.rawValue, isOn: Binding(get: { choices.contains(item) }, set: { on in
                    if on { choices.insert(item) } else { choices.remove(item) }
                })).accessibilityIdentifier("check." + item.route)
                if item == .crew && choices.contains(.crew) {
                    Picker("Staff count", selection: $staffing) {
                        ForEach(CrewTransfer.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
        } header: {
            Text("Combine proposals")
        } footer: {
            Text("Preview a fitted arrival wave, show lineup, roster size and stock limit together. The desk uses its usual fixed rates. Opening a book edits the current venue.")
        }
    }

    private func reportRow(_ item: OpeningPack.Finding) -> some View {
        NavigationLink(value: item.id) {
            Label {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.id.rawValue).font(.headline)
                    Text(item.title).font(.subheadline)
                    Text(item.note).font(.footnote).foregroundStyle(RoomInk.muted)
                }
            } icon: {
                Image(systemName: item.ready ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(item.ready ? RoomInk.teal : RoomInk.darkOrange)
            }
        }
    }
}

