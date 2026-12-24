import Foundation

/// A newer app may change the payload entirely. Read the version first so
/// downgrading cannot mistake a newer save for corruption and overwrite it.
nonisolated struct RoomtoneSnapshot<Value: Codable>: Codable {
    enum CodingKeys: CodingKey { case version, value }
    let version = 2
    let value: Value

    init(_ value: Value) { self.value = value }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard try fields.decode(Int.self, forKey: .version) == version else {
            throw RoomtoneStorageIssue.unsupportedVersion
        }
        value = try fields.decode(Value.self, forKey: .value)
    }
}

nonisolated enum RoomtoneStorageIssue: Error {
    case unsupportedVersion
    case damaged
}

/// Each take is immutable. Its folder name carries the insertion order even
/// if the clock changes. Listing the archive reads names only, while opening
/// a page decodes at most 20 usable takes. No second index can get out of sync.
@MainActor
struct RoomtoneRehearsalArchive {
    struct Entry {
        let order: UInt64
        let id: UUID
        var name: String { "\(order)_\(id.uuidString)" }

        init(order: UInt64, id: UUID) {
            self.order = order
            self.id = id
        }

        init?(name: String) {
            let parts = name.split(separator: "_", maxSplits: 1)
            guard parts.count == 2, let order = UInt64(parts[0]),
                  let id = UUID(uuidString: String(parts[1])) else { return nil }
            self.init(order: order, id: id)
            guard self.name == name else { return nil }
        }
    }

    private let folder: URL
    private let files = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private var nextOrder: UInt64 = 0

    init(defaults: UserDefaults, directory: URL?) {
        var root = directory ?? URL.applicationSupportDirectory.appending(path: "Roomtone")
        if directory == nil && defaults !== UserDefaults.standard {
            // Debug launches and separate preference suites must never see or
            // erase the real workspace, even when they share the app container.
            let key = "roomtone.workspace.partition.v2"
            let partition = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(partition.uuidString, forKey: key)
            root.append(path: "Suites/\(partition.uuidString)")
        }
        folder = root.appending(path: "Rehearsals", directoryHint: .isDirectory)
    }

    mutating func entries() throws -> [Entry] {
        do {
            let names = try files.contentsOfDirectory(atPath: folder.path)
            let entries = names.compactMap(Entry.init(name:)).sorted { $0.order > $1.order }
            nextOrder = entries.first?.order ?? 0
            return entries
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    /// The two complete copies become visible together in a same-directory
    /// rename. An interrupted staged write never appears in the listing.
    mutating func save(_ run: RoomtoneRun) throws -> Entry {
        guard run.isUsableReceipt, nextOrder < UInt64.max else { throw RoomtoneStorageIssue.damaged }
        let entry = Entry(order: nextOrder + 1, id: run.id)
        let bytes = try encoder.encode(RoomtoneSnapshot(run))
        let stage = folder.appending(path: ".stage-\(UUID().uuidString)")
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        do {
            try bytes.write(to: stage.appending(path: "take.json"), options: .atomic)
            try bytes.write(to: stage.appending(path: "backup.json"), options: .atomic)
            try files.moveItem(at: stage, to: folder.appending(path: entry.name))
            nextOrder = entry.order
            return entry
        } catch {
            try? files.removeItem(at: stage)
            throw error
        }
    }

    func read(_ entry: Entry, onRecovery: (Bool) -> Void) throws -> RoomtoneRun {
        let directory = folder.appending(path: entry.name)
        let primary = directory.appending(path: "take.json")
        func decode(_ data: Data) throws -> RoomtoneRun {
            let run = try decoder.decode(RoomtoneSnapshot<RoomtoneRun>.self, from: data).value
            guard run.id == entry.id, run.isUsableReceipt else { throw RoomtoneStorageIssue.damaged }
            return run
        }
        do {
            return try decode(Data(contentsOf: primary))
        } catch RoomtoneStorageIssue.unsupportedVersion {
            throw RoomtoneStorageIssue.unsupportedVersion
        } catch {
            let backup = try Data(contentsOf: directory.appending(path: "backup.json"))
            let result = try decode(backup)
            do {
                try backup.write(to: primary, options: .atomic)
                onRecovery(true)
            } catch {
                onRecovery(false)
            }
            return result
        }
    }

    func remove(_ entry: Entry) throws {
        let removed = folder.appending(path: ".removed-\(UUID().uuidString)")
        try files.moveItem(at: folder.appending(path: entry.name), to: removed)
        // The rename commits the deletion. A failed cleanup cannot resurrect it.
        try? files.removeItem(at: removed)
    }

    mutating func clear() throws {
        do {
            try files.removeItem(at: folder)
        } catch CocoaError.fileNoSuchFile {
            // A desk can exist before its first rehearsal.
        }
        nextOrder = 0
    }
}

extension RoomtoneRun {
    /// Preserve the original forecast, even when a later version updates the
    /// model. Check structural invariants without recalculating the night.
    var isUsableReceipt: Bool {
        guard plan.isValidForDesk, forecast.hours.count == plan.durationHours,
              (0...100).contains(forecast.satisfaction), (1...100_000).contains(forecast.capacity),
              (-1_000_000...1_000_000).contains(forecast.net),
              (0...forecast.capacity).contains(forecast.peakOccupancy),
              (0...100_000).contains(forecast.maxQueue), (0...100_000).contains(forecast.waitMinutes),
              (0...plan.stock).contains(forecast.barServes) else { return false }
        return forecast.hours.enumerated().allSatisfy { index, hour in
            index == hour.id && (0...100).contains(hour.satisfaction) &&
            (0...forecast.peakOccupancy).contains(hour.occupancy) &&
            (0...forecast.maxQueue).contains(hour.queue) && (0...100_000).contains(hour.arrivals) &&
            (0...100_000).contains(hour.admitted) && (0...forecast.barServes).contains(hour.serves)
        }
    }
}
