import SwiftUI

struct HandoverComposer: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var options = HandoverOptions()
    @State private var draft: HandoverReceipt?
    @State private var saved: UUID?

    var body: some View {
        let brief = HandoverBrief(book: book, clock: clock, options: options)
        List {
            sections()
            optionsPanel()
            if !options.topics.isEmpty {
                preview(brief)
                actions(brief)
            }
            if let id = saved { savedLink(id) }
        }.handoverPage("Handover brief")
            .sheet(item: $draft) { item in
                HandoverSignOff(book: $book, draft: item) { saved = $0 }
            }
    }

    private func sections() -> some View {
        Section("Sections") {
            ForEach(HandoverTopic.allCases, id: \.self) { topic in
                let selected = options.topics.contains(topic)
                Button { options.toggle(topic) } label: {
                    Label(topic.rawValue, systemImage: selected ? "checkmark.circle.fill" : "circle")
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func optionsPanel() -> some View {
        Section {
            handoverRoleFilter($options.role)
            Toggle("Include notes and crew aliases", isOn: $options.includeNotes)
        } footer: {
            Text("Review titles and notes before sharing. Property reports appear as counts only.")
        }.listRowBackground(RoomInk.surface)
    }

    private func preview(_ brief: HandoverBrief) -> some View {
        Section("Preview") {
            Text(brief.text()).textSelection(.enabled).font(.subheadline)
                .lineSpacing(4).foregroundStyle(RoomInk.ink).padding(.vertical, 8)
        }.listRowBackground(RoomInk.night)
    }

    private func actions(_ brief: HandoverBrief) -> some View {
        Section {
            Button { draft = .init(sender: "", receiver: "", note: "", body: brief.text()) } label: {
                Label("Save handover", systemImage: "signature")
            }.accessibilityIdentifier("handover.sign")
            ShareLink(item: brief.text()) { Label("Share preview", systemImage: "square.and.arrow.up") }
        } footer: { Text("Saving freezes the preview with a handover note. The incoming crew can acknowledge it on this device.") }
            .listRowBackground(RoomInk.surface)
    }

    private func savedLink(_ id: UUID) -> some View {
        Section {
            if let receipt = book.reports.first(where: { $0.id == id }) {
                NavigationLink { HandoverReceiptDetail(book: $book, id: id) } label: {
                    handoverLabel("Saved handover", receipt.sender + " → " + receipt.receiver,
                                  symbol: "checkmark.circle", accent: RoomInk.teal)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

private struct HandoverSignOff: View {
    @Binding var book: HandoverBook
    @State var draft: HandoverReceipt
    let done: (UUID) -> Void

    var body: some View {
        HandoverForm(title: "Save handover", save: save) {
            Section {
                TextField("Outgoing crew alias", text: $draft.sender)
                TextField("Incoming crew alias", text: $draft.receiver)
                TextField("Handover note (optional)", text: $draft.note, axis: .vertical)
            } footer: { Text("Keep up to 12 handovers per night. Notes can be up to 300 characters on one line.") }
            Section("Frozen preview") { Text(draft.body).font(.subheadline) }
        }
    }

    private func save() throws {
        draft.sender = draft.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.receiver = draft.receiver.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.date = Date()
        try book.capture(draft)
        done(draft.id)
    }
}

struct HandoverArchive: View {
    @Binding var book: HandoverBook
    @State private var query = ""
    @State private var pending = false

    var body: some View {
        List {
            Section {
                TextField("Search briefs", text: $query)
                Toggle("Awaiting acknowledgement", isOn: $pending)
            }.listRowBackground(RoomInk.surface)
            results(book.history(query, pending: pending))
        }.handoverPage("Saved briefs")
    }

    private func results(_ items: [HandoverReceipt]) -> some View {
        Section("Handovers · \(items.count)") {
            if items.isEmpty {
                ContentUnavailableView("No saved handovers here", systemImage: "tray",
                                       description: Text("Save a handover brief or change the search."))
            }
            ForEach(items) { item in
                NavigationLink { HandoverReceiptDetail(book: $book, id: item.id) } label: {
                    handoverLabel(item.sender + " → " + item.receiver, item.date.formatted(RoomClock.recorded),
                                  symbol: item.acknowledged == nil ? "clock" : "checkmark.circle",
                                  accent: item.acknowledged == nil ? RoomInk.darkOrange : RoomInk.teal)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

private struct HandoverReceiptDetail: View {
    @Binding var book: HandoverBook
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var confirming = false

    var body: some View {
        List {
            if let receipt = book.reports.first(where: { $0.id == id }) {
                Section(receipt.date.formatted(RoomClock.recorded)) {
                    Text(receipt.text()).textSelection(.enabled).lineSpacing(4)
                }.listRowBackground(RoomInk.night)
                receiptActions(receipt)
            }
        }.handoverPage("Saved handover")
            .confirmationDialog("Acknowledge this brief on this device?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Acknowledge") { book.acknowledge(id) }
            }
            .confirmationDialog("Remove this brief?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove brief", role: .destructive) { book.reports.removeAll { $0.id == id }; dismiss() }
            }
    }

    private func receiptActions(_ receipt: HandoverReceipt) -> some View {
        Section {
            if let date = receipt.acknowledged {
                Label("Acknowledged · " + date.formatted(RoomClock.recorded), systemImage: "checkmark.circle").foregroundStyle(RoomInk.teal)
            } else {
                Button("Acknowledge as " + receipt.receiver) { confirming = true }
            }
            ShareLink(item: receipt.text()) { Label("Share saved brief", systemImage: "square.and.arrow.up") }
            Button("Remove brief", role: .destructive) { removing = true }
        } footer: { Text("The saved brief includes crew aliases and any notes selected at the time.") }
            .listRowBackground(RoomInk.surface)
    }
}
