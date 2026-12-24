import SwiftUI

extension Binding where Value == TableBook {
    /// A rejected file write must leave the editor open with its draft intact.
    func applyToTables(_ change: (inout TableBook) throws -> Void) throws {
        var next = wrappedValue
        try change(&next)
        wrappedValue = next
        guard wrappedValue == next else { throw TableIssue.stale }
    }
}

extension View {
    func tablePage(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(RoomPaper())
            .tint(RoomInk.darkOrange)
    }

    func tableEditor(_ title: String, action: String = "Save", cancel: @escaping () -> Void,
                     commit: @escaping () -> Void) -> some View {
        tablePage(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action, action: commit).accessibilityIdentifier("tables.commit")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}

extension TableStatus {
    func tint() -> Color {
        switch self {
        case .waiting: RoomInk.darkOrange
        case .reserved: RoomInk.teal
        case .seated: RoomInk.lime
        case .closed, .cancelled, .missed: RoomInk.muted
        }
    }

    func symbol() -> String {
        switch self {
        case .waiting: "clock"
        case .reserved: "calendar"
        case .seated: "person.2.fill"
        case .closed: "checkmark.seal"
        case .cancelled: "xmark.circle"
        case .missed: "person.crop.circle.badge.questionmark"
        }
    }
}

/// Direct entry for large sums, plus bounded step controls for quick edits.
struct TablePriceField: View {
    let title: String
    @Binding var amount: Int
    let maximum: Int
    var step = 1
    @FocusState private var editing: Bool
    @State private var empty = false

    var body: some View {
        HStack {
            Text(title)
            HStack(spacing: 3) {
                Text("$").foregroundStyle(RoomInk.muted)
                TextField("0", text: entry())
                    .focused($editing)
                    .keyboardType(.numberPad)
                    .monospacedDigit()
                    .frame(minWidth: 48, maxWidth: 84)
                    .accessibilityLabel(title + " in dollars")
            }
            Spacer()
            Stepper(title, value: $amount, in: 0...maximum, step: step)
                .labelsHidden().accessibilityValue(shiftMoney(amount))
        }
        .onChange(of: editing) { if !editing { empty = false } }
    }

    private func entry() -> Binding<String> {
        Binding(get: { editing && empty && amount == 0 ? "" : String(amount) }, set: { text in
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                empty = true
                amount = 0
            } else if value.allSatisfy(\.isNumber), let number = Int(value), (0...maximum).contains(number) {
                empty = false
                amount = number
            }
        })
    }
}

struct TableDesk: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var stationDraft: TableStation?
    @State private var booking: TableDraft?
    @State private var warning: String?

    var body: some View {
        let report = TableReport(book: book, plan: plan)
        List {
            if book.stations.isEmpty { starter() }
            else {
                summary(report)
                notices(report)
                hostTools()
                serviceTools()
            }
            if !book.parties.isEmpty && book.stations.isEmpty { partyDirectory() }
        }
        .tablePage("Table service")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { stationDraft = book.newStation() } label: { Label("New table", systemImage: "plus") }
                    .disabled(book.stations.count >= 48).accessibilityIdentifier("tables.add")
            }
        }
        .sheet(item: $stationDraft) { item in
            NavigationStack { TableStationEditor(plan: plan, book: $book, table: item) }
        }
        .sheet(item: $booking) { draft in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: draft) }
        }
        .opsWarning($warning)
    }

    private func starter() -> some View {
        Section {
            Text("Set the floor").font(.title2.bold())
            Text("Choose a layout for the open rooms in \(plan.title). You can change each table’s terms before taking reservations.")
            ForEach(TableLayout.allCases, id: \.self) { option in layoutButton(option) }
            Button("Add one table") { stationDraft = book.newStation() }
        } footer: {
            Text("Tables use places from the desk layout. Reservations and payments are simulated locally.")
        }.listRowBackground(RoomInk.surface)
    }

    private func layoutButton(_ layout: TableLayout) -> some View {
        Button {
            do { try $book.applyToTables { try $0.install(layout, plan: plan) } }
            catch { warning = error.localizedDescription }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label(layout.rawValue, systemImage: "square.grid.3x2").font(.headline)
                Text(layout.preview(plan)).font(.footnote).foregroundStyle(RoomInk.muted)
            }.padding(.vertical, 4)
        }.accessibilityIdentifier("tables.layout." + layout.rawValue)
    }

    private func summary(_ report: TableReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                RoomCaption(title: plan.title, color: RoomInk.teal)
                Text("\(report.guests(.seated)) seated").font(.roomDisplay(32))
                Text("\(report.capacity) seats in service · \(report.guests(.waiting)) guests waiting")
                    .foregroundStyle(RoomInk.muted).font(.subheadline)
                ProgressView(value: Double(report.utilization()), total: 100).tint(RoomInk.teal)
                Text("\(report.utilization())% of table time booked").font(.caption.monospacedDigit())
            }.padding(.vertical, 6)
            Button { booking = TableDraft(request: book.newRequest(plan: plan)) } label: {
                RoomActionLabel(title: "New party", symbol: "person.badge.plus")
            }.buttonStyle(.plain).disabled(book.parties.count >= 128).accessibilityIdentifier("tables.newParty")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func notices(_ report: TableReport) -> some View {
        let findings = report.warnings()
        if !findings.isEmpty {
            Section("Check the plan") {
                ForEach(findings, id: \.self) { text in
                    Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(RoomInk.darkOrange)
                }
                ForEach(report.affectedVisits()) { party in TablePartyLink(plan: plan, book: $book, party: party) }
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func hostTools() -> some View {
        Section("Host stand") {
            NavigationLink {
                TableFloor(plan: plan, book: $book)
            } label: {
                Label("Floor & timeline · \(book.stations.count)", systemImage: "rectangle.grid.2x2")
            }.accessibilityIdentifier("tables.floor")
            NavigationLink {
                TableOpeningView(plan: plan, book: $book)
            } label: {
                Label("Find openings", systemImage: "calendar.badge.clock")
            }.accessibilityIdentifier("tables.openings")
            partyDirectory()
            NavigationLink {
                TableWaitlist(plan: plan, book: $book)
            } label: {
                Label("Match waitlist · \(book.count(.waiting))", systemImage: "person.2.badge.gearshape")
            }.accessibilityIdentifier("tables.waitlist")
        }.listRowBackground(RoomInk.surface)
    }

    private func partyDirectory() -> some View {
        NavigationLink {
            TableDirectory(plan: plan, book: $book)
        } label: {
            Label("Parties · \(book.parties.count)", systemImage: "person.3")
        }.accessibilityIdentifier("tables.parties")
    }

    private func serviceTools() -> some View {
        let active = book.parties.filter { $0.status == .seated }
        let count = active.flatMap(\.orders).count(where: \.active)
        return Section {
            NavigationLink {
                TableDocket(plan: plan, book: $book)
            } label: {
                Label("Service queue · \(count)", systemImage: "tray.full")
            }.accessibilityIdentifier("tables.queue")
            NavigationLink {
                TableRunnerView(plan: plan, book: book)
            } label: {
                Label("Service runners", systemImage: "person.2.wave.2")
            }.accessibilityIdentifier("tables.runners")
            NavigationLink {
                TableAnalytics(plan: plan, book: $book)
            } label: {
                Label("Occupancy & closeout", systemImage: "chart.bar.xaxis")
            }.accessibilityIdentifier("tables.report")
            ForEach(active) { party in TablePartyLink(plan: plan, book: $book, party: party) }
        } header: {
            Text("Service")
        } footer: {
            Text("Payments simulate whole dollars. Table activity stays in this night file and does not change the desk projection.")
        }.listRowBackground(RoomInk.surface)
    }
}

struct TablePartyLink: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let party: TableParty

    var body: some View {
        NavigationLink {
            TableVisitView(plan: plan, book: $book, id: party.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                heading()
                Text(detail()).font(.subheadline).foregroundStyle(RoomInk.muted)
                if party.status == .seated { serviceSummary() }
            }
            .padding(.vertical, 3).accessibilityElement(children: .combine)
        }.accessibilityIdentifier("tables.party." + party.request.label)
    }

    private func heading() -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(party.request.label).font(.headline).fixedSize()
                Spacer()
                Text(party.status.rawValue).fixedSize()
            }
            VStack(alignment: .leading) {
                Text(party.request.label).font(.headline)
                Text(party.status.rawValue)
            }
        }.foregroundStyle(party.status.tint())
    }

    private func detail() -> String {
        var fields = ["\(party.request.size) guests", party.request.window(plan)]
        if let station = book.station(party.stationID) { fields.append(station.name) }
        return fields.joined(separator: " · ")
    }

    private func serviceSummary() -> some View {
        let pending = party.orders.count(where: \.active)
        return Text("\(pending) open items · \(shiftMoney(party.balance)) due")
            .font(.footnote.monospacedDigit()).foregroundStyle(RoomInk.ink)
    }
}

private struct TableDirectory: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var query = ""
    @State private var status: TableStatus?
    @State private var draft: TableDraft?

    var body: some View {
        let matches = book.search(query, status: status)
        List {
            filters()
            Section("Parties · \(matches.count)") {
                if matches.isEmpty { emptyResults() }
                ForEach(matches) { party in TablePartyLink(plan: plan, book: $book, party: party) }
            }.listRowBackground(RoomInk.surface)
        }
        .tablePage("Parties")
        .searchable(text: $query, prompt: "Party, table, note or room")
        .toolbar {
            Button { draft = TableDraft(request: book.newRequest(plan: plan)) } label: {
                Label("New party", systemImage: "plus")
            }.disabled(book.parties.count >= 128)
        }
        .sheet(item: $draft) { item in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: item) }
        }
    }

    private func filters() -> some View {
        Picker("Status", selection: $status) {
            Text("All").tag(TableStatus?.none)
            ForEach(TableStatus.allCases, id: \.self) { key in
                Text("\(key.rawValue) · \(book.count(key))").tag(Optional(key))
            }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func emptyResults() -> some View {
        if book.parties.isEmpty {
            Text("Use + to add a reservation or waitlist entry.")
        } else {
            Button("Clear filters") { query = ""; status = nil }
        }
    }
}
