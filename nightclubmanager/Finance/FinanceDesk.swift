import SwiftUI
import UniformTypeIdentifiers

extension View {
    func financePage(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background { RoomPaper() }
            .scrollDismissesKeyboard(.interactively)
            .tint(RoomInk.darkOrange)
    }

    func financeIssue(_ issue: Binding<String?>) -> some View {
        alert("Financial desk", isPresented: Binding(get: { issue.wrappedValue != nil },
                                                      set: { if !$0 { issue.wrappedValue = nil } })) {
            Button("OK") { issue.wrappedValue = nil }
        } message: { Text(issue.wrappedValue ?? "") }
    }
}

struct FinanceEditor<Content: View>: View {
    let title: String
    var action = "Save"
    let commit: () throws -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form(content: content)
                .financePage(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action, action: save).accessibilityIdentifier("finance.save")
                    }
                }
                .financeIssue($issue)
        }
    }

    private func save() {
        do {
            try commit()
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct FinanceAmount: View {
    let label: String
    @Binding var cents: Int
    @State private var input: String

    init(_ label: String, _ amount: Binding<Int>) {
        self.label = label
        self._cents = amount
        self._input = State(initialValue: ClubMoney.input(amount.wrappedValue))
    }

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                Text("$").foregroundStyle(RoomInk.muted)
                TextField("0.00", text: Binding(get: { input }, set: { value in
                    input = value
                    cents = ClubMoney.parse(value) ?? -1
                }))
                    .accessibilityLabel(label)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .foregroundStyle(cents < 0 ? RoomInk.destructive : RoomInk.ink)
                    .frame(minWidth: 94)
            }
        }
        .onChange(of: cents) { _, amount in
            if amount >= 0, ClubMoney.parse(input) != amount { input = ClubMoney.input(amount) }
        }
    }
}

struct FinanceExport: View {
    let title: String
    let filename: String
    let document: () -> RoomCSVDocument
    @State private var showing = false
    @State private var issue: String?

    var body: some View {
        Button { showing = true } label: { Label(title, systemImage: "tablecells") }
            .fileExporter(isPresented: $showing, document: showing ? document() : nil,
                          contentType: .commaSeparatedText, defaultFilename: filename) { result in
                if case .failure(let error) = result { issue = error.localizedDescription }
            }
            .financeIssue($issue)
    }
}

@MainActor
func financeAmount(_ title: String, _ value: Int, signed: Bool = false) -> some View {
    LabeledContent(title) {
        Text(ClubMoney.display(value)).font(.body.monospacedDigit())
            .foregroundStyle(!signed || value == 0 ? RoomInk.ink : value < 0 ? RoomInk.destructive : RoomInk.teal)
    }
}

@MainActor
func financeHero(_ title: String, _ amount: Int, note: String) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        RoomCaption(title: title, color: RoomInk.muted)
        Text(ClubMoney.display(amount)).font(.roomDisplay(36)).monospacedDigit()
            .foregroundStyle(amount < 0 ? RoomInk.destructive : RoomInk.teal)
            .minimumScaleFactor(0.65)
        Text(note).font(.subheadline).foregroundStyle(RoomInk.muted)
    }.padding(.vertical, 6).accessibilityElement(children: .combine)
}

@MainActor
func financeTotals(_ totals: FinanceTotals) -> some View {
    Group {
        financeAmount("Sales", totals.sales)
        financeAmount("Costs", totals.costs)
        financeAmount("Net", totals.net, signed: true)
        LabeledContent("Margin", value: ClubMoney.percent(totals.net, of: totals.sales))
    }
}

@MainActor
func financeLabel(_ title: String, _ subtitle: String, _ symbol: String) -> some View {
    Label {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).foregroundStyle(RoomInk.ink)
            Text(subtitle).font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 3)
    } icon: { Image(systemName: symbol).foregroundStyle(RoomInk.darkOrange) }
}

@MainActor
func financeDifferences(_ lines: [FinanceLine]) -> some View {
    Section {
        if lines.isEmpty { Text("All categories match.").foregroundStyle(RoomInk.teal) }
        ForEach(lines) { item in financeAmount(item.name, item.value, signed: true) }
    } header: { Text("Change in net by category") }
    footer: { Text("Higher sales and lower costs both improve net. Unchanged categories are hidden.") }
}

struct FinanceDesk: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var creating: FinanceEntry?

    var body: some View {
        let report = FinanceForecast(plan: plan, budget: book.budget)
        List {
            headline(report)
            shortcuts()
            planning(report)
            bookkeeping()
            closing()
            notices(book.warnings(for: plan))
        }
        .financePage("Financial desk")
        .sheet(item: $creating) { item in FinanceEntryEditor(plan: plan, book: $book, draft: item) }
    }

    private func headline(_ report: FinanceForecast) -> some View {
        Section {
            financeHero("Projected net", report.totals.net,
                        note: "\(plan.title) · \(report.guests) admissions · \(report.model.barServes) serves")
            financeAmount("Posted net", book.actual().net, signed: true)
            if book.budget.target > 0 { financeAmount("Net target", book.budget.target) }
        } footer: {
            Text("Forecasts use this night’s plan. Posted totals use the journal only. All amounts are in USD.")
        }.listRowBackground(RoomInk.night)
    }

    private func shortcuts() -> some View {
        Section {
            Button { creating = FinanceEntry() } label: {
                Label("Record a sale", systemImage: "plus.circle.fill")
            }.accessibilityIdentifier("finance.sale")
            Button { creating = FinanceEntry(category: .supplies) } label: {
                Label("Record a cost", systemImage: "minus.circle")
            }.accessibilityIdentifier("finance.cost")
            NavigationLink { FinanceSales(plan: plan, book: $book) } label: {
                Label("Group sale & split payment", systemImage: "creditcard")
            }.accessibilityIdentifier("finance.groupSale")
            NavigationLink { FinanceStaging(plan: plan, book: $book) } label: {
                Label("Stage planned costs", systemImage: "list.bullet.clipboard")
            }.accessibilityIdentifier("finance.stage")
        }.listRowBackground(RoomInk.surface)
    }

    private func planning(_ report: FinanceForecast) -> some View {
        Section("Plan") {
            NavigationLink { FinancePricing(plan: plan, budget: $book.budget) } label: {
                financeLabel("Prices & budget", "\(ClubMoney.display(book.budget.doorPrice)) walk-up · \(book.budget.tiers.count) tiers", "ticket")
            }.accessibilityIdentifier("finance.pricing")
            NavigationLink { FinanceBreakdown(report: report) } label: {
                financeLabel("Forecast & break-even", "\(ClubMoney.display(report.workingCapital())) opening cover", "chart.xyaxis.line")
            }.accessibilityIdentifier("finance.forecast")
            NavigationLink { FinanceScenarios(plan: plan, book: $book) } label: {
                financeLabel("Compare scenarios", "\(book.presets.count) saved budgets · Turnout and service tests", "slider.horizontal.3")
            }.accessibilityIdentifier("finance.scenarios")
        }.listRowBackground(RoomInk.surface)
    }

    private func bookkeeping() -> some View {
        let pending = book.ledger.filter(\.pending).count
        return Section("Journal") {
            NavigationLink { FinanceJournal(plan: plan, book: $book) } label: {
                financeLabel("Entries", "\(book.ledger.count) recorded · \(pending) pending", "list.bullet.rectangle")
            }.accessibilityIdentifier("finance.entries")
            NavigationLink { FinanceActuals(plan: plan, book: $book) } label: {
                financeLabel("Posted vs budget", "Accounts, categories and shift hours", "chart.bar.xaxis")
            }.accessibilityIdentifier("finance.actuals")
            NavigationLink { FinanceReconciliation(plan: plan, book: $book) } label: {
                financeLabel("Match statement", "Compare card or bank totals with posted entries", "building.columns")
            }.accessibilityIdentifier("finance.reconciliation")
        }.listRowBackground(RoomInk.surface)
    }

    private func closing() -> some View {
        let cash = book.till.expected(book.actual(.cash))
        return Section("Settle") {
            NavigationLink { FinanceDrawer(plan: plan, book: $book) } label: {
                financeLabel("Cash drawer", "\(ClubMoney.display(cash)) expected", "banknote")
            }.accessibilityIdentifier("finance.drawer")
            NavigationLink { FinanceDistribution(plan: plan, book: $book) } label: {
                financeLabel("Partner shares", "\(book.distribution.partners.count) partners · \(book.distribution.unassigned())% unassigned", "person.2")
            }.accessibilityIdentifier("finance.partners")
            NavigationLink { FinanceClosing(plan: plan, book: $book) } label: {
                financeLabel("Closeouts", "\(book.history.count) saved readings", "checkmark.seal")
            }.accessibilityIdentifier("finance.closeouts")
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func notices(_ messages: [String]) -> some View {
        if !messages.isEmpty {
            Section("Review") {
                ForEach(messages, id: \.self) { message in
                    Label(message, systemImage: "exclamationmark.triangle").font(.subheadline)
                }
            }.listRowBackground(RoomInk.blush)
        }
    }
}
