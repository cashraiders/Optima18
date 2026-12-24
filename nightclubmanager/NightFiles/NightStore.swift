import Combine
import SwiftUI

@MainActor
final class NightStore: ObservableObject {
    @Published private(set) var shelf = NightList()
    @Published private(set) var current: NightFile?
    @Published private(set) var ready = false
    @Published var warning: String?
    private let archive: NightShelf
    private var previous: [NightFile] = []
    private var future: [NightFile] = []
    private var baseline: Data?
    private var generation = 0

    var canUndo: Bool { !previous.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    init(defaults: UserDefaults, location: URL? = nil) {
        archive = NightShelf(defaults: defaults, location: location)
    }

    func reload() async {
        generation += 1
        let request = generation
        ready = false
        do {
            let listing = try await archive.scan()
            guard request == generation, !Task.isCancelled else { return }
            shelf = listing
            ready = true
        } catch {
            if request == generation && !Task.isCancelled { warning = error.localizedDescription }
        }
    }

    func reset() throws {
        generation += 1
        try archive.clear()
        close()
        ready = false
        shelf = .init()
        warning = nil
    }

    func close() {
        current = nil
        baseline = nil
        previous.removeAll()
        future.removeAll()
    }

    private func publish(_ file: NightFile, data: Data, changed: Bool) {
        baseline = data
        current = file
        if changed { shelf.record(NightCard(file, updated: Date(), size: data.count)) }
    }

    @discardableResult
    func open(_ id: UUID) -> Bool {
        do {
            guard ready else { throw NightFileIssue.busy }
            let (file, bytes) = try archive.open(id)
            close()
            publish(file, data: bytes, changed: false)
            return true
        } catch { warning = error.localizedDescription; return false }
    }

    @discardableResult
    func create(_ file: NightFile) -> Bool {
        do {
            guard ready else { throw NightFileIssue.busy }
            let bytes = try archive.save(file, replacing: nil)
            close()
            publish(file, data: bytes, changed: true)
            return true
        } catch { warning = error.localizedDescription; return false }
    }

    @discardableResult
    func deleteArchived() -> Bool {
        do {
            guard let file = current, let baseline, file.archived else { throw NightFileIssue.missing }
            try archive.delete(file.id, matching: baseline)
            shelf.cards.removeAll { $0.id == file.id }
            close()
            return true
        } catch { warning = error.localizedDescription; return false }
    }

    private func replace(_ file: NightFile) throws {
        guard current?.id == file.id, let baseline else { throw NightFileIssue.stale }
        let bytes = try archive.save(file, replacing: baseline)
        publish(file, data: bytes, changed: true)
    }

    @discardableResult
    private func edit(allowArchived: Bool = false, _ change: (inout NightFile) throws -> Void) -> Bool {
        do {
            guard let before = current else { throw NightFileIssue.missing }
            guard !before.archived || allowArchived else { throw NightFileIssue.closed }
            var next = before
            try change(&next)
            guard next != before else { return true }
            try replace(next)
            previous.append(before)
            if previous.count > 20 { previous.removeFirst() }
            future.removeAll()
            return true
        } catch { warning = error.localizedDescription; return false }
    }

    func travel(backward: Bool) {
        guard let before = current, let after = backward ? previous.last : future.last else { return }
        do {
            try replace(after)
            if backward {
                previous.removeLast()
                future.append(before)
            } else {
                future.removeLast()
                previous.append(before)
            }
        } catch { warning = error.localizedDescription }
    }

    /// The fallback keeps a departing SwiftUI view readable, but a delayed
    /// write from that view must never land in a different night.
    func binding<T>(_ path: WritableKeyPath<NightFile, T>, in file: NightFile) -> Binding<T> {
        Binding(get: {
            let source = self.current?.id == file.id ? self.current : nil
            return (source ?? file)[keyPath: path]
        }, set: { value in
            guard self.current?.id == file.id else { return }
            self.edit { $0[keyPath: path] = value }
        })
    }

    func togglePin() {
        edit { $0.pinned.toggle() }
    }

    func toggleArchive() {
        edit(allowArchived: true) {
            $0.archived.toggle()
            $0.pinned = false
        }
    }

    func updateDetails(title: String, date: Date, notes: String) -> Bool {
        edit {
            $0.plan.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.plan.eventDate = date
            $0.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func refresh(from plan: RoomtonePlan) -> Bool {
        edit { try $0.updatePlan(plan) }
    }

    func clear(_ department: NightDepartment) {
        edit { $0.clear(department) }
    }
}
