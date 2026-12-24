import SwiftUI

struct TableSettlement: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let id: UUID
    @State private var warning: String?
    @State private var closing = false
    @State private var reversal: TablePayment?
    @State private var draft: TablePaymentDraft?

    var body: some View {
        let party = book.party(id)
        List {
            if let party, let table = book.station(party.stationID) {
                heading(party, table: table)
                if !party.orders.isEmpty { itemization(party) }
                recorded(party)
                if party.status == .seated { actions(party) }
                receipt(party, at: table)
            }
        }
        .tablePage(party?.status == .closed ? "Receipt" : "Check & payments")
        .sheet(item: $draft) { item in
            NavigationStack { TablePaymentEditor(book: $book, draft: item) }
        }
        .confirmationDialog("Close this paid visit?", isPresented: $closing) {
            Button("Close visit", action: close)
        } message: { Text("The receipt stays available. This visit keeps its original place on the timeline.") }
        .confirmationDialog("Reverse this payment?", isPresented: Binding(
            get: { reversal != nil }, set: { if !$0 { reversal = nil } }
        ), presenting: reversal) { payment in
            Button("Reverse \(shiftMoney(payment.amount))", role: .destructive) { reverse(payment) }
        }
        .opsWarning($warning)
    }

    private func heading(_ party: TableParty, table: TableStation) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                RoomCaption(title: table.name + " · " + party.request.label, color: RoomInk.teal)
                Text("\(shiftMoney(party.balance)) due").font(.roomDisplay(34))
                Text("\(party.request.size) guests · \(party.request.window(plan))").foregroundStyle(RoomInk.muted)
            }.padding(.vertical, 4)
            LabeledContent("Ordered", value: shiftMoney(party.subtotal))
            LabeledContent("Table minimum", value: shiftMoney(party.minimum))
            if party.topUp > 0 { LabeledContent("Minimum adjustment", value: "+\(shiftMoney(party.topUp))") }
            LabeledContent("Total", value: shiftMoney(party.bill)).font(.headline)
        }.listRowBackground(RoomInk.night)
    }

    private func itemization(_ party: TableParty) -> some View {
        Section("Items") {
            ForEach(party.orders) { order in
                LabeledContent("\(order.quantity) × \(order.name)",
                               value: order.stage == .void ? "Void" : shiftMoney(order.amount))
                    .foregroundStyle(order.active ? RoomInk.darkOrange : RoomInk.ink)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func recorded(_ party: TableParty) -> some View {
        Section {
            if party.deposit > 0 { LabeledContent("Deposit", value: shiftMoney(party.deposit)) }
            ForEach(party.payments) { item in paymentLine(item, editable: party.status == .seated) }
            LabeledContent("Received", value: shiftMoney(party.paid)).font(.headline)
        } header: {
            Text("Payments")
        } footer: {
            if party.status == .seated && !party.payments.isEmpty {
                Text("Tap a payment to reverse it. Remove all payments to edit orders again.")
            }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func paymentLine(_ item: TablePayment, editable: Bool) -> some View {
        let label = LabeledContent(item.method.rawValue, value: shiftMoney(item.amount))
        if editable {
            Button { reversal = item } label: { label }
                .accessibilityHint("Reverse this payment")
        } else { label }
    }

    private func actions(_ party: TableParty) -> some View {
        let pending = party.orders.count(where: \.active)
        return Section {
            if pending > 0 {
                Label("Deliver or void \(pending) open items before taking payment.", systemImage: "tray")
            } else if party.balance > 0 {
                Button {
                    draft = TablePaymentDraft(party: party)
                } label: {
                    RoomActionLabel(title: "Record payment", symbol: "creditcard")
                }.buttonStyle(.plain).accessibilityIdentifier("tables.pay")
            } else {
                Button { closing = true } label: {
                    RoomActionLabel(title: "Close visit", symbol: "checkmark.circle.fill")
                }.buttonStyle(.plain).accessibilityIdentifier("tables.close")
            }
        } footer: {
            Text("These records simulate settlement. No funds are transferred.")
        }.listRowBackground(RoomInk.surface)
    }

    private func receipt(_ party: TableParty, at table: TableStation) -> some View {
        Section {
            ShareLink(item: party.receipt(station: table, plan: plan)) {
                Label(party.status == .closed ? "Share receipt" : "Share current check", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Includes the party label, order lines and payment amounts. Service notes stay private.")
        }.listRowBackground(RoomInk.surface)
    }

    private func reverse(_ item: TablePayment) {
        do { try $book.applyToTables { try $0.change(id) { try $0.reverse(item.id) } } }
        catch { warning = error.localizedDescription }
    }

    private func close() {
        do { try $book.applyToTables { try $0.change(id) { try $0.close() } } }
        catch { warning = error.localizedDescription }
    }
}

private struct TablePaymentDraft: Identifiable {
    let id = UUID()
    let party: TableParty
    var method: TableTender = .card
    var count = 1
    var amount = ""

    func value() throws -> Int {
        let digits = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty, digits.utf8.count <= 7,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(digits), (1...party.balance).contains(value) else { throw TableIssue.tender }
        return value
    }

    func apply(to book: inout TableBook) throws {
        guard book.party(party.id) == party else { throw TableIssue.stale }
        let payment = try value()
        try book.change(party.id) { try $0.charge(method, amount: payment) }
    }
}

private struct TablePaymentEditor: View {
    @Binding var book: TableBook
    @State var draft: TablePaymentDraft
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss
    private var party: TableParty { draft.party }

    var body: some View {
        Form {
            tender()
            if party.payments.count < 15 && party.request.size > 1 { split() }
            review()
        }
        .onAppear { draft.amount = String(party.balance) }
        .tableEditor("Simulated payment", action: "Record", cancel: { dismiss() }, commit: save)
        .opsWarning($warning)
    }

    private func tender() -> some View {
        Section {
            LabeledContent("Balance", value: shiftMoney(party.balance))
            Picker("Method", selection: $draft.method) {
                ForEach(TableTender.allCases, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
            }
            TextField("Whole dollars", text: $draft.amount)
                .keyboardType(.numberPad).disabled(party.payments.count == 15)
                .accessibilityIdentifier("tables.amount")
            Button("Use full balance") { draft.amount = String(party.balance) }
        } footer: {
            Text(party.payments.count == 15 ? "The final payment must clear the balance." : "One payment is recorded at a time.")
        }
    }

    private func split() -> some View {
        let maximum = min(party.request.size, party.balance, 16 - party.payments.count)
        let shares = party.shares(for: draft.count)
        return Section {
            Stepper("Split among \(draft.count)", value: $draft.count, in: 1...max(1, maximum))
            ForEach(Array(Set(shares)).sorted(by: >), id: \.self) { value in
                let count = shares.count { $0 == value }
                Button("Use \(shiftMoney(value)) · \(count) shares") { draft.amount = String(value) }
            }
        } header: {
            Text("Split remaining balance")
        } footer: {
            Text("Remainder dollars go to the first shares. Choose a share to fill the payment amount.")
        }
    }

    @ViewBuilder private func review() -> some View {
        if let value = try? draft.value() {
            Section("After payment") {
                LabeledContent("Received", value: shiftMoney(party.paid + value))
                LabeledContent("Still due", value: shiftMoney(party.balance - value))
            }
        }
    }

    private func save() {
        do {
            try $book.applyToTables { try draft.apply(to: &$0) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}
