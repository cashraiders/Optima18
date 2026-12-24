import SwiftUI

struct FinanceSales: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var sale = FinanceSale()
    @State private var calculateChange = false
    @State private var tendered = 0
    @State private var preview: FinanceSalePreview?

    var body: some View {
        List {
            products()
            quantity()
            if let total = try? sale.gross(plan: plan, budget: book.budget) {
                priceSummary(total)
                payment(total)
                cash(total)
                review(total)
            } else {
                invalidSelection()
            }
        }
        .financePage("Group sale")
        .sheet(item: $preview) { item in
            FinanceSaleReview(plan: plan, book: $book, preview: item, completed: nextSale)
        }
    }

    private func products() -> some View {
        Section {
            Picker("Item", selection: $sale.product) {
                Text("Walk-up").tag(FinanceSale.Product.walkUp)
                ForEach(book.budget.tiers) { tier in Text(tier.name).tag(FinanceSale.Product.tier(tier.id)) }
                Text("Bar serve").tag(FinanceSale.Product.bar)
            }
            if let rate = try? sale.product.price(plan: plan, budget: book.budget) {
                financeAmount("Unit price", rate)
            }
        } footer: {
            Text("Record one product at a time. Tier sizes are planning estimates. Sales do not reserve or issue tickets.")
        }
    }

    private func quantity() -> some View {
        Section {
            Stepper("Units · \(sale.quantity)", value: $sale.quantity, in: 1...1_200)
            HStack {
                ForEach([1, 5, 10, 25, 50], id: \.self) { count in
                    Button("\(count)") { sale.quantity = count }.buttonStyle(.bordered)
                        .accessibilityLabel("Set \(count) units")
                }
            }
            Picker("Shift hour", selection: $sale.hour) {
                ForEach(0..<plan.durationHours, id: \.self) { index in
                    Text(plan.clock(at: index * 4))
                }
            }
        }
    }

    private func priceSummary(_ total: Int) -> some View {
        let fee = (try? sale.fee(plan: plan, budget: book.budget)) ?? 0
        return Section {
            financeHero("Customer total", total, note: "\(sale.quantity) × \(sale.product.name(book.budget))")
            if fee > 0 {
                financeAmount("Ticket fees", fee)
                financeAmount("Net proceeds", total - fee)
            }
        }.listRowBackground(RoomInk.night)
    }

    private func payment(_ total: Int) -> some View {
        Section {
            Picker("Payment", selection: $sale.payment) {
                ForEach(FinanceSale.Payment.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            if sale.payment == .split {
                FinanceAmount("Card portion", $sale.card)
                if let due = try? sale.cashDue(total) { financeAmount("Cash portion", due) }
            }
            Toggle("Save as pending", isOn: $sale.pending)
        } header: { Text("Journal method") }
        footer: { Text("Ticket fees are recorded as bank expenses. Recordkeeping only, no payment is processed.") }
    }

    @ViewBuilder private func cash(_ total: Int) -> some View {
        if sale.payment != .card {
            Section {
                Toggle("Calculate change", isOn: $calculateChange)
                if calculateChange {
                    FinanceAmount("Cash received", $tendered)
                    if let due = try? sale.cashDue(total), tendered >= 0 {
                        if tendered >= due { financeAmount("Change due", tendered - due) }
                        else { financeAmount("Still due", due - tendered) }
                    }
                }
            } footer: { Text("Only the cash portion of the sale enters the drawer.") }
        }
    }

    private func prepared(_ total: Int) throws -> FinanceSalePreview {
        var next = sale
        next.tendered = calculateChange && sale.payment != .card ? tendered : nil
        let rows = try next.journalEntries(plan: plan, budget: book.budget)
        guard rows.count + book.ledger.count <= 400 else { throw FinanceError("This sale exceeds the 400-entry journal limit.") }
        return FinanceSalePreview(gross: total, sale: next, budget: book.budget, rows: rows)
    }

    @ViewBuilder private func review(_ total: Int) -> some View {
        switch Result(catching: { try prepared(total) }) {
        case .success(let item):
            Button { preview = item } label: {
                Label("Review \(item.rows.count) journal entries", systemImage: "doc.text.magnifyingglass")
            }.accessibilityIdentifier("finance.reviewSale")
        case .failure(let issue):
            Label(issue.localizedDescription, systemImage: "exclamationmark.triangle")
                .foregroundStyle(RoomInk.darkOrange)
        }
    }

    private func invalidSelection() -> some View {
        Section {
            let price = try? sale.product.price(plan: plan, budget: book.budget)
            Text(price == 0 ? "Complimentary items create no payment. Choose a paid item." :
                    "Choose an active item or reduce the quantity to keep this sale within $999,999.99.")
        }.listRowBackground(RoomInk.blush)
    }

    private func nextSale() {
        let hour = sale.hour
        sale = FinanceSale(hour: hour)
        calculateChange = false
        tendered = 0
    }
}

private struct FinanceSalePreview: Identifiable {
    let id = UUID()
    let gross: Int
    let sale: FinanceSale
    let budget: FinanceBudget
    let rows: [FinanceEntry]
}

private struct FinanceSaleReview: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    let preview: FinanceSalePreview
    let completed: () -> Void

    var body: some View {
        FinanceEditor(title: "Review sale", action: preview.sale.pending ? "Save" : "Post", commit: commit) {
            totals()
            journal()
            if let receipt = try? preview.sale.receipt(plan: plan, budget: preview.budget) {
                ShareLink(item: receipt) { Label("Share preview", systemImage: "square.and.arrow.up") }
            }
        }
    }

    private func totals() -> some View {
        Section {
            financeAmount("Customer total", preview.gross)
            if let tendered = preview.sale.tendered {
                financeAmount("Cash received", tendered)
                financeAmount("Change", (try? preview.sale.change(preview.gross)) ?? 0)
            }
            financeAmount("Net proceeds", preview.rows.reduce(0) { $0 + $1.signed() })
        }
    }

    private func journal() -> some View {
        Section {
            ForEach(preview.rows) { item in
                VStack(alignment: .leading, spacing: 5) {
                    financeAmount(item.name, item.signed(), signed: true)
                    Text("\(item.time(plan)) · \(item.account.rawValue)").font(.caption).foregroundStyle(RoomInk.muted)
                }
            }
        } header: {
            Text(preview.sale.pending ? "Pending entries" : "Ready to post")
        } footer: {
            Text("All rows save in a single edit. To reverse later, reverse each of these entries in the journal.")
        }
    }

    private func commit() throws {
        guard book.budget == preview.budget else { throw FinanceError("Rates changed. Review the sale again.") }
        try book.recordBatch(preview.rows)
        completed()
    }
}

struct FinanceStaging: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var selection = Set<String>()
    @State private var account: FinanceAccount = .bank
    @State private var hour = -1
    @State private var confirming = false
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let available = book.availableCharges(plan)
        List {
            overview(available)
            if !available.isEmpty {
                controls(available)
                groups(available)
                settings()
                stageButton(available)
            }
            unavailable(available)
        }
        .financePage("Stage planned costs")
        .financeIssue($issue)
    }

    private func selected(_ available: [FinanceCharge]) -> [FinanceCharge] {
        available.filter { selection.contains($0.id) }
    }

    private func overview(_ available: [FinanceCharge]) -> some View {
        let rows = selected(available)
        return Section {
            financeHero("Selected costs", rows.reduce(0) { $0 + $1.amount },
                        note: "\(rows.count) of \(available.count) available · \(400 - book.ledger.count) journal slots left")
        } footer: {
            Text("Copy fixed estimates into the journal as pending entries. Check the real amounts before posting. Variable expenses and ticket fees stay in the forecast.")
        }.listRowBackground(RoomInk.night)
    }

    private func controls(_ available: [FinanceCharge]) -> some View {
        Section {
            Button("Select all available") { selection = Set(available.map(\.id)) }
            Button("Clear selection") { selection.removeAll() }.disabled(selection.isEmpty)
        }
    }

    private func groups(_ available: [FinanceCharge]) -> some View {
        ForEach(FinanceCategory.group(.costs), id: \.self) { category in
            let rows = available.filter { $0.category == category }
            if !rows.isEmpty {
                Section(category.rawValue) {
                    ForEach(rows) { item in chargeRow(item) }
                    if rows.count > 1 {
                        let group = Set(rows.map(\.id))
                        let active = group.isSubset(of: selection)
                        Button(active ? "Deselect group" : "Select group") { toggleGroup(group) }
                    }
                }
            }
        }
    }

    private func chargeRow(_ item: FinanceCharge) -> some View {
        let active = selection.contains(item.id)
        return Button { toggleGroup([item.id]) } label: {
            HStack {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                financeAmount(item.name, item.amount)
            }
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toggleGroup(_ ids: Set<String>) {
        if ids.isSubset(of: selection) { selection.subtract(ids) }
        else { selection.formUnion(ids) }
    }

    private func settings() -> some View {
        Section("Pending entries") {
            Picker("Account", selection: $account) {
                ForEach(FinanceAccount.allCases, id: \.self) { Text($0.rawValue) }
            }
            Picker("Time", selection: $hour) {
                Text("Setup").tag(-1)
                ForEach(0..<plan.durationHours, id: \.self) { index in Text(plan.clock(at: index * 4)) }
                Text("Close").tag(10)
            }
        }
    }

    private func stageButton(_ available: [FinanceCharge]) -> some View {
        let rows = selected(available)
        let cost = rows.reduce(0) { $0 + $1.amount }
        return Button("Stage \(rows.count) items") { confirming = true }
            .disabled(rows.isEmpty || rows.count + book.ledger.count > 400)
            .confirmationDialog("Add \(ClubMoney.display(cost)) in pending costs?", isPresented: $confirming) {
                Button("Add pending costs") { commit() }
            } message: { Text("Review these entries under Journal before posting.") }
    }

    @ViewBuilder private func unavailable(_ available: [FinanceCharge]) -> some View {
        let active = Set(available.map(\.id))
        let existing = FinanceCharge.options(plan, budget: book.budget).filter { !active.contains($0.id) }
        if !existing.isEmpty {
            Section {
                DisclosureGroup("Already recorded · \(existing.count)") {
                    ForEach(existing) { item in financeAmount(item.name, item.amount) }
                }
                NavigationLink("Review pending entries") {
                    FinanceJournal(plan: plan, book: $book, query: FinanceQuery(status: .pending))
                }
            } footer: {
                Text("Excludes existing entries with the same description, category and amount. Reversed entries are available again.")
            }
        }
    }

    private func commit() {
        do {
            try book.stageCharges(selection, plan: plan, account: account, hour: hour)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
