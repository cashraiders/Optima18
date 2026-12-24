import Foundation

/// Only the open file and its undo snapshots retain department records.
nonisolated struct NightCard: Identifiable, Equatable, Sendable {
    let id: UUID
    let plan: RoomtonePlan
    let pinned: Bool
    let archived: Bool
    let departments: Set<NightDepartment>
    let updated: Date
    let size: Int
    let notes: String

    init(_ file: NightFile, updated: Date, size: Int) {
        id = file.id
        plan = file.plan
        pinned = file.pinned
        archived = file.archived
        departments = Set(NightDepartment.allCases.filter { $0.hasRecords(in: file) })
        notes = file.notes
        self.updated = updated
        self.size = size
    }

    func matches(_ search: String) -> Bool {
        let terms = search.split(whereSeparator: \.isWhitespace)
        let fields = [plan.title, plan.theme.title, plan.dj.title, plan.artist.title, plan.music.title,
                      plan.eventDate.formatted(RoomClock.eventDay), notes]
        return terms.allSatisfy { term in fields.contains { $0.localizedStandardContains(String(term)) } }
    }

    func intersects(_ other: Self) -> Bool {
        guard id != other.id, let a = hours(), let b = other.hours() else { return false }
        return a.overlaps(b)
    }

    private func hours() -> Range<Int>? {
        guard let start = try? ClubDay(plan.eventDate).slot(hour: plan.openingHour) else { return nil }
        return start..<(start + plan.durationHours)
    }

    func setupSummary() -> String {
        let count = departments.count
        let status = count == 0 ? "Plan only" : "\(count) of 3 books in use"
        return "\(plan.expectedGuests) guests · \(status)"
    }
}

nonisolated struct NightList: Sendable {
    var cards: [NightCard] = []
    var unreadable: [UUID] = []

    mutating func record(_ card: NightCard) {
        cards.removeAll { $0.id == card.id }
        cards.append(card)
    }

    func overlaps(with card: NightCard) -> [NightCard] {
        cards.filter { !$0.archived && $0.intersects(card) }
    }

    func storageLabel() -> String {
        let bytes = cards.reduce(0) { $0 + $1.size }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

nonisolated struct NightQuery: Equatable {
    enum Scope: String, CaseIterable {
        case open = "Open", pinned = "Pinned", archive = "Archive", all = "All"
        func includes(_ card: NightCard) -> Bool {
            switch self {
            case .open: !card.archived
            case .pinned: card.pinned
            case .archive: card.archived
            case .all: true
            }
        }
    }

    enum Order: String, CaseIterable {
        case recent = "Last edited", day = "Event date", title = "Name", space = "File size"

        func earlier(_ a: NightCard, _ b: NightCard) -> Bool {
            if a.pinned != b.pinned { return a.pinned }
            switch self {
            case .day:
                let lhs = (ClubDay(a.plan.eventDate), a.plan.openingHour)
                let rhs = (ClubDay(b.plan.eventDate), b.plan.openingHour)
                if lhs != rhs { return lhs < rhs }
            case .title:
                let result = a.plan.title.localizedStandardCompare(b.plan.title)
                if result != .orderedSame { return result == .orderedAscending }
            case .space:
                if a.size != b.size { return a.size > b.size }
            case .recent: break
            }
            if a.updated != b.updated { return a.updated > b.updated }
            return a.id.uuidString < b.id.uuidString
        }
    }

    var term = ""
    var scope = Scope.open
    var order = Order.recent
    var department: NightDepartment?

    func results(_ cards: [NightCard]) -> [NightCard] {
        cards.filter { card in
            scope.includes(card) && (department.map { card.departments.contains($0) } ?? true) && card.matches(term)
        }.sorted(by: order.earlier)
    }
}

nonisolated struct NightShelf: Sendable {
    static let maximum = 64
    let folder: URL
    private var files: FileManager { .default }

    init(defaults: UserDefaults, location: URL? = nil) {
        if let location { folder = location; return }
        let root = URL.applicationSupportDirectory.appending(path: "Roomtone/Nights", directoryHint: .isDirectory)
        if defaults === UserDefaults.standard { folder = root.appending(path: "House") }
        else {
            let key = "roomtone.nights.folder"
            let id = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(id.uuidString, forKey: key)
            folder = root.appending(path: id.uuidString)
        }
    }

    func location(_ id: UUID) -> URL {
        folder.appending(path: id.uuidString + ".json", directoryHint: .notDirectory)
    }

    private func identifiers() throws -> [UUID] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard files.fileExists(atPath: folder.path) else { return [] }
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        return try entries.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  location(id).lastPathComponent == url.lastPathComponent else { return nil }
            let values = try url.resourceValues(forKeys: keys)
            return values.isRegularFile == true && values.isSymbolicLink == false ? id : nil
        }
    }

    @concurrent func scan() async throws -> NightList {
        var list = NightList()
        for id in try identifiers() {
            try Task.checkCancellation()
            do {
                let (file, bytes) = try open(id)
                let date = try location(id).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                list.cards.append(NightCard(file, updated: date ?? .distantPast, size: bytes.count))
            } catch {
                try Task.checkCancellation()
                list.unreadable.append(id)
            }
        }
        return list
    }

    func open(_ id: UUID) throws -> (NightFile, Data) {
        let bytes = try RoomtoneFileReader.read(location(id), limit: NightDocument.maximum + 1)
        let file = try NightDocument.decode(bytes)
        guard file.id == id else { throw NightFileIssue.invalid }
        return (file, bytes)
    }

    /// Check the exact bytes that were opened. JSON key order is irrelevant
    /// because the baseline is never re-encoded for comparison.
    private func check(_ id: UUID, against baseline: Data) throws {
        let existing = try RoomtoneFileReader.read(location(id), limit: NightDocument.maximum + 1)
        guard existing == baseline else { throw NightFileIssue.stale }
    }

    func save(_ file: NightFile, replacing baseline: Data?) throws -> Data {
        let bytes = try NightDocument.encode(file)
        let url = location(file.id)
        if let baseline {
            try check(file.id, against: baseline)
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        } else {
            guard try identifiers().count < Self.maximum else { throw NightFileIssue.limit }
            guard !files.fileExists(atPath: url.path) else { throw NightFileIssue.duplicate }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let temporary = folder.appending(path: ".\(UUID().uuidString).partial")
            defer { try? files.removeItem(at: temporary) }
            try bytes.write(to: temporary, options: [.withoutOverwriting, .completeFileProtection])
            try files.moveItem(at: temporary, to: url)
        }
        return bytes
    }

    func delete(_ id: UUID, matching baseline: Data) throws {
        try check(id, against: baseline)
        try files.removeItem(at: location(id))
    }

    func clear() throws {
        for id in try identifiers() { try files.removeItem(at: location(id)) }
    }
}
