import SwiftUI

struct FinanceDistribution: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var posted = true
    @State private var editing: FinancePartner?
    @State private var adjusting = false
    @State private var equalizing = false

    var body: some View {
        let projected = FinanceForecast(plan: plan, budget: book.budget).totals.net
        let actual = book.actual().net
        let net = posted ? actual : projected
        List {
            pool(net)
            shares(net)
            tools()
            comparison(actual, projected)
            report(net)
        }
        .financePage("Partner shares")
        .sheet(item: $editing) { item in
            FinancePartnerEditor(split: $book.distribution, draft: item, net: net)
        }
        .sheet(isPresented: $adjusting) {
            FinanceReserve(split: $book.distribution, reserve: book.distribution.reserve)
        }
    }

    private func pool(_ net: Int) -> some View {
        let split = book.distribution
        return Section {
            Picker("Basis", selection: $posted) {
                Text("Posted").tag(true)
                Text("Forecast").tag(false)
            }.pickerStyle(.segmented)
            financeHero("Available to share", split.pool(net), note: "\(ClubMoney.display(net)) net before reserve")
            financeAmount("House reserve target", split.reserve)
            financeAmount("House after splits", split.house(net), signed: true)
            Button("Edit reserve") { adjusting = true }
        } footer: {
            Text("Apply the reserve first. Partners share only positive net above it. The house keeps the balance and absorbs losses. This estimate creates no journal entries.")
        }.listRowBackground(RoomInk.night)
    }

    private func shares(_ net: Int) -> some View {
        let split = book.distribution
        return Section {
            ForEach(split.payouts(net)) { item in
                Button { editing = item.partner } label: {
                    financeAmount("\(item.partner.name) · \(item.partner.percent)%", item.cents)
                }
            }.onDelete { book.distribution.partners.remove(atOffsets: $0) }
            Button { newPartner() } label: {
                Label("Add partner", systemImage: "person.badge.plus")
            }.disabled(split.partners.count >= 12 || split.unassigned() == 0)
                .accessibilityIdentifier("finance.partner")
        } header: { Text("Partners · \(split.unassigned())% unassigned") }
        footer: { Text("Tap a partner to edit or swipe to remove. Rounding cents go to the largest fractional shares first.") }
    }

    private func newPartner() {
        let available = book.distribution.unassigned()
        editing = FinancePartner(percent: min(available, 10))
    }

    @ViewBuilder private func tools() -> some View {
        if book.distribution.partners.count >= 2 {
            Section {
                Button("Divide 100% evenly") { equalizing = true }
                    .confirmationDialog("Replace all partner percentages?", isPresented: $equalizing) {
                        Button("Divide evenly") { book.distribution.equalize() }
                    } message: { Text("Uses whole percentages. Extra points go to the first partners in the list.") }
            }
        }
    }

    private func comparison(_ posted: Int, _ forecast: Int) -> some View {
        let split = book.distribution
        let rows = zip(split.payouts(posted), split.payouts(forecast))
        return Section("Posted less forecast") {
            ForEach(Array(rows), id: \.0.id) { actual, expected in
                financeAmount(actual.partner.name, actual.cents - expected.cents, signed: true)
            }
            financeAmount("House", split.house(posted) - split.house(forecast), signed: true)
        }
    }

    private func report(_ net: Int) -> some View {
        let heading = plan.title + (posted ? " · Posted shares" : " · Projected shares")
        return ShareLink(item: book.distribution.statement(net, title: heading)) {
            Label("Share estimate", systemImage: "square.and.arrow.up")
        }
    }
}

private struct FinanceReserve: View {
    @Binding var split: FinanceSplit
    @State var reserve: Int

    var body: some View {
        FinanceEditor(title: "House reserve", commit: commit) {
            Section {
                FinanceAmount("Reserve", $reserve)
            } footer: {
                Text("This reserve applies to net income only and is independent of the cash you retain in the drawer.")
            }
        }
    }

    private func commit() throws {
        try FinanceError.values(reserve)
        split.reserve = reserve
    }
}

private struct FinancePartnerEditor: View {
    @Binding var split: FinanceSplit
    @State var draft: FinancePartner
    let net: Int

    var body: some View {
        FinanceEditor(title: "Partner", commit: commit) {
            Section {
                TextField("Partner name", text: $draft.name)
                Stepper("Share · \(draft.percent)%", value: $draft.percent, in: 1...maximum())
                Button("Use available \(maximum())%") { draft.percent = maximum() }
            }
            if let next = preview() {
                Section("Preview") {
                    let payment = next.payouts(net).first(where: { $0.id == draft.id })
                    financeAmount("Partner", payment?.cents ?? 0)
                    financeAmount("House", next.house(net), signed: true)
                    LabeledContent("Unassigned", value: "\(next.unassigned())%")
                }
            }
        }
    }

    private func maximum() -> Int {
        let current = split.partners.first(where: { $0.id == draft.id })?.percent ?? 0
        return max(1, split.unassigned() + current)
    }

    private func preview() -> FinanceSplit? {
        var next = split
        guard (try? next.save(draft)) != nil else { return nil }
        return next
    }

    private func commit() throws {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try split.save(draft)
    }
}

struct FinanceClosing: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var saving = false
    @State private var selected: FinanceCloseout?

    var body: some View {
        List {
            current()
            checklist()
            actions()
            history()
        }
        .financePage("Closeouts")
        .sheet(isPresented: $saving) { FinanceReadingEditor(plan: plan, book: $book) }
        .sheet(item: $selected) { item in FinanceReadingDetail(item: item, history: book.history) }
    }

    private func current() -> some View {
        let posted = book.actual()
        let forecast = FinanceForecast(plan: plan, budget: book.budget)
        return Section {
            financeHero("Posted net", posted.net, note: "\(book.ledger.count) journal entries")
            financeAmount("Net vs forecast", posted.net - forecast.totals.net, signed: true)
            if let variance = book.till.variance(book.actual(.cash)) {
                financeAmount("Drawer difference", variance)
            }
            financeAmount("House after splits", book.distribution.house(posted.net), signed: true)
        }.listRowBackground(RoomInk.night)
    }

    private func checklist() -> some View {
        let pending = book.ledger.filter(\.pending).count
        let posted = book.ledger.count - pending
        return Section {
            NavigationLink { FinanceJournal(plan: plan, book: $book) } label: {
                check("\(posted) entries posted", done: posted > 0)
            }
            NavigationLink { FinanceJournal(plan: plan, book: $book, query: FinanceQuery(status: .pending)) } label: {
                check("\(pending) entries pending", done: pending == 0)
            }
            NavigationLink { FinanceDrawer(plan: plan, book: $book) } label: {
                check(book.till.counted ? "Cash counted" : "Confirm cash count", done: book.till.counted)
            }
            if !book.duplicates().isEmpty {
                NavigationLink { FinanceActuals(plan: plan, book: $book) } label: {
                    Label("Check possible duplicates", systemImage: "doc.on.doc")
                }
            }
        } header: { Text("Before saving") }
        footer: { Text("A closeout saves totals and partner estimates at this moment. Entries and counts remain editable.") }
    }

    private func check(_ label: String, done: Bool) -> some View {
        Label(label, systemImage: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? RoomInk.teal : RoomInk.ink)
    }

    private func actions() -> some View {
        Section {
            Button("Save closeout") { saving = true }
                .disabled(book.ledger.isEmpty || !book.till.counted || book.ledger.contains(where: \.pending) || book.history.count >= 24)
                .accessibilityIdentifier("finance.closeout")
            FinanceExport(title: "Export full journal as CSV", filename: "Roomtone Journal") {
                FinanceReport(plan: plan, book: book).journal(book.ledger)
            }.disabled(book.ledger.isEmpty)
        } footer: { Text("The CSV includes every description, posted and pending entries and reversal references.") }
    }

    private func history() -> some View {
        Section {
            if book.history.isEmpty { Text("No readings saved.").foregroundStyle(RoomInk.muted) }
            ForEach(book.history) { item in
                Button { selected = item } label: {
                    let time = item.captured.formatted(RoomClock.recorded)
                    financeLabel(item.name, "\(time) · \(ClubMoney.display(item.net)) net", "clock.arrow.circlepath")
                }
            }.onDelete { book.history.remove(atOffsets: $0) }
        } header: { Text("Readings · \(book.history.count)/24") }
        footer: { Text("Each reading covers this night’s journal up to that point. Do not add them together. Swipe to remove an old reading.") }
    }
}

private struct FinanceReadingEditor: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var name = ""
    @State private var confirmVariance = false

    var body: some View {
        let difference = book.till.variance(book.actual(.cash)) ?? 0
        FinanceEditor(title: "Save closeout", commit: commit) {
            TextField("Name this reading", text: $name)
            Section("Posted") { financeTotals(book.actual()) }
            if difference != 0 { variance(difference) }
        }
    }

    private func variance(_ value: Int) -> some View {
        Section {
            financeAmount("Drawer difference", value)
            Toggle("Keep this difference", isOn: $confirmVariance)
        } footer: { Text("Confirm the difference to record the figures as counted, or cancel to review the drawer.") }
    }

    private func commit() throws {
        let item = try book.reading(name: name.trimmingCharacters(in: .whitespacesAndNewlines), plan: plan)
        guard item.variance == 0 || confirmVariance else { throw FinanceError("Review and confirm the cash difference first.") }
        try book.saveCloseout(item, plan: plan)
    }
}

private struct FinanceReadingDetail: View {
    let item: FinanceCloseout
    let history: [FinanceCloseout]
    @Environment(\.dismiss) private var dismiss
    @State private var reference: UUID?

    var body: some View {
        NavigationStack {
            List {
                totals()
                cash()
                distribution()
                if history.count > 1 { comparison() }
                ShareLink(item: item.brief()) { Label("Share closeout", systemImage: "square.and.arrow.up") }
            }
            .financePage(item.name)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func totals() -> some View {
        Section {
            financeHero("Posted net", item.net, note: item.captured.formatted(RoomClock.recorded))
            LabeledContent("Entries", value: "\(item.entries)")
            financeAmount("Sales", item.sales)
            financeAmount("Costs", item.costs)
            financeAmount("Net vs forecast", item.net - item.forecast, signed: true)
        }
    }

    private func cash() -> some View {
        Section("Cash") {
            financeAmount("Expected", item.cash)
            financeAmount("Counted", item.counted)
            financeAmount("Difference", item.variance)
        }
    }

    private func distribution() -> some View {
        Section("Settlement") {
            ForEach(item.split.payouts(item.net)) { payment in
                financeAmount(payment.partner.name, payment.cents)
            }
            financeAmount("House", item.split.house(item.net), signed: true)
        }
    }

    private func comparison() -> some View {
        Section {
            Picker("Compare with", selection: $reference) {
                Text("None").tag(nil as UUID?)
                ForEach(history.filter { $0.id != item.id }) { row in
                    Text("\(row.name) · \(row.captured.formatted(RoomClock.timeOnly))").tag(Optional(row.id))
                }
            }
            if let other = history.first(where: { $0.id == reference }) {
                ForEach(item.movement(from: other), id: \.0) { label, amount in financeAmount(label, amount) }
            }
        } footer: { Text("Changes subtract the selected reading from this closeout.") }
    }
}
