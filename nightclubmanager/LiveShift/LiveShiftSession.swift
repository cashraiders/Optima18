import Foundation

/// A snapshot contains only player inputs and the position of the clock. All
/// counters, previews and saved reports use the same deterministic simulation.
nonisolated struct ShiftTicket: Codable, Equatable, Sendable {
    let id: UUID
    let plan: RoomtonePlan
    let seed: Int
    let opened: Date
    let budget: Int
    var tick = 0
    var choices: [Int] = []

    func replay() -> LiveShiftSession? {
        guard plan.isValidForDesk, (1...999).contains(seed), (120...360).contains(budget),
              (0...plan.durationHours * 4).contains(tick), choices.count <= plan.durationHours else { return nil }
        var session = LiveShiftSession(plan: plan, seed: seed, budget: budget, id: id, date: opened)
        while session.tick < tick {
            let index = session.ticket.choices.count
            let choice = session.cue != nil && choices.indices.contains(index) ? choices[index] : nil
            guard session.advance(choice: choice) else { return nil }
        }
        return session.ticket == self ? session : nil
    }
}

/// Finite-state shift clock. Each transition advances exactly 15 simulated
/// minutes. The caller decides when to request a transition, independently of
/// animation, frame rate or real time spent away from the screen.
nonisolated struct LiveShiftSession: Identifiable, Equatable, Sendable {
    private(set) var ticket: ShiftTicket
    let forecast: RoomtoneForecast
    let schedule: [ShiftCue]
    private let arrivals: [Int]
    private let fixedCost: Int
    private let programFit: Int
    private var departureFraction = 0.0
    private var orderFraction = 0.0
    private var serviceFraction = 0.0
    private var satisfactionTotal = 0
    private var samples = 0

    private(set) var inside = 0
    private(set) var queue = 0
    private(set) var orders = 0
    private(set) var served = 0
    private(set) var admitted = 0
    private(set) var stock: Int
    private(set) var spent = 0
    private(set) var mood = 0
    private(set) var peakInside = 0
    private(set) var peakQueue = 0

    var id: UUID { ticket.id }
    var plan: RoomtonePlan { ticket.plan }
    var tick: Int { ticket.tick }
    var duration: Int { plan.durationHours * 4 }
    var isClosed: Bool { tick == duration }
    var reserve: Int { ticket.budget - spent }
    var net: Int { admitted * 12 + served * plan.bar.grossPerServe - fixedCost - spent }
    var satisfaction: Int { satisfactionTotal / max(1, samples) }
    var progress: Double { Double(tick) / Double(duration) }

    /// The sponsor guarantees $120. Breaking even adds $60 and high guest
    /// satisfaction adds $100. Half the unspent fund rolls over, capped at $80.
    var nextBudget: Int {
        120 + (net >= 0 ? 60 : 0) + (satisfaction >= 85 ? 100 : 0) + min(80, reserve / 2)
    }

    var clock: String { plan.clock(at: tick) }

    var cue: ShiftCue? { tick % 4 == 1 ? schedule[tick / 4] : nil }
    var activeResponse: ShiftResponse? {
        guard (2...3).contains(tick % 4), let choice = ticket.choices.last else { return nil }
        return schedule[tick / 4].responses[choice]
    }

    init(plan: RoomtonePlan, seed: Int, budget: Int = 200, id: UUID = UUID(), date: Date = Date()) {
        ticket = ShiftTicket(id: id, plan: plan, seed: seed, opened: date, budget: budget)
        forecast = RoomtoneProjection.calculate(plan)
        schedule = ShiftCue.schedule(seed: seed, hours: plan.durationHours)
        stock = plan.stock
        // Deduct exactly the same staffing, lineup and setup charges as the desk.
        fixedCost = NightCharges(plan).total
        programFit = RoomtoneProjection.affinity(of: plan)
        arrivals = RoomtoneProjection.distributeAdmissions(plan)
    }

    /// Reject stale taps, unavailable options and debt without mutating state.
    @discardableResult
    mutating func advance(choice: Int? = nil) -> Bool {
        guard !isClosed else { return false }
        let response: ShiftResponse?
        if let cue {
            guard let choice, cue.responses.indices.contains(choice) else { return false }
            let option = cue.responses[choice]
            guard option.cost <= reserve else { return false }
            ticket.choices.append(choice)
            stock += option.stock
            spent += option.cost
            response = option
        } else {
            guard choice == nil else { return false }
            response = activeResponse
        }
        serveQuarter(response)
        ticket.tick += 1
        return true
    }

    /// One clock tap can skip quiet intervals, never an unanswered cue.
    mutating func advanceToCue() {
        while cue == nil && !isClosed { advance() }
    }

    func preview(choice: Int) -> Self? {
        var next = self
        guard next.advance(choice: choice) else { return nil }
        next.advanceToCue()
        return next
    }

    private mutating func serveQuarter(_ response: ShiftResponse?) {
        let dwell = plan.theme.dwellHours * (response?.dwell ?? 1)
        departureFraction += Double(inside) / (4 * dwell)
        let departures = min(inside, Int(departureFraction))
        departureFraction -= Double(departures)
        inside -= departures

        queue += arrivals[tick]
        let slots = max(1, plan.doorCrew * 6 + (response?.door ?? 0))
        let entries = min(queue, slots, forecast.capacity - inside)
        admitted += entries
        inside += entries
        queue -= entries
        peakQueue = max(peakQueue, queue)
        peakInside = max(peakInside, inside)

        orderFraction += (Double(inside) * 0.125 + Double(entries) * 0.25)
            * plan.theme.serviceFactor * (response?.demand ?? 1)
        orders += Int(orderFraction)
        orderFraction -= Double(Int(orderFraction))
        let barRate = Double(plan.bar.hourlyServes * plan.barCrew) / 4
            * (plan.zones.contains(.sideBar) ? 1.2 : 1) + Double(response?.bar ?? 0)
        serviceFraction += barRate
        let fills = min(orders, Int(serviceFraction), stock)
        serviceFraction -= Double(Int(serviceFraction))
        stock -= fills
        orders -= fills
        served += fills

        let crowd = max(0, Double(inside) / Double(forecast.capacity) - 0.78) * 48
        let crew = max(0, Double(inside) / Double(plan.floorCrew * 65) - 0.75) * 13
        let bar = min(24, Double(orders) / max(1, barRate) * 6)
        let door = min(28, ceil(Double(queue) / Double(slots) * 15) * 0.55)
        let base = Double(85 + programFit + (response?.mood ?? 0))
        mood = max(0, min(100, Int((base - crowd - crew - bar - door).rounded())))
        let guests = max(1, inside + queue)
        samples += guests
        satisfactionTotal += mood * guests
    }
}
