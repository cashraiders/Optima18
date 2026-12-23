import Foundation

/// The active ticket and completed receipts move together. There is no interval
/// during which a close can be counted twice or the next budget can go stale.
nonisolated struct ShiftBook {
    static let historyLimit = 32
    var active: LiveShiftSession?
    var receipts: [LiveShiftSession] = []
    var completedCount = 0
    var showingRecap = false

    var current: LiveShiftSession? { showingRecap ? receipts.first : active }
    var budget: Int { receipts.first?.nextBudget ?? 200 }

    mutating func record(_ session: LiveShiftSession) {
        if session.isClosed {
            receipts.insert(session, at: 0)
            if receipts.count > Self.historyLimit { receipts.removeLast() }
            completedCount += 1
            active = nil
            showingRecap = true
        } else {
            active = session
        }
    }
}

/// Persist commands instead of cached forecasts. The schema covers the rules
/// of the engine as well as the fields, so a future rules change must retain
/// this replay path or explicitly migrate the tickets.
private nonisolated struct ShiftSave: Codable {
    static let schema = 1
    let schema: Int
    let active: ShiftTicket?
    let receipts: [ShiftTicket]
    let completedCount: Int
    let showingRecap: Bool

    init(_ book: ShiftBook) {
        schema = Self.schema
        active = book.active?.ticket
        receipts = book.receipts.map(\.ticket)
        completedCount = book.completedCount
        showingRecap = book.showingRecap
    }

    func verified() throws -> ShiftBook {
        guard completedCount >= 0, completedCount < Int.max,
              receipts.count == min(completedCount, ShiftBook.historyLimit),
              Set(receipts.map(\.id)).count == receipts.count,
              !showingRecap || (active == nil && !receipts.isEmpty) else { throw ShiftJournalError.damaged }
        let history = receipts.compactMap { $0.replay() }
        guard history.count == receipts.count, history.allSatisfy(\.isClosed),
              zip(history, history.dropFirst()).allSatisfy({ $0.ticket.budget == $1.nextBudget }),
              completedCount > ShiftBook.historyLimit || (history.last?.ticket.budget ?? 200) == 200
        else { throw ShiftJournalError.damaged }

        var book = ShiftBook(receipts: history, completedCount: completedCount, showingRecap: showingRecap)
        if let active {
            guard let session = active.replay(), !session.isClosed, session.ticket.budget == book.budget,
                  !receipts.contains(where: { $0.id == active.id }) else { throw ShiftJournalError.damaged }
            book.active = session
        }
        return book
    }
}

nonisolated enum ShiftJournalError: Error {
    case incompatible, damaged
}

/// Only a validated snapshot may be used for recovery. A broken primary file
/// cannot replace the last usable backup on the first write after a restore.
@MainActor
final class ShiftJournal {
    private nonisolated struct Header: Decodable { let schema: Int }

    let primary: URL
    let backup: URL
    private var lastGood: Data?

    init(defaults: UserDefaults, directory: URL?) {
        let folder: URL
        if let directory {
            folder = directory
        } else {
            let root = URL.applicationSupportDirectory.appending(path: "Roomtone/Live")
            if defaults === UserDefaults.standard {
                folder = root
            } else {
                // A private suite must never load or reset a real venue.
                let key = "roomtone.live.storageID"
                let identifier = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
                defaults.set(identifier.uuidString, forKey: key)
                folder = root.appending(path: identifier.uuidString)
            }
        }
        primary = folder.appending(path: "shifts.json")
        backup = folder.appending(path: "shifts.previous.json")
    }

    func load() throws -> (book: ShiftBook, recovered: Bool) {
        var damaged = false
        for file in [primary, backup] {
            do {
                let bytes = try Data(contentsOf: file)
                let decoder = JSONDecoder()
                let header = try decoder.decode(Header.self, from: bytes)
                guard header.schema == ShiftSave.schema else { throw ShiftJournalError.incompatible }
                let book = try decoder.decode(ShiftSave.self, from: bytes).verified()
                lastGood = bytes
                return (book, file == backup)
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch ShiftJournalError.incompatible {
                throw ShiftJournalError.incompatible
            } catch is DecodingError {
                damaged = true
            } catch ShiftJournalError.damaged {
                damaged = true
            }
        }
        guard !damaged else { throw ShiftJournalError.damaged }
        return (.init(), false)
    }

    /// The bounded file contains at most 33 short input records. Commit before
    /// publishing so a failed allocation leaves both clock and controls intact.
    func save(_ book: ShiftBook, resetting: Bool = false) throws {
        let bytes = try JSONEncoder().encode(ShiftSave(book))
        try FileManager.default.createDirectory(at: primary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (resetting ? bytes : lastGood ?? bytes).write(to: backup, options: .atomic)
        try bytes.write(to: primary, options: .atomic)
        lastGood = bytes
    }
}
