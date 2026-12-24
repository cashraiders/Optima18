import SwiftUI

struct FinancePricing: View {
    let plan: RoomtonePlan
    @Binding var budget: FinanceBudget
    @State private var rates = false
    @State private var tier: FinanceTier?
    @State private var extra: FinanceExtra?
    @State private var resetting = false

    var body: some View {
        let report = FinanceForecast(plan: plan, budget: budget)
        List {
            prices(report)
            ticketTiers(report)
            budgetItems(report)
            tools(report)
        }
        .financePage("Prices & budget")
        .toolbar { EditButton() }
        .sheet(isPresented: $rates) {
            FinanceRates(plan: plan, budget: $budget)
        }
        .sheet(item: $tier) { item in
            FinanceTierEditor(report: report, budget: $budget, draft: item)
        }
        .sheet(item: $extra) { item in
            FinanceExtraEditor(report: report, budget: $budget, draft: item)
        }
        .confirmationDialog("Restore the night’s base pricing and costs?", isPresented: $resetting) {
            Button("Restore base budget", role: .destructive) { budget = FinanceBudget() }
        } message: { Text("Removes custom rates, tiers, extra items and net target. Saved budgets and journal entries stay intact.") }
    }

    private func prices(_ report: FinanceForecast) -> some View {
        Section {
            financeHero("Projected net", report.totals.net,
                        note: "\(ClubMoney.display(report.model.net * 100)) with the night’s base rates")
            financeAmount("Walk-up", budget.doorPrice)
            financeAmount("Per bar serve", budget.barRate(plan))
            LabeledContent("Ticket fee", value: "\(budget.feePercent)%")
            financeAmount("Net target", budget.target)
            Button("Edit rates & target") { rates = true }.accessibilityIdentifier("finance.rates")
        }.listRowBackground(RoomInk.night)
    }

    private func ticketTiers(_ report: FinanceForecast) -> some View {
        Section {
            ForEach(budget.tiers) { item in
                Button { tier = item } label: { tierLabel(item) }
            }
            .onMove { from, to in budget.tiers.move(fromOffsets: from, toOffset: to) }
            .onDelete { indexes in budget.tiers.remove(atOffsets: indexes) }
            if let walkUp = report.batches.last {
                LabeledContent("Walk-up", value: "\(walkUp.sold) admissions")
            }
            Button { tier = FinanceTier(price: budget.doorPrice) } label: {
                Label("Add ticket tier", systemImage: "plus")
            }.disabled(budget.tiers.count >= 12).accessibilityIdentifier("finance.tier")
        } header: { Text("Entry order") }
        footer: {
            Text("Tiers fill from the top. Use Edit to reorder or remove them. Set a 100% discount for complimentary places.")
        }
    }

    private func tierLabel(_ item: FinanceTier) -> some View {
        let price = ClubMoney.display(item.unitPrice())
        let note = item.discount == 0 ? "" : " · \(item.discount)% off"
        return financeLabel(item.name, "\(item.quantity) × \(price)\(note)", "ticket")
    }

    private func budgetItems(_ report: FinanceForecast) -> some View {
        Section {
            ForEach(budget.extras) { item in
                Button { extra = item } label: { extraLabel(item, report) }
            }.onDelete { indexes in budget.extras.remove(atOffsets: indexes) }
            Button { extra = FinanceExtra() } label: {
                Label("Add income or cost", systemImage: "plus")
            }.disabled(budget.extras.count >= 36).accessibilityIdentifier("finance.extra")
        } header: { Text("Additional items") }
        footer: {
            Text("Crew, artists, production, tickets and bar sales already come from the plan. Add only amounts outside those figures.")
        }
    }

    private func extraLabel(_ item: FinanceExtra, _ report: FinanceForecast) -> some View {
        let total = report.amount(item)
        return LabeledContent {
            Text(ClubMoney.display(total)).foregroundStyle(total < 0 ? RoomInk.destructive : RoomInk.teal)
        } label: {
            financeLabel(item.name, "\(item.category.rawValue) · \(item.basis.rawValue)", item.category.symbol())
        }
    }

    private func tools(_ report: FinanceForecast) -> some View {
        let flyer = FinanceReport(plan: plan, book: FinanceBook(budget: budget)).ticketSheet(report)
        return Section {
            ShareLink(item: flyer) { Label("Share door prices", systemImage: "square.and.arrow.up") }
            NavigationLink("View forecast") { FinanceBreakdown(report: report) }
            Button("Restore base budget", role: .destructive) { resetting = true }.disabled(budget == FinanceBudget())
        }
    }
}

private struct FinanceRates: View {
    let plan: RoomtonePlan
    @Binding var budget: FinanceBudget
    @State private var draft: FinanceBudget
    @State private var override: Bool
    @State private var barPrice: Int

    init(plan: RoomtonePlan, budget: Binding<FinanceBudget>) {
        self.plan = plan
        self._budget = budget
        let source = budget.wrappedValue
        self._draft = State(initialValue: source)
        self._override = State(initialValue: source.barPrice != nil)
        self._barPrice = State(initialValue: source.barRate(plan))
    }

    var body: some View {
        FinanceEditor(title: "Rates & target", commit: commit) {
            ticketFields()
            barFields()
            Section("Goal") { FinanceAmount("Net target", $draft.target) }
            if let preview = try? candidate() {
                let report = FinanceForecast(plan: plan, budget: preview)
                Section("Preview") { financeTotals(report.totals) }
            }
        }
    }

    private func ticketFields() -> some View {
        Section {
            FinanceAmount("Walk-up", $draft.doorPrice)
            Stepper("Ticket fee · \(draft.feePercent)%", value: $draft.feePercent, in: 0...100)
        } footer: {
            Text("The fee applies to each ticket after any discount. Walk-up pricing follows all reserved tiers.")
        }
    }

    private func barFields() -> some View {
        Section {
            Toggle("Custom bar rate", isOn: $override)
            if override { FinanceAmount("Per serve", $barPrice) }
            else { financeAmount(plan.bar.title, plan.bar.grossPerServe * 100) }
        } footer: { Text("A custom rate stays fixed if the menu changes.") }
    }

    private func candidate() throws -> FinanceBudget {
        var next = draft
        next.barPrice = override ? barPrice : nil
        try next.validate()
        return next
    }

    private func commit() throws {
        var next = budget
        let values = try candidate()
        next.doorPrice = values.doorPrice
        next.barPrice = values.barPrice
        next.feePercent = values.feePercent
        next.target = values.target
        budget = next
    }
}

private struct FinanceTierEditor: View {
    let report: FinanceForecast
    @Binding var budget: FinanceBudget
    @State var draft: FinanceTier

    var body: some View {
        FinanceEditor(title: "Ticket tier", commit: commit) {
            Section {
                TextField("Tier name", text: $draft.name)
                FinanceAmount("List price", $draft.price)
                quantityControl()
                Stepper("Discount · \(draft.discount)%", value: $draft.discount, in: 0...100)
            }
            shortcuts()
            if draft.price >= 0 {
                Section("At the door") { financeAmount("Price after discount", draft.unitPrice()) }
                if let info = preview() { batch(info) }
            }
        }
    }

    private func quantityControl() -> some View {
        VStack {
            Stepper("Places · \(draft.quantity)", value: $draft.quantity, in: 1...1_200)
            Slider(value: Binding(get: { Double(draft.quantity) },
                                  set: { draft.quantity = Int($0) }), in: 1...1_200, step: 1)
                .accessibilityLabel("Tier size")
        }
    }

    private func shortcuts() -> some View {
        Section("Quick settings") {
            Button("Complimentary") { draft.discount = 100 }
            Button("Match walk-up") { draft.price = budget.doorPrice; draft.discount = 0 }
            Button("Use remaining admissions") { draft.quantity = remaining() }
        }
    }

    private func remaining() -> Int {
        let before = budget.tiers.prefix { $0.id != draft.id }
        return max(1, min(1_200, report.guests - before.reduce(0) { $0 + $1.quantity }))
    }

    private func preview() -> FinanceBatch? {
        var next = budget
        guard (try? next.save(draft)) != nil, let index = next.tiers.firstIndex(where: { $0.id == draft.id }) else { return nil }
        return next.tickets(count: report.guests)[index]
    }

    private func batch(_ item: FinanceBatch) -> some View {
        Section("Projected tier") {
            LabeledContent("Sold", value: "\(item.sold) of \(draft.quantity)")
            financeAmount("Discounts", item.savings)
            financeAmount("Fees", item.fees)
            financeAmount("After fees", item.gross - item.fees)
        }
    }

    private func commit() throws {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try budget.save(draft)
    }
}

private struct FinanceExtraEditor: View {
    let report: FinanceForecast
    @Binding var budget: FinanceBudget
    @State var draft: FinanceExtra

    var body: some View {
        FinanceEditor(title: "Budget item", commit: commit) {
            Section {
                TextField("Item name", text: $draft.name)
                categories()
                Picker("Apply", selection: $draft.basis) {
                    ForEach(FinanceExtra.Basis.allCases, id: \.self) { Text($0.rawValue) }
                }
                FinanceAmount("Rate", $draft.rate)
            }
            if draft.rate > 0 { estimate() }
        }
    }

    private func categories() -> some View {
        Picker("Category", selection: $draft.category) {
            ForEach([FinanceCategory.Kind.sales, .costs], id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(FinanceCategory.group(group), id: \.self) { item in
                        Label(item.rawValue, systemImage: item.symbol()).tag(item)
                    }
                }
            }
        }
    }

    private func estimate() -> some View {
        let count = draft.units(guests: report.guests, serves: report.model.barServes, hours: report.plan.durationHours)
        let old = budget.extras.first(where: { $0.id == draft.id }).map(report.amount) ?? 0
        let total = report.amount(draft)
        return Section("Projected effect") {
            financeAmount("\(count) × \(ClubMoney.display(draft.rate))", total, signed: true)
            financeAmount("Revised net", report.totals.net - old + total, signed: true)
        }
    }

    private func commit() throws {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try budget.save(draft)
    }
}
