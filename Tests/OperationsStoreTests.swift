import SwiftUI
import XCTest
@testable import nightclubmanager

@MainActor
final class OperationsStoreTests: XCTestCase {
    private struct Fixture {
        let defaults: UserDefaults
        let root: URL
        var folder: URL { root.appending(path: "Operations", directoryHint: .isDirectory) }
    }

    private func fixture() throws -> Fixture {
        let suite = "Roomtone.Operations.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        return Fixture(defaults: defaults, root: root)
    }

    /// The booking is deliberately made last, after constructing the fitted
    /// arrival, programming, staffing and inventory proposal.
    private func preparedVenue(for plan: RoomtonePlan) throws -> OperationsBook {
        var book = OperationsBook()
        let group = GuestGroup(label: "Balcony", channel: .advance, issued: 192, price: 12,
                               chance: 100, start: 0, span: plan.durationHours * 4)
        try book.guests.save(group)
        let arrivals = try GuestOutlook(book.guests, plan: plan).closestPlan()
        book.program = try ShowArranger(book: book.program, plan: arrivals).arrange(.init(order: .headline))
        let show = ShowNight(plan: arrivals, book: book.program).recommendation()
        var allocator = CrewBuilder(CrewSheet(members: CrewMember.house(for: show)), plan: show)
        book.crew.sheet = allocator.build(allowSwaps: true)
        let staffed = CrewOutlook(book.crew.sheet, plan: show).proposal(.average)
        book.supply.selected = .zeroProof
        let demand = book.supply.demand(for: staffed)
        let delivery = SupplyOrderMethod.exact.build(for: demand, book: book.supply)
        try book.supply.receive(delivery)
        var scheduled = demand.plan
        scheduled.stock = demand.forecast.barServes
        var booking = ClubBooking(plan: scheduled)
        booking.confirmed = true
        try book.calendar.insert([booking])
        try book.validate()
        return book
    }

    func testDocumentRoundTripAndCappedProviderReads() async throws {
        let f = try fixture()
        let book = try preparedVenue(for: .init())
        let document = try OperationsDocument.encode(book)
        let url = f.root.appending(path: "Opening.json")
        try document.write(to: url)
        let imported = try await OperationsDocument.readSelection(url)
        XCTAssertEqual(imported, book)
        XCTAssertEqual(try RoomtoneFileReader.read(url, limit: 17), Data(document.prefix(17)))

        var nearLimit = document
        nearLimit.append(Data(repeating: 32, count: OperationsDocument.limit - 1 - document.count))
        XCTAssertEqual(try OperationsDocument.decode(nearLimit), book)
        nearLimit.append(32)
        XCTAssertThrowsError(try OperationsDocument.decode(nearLimit)) {
            XCTAssertEqual($0 as? OperationsIssue, .length)
        }
        nearLimit.append(Data(repeating: 32, count: 100))
        try nearLimit.write(to: url)
        do {
            _ = try await OperationsDocument.readSelection(url)
            XCTFail("Accepted an oversized provider document")
        } catch { XCTAssertEqual(error as? OperationsIssue, .length) }
    }

    func testWrongDocumentMalformedBodyAndInvalidSection() throws {
        let invalid = [
            Data("[".utf8),
            try JSONEncoder().encode(RoomtonePlan()),
            Data(#"{"header":{"kind":"roomtone.operations","schema":1},"venue":{}}"#.utf8),
            Data(#"{"header":{"kind":"other","schema":1}}"#.utf8)
        ]
        for data in invalid {
            XCTAssertThrowsError(try OperationsDocument.decode(data)) {
                XCTAssertEqual($0 as? OperationsIssue, .format)
            }
        }
        let future = Data(#"{"header":{"kind":"roomtone.operations","schema":42}}"#.utf8)
        XCTAssertThrowsError(try OperationsDocument.decode(future)) {
            XCTAssertEqual($0 as? OperationsIssue, .version)
        }

        var book = OperationsBook()
        book.supply.budget = -1
        XCTAssertThrowsError(try OperationsDocument.encode(book))
        let valid = try OperationsDocument.encode(.init())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        var venue = try XCTUnwrap(object["venue"] as? [String: Any])
        var supplies = try XCTUnwrap(venue["supply"] as? [String: Any])
        supplies["budget"] = -1
        venue["supply"] = supplies
        object["venue"] = venue
        let altered = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try OperationsDocument.decode(altered))
    }

    func testThreeRevisionRotationDamagedHeadAndRecovery() throws {
        let f = try fixture()
        let archive = OperationsArchive(defaults: f.defaults, location: f.folder)
        XCTAssertTrue(try archive.open().revisions.isEmpty)
        var value = OperationsBook()
        for index in 1...5 {
            value.supply.reserve = index
            XCTAssertEqual(try archive.append(value).id, index)
        }
        let retained = try FileManager.default.contentsOfDirectory(atPath: f.folder.path)
        XCTAssertEqual(Set(retained), ["3.json", "4.json", "5.json"])
        try Data("interrupted".utf8).write(to: f.folder.appending(path: "5.json"))
        let unrelated = f.folder.appending(path: "06.json")
        try Data().write(to: unrelated)
        let recovered = OperationsStore(defaults: f.defaults, location: f.folder)
        XCTAssertFalse(recovered.blocked)
        XCTAssertNotNil(recovered.warning)
        XCTAssertEqual(recovered.book.supply.reserve, 4)
        XCTAssertEqual(recovered.revisions.map(\.id), [4, 3])
        recovered.binding(\.supply.reserve).wrappedValue = 15
        XCTAssertEqual(recovered.revisions.map(\.id), [6, 4, 3])
        let next = try archive.open()
        XCTAssertFalse(next.damaged)
        XCTAssertEqual(next.revisions.map(\.book.supply.reserve), [15, 4, 3])
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testArchiveIgnoresDirectoriesAndNeverFollowsLinksDuringRotationOrReset() throws {
        let f = try fixture()
        let archive = OperationsArchive(defaults: f.defaults, location: f.folder)
        let manager = FileManager.default
        let occupied = f.folder.appending(path: "5.json", directoryHint: .isDirectory)
        try manager.createDirectory(at: occupied, withIntermediateDirectories: true)
        let marker = occupied.appending(path: "preserve")
        let payload = try OperationsDocument.encode(.init())
        try payload.write(to: marker)
        let link = f.folder.appending(path: "7.json")
        try manager.createSymbolicLink(at: link, withDestinationURL: marker)
        XCTAssertTrue(try archive.open().revisions.isEmpty)
        for id in 1...4 { XCTAssertEqual(try archive.append(.init()).id, id) }
        XCTAssertThrowsError(try archive.append(.init()))
        XCTAssertEqual(try archive.open().revisions.map(\.id), [4, 3, 2])
        try archive.erase()
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: f.folder.path)), ["5.json", "7.json"])
        XCTAssertEqual(try Data(contentsOf: link), payload)
    }

    func testUnknownVersionAndTotalCorruptionNeverOverwriteOriginalFiles() throws {
        let f = try fixture()
        let archive = OperationsArchive(defaults: f.defaults, location: f.folder)
        _ = try archive.append(.init())
        let future = Data(#"{"header":{"kind":"roomtone.operations","schema":2}}"#.utf8)
        let head = f.folder.appending(path: "2.json")
        try future.write(to: head)
        let store = OperationsStore(defaults: f.defaults, location: f.folder)
        XCTAssertTrue(store.blocked)
        XCTAssertEqual(store.warning, OperationsIssue.version.localizedDescription)
        store.binding(\.supply.reserve).wrappedValue = 12
        XCTAssertEqual(try Data(contentsOf: head), future)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.folder.appending(path: "3.json").path))
        for index in 1...2 { try Data().write(to: f.folder.appending(path: "\(index).json")) }
        store.reload()
        XCTAssertTrue(store.blocked)
        XCTAssertEqual(store.warning, OperationsIssue.damaged.localizedDescription)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.folder.path).count, 2)
        try store.reset()
        XCTAssertFalse(store.blocked)
        XCTAssertNil(store.warning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.folder.path))
        store.binding(\.supply.reserve).wrappedValue = 15
        XCTAssertEqual(store.revision, 1)
    }

    func testWriteFailureAndConcurrentRevisionDoNotPublishOrConsumeUndo() throws {
        let f = try fixture()
        let store = OperationsStore(defaults: f.defaults, location: f.folder)
        let reserve = store.binding(\.supply.reserve)
        // A regular file in place of the requested directory rejects the
        // write on every simulator without depending on Unix permissions.
        let collision = f.root.appending(path: "Operations", directoryHint: .notDirectory)
        try Data("occupied".utf8).write(to: collision)
        reserve.wrappedValue = 20
        XCTAssertNotNil(store.warning)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.revision, 0)
        XCTAssertEqual(try Data(contentsOf: collision), Data("occupied".utf8))
        try FileManager.default.removeItem(at: collision)
        store.reload()
        reserve.wrappedValue = 20
        XCTAssertTrue(store.canUndo)
        let other = OperationsStore(defaults: f.defaults, location: f.folder)
        other.binding(\.supply.reserve).wrappedValue = 25
        store.travel(backward: true)
        XCTAssertEqual(store.warning, OperationsIssue.stale.localizedDescription)
        XCTAssertEqual(store.book.supply.reserve, 20)
        XCTAssertTrue(store.canUndo)
        XCTAssertFalse(store.canRedo)
        store.reload()
        XCTAssertEqual(store.book.supply.reserve, 25)
        XCTAssertFalse(store.canUndo)
    }

    func testEditingBranchPersistsWhileSessionHistoryIsBounded() throws {
        let f = try fixture()
        let store = OperationsStore(defaults: f.defaults, location: f.folder)
        let budget = store.binding(\.supply.budget)
        for i in 1...27 { budget.wrappedValue = i }
        for _ in 0..<24 { store.travel(backward: true) }
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.book.supply.budget, 3)
        store.travel(backward: false)
        XCTAssertEqual(store.book.supply.budget, 4)
        budget.wrappedValue = 4
        XCTAssertTrue(store.canRedo)
        budget.wrappedValue = 900
        XCTAssertFalse(store.canRedo)
        let reopened = OperationsStore(defaults: f.defaults, location: f.folder)
        XCTAssertEqual(reopened.book, store.book)
        XCTAssertFalse(reopened.canUndo)
        XCTAssertEqual(reopened.revisions.map(\.book.supply.budget), [900, 4, 3])
    }

    func testPartialImportRequiresAnUnchangedBaselineAndSelectedChanges() throws {
        let f = try fixture()
        let store = OperationsStore(defaults: f.defaults, location: f.folder)
        let incoming = try preparedVenue(for: .init())
        let all = Set(OpsSection.allCases)
        store.compare(incoming, source: "Operations file", baseline: 0)
        let preview = try XCTUnwrap(store.review)
        XCTAssertEqual(preview.changed, all)
        XCTAssertThrowsError(try store.restore(preview, include: []))
        let selected: Set<OpsSection> = [.calendar, .guests, .supply]
        try store.restore(preview, include: selected)
        XCTAssertEqual(store.book.changed(from: OperationsBook()), selected)
        XCTAssertNil(store.review)
        XCTAssertThrowsError(try store.restore(preview, include: all))
        store.compare(incoming, source: "Older file", baseline: 0)
        XCTAssertEqual(store.warning, OperationsIssue.stale.localizedDescription)
        XCTAssertNil(store.review)
        store.compare(incoming, source: "Remaining", baseline: store.revision)
        let rest = try XCTUnwrap(store.review)
        XCTAssertEqual(rest.changed, [.program, .crew])
        XCTAssertThrowsError(try store.restore(rest, include: [.supply]))
        try store.restore(rest, include: rest.changed)
        XCTAssertEqual(store.book, incoming)
        store.resetSection(.supply)
        XCTAssertEqual(store.book.changed(from: incoming), [.supply])
        store.travel(backward: true)
        XCTAssertEqual(store.book, incoming)
    }

    func testOpeningPackMergesFourInputsAgainstTheConfirmedBookingWithoutTouchingLiveShift() throws {
        let f = try fixture()
        let studio = RoomtoneStudio(repository: RoomtoneDefaultsRepository(
            defaults: f.defaults, archiveDirectory: f.root.appending(path: "Rehearsals")))
        let session = LiveShiftStore(defaults: f.defaults, directory: f.root.appending(path: "Shift"))
        let original = studio.plan
        session.start(plan: original, seed: 17)
        session.step()
        let checkpoint = try XCTUnwrap(session.current)
        let store = OperationsStore(defaults: f.defaults, location: f.folder)
        let incoming = try preparedVenue(for: original)
        store.compare(incoming, source: "Floor manager", baseline: 0)
        try store.restore(XCTUnwrap(store.review), include: Set(OpsSection.allCases))
        let pack = OpeningPack(book: store.book, original: original, useList: true,
                               useShow: true, useTeam: true, useShelf: true)
        let prepared = try pack.applySelection()
        XCTAssertEqual(prepared, incoming.calendar.bookings.first?.plan)
        XCTAssertEqual(prepared.expectedGuests, 192)
        XCTAssertEqual(prepared.bar, .zeroProof)
        XCTAssertTrue(prepared.stock >= 40)
        let findings = pack.findings(for: prepared)
        XCTAssertEqual(Set(findings.map(\.id)), Set(OpsSection.allCases))
        for section in [OpsSection.calendar, .program, .supply] {
            XCTAssertTrue(findings.contains { $0.id == section && $0.ready }, section.rawValue)
        }
        let handover = pack.handover(prepared)
        XCTAssertTrue(handover.contains("192 guests"))
        XCTAssertTrue(handover.contains("Ready"))
        store.propose(prepared, desk: studio.plan)
        let offer = try XCTUnwrap(store.proposal)
        XCTAssertTrue(offer.differences().contains { $0.id == "Guests" && $0.new == "192" })
        XCTAssertTrue(offer.effects().contains { $0.id == "Serves" })
        XCTAssertEqual(studio.plan, original)
        try store.apply(offer, to: studio)
        XCTAssertEqual(studio.plan, prepared)
        XCTAssertNil(store.proposal)
        XCTAssertEqual(session.current, checkpoint)
        XCTAssertThrowsError(try store.apply(offer, to: studio))
        studio.undoLastEdit()
        XCTAssertEqual(studio.plan, original)
        XCTAssertEqual(session.current, checkpoint)
        XCTAssertEqual(store.book, incoming)
        store.binding(\.supply.reserve).wrappedValue = 45
        XCTAssertThrowsError(try store.apply(offer, to: studio))
        XCTAssertEqual(studio.plan, original)
    }

    func testEmptyPreflightRejectsUnusableSourcesUntilExplicitlySelected() throws {
        let blank = OperationsBook()
        let plan = RoomtonePlan()
        var request = OpeningPack(book: blank, original: plan)
        XCTAssertEqual(try request.applySelection(), plan)
        XCTAssertTrue(request.findings(for: plan).allSatisfy { !$0.ready })
        let sources: [WritableKeyPath<OpeningPack, Bool>] = [\.useList, \.useShow, \.useTeam, \.useShelf]
        for selection in sources {
            request = OpeningPack(book: blank, original: plan)
            request[keyPath: selection] = true
            XCTAssertThrowsError(try request.applySelection())
        }
    }
}
