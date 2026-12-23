import Combine
import Foundation

/// Shared view model for the desk, department editors and rehearsal archive.
/// Every successful edit publishes its forecast with the corresponding plan.
/// Undo and redo use the same persistence boundary as a department save.
@MainActor
final class RoomtoneStudio: ObservableObject {
    private struct WorkingNight {
        let ledger: RoomtoneEditLedger
        let forecast: RoomtoneForecast

        init(_ ledger: RoomtoneEditLedger) {
            self.ledger = ledger
            forecast = RoomtoneProjection.calculate(ledger.plan)
        }
    }

    private let repository: any RoomtoneWorkspaceRepository
    @Published private var night: WorkingNight
    @Published private(set) var runs: [RoomtoneRun]
    @Published var storageNotice: String?

    var plan: RoomtonePlan { night.ledger.plan }
    var forecast: RoomtoneForecast { night.forecast }
    var canUndo: Bool { !night.ledger.undoStack.isEmpty }
    var canRedo: Bool { !night.ledger.redoStack.isEmpty }
    var totalRunCount: Int { repository.totalRunCount }
    var hasOlderRuns: Bool { repository.hasOlderRuns }

    convenience init(defaults: UserDefaults = .standard) {
        self.init(repository: RoomtoneDefaultsRepository(defaults: defaults))
    }

    init(repository: any RoomtoneWorkspaceRepository) {
        self.repository = repository
        night = WorkingNight(repository.loadLedger())
        runs = repository.loadEarlierRuns()
        storageNotice = repository.takeStorageNotice()
    }

    /// Build a value copy first so a cancelled draft or failed write cannot
    /// invalidate the currently published projection or its redo branch.
    func editPlan(_ edit: (inout RoomtonePlan) -> Void) {
        var next = plan
        edit(&next)
        next.normalizeWorkspace()
        guard next != plan else { return }
        storeChange { $0.commit(next) }
    }

    func undoLastEdit() {
        guard canUndo else { return }
        storeChange { $0.undo() }
    }

    func redoLastEdit() {
        guard canRedo else { return }
        storeChange { $0.redo() }
    }

    private func storeChange(_ mutate: (inout RoomtoneEditLedger) -> Void) {
        var ledger = night.ledger
        mutate(&ledger)
        do {
            try persist(ledger)
        } catch {
            storageNotice = "This change could not be saved. Your previous setup is still on the desk."
        }
    }

    private func persist(_ ledger: RoomtoneEditLedger) throws {
        try repository.saveLedger(ledger)
        night = WorkingNight(ledger)
    }

    func exportPlan() throws -> Data {
        try RoomtonePlanTransfer.encode(plan)
    }

    func importPlan(_ data: Data) throws {
        let imported = try RoomtonePlanTransfer.decode(data)
        guard imported != plan else { return }
        var ledger = night.ledger
        ledger.commit(imported)
        try persist(ledger)
    }

    @discardableResult
    func runRehearsal() -> RoomtoneRun {
        let run = RoomtoneRun(id: UUID(), date: Date(), plan: plan, forecast: forecast)
        do {
            try repository.append(run)
            runs.insert(run, at: 0)
        } catch CocoaError.fileWriteOutOfSpace {
            storageNotice = "This rehearsal could not be saved. Free some storage, then run it again."
        } catch {
            storageNotice = "The rehearsal finished, but Roomtone could not save this take."
        }
        return run
    }

    func loadEarlierRuns() {
        guard hasOlderRuns else { return }
        runs.append(contentsOf: repository.loadEarlierRuns())
        if let message = repository.takeStorageNotice() { storageNotice = message }
    }

    func restorePlan(from run: RoomtoneRun) {
        editPlan { $0 = run.plan }
    }

    func removeRun(_ id: UUID) {
        do {
            try repository.removeRun(id)
            runs.removeAll { $0.id == id }
            if runs.count < 2 { loadEarlierRuns() }
        } catch {
            storageNotice = "The saved take is still in Reports. Try deleting it again."
        }
    }

    func resetWorkspace() {
        repository.resetWorkspace()
        if let message = repository.takeStorageNotice() {
            storageNotice = message
            return
        }
        storageNotice = nil
        night = WorkingNight(RoomtoneEditLedger())
        runs = []
    }
}
