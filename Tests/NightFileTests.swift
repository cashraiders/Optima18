import XCTest
@testable import nightclubmanager

@MainActor
final class NightFileTests: XCTestCase {
    private func folder() -> URL {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func populatedFile() throws -> NightFile {
        var file = NightFile(plan: RoomtonePlan())
        try file.tables.install(.mixed, plan: file.plan)
        file.finance.budget.doorPrice = 1550
        file.handover.now = 4
        file.notes = "Do not include in summary"
        return file
    }

    func testExportSelectionProtectsOtherDepartmentsAndIDs() throws {
        let original = try populatedFile()
        let copy = original.copy(including: [.finance, .handover], withNotes: false)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.plan, original.plan)
        XCTAssertEqual(copy.tables, TableBook())
        XCTAssertEqual(copy.finance, original.finance)
        XCTAssertEqual(copy.handover, original.handover)
        XCTAssertTrue(copy.notes.isEmpty)
        XCTAssertFalse(original.brief(includeNotes: false).contains(original.notes))
        XCTAssertTrue(original.brief(includeNotes: true).contains(original.notes))
        let encoded = try NightDocument.encode(copy)
        XCTAssertEqual(try NightDocument.decode(encoded), copy)
        XCTAssertEqual(try NightDocument.decode(NightDocument.encode(original)), original)
    }

    func testImportRejectsOtherDocumentTypesVersionsAndInvalidBooks() async throws {
        var file = try populatedFile()
        XCTAssertThrowsError(try NightDocument.decode(RoomtonePlanTransfer.encode(file.plan)))
        let data = try NightDocument.encode(file)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 20
        XCTAssertThrowsError(try NightDocument.decode(JSONSerialization.data(withJSONObject: object)))
        file.handover.now = 46
        XCTAssertThrowsError(try NightDocument.encode(file))
        let location = folder()
        try Data(repeating: 1, count: NightDocument.maximum + 1).write(to: location)
        do {
            _ = try await NightDocument.readSelection(location)
            XCTFail("Oversized input accepted")
        } catch NightFileIssue.tooLarge {}
    }

    func testArchivedFileFreezesAndOnlyArchivedFilesCanBeRemoved() async throws {
        let directory = folder()
        let store = NightStore(defaults: .standard, location: directory)
        await store.reload()
        let source = try populatedFile()
        XCTAssertTrue(store.create(source))
        XCTAssertFalse(store.deleteArchived())
        store.togglePin()
        store.toggleArchive()
        let archived = try XCTUnwrap(store.current)
        XCTAssertTrue(archived.archived)
        XCTAssertFalse(archived.pinned)
        store.clear(.tables)
        XCTAssertEqual(store.current, archived)
        store.close()
        await store.reload()
        XCTAssertTrue(store.open(source.id))
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.current, archived)
        XCTAssertTrue(store.deleteArchived())
        XCTAssertTrue(store.shelf.cards.isEmpty)
        XCTAssertNil(store.current)
        await store.reload()
        XCTAssertTrue(store.shelf.cards.isEmpty)
    }

    func testFailedEditsDoNotClearRedoOrCrossNightBoundaries() async throws {
        let store = NightStore(defaults: .standard, location: folder())
        await store.reload()
        let first = try populatedFile()
        XCTAssertTrue(store.create(first))
        let clock = store.binding(\.handover.now, in: first)
        clock.wrappedValue = 7
        store.travel(backward: true)
        XCTAssertEqual(store.current, first)
        clock.wrappedValue = 80
        XCTAssertTrue(store.canRedo)
        XCTAssertEqual(store.current, first)
        store.travel(backward: false)
        XCTAssertEqual(clock.wrappedValue, 7)
        var tooShort = first.plan
        tooShort.durationHours = 3
        XCTAssertFalse(store.refresh(from: tooShort))
        let second = NightFile(plan: tooShort)
        XCTAssertTrue(store.create(second))
        clock.wrappedValue = 10
        XCTAssertEqual(store.current, second)
        XCTAssertTrue(store.open(first.id))
        XCTAssertEqual(clock.wrappedValue, 7)
    }

    func testConcurrentWriterCannotBeOverwrittenByAnOldView() async throws {
        let directory = folder()
        let a = NightStore(defaults: .standard, location: directory)
        let b = NightStore(defaults: .standard, location: directory)
        await a.reload()
        let original = try populatedFile()
        XCTAssertTrue(a.create(original))
        await b.reload()
        XCTAssertTrue(b.open(original.id))
        a.clear(.finance)
        b.clear(.handover)
        XCTAssertEqual(b.warning, NightFileIssue.stale.localizedDescription)
        XCTAssertEqual(b.current, original)
        XCTAssertFalse(b.canUndo)
        XCTAssertTrue(b.open(original.id))
        XCTAssertEqual(a.current, b.current)
    }

    func testDamagedFilesStaySeparateFromWorkingFilesAndResetIsScoped() async throws {
        let directory = folder()
        let shelf = NightShelf(defaults: .standard, location: directory)
        let original = try populatedFile()
        _ = try shelf.save(original, replacing: nil)
        let missing = UUID()
        let broken = shelf.location(missing)
        try Data("invalid".utf8).write(to: broken)
        let unknown = directory.appending(path: "notes.txt")
        try Data("keep".utf8).write(to: unknown)
        let listing = try await shelf.scan()
        XCTAssertEqual(listing.unreadable, [missing])
        XCTAssertEqual(listing.cards.map(\.id), [original.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: broken.path))
        try shelf.clear()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["notes.txt"])
    }

    func testOverlapsAcrossMidnightAndFilterOrdering() throws {
        var file = try populatedFile()
        file.plan.openingHour = 22
        let first = NightCard(file, updated: Date(), size: 20)
        let next = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: file.plan.eventDate))
        var other = NightFile(plan: file.plan)
        other.plan.eventDate = next
        other.plan.openingHour = 3
        other.pinned = true
        let overlap = NightCard(other, updated: .distantPast, size: 15)
        XCTAssertTrue(first.intersects(overlap))
        other.plan.openingHour = 4
        XCTAssertFalse(first.intersects(NightCard(other, updated: Date(), size: 15)))
        var query = NightQuery()
        XCTAssertEqual(query.results([first, overlap]).first?.id, overlap.id)
        query.term = "not ASSEMBLY"
        XCTAssertEqual(query.results([first, overlap]).map(\.id), [first.id])
        query.term = ""
        query.department = .tables
        XCTAssertEqual(query.results([first, overlap]).map(\.id), [first.id])
    }

    func testNightReviewIncludesUnpostedCashAndProtectsJournalNames() throws {
        var file = try populatedFile()
        try file.finance.record(FinanceEntry(name: "Private description", amount: 3500))
        let review = NightReview(file: file)
        XCTAssertTrue(review.items(for: .finance).contains { $0.contains("drawer count") })
        let all = review.summary(including: Set(NightDepartment.allCases), issuesOnly: false)
        XCTAssertFalse(all.contains("Private description"))
        XCTAssertFalse(all.contains(file.notes))
        let handover = review.summary(including: [.handover], issuesOnly: true)
        XCTAssertFalse(handover.contains("Posted results"))
        XCTAssertFalse(handover.contains("drawer count"))
        file.finance.ledger[0].hour = 8
        XCTAssertThrowsError(try NightDocument.encode(file))
        file.finance.ledger[0].hour = 10
        XCTAssertNoThrow(try NightDocument.encode(file))
    }
}
