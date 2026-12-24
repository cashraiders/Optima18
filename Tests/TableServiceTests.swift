import XCTest
@testable import nightclubmanager

@MainActor
final class TableServiceTests: XCTestCase {
    let plan = RoomtonePlan()

    private func reserve(_ label: String, at table: TableStation, in book: inout TableBook,
                         start: Int = 0, span: Int = 4, size: Int = 4) throws -> UUID {
        let request = TableRequest(label: label, size: size, start: start, span: span)
        try book.saveRequest(request, at: TableChoice(station: table, start: start), plan: plan)
        return try XCTUnwrap(book.parties.last?.id)
    }

    private func seated() throws -> (TableBook, UUID) {
        var book = TableBook()
        let table = TableStation(name: "West")
        try book.save(table)
        let id = try reserve("Blue", at: table, in: &book)
        try book.change(id) { try $0.setDeposit(25) }
        try book.seat(id, plan: plan)
        return (book, id)
    }

    func testPresetsUseOnlyOpenRoomsAndDoNotReplaceExistingTables() throws {
        for layout in TableLayout.allCases {
            var book = TableBook()
            try book.install(layout, plan: plan)
            let saved = book
            XCTAssertFalse(book.stations.isEmpty)
            XCTAssertTrue(book.stations.allSatisfy { $0.serving(plan) })
            XCTAssertTrue(TableReport(book: book, plan: plan).excessSeats().isEmpty)
            XCTAssertThrowsError(try book.install(.mixed, plan: plan))
            XCTAssertThrowsError(try book.save(TableStation(name: book.stations[0].name.uppercased())))
            XCTAssertThrowsError(try book.save(TableStation(name: "New\nline")))
            XCTAssertThrowsError(try book.save(TableStation(name: "Negative", seats: -1)))
            XCTAssertEqual(book, saved)
        }
    }

    func testBookingGapResetsAndCloseBoundaryAreSymmetric() throws {
        var book = TableBook()
        let table = TableStation(name: "A", reset: 2)
        try book.save(table)
        _ = try reserve("Middle", at: table, in: &book, start: 8)
        let before = book
        XCTAssertThrowsError(try reserve("Before", at: table, in: &book, start: 3))
        XCTAssertThrowsError(try reserve("After", at: table, in: &book, start: 13))
        XCTAssertEqual(book, before)
        let row = book.timeline(table, plan: plan)
        XCTAssertEqual(row.gaps(), [0..<6, 14..<24])
        XCTAssertEqual(row.occupancy(at: 13), .reset)
        XCTAssertEqual(row.vacantSpan(at: 14), 10)
        _ = try reserve("Before", at: table, in: &book, start: 2)
        _ = try reserve("After", at: table, in: &book, start: 14, span: 10)
        // The two empty quarters before the first turn cannot also fit a reset.
        XCTAssertTrue(book.timeline(table, plan: plan).gaps().isEmpty)
        XCTAssertThrowsError(try reserve("Too late", at: table, in: &book, start: 22))
        var shorter = plan
        shorter.durationHours = 4
        XCTAssertThrowsError(try book.validate(for: shorter))
        XCTAssertNoThrow(try book.validate(for: plan))
    }

    func testScheduleSearchPreservesAccessAndChoosesEarliestValidStart() throws {
        var book = TableBook()
        let standard = TableStation(name: "Main", seats: 6)
        let access = TableStation(name: "Lift", seats: 4, stepFree: true)
        let closed = TableStation(name: "Outside", room: .terrace, stepFree: true)
        for table in [access, standard, closed] { try book.save(table) }
        var request = TableRequest(label: "Guest", start: 2, flexibility: 3)
        XCTAssertEqual(book.choices(for: request, plan: plan).map(\.id), [standard.id, access.id])
        _ = try reserve("First", at: access, in: &book)
        request.stepFree = true
        let matches = book.choices(for: request, plan: plan)
        XCTAssertEqual(matches, [TableChoice(station: access, start: 5)])
        request.flexibility = 2
        XCTAssertTrue(book.choices(for: request, plan: plan).isEmpty)
        request.room = .terrace
        XCTAssertThrowsError(try book.saveRequest(request, at: TableChoice(station: closed, start: 2), plan: plan))
        XCTAssertThrowsError(try book.saveRequest(request, at: TableChoice(station: standard, start: 2), plan: plan))
    }

    func testWaitlistPreviewIsAtomicAndCannotOverwriteNewerChanges() throws {
        var book = TableBook()
        let table = TableStation(name: "Host", seats: 6, reset: 0)
        try book.save(table)
        for (index, size) in [2, 6, 4].enumerated() {
            let item = TableRequest(label: "Q \(index)", size: size, span: 4, flexibility: 4)
            try book.saveRequest(item, at: nil, plan: plan)
        }
        let preview = try TableQueueOrder.guests.proposal(in: book, plan: plan)
        XCTAssertEqual(preview.assigned.map(\.pick.start), [0, 4])
        XCTAssertEqual(preview.remaining.map(\.request.size), [2])
        XCTAssertEqual(book.count(.waiting), 3)
        var stale = book
        try stale.drop(book.parties[0].id)
        XCTAssertThrowsError(try preview.apply(to: &stale))
        XCTAssertEqual(stale.count(.waiting), 2)
        try preview.apply(to: &book)
        XCTAssertEqual(book.count(.reserved), 2)
        XCTAssertEqual(book.search("HOST Q", status: .reserved).map(\.request.size), [6, 4])
        XCTAssertEqual(book.search("", status: .reserved).map(\.request.flexibility), [0, 0])
    }

    func testVisitsLockTableAndPreserveAgreedTermsOnMove() throws {
        var (book, id) = try seated()
        var source = book.stations[0]
        let target = TableStation(name: "East", minimum: 300)
        try book.save(target)
        source.minimum = 400
        try book.save(source)
        XCTAssertEqual(book.party(id)?.minimum, 100)
        XCTAssertThrowsError(try book.removeStation(source.id))
        source.paused = true
        XCTAssertThrowsError(try book.save(source))
        let second = try reserve("Later", at: book.stations[0], in: &book, start: 7)
        XCTAssertThrowsError(try book.seat(second, plan: plan))
        XCTAssertThrowsError(try book.extend(id, by: 3, plan: plan))
        try book.extend(id, by: 2, plan: plan)
        try book.move(id, to: target.id, plan: plan)
        XCTAssertEqual(book.party(id)?.request.span, 6)
        XCTAssertEqual(book.party(id)?.deposit, 25)
        XCTAssertEqual(book.party(id)?.balance, 75)
        try book.seat(second, plan: plan)
        XCTAssertEqual(book.count(.seated), 2)
    }

    func testCancellationsFreeScheduleAndDistinguishKeptFromReturnedDeposits() throws {
        var book = TableBook()
        let table = TableStation(name: "A")
        try book.save(table)
        for keep in [false, true] {
            let id = try reserve(keep ? "Missed" : "Cancelled", at: table, in: &book)
            XCTAssertThrowsError(try book.change(id) { try $0.setDeposit(101) })
            try book.change(id) { try $0.setDeposit(40) }
            XCTAssertThrowsError(try book.change(id) { try $0.returnToQueue() })
            try book.change(id) { try $0.cancel(missed: keep, keepDeposit: keep) }
            XCTAssertTrue(book.visits(at: table.id).isEmpty)
        }
        let report = TableReport(book: book, plan: plan)
        XCTAssertEqual(report.depositTotals().kept, 40)
        XCTAssertEqual(report.depositTotals().refunded, 40)
        XCTAssertEqual(report.received, 40)
        XCTAssertEqual(report.expected, 40)
    }

    func testOrdersMustBeDeliveredBeforePaymentAndCanMoveBetweenOpenChecks() throws {
        var (book, id) = try seated()
        let next = TableStation(name: "North")
        try book.save(next)
        let second = try reserve("Late", at: next, in: &book)
        try book.seat(second, plan: plan)
        let order = TableOrder(name: "Plates", course: .plates, quantity: 3, price: 50)
        let water = TableOrder(name: "Still", course: .water, quantity: 1, price: 5)
        try book.change(id) { try $0.queue(order); try $0.queue(water) }
        XCTAssertEqual(book.party(id)?.balance, 130)
        XCTAssertThrowsError(try book.change(id) { try $0.advance(order.id, to: .delivered) })
        XCTAssertThrowsError(try book.change(id) { try $0.charge(.cash, amount: 1) })
        try book.finishBatch(at: .queued, course: .plates)
        XCTAssertEqual(book.docket(stage: .ready, course: nil).count, 1)
        try book.moveOrder(order.id, from: id, to: second)
        try book.change(id) { try $0.advance(water.id, to: .void) }
        XCTAssertEqual(book.party(id)?.balance, 75)
        XCTAssertEqual(book.party(second)?.balance, 150)
        try book.finishBatch(at: .ready, course: nil)
        let sales = TableReport(book: book, plan: plan).courseSales()
        XCTAssertEqual(sales.first?.revenue, 150)
        XCTAssertEqual(sales.last?.voided, 1)
        try book.change(second) { try $0.charge(.house, amount: 25) }
        XCTAssertThrowsError(try book.moveOrder(order.id, from: second, to: id))
        XCTAssertThrowsError(try book.change(second) { try $0.queue(order.repeated()) })
    }

    func testPaymentSplitsReversalMinimumAndCheckClosureRoundTrip() throws {
        var (book, id) = try seated()
        XCTAssertEqual(book.party(id)?.shares(for: 4), [19, 19, 19, 18])
        XCTAssertThrowsError(try book.change(id) { try $0.charge(.cash, amount: 76) })
        try book.change(id) { try $0.charge(.cash, amount: 20) }
        XCTAssertThrowsError(try book.change(id) { try $0.close() })
        let first = try XCTUnwrap(book.party(id)?.payments.first)
        try book.change(id) { try $0.reverse(first.id) }
        try book.change(id) { try $0.charge(.card, amount: 75); try $0.close() }
        XCTAssertThrowsError(try book.change(id) { try $0.cancel(missed: true, keepDeposit: false) })
        XCTAssertThrowsError(try book.change(id) { try $0.queue(TableOrder(name: "New", course: .other, quantity: 1, price: 3)) })
        let report = TableReport(book: book, plan: plan)
        XCTAssertEqual(report.averageSpend(), "$25")
        XCTAssertEqual(report.paymentTotal(.cash), 0)
        XCTAssertEqual(report.paymentTotal(.card), 75)
        XCTAssertEqual(report.received, 100)
        XCTAssertEqual(report.expected, 100)
        let restored = try JSONDecoder().decode(TableBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(restored, book)
        try restored.validate(for: plan)
    }

    func testLastPaymentSlotMustClearBalance() throws {
        var (book, id) = try seated()
        for _ in 1...15 { try book.change(id) { try $0.charge(.card, amount: 1) } }
        let saved = book
        XCTAssertThrowsError(try book.change(id) { try $0.charge(.house, amount: 1) })
        XCTAssertEqual(book, saved)
        try book.change(id) { try $0.charge(.cash, amount: 60); try $0.close() }
        XCTAssertEqual(book.party(id)?.balance, 0)
    }

    func testMalformedImportsRejectUnsafeAmountsAndMissingLinksBeforeArithmetic() throws {
        let (book, _) = try seated()
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(book))
        var json = try XCTUnwrap(object as? [String: Any])
        let parties = try XCTUnwrap(json["parties"] as? [[String: Any]])
        for (field, value) in [("minimum", Int.max as Any), ("deposit", Int.min as Any),
                               ("stationID", UUID().uuidString as Any),
                               ("payments", [["id": UUID().uuidString, "method": "Card", "amount": Int.max]] as Any)] {
            var damaged = parties
            damaged[0][field] = value
            json["parties"] = damaged
            let raw = try JSONSerialization.data(withJSONObject: json)
            let decoded = try JSONDecoder().decode(TableBook.self, from: raw)
            XCTAssertThrowsError(try decoded.validate())
        }
        var bad = TableRequest(label: "Unsafe")
        bad.span = Int.max
        XCTAssertTrue(book.choices(for: bad, plan: plan).isEmpty)
        XCTAssertThrowsError(try bad.validate())
    }

    func testAvailableTurnsFitBetweenExistingVisitsAndDoNotMutateBook() throws {
        var book = TableBook()
        let table = TableStation(name: "Floor", reset: 1)
        try book.save(table)
        _ = try reserve("Middle", at: table, in: &book, start: 10)
        let saved = book
        let scan = TableOpportunities(book: book, plan: plan, profile: .init())
        XCTAssertEqual(scan.gaps.map(\.turns), [2, 2])
        XCTAssertEqual(scan.gaps.flatMap { $0.packedStarts() }, [0, 5, 15, 20])
        XCTAssertEqual(scan.gaps.map { $0.unusedMinutes() }, [0, 0])
        XCTAssertEqual(scan.simultaneous(at: 9), 0)
        XCTAssertEqual(scan.widestChoice()?.slot, 0)
        XCTAssertEqual(book, saved)
        for gap in scan.gaps {
            for start in gap.packedStarts() {
                let request = try gap.request(at: start, in: book, plan: plan)
                try book.saveRequest(request, at: TableChoice(station: table, start: start), plan: plan)
            }
        }
        XCTAssertTrue(book.timeline(table, plan: plan).gaps().isEmpty)
        XCTAssertEqual(TableReport(book: book, plan: plan).utilization(), 83)
    }

    func testTimelineTotalsAndSharedBriefOmitNotes() throws {
        var book = TableBook()
        let station = TableStation(name: "A")
        try book.save(station)
        let request = TableRequest(label: "Sea", size: 2, start: 7, span: 4, note: "Private note")
        try book.saveRequest(request, at: TableChoice(station: station, start: 7), plan: plan)
        let report = TableReport(book: book, plan: plan)
        XCTAssertEqual(report.load(at: 7).starts, 1)
        XCTAssertEqual(report.load(at: 8).guests, 2)
        XCTAssertEqual(report.load(at: 11).resets, 1)
        XCTAssertEqual(report.load(at: 12).tables, 0)
        XCTAssertTrue(report.seatingBrief().contains("23:45 – 00:45 +1d"))
        XCTAssertFalse(report.seatingBrief().contains("Private note"))
        XCTAssertFalse(report.closeoutBrief().contains("Sea"))
    }

    func testRunnerPlanIncludesEachTableOnceAndConservesWorkWithOverrides() throws {
        var book = TableBook()
        try book.install(.mixed, plan: plan)
        for station in book.stations {
            _ = try reserve(station.name, at: station, in: &book, size: 2)
        }
        let planner = TableRunnerPlanner(book: book, plan: plan)
        let assigned = book.stations[0].id
        let ids = Set(book.stations.map(\.id))
        for strategy in TableRouting.allCases {
            let team = planner.assign(strategy, count: 99, overrides: [assigned: 2])
            XCTAssertEqual(team.count, plan.floorCrew)
            XCTAssertTrue(team[2].tables.contains { $0.id == assigned })
            XCTAssertEqual(Set(team.flatMap(\.tables).map(\.id)), ids)
            XCTAssertEqual(team.flatMap(\.tables).count, ids.count)
            // Four quarters of visits, one greeting and a reset per table.
            XCTAssertEqual(team.reduce(0) { $0 + $1.total }, ids.count * 6)
            XCTAssertNil(planner.recommendedCount(strategy, limit: 1))
            XCTAssertEqual(planner.recommendedCount(strategy, limit: 99), 1)
        }
    }

    func testRunnerRoomGroupsRemainIntactAndIncludeServiceQueue() throws {
        var (book, id) = try seated()
        try book.save(TableStation(name: "West two"))
        try book.save(TableStation(name: "Room", room: .lounge))
        try book.save(TableStation(name: "Closed", room: .terrace))
        try book.change(id) { try $0.queue(TableOrder(name: "Soda", course: .soft, quantity: 3, price: 4)) }
        let planner = TableRunnerPlanner(book: book, plan: plan)
        let team = planner.assign(.room, count: 2)
        XCTAssertEqual(team.flatMap(\.tables).count, 3)
        XCTAssertTrue(team.allSatisfy { Set($0.tables.map(\.table.room)).count == 1 })
        XCTAssertTrue(planner.routeBrief(team, limit: 3).contains("3 × Soda"))
        XCTAssertEqual(team.flatMap { $0.overloads(limit: 1) }, [0])
    }
}
