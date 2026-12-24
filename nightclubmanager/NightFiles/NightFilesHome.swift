import SwiftUI
import UniformTypeIdentifiers

struct NightFilesHome: View {
    @ObservedObject var store: NightStore
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var venue: RoomtoneVenueContainer
    @Environment(\.dismiss) private var dismiss
    @State private var query = NightQuery()
    @State private var picker = false
    @State private var importing = false
    @State private var source: URL?
    @State private var incoming: NightFile?

    var body: some View {
        NavigationStack {
            if let file = store.current {
                NightFileDesk(store: store).id(file.id)
            } else {
                shelf()
            }
        }
        .task { await store.reload() }
        .tint(RoomInk.darkOrange)
        .opsWarning($store.warning)
        .sheet(isPresented: $picker) {
            NightSourcePicker(calendar: venue.operations.book.calendar) { plan in
                picker = false
                create(plan)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: selected)
        .task(id: source) { await readImport() }
        .sheet(item: $incoming) { file in
            NightCopyPicker(source: file, action: .importFile) { copy in
                incoming = nil
                add(copy)
            }
        }
    }

    private func shelf() -> some View {
        List {
            if store.ready {
                creation()
                if !store.shelf.unreadable.isEmpty { unreadableFiles() }
                if !store.shelf.cards.isEmpty { listing() }
            } else {
                loading()
            }
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .navigationTitle("Night files").navigationBarTitleDisplayMode(.inline)
        .toolbar { controls() }
    }

    @ToolbarContentBuilder private func controls() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }.accessibilityIdentifier("nights.done")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button(action: { importing = true }) { Label("Import night file", systemImage: "square.and.arrow.down") }
                    .disabled(source != nil)
                Button { Task { await store.reload() } } label: { Label("Reload files", systemImage: "arrow.clockwise") }
            } label: { Label("File actions", systemImage: "ellipsis.circle") }
            .disabled(!store.ready)
        }
    }

    private func loading() -> some View {
        Section {
            if store.warning == nil { ProgressView("Opening files…") }
            Button("Reload night files") { Task { await store.reload() } }
        }.listRowBackground(RoomInk.surface)
    }

    private func creation() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                RoomCaption(title: "From the desk", color: RoomInk.teal)
                Text(studio.plan.title).font(.roomDisplay(27))
                Text(nightSchedule(studio.plan)).foregroundStyle(RoomInk.muted).font(.subheadline)
                Button { create(studio.plan) } label: {
                    RoomActionLabel(title: "Start night file", symbol: "folder.badge.plus")
                }.buttonStyle(.plain).accessibilityIdentifier("nights.start")
            }.padding(.vertical, 6)
            Button { picker = true } label: {
                Label("Choose a booking or rehearsal", systemImage: "calendar")
            }
        } footer: {
            Text("Each file keeps its own plan, tables, financial desk and shift handover. Use the menu to import a shared night.")
        }.listRowBackground(RoomInk.night)
    }

    private func unreadableFiles() -> some View {
        Section {
            ForEach(store.shelf.unreadable, id: \.self) { id in
                Label("Unavailable · \(id.uuidString.prefix(8))", systemImage: "exclamationmark.triangle")
            }
        } footer: {
            Text("These files are untouched. Check device access or app version and reload the shelf.")
        }.listRowBackground(RoomInk.blush)
    }

    private func listing() -> some View {
        let matches = query.results(store.shelf.cards)
        return Section {
            filters()
            if matches.isEmpty {
                Button("No matching files · Clear filters") { query = .init(scope: .all) }
            }
            ForEach(matches) { card in
                Button {
                    store.open(card.id)
                } label: { fileRow(card) }
                .buttonStyle(.plain).accessibilityIdentifier("nights.file")
            }
        } header: {
            Text("On device · \(store.shelf.cards.count) of \(NightShelf.maximum) · \(store.shelf.storageLabel())")
        } footer: {
            Text("Pinned nights appear first. Archive a night to lock its books or delete it.")
        }.listRowBackground(RoomInk.surface)
    }

    private func filters() -> some View {
        VStack(spacing: 10) {
            Picker("Show", selection: $query.scope) {
                ForEach(NightQuery.Scope.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(RoomInk.muted)
                TextField("Name, date, artist or notes", text: $query.term)
                if !query.term.isEmpty {
                    Button { query.term = "" } label: { Label("Clear search", systemImage: "xmark.circle.fill").labelStyle(.iconOnly) }
                }
            }
            Picker("In use", selection: $query.department) {
                Text("Any book").tag(NightDepartment?.none)
                ForEach(NightDepartment.allCases) { Text($0.rawValue).tag(Optional($0)) }
            }
            Picker("Order", selection: $query.order) {
                ForEach(NightQuery.Order.allCases, id: \.self) { Text($0.rawValue) }
            }
        }.buttonStyle(.borderless)
    }

    private func fileRow(_ card: NightCard) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(card.plan.title).font(.headline)
                Text(nightSchedule(card.plan)).font(.subheadline)
                Text(card.setupSummary()).font(.footnote).foregroundStyle(RoomInk.muted)
                if card.archived { Label("Archived", systemImage: "lock").font(.caption) }
                if card.pinned { Label("Pinned", systemImage: "pin.fill").font(.caption).foregroundStyle(RoomInk.lime) }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 5).contentShape(Rectangle())
    }

    private func create(_ plan: RoomtonePlan) {
        add(NightFile(plan: plan))
    }

    private func add(_ file: NightFile) {
        guard store.create(file) else { return }
        query = NightQuery()
    }

    private func selected(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url): source = url
        case .failure(let error): store.warning = error.localizedDescription
        }
    }

    private func readImport() async {
        guard let source else { return }
        defer { self.source = nil }
        do { incoming = try await NightDocument.readSelection(source) }
        catch { if !Task.isCancelled { store.warning = error.localizedDescription } }
    }
}

func nightSchedule(_ plan: RoomtonePlan) -> String {
    let end = plan.clock(at: plan.durationHours * 4)
    let extra = plan.openingHour + plan.durationHours >= 24 ? " (+1)" : ""
    return "\(plan.eventDate.formatted(RoomClock.eventDay)) · \(plan.clock(at: 0)) – \(end)\(extra)"
}

private struct NightSourcePicker: View {
    let calendar: SeasonBook
    let choose: (RoomtonePlan) -> Void
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                bookings()
                rehearsals()
            }
            .navigationTitle("Start from a plan").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func bookings() -> some View {
        Section("Season calendar") {
            if calendar.bookings.isEmpty { Text("Schedule a night in Operations to use a booking here.") }
            ForEach(calendar.bookings.sorted(by: SeasonBook.chronological)) { booking in
                if let plan = try? booking.scheduledPlan() {
                    source(plan, caption: booking.confirmed ? "Confirmed" : "On hold")
                }
            }
        }
    }

    private func rehearsals() -> some View {
        Section("Saved rehearsals") {
            if studio.runs.isEmpty { Text("Run a rehearsal on the desk to save your first take.") }
            ForEach(studio.runs) { run in
                source(run.plan, caption: "Saved " + run.date.formatted(RoomClock.recorded))
            }
            if studio.hasOlderRuns { Button("Load earlier takes") { studio.loadEarlierRuns() } }
        }
    }

    private func source(_ plan: RoomtonePlan, caption: String) -> some View {
        Button { choose(plan) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.title).font(.headline)
                Text(nightSchedule(plan))
                Text(caption).font(.caption).foregroundStyle(RoomInk.muted)
            }
        }
    }
}
