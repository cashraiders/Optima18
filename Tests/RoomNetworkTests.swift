import Foundation
import XCTest
@testable import nightclubmanager

@MainActor
final class RoomNetworkTests: XCTestCase {
    private struct ScriptedTransport: RoomCatalogTransport {
        let catalog: RoomShiftCatalog
        func loadCatalog(from origin: URL, matching etag: String?) async throws -> RoomCatalogUpdate {
            .fresh(catalog, etag: nil)
        }
    }

    private actor DelayedTransport: RoomCatalogTransport {
        private var reply: CheckedContinuation<RoomShiftCatalog, Never>?

        func loadCatalog(from origin: URL, matching etag: String?) async throws -> RoomCatalogUpdate {
            let catalog = await withCheckedContinuation { reply = $0 }
            return .fresh(catalog, etag: nil)
        }

        func awaitingReply() -> Bool { reply != nil }

        func resolve(_ catalog: RoomShiftCatalog) {
            reply?.resume(returning: catalog)
            reply = nil
        }
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "Roomtone.CatalogTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    private var validCatalog: RoomShiftCatalog {
        RoomShiftCatalog(version: 2, deck: .houseEdition, templates: RoomShiftTemplate.houseBills)
    }

    func testAddressAllowsOnlyAnHTTPSOrigin() throws {
        XCTAssertEqual(try RoomCueWire.canonicalOrigin(" https://roomtone.test/ ").absoluteString, "https://roomtone.test")
        XCTAssertEqual(try RoomCueWire.canonicalOrigin("https://roomtone.test:8443").port, 8443)
        for invalid in ["", "http://roomtone.test", "https://roomtone.test/catalog", "https://u:p@roomtone.test",
                        "https://roomtone.test?token=1", "https://roomtone.test#cabinet", "https://roomtone.test:0"] {
            XCTAssertThrowsError(try RoomCueWire.canonicalOrigin(invalid))
        }
    }

    func testAllBundledBillsCanBeRehearsedOnTheChosenDate() throws {
        let catalog = validCatalog
        XCTAssertEqual(catalog.templates.count, 6)
        XCTAssertEqual(catalog.deck.cards.count, 24)
        XCTAssertEqual(try RoomShiftCatalog.decodeCatalog(JSONEncoder().encode(catalog)), catalog)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        for preset in catalog.templates {
            let plan = preset.rehearsal(on: date)
            XCTAssertTrue(plan.isValidForDesk)
            XCTAssertEqual(date, plan.eventDate)
            XCTAssertEqual(plan.title, preset.title)
            XCTAssertEqual(plan.zones, Set(preset.zones))
            XCTAssertEqual(RoomtoneProjection.calculate(plan).hours.count, preset.durationHours)
        }
    }

    func testMalformedVersionsAndInvalidRostersNeverBecomeInteractive() throws {
        let data = try JSONEncoder().encode(validCatalog)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let originals = try XCTUnwrap(object["templates"] as? [[String: Any]])
        let item = try XCTUnwrap(originals.first)
        for invalid in [["expectedGuests": 1201], ["floorCrew": 0], ["barCrew": 13], ["stock": 3001],
                        ["durationHours": 2], ["openingHour": 24], ["id": "Title with spaces"],
                        ["zones": ["lounge", "lounge"]], ["music": "unsupported"]] as [[String: Any]] {
            object["templates"] = [item.merging(invalid) { _, next in next }]
            XCTAssertThrowsError(try RoomShiftCatalog.decodeCatalog(JSONSerialization.data(withJSONObject: object)))
        }
        object["templates"] = [item, item]
        XCTAssertThrowsError(try RoomShiftCatalog.decodeCatalog(JSONSerialization.data(withJSONObject: object)))
        object["templates"] = originals
        object["version"] = 3
        XCTAssertThrowsError(try RoomShiftCatalog.decodeCatalog(JSONSerialization.data(withJSONObject: object)))
    }

    func testMarksAndLastKnownGoodEditionSurviveRelaunchAndBadImports() async throws {
        let defaults = try isolatedDefaults()
        let valid = validCatalog
        let store = RoomCueLibraryStore(defaults: defaults, transport: ScriptedTransport(catalog: valid))
        let card = try XCTUnwrap(valid.deck.cards.first)
        let cue = try XCTUnwrap(card.cues.first)
        store.togglePin(card)
        store.toggleCue(cue, in: card)
        try await store.importDeck(from: "https://roomtone.test")
        let invalid = RoomShiftCatalog(version: 2, deck: valid.deck, templates: [])
        let reloaded = RoomCueLibraryStore(defaults: defaults, transport: ScriptedTransport(catalog: invalid))
        XCTAssertTrue(reloaded.isPinned(card))
        XCTAssertEqual(reloaded.checkedCount(in: card), 1)
        XCTAssertEqual(reloaded.lastRefresh, store.lastRefresh)
        do {
            try await reloaded.importDeck(from: "https://other.test")
            XCTFail("An empty catalog must be rejected")
        } catch RoomCueIssue.format {}
        XCTAssertFalse(reloaded.refreshing)
        XCTAssertEqual(reloaded.origin, store.origin)
        XCTAssertEqual(reloaded.templates, valid.templates)
        reloaded.resetLocalData()
        let afterReset = RoomCueLibraryStore(defaults: defaults)
        XCTAssertNil(afterReset.origin)
        XCTAssertNil(afterReset.lastRefresh)
        XCTAssertFalse(afterReset.isPinned(card))
        XCTAssertEqual(afterReset.checkedCount(in: card), 0)
    }

    func testOriginalCueOnlySnapshotReceivesTemplatesAndRefreshes() async throws {
        let defaults = try isolatedDefaults()
        struct OriginalSnapshot: Encodable {
            let origin: URL
            let deck: RoomCueDeck
        }
        let old = OriginalSnapshot(origin: try RoomCueWire.canonicalOrigin("https://old.test"), deck: .houseEdition)
        defaults.set(try JSONEncoder().encode(old), forKey: "roomtone.cue.library.snapshot.v1")
        let store = RoomCueLibraryStore(defaults: defaults, transport: ScriptedTransport(catalog: validCatalog))
        XCTAssertEqual(store.origin, old.origin)
        XCTAssertEqual(store.templates.count, 6)
        XCTAssertNil(store.lastRefresh)
        await store.synchronizeIfConnected()
        XCTAssertNotNil(store.lastRefresh)
        store.restoreHouseEdition()
        XCTAssertNil(store.origin)
    }

    func testCatalogKeepsItsOwnSizeTypeAndRedirectRules() async throws {
        let host = try RoomCueWire.canonicalOrigin("https://shift.test/")
        let oldData = try JSONEncoder().encode(RoomCueDeck.houseEdition)
        let client = RoomCueWire(http: .init { url, _, max, accept in
            XCTAssertEqual(max, 256 * 1024)
            XCTAssertEqual(accept, "application/json")
            XCTAssertEqual(url.path, "/api/v1/cue-deck.json")
            return .init(statusCode: 200, headers: ["content-type": "application/json; charset=utf-8"], body: oldData)
        }, api: .init { request in
            XCTAssertEqual(request.url?.path, "/api/v2/catalog.json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            return .init(status: 404, mime: nil, data: Data())
        })
        guard case let .fresh(catalog, _) = try await client.loadCatalog(from: host, matching: nil) else {
            return XCTFail("Missing v1 fallback")
        }
        XCTAssertEqual(catalog.deck, .houseEdition)
        for status in [200, 302] {
            let other = RoomCueWire(api: .init { request in
                XCTAssertEqual(request.url?.host, "shift.test")
                return .init(status: status, mime: status == 200 ? "text/html" : "application/json", data: oldData)
            })
            do {
                _ = try await other.loadCatalog(from: host, matching: nil)
                XCTFail("Untrusted response accepted")
            } catch RoomCueIssue.response {}
        }
    }

    func testResetInvalidatesAnInflightDownload() async throws {
        let defaults = try isolatedDefaults()
        let transport = DelayedTransport()
        let store = RoomCueLibraryStore(defaults: defaults, transport: transport)
        let pending = Task { try await store.importDeck(from: "https://roomtone.test") }
        for _ in 0..<500 {
            if await transport.awaitingReply() { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        guard await transport.awaitingReply() else {
            pending.cancel()
            return XCTFail("The test transport did not receive a request")
        }
        store.resetLocalData()
        await transport.resolve(validCatalog)
        do {
            try await pending.value
            XCTFail("The response belongs to a disconnected host")
        } catch is CancellationError {}
        XCTAssertNil(store.origin)
        XCTAssertNil(defaults.data(forKey: "roomtone.cue.library.snapshot.v1"))
    }
}
