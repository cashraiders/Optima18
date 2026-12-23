import Foundation
import OSLog

/// A department's saved change is one command, even when it adjusts several controls.
/// Keeping values instead of escaping closures also lets an undo survive a relaunch.
nonisolated struct RoomtonePlanCommand: Codable, Equatable {
    let before: RoomtonePlan
    let after: RoomtonePlan

    func apply(to plan: inout RoomtonePlan) {
        plan = after
    }

    func reverse(in plan: inout RoomtonePlan) {
        plan = before
    }
}

/// The working plan and both command stacks share one JSON value in UserDefaults.
/// A newly committed change discards the redo branch. Repeating a save does not.
nonisolated struct RoomtoneEditLedger: Codable, Equatable {
    private(set) var plan: RoomtonePlan
    private(set) var undoStack: [RoomtonePlanCommand] = []
    private(set) var redoStack: [RoomtonePlanCommand] = []
    private static let historyLimit = 32

    init(plan: RoomtonePlan = RoomtonePlan()) {
        self.plan = plan
    }

    mutating func commit(_ candidate: RoomtonePlan) {
        guard plan != candidate else { return }
        let change = RoomtonePlanCommand(before: plan, after: candidate)
        change.apply(to: &plan)
        undoStack.append(change)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll(keepingCapacity: true)
    }

    mutating func undo() {
        guard let change = undoStack.popLast() else { return }
        change.reverse(in: &plan)
        redoStack.append(change)
    }

    mutating func redo() {
        guard let change = redoStack.popLast() else { return }
        change.apply(to: &plan)
        undoStack.append(change)
    }

    /// Reject a broken command chain without sacrificing the current night.
    func repaired() -> Self {
        var safe = plan
        safe.normalizeWorkspace()
        let fallback = RoomtoneEditLedger(plan: safe)
        guard safe == plan, undoStack.count + redoStack.count <= Self.historyLimit else { return fallback }
        var cursor = safe
        for command in undoStack.reversed() {
            guard cursor == command.after, command.before.isValidForDesk else { return fallback }
            command.reverse(in: &cursor)
        }
        cursor = safe
        for command in redoStack.reversed() {
            guard cursor == command.before, command.after.isValidForDesk else { return fallback }
            command.apply(to: &cursor)
        }
        return self
    }
}

/// Main-actor confinement serializes index changes with pagination and desk edits.
@MainActor
protocol RoomtoneWorkspaceRepository: AnyObject {
    var totalRunCount: Int { get }
    var hasOlderRuns: Bool { get }
    func loadLedger() -> RoomtoneEditLedger
    func saveLedger(_ ledger: RoomtoneEditLedger) throws
    func append(_ run: RoomtoneRun) throws
    func loadEarlierRuns() -> [RoomtoneRun]
    func removeRun(_ id: UUID) throws
    func resetWorkspace()
    func takeStorageNotice() -> String?
}

/// Coordinates the compact desk in preferences and immutable rehearsal files.
/// Only this repository changes the order of paginated receipts.
@MainActor
final class RoomtoneDefaultsRepository: RoomtoneWorkspaceRepository {
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Roomtone", category: "Workspace")
    private var archive: RoomtoneRehearsalArchive
    private var entries: [RoomtoneRehearsalArchive.Entry] = []
    private var consumed = 0
    private var notice: String?
    private var deskIssue: RoomtoneStorageIssue?
    private static let pageSize = 20

    private enum Key {
        static let ledger = "roomtone.workspace.plan.v2"
        static let ledgerBackup = "roomtone.workspace.backup.v2"
        static let previousLedger = "roomtone.workspace.plan.v1"
        static let archivePrefix = "roomtone.rehearsals."
        static let index = archivePrefix + "index.v1"
        static let pending = archivePrefix + "pending.v1"
        static let wiping = "roomtone.workspace.reset.v1"
        static let migrated = "roomtone.workspace.migrated.v2"
    }

    var totalRunCount: Int { entries.count }
    var hasOlderRuns: Bool { consumed < entries.count }

    init(defaults: UserDefaults = .standard, archiveDirectory: URL? = nil) {
        self.defaults = defaults
        archive = RoomtoneRehearsalArchive(defaults: defaults, directory: archiveDirectory)
        if defaults.bool(forKey: Key.wiping) {
            resetWorkspace()
            return
        }
        do {
            entries = try archive.entries()
            try migrateRehearsals()
        } catch CocoaError.fileWriteOutOfSpace {
            report("Free some storage and reopen Roomtone. The original rehearsals are still saved.")
        } catch {
            report("The rehearsal archive could not be opened completely. Reopen Roomtone to retry.")
        }
    }

    /// Keep diagnostic logs free of names, dates, paths and plan contents.
    private func report(_ message: String) {
        log.warning("\(message, privacy: .public)")
        if notice == nil { notice = message }
    }

    func takeStorageNotice() -> String? {
        defer { notice = nil }
        return notice
    }

    func loadLedger() -> RoomtoneEditLedger {
        let saved = defaults.data(forKey: Key.ledger)
        let backup = defaults.data(forKey: Key.ledgerBackup)
        let original = defaults.data(forKey: Key.previousLedger)
        do {
            if let data = saved {
                do {
                    let current = try decoder.decode(RoomtoneSnapshot<RoomtoneEditLedger>.self, from: data).value
                    if current.repaired() == current { return current }
                } catch RoomtoneStorageIssue.unsupportedVersion {
                    throw RoomtoneStorageIssue.unsupportedVersion
                } catch {
                    // A missing or unreadable current copy falls through to the backup.
                }
            }
            if let backup {
                let restored = try decoder.decode(RoomtoneSnapshot<RoomtoneEditLedger>.self, from: backup).value
                guard restored.repaired() == restored else { throw RoomtoneStorageIssue.damaged }
                defaults.set(backup, forKey: Key.ledger)
                report("Roomtone restored the desk and edit history from the backup.")
                return restored
            }
            if let original {
                let legacy: RoomtoneEditLedger
                if let ledger = try? decoder.decode(RoomtoneEditLedger.self, from: original) {
                    legacy = ledger
                } else {
                    legacy = RoomtoneEditLedger(plan: try decoder.decode(RoomtonePlan.self, from: original))
                }
                let migrated = legacy.repaired()
                if legacy != migrated { report("The saved setup needed repairs. Roomtone cleared its edit history.") }
                try saveLedger(migrated)
                defaults.removeObject(forKey: Key.previousLedger)
                return migrated
            }
            if [Key.ledger, Key.ledgerBackup, Key.previousLedger].contains(where: { defaults.object(forKey: $0) != nil }) {
                throw RoomtoneStorageIssue.damaged
            }
        } catch RoomtoneStorageIssue.unsupportedVersion {
            deskIssue = .unsupportedVersion
            report("This desk uses a newer format. Update Roomtone to edit it. Your saved setup is unchanged.")
        } catch {
            deskIssue = .damaged
            report("The saved desk could not be read. Roomtone preserved the original data. Reset local data to start over.")
        }
        return RoomtoneEditLedger()
    }

    func saveLedger(_ ledger: RoomtoneEditLedger) throws {
        guard !defaults.bool(forKey: Key.wiping) else { throw CocoaError(.fileWriteUnknown) }
        if let deskIssue { throw deskIssue }
        let bytes = try encoder.encode(RoomtoneSnapshot(ledger))
        defaults.set(bytes, forKey: Key.ledgerBackup)
        defaults.set(bytes, forKey: Key.ledger)
    }

    func append(_ run: RoomtoneRun) throws {
        guard !defaults.bool(forKey: Key.wiping) else { throw CocoaError(.fileWriteUnknown) }
        guard !entries.contains(where: { $0.id == run.id }) else { return }
        entries.insert(try archive.save(run), at: 0)
        consumed += 1
    }

    func loadEarlierRuns() -> [RoomtoneRun] {
        var page: [RoomtoneRun] = []
        page.reserveCapacity(Self.pageSize)
        while hasOlderRuns && page.count < Self.pageSize {
            let item = entries[consumed]
            do {
                let run = try archive.read(item) { repaired in
                    report(repaired ? "Roomtone restored a rehearsal from its backup." :
                            "Roomtone opened a backup rehearsal. Free some storage to repair the main copy.")
                }
                page.append(run)
                consumed += 1
            } catch {
                // Leave both files on disk for recovery or a newer app.
                entries.remove(at: consumed)
                if case RoomtoneStorageIssue.unsupportedVersion = error {
                    report("Update Roomtone to read a newer rehearsal. The saved files are unchanged.")
                } else {
                    report("One or more rehearsals could not be read. Roomtone kept the files for recovery.")
                }
            }
        }
        return page
    }

    func removeRun(_ id: UUID) throws {
        guard let position = entries.firstIndex(where: { $0.id == id }) else { return }
        try archive.remove(entries[position])
        entries.remove(at: position)
        if position < consumed { consumed -= 1 }
    }

    /// The reset marker survives interruption, even between file and preference deletion.
    func resetWorkspace() {
        notice = nil
        defaults.set(true, forKey: Key.wiping)
        do {
            try archive.clear()
        } catch {
            report("Roomtone could not finish clearing the workspace. Reopen the app to retry.")
            return
        }
        for key in [Key.ledger, Key.ledgerBackup, Key.previousLedger, Key.migrated] {
            defaults.removeObject(forKey: key)
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Key.archivePrefix) {
            defaults.removeObject(forKey: key)
        }
        deskIssue = nil
        entries.removeAll()
        consumed = 0
        defaults.removeObject(forKey: Key.wiping)
    }

    /// A legacy index could be JSON, a string array, or absent after an
    /// interrupted write. Recover unindexed receipts too. Commit the oldest
    /// first so a retry can continue after the last successfully copied take.
    private func migrateRehearsals() throws {
        let interrupted = defaults.object(forKey: Key.pending) != nil
        guard interrupted || defaults.object(forKey: Key.index) != nil || !defaults.bool(forKey: Key.migrated) else { return }
        let previous = defaults.data(forKey: Key.index).flatMap { try? decoder.decode([UUID].self, from: $0) }
            ?? defaults.stringArray(forKey: Key.index)?.compactMap(UUID.init(uuidString:)) ?? []
        var ranks = [UUID: Int]()
        if !interrupted {
            for (position, id) in previous.enumerated() where ranks[id] == nil { ranks[id] = position }
        }
        var pending: [(key: String, run: RoomtoneRun)] = []
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Key.archivePrefix) {
            guard let id = UUID(uuidString: String(key.dropFirst(Key.archivePrefix.count))) else { continue }
            guard let data = defaults.data(forKey: key),
                  let run = try? decoder.decode(RoomtoneRun.self, from: data),
                  run.id == id, run.isUsableReceipt else {
                report("Roomtone preserved an unreadable rehearsal in the original archive.")
                continue
            }
            pending.append((key, run))
        }
        pending.sort {
            let lhs = ranks[$0.run.id] ?? Int.max
            let rhs = ranks[$1.run.id] ?? Int.max
            return lhs == rhs ? $0.run.date < $1.run.date : lhs > rhs
        }
        var copied = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var migrated: [RoomtoneRehearsalArchive.Entry] = []
        defer { entries.insert(contentsOf: migrated.reversed(), at: 0) }
        for (key, run) in pending {
            if let existing = copied[run.id] {
                // A crash between publishing a folder and clearing its old key
                // may leave both. Never discard an unrelated or damaged copy.
                guard let restored = try? archive.read(existing, onRecovery: { _ in
                    report("Roomtone recovered a rehearsal from its backup during migration.")
                }), restored == run else {
                    report("Roomtone kept a conflicting rehearsal in the original archive.")
                    continue
                }
            } else {
                let entry = try archive.save(run)
                migrated.append(entry)
                copied[run.id] = entry
            }
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Key.index)
        defaults.removeObject(forKey: Key.pending)
        defaults.set(true, forKey: Key.migrated)
    }
}
