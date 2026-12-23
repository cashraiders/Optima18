import Combine
import SwiftUI

struct OperationsReview: Identifiable {
    let id = UUID()
    let source: String
    let book: OperationsBook
    let baseline: Int
    let changed: Set<OpsSection>
}

struct DeskProposal: Identifiable {
    let id = UUID()
    let prior: RoomtonePlan
    let next: RoomtonePlan
    let revision: Int

    struct Difference: Identifiable {
        let id: String
        let old: String
        let new: String
    }

    /// List actual inputs as well as output changes. A timing-only edit may
    /// leave all financial and capacity figures identical.
    func differences() -> [Difference] {
        var result: [Difference] = []
        func check(_ field: String, _ a: String, _ b: String) {
            if a != b { result.append(Difference(id: field, old: a, new: b)) }
        }
        check("Name", prior.title, next.title)
        check("Date", prior.eventDate.formatted(RoomClock.eventDay), next.eventDate.formatted(RoomClock.eventDay))
        check("Doors", RoomClock.label(prior.openingHour), RoomClock.label(next.openingHour))
        check("Hours", "\(prior.durationHours)", "\(next.durationHours)")
        check("Guests", "\(prior.expectedGuests)", "\(next.expectedGuests)")
        check("Theme", prior.theme.title, next.theme.title)
        check("Floor", prior.floor.title, next.floor.title)
        check("Lighting", prior.lighting.title, next.lighting.title)
        check("Music", prior.music.title, next.music.title)
        check("Resident", prior.dj.title, next.dj.title)
        check("Guest artist", prior.artist.title, next.artist.title)
        check("Extra rooms", rooms(prior), rooms(next))
        for role in CrewRole.allCases { check(role.rawValue + " crew", "\(role.staffing(in: prior))", "\(role.staffing(in: next))") }
        check("Menu", prior.bar.title, next.bar.title)
        check("Stock", "\(prior.stock)", "\(next.stock)")
        check("Arrival wave", prior.arrival.title, next.arrival.title)
        return result
    }

    private func rooms(_ plan: RoomtonePlan) -> String {
        if plan.zones.isEmpty { return "None" }
        return plan.zones.map(\.title).sorted().joined(separator: ", ")
    }

    func effects() -> [Difference] {
        let a = RoomtoneProjection.calculate(prior), b = RoomtoneProjection.calculate(next)
        return [
            Difference(id: "Capacity", old: "\(a.capacity)", new: "\(b.capacity)"),
            Difference(id: "Wait", old: "\(a.waitMinutes) min", new: "\(b.waitMinutes) min"),
            Difference(id: "Serves", old: "\(a.barServes)", new: "\(b.barServes)"),
            Difference(id: "Mood", old: "\(a.satisfaction)%", new: "\(b.satisfaction)%"),
            Difference(id: "Margin", old: shiftMoney(a.net), new: shiftMoney(b.net))
        ]
    }
}

/// A binding publishes only committed writes. Undo is session-scoped, while
/// revision recovery survives termination and can restore individual sections.
@MainActor
final class OperationsStore: ObservableObject {
    @Published private(set) var revisions: [OperationsRevision] = []
    @Published private(set) var blocked = false
    @Published var warning: String?
    @Published var review: OperationsReview?
    @Published var proposal: DeskProposal?
    private var past: [OperationsBook] = []
    private var future: [OperationsBook] = []
    private let archive: OperationsArchive
    private let blank = OperationsBook()
    var book: OperationsBook { revisions.first?.book ?? blank }
    var revision: Int { revisions.first?.id ?? 0 }
    var canUndo: Bool { !past.isEmpty && !blocked }
    var canRedo: Bool { !future.isEmpty && !blocked }

    init(defaults: UserDefaults, location: URL? = nil) {
        archive = OperationsArchive(defaults: defaults, location: location)
        reload()
    }

    func reload() {
        do {
            let recent = try archive.open()
            clearSession()
            revisions = recent.revisions
            blocked = false
            if recent.damaged { warning = "A damaged revision was skipped. Check the loaded books before editing." }
        } catch {
            blocked = true
            warning = error.localizedDescription
        }
    }

    func reset() throws {
        try archive.erase()
        clearSession()
        revisions = []
        blocked = false
    }

    private func clearSession() {
        past.removeAll()
        future.removeAll()
        proposal = nil
        review = nil
        warning = nil
    }

    func binding<T>(_ key: WritableKeyPath<OperationsBook,T>) -> Binding<T> {
        Binding(get: { self.book[keyPath: key] }, set: { value in
            var candidate = self.book
            candidate[keyPath: key] = value
            do { try self.replace(candidate) }
            catch { self.warning = error.localizedDescription }
        })
    }

    private func persist(_ candidate: OperationsBook) throws {
        guard !blocked else { throw OperationsIssue.blocked }
        let saved = try archive.append(candidate)
        revisions = [saved] + revisions.prefix(2)
    }

    private func replace(_ candidate: OperationsBook) throws {
        let previous = book
        guard candidate != previous else { return }
        try persist(candidate)
        past.append(previous)
        if past.count > 24 { past.removeFirst() }
        future.removeAll()
    }

    func travel(backward: Bool) {
        guard let next = backward ? past.last : future.last else { return }
        do {
            let prior = book
            try persist(next)
            if backward {
                past.removeLast()
                future.append(prior)
            } else {
                future.removeLast()
                past.append(prior)
            }
        } catch { warning = error.localizedDescription }
    }

    func resetSection(_ section: OpsSection) {
        do { try replace(book.merging(blank, sections: [section])) }
        catch { warning = error.localizedDescription }
    }

    func compare(_ incoming: OperationsBook, source: String, baseline: Int) {
        guard revision == baseline else { warning = OperationsIssue.stale.localizedDescription; return }
        let changes = book.changed(from: incoming)
        guard !changes.isEmpty else { warning = "These books are identical to the current revision."; return }
        review = OperationsReview(source: source, book: incoming, baseline: baseline, changed: changes)
    }

    func restore(_ preview: OperationsReview, include: Set<OpsSection>) throws {
        guard preview.baseline == revision, !include.isEmpty, include.isSubset(of: preview.changed) else { throw OperationsIssue.stale }
        try replace(book.merging(preview.book, sections: include))
        review = nil
    }

    func propose(_ candidate: RoomtonePlan, desk: RoomtonePlan) {
        guard candidate.isValidForDesk else { warning = OperationsIssue.invalidPlan.localizedDescription; return }
        let offer = DeskProposal(prior: desk, next: candidate, revision: revision)
        guard !offer.differences().isEmpty else { warning = "The desk already matches these inputs."; return }
        proposal = offer
    }

    func apply(_ offer: DeskProposal, to studio: RoomtoneStudio) throws {
        guard revision == offer.revision, studio.plan == offer.prior else { throw OperationsIssue.stale }
        guard offer.next.isValidForDesk else { throw OperationsIssue.invalidPlan }
        studio.editPlan { $0 = offer.next }
        guard studio.plan == offer.next else { throw OperationsIssue.write }
        proposal = nil
    }
}

