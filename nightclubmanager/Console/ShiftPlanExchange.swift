import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The file carries a single plan. Archives, source addresses and cue marks
/// are independent records and never travel with a shift handoff.
nonisolated struct RoomtonePlanFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let contents: Data

    init(contents: Data) {
        self.contents = contents
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        contents = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: contents)
    }
}

/// File-provider URLs have a limited security scope. Read a bounded snapshot
/// while the scope is open, then review and import exactly those bytes.
nonisolated struct RoomtoneIncomingPlan: Identifiable, Sendable {
    let id = UUID()
    let bytes: Data
    let preview: RoomtonePlan

    @concurrent static func read(from url: URL) async throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let contents = try RoomtoneFileReader.read(url, limit: RoomtonePlanTransfer.byteLimit + 1)
        return try Self(bytes: contents, preview: RoomtonePlanTransfer.decode(contents))
    }
}

/// Coordinates a two-phase import. Leaving Settings dismisses the pending
/// preview without touching the plan or adding an undo command.
@MainActor
final class RoomtoneExchangeModel: ObservableObject {
    @Published var exportFile: RoomtonePlanFile?
    @Published var reviewing: RoomtoneIncomingPlan?
    @Published var message: String?
    @Published var incomingURL: URL?

    func prepareExport(from studio: RoomtoneStudio) {
        do { exportFile = try RoomtonePlanFile(contents: studio.exportPlan()) }
        catch { message = error.localizedDescription }
    }

    func readSelection() async {
        guard let incomingURL else { return }
        defer { self.incomingURL = nil }
        do {
            let pending = try await RoomtoneIncomingPlan.read(from: incomingURL)
            try Task.checkCancellation()
            reviewing = pending
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    func commit(_ candidate: RoomtoneIncomingPlan, to studio: RoomtoneStudio) {
        do {
            try studio.importPlan(candidate.bytes)
            message = "Loaded “\(candidate.preview.title)” on the night desk."
        } catch { message = error.localizedDescription }
        reviewing = nil
    }
}

struct RoomtoneExchangeActions: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @StateObject private var exchange = RoomtoneExchangeModel()
    @State private var choosing = false

    var body: some View {
        Section {
            Button { exchange.prepareExport(from: studio) } label: {
                Label("Export current plan", systemImage: "square.and.arrow.up")
            }.accessibilityIdentifier("settings.export")
            Button { choosing = true } label: {
                Label(exchange.incomingURL == nil ? "Import a plan" : "Reading plan…", systemImage: "square.and.arrow.down")
            }.disabled(exchange.incomingURL != nil).accessibilityIdentifier("settings.import")
        } header: {
            Text("Shift file")
        } footer: {
            Text("Save a JSON copy of the working plan or load one from Files. Reports and cue marks stay on this iPhone.")
        }
        .listRowBackground(RoomInk.surface)
        .fileExporter(isPresented: Binding(get: { exchange.exportFile != nil },
                                           set: { if !$0 { exchange.exportFile = nil } }),
                      document: exchange.exportFile, contentType: .json, defaultFilename: "Roomtone Shift") { result in
            switch result {
            case .success: exchange.message = "Plan exported."
            case .failure(let error): exchange.message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): exchange.incomingURL = url
            case .failure(let error): exchange.message = error.localizedDescription
            }
        }
        .task(id: exchange.incomingURL) { await exchange.readSelection() }
        .alert("Load this plan?", isPresented: Binding(get: { exchange.reviewing != nil },
                                                         set: { if !$0 { exchange.reviewing = nil } }),
               presenting: exchange.reviewing) { exchangeFile in
            Button("Load plan") { exchange.commit(exchangeFile, to: studio) }
            Button("Cancel", role: .cancel) {}
        } message: { incoming in
            Text("“\(incoming.preview.title)” · \(incoming.preview.expectedGuests) guests · \(incoming.preview.durationHours) hours. You can undo this change on the desk.")
        }
        .alert("Plan transfer", isPresented: Binding(get: { exchange.message != nil },
                                                     set: { if !$0 { exchange.message = nil } })) {
            Button("OK") { exchange.message = nil }
        } message: { Text(exchange.message ?? "") }
    }
}
