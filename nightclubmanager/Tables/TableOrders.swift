import SwiftUI

struct TableOrderEditor: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let partyID: UUID
    @State var order: TableOrder
    @Environment(\.dismiss) private var dismiss
    @State private var warning: String?

    var body: some View {
        Form {
            catalogue()
            line()
            if let party = book.party(partyID) { preview(party) }
        }.tableEditor("New order", action: "Queue", cancel: { dismiss() }, commit: save)
            .opsWarning($warning)
    }

    private func catalogue() -> some View {
        Section("Menu") {
            Picker("Category", selection: $order.course) {
                ForEach(TableCourse.allCases, id: \.self) { category in Text(category.rawValue).tag(category) }
            }
            .onChange(of: order.course) { order.name = ""; order.price = 0 }
            ForEach(order.course.suggestions(plan), id: \.0) { name, price in
                Button {
                    order.name = name
                    order.price = price
                } label: {
                    LabeledContent(name, value: shiftMoney(price))
                }
            }
        }
    }

    private func line() -> some View {
        Section {
            TextField("Item name", text: $order.name).accessibilityIdentifier("tables.item")
            Stepper("Quantity · \(order.quantity)", value: $order.quantity, in: 1...24)
            TablePriceField(title: "Unit price", amount: $order.price, maximum: 5_000)
            priceControls()
        } footer: {
            Text("Pick a suggestion or enter a custom item. A zero price records complimentary service.")
        }
    }

    private func priceControls() -> some View {
        HStack {
            ForEach([-50, -10, 10, 50], id: \.self) { amount in
                Button(amount > 0 ? "+\(amount)" : "\(amount)") { order.price += amount }
                    .buttonStyle(.bordered).disabled(!(0...5_000).contains(order.price + amount))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Change price by \(amount) dollars")
            }
        }
    }

    private func preview(_ party: TableParty) -> some View {
        let total = max(party.minimum, party.subtotal + order.amount)
        return Section("Check preview") {
            LabeledContent("Line total", value: shiftMoney(order.amount))
            LabeledContent("New balance", value: shiftMoney(total - party.paid))
            if total == party.bill { Text("Covered by the minimum.").foregroundStyle(RoomInk.teal) }
        }
    }

    private func save() {
        do {
            try $book.applyToTables { try $0.change(partyID) { try $0.queue(order) } }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

struct TableOrderRow: View {
    @Binding var book: TableBook
    let party: TableParty
    let order: TableOrder
    @Binding var warning: String?
    @State private var voiding = false

    var body: some View {
        HStack {
            line()
            Spacer()
            if !party.locked {
                Menu {
                    transitions()
                    if order.stage != .void { transferMenu() }
                    Button("Repeat order", action: repeatOrder).disabled(party.orders.count >= 24)
                    if order.stage != .void { Button("Void item", role: .destructive) { voiding = true } }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Edit \(order.name)").accessibilityIdentifier("tables.orderMenu")
            }
        }
        .confirmationDialog("Void \(order.name)?", isPresented: $voiding) {
            Button("Void item", role: .destructive) { changeStage(.void) }
        }
    }

    private func line() -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(order.quantity) × \(order.name)").strikethrough(order.stage == .void)
            Text("\(shiftMoney(order.amount)) · \(order.stage.rawValue)").font(.subheadline)
                .foregroundStyle(order.active ? RoomInk.darkOrange : RoomInk.muted)
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func transitions() -> some View {
        if order.stage == .queued { Button("Mark ready") { changeStage(.ready) } }
        if order.stage == .ready {
            Button("Deliver") { changeStage(.delivered) }
            Button("Send back") { changeStage(.queued) }
        }
    }

    @ViewBuilder private func transferMenu() -> some View {
        let options = book.orderTargets(from: party)
        if !options.isEmpty {
            Menu("Move to another check") {
                ForEach(options) { target in
                    Button(target.request.label) { transfer(to: target) }
                }
            }
        }
    }

    private func changeStage(_ stage: TableOrderStage) {
        do { try $book.applyToTables { try $0.change(party.id) { try $0.advance(order.id, to: stage) } } }
        catch { warning = error.localizedDescription }
    }

    private func transfer(to target: TableParty) {
        do { try $book.applyToTables { try $0.moveOrder(order.id, from: party.id, to: target.id) } }
        catch { warning = error.localizedDescription }
    }

    private func repeatOrder() {
        do { try $book.applyToTables { try $0.change(party.id) { try $0.queue(order.repeated()) } } }
        catch { warning = error.localizedDescription }
    }
}

struct TableDocket: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var stage: TableOrderStage = .queued
    @State private var course: TableCourse?
    @State private var warning: String?
    @State private var confirming = false
    @State private var grouped = false

    var body: some View {
        let tickets = book.docket(stage: stage, course: course)
        List {
            filters()
            if tickets.isEmpty { emptyQueue() }
            else {
                batchControls(tickets)
                if grouped { prepList(tickets) }
                else { openTickets(tickets) }
            }
            serviceLinks()
        }
        .tablePage("Service queue")
        .confirmationDialog(stage == .queued ? "Mark these orders ready?" : "Deliver these orders?",
                            isPresented: $confirming) {
            Button("Update \(tickets.count) lines", action: finish)
        }
        .opsWarning($warning)
    }

    private func filters() -> some View {
        Section {
            Picker("Stage", selection: $stage) {
                ForEach([TableOrderStage.queued, .ready], id: \.self) { option in
                    let count = book.docket(stage: option, course: course).count
                    Text("\(option.rawValue) · \(count)").tag(option)
                }
            }.pickerStyle(.segmented)
            Picker("Category", selection: $course) {
                Text("All").tag(TableCourse?.none)
                ForEach(TableCourse.allCases, id: \.self) { value in Text(value.rawValue).tag(Optional(value)) }
            }
            Toggle("Group identical items", isOn: $grouped)
        }.listRowBackground(RoomInk.night)
    }

    private func emptyQueue() -> some View {
        Section {
            Text("No \(stage.rawValue.lowercased()) orders in this selection.").foregroundStyle(RoomInk.muted)
            if course != nil { Button("Show all categories") { course = nil } }
        }.listRowBackground(RoomInk.surface)
    }

    private func batchControls(_ tickets: [TableTicket]) -> some View {
        let units = tickets.reduce(0) { $0 + $1.order.quantity }
        return Section {
            LabeledContent("Selected", value: "\(tickets.count) lines · \(units) units")
            Button(stage == .queued ? "Mark selection ready" : "Deliver selection") { confirming = true }
                .accessibilityIdentifier("tables.batch")
            ShareLink(item: brief(tickets)) { Label("Share service list", systemImage: "square.and.arrow.up") }
        }.listRowBackground(RoomInk.surface)
    }

    private func openTickets(_ tickets: [TableTicket]) -> some View {
        Section("By arrival time") {
            ForEach(tickets) { ticket in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(ticket.station.name) · \(ticket.party.request.label)").font(.subheadline.bold())
                        .foregroundStyle(RoomInk.teal)
                    TableOrderRow(book: $book, party: ticket.party, order: ticket.order, warning: $warning)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func prepList(_ tickets: [TableTicket]) -> some View {
        let batches = Dictionary(grouping: tickets, by: { $0.order.course.rawValue + " · " + $0.order.name })
        return Section("By item") {
            ForEach(batches.keys.sorted(), id: \.self) { key in
                if let rows = batches[key] { prepRow(key, tickets: rows) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func prepRow(_ key: String, tickets: [TableTicket]) -> some View {
        let count = tickets.reduce(0) { $0 + $1.order.quantity }
        let destinations = tickets.map { "\($0.station.name) × \($0.order.quantity)" }
        return VStack(alignment: .leading, spacing: 5) {
            Text("\(count) × \(key)").font(.headline)
            Text(destinations.joined(separator: ", ")).font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func serviceLinks() -> some View {
        let parties = book.search("", status: .seated)
        if !parties.isEmpty {
            Section("Add to a seated check") {
                ForEach(parties) { item in TablePartyLink(plan: plan, book: $book, party: item) }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func brief(_ tickets: [TableTicket]) -> String {
        let heading = "\(plan.title) · \(stage.rawValue) · \(course?.rawValue ?? "All categories")"
        return ([heading] + tickets.map { $0.line() }).joined(separator: "\n")
    }

    private func finish() {
        do {
            try $book.applyToTables { try $0.finishBatch(at: stage, course: course) }
            if stage == .queued { stage = .ready }
        } catch { warning = error.localizedDescription }
    }
}
