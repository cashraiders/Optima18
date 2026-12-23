import Foundation

/// Multipliers and limits applied to a rehearsal without editing the saved plan.
nonisolated struct RoomtoneConditions {
    var attendance = 1.0
    var arrivalShift = 0.0
    var concentration = 1.0
    var drinkDemand = 1.0
    var dwell = 1.0
    var doorSpeed = 1.0
    var barSpeed = 1.0
    var places = 0
    var availableStock = 1.0
    var fixedCost = 0
    var openingDoorRate = 1.0
    var middleBarRate = 1.0
    var lateFloorRate = 1.0
    /// Optional invitation counts per quarter. A partial schedule must never
    /// be mixed with a synthetic arrival curve.
    var invitations: [Int]?
}

/// Deterministic quarter-hour model shared by the live desk, saved reports and lab.
nonisolated enum RoomtoneProjection {
    /// Carry fractional capacity across intervals, but never bank unused whole
    /// door or bar slots. Arrivals queue in FIFO cohorts so a full room still
    /// contributes to the measured wait when the desk has unused throughput.
    static func calculate(_ plan: RoomtonePlan, under conditions: RoomtoneConditions = .init()) -> RoomtoneForecast {
        let intervals = plan.durationHours * 4
        let capacity = max(40, plan.floor.places + plan.zones.reduce(0) { $0 + $1.places } + conditions.places)
        let arrivals = distributeAdmissions(plan, conditions: conditions)
        let barCapacity = Double(plan.bar.hourlyServes * plan.barCrew) / 4
            * (plan.zones.contains(.sideBar) ? 1.20 : 1.0) * conditions.barSpeed
        let floorTeam = plan.floorCrew
        let doorCapacity = Double(plan.doorCrew) * 6.0 * conditions.doorSpeed
        let availableStock = max(0, Int(Double(plan.stock) * conditions.availableStock))
        let programFit = affinity(of: plan)

        var queue = 0, inside = 0, peakInside = 0, peakQueue = 0
        var totalServes = 0, totalOrders = 0, totalServedGuests = 0, peakWait = 0
        var satisfactionTotal = 0, guestSamples = 0
        var waits = [Int](repeating: 0, count: intervals)
        var firstWaiting = 0
        var departureFraction = 0.0, serviceFraction = 0.0, orderFraction = 0.0, entryFraction = 0.0
        var ordersWaiting = 0
        var hourArrivals = 0, hourAdmitted = 0, hourServes = 0, hourPeakInside = 0, hourPeakQueue = 0
        var hourSatisfaction = 0, hourSamples = 0
        var hourlyLedger: [RoomtoneHour] = []
        hourlyLedger.reserveCapacity(plan.durationHours)

        for interval in 0..<intervals {
            let time = (Double(interval) + 0.5) / Double(intervals)
            departureFraction += Double(inside) / (4 * plan.theme.dwellHours * conditions.dwell)
            let departures = min(inside, Int(departureFraction))
            departureFraction -= Double(departures)
            inside -= departures

            queue += arrivals[interval]
            waits[interval] = arrivals[interval]
            hourArrivals += arrivals[interval]
            let entryRate = doorCapacity * (interval < 2 ? conditions.openingDoorRate : 1)
            entryFraction += entryRate
            let doorSlots = Int(entryFraction)
            entryFraction -= Double(doorSlots)
            let admitted = min(queue, doorSlots, capacity - inside)
            inside += admitted
            queue -= admitted
            totalServedGuests += admitted
            hourAdmitted += admitted

            // The oldest cohort sets the wait maximum for this interval,
            // whether its guests are admitted now or still queued at the end.
            // Advancing one cursor visits each finished cohort exactly once.
            while firstWaiting <= interval && waits[firstWaiting] == 0 { firstWaiting += 1 }
            if firstWaiting <= interval {
                peakWait = max(peakWait, (interval - firstWaiting) * 15)
            }
            var toAdmit = admitted
            while toAdmit > 0 {
                let fromCohort = min(waits[firstWaiting], toAdmit)
                toAdmit -= fromCohort
                waits[firstWaiting] -= fromCohort
                if waits[firstWaiting] == 0 { firstWaiting += 1 }
            }
            let estimatedWait = Int(ceil(Double(queue) / max(1, entryRate) * 15))
            peakWait = max(peakWait, estimatedWait)
            hourPeakQueue = max(hourPeakQueue, queue)
            peakQueue = max(peakQueue, queue)
            hourPeakInside = max(hourPeakInside, inside)
            peakInside = max(peakInside, inside)

            orderFraction += (Double(inside) * 0.125 + Double(admitted) * 0.25)
                * plan.theme.serviceFactor * conditions.drinkDemand
            let newOrders = Int(orderFraction)
            orderFraction -= Double(newOrders)
            totalOrders += newOrders
            ordersWaiting += newOrders
            serviceFraction += barCapacity * ((0.35...0.70).contains(time) ? conditions.middleBarRate : 1)
            let serviceSlots = Int(serviceFraction)
            serviceFraction -= Double(serviceSlots)
            let serves = min(ordersWaiting, serviceSlots, availableStock - totalServes)
            totalServes += serves
            ordersWaiting -= serves
            hourServes += serves

            let roomPressure = max(0, Double(inside) / Double(capacity) - 0.78) * 48
            let floorCapacity = Double(floorTeam * 65) * (time > 0.65 ? conditions.lateFloorRate : 1)
            let crewPressure = max(0, Double(inside) / max(1, floorCapacity) - 0.75) * 13
            let drinkPressure = min(24, Double(ordersWaiting) / max(1, barCapacity) * 6)
            let queuePressure = min(28, Double(estimatedWait) * 0.55)
            let score = max(0, min(100, Int((85.0 + Double(programFit) - roomPressure
                                            - crewPressure - drinkPressure - queuePressure).rounded())))
            let guests = max(1, inside + queue)
            satisfactionTotal += score * guests
            guestSamples += guests
            hourSatisfaction += score * guests
            hourSamples += guests

            if interval % 4 == 3 {
                let index = interval / 4
                hourlyLedger.append(RoomtoneHour(
                    id: index, clock: plan.clock(at: index * 4),
                    arrivals: hourArrivals, admitted: hourAdmitted, occupancy: hourPeakInside,
                    queue: hourPeakQueue, serves: hourServes, satisfaction: hourSatisfaction / max(1, hourSamples)
                ))
                hourArrivals = 0
                hourAdmitted = 0
                hourServes = 0
                hourPeakInside = 0
                hourPeakQueue = 0
                hourSatisfaction = 0
                hourSamples = 0
            }
        }

        let guestScore = satisfactionTotal / max(1, guestSamples)
        var brief = RoomtoneBriefBuilder()
        brief.recordDoor(admitted: totalServedGuests, waitingAtClose: queue, longestWait: peakWait)
        brief.recordBar(served: totalServes, ordered: totalOrders, stock: availableStock)
        brief.recordFloor(peak: peakInside, capacity: capacity, spaces: plan.zones.count + 1)
        let cost = NightCharges(plan).total + conditions.fixedCost
        return RoomtoneForecast(maxQueue: peakQueue, waitMinutes: peakWait, satisfaction: guestScore,
                                peakOccupancy: peakInside, capacity: capacity, barServes: totalServes,
                                net: totalServedGuests * 12 + totalServes * plan.bar.grossPerServe - cost,
                                hours: hourlyLedger, notes: brief.notes)
    }

    /// Round cumulative weight rather than each slot independently. The final
    /// interval receives the exact remainder for every integer attendance.
    static func distributeAdmissions(_ plan: RoomtonePlan, conditions: RoomtoneConditions = .init()) -> [Int] {
        let intervals = plan.durationHours * 4
        if let counts = conditions.invitations, counts.count == intervals,
           counts.allSatisfy({ (0...1200).contains($0) }), counts.reduce(0, +) <= 1200 {
            return counts
        }
        let guests = max(1, Int((Double(plan.expectedGuests) * conditions.attendance).rounded()))
        let weights = (0..<intervals).map { index in
            let fraction = (Double(index) + 0.5) / Double(intervals) - conditions.arrivalShift
            return pow(plan.arrival.intensity(at: fraction), conditions.concentration)
        }
        let totalWeight = weights.reduce(0, +)
        var cumulative = 0.0, assigned = 0
        return weights.enumerated().map { index, weight in
            cumulative += weight / totalWeight
            let target = index == intervals - 1 ? guests : Int((Double(guests) * cumulative).rounded())
            defer { assigned = target }
            return target - assigned
        }
    }
    static func affinity(of plan: RoomtonePlan) -> Int {
        var points = plan.theme.accentMusic.contains(plan.music) ? 3 : 0
        if plan.dj.specialty == plan.music { points += 3 }
        if plan.artist.suits(plan.music) { points += 2 }
        if plan.zones.contains(.lounge) { points += 2 }
        return points
    }
}

/// Builds the three local operations notes in the order used by the report
/// and the exported crew brief. Inventory shortages take priority over queues.
private nonisolated struct RoomtoneBriefBuilder {
    private(set) var notes: [String] = []

    mutating func recordDoor(admitted: Int, waitingAtClose: Int, longestWait: Int) {
        if waitingAtClose > 0 {
            notes.append("At close, \(waitingAtClose) guests are still waiting outside. Spread arrivals or add door cover.")
        } else if longestWait > 10 {
            notes.append("Allow up to \(longestWait) minutes at the door. Test another host or a smoother arrival wave.")
        } else {
            notes.append("The door team admits all \(admitted) arrivals by close with a peak modeled wait of \(longestWait) min.")
        }
    }

    mutating func recordBar(served: Int, ordered: Int, stock: Int) {
        if served == stock && served < ordered {
            notes.append("The bar uses all \(stock) serves. Add stock before increasing bartender coverage.")
        } else if served + 5 < ordered {
            notes.append("\(ordered - served) drink orders remain at close. Try a shorter menu or another bartender.")
        } else if served < ordered {
            notes.append("The bar serves \(served) orders. \(ordered - served) remain in the queue at close.")
        } else {
            notes.append("The bar fills \(served) orders and finishes with \(stock - served) serves in reserve.")
        }
    }

    mutating func recordFloor(peak: Int, capacity: Int, spaces: Int) {
        let noun = spaces == 1 ? "space" : "spaces"
        notes.append("The busiest interval uses \(peak) of \(capacity) modeled places across \(spaces) \(noun).")
    }
}
