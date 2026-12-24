import SwiftUI

struct TableVisitView: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let id: UUID
    @State private var draft: TableDraft?
    @State private var order: TableOrder?
    @State private var warning: String?
    @State private var cancel = false
    @State private var missed = false
    @State private var dropping = false
    @State private var deposit: TableParty?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let party = book.party(id)
        List {
            if let party {
                heading(party)
                if party.status.editable { bookingTools(party) }
                if party.status == .reserved { reservation(party) }
                if party.status == .seated { seatedTools(party) }
                if party.attended { service(party) }
                if party.status == .waiting { waitlist(party) }
                if party.status.inactive { cancelled(party) }
            } else { Text("This party was removed.") }
        }
        .tablePage(party?.request.label ?? "Party")
        .sheet(item: $draft) { item in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: item) }
        }
        .sheet(item: $deposit) { party in
            NavigationStack { TableDepositEditor(book: $book, original: party, amount: party.deposit) }
        }
        .sheet(item: $order) { item in
            NavigationStack { TableOrderEditor(plan: plan, book: $book, partyID: id, order: item) }
        }
        .confirmationDialog(missed ? "Mark as a no-show?" : "Cancel the reservation?", isPresented: $cancel) {
            cancellationButtons(party)
        }
        .confirmationDialog("Remove this waitlist entry?", isPresented: $dropping) {
            Button("Remove party", role: .destructive, action: drop)
        }
        .opsWarning($warning)
    }

    private func heading(_ party: TableParty) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(party.status.rawValue, systemImage: party.status.symbol()).foregroundStyle(party.status.tint())
                    .font(.subheadline.bold())
                Text(party.request.window(plan)).font(.title2.bold().monospacedDigit())
                Text(party.request.requirements()).foregroundStyle(RoomInk.muted)
                if !party.request.note.isEmpty { Text(party.request.note) }
            }.padding(.vertical, 4)
            if let table = book.station(party.stationID) {
                LabeledContent("Table", value: table.name)
                LabeledContent("Room", value: table.room.name)
                LabeledContent("Agreed minimum", value: shiftMoney(party.minimum))
            }
        }.listRowBackground(RoomInk.night)
    }

    private func bookingTools(_ party: TableParty) -> some View {
        Section {
            if party.status == .reserved {
                Button(action: checkIn) { RoomActionLabel(title: "Seat party", symbol: "person.badge.clock") }
                    .buttonStyle(.plain).accessibilityIdentifier("tables.seat")
            }
            Button(party.status == .waiting ? "Edit or reserve" : "Change reservation") {
                draft = TableDraft(request: party.request, stationID: party.stationID, original: party)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func reservation(_ party: TableParty) -> some View {
        Section {
            Button { deposit = party } label: { LabeledContent("Deposit", value: shiftMoney(party.deposit)) }
            Button("Return to waitlist", action: release).disabled(party.deposit > 0)
            Button("Mark no-show") { missed = true; cancel = true }
            Button("Cancel reservation", role: .destructive) { missed = false; cancel = true }
        } footer: {
            Text("Return the full deposit before moving to the waitlist. Switching tables before seating uses the new table’s minimum.")
        }.listRowBackground(RoomInk.surface)
    }

    private func seatedTools(_ party: TableParty) -> some View {
        Section {
            NavigationLink {
                TableMoveView(plan: plan, book: $book, id: party.id)
            } label: {
                Label("Transfer or extend", systemImage: "arrow.left.arrow.right")
            }
            Button { order = TableOrder(name: "", course: .soft, quantity: 1, price: 0) } label: {
                Label("Add order", systemImage: "plus.circle.fill")
            }.disabled(party.locked || party.orders.count >= 24).accessibilityIdentifier("tables.addOrder")
        } footer: {
            if party.locked { Text("Reverse recorded payments before editing orders.") }
            else if party.orders.count >= 24 { Text("This check holds the maximum of 24 lines.") }
        }.listRowBackground(RoomInk.surface)
    }

    private func service(_ party: TableParty) -> some View {
        Section {
            NavigationLink {
                TableSettlement(plan: plan, book: $book, id: id)
            } label: {
                LabeledContent(party.status == .closed ? "Receipt" : "Check & payments", value: shiftMoney(party.balance) + " due")
                    .font(.headline)
            }.accessibilityIdentifier("tables.check")
            if party.orders.isEmpty { Text("No orders yet.").foregroundStyle(RoomInk.muted) }
            ForEach(party.orders) { item in
                TableOrderRow(book: $book, party: party, order: item, warning: $warning)
            }
        } header: {
            Text("Orders · \(shiftMoney(party.subtotal))")
        } footer: {
            if party.status == .seated { Text("Open an item menu to mark it ready, deliver, transfer, repeat or void it.") }
        }.listRowBackground(RoomInk.surface)
    }

    private func waitlist(_ party: TableParty) -> some View {
        let matches = book.choices(for: party.request, plan: plan)
        return Section("Waitlist") {
            if let best = matches.first {
                Text(best.display(for: party.request, plan: plan))
                Button("Reserve for \(shiftMoney(best.station.minimum)) minimum") { assign(party, to: best) }
            } else {
                Text(book.reasonWaiting(party.request, plan: plan)).foregroundStyle(RoomInk.muted)
            }
            Button("Remove from waitlist", role: .destructive) { dropping = true }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func cancelled(_ party: TableParty) -> some View {
        if party.deposit > 0 {
            LabeledContent(party.forfeited ? "Deposit retained" : "Deposit returned", value: shiftMoney(party.deposit))
                .listRowBackground(RoomInk.surface)
        }
    }

    @ViewBuilder private func cancellationButtons(_ party: TableParty?) -> some View {
        if let party, party.deposit > 0 {
            Button("Return \(shiftMoney(party.deposit)) and release", role: .destructive) { cancelBooking(keep: false) }
            Button("Keep \(shiftMoney(party.deposit)) and release", role: .destructive) { cancelBooking(keep: true) }
        } else {
            Button("Release table", role: .destructive) { cancelBooking(keep: false) }
        }
    }

    private func checkIn() {
        do { try $book.applyToTables { try $0.seat(id, plan: plan) } }
        catch { warning = error.localizedDescription }
    }

    private func release() {
        do { try $book.applyToTables { try $0.change(id) { try $0.returnToQueue() } } }
        catch { warning = error.localizedDescription }
    }

    private func cancelBooking(keep: Bool) {
        do { try $book.applyToTables { try $0.change(id) { try $0.cancel(missed: missed, keepDeposit: keep) } } }
        catch { warning = error.localizedDescription }
    }

    private func assign(_ party: TableParty, to choice: TableChoice) {
        do {
            try $book.applyToTables { try $0.saveRequest(party.request, editing: party.id, at: choice, plan: plan) }
        } catch { warning = error.localizedDescription }
    }

    private func drop() {
        do {
            try $book.applyToTables { try $0.drop(id) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

private struct TableDepositEditor: View {
    @Binding var book: TableBook
    let original: TableParty
    @State var amount: Int
    @Environment(\.dismiss) private var dismiss
    @State private var warning: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Agreed minimum", value: shiftMoney(original.minimum))
                TablePriceField(title: "Deposit", amount: $amount, maximum: original.minimum)
                shortcuts()
            } footer: {
                Text("Deposits are credited once against the visit total. Set the amount to zero to record a full return.")
            }
            impact()
        }.tableEditor("Deposit", cancel: { dismiss() }, commit: save).opsWarning($warning)
    }

    private func shortcuts() -> some View {
        Picker("Share of minimum", selection: $amount) {
            let amounts = Set([0, original.minimum / 4, original.minimum / 2, original.minimum, amount]).sorted()
            ForEach(amounts, id: \.self) { value in Text(shiftMoney(value)).tag(value) }
        }.pickerStyle(.segmented)
    }

    private func impact() -> some View {
        let difference = amount - original.deposit
        return Section {
            LabeledContent(difference >= 0 ? "Collect" : "Return", value: shiftMoney(abs(difference)))
            LabeledContent("Remaining minimum", value: shiftMoney(original.minimum - amount))
        }
    }

    private func save() {
        do {
            try $book.applyToTables { next in
                guard next.party(original.id) == original else { throw TableIssue.stale }
                try next.change(original.id) { try $0.setDeposit(amount) }
            }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

private struct TableMoveView: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let id: UUID
    @State private var extra = 1
    @State private var warning: String?
    @State private var target: TableStation?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let party = book.party(id), let station = book.station(party.stationID) {
                let timeline = book.timeline(station, plan: plan)
                currentTurn(party, timeline)
                extensionTools(party, limit: timeline.lastExtension(for: party))
                destinations(party)
            }
        }
        .tablePage("Transfer or extend")
        .confirmationDialog("Move to \(target?.name ?? "another table")?",
                            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                            presenting: target) { item in
            Button("Move party") { transfer(item) }
        }.opsWarning($warning)
    }

    private func currentTurn(_ party: TableParty, _ row: TableTimeline) -> some View {
        Section {
            LabeledContent(party.request.label, value: row.station.name)
            Text(party.request.window(plan)).font(.headline.monospacedDigit())
            if let next = row.nextTurn(from: party.request.start) {
                Text("Next · \(next.request.label) at \(plan.clock(at: next.request.start))")
                    .foregroundStyle(RoomInk.muted)
            }
        }.listRowBackground(RoomInk.night)
    }

    private func extensionTools(_ party: TableParty, limit: Int) -> some View {
        Section("Extend at this table") {
            if limit > 0 {
                Stepper("Add \(extra * 15) min", value: $extra, in: 1...limit)
                Button("Extend until \(plan.clock(at: party.request.end + extra))", action: extend)
            } else { Text("No room before the next reset or closing time.") }
        }.listRowBackground(RoomInk.surface)
    }

    private func destinations(_ party: TableParty) -> some View {
        let options = book.transferOptions(for: party, plan: plan)
        return Section {
            if options.isEmpty { Text("No other table fits this window.") }
            ForEach(options) { table in
                Button { target = table } label: {
                    LabeledContent(table.name, value: "\(table.room.name) · \(table.seats) seats")
                }
            }
        } header: {
            Text("Transfer")
        } footer: {
            Text("Move the full visit and release its old window. The minimum, deposit, orders and recorded payments stay with the party.")
        }.listRowBackground(RoomInk.surface)
    }

    private func transfer(_ item: TableStation) {
        do {
            try $book.applyToTables { try $0.move(id, to: item.id, plan: plan) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }

    private func extend() {
        do {
            try $book.applyToTables { try $0.extend(id, by: extra, plan: plan) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}
