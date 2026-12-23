import SwiftUI

struct SupplyShelves: View {
    @Binding var book: SupplyBook
    let demand: SupplyDemand
    @State private var lowOnly = false
    @State private var byCost = false
    @State private var search = ""

    var body: some View {
        let shelf = book.balance
        let rows = visibleItems(on: shelf)
        List {
            adjustments(shelf)
            Section {
                Toggle("Below service target only", isOn: $lowOnly)
                Toggle("Highest value first", isOn: $byCost)
            }
            Section("On hand · exact orders") {
                if rows.isEmpty {
                    ContentUnavailableView("No matching shelves", systemImage: "magnifyingglass",
                                           description: Text("Clear the search or show all ingredients."))
                }
                ForEach(rows) { item in
                    NavigationLink {
                        SupplyShelfDetail(item: item, book: $book, demand: demand)
                    } label: {
                        stockRow(item, amount: shelf[item])
                    }
                }
            }
        }
        .supplyPage("Shelves")
        .searchable(text: $search, prompt: "Find an ingredient")
    }

    private func visibleItems(on shelf: SupplyUnits) -> [SupplyItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = SupplyItem.allCases.filter {
            (!lowOnly || shelf[$0] < demand.needed[$0]) &&
            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
        }
        return byCost ? items.sorted { shelf[$0] * $0.specification.cents > shelf[$1] * $1.specification.cents } : items
    }

    private func adjustments(_ shelf: SupplyUnits) -> some View {
        Section {
            NavigationLink {
                SupplyAdjustment(book: $book, mode: .count)
            } label: {
                Label("Enter physical count", systemImage: "checklist")
            }.accessibilityIdentifier("supply.recount")
            NavigationLink {
                SupplyAdjustment(book: $book, mode: .waste)
            } label: {
                Label("Record waste", systemImage: "trash")
            }.disabled(shelf.isEmpty).accessibilityIdentifier("supply.waste")
        } footer: {
            Text("Counts reconcile the shelf to what you found. Waste removes damaged, spilled or unused portions.")
        }.listRowBackground(RoomInk.surface)
    }

    private func stockRow(_ item: SupplyItem, amount: Int) -> some View {
        let target = demand.needed[item]
        return VStack(alignment: .leading, spacing: RoomSpace.s5) {
            LabeledContent(item.title, value: supplyMoney(amount * item.specification.cents))
                .font(.headline)
            Text(item.splitCases(amount)).font(.callout)
            if target > 0 {
                ProgressView(value: Double(min(amount, target)), total: Double(target))
                    .tint(amount < target ? RoomInk.darkOrange : RoomInk.teal)
                Text(amount < target ? "Short by \(item.measure(target - amount))" : "Covers \(item.measure(target))")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            } else {
                Text("Outside this mix").font(.footnote).foregroundStyle(RoomInk.muted)
            }
        }.padding(.vertical, RoomSpace.s6)
    }
}

private struct SupplyShelfDetail: View {
    let item: SupplyItem
    @Binding var book: SupplyBook
    let demand: SupplyDemand

    var body: some View {
        let count = book.balance[item]
        List {
            Section("Storage") {
                LabeledContent("Balance", value: item.measure(count))
                LabeledContent("Unit cost", value: supplyMoney(item.specification.cents))
                LabeledContent("Case of \(item.specification.pack)", value: supplyMoney(item.casePrice))
                LabeledContent("Storage left", value: item.measure(SupplyUnits.shelfLimit - count))
            }
            burnDown(count)
            dependencies()
            movementSummary()
        }.supplyPage(item.title)
    }

    private func burnDown(_ count: Int) -> some View {
        var running = count
        let balances = demand.hours.indices.map { index in
            running -= demand.hourSheet(index)[item]
            return running
        }
        return Section {
            ForEach(demand.forecast.hours) { slot in
                let left = balances[slot.id]
                LabeledContent(slot.clock, value: left >= 0 ? "\(left) left" : "\(abs(left)) short")
                    .foregroundStyle(left >= 0 ? RoomInk.ink : RoomInk.darkOrange)
            }
        } header: {
            Text("Projected balance")
        } footer: {
            Text("Balance after each hour assuming every order follows the original recipe.")
        }.listRowBackground(RoomInk.surface)
    }

    private func dependencies() -> some View {
        let recipes = SupplyDrink.allCases.filter { $0.recipe[item] > 0 }
        return Section("Used by") {
            ForEach(recipes) { drink in
                LabeledContent(drink.title, value: item.measure(drink.recipe[item]))
                if demand.mix.weights[drink] == nil {
                    Text("Outside the selected mix").font(.footnote).foregroundStyle(RoomInk.muted)
                }
            }
        }
    }

    private func movementSummary() -> some View {
        let flow = book.turnover(of: item)
        return Section("Journal movement") {
            LabeledContent("Opening", value: "\(book.checkpoint[item])")
            LabeledContent("Delivered", value: "+\(flow.incoming)")
            LabeledContent("Consumed", value: "−\(flow.poured)")
            LabeledContent("Waste", value: "−\(flow.lost)")
            LabeledContent("Recount changes", value: "\(flow.correction)")
            NavigationLink("Show in journal") {
                SupplyJournal(book: $book, item: item)
            }
        }
    }
}

/// Blank counts mean unchanged. An entered zero intentionally clears a shelf.
/// Waste inputs describe quantities to remove, never the closing balance.
nonisolated struct SupplyCountSheet {
    enum Mode { case count, waste }
    let mode: Mode
    let opening: SupplyUnits
    var fields: [SupplyItem: String] = [:]
    var cause: SupplyLoss = .spill

    func read(_ item: SupplyItem) throws -> Int? {
        let text = (fields[item] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.utf8.count <= 5, text.utf8.allSatisfy({ (48...57).contains($0) }),
              let n = Int(text), n <= SupplyUnits.shelfLimit else { throw SupplyProblem.quantity }
        if mode == .waste && n > opening[item] { throw SupplyProblem.unavailable }
        return n
    }

    func invalidItems() -> [SupplyItem] {
        SupplyItem.allCases.filter { item in
            do { _ = try read(item); return false }
            catch { return true }
        }
    }

    func changes() throws -> SupplyUnits {
        var delta: SupplyUnits = [:]
        for item in SupplyItem.allCases {
            guard let count = try read(item) else { continue }
            delta[item] = mode == .count ? count - opening[item] : -count
        }
        return delta
    }

    mutating func addCase(to item: SupplyItem) {
        let current = (try? read(item)) ?? (mode == .count ? opening[item] : 0)
        let limit = mode == .count ? SupplyUnits.shelfLimit : opening[item]
        fields[item] = String(min(limit, current + item.specification.pack))
    }

    func applied(to book: SupplyBook) throws -> SupplyBook {
        guard opening == book.balance else { throw SupplyProblem.stale }
        let delta = try changes()
        var copy = book
        switch mode {
        case .count:
            var updated = opening
            updated.add(delta)
            try copy.recount(from: opening, to: updated)
        case .waste:
            var lost: SupplyUnits = [:]
            lost.add(delta, times: -1)
            try copy.discard(lost, reason: cause)
        }
        return copy
    }
}

private struct SupplyAdjustment: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var book: SupplyBook
    @State private var sheet: SupplyCountSheet
    @State private var confirm = false
    @State private var issue: String?
    @FocusState private var activeField: SupplyItem?

    init(book: Binding<SupplyBook>, mode: SupplyCountSheet.Mode) {
        _book = book
        _sheet = State(initialValue: SupplyCountSheet(mode: mode, opening: book.wrappedValue.balance))
    }

    var body: some View {
        let counting = sheet.mode == .count
        List {
            Section {
                if !counting {
                    Picker("Reason", selection: $sheet.cause) {
                        ForEach(SupplyLoss.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                Text(counting
                     ? "Enter the new total in portions. Leave untouched shelves blank. Zero clears a shelf."
                     : "Enter only the portions to deduct. You can remove at most the quantity on hand.")
                    .foregroundStyle(RoomInk.muted).font(.callout)
            }
            Section("Portions") {
                ForEach(counting ? SupplyItem.allCases : sheet.opening.items) { item in
                    field(item)
                }
            }
            check()
        }
        .supplyPage(counting ? "Physical count" : "Waste")
        .supplyIssue($issue)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .keyboard) { Button("Done") { activeField = nil } }
        }
        .confirmationDialog("Update practice shelves?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Post changes", action: commit)
        } message: { Text((try? sheet.changes().summary()) ?? "Check the entered amounts.") }
    }

    private func input(for item: SupplyItem) -> Binding<String> {
        Binding(get: { sheet.fields[item] ?? "" }, set: { text in
            // A cleared field restores the untouched shelf, even for an
            // existing positive count. An explicit "0" remains an edit.
            sheet.fields[item] = text.isEmpty ? nil : text
        })
    }

    private func field(_ item: SupplyItem) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s6) {
            Text(item.title).font(.headline)
            Text("On hand · \(item.measure(sheet.opening[item]))")
                .font(.footnote).foregroundStyle(RoomInk.muted)
            HStack {
                TextField("Portions", text: input(for: item))
                    .textFieldStyle(.roundedBorder)
                    .focused($activeField, equals: item)
                    .keyboardType(.numberPad)
                    .accessibilityLabel(item.title + " portions")
                    .accessibilityIdentifier("supply.count." + item.rawValue)
                Button("+\(item.specification.pack)") { sheet.addCase(to: item) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Add up to one case of " + item.title)
            }
        }
    }

    @ViewBuilder private func check() -> some View {
        if let changes = try? sheet.changes() {
            if !changes.isEmpty {
                Section("Review amounts") {
                    ForEach(changes.items) { item in
                        let before = sheet.opening[item]
                        LabeledContent(item.title, value: "\(before) → \(before + changes[item])")
                    }
                    LabeledContent("Value change", value: supplyMoney(changes.cost()))
                    Button("Review adjustment") { activeField = nil; confirm = true }
                        .accessibilityIdentifier("supply.adjust")
                }
            }
        } else {
            Section("Check the amount") {
                ForEach(sheet.invalidItems()) { item in
                    let limit = sheet.mode == .waste ? sheet.opening[item] : SupplyUnits.shelfLimit
                    Text("\(item.title) needs a whole number between 0 and \(limit).")
                        .foregroundStyle(RoomInk.destructive)
                }
            }
        }
    }

    private func commit() {
        do {
            let saved = try $book.postStockChange { $0 = try sheet.applied(to: $0) }
            if saved { dismiss() }
        } catch { issue = error.localizedDescription }
    }
}
