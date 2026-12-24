import SwiftUI

struct HandoverLostFound: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var draft: HandoverRecord?
    @State private var scope = HandoverProperty.Scope.open
    @State private var query = ""

    var body: some View {
        List {
            tools()
            results()
        }.handoverPage("Lost & found")
            .sheet(item: $draft) { item in HandoverRecordForm(clock: clock, book: $book, draft: item) }
    }

    private func tools() -> some View {
        Section {
            Button { create(.lost) } label: { Label("Report missing item", systemImage: "magnifyingglass") }
            Button { create(.found) } label: { Label("Log found item", systemImage: "plus.circle") }
            NavigationLink { HandoverLockers(clock: clock, book: $book) } label: {
                Label("Storage locations", systemImage: "archivebox")
            }
            TextField("Search descriptions and references", text: $query)
            Picker("Show", selection: $scope) {
                ForEach(HandoverProperty.Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func create(_ kind: HandoverKind) {
        draft = book.property.newRecord(kind, time: book.now)
        query = ""
        scope = .open
    }

    private func results() -> some View {
        let records = book.property.filtered(scope, query: query)
        return Section {
            if records.isEmpty {
                ContentUnavailableView("No records here", systemImage: "bag",
                                       description: Text("Add a report or adjust the search."))
            }
            ForEach(records) { record in
                NavigationLink { HandoverRecordDetail(clock: clock, book: $book, id: record.id) } label: { row(record) }
            }
        } header: {
            Text("Reports · \(records.count)")
        } footer: {
            if scope == .paired { Text("Each pair appears once under the missing report.") }
        }.listRowBackground(RoomInk.surface)
    }

    private func row(_ record: HandoverRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RoomCaption(title: clock.label(record.time) + " · " + record.kind.rawValue,
                        color: record.kind == .found ? RoomInk.teal : RoomInk.darkOrange)
            Text(record.reference + " · " + record.item.rawValue).font(.headline)
            Text(record.detail).font(.subheadline).foregroundStyle(RoomInk.muted).lineLimit(2)
            if record.match != nil || record.closed != nil {
                Text(record.state).font(.caption.bold()).foregroundStyle(RoomInk.lime)
            } else {
                let count = book.property.candidates(for: record).count
                if count > 0 { Text("Review \(count) possible matches").font(.caption).foregroundStyle(RoomInk.teal) }
            }
        }.padding(.vertical, 4)
    }
}

private struct HandoverLockers: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var unpaired = false

    var body: some View {
        let bins = book.property.inventory()
        List {
            Section {
                Toggle("Unpaired only", isOn: $unpaired)
                LabeledContent("All items in storage", value: "\(book.property.filtered(.stored).count)")
            }.listRowBackground(RoomInk.surface)
            ForEach(bins.keys.sorted(), id: \.self) { label in
                let stored = (bins[label] ?? []).filter { !unpaired || $0.match == nil }
                if !stored.isEmpty { bin(stored) }
            }
            if bins.isEmpty { ContentUnavailableView("Nothing in storage", systemImage: "archivebox") }
        }.handoverPage("Storage locations")
    }

    private func bin(_ items: [HandoverRecord]) -> some View {
        Section("\(items.first?.storage ?? "") · \(items.count)") {
            ForEach(items) { record in
                NavigationLink { HandoverRecordDetail(clock: clock, book: $book, id: record.id) } label: {
                    handoverLabel(record.reference + " · " + record.item.rawValue, record.detail,
                                  symbol: record.match == nil ? "bag" : "link")
                }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

struct HandoverRecordDetail: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HandoverRecord?
    @State private var message: String?
    @State private var removing = false
    @State private var returning = false
    @State private var partner: HandoverRecord?

    var body: some View {
        List {
            if let record = book.property.records.first(where: { $0.id == id }) {
                overview(record)
                if let paired = book.property.records.first(where: { $0.id == record.match }) {
                    pairDetails(record, other: paired)
                } else if record.closed == nil {
                    candidates(record)
                }
                actions(record)
            }
        }
        .handoverPage("Property report").handoverWarning($message)
        .sheet(item: $draft) { item in HandoverRecordForm(clock: clock, book: $book, draft: item) }
        .sheet(item: $partner) { item in
            if let record = book.property.records.first(where: { $0.id == id }) {
                HandoverPairReview(clock: clock, book: $book, record: record, other: item)
            }
        }
        .confirmationDialog("Remove this report?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove report", role: .destructive, action: remove)
        }
        .confirmationDialog("Close this report at \(clock.label(book.now))?", isPresented: $returning, titleVisibility: .visible) {
            Button("Confirm", action: close)
        } message: { Text("For a return, verify ownership first. Any linked report closes at the same time.") }
    }

    private func overview(_ item: HandoverRecord) -> some View {
        Section {
            Text(item.reference + " · " + item.item.rawValue).font(.title2.bold())
            LabeledContent("Report", value: item.kind.rawValue + " · " + clock.label(item.time))
            LabeledContent("State", value: item.state)
            if let time = item.closed { LabeledContent("Closed", value: clock.label(time)) }
            LabeledContent("Area", value: item.area.rawValue)
            if !item.color.isEmpty { LabeledContent("Color", value: item.color) }
            if !item.storage.isEmpty { LabeledContent("Storage", value: item.storage) }
            Text(item.detail).foregroundStyle(RoomInk.muted)
        }.listRowBackground(RoomInk.night)
    }

    private func pairDetails(_ item: HandoverRecord, other: HandoverRecord) -> some View {
        Section("Linked report") {
            Text(other.reference + " · " + other.kind.rawValue).font(.headline)
            Text(other.detail)
            if !other.storage.isEmpty { LabeledContent("Storage", value: other.storage) }
            if item.closed == nil { Button("Unpair reports") { book.property.separate(id) } }
        }.listRowBackground(RoomInk.surface)
    }

    private func candidates(_ item: HandoverRecord) -> some View {
        let options = book.property.candidates(for: item)
        return Section {
            if options.isEmpty { Text("No unpaired reports of the same type.").foregroundStyle(RoomInk.muted) }
            ForEach(options) { candidate in
                Button { partner = candidate } label: {
                    handoverLabel(candidate.reference + " · " + clock.label(candidate.time), candidate.detail, symbol: "link")
                }
            }
        } header: { Text("Review matches · \(options.count)") } footer: {
            Text("Suggestions compare item type, color, area, time and shared words. Verify details before pairing.")
        }.listRowBackground(RoomInk.surface)
    }

    private func actions(_ item: HandoverRecord) -> some View {
        Section {
            if item.closed == nil {
                Button("Edit report") { draft = item }
                Button(item.kind == .lost && item.match == nil ? "Withdraw report" : "Mark returned") { returning = true }
            } else { Button("Reopen report") { book.property.reopen(id) } }
            if item.match == nil { Button("Remove report", role: .destructive) { removing = true } }
        }.listRowBackground(RoomInk.surface)
    }

    private func close() {
        do { try book.property.close(id, at: book.now) } catch { message = error.localizedDescription }
    }

    private func remove() {
        do { try book.property.remove(id); dismiss() } catch { message = error.localizedDescription }
    }
}

private struct HandoverPairReview: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let record: HandoverRecord
    let other: HandoverRecord
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                comparison(record)
                comparison(other)
                decision()
            }
            .handoverPage("Compare reports").handoverWarning($message)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func comparison(_ item: HandoverRecord) -> some View {
        Section(item.kind.rawValue + " · " + item.reference) {
            LabeledContent(item.item.rawValue, value: item.color)
            LabeledContent(item.area.rawValue, value: clock.label(item.time))
            Text(item.detail)
        }.listRowBackground(RoomInk.surface)
    }

    private func decision() -> some View {
        let signals = record.similarities(other)
        return Section {
            Text("Shared details · " + (signals.isEmpty ? "Item type only" : signals.joined(separator: ", ")))
            Button(action: pair) { Label("Pair reports", systemImage: "link") }
        } footer: { Text("Pairing sets both reports aside for review. The item stays in storage until you record a return.") }
            .listRowBackground(RoomInk.surface)
    }

    private func pair() {
        do { try book.property.pair(record.id, with: other.id); dismiss() } catch { message = error.localizedDescription }
    }
}

private struct HandoverRecordForm: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var draft: HandoverRecord

    var body: some View {
        HandoverForm(title: draft.kind.rawValue + " item", save: save) {
            descriptionFields()
            location()
        }
    }

    private func descriptionFields() -> some View {
        Section {
            TextField("Reference", text: $draft.reference)
            Picker("Item", selection: $draft.item) {
                ForEach(HandoverItem.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(draft.match != nil)
            TextField("Color (optional)", text: $draft.color)
            TextField("Description", text: $draft.detail, axis: .vertical)
        } footer: { Text("Describe distinguishing features. Leave out names, contact details, account numbers and codes.") }
    }

    private func location() -> some View {
        Section {
            HandoverTime(title: "Time", clock: clock, time: $draft.time)
            handoverTeam($draft.area, title: "Area")
            if draft.kind == .found {
                TextField("Storage location", text: $draft.storage)
                let labels = book.property.inventory().values.compactMap { $0.first?.storage }.sorted()
                if !labels.isEmpty {
                    Menu("Use existing location") {
                        ForEach(labels, id: \.self) { value in Button(value) { draft.storage = value } }
                    }
                }
            }
        }
    }

    private func save() throws {
        draft.reference = draft.reference.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.detail = draft.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.storage = draft.storage.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.color = draft.color.trimmingCharacters(in: .whitespacesAndNewlines)
        try book.property.save(draft)
    }
}
