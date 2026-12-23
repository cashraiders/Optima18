import XCTest
@testable import nightclubmanager

final class ProgramTests: XCTestCase {
    private func block(_ start: Int, _ length: Int, role: ShowRole = .host) -> ShowSet {
        ShowSet(start: start, length: length, role: role, music: .house, bpm: 124,
                opening: ShowLook(light: .amber, intensity: 3))
    }

    private func build(_ sets: [ShowSet], duration: Int = 6) -> ShowArranger {
        ShowArranger(book: ProgramBook(sets: sets), plan: RoomtonePlan(durationHours: duration))
    }

    func testAutomaticOrdersCoverEveryQuarterAcrossShiftLengths() throws {
        for hours in 3...10 {
            let arranger = build([], duration: hours)
            for style in ShowOrder.allCases {
                for curve in ShowCurve.allCases {
                    let result = try arranger.arrange(ShowRecipe(order: style, curve: curve))
                    let night = ShowNight(plan: arranger.night.plan, book: result)
                    XCTAssertNoThrow(try result.validate())
                    XCTAssertTrue(night.preflight().isEmpty)
                    XCTAssertEqual(night.assignments.map(\.count), Array(repeating: 1, count: hours * 4))
                    XCTAssertEqual(night.runningTime(.host) + night.runningTime(.guest), hours * 60)
                    XCTAssertEqual(night.lightingTime().values.reduce(0, +), hours * 4)
                    XCTAssertEqual(night.runningTime(.guest) == 0, style == .resident)
                    XCTAssertEqual(night.cast.artist == .resident, style == .resident)
                    XCTAssertTrue(night.recommendation().isValidForDesk)
                    XCTAssertEqual(try JSONDecoder().decode(ProgramBook.self, from: JSONEncoder().encode(result)), result)
                }
            }
        }
    }

    func testCueIdentityAndBoundsAreValidatedBeforeRendering() throws {
        var item = block(0, 4)
        let first = ShowCue(offset: 1, look: item.opening)
        try item.place(first)
        XCTAssertThrowsError(try item.place(.init(offset: 1, look: item.opening)))
        XCTAssertThrowsError(try item.place(.init(offset: 4, look: item.opening)))
        var copy = item
        copy.id = UUID()
        XCTAssertThrowsError(try ProgramBook(sets: [item, copy]).validate())
        item.start = .max
        XCTAssertThrowsError(try item.validate())
        item.start = 2
        item.length = .max
        XCTAssertThrowsError(try item.validate())
        item.length = 5
        item.cues[0].look.intensity = 0
        XCTAssertThrowsError(try item.validate())
    }

    func testSplitJoinRoundTripPreservesTimingIncludingAllCueNotes() throws {
        var original = block(0, 7)
        original.note = "House open"
        try original.place(.init(offset: 2, look: .init(light: .prism, intensity: 9), note: "Turn on the wall"))
        try original.place(.init(offset: 5, look: .init(light: .wash, intensity: 4), note: "Breakdown"))
        for cut in 1...6 {
            var book = ProgramBook(sets: [original])
            try book.split(original.id, at: cut)
            XCTAssertEqual(book.sets.map(\.length), [cut, 7 - cut])
            let split = ShowNight(plan: .init(), book: book)
            for step in original.span {
                let active = try XCTUnwrap(split.covering(step).first)
                XCTAssertEqual(active.look(at: step), original.look(at: step))
            }
            try book.join(book.sets[0].id, book.sets[1].id)
            XCTAssertEqual(book.sets[0].cues.map(\.offset), original.cues.map(\.offset))
            XCTAssertEqual(book.sets[0].cues.map(\.note), original.cues.map(\.note))
            XCTAssertNoThrow(try book.validate())
        }
    }

    func testClockWrapsButNoSetMayContinueAfterDoorsClose() {
        let night = build([block(0, 6), block(4, 4), block(10, 4)], duration: 3).night
        XCTAssertEqual(night.plan.clock(at: 8), "00:00")
        XCTAssertEqual(night.plan.clock(at: 9), "00:15")
        XCTAssertEqual(night.plan.clock(at: -1), "21:45")
        XCTAssertEqual(night.windows { $0 == 0 }, [8..<10])
        XCTAssertEqual(night.windows { $0 > 1 }, [4..<6])
        XCTAssertEqual(night.available(for: 2), [8])
        XCTAssertEqual(night.preflight().filter(\.critical).count, 3)
        XCTAssertTrue(night.callSheet(.stage).contains("Draft"))
        XCTAssertEqual(night.soundcheck(.host, lead: 3), "45 min before doors")
    }

    func testPinnedSetSurvivesRebuildAndRejectsBulkResizing() throws {
        var fixed = block(4, 3)
        fixed.locked = true
        let arranger = build([block(0, 4), fixed])
        let updated = try arranger.arrange(.init(rebuild: true))
        XCTAssertTrue(updated.sets.contains(fixed))
        XCTAssertThrowsError(try arranger.correct(.scale))
        XCTAssertThrowsError(try updated.applying { try $0.remove(fixed) })
        XCTAssertThrowsError(try updated.applying { try $0.split(fixed.id, at: 5) })
        XCTAssertThrowsError(try updated.applying { try $0.swap(updated.ordered()[0].id, fixed.id) })
        let output = try updated.applying {
            try $0.toggleLock(fixed.id)
            try $0.split(fixed.id, at: 5)
        }
        XCTAssertEqual(output.sets.count, updated.sets.count + 1)
    }

    func testFittingAndPackingPreserveLockedTimeAndAvoidLosingInstructions() throws {
        var set = block(0, 12)
        try set.place(.init(offset: 4, look: set.opening, note: "Reset decks"))
        let shortened = try build([set, block(12, 12)], duration: 3).correct(.scale)
        XCTAssertEqual(shortened.sets.map(\.length), [6, 6])
        XCTAssertEqual(shortened.sets.first?.cues.first?.offset, 2)
        try set.place(.init(offset: 3, look: set.opening))
        XCTAssertThrowsError(try build([set, block(12, 12)], duration: 3).correct(.scale))
        var lock = block(3, 5)
        lock.locked = true
        let packed = try build([lock, block(5, 6), block(9, 3)]).correct(.compact)
        XCTAssertTrue(packed.sets.contains(lock))
        XCTAssertEqual(packed.ordered().map(\.start), [3, 8, 14])
    }

    func testHandoffRepairAndSimplificationRespectNotes() throws {
        var second = block(6, 7)
        second.bpm = 90
        try second.place(.init(offset: 2, look: second.opening))
        try second.place(.init(offset: 3, look: second.opening, note: "Check gain"))
        let arranger = build([block(0, 6), second])
        XCTAssertNotNil(arranger.night.transitions().first?.warning)
        let mixed = try arranger.correct(.mix)
        XCTAssertEqual(mixed.sets.last?.handoff, .cut)
        let simplified = try arranger.correct(.smooth)
        XCTAssertEqual(simplified.sets.last?.cues.map(\.note), ["Check gain"])
        let repeated = try arranger.repeatSet(second)
        XCTAssertEqual(repeated.sets.last?.start, 13)
        XCTAssertNoThrow(try repeated.validate())
    }

    func testCastAndDominantLooksUseTheActualSchedule() throws {
        var guest = block(8, 8, role: .guest)
        guest.opening.light = .dusk
        guest.music = .ambient
        let arranger = build([block(0, 8), guest, block(16, 8)])
        var book = arranger.source
        let lineup = try XCTUnwrap(arranger.night.orderCast(ceiling: 700, onlyNative: true).first)
        XCTAssertEqual(lineup.dj, .orbit)
        XCTAssertEqual(lineup.artist, .echo)
        XCTAssertTrue(arranger.night.orderCast(ceiling: 400, onlyNative: false).isEmpty)
        book.artist = lineup.artist
        let night = ShowNight(plan: .init(), book: book)
        XCTAssertEqual(night.recommendation().lighting, .amber)
        XCTAssertEqual(night.recommendation().artist, .echo)
        XCTAssertEqual(night.recommendation().music, .house)
        XCTAssertEqual(night.fitScore(for: lineup), 100)
        XCTAssertEqual(night.restWindows(.host), [8..<16])
        XCTAssertEqual(night.lightingChanges(), [8, 16])
        XCTAssertEqual(night.matches("echo", role: .guest), [guest])
        XCTAssertEqual(night.busiestChange()?.time, 16)
    }

    func testPlaybackStopsAtCallsRetainsChecksAndClampsSeeking() throws {
        var set = block(0, 12)
        try set.place(.init(offset: 2, look: .init(light: .wash, intensity: 5), note: "Spotlight on"))
        let night = build([set], duration: 3).night
        XCTAssertTrue(night.callSheet(.lights).contains("Spotlight on"))
        XCTAssertEqual(night.calls(.handovers), [0, 12])
        var pass = ShowRehearsal(night)
        pass.markCurrent()
        pass.playOrPause()
        pass.tick()
        XCTAssertTrue(pass.playing)
        pass.tick()
        XCTAssertFalse(pass.playing)
        XCTAssertEqual(pass.slot, 2)
        pass.jump(forward: true)
        XCTAssertEqual(pass.slot, 12)
        XCTAssertEqual(pass.remaining(), [2, 12])
        pass.revisit()
        XCTAssertEqual(pass.slot, 2)
        pass.seek(.min)
        XCTAssertEqual(pass.slot, 0)
        XCTAssertTrue(pass.checked.contains(0))
        pass.seek(.max)
        XCTAssertEqual(pass.slot, 12)
        pass.restart()
        XCTAssertTrue(pass.checked.isEmpty)
    }

    func testLateGuestKeepsLightingAndCancellationRemovesTheFee() throws {
        var gig = block(3, 5, role: .guest)
        try gig.place(.init(offset: 2, look: .init(light: .stripes, intensity: 7), note: "Open the wings"))
        var source = ProgramBook(artist: .mira, sets: [block(0, 3), gig, block(8, 4)])
        let plan = RoomtonePlan(durationHours: 3)
        let arranger = ShowArranger(book: source, plan: plan)
        let covered = try arranger.correct(.cover, arrival: 5)
        let rehearsal = ShowNight(plan: plan, book: covered)
        XCTAssertEqual(rehearsal.runningTime(.guest), 45)
        XCTAssertEqual(rehearsal.covering(4).first?.role, .host)
        XCTAssertEqual(rehearsal.covering(5).first?.note, "Open the wings")
        for time in gig.span {
            XCTAssertEqual(rehearsal.covering(time).first?.look(at: time), gig.look(at: time))
        }
        let cancelled = try arranger.correct(.cover)
        let substitute = ShowNight(plan: plan, book: cancelled)
        XCTAssertEqual(substitute.recommendation().artist, .resident)
        XCTAssertEqual(substitute.cast.fee(for: cancelled.sets), plan.dj.fee)
        try source.toggleLock(gig.id)
        XCTAssertThrowsError(try ShowArranger(book: source, plan: plan).correct(.cover))
    }

    func testLightingTransferScalesLooksButKeepsRecipientInstructions() throws {
        var from = block(0, 4)
        let peak = ShowLook(light: .stripes, intensity: 9)
        try from.place(.init(offset: 2, look: peak, note: "Resident only"))
        var to = block(4, 8, role: .guest)
        try to.place(.init(offset: 4, look: to.opening, note: "First note"))
        try to.place(.init(offset: 6, look: to.opening, note: "Second note"))
        let result = try to.borrowingLights(from: from)
        XCTAssertEqual(result.cues.map(\.note), ["First note", "Second note"])
        XCTAssertEqual(result.look(at: 7), from.opening)
        XCTAssertEqual(result.look(at: 8), peak)
        XCTAssertEqual(result.look(at: 10), peak)
        XCTAssertEqual(result.id, to.id)
        XCTAssertNoThrow(try ProgramBook(sets: [from, result]).validate())
        XCTAssertThrowsError(try block(5, 1).borrowingLights(from: from))
    }
}
