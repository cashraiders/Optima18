import SwiftUI

struct TableFloor: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var room: TableRoom?
    @State private var query = ""
    @State private var slot = 0
    @State private var opening = 0
    @State private var draft: TableStation?

    var body: some View {
        let all = book.floor(plan, room: room, query: query)
        let visible = all.filter { opening == 0 || $0.vacantSpan(at: slot) >= opening }
        List {
            selectors()
            Section {
                if visible.isEmpty { clearFilters() }
                ForEach(visible) { row in floorRow(row) }
            } header: {
                Text("\(visible.count) tables · \(plan.clock(at: slot))")
            } footer: {
                Text("The marker follows the selected time. A booking needs room for its reset before the next party.")
            }.listRowBackground(RoomInk.surface)
            legend()
        }
        .tablePage("Floor & timeline")
        .searchable(text: $query, prompt: "Table, room or step-free")
        .toolbar {
            Button { draft = book.newStation(room: room ?? .main) } label: {
                Label("Add table", systemImage: "plus")
            }.disabled(book.stations.count >= 48)
        }
        .sheet(item: $draft) { item in
            NavigationStack { TableStationEditor(plan: plan, book: $book, table: item) }
        }
    }

    private func selectors() -> some View {
        Section {
            Stepper("At \(plan.clock(at: slot))", value: $slot, in: 0...(plan.durationHours * 4 - 1))
                .font(.headline.monospacedDigit())
            Picker("Room", selection: $room) {
                Text("All rooms").tag(TableRoom?.none)
                ForEach(TableRoom.allCases, id: \.self) { item in Text(item.name).tag(Optional(item)) }
            }
            Picker("Available for", selection: $opening) {
                Text("Show all").tag(0)
                ForEach([1, 2, 4, 6, 8, 12], id: \.self) { n in Text("\(n * 15) min").tag(n) }
            }
        }.listRowBackground(RoomInk.night)
    }

    private func clearFilters() -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No matching tables at this time.").foregroundStyle(RoomInk.muted)
            Button("Show all tables") { room = nil; query = ""; opening = 0 }
        }
    }

    private func floorRow(_ row: TableTimeline) -> some View {
        NavigationLink {
            TableStationView(plan: plan, book: $book, id: row.id, slot: slot)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.station.name).font(.headline)
                Text("\(row.station.room.name) · \(row.station.seats) seats").font(.footnote).foregroundStyle(RoomInk.muted)
                TableTimeStrip(row: row, marker: slot)
                Text(row.status(at: slot)).font(.subheadline)
            }.padding(.vertical, 4).accessibilityElement(children: .combine)
        }
    }

    private func legend() -> some View {
        Section("Timeline key") {
            ForEach([TableStatus.reserved, .seated, .closed], id: \.self) { status in
                Label(status.rawValue, systemImage: "square.fill").foregroundStyle(status.tint())
            }
            Label("Reset", systemImage: "square.fill").foregroundStyle(RoomInk.darkOrange)
            Label("Free", systemImage: "square.fill").foregroundStyle(RoomInk.line)
        }.listRowBackground(RoomInk.surface)
    }
}

private struct TableTimeStrip: View {
    let row: TableTimeline
    let marker: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<row.end, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(tint(row.occupancy(at: index)))
                    .frame(height: marker == index ? 21 : 12)
                    .overlay {
                        if marker == index { RoundedRectangle(cornerRadius: 2).strokeBorder(RoomInk.ink, lineWidth: 1.5) }
                    }
            }
        }.frame(height: 22).accessibilityHidden(true)
    }

    private func tint(_ state: TableOccupancy) -> Color {
        switch state {
        case .unavailable: RoomInk.night
        case .reset: RoomInk.darkOrange
        case .free: RoomInk.line
        case .booked(let party): party.status.tint()
        }
    }
}

private struct TableStationView: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let id: UUID
    let slot: Int
    @State private var settings: TableStation?
    @State private var draft: TableDraft?
    @State private var deleting = false
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let table = book.station(id)
        List {
            if let table {
                let row = book.timeline(table, plan: plan)
                heading(row)
                turns(row)
                openings(row)
                tools(row)
            } else { Text("This table was removed.") }
        }
        .tablePage(table?.name ?? "Table")
        .sheet(item: $settings) { item in
            NavigationStack { TableStationEditor(plan: plan, book: $book, table: item) }
        }
        .sheet(item: $draft) { item in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: item) }
        }
        .confirmationDialog("Remove this table?", isPresented: $deleting) {
            Button("Remove table", role: .destructive, action: remove)
        }
        .opsWarning($warning)
    }

    private func heading(_ row: TableTimeline) -> some View {
        Section {
            Text(row.station.room.name).font(.title3.bold())
            Text(row.station.features()).foregroundStyle(RoomInk.muted)
            TableTimeStrip(row: row, marker: slot)
            Text("\(plan.clock(at: slot)) · \(row.status(at: slot))").font(.subheadline.monospacedDigit())
            if row.vacantSpan(at: slot) > 0 {
                Button("Reserve at \(plan.clock(at: slot))") { begin(row, at: slot) }
                    .disabled(book.parties.count >= 128)
            }
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func turns(_ row: TableTimeline) -> some View {
        if !row.visits.isEmpty {
            Section("Visits · \(row.busyQuarters() * 15) min booked") {
                ForEach(row.visits) { item in TablePartyLink(plan: plan, book: $book, party: item) }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func openings(_ row: TableTimeline) -> some View {
        let gaps = row.gaps()
        return Section("Book an opening") {
            if gaps.isEmpty { Text("No openings in the current plan.").foregroundStyle(RoomInk.muted) }
            ForEach(gaps, id: \.lowerBound) { gap in
                Button { begin(row, at: gap.lowerBound) } label: {
                    LabeledContent(TableText.window(plan, start: gap.lowerBound, end: gap.upperBound),
                                   value: "\(gap.count * 15) min")
                }.disabled(book.parties.count >= 128)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func begin(_ row: TableTimeline, at slot: Int) {
        var request = book.newRequest(for: row.station, start: slot, plan: plan)
        request.span = min(request.span, row.vacantSpan(at: slot))
        draft = TableDraft(request: request, stationID: row.id)
    }

    private func tools(_ row: TableTimeline) -> some View {
        Section {
            Button("Edit table") { settings = row.station }
            Button("Duplicate settings") { duplicate(row.station) }.disabled(book.stations.count >= 48)
            Button("Remove table", role: .destructive) { deleting = true }.disabled(!row.visits.isEmpty)
        } footer: {
            Text("Tables linked to visits stay on file. Pause a table with no upcoming visits to stop new reservations.")
        }.listRowBackground(RoomInk.surface)
    }

    private func duplicate(_ station: TableStation) {
        var copy = station
        let fresh = book.newStation()
        copy.id = fresh.id
        copy.name = fresh.name
        copy.paused = false
        settings = copy
    }

    private func remove() {
        do {
            try $book.applyToTables { try $0.removeStation(id) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

struct TableStationEditor: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State var table: TableStation
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let visits = book.visits(at: table.id)
        Form {
            location(visits)
            terms()
            availability(visits)
        }
        .tableEditor(book.station(table.id) == nil ? "New table" : "Edit table", cancel: { dismiss() }, commit: save)
        .opsWarning($warning)
    }

    private func location(_ visits: [TableParty]) -> some View {
        Section("Location") {
            TextField("Table name", text: $table.name).accessibilityIdentifier("tables.name")
            Picker("Room", selection: $table.room) {
                ForEach(TableRoom.allCases, id: \.self) { room in
                    Text(room.name + (room.isOpen(in: plan) ? "" : " · closed")).tag(room)
                }
            }.disabled(!visits.isEmpty)
            Stepper("Seats · \(table.seats)", value: $table.seats, in: 1...24)
            Toggle("Step-free access", isOn: $table.stepFree)
        }
    }

    private func terms() -> some View {
        Section {
            TablePriceField(title: "Minimum", amount: $table.minimum, maximum: 10_000, step: 25)
            Stepper("Reset · \(table.reset * 15) min", value: $table.reset, in: 0...4)
        } footer: {
            Text("Changes to minimum spend apply to new reservations. Reset time is checked against every turn.")
        }
    }

    private func availability(_ visits: [TableParty]) -> some View {
        Section {
            Toggle("Pause reservations", isOn: $table.paused).disabled(visits.contains { $0.status != .closed })
            if !table.room.isOpen(in: plan) {
                Text("This room is closed in the current plan.").foregroundStyle(RoomInk.darkOrange)
            }
        }
    }

    private func save() {
        do {
            try $book.applyToTables { try $0.save(table) }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}
