import SwiftUI

struct FinanceActuals: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var includePending = false

    var body: some View {
        let report = FinanceForecast(plan: plan, budget: book.budget)
        let totals = book.actual(includePending: includePending)
        List {
            overview(totals, report)
            if book.ledger.contains(where: \.pending) { pending() }
            financeDifferences(totals.differences(from: report.totals))
            accounts()
            categoryLinks(totals)
            if !includePending { hours() }
            duplicates()
            reports(report)
        }.financePage("Posted vs budget")
        .onChange(of: book.ledger.contains(where: \.pending)) { _, hasPending in
            if !hasPending { includePending = false }
        }
    }

    private func overview(_ totals: FinanceTotals, _ report: FinanceForecast) -> some View {
        Section {
            let title = includePending ? "Net including pending" : "Posted net"
            financeHero(title, totals.net, note: "\(ClubMoney.display(report.totals.net)) projected")
            financeAmount("Difference from projection", totals.net - report.totals.net, signed: true)
            financeAmount("Difference from target", totals.net - report.budget.target, signed: true)
            LabeledContent("Sales vs projection", value: ClubMoney.percent(totals.sales, of: report.totals.sales))
            LabeledContent("Costs vs projection", value: ClubMoney.percent(totals.costs, of: report.totals.costs))
        } footer: {
            Text("No sales or costs are posted automatically. Record all items including fees and base costs before comparing a complete shift.")
        }.listRowBackground(RoomInk.night)
    }

    private func pending() -> some View {
        Section {
            Toggle("Preview pending entries", isOn: $includePending)
            NavigationLink("Review pending entries") {
                FinanceJournal(plan: plan, book: $book, query: FinanceQuery(status: .pending))
            }
        } footer: {
            Text("The preview changes this report only. Exports always use posted totals.")
        }
    }

    private func accounts() -> some View {
        Section("Accounts") {
            ForEach(FinanceAccount.allCases, id: \.self) { account in
                let partial = book.actual(account, includePending: includePending)
                DisclosureGroup {
                    financeTotals(partial)
                    if account == .cash { financeAmount("Transfers", partial.transfers, signed: true) }
                    NavigationLink("Review \(account.rawValue.lowercased()) entries") {
                        FinanceJournal(plan: plan, book: $book, query: FinanceQuery(account: account))
                    }
                } label: {
                    financeLabel(account.rawValue, "\(ClubMoney.display(partial.net)) net", account.symbol())
                }
            }
        }
    }

    private func categoryLinks(_ totals: FinanceTotals) -> some View {
        Section("Category totals") {
            financeTotals(totals)
            ForEach(FinanceCategory.Kind.allCases, id: \.self) { group in
                ForEach(totals.lines(group)) { line in
                    NavigationLink {
                        FinanceJournal(plan: plan, book: $book,
                                       query: FinanceQuery(status: includePending ? .all : .posted, category: line.category))
                    } label: { financeAmount(line.name, line.value, signed: true) }
                }
            }
        }
    }

    @ViewBuilder private func hours() -> some View {
        let rows = book.postedHours(plan)
        if !rows.isEmpty {
            Section {
                ForEach(rows) { hour in hourLink(hour) }
            } header: { Text("Posted by shift hour") }
            footer: { Text("Hourly changes and running net exclude drawer movements.") }
        }
    }

    private func hourLink(_ hour: FinanceHour) -> some View {
        NavigationLink {
            FinanceJournal(plan: plan, book: $book, query: FinanceQuery(status: .posted, hour: hour.id))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                financeAmount(hour.title, hour.net, signed: true)
                Text("Running net \(ClubMoney.display(hour.cumulative))").font(.caption).foregroundStyle(RoomInk.muted)
            }
        }
    }

    @ViewBuilder private func duplicates() -> some View {
        let repeated = book.duplicates()
        if !repeated.isEmpty {
            Section {
                ForEach(repeated) { item in
                    NavigationLink { FinanceReceipt(plan: plan, book: $book, id: item.id) } label: {
                        financeLabel(item.name, "\(item.time(plan)) · \(ClubMoney.display(item.signed()))", "doc.on.doc")
                    }
                }
            } header: { Text("Possible duplicates") }
            footer: {
                Text("These repeat the same description, amount, hour, category and account. Check each entry before making a correction.")
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func reports(_ report: FinanceForecast) -> some View {
        let output = FinanceReport(plan: plan, book: book)
        return Section("Posted totals") {
            ShareLink(item: output.statement()) { Label("Share results", systemImage: "square.and.arrow.up") }
            FinanceExport(title: "Export comparison as CSV", filename: "Roomtone Variances") {
                output.comparison(report)
            }
        }
    }
}

struct FinanceDrawer: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var counting = false
    @State private var changing = false
    @State private var movement: FinanceEntry?
    @State private var clear = false

    var body: some View {
        let cash = book.actual(.cash)
        List {
            summary(cash)
            movements()
            count(cash)
            if book.till.counted { deposit() }
            share()
        }
        .financePage("Cash drawer")
        .sheet(isPresented: $counting) {
            FinanceCount(till: $book.till, draft: book.till, cash: cash)
        }
        .sheet(isPresented: $changing) {
            FinanceFloat(till: $book.till, draft: book.till)
        }
        .sheet(item: $movement) { item in FinanceEntryEditor(plan: plan, book: $book, draft: item) }
    }

    private func summary(_ cash: FinanceTotals) -> some View {
        Section {
            financeHero("Expected cash", book.till.expected(cash), note: "Posted cash entries and opening float")
            financeAmount("Opening float", book.till.opening)
            financeAmount("Cash sales", cash.sales)
            financeAmount("Cash costs", cash.costs)
            financeAmount("Net transfers", cash.transfers, signed: true)
            Button("Edit opening & retained cash") { changing = true }
        }.listRowBackground(RoomInk.night)
    }

    private func movements() -> some View {
        Section {
            Button { movement = FinanceEntry(name: "Cash top-up", category: .deposit) } label: {
                Label("Add cash", systemImage: "arrow.down.to.line")
            }
            Button { movement = FinanceEntry(name: "Cash drop", category: .drop) } label: {
                Label("Remove cash", systemImage: "arrow.up.to.line")
            }
            NavigationLink("Cash journal") {
                FinanceJournal(plan: plan, book: $book, query: FinanceQuery(account: .cash))
            }
        } footer: {
            Text("Transfers move money into or out of this drawer. They do not change sales, costs or net.")
        }
    }

    private func count(_ cash: FinanceTotals) -> some View {
        Section {
            if let variance = book.till.variance(cash) {
                financeAmount("Counted", book.till.countedTotal())
                varianceRow(variance)
                DisclosureGroup("Denominations") {
                    ForEach(book.till.breakdown(), id: \.self) { Text($0) }
                    if book.till.counts.isEmpty { Text("Empty drawer") }
                }
            } else {
                Label("Count outstanding", systemImage: "clock")
            }
            Button(book.till.counted ? "Recount cash" : "Count cash") { counting = true }
                .accessibilityIdentifier("finance.count")
            if book.till.counted { resetButton() }
        } header: { Text("Physical count") }
        footer: { Text("The count stays fixed when entries change. Recount after cash movements.") }
    }

    @ViewBuilder private func varianceRow(_ amount: Int) -> some View {
        if amount == 0 { Label("Drawer balanced", systemImage: "checkmark.seal").foregroundStyle(RoomInk.teal) }
        else {
            financeAmount(amount > 0 ? "Over" : "Short", abs(amount))
                .foregroundStyle(RoomInk.darkOrange)
        }
    }

    private func resetButton() -> some View {
        Button("Clear count", role: .destructive) { clear = true }
            .confirmationDialog("Remove the physical count?", isPresented: $clear) {
                Button("Clear count", role: .destructive) { book.till.clear() }
            } message: { Text("Opening float, journal entries and closeouts are unchanged.") }
    }

    private func deposit() -> some View {
        let total = book.till.countedTotal()
        return Section {
            financeAmount("Retain", min(total, book.till.retain))
            financeAmount("Available to deposit", book.till.deposit() ?? 0)
            if total < book.till.retain {
                financeAmount("Short of retained cash target", book.till.retain - total)
            }
        } header: { Text("Deposit estimate") }
        footer: { Text("Based on the physical count. Record a cash removal if you make a deposit.") }
    }

    private func share() -> some View {
        let summary = FinanceReport(plan: plan, book: book).reconciliation()
        return ShareLink(item: summary) { Label("Share drawer report", systemImage: "square.and.arrow.up") }
    }
}

private struct FinanceFloat: View {
    @Binding var till: FinanceTill
    @State var draft: FinanceTill

    var body: some View {
        FinanceEditor(title: "Cash settings", commit: commit) {
            Section {
                FinanceAmount("Opening float", $draft.opening)
                FinanceAmount("Retain at close", $draft.retain)
            } footer: {
                Text("Opening cash is already in the drawer at setup. Do not enter it a second time as a transfer.")
            }
        }
    }

    private func commit() throws {
        try draft.validate()
        till = draft
    }
}

private struct FinanceCount: View {
    @Binding var till: FinanceTill
    @State var draft: FinanceTill
    let cash: FinanceTotals

    var body: some View {
        FinanceEditor(title: "Count cash", action: "Confirm", commit: confirm) {
            summary()
            group("Bills & dollars", units: FinanceTill.denominations.filter { $0 >= 100 })
            group("Coins", units: FinanceTill.denominations.filter { $0 < 100 })
            Button("Start from zero", role: .destructive) { draft.clear() }
        }
    }

    private func summary() -> some View {
        Section {
            financeAmount("Counted", draft.countedTotal())
            financeAmount("Difference", draft.countedTotal() - draft.expected(cash), signed: true)
        } footer: { Text("Confirm an empty count to record zero cash. Cancel to leave the last count unchanged.") }
    }

    private func group(_ title: String, units: [Int]) -> some View {
        Section(title) {
            ForEach(units, id: \.self) { unit in
                let count = draft.counts[unit, default: 0]
                Stepper(value: quantity(unit), in: 0...999) {
                    VStack(alignment: .leading) {
                        Text("\(ClubMoney.display(unit)) × \(count)").monospacedDigit()
                        Text(ClubMoney.display(count * unit)).font(.caption).foregroundStyle(RoomInk.muted)
                    }
                }.contextMenu {
                    Button("Add ten") { draft.enter(min(999, count + 10), for: unit) }
                    Button("Clear denomination") { draft.enter(0, for: unit) }
                }
            }
        }
    }

    private func quantity(_ unit: Int) -> Binding<Int> {
        Binding(get: { draft.counts[unit, default: 0] }, set: { draft.enter($0, for: unit) })
    }

    private func confirm() throws {
        draft.counted = true
        try draft.validate()
        till = draft
    }
}
