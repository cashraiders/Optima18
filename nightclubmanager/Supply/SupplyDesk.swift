import SwiftUI

extension Binding where Value == SupplyBook {
    /// The operations store commits synchronously and raises a shared warning
    /// on disk failure. Preserve a local editor until its write is visible.
    @MainActor func postStockChange(_ action: (inout SupplyBook) throws -> Void) rethrows -> Bool {
        var proposed = wrappedValue
        try action(&proposed)
        guard proposed != wrappedValue else { return false }
        wrappedValue = proposed
        return wrappedValue == proposed
    }
}

/// The rehearsal room owns virtual shelves. Only the aggregate cap, service
/// style and a chosen crew size can be proposed to the main night plan.
struct SupplyDesk: View {
    @Binding var book: SupplyBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void

    var body: some View {
        let demand = book.demand(for: plan)
        let service = SupplyService(demand: demand, opening: book.balance)
        List {
            overview(service)
            setup(demand)
            stockActions(demand, service: service)
            records()
        }
        .supplyPage("Bar stock")
        .accessibilityIdentifier("supply.desk")
    }

    private func overview(_ service: SupplyService) -> some View {
        Section {
            VStack(alignment: .leading, spacing: RoomSpace.s10) {
                RoomCaption(title: plan.title, color: RoomInk.darkOrange)
                Text("\(service.filled) of \(service.demand.forecast.barServes) serves")
                    .font(.roomDisplay(29)).foregroundStyle(RoomInk.ink)
                ProgressView(value: Double(service.filled), total: Double(max(1, service.demand.forecast.barServes)))
                    .tint(RoomInk.teal)
                Text(book.balance.isEmpty
                     ? "Your practice shelves are empty. Plan a delivery or enter a shelf count to begin."
                     : service.guidance())
                    .font(.callout).foregroundStyle(RoomInk.muted)
            }
            .padding(.vertical, RoomSpace.s8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("supply.coverage")
            LabeledContent("Desk limit", value: "\(plan.stock) serves")
            LabeledContent("Shelf value", value: supplyMoney(book.balance.cost()))
        } footer: {
            Text("Forecast based on what the team could serve with a full bar. Your practice stock is separate from the live shift. All costs are simulated.")
        }
        .listRowBackground(RoomInk.surface)
    }

    private func setup(_ demand: SupplyDemand) -> some View {
        Section("Service plan") {
            Picker("Menu", selection: $book.selected) {
                Text("Follow desk · " + plan.bar.title).tag(nil as RoomtoneBar?)
                ForEach(RoomtoneBar.allCases) { style in
                    Text(style.title).tag(Optional(style))
                }
            }
            .accessibilityIdentifier("supply.menu")
            NavigationLink {
                SupplyMenuEditor(book: $book, demand: demand)
            } label: {
                Label("Drink mix · \(demand.mix.drinks.count) recipes", systemImage: "slider.horizontal.3")
            }
            NavigationLink {
                SupplyPrep(demand: demand, shelf: book.balance)
            } label: {
                Label("Hourly prep sheet", systemImage: "clock")
            }
        }
        .listRowBackground(RoomInk.surface)
    }

    private func stockActions(_ demand: SupplyDemand, service: SupplyService) -> some View {
        Section("Practice floor") {
            NavigationLink {
                SupplyDelivery(book: $book, demand: demand)
            } label: {
                Label("Plan delivery", systemImage: "shippingbox")
            }.accessibilityIdentifier("supply.delivery")
            NavigationLink {
                SupplyShelves(book: $book, demand: demand)
            } label: {
                Label("Count & adjust shelves", systemImage: "list.clipboard")
            }.accessibilityIdentifier("supply.shelves")
            NavigationLink {
                SupplyPractice(book: $book, service: service, plan: plan)
            } label: {
                Label("Practice service", systemImage: "cup.and.saucer")
            }.accessibilityIdentifier("supply.practice")
            NavigationLink {
                SupplyOptions(book: book, plan: plan, propose: propose)
            } label: {
                Label("Compare menus & crew", systemImage: "chart.bar.xaxis")
            }.accessibilityIdentifier("supply.options")
            proposal(service.coverage())
        }
        .listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func proposal(_ offer: SupplyCoverage) -> some View {
        if offer.eligible, offer.plan != plan {
            Button { propose(offer.plan) } label: {
                Label("Review desk limit · \(offer.plan.stock) serves", systemImage: "arrow.up.right.square")
            }.accessibilityIdentifier("supply.propose")
        } else {
            Text(offer.eligible ? "The desk already matches this service." : offer.summary())
                .foregroundStyle(RoomInk.muted).font(.footnote)
        }
    }

    private func records() -> some View {
        Section("Records") {
            NavigationLink {
                SupplyJournal(book: $book)
            } label: {
                Label("Stock journal", systemImage: "book.closed")
            }.accessibilityIdentifier("supply.journal")
            NavigationLink {
                SupplyTrends(book: book)
            } label: {
                Label("Use & waste", systemImage: "chart.xyaxis.line")
            }
        }.listRowBackground(RoomInk.surface)
    }
}

extension View {
    func supplyPage(_ title: String) -> some View {
        self.navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(RoomPaper())
            .tint(RoomInk.darkOrange)
            .listStyle(.insetGrouped)
    }

    func supplyIssue(_ message: Binding<String?>) -> some View {
        let visible = Binding(get: { message.wrappedValue != nil },
                              set: { if !$0 { message.wrappedValue = nil } })
        return self.alert("Check bar stock", isPresented: visible, presenting: message.wrappedValue) { _ in
            Button("OK", role: .cancel) { message.wrappedValue = nil }
        } message: { detail in Text(detail) }
    }
}

private struct SupplyMenuEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var book: SupplyBook
    let demand: SupplyDemand
    @State private var draft: SupplyMix
    @State private var notice: String?

    init(book: Binding<SupplyBook>, demand: SupplyDemand) {
        _book = book
        self.demand = demand
        _draft = State(initialValue: demand.mix)
    }

    var body: some View {
        let updated = SupplyDemand(plan: demand.plan, mix: draft)
        List {
            mixCost(updated)
            weights(updated)
            swaps()
            Section {
                Button("Use house mix") { draft = .standard(demand.plan.bar) }
                    .disabled(draft == .standard(demand.plan.bar))
                Button("Save drink mix", action: commit)
                    .disabled(draft == demand.mix)
                    .accessibilityIdentifier("supply.saveMix")
            }
        }
        .supplyPage("Drink mix")
        .supplyIssue($notice)
    }

    private func mixCost(_ updated: SupplyDemand) -> some View {
        Section {
            LabeledContent("Average portion cost", value: supplyMoney(draft.averageCost()))
            LabeledContent("Full service", value: supplyMoney(updated.needed.cost()))
            LabeledContent("Original mix", value: supplyMoney(demand.needed.cost()))
        } header: {
            Text(demand.plan.bar.title)
        } footer: {
            Text("The weight is a share of the repeating order mix. Set it to zero to remove a drink. Each menu keeps its own mix.")
        }.listRowBackground(RoomInk.surface)
    }

    private func weight(_ drink: SupplyDrink) -> Binding<Int> {
        Binding(get: { draft.weights[drink] ?? 0 },
                set: { draft.setWeight($0, for: drink) })
    }

    private func weights(_ updated: SupplyDemand) -> some View {
        let counts = SupplyDemand.counts(0..<updated.forecast.barServes, pattern: updated.pattern)
        return Section("Recipes") {
            ForEach(SupplyDrink.allCases) { drink in
                VStack(alignment: .leading, spacing: RoomSpace.s6) {
                    NavigationLink {
                        SupplyRecipe(drink: drink, servings: counts[drink] ?? 0, shelf: book.balance)
                    } label: {
                        Text(drink.title).font(.headline)
                    }
                    let minimum = draft.drinks == [drink] ? 1 : 0
                    Stepper(value: weight(drink), in: minimum...10) {
                        Text("Weight \(draft.weights[drink] ?? 0) · \(counts[drink] ?? 0) orders").font(.callout)
                    }.accessibilityIdentifier("supply.weight." + drink.rawValue)
                }.padding(.vertical, RoomSpace.s5)
            }
        }
    }

    private func swaps() -> some View {
        Section("If a drink runs out") {
            Picker("Replacements", selection: $draft.fallback) {
                ForEach(SupplyFallback.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if draft.fallback != .none {
                ForEach(draft.drinks) { drink in
                    let alternatives = draft.alternatives(for: drink).dropFirst().map(\.title)
                    LabeledContent(drink.title, value: alternatives.isEmpty ? "No alternative" : alternatives.joined(separator: " → "))
                        .font(.footnote)
                }
            }
        }
    }

    private func commit() {
        do {
            guard book.menu(for: demand.plan.bar) == demand.mix else { throw SupplyProblem.stale }
            let saved = try $book.postStockChange { try $0.save(draft, for: demand.plan.bar) }
            if saved { dismiss() }
        } catch { notice = error.localizedDescription }
    }
}

private struct SupplyRecipe: View {
    let drink: SupplyDrink
    let servings: Int
    let shelf: SupplyUnits
    @State private var batch: Int = 10

    var body: some View {
        let requested = drink.batch(batch)
        List {
            Section("Single drink") {
                ForEach(drink.recipe.items) { item in
                    LabeledContent(item.title, value: item.measure(drink.recipe[item]))
                }
                LabeledContent("Cost", value: supplyMoney(drink.recipe.cost()))
            }
            batchSize()
            batchCosts(requested)
        }
        .supplyPage(drink.title)
    }

    private func batchSize() -> some View {
        let capacity = shelf.capacity(for: drink.recipe)
        return Section {
            Stepper("Batch of \(batch)", value: $batch, in: 1...3000)
            if servings > 0 {
                Button("Set to demand · \(servings)") { batch = servings }
            }
            if capacity > 0 {
                Button("Use available stock · \(min(capacity, 3000))") { batch = min(capacity, 3000) }
            }
        } header: {
            Text("Batch calculator")
        } footer: {
            Text("Up to \(capacity) using all stock for this recipe. Limited by " +
                 drink.limits(in: shelf).map(\.title).joined(separator: ", ").lowercased() + ".")
        }
    }

    private func batchCosts(_ need: SupplyUnits) -> some View {
        let short = shelf.shortfall(against: need)
        return Section {
            ForEach(need.items) { item in
                VStack(alignment: .leading) {
                    LabeledContent(item.title, value: item.measure(need[item]))
                    if short[item] > 0 {
                        Text("Short by \(item.measure(short[item]))").font(.caption).foregroundStyle(RoomInk.darkOrange)
                    }
                }
            }
            LabeledContent("Batch cost", value: supplyMoney(need.cost()))
            LabeledContent("Extra cases", value: supplyMoney(short.caseOrder().unpacked().cost()))
        } header: { Text("Ingredients for \(batch)") }
    }
}

private struct SupplyOptions: View {
    let book: SupplyBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var byCrew = false
    @State private var byReturn = false

    var body: some View {
        let demand = book.demand(for: plan)
        let rows = ranking(demand)
        List {
            Section {
                Picker("Compare", selection: $byCrew) {
                    Text("Menus").tag(false)
                    Text("Bar crew").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Rank by bar return", isOn: $byReturn)
            } footer: {
                Text("Return covers simulated drinks less ingredients and bar wages. Desk margin uses its standard room model and the proposed serve limit.")
            }
            Section(byCrew ? demand.plan.bar.title : "\(plan.barCrew) bar crew") {
                ForEach(rows.indices, id: \.self) { index in
                    option(rows[index])
                }
            }
        }
        .supplyPage("Service options")
    }

    private func ranking(_ demand: SupplyDemand) -> [SupplyCoverage] {
        let rows = byCrew ? demand.staffingOptions(shelf: book.balance) : book.menuOptions(for: plan)
        return byReturn ? rows.sorted { $0.estimatedReturn() > $1.estimatedReturn() } : rows
    }

    private func option(_ coverage: SupplyCoverage) -> some View {
        let candidate = coverage.plan
        return VStack(alignment: .leading, spacing: RoomSpace.s8) {
            Text(byCrew ? "\(candidate.barCrew) on bar" : candidate.bar.title)
                .font(.headline).foregroundStyle(RoomInk.teal)
            LabeledContent("Filled", value: "\(candidate.stock) of \(coverage.target)")
            LabeledContent("Bar return", value: supplyMoney(coverage.estimatedReturn()))
            if let margin = coverage.deskMargin() {
                LabeledContent("Desk margin", value: supplyMoney(margin * 100))
            }
            Text(coverage.summary()).font(.footnote).foregroundStyle(RoomInk.muted)
            if coverage.eligible {
                Button(candidate == plan ? "Current desk plan" : "Review this setup") { propose(candidate) }
                    .disabled(candidate == plan)
                    .frame(minHeight: 44)
            }
        }.padding(.vertical, RoomSpace.s6)
    }
}
