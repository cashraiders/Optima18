import SwiftUI
import UniformTypeIdentifiers

extension View {
    func opsWarning(_ message: Binding<String?>) -> some View {
        alert("Operations", isPresented: Binding(get: { message.wrappedValue != nil },
                                                 set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}

struct OperationsHome: View {
    @ObservedObject var store: OperationsStore
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var live: LiveShiftStore
    @Environment(\.dismiss) private var dismiss
    @State private var reset = false
    @State private var sectionToReset: OpsSection?
    @State private var importing = false
    @State private var source: URL?
    @State private var exporting: RoomtonePlanFile?
    @State private var exported = false

    var body: some View {
        NavigationStack {
            List {
                if store.blocked { recovery() }
                else {
                    header()
                    departmentLinks()
                    revisionActions()
                    fileActions()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden).background(RoomPaper())
            .navigationTitle("Operations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("ops.done")
                }
                ToolbarItemGroup(placement: .primaryAction) { historyButtons() }
            }
            .navigationDestination(for: OpsSection.self) { section in
                OperationsTool(store: store, section: section)
            }
        }
        .tint(RoomInk.darkOrange)
        .sheet(item: $store.review) { item in
            RevisionPicker(store: store, review: item, included: item.changed)
        }
        .sheet(item: $store.proposal) { item in DeskReview(store: store, offer: item) { dismiss() } }
        .fileExporter(isPresented: $exported, document: exporting, contentType: .json, defaultFilename: "Roomtone Operations") { result in
            if case .failure(let error) = result { store.warning = error.localizedDescription }
            exporting = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): source = url
            case .failure(let error): store.warning = error.localizedDescription
            }
        }
        .task(id: source) { await readOperations() }
        .opsWarning($store.warning)
        .confirmationDialog("Erase operations and all local revisions?", isPresented: $reset) {
            Button("Erase operations", role: .destructive) {
                do { try store.reset() } catch { store.warning = error.localizedDescription }
            }
        }
        .alert("Clear this section?", isPresented: Binding(get: { sectionToReset != nil },
                                                           set: { if !$0 { sectionToReset = nil } }),
               presenting: sectionToReset) { section in
            Button("Clear", role: .destructive) { store.resetSection(section) }
            Button("Cancel", role: .cancel) {}
        } message: { section in Text("Reset \(section.rawValue) to an empty book. Your desk plan stays unchanged.") }
    }

    private func header() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 7) {
                RoomCaption(title: "Working night · \(studio.plan.durationHours) hours", color: RoomInk.teal)
                Text(studio.plan.title).font(.roomDisplay(28))
                Text("\(studio.plan.expectedGuests) guests · \(RoomClock.label(studio.plan.openingHour)) doors")
                    .foregroundStyle(RoomInk.muted)
                if live.isActive {
                    Label("A live shift is in progress. Edits apply to the next opening.", systemImage: "clock")
                        .font(.subheadline)
                }
            }.padding(.vertical, 6)
            NavigationLink {
                OpeningCheck(store: store, plan: studio.plan)
            } label: {
                Label("Opening check", systemImage: "checklist")
            }.accessibilityIdentifier("ops.check")
        }.listRowBackground(RoomInk.night)
    }

    private func departmentLinks() -> some View {
        Section {
            ForEach(OpsSection.allCases) { section in
                NavigationLink(value: section) {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(section.rawValue).font(.headline)
                            Text(section.detail(store.book)).font(.footnote).foregroundStyle(RoomInk.muted)
                        }.padding(.vertical, 4)
                    } icon: { Image(systemName: section.symbol) }
                }
                .accessibilityIdentifier("ops." + section.route)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Clear", role: .destructive) { sectionToReset = section }
                }
            }
        } footer: {
            Text("These books stay at the venue when you change the desk. Edits save locally. Review any proposed desk changes before applying them.")
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func historyButtons() -> some View {
        Button { store.travel(backward: true) } label: {
            Label("Undo operations edit", systemImage: "arrow.uturn.backward")
        }.disabled(!store.canUndo).accessibilityIdentifier("ops.undo")
        Button { store.travel(backward: false) } label: {
            Label("Redo operations edit", systemImage: "arrow.uturn.forward")
        }.disabled(!store.canRedo).accessibilityIdentifier("ops.redo")
    }

    private func revisionActions() -> some View {
        Section {
            LabeledContent("Saved revision", value: "\(store.revision)").accessibilityIdentifier("ops.revision")
            ForEach(store.revisions.dropFirst()) { old in
                Button {
                    store.compare(old.book, source: "Revision \(old.id)", baseline: store.revision)
                } label: {
                    VStack(alignment: .leading) {
                        Text("Review revision \(old.id)")
                        Text(OpsSection.allCases.filter { store.book.changed(from: old.book).contains($0) }
                            .map(\.rawValue).joined(separator: " · ")).font(.caption).foregroundStyle(RoomInk.muted)
                    }
                }
            }
        } footer: {
            Text("Undo up to 24 edits while Roomtone is open. The two previous saved revisions are also available after relaunch.")
        }.listRowBackground(RoomInk.surface)
    }

    private func fileActions() -> some View {
        Section {
            Button { exportOperations() } label: {
                Label("Export operations", systemImage: "square.and.arrow.up")
            }
            Button { importing = true } label: {
                Label(source == nil ? "Import operations" : "Reading operations…", systemImage: "square.and.arrow.down")
            }.disabled(source != nil)
        } footer: {
            Text("The file contains all five books, including names and notes. It excludes the desk, live history and connection settings. You can import sections separately.")
        }.listRowBackground(RoomInk.surface)
    }

    private func recovery() -> some View {
        Section {
            Text("Operations could not open. Your shifts and desk are still available.")
            Button("Try again") { store.reload() }
            Button("Erase operations", role: .destructive) { reset = true }
        } footer: { Text("Erasing removes the saved revisions. Exported copies in Files are unaffected.") }
    }

    private func exportOperations() {
        do {
            exporting = try RoomtonePlanFile(contents: OperationsDocument.encode(store.book))
            exported = true
        } catch { store.warning = error.localizedDescription }
    }

    private func readOperations() async {
        guard let source else { return }
        let start = store.revision
        defer { if self.source == source { self.source = nil } }
        do {
            let item = try await OperationsDocument.readSelection(source)
            try Task.checkCancellation()
            store.compare(item, source: "Imported file", baseline: start)
        } catch {
            if !Task.isCancelled { store.warning = error.localizedDescription }
        }
    }
}

private struct OperationsTool: View {
    @ObservedObject var store: OperationsStore
    let section: OpsSection
    @EnvironmentObject private var studio: RoomtoneStudio

    var body: some View {
        let plan = studio.plan
        let review: (RoomtonePlan) -> Void = { store.propose($0, desk: plan) }
        switch section {
        case .calendar: SeasonPlanner(book: store.binding(\.calendar), plan: plan, propose: review)
        case .crew: CrewDesk(book: store.binding(\.crew), plan: plan, propose: review)
        case .supply: SupplyDesk(book: store.binding(\.supply), plan: plan, propose: review)
        case .program: ProgramDesk(book: store.binding(\.program), plan: plan, propose: review)
        case .guests: GuestDesk(book: store.binding(\.guests), plan: plan, propose: review)
        }
    }
}

private struct RevisionPicker: View {
    @ObservedObject var store: OperationsStore
    let review: OperationsReview
    @State var included: Set<OpsSection>
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(OpsSection.allCases.filter(review.changed.contains)) { section in
                        Button { toggle(section) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(section.rawValue).font(.headline)
                                    Text("Current · " + section.detail(store.book))
                                    Text("Incoming · " + section.detail(review.book)).foregroundStyle(RoomInk.teal)
                                }.foregroundStyle(RoomInk.ink)
                            } icon: {
                                Image(systemName: included.contains(section) ? "checkmark.circle.fill" : "circle")
                            }
                        }.accessibilityAddTraits(included.contains(section) ? .isSelected : [])
                    }
                } footer: {
                    Text("Replace only checked sections. Identical sections are hidden. The whole selection becomes one undoable edit.")
                }
            }
            .navigationTitle(review.source)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Restore") {
                        do { try store.restore(review, include: included) }
                        catch { message = error.localizedDescription }
                    }.disabled(included.isEmpty)
                }
            }
            .opsWarning($message)
        }
    }

    private func toggle(_ key: OpsSection) {
        if included.contains(key) { included.remove(key) }
        else { included.insert(key) }
    }
}

private struct DeskReview: View {
    @ObservedObject var store: OperationsStore
    let offer: DeskProposal
    let finished: () -> Void
    @State private var message: String?
    @EnvironmentObject var studio: RoomtoneStudio
    @EnvironmentObject var router: RoomtoneCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Changes") { rows(offer.differences()) }
                Section { rows(offer.effects()) } header: {
                    Text("Desk rehearsal")
                } footer: {
                    Text("Applies to the desk as one edit. Use Undo on the desk to reverse it. Existing live shifts keep their opening plan.")
                }
            }
            .navigationTitle("Review plan").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: accept).accessibilityIdentifier("ops.apply")
                }
            }.opsWarning($message)
        }
    }

    private func rows(_ values: [DeskProposal.Difference]) -> some View {
        ForEach(values) { field in
            VStack(alignment: .leading, spacing: 5) {
                Text(field.id).font(.caption).foregroundStyle(RoomInk.muted)
                Text(field.old + " → " + field.new).font(.body.monospacedDigit())
            }.accessibilityElement(children: .combine)
        }
    }

    private func accept() {
        do {
            try store.apply(offer, to: studio)
            finished()
            router.returnToDesk()
        } catch { message = error.localizedDescription }
    }
}

