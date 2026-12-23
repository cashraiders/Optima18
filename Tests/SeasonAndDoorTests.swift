import XCTest
@testable import nightclubmanager

@MainActor
final class SeasonCalendarTests: XCTestCase {
    private func day(_ year: Int, _ month: Int, _ day: Int) throws -> ClubDay {
        let data = Data(#"{"year":\#(year),"month":\#(month),"day":\#(day)}"#.utf8)
        return try JSONDecoder().decode(ClubDay.self, from: data)
    }

    private func night(_ date: ClubDay, at hour: Int = 22) throws -> ClubBooking {
        var plan = RoomtonePlan()
        plan.eventDate = try XCTUnwrap(date.date())
        plan.openingHour = hour
        return ClubBooking(plan: plan)
    }

    func testCalendarRoundTripLeapYearAndInvalidCivilDates() throws {
        let leap = try day(2024, 2, 29)
        let grid = leap.grid()
        XCTAssertEqual(grid.count, 3 + 29) // Thursday starts in column four.
        XCTAssertTrue(grid.prefix(3).allSatisfy { $0 == nil })
        XCTAssertEqual(grid.compactMap { $0 }.map(\.day), Array(1...29))
        XCTAssertEqual(leap.adding(.day, 1), try day(2024, 3, 1))
        XCTAssertFalse(leap.matchesMonth(try day(2025, 2, 1)))
        XCTAssertNil(try day(1900, 1, 1).adding(.day, -1))
        XCTAssertNil(try day(2200, 12, 31).adding(.day, 1))
        for bad in [try day(2023, 2, 29), try day(1899, 12, 31), try day(2024, 13, 1), try day(2201, 1, 1)] {
            XCTAssertNil(bad.date())
            XCTAssertThrowsError(try SeasonBook(dark: [bad]).validate()) {
                XCTAssertEqual($0 as? SeasonIssue, .date)
            }
        }
        let monday = try day(2026, 6, 1)
        XCTAssertEqual(monday.grid().compactMap { $0 }.count, monday.grid().count)
    }

    func testSpringAndFallDSTUseCivilSlotsAcrossMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let cases = [(try day(2026, 3, 8), 23), (try day(2026, 11, 1), 25)]
        for (start, elapsed) in cases {
            let next = try XCTUnwrap(start.adding(.day, 1))
            let a = try XCTUnwrap(start.date(in: zone))
            let b = try XCTUnwrap(next.date(in: zone))
            XCTAssertEqual(b.timeIntervalSince(a), Double(elapsed * 3_600))
            XCTAssertEqual(ClubDay(a, zone: zone), start)
            XCTAssertEqual(try next.slot(hour: 1) - start.slot(hour: 1), 24)
            let booking = try night(start, at: 1)
            XCTAssertEqual(try booking.window().count, 8)
            let recurring = try booking.repeats(count: 2, every: 1)
            let interval = try recurring[1].window().lowerBound - recurring[0].window().lowerBound
            XCTAssertEqual(interval, 7 * 24)
        }
    }

    func testAdjacentWindowsIncludeSetupAndCleanupAndClosures() throws {
        let first = try night(day(2026, 12, 31))
        let next = try day(2027, 1, 1)
        var second = try night(next, at: 6)
        XCTAssertEqual(try first.window().upperBound, try second.window().lowerBound)
        var book = SeasonBook()
        try book.insert([second, first])
        let prior = book
        second.setup += 1
        XCTAssertThrowsError(try book.update(second)) {
            XCTAssertEqual($0 as? SeasonIssue, .overlap(first.plan.title))
        }
        XCTAssertThrowsError(try book.toggleClosure(next)) { XCTAssertEqual($0 as? SeasonIssue, .closing) }
        XCTAssertEqual(book, prior)
        try book.remove(prior.bookings[0], wholeSeries: false)
        XCTAssertThrowsError(try book.toggleClosure(next)) // First night alone reaches into Jan 1.
        let following = try day(2027, 1, 2)
        try book.toggleClosure(following)
        var early = try night(day(2027, 1, 3), at: 0)
        XCTAssertThrowsError(try book.insert([early])) { XCTAssertEqual($0 as? SeasonIssue, .closing) }
        early.setup = 0
        try book.insert([early])
        try book.toggleClosure(following)
        XCTAssertTrue(book.dark.isEmpty)
    }

    func testSeriesIdentityAndLocksSurviveMovesAndRemoval() throws {
        let seed = try night(day(2027, 1, 2))
        let chain = try seed.repeats(count: 3, every: 2)
        XCTAssertEqual(Set(chain.map(\.id)).count, 3)
        XCTAssertEqual(Set(chain.compactMap(\.series)).count, 1)
        XCTAssertEqual(chain.map(\.day.day), [2, 16, 30])
        XCTAssertNil(try seed.repeats(count: 1, every: 1)[0].series)
        var book = SeasonBook()
        try book.insert(chain.reversed())
        XCTAssertEqual(book.related(to: chain[1], wholeSeries: true), chain)
        try book.toggleStatus(chain[1].id)
        let locked = try XCTUnwrap(book.bookings.first(where: \.confirmed))
        let before = book
        XCTAssertThrowsError(try book.update(chain[1])) { XCTAssertEqual($0 as? SeasonIssue, .locked) }
        XCTAssertThrowsError(try book.remove(chain[0], wholeSeries: true)) { XCTAssertEqual($0 as? SeasonIssue, .grouped) }
        XCTAssertThrowsError(try book.shiftSeries(chain[0], by: 1))
        XCTAssertThrowsError(try locked.moved(to: seed.day, copying: false))
        XCTAssertThrowsError(try locked.replacingSetup(with: seed.plan))
        XCTAssertEqual(book, before)
        let copy = try locked.moved(to: seed.day, copying: true)
        XCTAssertFalse(copy.confirmed)
        XCTAssertNil(copy.series)
        XCTAssertNotEqual(copy.id, locked.id)
        try book.toggleStatus(locked.id)
        try book.shiftSeries(chain[0], by: 3)
        XCTAssertEqual(book.bookings.map(\.id), chain.map(\.id))
        XCTAssertEqual(book.bookings.map(\.day.day), [5, 19, 2])
        for item in book.bookings {
            XCTAssertEqual(ClubDay(try item.scheduledPlan().eventDate), item.day)
        }
        try book.remove(chain[1], wholeSeries: false)
        XCTAssertEqual(book.bookings.count, 2)
        try book.remove(chain[0], wholeSeries: true)
        XCTAssertTrue(book.bookings.isEmpty)
        XCTAssertThrowsError(try book.remove(chain[0], wholeSeries: false)) { XCTAssertEqual($0 as? SeasonIssue, .missing) }
    }

    func testClosureBlocksWholeSeriesAtomicallyAndOpeningSkipsBusyNights() throws {
        let start = try day(2027, 6, 2)
        let seed = try night(start)
        let series = try seed.repeats(count: 3, every: 1)
        var book = SeasonBook()
        try book.insert(series)
        try book.toggleClosure(day(2027, 6, 4))
        try book.toggleClosure(day(2027, 6, 11))
        let prior = book
        XCTAssertThrowsError(try book.shiftSeries(series[0], by: 2))
        XCTAssertEqual(book, prior)
        XCTAssertEqual(book.nextOpening(for: seed, after: start, copying: true), try day(2027, 6, 5))
        let conflict = try night(day(2027, 6, 11))
        XCTAssertThrowsError(try book.insert([night(day(2027, 8, 1)), conflict]))
        XCTAssertEqual(book, prior)
        let final = try day(2200, 12, 31)
        XCTAssertNil(book.nextOpening(for: seed, after: final, copying: true))
    }

    func testAgendaCombinesTokensMonthsAndBookingStatus() throws {
        var one = try night(day(2027, 4, 30), at: 1)
        one.note = "Vinyl crew"
        one.confirmed = true
        var two = try night(day(2027, 4, 30), at: 18)
        two.note = "Vinyl"
        var three = try night(day(2027, 5, 4))
        three.note = "Vinyl crew"
        var book = SeasonBook()
        try book.insert([three, two, one])
        XCTAssertEqual(book.search(month: nil, query: "  ORBIT  vinyl ", confirmedOnly: false), [one, two, three])
        XCTAssertEqual(book.search(month: one.day, query: "crew", confirmedOnly: false), [one])
        XCTAssertEqual(book.search(month: nil, query: "crew", confirmedOnly: true), [one])
        XCTAssertTrue(book.search(month: nil, query: "vinyl unknown", confirmedOnly: false).isEmpty)
        var setup = one.plan
        setup.stock = 777
        setup.eventDate = three.plan.eventDate
        let changed = try two.replacingSetup(with: setup)
        XCTAssertEqual(changed.plan.stock, 777)
        XCTAssertEqual(ClubDay(changed.plan.eventDate), two.day)
    }

    func testSeasonImportRejectsDuplicateIDsCapsAndInvalidTiming() throws {
        var item = try night(day(2027, 7, 2))
        XCTAssertThrowsError(try SeasonBook(bookings: [item, item]).validate())
        XCTAssertThrowsError(try SeasonBook(dark: [item.day, item.day]).validate())
        XCTAssertThrowsError(try SeasonBook(bookings: Array(repeating: item, count: 129)).validate()) {
            XCTAssertEqual($0 as? SeasonIssue, .limit)
        }
        XCTAssertThrowsError(try SeasonBook(dark: Array(repeating: item.day, count: 61)).validate()) {
            XCTAssertEqual($0 as? SeasonIssue, .limit)
        }
        for (count, weeks) in [(0, 1), (13, 1), (2, 0), (3, 9)] {
            XCTAssertThrowsError(try item.repeats(count: count, every: weeks))
        }
        XCTAssertThrowsError(try night(day(2200, 12, 31)).repeats(count: 2, every: 1))
        item.cleanup = 7
        XCTAssertThrowsError(try item.window())
        item.cleanup = 0
        item.note = String(repeating: "A", count: 201)
        XCTAssertThrowsError(try item.window())
        item.note = ""
        item.plan.doorCrew = 11
        let payload = try JSONEncoder().encode(SeasonBook(bookings: [item]))
        XCTAssertThrowsError(try JSONDecoder().decode(SeasonBook.self, from: payload).validate())
    }

    func testForecastOrdersNightsPricesCostsAndMeasuresOpeningCash() async throws {
        var expensive = try night(day(2027, 9, 5))
        expensive.plan.expectedGuests = 40
        expensive.plan.artist = .sable
        expensive.plan.theme = .warehouse
        var standard = try night(day(2027, 9, 10))
        standard.confirmed = true
        let report = try await SeasonReport.forecast(events: [standard, expensive], reserve: 100, overhead: 200, turnout: 100)
        XCTAssertEqual(report.lines.map(\.id), [expensive.id, standard.id])
        let first = report.lines[0], last = report.lines[1]
        XCTAssertEqual(last.forecast, RoomtoneProjection.calculate(standard.plan))
        XCTAssertEqual(last.costs.wages, 1_188)
        XCTAssertEqual(last.costs.room, 305)
        XCTAssertEqual(last.costs.bookings, 240)
        XCTAssertLessThan(first.forecast.net, 0)
        XCTAssertFalse(first.narrative().isEmpty)
        let ledger = report.cashFlow()
        XCTAssertEqual(ledger[0].low, 100 - first.costs.total - 200)
        XCTAssertEqual(ledger[1].low, ledger[0].balance - last.costs.total - 200)
        XCTAssertEqual(ledger[1].balance, 100 + first.forecast.net + last.forecast.net - 400)
        XCTAssertEqual(report.requiredFloat(), 100 - min(ledger[0].low, ledger[1].low))
        XCTAssertEqual(report.costSplit().map(\.1).reduce(0,+), first.costs.total + last.costs.total + 400)
        XCTAssertEqual(report.rankByContribution().map(\.0), [.afterhours, .warehouse])
        let seats = first.entries + last.entries
        let score = first.entries * first.forecast.satisfaction + last.entries * last.forecast.satisfaction
        XCTAssertEqual(report.guestScore(), (score + seats / 2) / seats)
        XCTAssertTrue(report.shareSummary().contains("2027-09-10"))
        let alternate = try await SeasonReport.forecast(events: [standard], reserve: 0, overhead: 0, turnout: 75)
        XCTAssertEqual(alternate.lines.first?.forecast.hours.map(\.arrivals).reduce(0,+), 240)
        let empty = SeasonReport(lines: [], reserve: 900, overhead: 50, turnout: 100)
        XCTAssertNil(empty.guestScore())
        XCTAssertEqual(empty.requiredFloat(), 0)
    }
}

extension SeasonCalendarTests {
    func testUnsafeForecastOverridesAreRejected() async throws {
        let show = try night(day(2027, 9, 1))
        for (reserve, cost, rate) in [(Int.max, 0, 100), (0, -1, 100), (0, 0, 151), (0, 0, 49)] {
            do {
                _ = try await SeasonReport.forecast(events: [show], reserve: reserve, overhead: cost, turnout: rate)
                XCTFail("Accepted invalid season parameters")
            } catch { XCTAssertEqual(error as? SeasonIssue, .invalid) }
        }
        do {
            _ = try await SeasonReport.forecast(events: [show, show], reserve: 0, overhead: 0, turnout: 100)
            XCTFail("Forecast accepted a duplicate booking")
        } catch { XCTAssertEqual(error as? SeasonIssue, .invalid) }
    }
}

@MainActor
final class DoorOperationsTests: XCTestCase {
    private let plan = RoomtonePlan()

    private func group(_ label: String, _ total: Int, at start: Int, price: Int = 12) -> GuestGroup {
        GuestGroup(label: label, channel: .advance, issued: total, price: price, chance: 100, start: start, span: 1)
    }

    func testGuestInputIsValidatedBeforeChangingTheBook() throws {
        var book = GuestBook()
        let item = group("Blue", 20, at: 0)
        try book.save(item)
        let saved = book
        for invalid in [group(" blue ", 1, at: 0), group("Line\nbreak", 1, at: 0), group("", 1, at: 0),
                        group("Zero", 0, at: 0), group("Late", 1, at: 40), group("Oversold", 1181, at: 0)] {
            XCTAssertThrowsError(try book.save(invalid))
            XCTAssertEqual(book, saved)
        }
        var bad = item
        bad.price = 101
        XCTAssertThrowsError(try book.save(bad))
        bad = item
        bad.span = Int.max
        XCTAssertThrowsError(try book.save(bad))
        bad = item
        bad.chance = -1
        XCTAssertThrowsError(try book.save(bad))
        let duplicate = try JSONEncoder().encode(["groups": [item, item]])
        let decoded = try JSONDecoder().decode(GuestBook.self, from: duplicate)
        XCTAssertThrowsError(try decoded.validate())
        XCTAssertThrowsError(try GuestOutlook(decoded, plan: plan))
        XCTAssertThrowsError(try GuestOutlook(book, plan: plan, variation: 101))
        XCTAssertThrowsError(try GuestOutlook(GuestBook(), plan: plan))
        XCTAssertThrowsError(try book.position(UUID()))
        XCTAssertEqual(book, saved)
    }

    func testRecordingsLockTheSoldTermsAndSupportReversal() throws {
        var book = GuestBook()
        let original = group("Blue", 30, at: 2)
        try book.save(original)
        try book.checkIn(original.id, change: 24)
        let active = book.groups[0]
        XCTAssertEqual(active.remaining, 6)
        for count in [-25, 0, 7] { XCTAssertThrowsError(try book.checkIn(active.id, change: count)) }
        for field in [\GuestGroup.start, \.price, \.span, \.arrived] {
            var changed = active
            changed[keyPath: field] += 1
            XCTAssertThrowsError(try book.save(changed)) { XCTAssertEqual($0 as? DoorIssue, .changes) }
        }
        XCTAssertThrowsError(try book.drop(active.id))
        XCTAssertEqual(try GuestOutlook(book, plan: plan, variation: -100).turnout, 24)
        try book.checkIn(active.id, change: -4)
        XCTAssertEqual(book.arrived, 20)
        book.resetCounts()
        try book.drop(active.id)
        XCTAssertTrue(book.groups.isEmpty)
    }

    func testWaitlistTransferAndPartialSplitConserveIssuedAndArrived() throws {
        var book = GuestBook()
        var first = group("Floor", 20, at: 0)
        first.waiting = 3
        first.pinned = true
        let second = GuestChannel.member.group(label: "Friends", size: 1178, slot: 1)
        try book.save(first)
        try book.save(second)
        try book.checkIn(first.id, change: 17)
        XCTAssertThrowsError(try book.split(first.id, count: 1, newStart: 2))
        XCTAssertThrowsError(try book.releaseWaitlist(first.id, amount: 3))
        try book.releaseWaitlist(first.id, amount: 2)
        XCTAssertEqual(book.issued, 1200)
        XCTAssertEqual(book.groups[0].waiting, 1)
        XCTAssertThrowsError(try book.transfer(6, from: first.id, to: second.id))
        XCTAssertThrowsError(try book.transfer(1, from: first.id, to: first.id))
        try book.transfer(2, from: first.id, to: second.id)
        XCTAssertEqual(book.groups.map(\.issued), [20, 1180])
        var clear = book.groups[0]
        clear.waiting = 0
        try book.save(clear)
        let before = book
        XCTAssertThrowsError(try book.split(first.id, count: 4, newStart: 2))
        XCTAssertThrowsError(try book.split(first.id, count: 2, newStart: 40))
        XCTAssertEqual(book, before)
        try book.split(first.id, count: 3, newStart: 4)
        XCTAssertEqual(book.groups.map(\.issued), [17, 1180, 3])
        XCTAssertEqual(book.arrived, 17)
        let split = try XCTUnwrap(book.groups.last)
        XCTAssertNotEqual(split.id, first.id)
        XCTAssertEqual(split.price, first.price)
        XCTAssertFalse(split.pinned)
        XCTAssertEqual(split.arrived, 0)
        XCTAssertEqual(book.issued, 1200)
        try book.validate()
    }

    func testSplitRespectsFortyGroupsAndLongUTF8Labels() throws {
        var book = GuestBook()
        let name = String(repeating: "a" + String(repeating: "\u{0301}", count: 79), count: 1)
        XCTAssertEqual(name.utf8.count, 159)
        let first = group(name, 3, at: 0)
        try book.save(first)
        try book.split(first.id, count: 1, newStart: 1)
        XCTAssertLessThanOrEqual(book.groups[1].label.utf8.count, 160)
        for index in 2..<40 { try book.save(group("Guest \(index)", 1, at: 0)) }
        let unchanged = book
        XCTAssertThrowsError(try book.split(first.id, count: 1, newStart: 2))
        XCTAssertEqual(book, unchanged)
    }

    func testWindowFitNeverMovesAnArrivedOrPinnedGroup() throws {
        var book = GuestBook()
        var fixed = group("Main", 5, at: 35)
        fixed.pinned = true
        var wide = group("Second", 6, at: 0)
        wide.span = 40
        try book.save(wide)
        try book.save(fixed)
        let original = book
        XCTAssertEqual(book.outOfHours(plan).count, 2)
        XCTAssertThrowsError(try GuestOutlook(book, plan: plan)) { XCTAssertEqual($0 as? DoorIssue, .unplaced) }
        XCTAssertThrowsError(try book.fitWindows(plan))
        XCTAssertEqual(book, original)
        fixed.pinned = false
        try book.save(fixed)
        try book.checkIn(fixed.id, change: 1)
        XCTAssertThrowsError(try book.fitWindows(plan))
        book.resetCounts()
        try book.fitWindows(plan)
        XCTAssertEqual(book.groups.map(\.span), [24, 1])
        XCTAssertEqual(book.groups.map(\.start), [0, 23])
        XCTAssertEqual(book.groups[1].bookingWindow(plan), "03:45 – 04:00 +1d")
        XCTAssertTrue(book.outOfHours(plan).isEmpty)
    }

    func testGuestSearchCombinesTagsChannelAndRemainingPlaces() throws {
        var book = GuestBook()
        var a = GuestChannel.guest.group(label: "Side room", size: 4, slot: 7)
        a.waiting = 2
        a.pinned = true
        try book.save(a)
        let b = GuestChannel.walkUp.group(label: "Main room", size: 5, slot: 0)
        try book.save(b)
        XCTAssertEqual(book.list(query: "FIXED  Room waitlist", channel: .guest, pending: false), [a])
        XCTAssertEqual(book.list(query: "room", channel: nil, pending: false), [b, a])
        try book.checkIn(a.id, change: 4)
        XCTAssertTrue(book.list(query: "", channel: .guest, pending: true).isEmpty)
        XCTAssertEqual(book.byChannel().map(\.0), [.walkUp, .guest])
    }

    func testIntegerTurnoutApportionsEvenSparseAndLongWindows() {
        for size in [1, 2, 39, 100, 1200] {
            for span in [1, 2, 7, 40] {
                var item = GuestChannel.advance.group(label: "Cases", size: size, slot: 0)
                item.span = span
                item.arrived = size / 3
                for variation in [-100, -40, 0, 40, 100] {
                    let cells = item.distribution(adjusting: variation)
                    XCTAssertEqual(cells.count, span)
                    XCTAssertEqual(cells.reduce(0,+), item.turnout(adjusting: variation))
                    XCTAssertGreaterThanOrEqual(cells.reduce(0,+), item.arrived)
                    XCTAssertLessThanOrEqual(cells.reduce(0,+), size)
                    XCTAssertLessThanOrEqual((cells.max() ?? 0) - (cells.min() ?? 0), 1)
                }
            }
        }
    }

    func testQuarterQueueAndFIFORevenueUseOnlyAdmittedHeads() throws {
        var night = plan
        night.doorCrew = 1
        night.durationHours = 3
        var book = GuestBook()
        let early = group("Prior", 8, at: 10, price: 4)
        let first = group("A", 3, at: 11, price: 10)
        let last = group("B", 15, at: 11, price: 30)
        for item in [first, early, last] { try book.save(item) }
        let gate = try GuestOutlook(book, plan: night)
        XCTAssertEqual(gate.totals.suffix(2), [8, 18])
        XCTAssertEqual(gate.namedArrivals(slot: 11, book: book).map(\.0), ["A", "B"])
        XCTAssertTrue(gate.namedArrivals(slot: -1, book: book).isEmpty)
        XCTAssertEqual(gate.forecast.hours.map(\.arrivals), [0, 0, 26])
        XCTAssertEqual(gate.forecast.maxQueue, 14)
        XCTAssertEqual(gate.doors, 12)
        XCTAssertEqual(gate.entered, [early.id: 8, first.id: 3, last.id: 1])
        XCTAssertEqual(gate.income, 92)
        XCTAssertEqual(gate.net, gate.forecast.net - 12 * 12 + 92)
        XCTAssertEqual(gate.busiestWindow(quarters: 2)?.start, 10)
        XCTAssertEqual(gate.busiestWindow(quarters: 1)?.guests, 18)
        XCTAssertNil(gate.busiestWindow(quarters: 13))
        XCTAssertNil(gate.busiestWindow(quarters: 0))
        XCTAssertEqual(gate.doorAlternative(maximumWait: 0)?.doorCrew, 3)
        XCTAssertTrue(gate.doorBrief(book).contains("$92"))
    }

    func testEmptyTurnoutAndImpossibleClosingWindow() throws {
        var book = GuestBook()
        try book.save(group("Late", 1200, at: 23))
        let gate = try GuestOutlook(book, plan: plan)
        XCTAssertNil(gate.doorAlternative(maximumWait: 90))
        let noShow = try GuestOutlook(book, plan: plan, variation: -100)
        XCTAssertEqual(noShow.turnout, 0)
        XCTAssertEqual(noShow.doors, 0)
        XCTAssertEqual(noShow.income, 0)
        XCTAssertNil(noShow.busiestWindow(quarters: 4))
        XCTAssertEqual(noShow.closestPlan().expectedGuests, 40)
    }

    func testBalanceSpreadsFlexibleBatchesWhileKeepingFixedAndRecordedTimes() throws {
        var book = GuestBook()
        var fixed = group("First", 18, at: 0)
        fixed.pinned = true
        let recorded = group("Second", 18, at: 1)
        let movable = group("Third", 18, at: 0)
        for item in [fixed, recorded, movable] { try book.save(item) }
        try book.checkIn(recorded.id, change: 1)
        let before = try GuestOutlook(book, plan: plan)
        let shifted = try DoorBalancer.balance(book, plan: plan)
        let after = try GuestOutlook(shifted, plan: plan)
        XCTAssertEqual(shifted.groups.map(\.start), [0, 1, 2])
        XCTAssertEqual(after.turnout, before.turnout)
        XCTAssertEqual(after.doors, before.doors)
        XCTAssertEqual(after.forecast.waitMinutes, 0)
        XCTAssertGreaterThan(before.forecast.maxQueue, after.forecast.maxQueue)
        XCTAssertEqual(try DoorBalancer.balance(shifted, plan: plan), shifted)
    }

    func testDeskRoundTripPreservesAllArrivalsAndFindsExactPattern() throws {
        for pattern in RoomtoneArrival.allCases {
            for duration in [3, 10] {
                var night = plan
                night.arrival = pattern
                night.durationHours = duration
                let fromDesk = try GuestBook.fromDesk(night)
                XCTAssertEqual(fromDesk.issued, night.expectedGuests)
                XCTAssertTrue(fromDesk.outOfHours(night).isEmpty)
                let quarters = RoomtoneProjection.distributeAdmissions(night)
                var exact = GuestBook()
                for (offset, heads) in quarters.enumerated() where heads > 0 {
                    try exact.save(group("Q\(offset)", heads, at: offset))
                }
                let fitted = try GuestOutlook(exact, plan: night)
                XCTAssertEqual(fitted.totals, quarters)
                XCTAssertEqual(fitted.closestPlan(), night)
                XCTAssertEqual(fitted.forecast, RoomtoneProjection.calculate(night))
                XCTAssertEqual(fitted.net, fitted.forecast.net)
            }
        }
    }

    func testInvalidQuarterArraysUseEntireOriginalCurve() {
        let original = RoomtoneProjection.distributeAdmissions(plan)
        for invalid in [Array(original.dropLast()), [-1] + original.dropFirst(),
                        Array(repeating: 100, count: original.count),
                        [Int.max] + original.dropFirst()] {
            var terms = RoomtoneConditions()
            terms.invitations = invalid
            XCTAssertEqual(RoomtoneProjection.distributeAdmissions(plan, conditions: terms), original)
        }
    }
}
