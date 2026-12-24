import SwiftUI
import UniformTypeIdentifiers

struct NightFileDesk: View {
    @ObservedObject var store: NightStore
    @EnvironmentObject private var studio: RoomtoneStudio
    @State private var draft: NightFile?
    @State private var transfer: NightCopyAction?
    @State private var exporting: RoomtonePlanFile?
    @State private var showExporter = false
    @State private var review: NightPlanAction?
    @State private var clearing: NightDepartment?
    @State private var deleting = false

    var body: some View {
        List {
            if let file = store.current {
                heading(file)
                departments(file)
                planActions(file)
                sharing(file)
                status(file)
            }
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .navigationTitle("Night file").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Files", action: store.close).accessibilityIdentifier("night.files")
            }
            ToolbarItemGroup(placement: .primaryAction) { historyButtons() }
        }
        .navigationDestination(for: NightDepartment.self) { section in
            if let file = store.current { department(section, file) }
        }
        .sheet(item: $draft) { file in NightDetails(store: store, draft: file) }
        .sheet(item: $transfer, onDismiss: presentExport) { action in
            if let file = store.current {
                NightCopyPicker(source: file, action: action) { copy in finishCopy(copy, action) }
            }
        }
        .sheet(item: $review) { action in
            if let file = store.current { NightPlanReview(store: store, file: file, action: action) }
        }
        .fileExporter(isPresented: $showExporter, document: exporting, contentType: .json,
                      defaultFilename: "Roomtone Night") { result in
            exporting = nil
            if case .failure(let error) = result { store.warning = error.localizedDescription }
        }
        .alert("Clear this book?", isPresented: Binding(get: { clearing != nil },
                                                        set: { if !$0 { clearing = nil } }),
               presenting: clearing) { section in
            Button("Clear", role: .destructive) { store.clear(section) }
            Button("Cancel", role: .cancel) {}
        } message: { section in
            Text("Remove all records from \(section.rawValue) in this night file only. Undo is available until you leave the file.")
        }
        .alert("Delete archived night?", isPresented: $deleting) {
            Button("Delete night", role: .destructive) { store.deleteArchived() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("All three books and the saved setup will be permanently removed from this device.") }
    }

    private func heading(_ file: NightFile) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 7) {
                RoomCaption(title: file.archived ? "Archived" : file.pinned ? "Pinned" : "Working copy", color: RoomInk.teal)
                Text(file.plan.title).font(.roomDisplay(28))
                Text(nightSchedule(file.plan)).font(.subheadline.monospacedDigit())
                Text("\(file.plan.expectedGuests) guests · \(file.plan.theme.title)").foregroundStyle(RoomInk.muted)
                if !file.notes.isEmpty { Text(file.notes).font(.subheadline).textSelection(.enabled) }
            }.padding(.vertical, 6)
            if let card = store.shelf.cards.first(where: { $0.id == file.id }) {
                fileInfo(card)
            }
            if !file.archived {
                Button { draft = file } label: { Label("Name, date and notes", systemImage: "square.and.pencil") }
            }
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func fileInfo(_ card: NightCard) -> some View {
        let overlaps = store.shelf.overlaps(with: card)
        if !card.archived && !overlaps.isEmpty {
            DisclosureGroup("Overlapping plans · \(overlaps.count)") {
                ForEach(overlaps) { match in
                    VStack(alignment: .leading) {
                        Text(match.plan.title)
                        Text(nightSchedule(match.plan)).font(.caption).foregroundStyle(RoomInk.muted)
                    }
                }
            }
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(card.size), countStyle: .file)
        Text("Edited \(card.updated.formatted(RoomClock.recorded)) · \(size)").font(.caption).foregroundStyle(RoomInk.muted)
    }

    private func departments(_ file: NightFile) -> some View {
        Section {
            ForEach(NightDepartment.allCases) { section in
                NavigationLink(value: section) {
                    Label {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section.rawValue).font(.headline)
                            Text(section.summary(in: file)).font(.subheadline).foregroundStyle(RoomInk.muted)
                        }.padding(.vertical, 5)
                    } icon: { Image(systemName: section.symbol) }
                }
                .accessibilityIdentifier("night." + section.rawValue)
                .disabled(file.archived)
                .swipeActions(allowsFullSwipe: false) {
                    if !file.archived && section.hasRecords(in: file) {
                        Button("Clear", role: .destructive) { clearing = section }
                    }
                }
            }
        } header: {
            Text("Books")
        } footer: {
            Text(file.archived ? "Reopen the file to work with its books." : "Edits save on this device. Undo up to 20 changes while this file is open.")
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func department(_ section: NightDepartment, _ file: NightFile) -> some View {
        switch section {
        case .tables: TableDesk(plan: file.plan, book: store.binding(\.tables, in: file))
        case .finance: FinanceDesk(plan: file.plan, book: store.binding(\.finance, in: file))
        case .handover: HandoverDesk(plan: file.plan, book: store.binding(\.handover, in: file))
        }
    }

    private func planActions(_ file: NightFile) -> some View {
        Section {
            if file.plan == studio.plan {
                Label("Matches the working plan", systemImage: "checkmark.circle").foregroundStyle(RoomInk.teal)
            } else {
                if !file.archived {
                    Button { review = .fromDesk } label: { Label("Review desk changes", systemImage: "arrow.down.doc") }
                }
                Button { review = .toDesk } label: { Label("Review for desk", systemImage: "arrow.up.doc") }
            }
            NavigationLink {
                NightOutlook(plan: file.plan, forecast: RoomtoneProjection.calculate(file.plan))
            } label: { Label("Hourly forecast", systemImage: "chart.bar.xaxis") }
        } header: { Text("Saved setup") } footer: {
            Text("The file holds a copy of the plan. Updates to the desk or a live shift stay separate.")
        }.listRowBackground(RoomInk.surface)
    }

    private func sharing(_ file: NightFile) -> some View {
        Section {
            NavigationLink {
                NightReviewPage(review: NightReview(file: file))
            } label: { Label("Night review", systemImage: "list.bullet.clipboard") }
            ShareLink(item: file.brief(includeNotes: false)) { Label("Share summary", systemImage: "square.and.arrow.up") }
            if !file.notes.isEmpty {
                ShareLink(item: file.brief(includeNotes: true)) { Label("Share with notes", systemImage: "note.text") }
            }
            Button { transfer = .duplicate } label: { Label("Duplicate night", systemImage: "doc.on.doc") }
            Button { transfer = .export } label: { Label("Export night file", systemImage: "folder") }
        } footer: {
            Text("Summaries include department totals. Choose which books and notes to include in a file export.")
        }.listRowBackground(RoomInk.surface)
    }

    private func status(_ file: NightFile) -> some View {
        Section {
            if !file.archived {
                Button(action: store.togglePin) {
                    Label(file.pinned ? "Unpin file" : "Pin file", systemImage: file.pinned ? "pin.slash" : "pin")
                }
            }
            Button(action: store.toggleArchive) {
                Label(file.archived ? "Reopen night" : "Archive night", systemImage: "archivebox")
            }
            if file.archived {
                Button(role: .destructive) { deleting = true } label: { Label("Delete night", systemImage: "trash") }
            }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func historyButtons() -> some View {
        Button { store.travel(backward: true) } label: {
            Label("Undo night edit", systemImage: "arrow.uturn.backward")
        }.disabled(!store.canUndo).accessibilityIdentifier("night.undo")
        Button { store.travel(backward: false) } label: {
            Label("Redo night edit", systemImage: "arrow.uturn.forward")
        }.disabled(!store.canRedo).accessibilityIdentifier("night.redo")
    }

    private func finishCopy(_ file: NightFile, _ action: NightCopyAction) {
        transfer = nil
        if action == .export {
            do {
                exporting = try RoomtonePlanFile(contents: NightDocument.encode(file))
            } catch { store.warning = error.localizedDescription }
        } else {
            store.create(file)
        }
    }

    private func presentExport() {
        if exporting != nil { showExporter = true }
    }
}
