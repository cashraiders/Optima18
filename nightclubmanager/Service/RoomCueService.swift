import Foundation
import Combine

nonisolated enum RoomCueShelf: String, Codable, CaseIterable, Identifiable, Sendable {
    case floor, doors, sound, bar, crew, close
    var id: String { rawValue }

    var name: String {
        switch self {
        case .floor: "Floor"
        case .doors: "Doors"
        case .sound: "Booth"
        case .bar: "Bar"
        case .crew: "Crew"
        case .close: "Close"
        }
    }

    var symbol: String {
        switch self {
        case .floor: "square.grid.3x3"
        case .doors: "door.left.hand.open"
        case .sound: "waveform"
        case .bar: "cup.and.saucer"
        case .crew: "person.2"
        case .close: "moon.stars"
        }
    }
}

nonisolated struct RoomCueCard: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let shelf: RoomCueShelf
    let title: String
    let lead: String
    let moment: String
    let cues: [String]
}

nonisolated struct RoomCueDeck: Codable, Equatable, Sendable {
    let version: Int
    let edition: String
    let cards: [RoomCueCard]

    func validate() throws {
        func readable(_ text: String, limit: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                text.utf8.count <= limit &&
                text.rangeOfCharacter(from: .controlCharacters) == nil
        }
        let allowedID = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard version == 1, readable(edition, limit: 80), (1...80).contains(cards.count),
              Set(cards.map(\.id)).count == cards.count else { throw RoomCueIssue.format }
        for card in cards {
            guard readable(card.id, limit: 64), card.id.unicodeScalars.allSatisfy(allowedID.contains),
                  readable(card.title, limit: 100), readable(card.lead, limit: 420),
                  readable(card.moment, limit: 100), (1...12).contains(card.cues.count),
                  Set(card.cues).count == card.cues.count,
                  card.cues.allSatisfy({ readable($0, limit: 600) }) else { throw RoomCueIssue.format }
        }
    }
}

nonisolated enum RoomCueIssue: LocalizedError {
    case address, response, size, format

    var errorDescription: String? {
        switch self {
        case .address: "Enter the HTTPS address of your deployed site, without a path, password or query."
        case .response: "The host could not serve the catalog. Check the site address."
        case .size: "The catalog exceeds the 256 KB download limit."
        case .format: "The catalog contains an unsupported version or invalid shift data."
        }
    }
}

nonisolated enum RoomCatalogUpdate: Sendable {
    case fresh(RoomShiftCatalog, etag: String?)
    case unchanged
}

nonisolated protocol RoomCatalogTransport: Sendable {
    func loadCatalog(from origin: URL, matching etag: String?) async throws -> RoomCatalogUpdate
}

nonisolated struct RoomCueWire: RoomCatalogTransport {
    var http = VelvetWireClient()
    var api = RoomCatalogHTTP()

    static func canonicalOrigin(_ input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: trimmed),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, ["", "/"].contains(parts.percentEncodedPath),
              parts.port.map({ (1...65535).contains($0) }) ?? true
        else { throw RoomCueIssue.address }
        var permitted = parts.scheme?.lowercased() == "https"
        #if DEBUG && targetEnvironment(simulator)
        if host == "127.0.0.1", parts.port != nil, parts.scheme == "http" { permitted = true }
        #endif
        guard permitted else { throw RoomCueIssue.address }
        parts.scheme = parts.scheme?.lowercased()
        parts.path = ""
        guard let origin = parts.url else { throw RoomCueIssue.address }
        return origin
    }

    @concurrent func loadCatalog(from origin: URL, matching etag: String?) async throws -> RoomCatalogUpdate {
        let reply = try await api.request(origin.appending(path: "api/v2/catalog.json"), etag: etag)
        if reply.status == 304 {
            guard let etag, RoomCatalogHTTP.isPublicTag(etag),
                  reply.etag == nil || reply.etag == etag else { throw RoomCueIssue.response }
            return .unchanged
        }
        if reply.status != 404 {
            let data = try reply.requireJSON()
            let tag = reply.etag.flatMap { RoomCatalogHTTP.isPublicTag($0) ? $0 : nil }
            if let tag, tag != RoomCatalogHTTP.tag(for: data) { throw RoomCueIssue.format }
            return .fresh(try RoomShiftCatalog.decodeCatalog(data), etag: tag)
        }

        // A 404 is expected on an original cue-only deployment. Other failures preserve the last good copy.
        guard let legacy = try await download(origin.appending(path: "api/v1/cue-deck.json")),
              let deck = try? JSONDecoder().decode(RoomCueDeck.self, from: legacy)
        else { throw RoomCueIssue.response }
        try deck.validate()
        return .fresh(RoomShiftCatalog(version: 2, deck: deck, templates: RoomShiftTemplate.houseBills), etag: nil)
    }

    private func download(_ url: URL) async throws -> Data? {
        let limit = 256 * 1024
        do {
            let response = try await http.catalogReply(url, limit: limit)
            try Task.checkCancellation()
            if response.statusCode == 404 { return nil }
            let mime = response.headers["content-type"]?.split(separator: ";", maxSplits: 1)
                .first?.trimmingCharacters(in: .whitespaces).lowercased()
            guard response.statusCode == 200, mime == "application/json" else { throw RoomCueIssue.response }
            return try VelvetPayloadUnzip.velvetDecode(response.body, encoding: response.headers["content-encoding"],
                                                 maximumLength: limit)
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw RoomCueIssue.size
        }
    }
}

/// Optional fields allow migration from cue-only snapshots.
private struct RoomCueSnapshot: Codable {
    let origin: URL
    let deck: RoomCueDeck
    let templates: [RoomShiftTemplate]?
    let refreshed: Date?
    let etag: String?
}

private struct RoomCueMarks: Codable {
    var pins: Set<String> = []
    var checked: [String: Set<String>] = [:]
}

@MainActor
final class RoomCueLibraryStore: ObservableObject {
    @Published private(set) var deck: RoomCueDeck
    @Published private(set) var origin: URL?
    @Published private(set) var templates = RoomShiftTemplate.houseBills
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var refreshFailed = false
    @Published private(set) var refreshing = false
    @Published private var marks: RoomCueMarks
    private let defaults: UserDefaults
    private let transport: any RoomCatalogTransport
    private var etag: String?
    private var revision = UUID()
    private let snapshotKey = "roomtone.cue.library.snapshot.v1"
    private let marksKey = "roomtone.cue.library.marks.v1"

    init(defaults: UserDefaults = .standard, transport: any RoomCatalogTransport = RoomCueWire()) {
        self.defaults = defaults
        self.transport = transport
        if let data = defaults.data(forKey: snapshotKey),
           let saved = try? JSONDecoder().decode(RoomCueSnapshot.self, from: data),
           let server = try? RoomCueWire.canonicalOrigin(saved.origin.absoluteString),
           (try? RoomShiftCatalog(version: 2, deck: saved.deck, templates: saved.templates ?? RoomShiftTemplate.houseBills).validateCatalog()) != nil {
            deck = saved.deck
            origin = server
            templates = saved.templates ?? RoomShiftTemplate.houseBills
            lastRefresh = saved.refreshed
            etag = saved.templates == nil ? nil : saved.etag
        } else {
            deck = .houseEdition
        }
        marks = defaults.data(forKey: marksKey).flatMap {
            try? JSONDecoder().decode(RoomCueMarks.self, from: $0)
        } ?? RoomCueMarks()
    }

    /// The latest request owns the cache. A late result must never undo a disconnect or a data reset.
    func importDeck(from address: String) async throws {
        let server = try RoomCueWire.canonicalOrigin(address)
        let requestID = UUID()
        revision = requestID
        refreshing = true
        defer { if revision == requestID { refreshing = false } }
        let validator = server == origin ? etag : nil
        let update = try await transport.loadCatalog(from: server, matching: validator)
        try Task.checkCancellation()
        guard requestID == revision else { throw CancellationError() }
        let next: RoomShiftCatalog
        let nextTag: String?
        switch update {
        case .unchanged:
            guard validator != nil else { throw RoomCueIssue.response }
            next = RoomShiftCatalog(version: 2, deck: deck, templates: templates)
            nextTag = validator
        case let .fresh(catalog, tag):
            next = catalog
            nextTag = tag
        }
        try next.validateCatalog()
        let record = RoomCueSnapshot(origin: server, deck: next.deck, templates: next.templates,
                                     refreshed: Date(), etag: nextTag)
        defaults.set(try JSONEncoder().encode(record), forKey: snapshotKey)
        etag = nextTag
        if deck != next.deck { deck = next.deck }
        if templates != next.templates { templates = next.templates }
        lastRefresh = record.refreshed
        refreshFailed = false
        origin = server
    }

    func synchronizeIfConnected(reconnected: Bool = false) async {
        guard let server = origin, !refreshing else { return }
        // A first successful import also starts a path monitor. Coalesce its immediate callback.
        if !reconnected, !refreshFailed, let lastRefresh, (0..<30).contains(Date().timeIntervalSince(lastRefresh)) { return }
        do {
            try await importDeck(from: server.absoluteString)
        } catch {
            guard !Task.isCancelled, origin == server, !refreshing, !(error is CancellationError) else { return }
            refreshFailed = true
        }
    }

    func restoreHouseEdition() {
        revision = UUID()
        defaults.removeObject(forKey: snapshotKey)
        origin = nil
        etag = nil
        deck = .houseEdition
        templates = RoomShiftTemplate.houseBills
        lastRefresh = nil
        refreshFailed = false
        refreshing = false
    }

    func resetLocalData() {
        restoreHouseEdition()
        marks = RoomCueMarks()
        defaults.removeObject(forKey: marksKey)
    }

    func isPinned(_ card: RoomCueCard) -> Bool {
        marks.pins.contains(card.id)
    }

    func togglePin(_ card: RoomCueCard) {
        if isPinned(card) { marks.pins.remove(card.id) }
        else { marks.pins.insert(card.id) }
        saveMarks()
    }

    func isChecked(_ cue: String, in card: RoomCueCard) -> Bool {
        marks.checked[card.id]?.contains(cue) == true
    }

    func checkedCount(in card: RoomCueCard) -> Int {
        card.cues.filter { isChecked($0, in: card) }.count
    }

    func toggleCue(_ cue: String, in card: RoomCueCard) {
        if isChecked(cue, in: card) { marks.checked[card.id]?.remove(cue) }
        else { marks.checked[card.id, default: []].insert(cue) }
        saveMarks()
    }

    func clearCues(in card: RoomCueCard) {
        marks.checked.removeValue(forKey: card.id)
        saveMarks()
    }

    private func saveMarks() {
        if let data = try? JSONEncoder().encode(marks) {
            defaults.set(data, forKey: marksKey)
        }
    }
}
