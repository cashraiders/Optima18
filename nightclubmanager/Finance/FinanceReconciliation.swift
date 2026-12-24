import SwiftUI

/// A statement shows gross credits and debits separately. Comparing net
/// alone could hide equal missing sales and costs on the same account.
nonisolated struct FinanceStatement: Equatable, Sendable {
    enum Direction: String, CaseIterable, Sendable {
        case credits = "Credits", debits = "Debits"
    }

    var account = FinanceAccount.card
    var through = 10
    var credits = 0
    var debits = 0

    func validate() throws {
        try FinanceError.values(credits, debits)
        guard account != .cash, (-1...10).contains(through) else {
            throw FinanceError("Choose a card or bank account and a valid cutoff.")
        }
    }

    func items(_ ledger: [FinanceEntry]) -> [FinanceEntry] {
        ledger.filter { $0.account == account && $0.hour <= through }
    }

    func cutoff(_ plan: RoomtonePlan) -> String {
        switch through {
        case -1: "Setup only"
        case 10: "Full night"
        default: "Through \(plan.clock(at: (through + 1) * 4))"
        }
    }

    func breakdown(_ ledger: [FinanceEntry], direction: Direction) -> FinanceDifference {
        let group = items(ledger).filter { direction == .credits ? $0.signed() > 0 : $0.signed() < 0 }
        let total = group.filter { !$0.pending }.reduce(0) { $0 + $1.amount }
        return FinanceDifference(statement: direction == .credits ? credits : debits,
                                 posted: total, pending: group.filter(\.pending))
    }

    func brief(_ ledger: [FinanceEntry], plan: RoomtonePlan) -> String {
        var lines = [plan.title, account.rawValue + " · " + cutoff(plan)]
        for direction in Direction.allCases {
            let item = breakdown(ledger, direction: direction)
            lines.append("\(direction.rawValue) · Statement \(ClubMoney.display(item.statement)) · Posted \(ClubMoney.display(item.posted))")
            lines.append("Difference \(ClubMoney.display(item.gap)) · \(item.pending.count) pending")
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated struct FinanceDifference {
    let statement: Int
    let posted: Int
    let pending: [FinanceEntry]
    var gap: Int { statement - posted }

    /// Show singles first, then pairs. A bounded list prevents a journal with
    /// repeated equal prices from generating thousands of indistinct matches.
    func suggestions() -> [[FinanceEntry]] {
        guard gap > 0 else { return [] }
        let limit = 6
        var results = pending.filter { $0.amount == gap }.prefix(limit).map { [$0] }
        var previous: [Int: [FinanceEntry]] = [:]
        for item in pending where item.amount < gap {
            if results.count == limit { break }
            let candidates = previous[gap - item.amount, default: []]
            for partner in candidates.prefix(limit - results.count) { results.append([partner, item]) }
            previous[item.amount, default: []].append(item)
        }
        return results
    }

    func guidance() -> String {
        if gap == 0 { return "Matches posted entries." }
        if gap < 0 { return "Journal exceeds statement. Check cutoff and possible duplicates." }
        if pending.isEmpty { return "Check missing entries or a payment recorded on another account." }
        return "Review pending entries before posting any difference."
    }
}

extension FinanceBook {
    nonisolated mutating func confirmMatch(_ match: [FinanceEntry], statement: FinanceStatement,
                                          direction: FinanceStatement.Direction) throws {
        try statement.validate()
        let current = statement.breakdown(ledger, direction: direction)
        guard current.suggestions().contains(match) else {
            throw FinanceError("The journal changed. Review matches again.")
        }
        try settle(Set(match.map(\.id)))
    }
}

struct FinanceReconciliation: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var statement = FinanceStatement()
    @State private var review: Match?
    @State private var issue: String?

    private struct Match: Identifiable {
        let id = UUID()
        let entries: [FinanceEntry]
        let direction: FinanceStatement.Direction
    }

    var body: some View {
        List {
            source()
            balances()
            if (try? statement.validate()) != nil {
                difference(.credits)
                difference(.debits)
                totals()
                tools()
            } else {
                Text("Enter credits and debits in USD, with up to two decimal places.").foregroundStyle(RoomInk.darkOrange)
            }
        }
        .financePage("Match statement")
        .confirmationDialog("Post these pending entries?", isPresented: reviewPresented(),
                            presenting: review) { match in
            Button("Post \(match.entries.count) entries") { confirm(match) }
        } message: { match in Text(reviewText(match.entries)) }
        .financeIssue($issue)
    }

    private func source() -> some View {
        Section {
            Picker("Account", selection: $statement.account) {
                Text("Card").tag(FinanceAccount.card)
                Text("Bank").tag(FinanceAccount.bank)
            }.pickerStyle(.segmented)
            Picker("Cutoff", selection: $statement.through) {
                Text("Setup only").tag(-1)
                ForEach(0..<plan.durationHours, id: \.self) { hour in
                    Text("Through \(plan.clock(at: (hour + 1) * 4))").tag(hour)
                }
                Text("Full night").tag(10)
            }
        } footer: {
            Text("Enter gross incoming and outgoing amounts manually. The cutoff includes setup. Full night also includes closing entries.")
        }.onChange(of: statement.account) { _, _ in resetAmounts() }
    }

    private func balances() -> some View {
        Section {
            FinanceAmount("Credits", $statement.credits)
            FinanceAmount("Debits", $statement.debits)
        } header: { Text("Statement totals") }
        footer: { Text("Reversals count on the opposite side of the original entry. These totals stay on this screen only.") }
    }

    private func difference(_ direction: FinanceStatement.Direction) -> some View {
        let result = statement.breakdown(book.ledger, direction: direction)
        let suggestions = result.suggestions()
        return Section {
            financeAmount("Posted", result.posted)
            financeAmount("Statement less posted", result.gap)
            LabeledContent("Pending", value: "\(result.pending.count)")
            Text(result.guidance()).font(.footnote).foregroundStyle(result.gap == 0 ? RoomInk.teal : RoomInk.muted)
            if !suggestions.isEmpty { matches(suggestions, direction: direction) }
        } header: { Text(direction.rawValue) }
    }

    private func matches(_ rows: [[FinanceEntry]], direction: FinanceStatement.Direction) -> some View {
        DisclosureGroup("Possible matches") {
            Text("Up to six singles or pairs match the difference. Check descriptions and times before posting.")
                .font(.footnote).foregroundStyle(RoomInk.muted)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Button { review = Match(entries: row, direction: direction) } label: {
                    financeLabel("Review \(row.count) pending", reviewText(row), "doc.text.magnifyingglass")
                }
            }
        }
    }

    private func totals() -> some View {
        let credits = statement.breakdown(book.ledger, direction: .credits)
        let debits = statement.breakdown(book.ledger, direction: .debits)
        return Section("Net movement") {
            financeAmount("Statement", credits.statement - debits.statement)
            financeAmount("Posted", credits.posted - debits.posted)
            if credits.gap != 0 && credits.gap == debits.gap {
                Text("Net matches, but the gross totals still differ.").foregroundStyle(RoomInk.darkOrange)
            }
        }
    }

    private func tools() -> some View {
        Section {
            NavigationLink("Review full account") {
                FinanceJournal(plan: plan, book: $book, query: FinanceQuery(account: statement.account))
            }
            ShareLink(item: statement.brief(book.ledger, plan: plan)) {
                Label("Share comparison", systemImage: "square.and.arrow.up")
            }
            Button("Clear statement totals", action: resetAmounts)
        }
    }

    private func resetAmounts() {
        statement.credits = 0
        statement.debits = 0
        review = nil
    }

    private func reviewPresented() -> Binding<Bool> {
        Binding(get: { review != nil }, set: { if !$0 { review = nil } })
    }

    private func reviewText(_ items: [FinanceEntry]) -> String {
        items.map { "\($0.time(plan)) · \($0.name) · \(ClubMoney.display($0.amount))" }.joined(separator: "\n")
    }

    private func confirm(_ match: Match) {
        do { try book.confirmMatch(match.entries, statement: statement, direction: match.direction) }
        catch { issue = error.localizedDescription }
    }
}
