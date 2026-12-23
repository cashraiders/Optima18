import Foundation
import XCTest
@testable import nightclubmanager

@MainActor
final class RoomArchiveTests: XCTestCase {
    @MainActor private struct Workspace {
        let defaults: UserDefaults
        let root: URL

        var folder: URL { root.appending(path: "Rehearsals") }

        func open() -> RoomtoneStudio {
            RoomtoneStudio(repository: RoomtoneDefaultsRepository(defaults: defaults, archiveDirectory: root))
        }

        func directory(of run: RoomtoneRun) throws -> URL {
            let folders = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return try XCTUnwrap(folders.first { $0.lastPathComponent.hasSuffix(run.id.uuidString) })
        }

        func storeLegacy(_ run: RoomtoneRun) throws {
            defaults.set(try JSONEncoder().encode(run), forKey: "roomtone.rehearsals." + run.id.uuidString)
        }
    }

    private func workspace() throws -> Workspace {
        let suite = "Archive.Tests." + UUID().uuidString
        let root = URL.temporaryDirectory.appending(path: suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        return Workspace(defaults: defaults, root: root)
    }

    private func sample(_ timestamp: TimeInterval = 10) -> RoomtoneRun {
        let plan = RoomtonePlan()
        return RoomtoneRun(id: UUID(), date: Date(timeIntervalSince1970: timestamp),
                           plan: plan, forecast: RoomtoneProjection.calculate(plan))
    }

    func testVersionedPairSurvivesPrimaryCorruptionAndRepairsIt() throws {
        let env = try workspace()
        let writer = env.open()
        XCTAssertNil(writer.storageNotice)
        let saved = writer.runRehearsal()
        let folder = try env.directory(of: saved)
        let primary = folder.appending(path: "take.json")
        let backup = try Data(contentsOf: folder.appending(path: "backup.json"))
        let envelope = try JSONDecoder().decode(RoomtoneSnapshot<RoomtoneRun>.self, from: backup)
        XCTAssertEqual(envelope.version, 2)
        XCTAssertEqual(envelope.value, saved)
        XCTAssertNil(env.defaults.object(forKey: "roomtone.rehearsals." + saved.id.uuidString))
        try Data("{".utf8).write(to: primary)
        let reopened = env.open()
        XCTAssertEqual(reopened.runs, [saved])
        XCTAssertTrue(reopened.storageNotice?.contains("backup") == true)
        XCTAssertEqual(try Data(contentsOf: primary), backup)
        XCTAssertNil(env.open().storageNotice)
    }

    func testReceiptIdentityIsValidatedBeforeRestoringBackup() throws {
        let env = try workspace()
        let saved = env.open().runRehearsal()
        let primary = try env.directory(of: saved).appending(path: "take.json")
        try JSONEncoder().encode(RoomtoneSnapshot(sample())).write(to: primary)
        let reader = env.open()
        XCTAssertEqual(reader.runs, [saved])
        XCTAssertNotNil(reader.storageNotice)
    }

    func testDamagedTakeOnSecondPageIsSkippedWithoutLosingNeighborsOrFiles() throws {
        let env = try workspace()
        let writer = env.open()
        let takes = (0..<23).map { _ in writer.runRehearsal() }
        let folder = try env.directory(of: takes[1])
        for file in ["take.json", "backup.json"] {
            try Data().write(to: folder.appending(path: file))
        }
        let reader = env.open()
        XCTAssertEqual(reader.runs.count, 20)
        XCTAssertNil(reader.storageNotice)
        reader.loadEarlierRuns()
        XCTAssertEqual(reader.runs, takes.reversed().filter { $0 != takes[1] })
        XCTAssertNotNil(reader.storageNotice)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "take.json").path))
        XCTAssertEqual(reader.totalRunCount, 22)
        XCTAssertFalse(reader.hasOlderRuns)
    }

    func testNewerReceiptIsPreservedWithoutRollingItBack() throws {
        let env = try workspace()
        let saved = env.open().runRehearsal()
        let primary = try env.directory(of: saved).appending(path: "take.json")
        let future = Data(#"{"version":99,"futureValue":[]}"#.utf8)
        try future.write(to: primary)
        let reader = env.open()
        XCTAssertTrue(reader.runs.isEmpty)
        XCTAssertTrue(reader.storageNotice?.contains("newer") == true)
        XCTAssertEqual(try Data(contentsOf: primary), future)
    }

    func testMigrationRespectsExplicitOrderAndKeepsOrphansAndInvalidSources() throws {
        let env = try workspace()
        let first = sample(10), second = sample(80), orphan = sample(40)
        for run in [first, second, orphan] { try env.storeLegacy(run) }
        let badKey = "roomtone.rehearsals." + UUID().uuidString
        env.defaults.set(Data([0]), forKey: badKey)
        let oldIndex = try JSONEncoder().encode([first.id, second.id, first.id])
        env.defaults.set(oldIndex, forKey: "roomtone.rehearsals.index.v1")
        let reader = env.open()
        XCTAssertEqual(reader.runs, [first, second, orphan])
        XCTAssertNotNil(reader.storageNotice)
        XCTAssertEqual(env.defaults.data(forKey: badKey), Data([0]))
        XCTAssertNil(env.defaults.object(forKey: "roomtone.rehearsals.index.v1"))
        XCTAssertNil(env.defaults.object(forKey: "roomtone.rehearsals." + first.id.uuidString))
        XCTAssertEqual(env.open().runs, reader.runs)
    }

    func testInterruptedMigrationIsIdempotentAndRecoversWithoutIndex() throws {
        let env = try workspace()
        let first = sample(1), second = sample(2), third = sample(3)
        try env.storeLegacy(first)
        XCTAssertEqual(env.open().runs, [first])
        for record in [second, first, third] { try env.storeLegacy(record) }
        env.defaults.set(true, forKey: "roomtone.rehearsals.pending.v1")
        let reader = env.open()
        XCTAssertEqual(reader.runs, [third, second, first])
        XCTAssertEqual(env.open().runs, reader.runs)
        XCTAssertNil(env.defaults.object(forKey: "roomtone.rehearsals.pending.v1"))
    }

    func testUnavailableDirectoryKeepsLegacyDataAndAllowsRetry() throws {
        let env = try workspace()
        let original = sample()
        try env.storeLegacy(original)
        try Data([0]).write(to: env.root)
        let blocked = env.open()
        XCTAssertNotNil(blocked.storageNotice)
        blocked.storageNotice = nil
        blocked.runRehearsal()
        XCTAssertNotNil(blocked.storageNotice)
        XCTAssertTrue(blocked.runs.isEmpty)
        XCTAssertNotNil(env.defaults.data(forKey: "roomtone.rehearsals." + original.id.uuidString))
        try FileManager.default.removeItem(at: env.root)
        XCTAssertEqual(env.open().runs, [original])
    }

    func testStagedFoldersAreNeverPublishedAndDeletionSurvivesRelaunch() throws {
        let env = try workspace()
        let writer = env.open()
        let saved = writer.runRehearsal()
        let stage = env.folder.appending(path: ".stage-" + UUID().uuidString)
        try FileManager.default.copyItem(at: env.directory(of: saved), to: stage)
        XCTAssertEqual(env.open().runs, [saved])
        writer.removeRun(saved.id)
        XCTAssertTrue(env.open().runs.isEmpty)
        writer.resetWorkspace()
        XCTAssertFalse(FileManager.default.fileExists(atPath: env.folder.path))
    }

    func testClockRollbackDoesNotReorderSavedTakes() throws {
        let env = try workspace()
        let storage = RoomtoneDefaultsRepository(defaults: env.defaults, archiveDirectory: env.root)
        let earlier = sample(100), latest = sample(10)
        try storage.append(earlier)
        try storage.append(latest)
        try storage.append(latest)
        XCTAssertEqual(env.open().runs, [latest, earlier])
    }

    func testOldCommandLedgerMigratesAndRecoversUndoAndRedo() throws {
        let env = try workspace()
        var history = RoomtoneEditLedger()
        var change = history.plan
        change.doorCrew = 8
        history.commit(change)
        change.stock = 1780
        history.commit(change)
        history.undo()
        env.defaults.set(try JSONEncoder().encode(history), forKey: "roomtone.workspace.plan.v1")
        XCTAssertEqual(env.open().plan, history.plan)
        XCTAssertNil(env.defaults.object(forKey: "roomtone.workspace.plan.v1"))
        env.defaults.set(Data([0]), forKey: "roomtone.workspace.plan.v2")
        let recovered = env.open()
        XCTAssertNotNil(recovered.storageNotice)
        XCTAssertTrue(recovered.canUndo)
        XCTAssertTrue(recovered.canRedo)
        recovered.redoLastEdit()
        XCTAssertEqual(recovered.plan, change)
        XCTAssertEqual(env.open().plan, change)
    }

    func testFutureDeskIsReadOnlyUntilExplicitReset() throws {
        let env = try workspace()
        let future = Data(#"{"version":8}"#.utf8)
        env.defaults.set(future, forKey: "roomtone.workspace.plan.v2")
        let reader = env.open()
        XCTAssertTrue(reader.storageNotice?.contains("newer") == true)
        reader.editPlan { $0.stock = 777 }
        XCTAssertEqual(env.defaults.data(forKey: "roomtone.workspace.plan.v2"), future)
        XCTAssertNotEqual(reader.plan.stock, 777)
        reader.resetWorkspace()
        reader.editPlan { $0.stock = 777 }
        XCTAssertEqual(env.open().plan.stock, 777)
    }

    func testSeparateDefaultSuitesCannotSeeOrDeleteEachOthersRehearsals() throws {
        let first = try workspace(), second = try workspace()
        let writer = RoomtoneStudio(defaults: first.defaults)
        defer { writer.resetWorkspace() }
        let run = writer.runRehearsal()
        let other = RoomtoneStudio(defaults: second.defaults)
        XCTAssertTrue(other.runs.isEmpty)
        other.resetWorkspace()
        XCTAssertEqual(RoomtoneStudio(defaults: first.defaults).runs, [run])
    }
}
