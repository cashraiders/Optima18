import Combine
import Foundation

/// A manager can leave at any point. Only explicit clock advances are saved.
/// Returning to a running shift always requires pressing Play again.
@MainActor
final class LiveShiftStore: ObservableObject {
    @Published private var book = ShiftBook()
    @Published private(set) var isRunning = false
    @Published private(set) var blocked = false
    @Published private(set) var notice: String?
    private let journal: ShiftJournal

    var current: LiveShiftSession? { book.current }
    var isActive: Bool { book.active != nil }
    var completedCount: Int { book.completedCount }
    var history: [LiveShiftSession] { book.receipts }
    var openingBudget: Int { book.budget }
    var suggestedSeed: Int { (book.completedCount % 999 + 16) % 999 + 1 }

    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        journal = ShiftJournal(defaults: defaults, directory: directory)
        reload()
    }

    func reload() {
        isRunning = false
        do {
            let result = try journal.load()
            book = result.book
            blocked = false
            notice = result.recovered ? "The latest save was damaged or missing. The previous checkpoint is open." : nil
        } catch {
            blocked = true
            switch error {
            case ShiftJournalError.incompatible:
                notice = "This save uses a different version. Update Roomtone to read it. Both files are untouched."
            case ShiftJournalError.damaged:
                notice = "Neither checkpoint could be read. Both files are intact. You can reset live shifts to start over."
            default:
                notice = "Roomtone could not read this shift. Check device access and try again."
            }
        }
    }

    func start(plan: RoomtonePlan, seed: Int) {
        guard current == nil, !blocked else { return }
        guard plan.isValidForDesk, (1...999).contains(seed) else {
            notice = "Check your desk plan and choose a seed between 1 and 999."
            return
        }
        var next = book
        next.record(LiveShiftSession(plan: plan, seed: seed, budget: next.budget))
        commit(next)
    }

    func play() {
        guard let session = book.active, !blocked, session.cue == nil else { return }
        isRunning = true
    }

    func pause() { isRunning = false }

    func pulse() {
        guard isRunning else { return }
        step()
    }

    func step(choice: Int? = nil) {
        guard var session = book.active, session.advance(choice: choice) else { return }
        var next = book
        next.record(session)
        if session.isClosed || session.cue != nil { pause() }
        commit(next)
    }

    func jump() {
        guard var session = book.active, session.cue == nil else { return }
        pause()
        session.advanceToCue()
        var next = book
        next.record(session)
        commit(next)
    }

    /// Rebuild the previous decision point rather than refunding approximate
    /// counters. Stock, fractional throughput and the queue all rewind together.
    func undoDecision() {
        guard var ticket = book.active?.ticket, !ticket.choices.isEmpty else { return }
        pause()
        ticket.choices.removeLast()
        ticket.tick = ticket.choices.count * 4 + 1
        guard let restored = ticket.replay() else { return }
        var next = book
        next.record(restored)
        commit(next)
    }

    func returnToSetup() {
        pause()
        var next = book
        next.active = nil
        next.showingRecap = false
        commit(next)
    }

    @discardableResult
    func reset() -> Bool {
        pause()
        return commit(.init(), resetting: true)
    }

    @discardableResult
    private func commit(_ candidate: ShiftBook, resetting: Bool = false) -> Bool {
        guard !blocked || resetting else { return false }
        do {
            try journal.save(candidate, resetting: resetting)
            book = candidate
            blocked = false
            notice = nil
            return true
        } catch {
            pause()
            notice = "Could not save this change. Check free space and try again. The clock has stopped at your last checkpoint."
            return false
        }
    }
}
