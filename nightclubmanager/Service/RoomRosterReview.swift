import Foundation

nonisolated struct RoomRosterReview: Decodable, Equatable, Sendable {
    let version: Int
    let template: RoomShiftTemplate
    let peakArrivals: Int
    let waitingAtClose: Int
    let understaffedDoor: Bool
}

extension RoomShiftTemplate {
    /// Estimate unconstrained demand before applying staffing caps, just as the catalog planner does.
    nonisolated func reviewRoster(guests: Int, hours: Int) throws -> RoomRosterReview {
        try validateTemplate()
        guard (40...1200).contains(guests), (3...10).contains(hours) else { throw RoomCueIssue.format }
        let count = hours * 4
        let weights = (0..<count).map { arrival.intensity(at: (Double($0) + 0.5) / Double(count)) }
        let mass = weights.reduce(0, +)
        let capacity = Double(zones.reduce(floor.places) { $0 + $1.places })
        var cumulative = 0.0, waiting = 0.0, inside = 0.0
        var assigned = 0, peak = 0
        var peakFloor = 0.0, peakOrders = 0.0, totalOrders = 0.0
        for weight in weights {
            cumulative += weight
            let target = Int((cumulative / mass * Double(guests)).rounded())
            let arrivals = target - assigned
            assigned = target
            peak = max(peak, arrivals)
            inside -= inside / (4 * theme.dwellHours)
            waiting += Double(arrivals)
            let admitted = min(waiting, capacity - inside)
            waiting -= admitted
            inside += admitted
            let orders = (inside * 0.125 + admitted * 0.25) * theme.serviceFactor
            totalOrders += orders
            peakFloor = max(peakFloor, inside)
            peakOrders = max(peakOrders, orders)
        }
        let pace = Double(bar.hourlyServes) * (zones.contains(.sideBar) ? 1.2 : 1)
        let adjusted = RoomShiftTemplate(
            id: id, title: title, openingHour: openingHour, durationHours: hours,
            expectedGuests: guests, theme: theme, floor: floor, lighting: lighting,
            music: music, dj: dj, artist: artist, zones: zones,
            doorCrew: min(10, (peak + 5) / 6),
            barCrew: min(12, Int(ceil(peakOrders * 4 / pace))),
            floorCrew: min(12, Int(ceil(peakFloor / 55))), bar: bar,
            stock: max(40, min(3000, Int(ceil(totalOrders * 1.15 / 10)) * 10)),
            arrival: arrival
        )
        try adjusted.validateTemplate()
        return RoomRosterReview(version: 2, template: adjusted, peakArrivals: peak,
                                waitingAtClose: Int(ceil(waiting)), understaffedDoor: peak > adjusted.doorCrew * 6)
    }
}
