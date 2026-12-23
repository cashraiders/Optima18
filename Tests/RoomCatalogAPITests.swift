import Foundation
import XCTest
@testable import nightclubmanager

@MainActor
final class RoomCatalogAPITests: XCTestCase {
    private let address = "https://roomtone.test"

    private actor Counter {
        private var value = 0
        func next() -> Int { value += 1; return value }
        func count() -> Int { value }
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "Roomtone.APITests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    func testSharedHouseBillsAndLimits() throws {
        let bills = RoomShiftTemplate.houseBills
        XCTAssertEqual(bills.count, 6)
        for bill in bills {
            let result = try bill.reviewRoster(guests: bill.expectedGuests, hours: bill.durationHours)
            XCTAssertEqual(result.template, bill)
            XCTAssertThrowsError(try bill.reviewRoster(guests: 39, hours: 3))
            XCTAssertThrowsError(try bill.reviewRoster(guests: 1200, hours: 11))
        }
        let disco = try XCTUnwrap(bills.first { $0.id == "disco" })
        let busy = try disco.reviewRoster(guests: 1200, hours: 3)
        XCTAssertEqual(busy.peakArrivals, 278)
        XCTAssertEqual(busy.waitingAtClose, 614)
        XCTAssertTrue(busy.understaffedDoor)
        XCTAssertEqual(busy.template.stock, 740)
    }

    func testConditionalRevalidationSurvivesRelaunchAndIsScopedToTheHost() async throws {
        let defaults = try isolatedDefaults()
        let catalog = RoomShiftCatalog(version: 2, deck: .houseEdition, templates: RoomShiftTemplate.houseBills)
        let data = try JSONEncoder().encode(catalog)
        let tag = RoomCatalogHTTP.tag(for: data)
        let calls = Counter()
        let wire = RoomCueWire(api: .init { request in
            let count = await calls.next()
            let supplied = request.value(forHTTPHeaderField: "If-None-Match")
            if count == 2 {
                XCTAssertEqual(supplied, tag)
                return .init(status: 304, mime: nil, data: Data(), etag: tag)
            }
            XCTAssertNil(supplied)
            if count > 2 {
                return .init(status: 200, mime: "application/json", data: data + Data(" ".utf8), etag: tag)
            }
            return .init(status: 200, mime: "application/json", data: data, etag: tag)
        })
        let first = RoomCueLibraryStore(defaults: defaults, transport: wire)
        try await first.importDeck(from: address)
        let card = try XCTUnwrap(first.deck.cards.first)
        first.togglePin(card)
        let second = RoomCueLibraryStore(defaults: defaults, transport: wire)
        await second.synchronizeIfConnected(reconnected: true)
        XCTAssertFalse(second.refreshFailed)
        do {
            try await second.importDeck(from: "https://other.test")
            XCTFail("Unverified catalog")
        } catch RoomCueIssue.format {}
        XCTAssertTrue(second.isPinned(card))
        XCTAssertEqual(second.origin, first.origin)
        let count = await calls.count()
        XCTAssertEqual(count, 3)
    }

    func testOversizedResponseAndUnexpected304AreRejected() async throws {
        let host = try RoomCueWire.canonicalOrigin(address)
        let oversized = RoomCueWire(api: .init { _ in
            .init(status: 200, mime: "application/json", data: Data(count: 256 * 1024 + 1))
        })
        do {
            _ = try await oversized.loadCatalog(from: host, matching: nil)
            XCTFail("Unbounded payload")
        } catch RoomCueIssue.size {}
        let empty = RoomCueWire(api: .init { _ in .init(status: 304, mime: nil, data: Data()) })
        do {
            _ = try await empty.loadCatalog(from: host, matching: nil)
            XCTFail("Unconditional 304")
        } catch RoomCueIssue.response {}
    }

    func testTransientGETRetriesOnceAndPOSTNeverRetries() async throws {
        let host = try RoomCueWire.canonicalOrigin(address)
        let calls = Counter()
        let wire = RoomCueWire(api: .init { _ in
            _ = await calls.next()
            return .init(status: 503, mime: nil, data: Data())
        })
        do {
            _ = try await wire.checkHealth(at: host)
            XCTFail("Unexpected success")
        } catch RoomCueIssue.response {}
        let count = await calls.count()
        XCTAssertEqual(count, 2)

        let original = try XCTUnwrap(RoomShiftTemplate.houseBills.first)
        let body = try JSONEncoder().encode(original)
        let inspector = RoomCueWire(api: .init { request in
            _ = await calls.next()
            XCTAssertNil(request.url?.query)
            if request.httpMethod == "GET" {
                XCTAssertNil(request.httpBody)
                return .init(status: 200, mime: "application/json", data: body)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v2/roster-check")
            let payload = try XCTUnwrap(request.httpBody)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            XCTAssertEqual(Set(fields.keys), ["version", "template", "guests", "hours"])
            XCTAssertEqual(fields["template"] as? String, original.id)
            return .init(status: 503, mime: nil, data: Data())
        })
        do {
            _ = try await inspector.checkRoster(original, guests: 345, hours: 5, at: host)
            XCTFail("Unexpected success")
        } catch RoomCueIssue.response {}
        let total = await calls.count()
        XCTAssertEqual(total, 4)
    }

    func testTimeoutRetriesAndCancellationStopsTheRequest() async throws {
        let host = try RoomCueWire.canonicalOrigin(address)
        let calls = Counter()
        let wire = RoomCueWire(api: .init { request in
            XCTAssertEqual(request.timeoutInterval, 8)
            _ = await calls.next()
            throw URLError(.timedOut)
        })
        do {
            _ = try await wire.checkHealth(at: host)
            XCTFail("Timeout was swallowed")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
        let attempts = await calls.count()
        XCTAssertEqual(attempts, 2)

        let pending = RoomCueWire(api: .init { _ in
            _ = await calls.next()
            try await Task.sleep(for: .seconds(20))
            throw URLError(.timedOut)
        })
        let task = Task { try await pending.checkHealth(at: host) }
        while await calls.count() < 3 { await Task.yield() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation was swallowed")
        } catch is CancellationError {}
        let afterCancel = await calls.count()
        XCTAssertEqual(afterCancel, 3)
    }

    func testCachedEditionRecoversAfterAnOutage() async throws {
        let defaults = try isolatedDefaults()
        let catalog = RoomShiftCatalog(version: 2, deck: .houseEdition, templates: RoomShiftTemplate.houseBills)
        let data = try JSONEncoder().encode(catalog)
        let calls = Counter()
        let wire = RoomCueWire(api: .init { _ in
            if await calls.next() == 2 { throw URLError(.notConnectedToInternet) }
            return .init(status: 200, mime: "application/json", data: data)
        })
        let store = RoomCueLibraryStore(defaults: defaults, transport: wire)
        try await store.importDeck(from: address)
        let before = store.lastRefresh
        await store.synchronizeIfConnected(reconnected: true)
        XCTAssertTrue(store.refreshFailed)
        XCTAssertEqual(store.lastRefresh, before)
        XCTAssertEqual(store.templates, catalog.templates)
        await store.synchronizeIfConnected(reconnected: true)
        XCTAssertFalse(store.refreshFailed)

        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if let port = environment["ROOMTONE_API_TEST_PORT"], let phase = environment["ROOMTONE_API_TEST_PHASE"] {
            try await checkLocalServer(port: port, phase: phase)
        }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private func checkLocalServer(port: String, phase: String) async throws {
        let host = try RoomCueWire.canonicalOrigin("http://127.0.0.1:" + port)
        let suite = "Roomtone.LocalServer." + port
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        if phase == "connect" { defaults.removePersistentDomain(forName: suite) }
        let library = RoomCueLibraryStore(defaults: defaults)
        let wire = RoomCueWire()
        switch phase {
        case "connect":
            let health = try await wire.checkHealth(at: host)
            XCTAssertEqual(health.mode, "function")
            XCTAssertEqual(health.templates, 6)
            try await library.importDeck(from: host.absoluteString)
            XCTAssertEqual(library.templates, RoomShiftTemplate.houseBills)
            let card = try XCTUnwrap(library.deck.cards.first)
            library.togglePin(card)
            for original in library.templates {
                let checked = try await wire.checkRoster(original, guests: original.expectedGuests,
                                                         hours: original.durationHours, at: host)
                XCTAssertEqual(checked.template, original)
            }
            let disco = try XCTUnwrap(library.templates.first { $0.id == "disco" })
            let busy = try await wire.checkRoster(disco, guests: 1200, hours: 3, at: host)
            XCTAssertEqual(busy.waitingAtClose, 614)
            guard case let .fresh(_, tag) = try await wire.loadCatalog(from: host, matching: nil),
                  let tag else { return XCTFail("Missing validator") }
            guard case .unchanged = try await wire.loadCatalog(from: host, matching: tag) else {
                return XCTFail("Expected 304")
            }
        case "offline", "reconnect":
            XCTAssertEqual(library.origin, host)
            let before = try XCTUnwrap(library.lastRefresh)
            let card = try XCTUnwrap(library.deck.cards.first)
            XCTAssertTrue(library.isPinned(card))
            await library.synchronizeIfConnected(reconnected: true)
            XCTAssertEqual(library.refreshFailed, phase == "offline")
            XCTAssertEqual(library.templates, RoomShiftTemplate.houseBills)
            XCTAssertTrue(library.isPinned(card))
            if phase == "offline" {
                XCTAssertEqual(library.lastRefresh, before)
            } else {
                let after = try XCTUnwrap(library.lastRefresh)
                XCTAssertGreaterThan(after, before)
                defaults.removePersistentDomain(forName: suite)
            }
        default: XCTFail("Unknown local API test phase")
        }
    }
    #endif
}
