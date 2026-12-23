import SwiftUI

struct RoomCueSourceEditor: View {
    @ObservedObject var library: RoomCueLibraryStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var addressFocused: Bool
    @State private var address: String
    @State private var pendingRequest: UUID?
    @State private var checkingHost = false
    @State private var feedback: String?
    @State private var showsError = false

    init(library: RoomCueLibraryStore) {
        self.library = library
        _address = State(initialValue: library.origin?.absoluteString ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s18) {
                    Label(library.origin == nil ? "ON DEVICE" : "HOSTED COPY",
                          systemImage: library.origin == nil ? "internaldrive" : "externaldrive.connected.to.line.below")
                        .font(.system(.caption, design: .monospaced, weight: .bold))
                        .tracking(1).foregroundStyle(RoomInk.darkOrange)
                    Text(library.deck.edition)
                        .font(.largeTitle.bold()).tracking(-1.3)
                    Text("\(library.deck.cards.count) cue cards and \(library.templates.count) shift templates available offline.")
                        .font(.body).foregroundStyle(RoomInk.muted)
                    if let origin = library.origin {
                        Text(origin.absoluteString).font(.footnote.monospaced())
                            .textSelection(.enabled).foregroundStyle(RoomInk.muted)
                    }
                    if library.refreshing && pendingRequest == nil {
                        ProgressView("Refreshing catalog")
                    } else if library.refreshFailed {
                        Label("Refresh failed. Showing the saved copy.", systemImage: "icloud.slash")
                            .font(.footnote).foregroundStyle(RoomInk.darkOrange)
                    } else if let last = library.lastRefresh {
                        Text("Updated \(last.formatted(RoomClock.recorded))")
                            .font(.footnote).foregroundStyle(RoomInk.teal)
                    }
                    Divider()
                    Text("Connect a catalog").font(.title2.bold())
                    Text("Enter the HTTPS address of your Roomtone site. Once connected, the public catalog refreshes when you return to the app or reconnect to the internet.")
                        .font(.subheadline)
                    VStack(alignment: .leading, spacing: RoomSpace.s6) {
                        Text("Site address").font(.subheadline.bold())
                        TextField("https://", text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($addressFocused).submitLabel(.go)
                            .accessibilityIdentifier("library.source.address")
                            .onSubmit { beginLoad() }
                            .padding(RoomSpace.s13).background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r10))
                            .disabled(pendingRequest != nil)
                    }
                    Button { beginLoad() } label: {
                        HStack(spacing: RoomSpace.s9) {
                            if pendingRequest != nil && !checkingHost { ProgressView().tint(RoomInk.onAccent) }
                            Text(pendingRequest == nil || checkingHost ? "Load catalog" : "Loading catalog")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(RoomInk.onAccent)
                        .background(RoomInk.orange, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
                    }
                    .accessibilityIdentifier("library.source.load")
                    .buttonStyle(.plain)
                    .disabled(pendingRequest != nil)
                    Button(checkingHost ? "Checking host…" : "Check host") { beginLoad(checkOnly: true) }
                        .font(.headline).foregroundStyle(RoomInk.darkOrange)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("library.source.health")
                        .disabled(pendingRequest != nil)
                    if let feedback {
                        Label(feedback, systemImage: showsError ? "exclamationmark.circle" : "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(showsError ? RoomInk.darkOrange : RoomInk.teal)
                            .accessibilityLabel(feedback)
                    }
                    Text("Checking a host leaves your catalog unchanged. Plans, pins and cue progress stay here. Switch to the built-in edition to stop updates.")
                        .font(.footnote).foregroundStyle(RoomInk.muted)
                    if library.origin != nil {
                        Divider()
                        Button("Use the built-in edition") {
                            library.restoreHouseEdition()
                            address = ""
                            feedback = "The built-in edition is active."
                            showsError = false
                        }
                        .font(.headline).foregroundStyle(RoomInk.darkOrange)
                        .disabled(pendingRequest != nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RoomSpace.s22)
            }
            .background(RoomInk.paper)
            .foregroundStyle(RoomInk.ink)
            .navigationTitle("Catalog source").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task(id: pendingRequest) {
                guard pendingRequest != nil else { return }
                do {
                    if checkingHost {
                        let host = try RoomCueWire.canonicalOrigin(address)
                        let health = try await RoomCueWire().checkHealth(at: host)
                        try Task.checkCancellation()
                        let mode = health.mode == "function" ? "Live planner" : "Static catalog"
                        feedback = "\(mode) available with \(health.templates) templates."
                    } else {
                        try await library.importDeck(from: address)
                        address = library.origin?.absoluteString ?? address
                        feedback = "Loaded \(library.deck.cards.count) cards. The catalog is ready offline."
                    }
                    showsError = false
                } catch {
                    guard !Task.isCancelled else { return }
                    feedback = (error as? RoomCueIssue)?.errorDescription
                        ?? "The host could not be reached. Check the address and your connection, then try again."
                    showsError = true
                }
                checkingHost = false
                pendingRequest = nil
            }
        }
        .tint(RoomInk.darkOrange)
    }

    private func beginLoad(checkOnly: Bool = false) {
        guard pendingRequest == nil else { return }
        feedback = nil
        addressFocused = false
        checkingHost = checkOnly
        pendingRequest = UUID()
    }
}
