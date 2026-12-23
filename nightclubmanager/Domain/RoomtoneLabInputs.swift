import Foundation

/// A demand shift modifies arrival weights, volume or dwell time for one trial.
nonisolated enum RoomtoneDemand: Int, CaseIterable, Identifiable {
    case billed, walkup, presale, curtain, lateEntry, concentrated, longStay, shortStay, drinksRush, quietBar

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .billed: "As booked"
        case .walkup: "Walk-up lift"
        case .presale: "Light turnout"
        case .curtain: "Early crowd"
        case .lateEntry: "Later arrivals"
        case .concentrated: "Set-time rush"
        case .longStay: "Longer stays"
        case .shortStay: "Quick visits"
        case .drinksRush: "Busy counter"
        case .quietBar: "Light orders"
        }
    }

    var detail: String {
        switch self {
        case .billed: "Use the guest count, arrival pattern and dwell time in your plan."
        case .walkup: "Model 25% more guest arrivals over the same opening hours."
        case .presale: "Model 20% fewer arrivals with the same arrival pattern."
        case .curtain: "Move the arrival peak earlier by 12% of the event duration."
        case .lateEntry: "Move the arrival peak later by 18% of the event duration."
        case .concentrated: "Concentrate arrivals more tightly around the busiest period."
        case .longStay: "Increase the theme’s average guest dwell time by 35%."
        case .shortStay: "Reduce average guest dwell time by 25%."
        case .drinksRush: "Increase drink orders per guest by 35%."
        case .quietBar: "Reduce drink orders per guest by 30%."
        }
    }

    func applyDemand(to conditions: inout RoomtoneConditions) {
        switch self {
        case .billed: break
        case .walkup: conditions.attendance = 1.25
        case .presale: conditions.attendance = 0.8
        case .curtain: conditions.arrivalShift = -0.12
        case .lateEntry: conditions.arrivalShift = 0.18
        case .concentrated: conditions.concentration = 1.85
        case .longStay: conditions.dwell = 1.35
        case .shortStay: conditions.dwell = 0.75
        case .drinksRush: conditions.drinkDemand = 1.35
        case .quietBar: conditions.drinkDemand = 0.70
        }
    }
}

/// Temporary service constraints apply only to the rehearsal under inspection.
nonisolated enum RoomtoneFriction: Int, CaseIterable, Identifiable {
    case standard, delayedDoor, listCheck, singleTill, barReset, lateRota, partialDelivery, compactRoom, hireOverrun

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .standard: "Regular service"
        case .delayedDoor: "Slow opening"
        case .listCheck: "Manual guest list"
        case .singleTill: "Till bottleneck"
        case .barReset: "Counter reset"
        case .lateRota: "Late shift gap"
        case .partialDelivery: "Short delivery"
        case .compactRoom: "Smaller footprint"
        case .hireOverrun: "Rental overrun"
        }
    }

    var detail: String {
        switch self {
        case .standard: "Use the equipment, stock and staffing in your plan."
        case .delayedDoor: "Cut door throughput by half for the first 30 minutes."
        case .listCheck: "Reduce door throughput by 28% for the whole event."
        case .singleTill: "One service bottleneck cuts bar throughput by 30%."
        case .barReset: "Reduce bar throughput by 45% during the middle of the session."
        case .lateRota: "Reduce floor-team coverage by 40% during the final third."
        case .partialDelivery: "Deliver 65% of the planned bar stock."
        case .compactRoom: "Remove 40 modeled places from the usable floor."
        case .hireOverrun: "Add $350 to the equipment hire cost."
        }
    }

    func applyFriction(to conditions: inout RoomtoneConditions) {
        switch self {
        case .standard: break
        case .delayedDoor: conditions.openingDoorRate = 0.5
        case .listCheck: conditions.doorSpeed = 0.72
        case .singleTill: conditions.barSpeed = 0.7
        case .barReset: conditions.middleBarRate = 0.55
        case .lateRota: conditions.lateFloorRate = 0.60
        case .partialDelivery: conditions.availableStock = 0.65
        case .compactRoom: conditions.places = -40
        case .hireOverrun: conditions.fixedCost = 350
        }
    }
}

/// An operational response is previewed on a value copy before the user commits it.
nonisolated enum RoomtoneResponse: Int, CaseIterable, Identifiable {
    case hold, doorHost, bartender, floorHost, shortMenu, sideCounter, stockReserve, openGrid, satelliteRoom

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .hold: "Keep current plan"
        case .doorHost: "Add a door host"
        case .bartender: "Add a bartender"
        case .floorHost: "Add a floor host"
        case .shortMenu: "Use the short list"
        case .sideCounter: "Open the side bar"
        case .stockReserve: "Add stock reserve"
        case .openGrid: "Open the floor"
        case .satelliteRoom: "Open a second room"
        }
    }

    var detail: String {
        switch self {
        case .hold: "Rehearse the conditions with your current setup."
        case .doorHost: "Roster one additional door host at $22 per hour, up to 10."
        case .bartender: "Roster one additional bartender at $24 per hour, up to 12."
        case .floorHost: "Roster one additional floor host at $20 per hour, up to 12."
        case .shortMenu: "Switch to the compact 35-serves-per-hour bar menu."
        case .sideCounter: "Add 20 modeled places and 20% bar throughput. Opening cost $120."
        case .stockReserve: "Increase planned bar stock by 25%, up to 3,000 serves."
        case .openGrid: "Switch the main room to the 235-place open-grid dressing."
        case .satelliteRoom: "Book the satellite floor for 75 extra modeled places. Opening cost $180."
        }
    }

    func adaptPlan(_ original: RoomtonePlan) -> RoomtonePlan {
        var next = original
        switch self {
        case .hold: break
        case .doorHost: next.doorCrew = min(10, next.doorCrew + 1)
        case .bartender: next.barCrew = min(12, next.barCrew + 1)
        case .floorHost: next.floorCrew = min(12, next.floorCrew + 1)
        case .shortMenu: next.bar = .shortList
        case .sideCounter: next.zones.insert(.sideBar)
        case .stockReserve: next.stock = min(3000, Int(ceil(Double(next.stock) * 1.25)))
        case .openGrid: next.floor = .open
        case .satelliteRoom: next.zones.insert(.secondRoom)
        }
        return next
    }
}

typealias RoomtoneLabCalculation = @Sendable (RoomtonePlan) -> RoomtoneForecast

extension RoomtoneDemand {
    /// Demand and service conditions are independent of the staffing response.
    /// Bind them once so a trial can compare plans without relying on enum order.
    nonisolated func conditions(with friction: RoomtoneFriction) -> RoomtoneConditions {
        var conditions = RoomtoneConditions()
        applyDemand(to: &conditions)
        friction.applyFriction(to: &conditions)
        return conditions
    }

    nonisolated func calculation(friction: RoomtoneFriction, response: RoomtoneResponse) -> RoomtoneLabCalculation {
        let inputs = conditions(with: friction)
        return { plan in RoomtoneProjection.calculate(response.adaptPlan(plan), under: inputs) }
    }
}
