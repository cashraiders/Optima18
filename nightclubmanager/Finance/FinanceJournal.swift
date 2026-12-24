import SwiftUI

struct FinanceEntryEditor: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State var draft: FinanceEntry
    var original: FinanceEntry? = nil

    var body: some View {
        FinanceEditor(title: original == nil ? "New entry" : "Edit entry", commit: commit) {
            details()
            payment()
            status()
            if draft.amount > 0 { effect() }
        }
    }

    private func details() -> some View {
        Section {
            TextField("Description", text: $draft.name).accessibilityIdentifier("finance.description")
            FinanceAmount("Amount", $draft.amount)
            Picker("Type", selection: kind()) {
                ForEach(FinanceCategory.Kind.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Picker("Category", selection: $draft.category) {
                ForEach(FinanceCategory.group(draft.category.kind()), id: \.self) { category in
                    Label(category.rawValue, systemImage: category.symbol())
                }
            }
        } footer: {
            Text("Enter a positive amount. Costs and cash removals are subtracted automatically.")
        }
    }

    private func kind() -> Binding<FinanceCategory.Kind> {
        Binding(get: { draft.category.kind() }, set: { selected in
            switch selected {
            case .sales: draft.category = .admission
            case .costs: draft.category = .supplies
            case .transfers: draft.category = .deposit; draft.account = .cash
            }
        })
    }

    private func payment() -> some View {
        Section {
            Picker("Account", selection: $draft.account) {
                ForEach(FinanceAccount.allCases, id: \.self) { account in
                    Label(account.rawValue, systemImage: account.symbol())
                }
            }.disabled(draft.category.kind() == .transfers)
            Picker("Shift hour", selection: $draft.hour) {
                Text("Setup").tag(-1)
                ForEach(0..<plan.durationHours, id: \.self) { hour in Text(plan.clock(at: hour * 4)).tag(hour) }
                if draft.hour >= plan.durationHours && draft.hour < 10 {
                    Text(draft.time(plan)).tag(draft.hour)
                }
                Text("Close").tag(10)
            }
        }
    }

    private func status() -> some View {
        Section {
            Toggle("Pending", isOn: $draft.pending)
        } footer: {
            Text(draft.pending ? "Save for review without affecting posted totals." : "This amount will count toward posted totals.")
        }
    }

    private func effect() -> some View {
        Section("When posted") {
            if draft.category.kind() != .transfers { financeAmount("Effect on net", draft.signed(), signed: true) }
            if draft.account == .cash { financeAmount("Effect on cash", draft.signed(), signed: true) }
        }
    }

    private func commit() throws {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try book.record(draft, replacing: original)
    }
}

struct FinanceJournal: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State var query = FinanceQuery()
    @State private var draft: FinanceEntry?
    @State private var filters = false
    @State private var posting = false
    @State private var issue: String?

    var body: some View {
        let entries = query.results(book.ledger)
        let pending = entries.filter(\.pending)
        List {
            filterControls()
            if entries.isEmpty { empty() }
            else {
                summary(entries)
                if !pending.isEmpty { pendingActions(pending) }
                results(entries)
                export(entries)
            }
        }
        .financePage("Journal")
        .searchable(text: $query.search, prompt: "Description, account or category")
        .toolbar { ToolbarItem(placement: .primaryAction) { addMenu() } }
        .sheet(item: $draft) { item in FinanceEntryEditor(plan: plan, book: $book, draft: item) }
        .sheet(isPresented: $filters) { FinanceFilters(plan: plan, query: $query) }
        .financeIssue($issue)
    }

    private func addMenu() -> some View {
        Menu {
            Button("Sale") { draft = FinanceEntry() }
            Button("Cost") { draft = FinanceEntry(category: .supplies) }
            Button("Drawer movement") { draft = FinanceEntry(category: .deposit) }
        } label: { Label("New entry", systemImage: "plus") }
    }

    private func filterControls() -> some View {
        Section {
            Button { filters = true } label: {
                Label("Filters (\(query.active())) · \(query.order.rawValue)", systemImage: "line.3.horizontal.decrease.circle")
            }
            if query != FinanceQuery() { Button("Clear filters & sort") { query = FinanceQuery() } }
        }
    }

    private func empty() -> some View {
        Section {
            if book.ledger.isEmpty {
                ContentUnavailableView("No entries", systemImage: "list.bullet.rectangle",
                                       description: Text("Use + to add a sale, cost or cash movement."))
                Button("New entry") { draft = FinanceEntry() }
            } else {
                ContentUnavailableView("No matching entries", systemImage: "magnifyingglass")
            }
        }
    }

    private func summary(_ entries: [FinanceEntry]) -> some View {
        let partial = FinanceBook(ledger: entries)
        let posted = partial.actual()
        return Section {
            financeHero("Posted net · selection", posted.net,
                        note: "\(entries.count) of \(book.ledger.count) entries · \(entries.filter(\.pending).count) pending")
            financeAmount("Drawer transfers", posted.transfers, signed: true)
            if entries.contains(where: \.pending) {
                financeAmount("Net including pending", partial.actual(includePending: true).net, signed: true)
            }
        }.listRowBackground(RoomInk.night)
    }

    private func pendingActions(_ pending: [FinanceEntry]) -> some View {
        Section {
            Button("Post \(pending.count) matching pending entries") { posting = true }
                .confirmationDialog("Post the pending entries in this selection?", isPresented: $posting) {
                    Button("Post \(pending.count) entries") { post(pending) }
                } message: { Text("Posted amounts count immediately toward the totals.") }
        }
    }

    private func post(_ entries: [FinanceEntry]) {
        do { try book.settle(Set(entries.map(\.id))) }
        catch { issue = error.localizedDescription }
    }

    private func results(_ entries: [FinanceEntry]) -> some View {
        let reversed = Set(book.ledger.compactMap(\.reversalOf))
        return Section("Entries") {
            ForEach(entries) { item in
                NavigationLink { FinanceReceipt(plan: plan, book: $book, id: item.id) } label: {
                    entryRow(item, reversed: reversed.contains(item.id))
                }
            }
        }
    }

    private func entryRow(_ item: FinanceEntry, reversed: Bool) -> some View {
        let status = item.pending ? "Pending" : reversed ? "Reversed" : item.reversalOf != nil ? "Reversal" : item.account.rawValue
        return VStack(alignment: .leading, spacing: 5) {
            financeAmount(item.name, item.signed(), signed: true)
            Text("\(item.time(plan)) · \(item.category.rawValue) · \(status)")
                .font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    }

    private func export(_ entries: [FinanceEntry]) -> some View {
        Section {
            FinanceExport(title: "Export selection as CSV", filename: "Roomtone Journal") {
                FinanceReport(plan: plan, book: book).journal(entries)
            }
        } footer: { Text("Includes matching posted and pending entries, descriptions and reversal references. Amounts are signed cents.") }
    }
}

private struct FinanceFilters: View {
    let plan: RoomtonePlan
    @Binding var query: FinanceQuery
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ordering()
                categories()
                hour()
                Button("Reset all filters") { query = FinanceQuery() }
            }
            .financePage("Filter journal")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func ordering() -> some View {
        Section {
            Picker("Sort", selection: $query.order) {
                ForEach(FinanceQuery.Order.allCases, id: \.self) { Text($0.rawValue) }
            }
            Picker("Status", selection: $query.status) {
                ForEach(FinanceQuery.Status.allCases, id: \.self) { Text($0.rawValue) }
            }
        } footer: { Text("Posted includes both sides of a reversal. Reversed shows only those pairs.") }
    }

    private func categories() -> some View {
        Section {
            Picker("Account", selection: $query.account) {
                Text("All accounts").tag(nil as FinanceAccount?)
                ForEach(FinanceAccount.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Picker("Category", selection: $query.category) {
                Text("All categories").tag(nil as FinanceCategory?)
                ForEach(FinanceCategory.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
        }
    }

    private func hour() -> some View {
        Picker("Time", selection: $query.hour) {
            Text("Full shift").tag(nil as Int?)
            Text("Setup").tag(Optional(-1))
            ForEach(0..<plan.durationHours, id: \.self) { hour in Text(plan.clock(at: hour * 4)).tag(Optional(hour)) }
            if let value = query.hour, value >= plan.durationHours && value < 10 {
                Text("After close").tag(Optional(value))
            }
            Text("Close").tag(Optional(10))
        }
    }
}

struct FinanceReceipt: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var repeating = false
    @State private var correcting = false
    @State private var issue: String?

    var body: some View {
        List {
            if let item = book.ledger.first(where: { $0.id == id }) {
                details(item)
                actions(item)
                if !book.isLocked(item) { corrections(item) }
            } else {
                ContentUnavailableView("Entry removed", systemImage: "tray")
            }
        }
        .financePage("Journal entry")
        .financeIssue($issue)
    }

    private func details(_ item: FinanceEntry) -> some View {
        Section {
            financeHero(item.category.rawValue, item.signed(), note: item.name)
            LabeledContent("Account", value: item.account.rawValue)
            LabeledContent("Time", value: item.time(plan))
            LabeledContent("Status", value: status(item))
            Text(item.id.uuidString).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(RoomInk.muted)
            if let other = item.reversalOf ?? book.ledger.first(where: { $0.reversalOf == id })?.id {
                Text("Paired with \(other.uuidString)").font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }

    private func status(_ item: FinanceEntry) -> String {
        if item.reversalOf != nil { return "Reversal" }
        if book.isLocked(item) { return "Reversed" }
        return item.pending ? "Pending" : "Posted"
    }

    private func actions(_ item: FinanceEntry) -> some View {
        Section {
            if !book.isLocked(item) {
                Button("Edit entry") { editing = true }
                if item.pending { Button("Post now") { post(item) } }
            }
            if item.reversalOf == nil {
                Button("Copy as new entry") { repeating = true }
            }
            ShareLink(item: receipt(item)) { Label("Share receipt", systemImage: "square.and.arrow.up") }
        }
        .sheet(isPresented: $editing) { FinanceEntryEditor(plan: plan, book: $book, draft: item, original: item) }
        .sheet(isPresented: $repeating) { FinanceEntryEditor(plan: plan, book: $book, draft: item.repeated()) }
    }

    private func receipt(_ item: FinanceEntry) -> String {
        [plan.title, item.name, "\(item.time(plan)) · \(item.category.rawValue) · \(status(item))",
         "\(item.account.rawValue) · \(ClubMoney.display(item.signed()))", item.id.uuidString].joined(separator: "\n")
    }

    private func post(_ item: FinanceEntry) {
        do { try book.settle([item.id]) }
        catch { issue = error.localizedDescription }
    }

    private func corrections(_ item: FinanceEntry) -> some View {
        let title = item.pending ? "Discard entry" : "Reverse entry"
        return Section {
            Button(title, role: .destructive) { correcting = true }
                .confirmationDialog(title + "?", isPresented: $correcting) {
                    Button(title, role: .destructive) { correct(item) }
                }
        } footer: {
            Text(item.pending ? "Discard removes this pending entry." :
                    "Reversal posts an equal and opposite entry in the same hour. Both entries stay visible and become read-only.")
        }
    }

    private func correct(_ item: FinanceEntry) {
        do {
            if item.pending { try book.discard(item); dismiss() }
            else { try book.reverse(item) }
        } catch { issue = error.localizedDescription }
    }
}
