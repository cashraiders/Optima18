import SwiftUI

/// A read-only view across the three journals. Table payments and equipment
/// costs may already be included in the cashbook, so never add them again.
nonisolated struct NightReview {
    let file: NightFile
    let tables: TableReport
    let budget: FinanceForecast

    init(file: NightFile) {
        self.file = file
        tables = TableReport(book: file.tables, plan: file.plan)
        budget = FinanceForecast(plan: file.plan, budget: file.finance.budget)
    }

    func items(for section: NightDepartment) -> [String] {
        switch section {
        case .tables: seatingIssues()
        case .finance: ledgerIssues()
        case .handover: handoverIssues()
        }
    }

    private func seatingIssues() -> [String] {
        var items = tables.warnings()
        let seated = file.tables.count(.seated)
        let unseated = file.tables.count(.reserved) + file.tables.count(.waiting)
        if unseated > 0 { items.append("\(unseated) reservations or waiting parties still need a decision.") }
        if seated > 0 { items.append("\(seated) seated parties have open checks.") }
        let due = tables.openBalances().reduce(0) { $0 + $1.balance }
        if due > 0 { items.append("\(shiftMoney(due)) outstanding on attended checks.") }
        return items
    }

    private func ledgerIssues() -> [String] {
        let journal = file.finance
        var items = journal.warnings(for: file.plan)
        let receipts = tables.paymentTotal(.cash) + tables.paymentTotal(.card)
        if receipts > 0 {
            items.append("Cross-check \(shiftMoney(receipts)) in table cash and card payments against the journal. Deposits are separate.")
        }
        let repairs = file.handover.workshop.spending(role: nil)
        if repairs > 0 { items.append("Check that \(shiftMoney(repairs)) of equipment service is accounted for.") }
        if let variance = journal.till.variance(journal.actual(.cash)) {
            if variance != 0 { items.append("Cash difference · " + ClubMoney.display(variance)) }
        } else if journal.ledger.contains(where: { $0.account == .cash && !$0.pending }) {
            items.append("Posted cash entries need a drawer count.")
        }
        return items
    }

    private func handoverIssues() -> [String] {
        let board = file.handover
        var items: [String] = []
        let pending = board.checks.tasks.filter { $0.completed == nil }
        let overdue = pending.count { $0.end <= board.now }
        if !pending.isEmpty { items.append("\(pending.count) incomplete checks · \(overdue) due by the handover clock.") }
        let tickets = board.log.open
        if !tickets.isEmpty { items.append("\(tickets.count) unresolved issues · \(tickets.count { $0.priority == .urgent }) urgent.") }
        let property = board.property.filtered(.open)
        if !property.isEmpty { items.append("\(property.count) lost property records still open.") }
        let waiting = board.reports.count { $0.acknowledged == nil }
        if waiting > 0 { items.append("\(waiting) handovers awaiting acknowledgment.") }
        return items
    }

    func totals(for section: NightDepartment) -> [String] {
        switch section {
        case .tables:
            return [tables.coverage(), "\(file.tables.count(.closed)) visits closed · \(tables.averageSpend())",
                    "Deposits held · " + shiftMoney(tables.depositTotals().pending)]
        case .finance:
            let text = FinanceReport(plan: file.plan, book: file.finance)
            return ["Projected net · " + ClubMoney.display(budget.totals.net), "Posted results"] + text.totals(file.finance.actual())
        case .handover:
            let brief = HandoverBrief(book: file.handover, clock: HandoverClock(plan: file.plan))
            return brief.content(.overview)
        }
    }

    func summary(including selection: Set<NightDepartment>, issuesOnly: Bool) -> String {
        var lines = [file.plan.title, "Night review · " + file.plan.eventDate.formatted(RoomClock.eventDay)]
        for department in NightDepartment.allCases where selection.contains(department) {
            let findings = items(for: department)
            lines.append("\n" + department.rawValue)
            if !issuesOnly { lines += totals(for: department) }
            lines += findings.isEmpty ? ["No outstanding items flagged."] : findings
        }
        return lines.joined(separator: "\n")
    }
}

struct NightReviewPage: View {
    let review: NightReview
    @State private var included = Set(NightDepartment.allCases)
    @State private var issuesOnly = false

    var body: some View {
        List {
            options()
            ForEach(NightDepartment.allCases.filter(included.contains)) { department in
                findings(department)
            }
            if !included.isEmpty { share() }
        }.insightPage("Night review")
    }

    private func options() -> some View {
        Section {
            Text(review.file.plan.title).font(.roomDisplay(24))
            Toggle("Only outstanding items", isOn: $issuesOnly)
            ForEach(NightDepartment.allCases) { key in
                Toggle(key.rawValue, isOn: selection(key))
            }
        } footer: {
            Text("Review the books before archiving. Table payments and equipment costs stay separate from the financial journal.")
        }.listRowBackground(RoomInk.night)
    }

    private func selection(_ key: NightDepartment) -> Binding<Bool> {
        Binding(get: { included.contains(key) }, set: { enabled in
            if enabled { included.insert(key) } else { included.remove(key) }
        })
    }

    private func findings(_ department: NightDepartment) -> some View {
        let issues = review.items(for: department)
        return Section {
            if !issuesOnly {
                ForEach(review.totals(for: department), id: \.self) { Text($0).monospacedDigit() }
            }
            if issues.isEmpty {
                Label("No outstanding items flagged", systemImage: "checkmark.circle").foregroundStyle(RoomInk.teal)
            }
            ForEach(issues, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.circle").foregroundStyle(RoomInk.darkOrange)
            }
        } header: { Text(department.rawValue) }
        .listRowBackground(RoomInk.surface)
    }

    private func share() -> some View {
        Section {
            ShareLink(item: review.summary(including: included, issuesOnly: issuesOnly)) {
                Label("Share selected review", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("The review includes the event title and figures for selected sections. It omits party names, issue text and personal notes.")
        }.listRowBackground(RoomInk.surface)
    }
}
