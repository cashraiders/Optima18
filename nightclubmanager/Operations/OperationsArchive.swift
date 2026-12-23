import Foundation

nonisolated enum OperationsIssue: LocalizedError, Equatable {
    case version, format, length, damaged, write, blocked, stale, invalidPlan
    var errorDescription: String? {
        switch self {
        case .version: "This operations file uses a different version. The original is unchanged."
        case .format: "Choose an intact Roomtone operations export, not a single shift plan."
        case .length: "Operations files must be smaller than 4 MB."
        case .damaged: "No intact operations revision could be read. Retry or reset operations to start over."
        case .write: "Could not save this edit. Check available storage. The previous revision is unchanged."
        case .blocked: "Reopen your operations files before editing."
        case .stale: "The desk or operations changed during review. Open the comparison again."
        case .invalidPlan: "The proposed setup is outside the desk limits."
        }
    }
}

nonisolated enum OpsSection: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case calendar = "Season calendar", crew = "Crew planner", supply = "Bar stock"
    case program = "Show program", guests = "Guest list"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .crew: "person.3"
        case .supply: "shippingbox"
        case .program: "music.note.list"
        case .guests: "person.2.badge.plus"
        }
    }

    /// The stable key is separate from the human-readable navigation label.
    var route: String {
        switch self {
        case .calendar: "calendar"
        case .crew: "crew"
        case .supply: "supply"
        case .program: "program"
        case .guests: "guests"
        }
    }

    func detail(_ book: OperationsBook) -> String {
        switch self {
        case .calendar:
            if book.calendar.bookings.isEmpty { return "Schedule a night or weekly series" }
            let confirmed = book.calendar.bookings.filter(\.confirmed).count
            return "\(confirmed) confirmed · \(book.calendar.bookings.count - confirmed) on hold"
        case .crew:
            let count = book.crew.sheet.members.count
            return count == 0 ? "Build a team and cover breaks" : "\(count) on roster · \(book.crew.copies.count) saved versions"
        case .supply:
            let units = book.supply.balance.total
            return units == 0 ? "Plan deliveries and practice service" : "\(units) portions · \(book.supply.entries.count) recent entries"
        case .program:
            let sets = book.program.sets
            return sets.isEmpty ? "Arrange the lineup and light cues" : "\(sets.count) sets · \(sets.reduce(0) { $0 + $1.cues.count }) cues"
        case .guests:
            return book.guests.groups.isEmpty ? "Stagger entry and test ticket prices" : "\(book.guests.arrived) of \(book.guests.issued) checked in"
        }
    }
}

/// Venue-level tools follow the desk but never write into a running shift.
/// A proposal is the only bridge into the working plan and its separate undo ledger.
nonisolated struct OperationsBook: Equatable, Codable, Sendable {
    var calendar = SeasonBook()
    var crew = CrewBook()
    var supply = SupplyBook()
    var program = ProgramBook()
    var guests = GuestBook()

    func validate() throws {
        try calendar.validate()
        try crew.validate()
        try supply.validate()
        try program.validate()
        try guests.validate()
    }

    func changed(from other: Self) -> Set<OpsSection> {
        var changed: Set<OpsSection> = []
        if calendar != other.calendar { changed.insert(.calendar) }
        if crew != other.crew { changed.insert(.crew) }
        if supply != other.supply { changed.insert(.supply) }
        if program != other.program { changed.insert(.program) }
        if guests != other.guests { changed.insert(.guests) }
        return changed
    }

    func merging(_ incoming: Self, sections: Set<OpsSection>) -> Self {
        var next = self
        for key in sections {
            switch key {
            case .calendar: next.calendar = incoming.calendar
            case .crew: next.crew = incoming.crew
            case .supply: next.supply = incoming.supply
            case .program: next.program = incoming.program
            case .guests: next.guests = incoming.guests
            }
        }
        return next
    }
}

nonisolated enum OperationsDocument {
    static let limit = 4 * 1024 * 1024
    private struct Header: Codable {
        let kind: String
        let schema: Int
    }
    private struct File: Codable {
        let header: Header
        let venue: OperationsBook
    }

    static func encode(_ book: OperationsBook) throws -> Data {
        try book.validate()
        let encoder = JSONEncoder()
        let data = try encoder.encode(File(header: Header(kind: "roomtone.operations", schema: 1), venue: book))
        guard data.count < limit else { throw OperationsIssue.length }
        return data
    }

    static func decode(_ data: Data) throws -> OperationsBook {
        guard data.count < limit else { throw OperationsIssue.length }
        struct Preamble: Decodable { let header: Header }
        let decoder = JSONDecoder()
        guard let start = try? decoder.decode(Preamble.self, from: data),
              start.header.kind == "roomtone.operations" else { throw OperationsIssue.format }
        guard start.header.schema == 1 else { throw OperationsIssue.version }
        guard let file = try? decoder.decode(File.self, from: data) else { throw OperationsIssue.format }
        try file.venue.validate()
        return file.venue
    }

    @concurrent static func readSelection(_ url: URL) async throws -> OperationsBook {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let bytes = try RoomtoneFileReader.read(url, limit: limit)
        try Task.checkCancellation()
        return try decode(bytes)
    }
}

/// A capped read is necessary even when a file provider omits its size.
nonisolated enum RoomtoneFileReader {
    static func read(_ url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var contents = Data()
        while contents.count < limit {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(65_536, limit - contents.count)), !chunk.isEmpty else { break }
            contents.append(chunk)
        }
        return contents
    }
}

nonisolated struct OperationsRevision: Identifiable, Equatable, Sendable {
    let id: Int
    let book: OperationsBook
}

/// Append immutable snapshots, retaining only the latest verified predecessors.
/// File numbers rather than timestamps preserve order across clock changes.
/// A bad newest file must never displace a usable revision in rotation.
@MainActor
final class OperationsArchive {
    let folder: URL
    private let files = FileManager.default
    private var known: [Int] = []
    private var newest = 0

    init(defaults: UserDefaults, location: URL? = nil) {
        let root = URL.applicationSupportDirectory.appending(path: "Roomtone/Operations", directoryHint: .isDirectory)
        if let location { folder = location }
        else if defaults === UserDefaults.standard { folder = root.appending(path: "House") }
        else {
            let key = "roomtone.operations.folder"
            let id = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(id.uuidString, forKey: key)
            folder = root.appending(path: id.uuidString)
        }
    }

    private func scan() throws -> [Int] {
        guard files.fileExists(atPath: folder.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        return try entries.compactMap { url -> Int? in
            guard url.pathExtension == "json", let id = Int(url.deletingPathExtension().lastPathComponent),
                  id > 0, url.lastPathComponent == "\(id).json" else { return nil }
            let metadata = try url.resourceValues(forKeys: keys)
            guard metadata.isRegularFile == true, metadata.isSymbolicLink == false else { return nil }
            return id
        }.sorted(by: >)
    }

    func open() throws -> (revisions: [OperationsRevision], damaged: Bool) {
        let ids = try scan()
        var history: [OperationsRevision] = []
        var damaged = false
        for number in ids where history.count < 3 {
            let url = folder.appending(path: "\(number).json")
            let bytes = try RoomtoneFileReader.read(url, limit: OperationsDocument.limit)
            do {
                let item = try OperationsDocument.decode(bytes)
                history.append(.init(id: number, book: item))
            } catch OperationsIssue.version where history.isEmpty {
                throw OperationsIssue.version
            } catch { damaged = true }
        }
        guard !history.isEmpty || ids.isEmpty else { throw OperationsIssue.damaged }
        newest = ids.first ?? 0
        known = history.map(\.id)
        return (history, damaged)
    }

    func append(_ candidate: OperationsBook) throws -> OperationsRevision {
        let data = try OperationsDocument.encode(candidate)
        let ids = try scan()
        guard (ids.first ?? 0) == newest, newest < Int.max else { throw OperationsIssue.stale }
        let next = newest + 1
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // Publish a complete revision without replacing another writer's
            // file or a non-revision that happens to have the same name.
            let staged = folder.appending(path: UUID().uuidString + ".partial")
            defer { try? files.removeItem(at: staged) }
            try data.write(to: staged, options: .withoutOverwriting)
            try files.moveItem(at: staged, to: folder.appending(path: "\(next).json"))
        } catch { throw OperationsIssue.write }
        newest = next
        known = [next] + known.prefix(2)
        for id in ids where !known.contains(id) {
            try? files.removeItem(at: folder.appending(path: "\(id).json"))
        }
        return OperationsRevision(id: next, book: candidate)
    }

    func erase() throws {
        if files.fileExists(atPath: folder.path) {
            for id in try scan() {
                try files.removeItem(at: folder.appending(path: "\(id).json"))
            }
            if try files.contentsOfDirectory(atPath: folder.path).isEmpty { try files.removeItem(at: folder) }
        }
        newest = 0
        known = []
    }
}

