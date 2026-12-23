import XCTest
@testable import nightclubmanager

@MainActor
final class DecisionTapeTests: XCTestCase {
    private func opening(_ seed: Int = 17, hours: Int = 6, budget: Int = 200) throws -> DecisionTape {
        var plan = RoomtonePlan()
        plan.durationHours = hours
        return try DecisionTape.freeRoute(plan: plan, seed: seed, fund: budget)
    }

    func testHistoricalCardAndQuarterSamplesUseActualShiftRules() throws {
        let baseline = try opening()
        let edited = try baseline.amending(hour: 0, choice: 0)
        XCTAssertEqual(edited.frames.count, 25)
        XCTAssertEqual(edited.frames.map(\.tick), Array(0...24))
        let first = try XCTUnwrap(edited.segment(0))
        XCTAssertEqual(first.duration, 45)
        XCTAssertEqual(first.cue, .rain)
        XCTAssertEqual(first.response.title, "Staff a coat rail")
        XCTAssertEqual(edited.frames[2].inside, 24)
        XCTAssertEqual(edited.frames[2].reserve, 155)
        XCTAssertEqual(edited.end.net, 4666)
        XCTAssertEqual(edited.end.nextBudget, 357)
        XCTAssertEqual(edited.end.satisfaction, 89)
        XCTAssertEqual(edited.changedHours(from: baseline), [0])
        XCTAssertEqual(edited.peak(.queue).queue, edited.end.peakQueue)
        XCTAssertEqual(edited.peak(.floor).inside, edited.end.peakInside)
        XCTAssertNotNil(edited.breakEven())
        XCTAssertNotNil(edited.busySpell(.queue, above: 0))
        XCTAssertNil(edited.busySpell(.floor, above: edited.end.peakInside))
        XCTAssertEqual(try DecisionTape.review(edited.end).frames, edited.frames)
        XCTAssertThrowsError(try DecisionTape.review(first.last))
        XCTAssertTrue(edited.notes().contains("Staff a coat rail"))
        XCTAssertEqual(baseline.end.spent, 0)
    }

    func testMalformedChoicesAndOverdraftCannotEditOriginal() throws {
        let tape = try opening()
        XCTAssertThrowsError(try opening(0))
        XCTAssertThrowsError(try opening(1, hours: 2))
        XCTAssertThrowsError(try opening(999, budget: 119))
        XCTAssertThrowsError(try tape.amending(hour: 6, choice: 0))
        XCTAssertThrowsError(try tape.amending(hour: 1, choice: -1))
        XCTAssertThrowsError(try DecisionTape(start: tape.frames[0], choices: []))
        XCTAssertThrowsError(try DecisionTape(start: tape.frames[0], choices: Array(repeating: 0, count: 6))) {
            guard case TapeError.budget = $0 else { return XCTFail("Expected a budget failure") }
        }
        XCTAssertEqual(tape.choices, Array(repeating: 1, count: 6))
    }

    func testHintsStopWhenInputsOrPreviousResponsesDiverge() throws {
        let tape = try opening()
        let card = try DecisionCard.restore(DecisionCard.archive(tape))
        XCTAssertEqual(card.instruction(for: tape.frames[1])?.title, "Use the lobby")
        XCTAssertNil(card.instruction(for: tape.frames[2]))
        XCTAssertNotNil(card.instruction(for: tape.frames[5]))
        XCTAssertNil(card.instruction(for: try tape.amending(hour: 0, choice: 0).frames[5]))
        XCTAssertNil(card.instruction(for: try opening(18).frames[1]))
        XCTAssertNil(card.instruction(for: try opening(17, budget: 201).frames[1]))
        var plan = tape.end.plan
        plan.stock += 20
        XCTAssertFalse(card.alignment(plan: plan, budget: 200))
        let changed = try card.replayOnDesk(plan, budget: 350)
        XCTAssertEqual(changed.end.plan.stock, plan.stock)
        XCTAssertEqual(changed.end.ticket.budget, 350)
        XCTAssertEqual(changed.choices, tape.choices)
        plan.durationHours = 9
        XCTAssertThrowsError(try card.replayOnDesk(plan, budget: 200))
    }

    func testUntrustedCardRejectsFuturePartialAndOversizedData() throws {
        let tape = try opening()
        let future = DecisionCard(schema: 2, ticket: tape.end.ticket)
        XCTAssertThrowsError(try DecisionCard.restore(JSONEncoder().encode(future))) {
            XCTAssertEqual($0 as? TapeError, .future)
        }
        let partial = DecisionCard(schema: 1, ticket: tape.frames[2].ticket)
        XCTAssertThrowsError(try DecisionCard.restore(JSONEncoder().encode(partial)))
        XCTAssertThrowsError(try DecisionCard.restore(Data(repeating: 1, count: 65537)))
    }

    func testSearchMatchesIndependentExhaustiveEnumeration() async throws {
        let base = try opening()
        var feasible = [LiveShiftSession]()
        for mask in 0..<64 {
            let choices = (0..<6).map { (mask >> $0) & 1 }
            if let tape = try? DecisionTape(start: base.frames[0], choices: choices) {
                feasible.append(tape.end)
            }
        }
        for goal in RouteGoal.allCases {
            let rules = RouteLimits(goal: goal, reserve: 35, mood: 85, breakEven: true, pins: [1])
            let expected = feasible.filter { $0.reserve >= 35 && $0.ticket.choices[1] == 1 }
            let eligible = expected.filter { $0.satisfaction >= 85 && $0.net >= 0 }
            let answer = try await DecisionSearch(tape: base, limits: rules).solve()
            let winner = try XCTUnwrap(answer.winner)
            XCTAssertEqual(answer.complete, expected.count)
            XCTAssertEqual(answer.eligible, eligible.count)
            XCTAssertEqual(answer.minimum, eligible.map(\.net).min())
            XCTAssertEqual(answer.maximum, eligible.map(\.net).max())
            XCTAssertFalse(eligible.contains { goal.ranks($0, before: winner) })
            XCTAssertEqual(winner.ticket.choices[1], 1)
        }
    }

    func testImpossibleConstraintsAndCancellationDoNotReturnPartialResults() async throws {
        let base = try opening(6, hours: 10, budget: 360)
        do {
            _ = try await DecisionSearch(tape: base, limits: RouteLimits(reserve: 361)).solve()
            XCTFail("Impossible reserve")
        } catch { XCTAssertEqual(error as? TapeError, .pinned) }
        let task = Task {
            try await DecisionSearch(tape: base, limits: RouteLimits()).solve()
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Search ignored cancellation")
        } catch is CancellationError {}
    }

    func testPairedPoliciesWrapSeedsAndKeepFundConstant() async throws {
        let base = try opening(998, hours: 10)
        for policy in DecisionPolicy.allCases {
            let experiment = try await PolicyTrial.run(base, policy: policy, count: 4)
            XCTAssertEqual(experiment.rows.map(\.seed), [998, 999, 1, 2])
            for row in experiment.rows {
                XCTAssertEqual(row.closing.ticket.budget, base.end.ticket.budget)
                XCTAssertEqual(row.baseline.schedule, row.closing.schedule)
                XCTAssertEqual(row.baseline.spent, 0)
                XCTAssertGreaterThanOrEqual(row.closing.reserve, 0)
                if policy == .free { XCTAssertEqual(row.gain, 0) }
            }
            let order = experiment.sorted(by: .earnings)
            XCTAssertEqual(order.first?.closing.net, experiment.rows.map(\.closing.net).max())
            XCTAssertEqual(experiment.medianMargin(), (order[1].closing.net + order[2].closing.net) / 2)
            XCTAssertEqual(experiment.exportTable().split(separator: "\n").count, 6)
        }
    }

    func testPinnedChoiceUndoBranchAndSwitchingSource() throws {
        let bench = ReplayBench()
        let tape = try opening()
        bench.open { tape }
        bench.togglePin(0)
        bench.modify(hour: 0, response: 0)
        XCTAssertFalse(bench.canUndo)
        bench.togglePin(0)
        bench.modify(hour: 0, response: 0)
        XCTAssertEqual(bench.tape?.end.net, 4666)
        bench.stepHistory(back: true)
        XCTAssertEqual(bench.tape?.choices, tape.choices)
        XCTAssertTrue(bench.canRedo)
        bench.modify(hour: 1, response: 0)
        XCTAssertFalse(bench.canRedo)
        bench.resetDraft()
        XCTAssertEqual(bench.tape?.end, tape.end)
        bench.search()
        bench.open { try opening(29) }
        XCTAssertFalse(bench.searching)
        XCTAssertNil(bench.result)
        XCTAssertFalse(bench.canUndo)
        XCTAssertEqual(bench.tape?.end.ticket.seed, 29)
    }
}

