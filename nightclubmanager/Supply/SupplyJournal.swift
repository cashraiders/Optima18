import SwiftUI

struct SupplyJournal: View {
    @Binding var book: SupplyBook
    @State private var item: SupplyItem?
    @State private var kind: SupplyActivity?
    @State private var search = ""

    init(book: Binding<SupplyBook>, item: SupplyItem? = nil) {
        _book = book
        _item = State(initialValue: item)
    }

    var body: some View {
        let lines = book.activity(for: item, kind: kind, text: search)
        List {
            filters()
            if lines.isEmpty { emptyResult() }
            else {
                summary(of: lines)
                Section("Newest first") {
                    ForEach(lines) { entry in
                        NavigationLink {
                            SupplyEntryDetail(book: $book, entry: entry)
                        } label: {
                            transaction(entry)
                        }
                    }
                }
            }
        }
        .supplyPage("Stock journal")
        .searchable(text: $search, prompt: "Night, ingredient or reason")
        .toolbar {
            if !book.entries.isEmpty {
                ShareLink(item: book.ledgerBrief()) {
                    Label("Share full journal", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private func filters() -> some View {
        Section {
            Picker("Shelf", selection: $item) {
                Text("All").tag(nil as SupplyItem?)
                ForEach(SupplyItem.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Picker("Activity", selection: $kind) {
                Text("All").tag(nil as SupplyActivity?)
                ForEach(SupplyActivity.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
        } footer: {
            Text("The last \(SupplyBook.historyLimit) movements are kept. Earlier changes carry forward in the opening balance.")
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func emptyResult() -> some View {
        if book.entries.isEmpty {
            ContentUnavailableView("No movement yet", systemImage: "shippingbox",
                                   description: Text("Receive a delivery or record a physical count first."))
        } else {
            Section {
                Button("Clear filters") {
                    item = nil
                    kind = nil
                    search = ""
                }
            } header: { Text("No matching movements") }
        }
    }

    private func summary(of lines: [SupplyEntry]) -> some View {
        let dollars = lines.reduce(0) { total, line in
            if let item { return total + line.delta[item] * item.specification.cents }
            return total + line.delta.cost()
        }
        return Section("\(lines.count) matching movements") {
            if let item {
                LabeledContent("Portion change", value: "\(lines.reduce(0) { $0 + $1.delta[item] })")
            }
            LabeledContent("Net stock value change", value: supplyMoney(dollars))
        }
    }

    private func transaction(_ entry: SupplyEntry) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            RoomCaption(title: entry.activity.rawValue, color: RoomInk.darkOrange)
            Text(entry.title()).font(.headline)
            if let item { Text(entry.changeLabel(for: item)).foregroundStyle(RoomInk.teal) }
            else { Text(supplyMoney(entry.delta.cost())).foregroundStyle(RoomInk.teal) }
            Text(entry.date.formatted(RoomClock.recorded)).font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, RoomSpace.s5)
    }
}

private struct SupplyEntryDetail: View {
    @Binding var book: SupplyBook
    let entry: SupplyEntry
    @State private var replay: SupplyService?
    @State private var issue: String?
    @State private var confirm = false
    @State private var received = false

    var body: some View {
        List {
            if let opening = try? book.priorBalance(for: entry) {
                balances(opening: opening)
                if let ticket = entry.ticket { receipt(ticket, opening: opening) }
                if entry.activity == .receipt { restock() }
            } else {
                ContentUnavailableView("Entry no longer available", systemImage: "clock.arrow.circlepath",
                                       description: Text("Go back to the journal to see recent stock movements."))
            }
        }
        .supplyPage(entry.activity.rawValue)
        .supplyIssue($issue)
        .confirmationDialog("Update bar stock?", isPresented: $confirm, titleVisibility: .visible) {
            if let ticket = entry.ticket {
                Button("Restore " + ticket.plan.bar.title) { restore(ticket) }
            } else {
                Button("Receive cases", action: repeatOrder)
            }
        } message: {
            Text(entry.ticket == nil
                 ? "Add the same cases again for \(supplyMoney(entry.delta.cost()))."
                 : "Replace this style’s current mix and select it for practice. Stock stays unchanged.")
        }
    }

    private func balances(opening: SupplyUnits) -> some View {
        Section {
            Text(entry.title()).font(.headline)
            ForEach(entry.delta.items) { item in
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    LabeledContent(item.title, value: entry.changeLabel(for: item))
                    Text("\(opening[item]) → \(opening[item] + entry.delta[item])")
                        .foregroundStyle(RoomInk.muted).font(.footnote)
                }
            }
            LabeledContent("Value change", value: supplyMoney(entry.delta.cost()))
        } header: { Text(entry.date.formatted(RoomClock.recorded)) }
    }

    private func receipt(_ ticket: SupplyTicket, opening: SupplyUnits) -> some View {
        let current = book.selected == ticket.plan.bar && book.menu(for: ticket.plan.bar) == ticket.mix
        return Group {
            Section(ticket.plan.bar.title) {
                Text(ticket.scorecard())
                Button(current ? "Already selected" : "Restore this drink mix") { confirm = true }
                    .disabled(current)
                if replay == nil {
                    Button("Rebuild hourly report") {
                        do { replay = try ticket.replay(from: opening) }
                        catch { issue = error.localizedDescription }
                    }
                }
            }
            if let replay { SupplyReadout(service: replay) }
        }
    }

    private func restore(_ ticket: SupplyTicket) {
        do {
            _ = try $book.postStockChange { try $0.restoreMenu(ticket) }
        } catch { issue = error.localizedDescription }
    }

    private func restock() -> some View {
        let order = SupplyOrder(cases: entry.delta.caseOrder())
        return Section("Repeat delivery") {
            ForEach(order.cases.items) { item in
                LabeledContent(item.title, value: item.splitCases(entry.delta[item]))
            }
            LabeledContent("Current limit", value: supplyMoney(book.budget * 100))
            Button(received ? "Delivery recorded" : "Repeat delivery") {
                do {
                    try order.check(at: book.balance, budget: book.budget)
                    confirm = true
                } catch { issue = error.localizedDescription }
            }.disabled(received)
        }
    }

    private func repeatOrder() {
        do {
            received = try $book.postStockChange { try $0.receive(SupplyOrder(cases: entry.delta.caseOrder())) }
        } catch { issue = error.localizedDescription }
    }
}

nonisolated struct SupplyPerformance: Sendable {
    let style: RoomtoneBar
    let takes: Int
    let filled: Int
    let missed: Int
    let switched: Int
    let costs: Int
    var exact: Int { filled - switched }
    var proceeds: Int { style.grossPerServe * filled * 100 - costs }

    static func grouped(_ entries: [SupplyEntry]) -> [Self] {
        RoomtoneBar.allCases.compactMap { style in
            let rows = entries.filter { $0.ticket?.plan.bar == style }
            guard !rows.isEmpty else { return nil }
            let tickets = rows.compactMap(\.ticket)
            return Self(style: style, takes: rows.count,
                        filled: tickets.reduce(0) { $0 + $1.filled },
                        missed: tickets.reduce(0) { $0 + $1.missed },
                        switched: tickets.reduce(0) { $0 + $1.swaps },
                        costs: rows.reduce(0) { $0 - $1.delta.cost() })
        }
    }

    func narrative() -> String {
        if missed > 0 { return "\(missed) missed orders. Check this menu’s prep sheet against current shelves." }
        if switched > 0 { return "\(switched) substitutions. Compare with exact orders only to see missing stock." }
        return "Every request was filled with the selected recipe."
    }
}

struct SupplyTrends: View {
    let book: SupplyBook
    @State private var sample = 5
    @State private var rankedByAverage = false

    var body: some View {
        let practices = book.activity(kind: .service)
        List {
            if book.entries.isEmpty {
                ContentUnavailableView("No movements yet", systemImage: "chart.bar",
                                       description: Text("Record a delivery or an adjustment to start tracking costs."))
            } else {
                valueBridge()
                lossSummary()
                if !practices.isEmpty {
                    performance(practices)
                    byStyle(practices)
                    favorites()
                    averageUse(practices)
                }
            }
        }
        .supplyPage("Use & waste")
    }

    private func valueBridge() -> some View {
        Section {
            LabeledContent("Opening", value: supplyMoney(book.checkpoint.cost()))
            LabeledContent("Deliveries", value: supplyMoney(book.spending(by: .receipt)))
            LabeledContent("Count changes", value: supplyMoney(book.spending(by: .count)))
            LabeledContent("Served", value: supplyMoney(-book.spending(by: .service)))
            LabeledContent("Lost", value: supplyMoney(-book.spending(by: .waste)))
            LabeledContent("Current", value: supplyMoney(book.balance.cost()))
                .foregroundStyle(RoomInk.teal)
        } header: {
            Text("Shelf value")
        } footer: {
            Text("Based on the \(book.entries.count) movements in the journal. Earlier changes are included in opening value.")
        }.listRowBackground(RoomInk.surface)
    }

    private func lossSummary() -> some View {
        let causes = book.wasteByCause()
        let total = book.spending(by: .waste)
        return Section("Waste by reason") {
            if causes.isEmpty { Text("No waste recorded.").foregroundStyle(RoomInk.muted) }
            ForEach(causes, id: \.0) { cause, amount in
                VStack {
                    LabeledContent(cause.rawValue, value: supplyMoney(amount))
                    ProgressView(value: Double(amount), total: Double(max(1, total)))
                }
            }
        }
    }

    private func performance(_ practices: [SupplyEntry]) -> some View {
        Section {
            if let fill = book.weightedFill() {
                LabeledContent("Order fill", value: "\(fill)%")
            }
            LabeledContent("After supplies & waste", value: supplyMoney(book.netAfterLosses()))
            if let newest = practices.first?.ticket, let previous = practices.dropFirst().first?.ticket {
                let score = newest.filled - previous.filled
                let direction = score >= 0 ? "+" : ""
                Text("\(direction)\(score) serves in the latest practice compared with the previous one.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
            }
        } header: { Text("\(practices.count) practices") }
        footer: { Text("Virtual bar contribution before payroll. Live shift reports stay separate.") }
    }

    private func byStyle(_ practices: [SupplyEntry]) -> some View {
        let styles = SupplyPerformance.grouped(practices)
        let ranking = styles.sorted { lhs, rhs in
            rankedByAverage ? lhs.proceeds * rhs.takes > rhs.proceeds * lhs.takes : lhs.proceeds > rhs.proceeds
        }
        return Section("Menu returns") {
            Toggle("Compare per practice", isOn: $rankedByAverage)
            ForEach(ranking, id: \.style) { group in
                let cents = rankedByAverage ? group.proceeds / group.takes : group.proceeds
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    LabeledContent(group.style.title, value: supplyMoney(cents)).font(.headline)
                    Text("\(group.takes) runs · \(group.exact) exact · \(group.filled) served")
                    Text(group.narrative()).foregroundStyle(RoomInk.muted)
                }.font(.footnote)
            }
        }
    }

    private func favorites() -> some View {
        let rows = book.popularDrinks()
        let total = rows.reduce(0) { $0 + $1.1 }
        return Section("Drinks poured") {
            ForEach(rows, id: \.0) { drink, amount in
                LabeledContent(drink.title, value: "\(amount) · \(100 * amount / max(1, total))%")
            }
        }
    }

    private func averageUse(_ practices: [SupplyEntry]) -> some View {
        let target = book.recentPar(last: sample)
        let gaps = book.balance.shortfall(against: target)
        return Section {
            Stepper("Last \(min(sample, practices.count)) runs", value: $sample, in: 1...practices.count)
            ForEach(target.items) { item in
                LabeledContent(item.title, value: item.measure(target[item]))
            }
            LabeledContent("Restock cost", value: supplyMoney(gaps.caseOrder().unpacked().cost()))
        } header: {
            Text("Average use")
        } footer: {
            Text("Average portions per run, rounded up. Restock cost includes whole cases needed to reach those levels.")
        }
        .onAppear { sample = min(sample, practices.count) }
    }
}
