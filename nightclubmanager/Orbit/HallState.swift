import Foundation

enum HallArea: String, CaseIterable, Identifiable {
    case stage = "Stage", floor = "Dance floor", bar = "Bar", entry = "Entrance"
    case lounge = "Listening lounge", garden = "Terrace", satellite = "Second room", taps = "Side bar"

    var id: String { rawValue }

    var zone: RoomtoneZone? {
        switch self {
        case .garden: .terrace
        case .lounge: .lounge
        case .satellite: .secondRoom
        case .taps: .sideBar
        default: nil
        }
    }

    var nodes: [String] {
        switch self {
        case .stage: ["Booth","Rig","Backdrop","Performer"]
        case .floor: ["Floor","Rings","Islands","OpenGrid","Runway"]
        case .bar: ["Bar"]
        case .entry: ["Entry"]
        case .garden: ["GardenDeck"]
        case .lounge: ["Lounge"]
        case .satellite: ["SecondRoom"]
        case .taps: ["SideBar"]
        }
    }

    static func resolve(_ name: String) -> HallArea? {
        allCases.first { $0.nodes.contains(name) }
    }

    var framing: (target: SIMD3<Float>, width: Double) {
        switch self {
        case .stage: (.init(0, 2.9, -4.18), 13.6)
        case .floor: (.init(0, 0.6, 0.7), 12)
        case .entry: (.init(-5.65, 0.6, 4.2), 9)
        case .bar: (.init(-6.9, 1.57, 0), 9.5)
        case .lounge: (.init(7, 0.8, -0.5), 10)
        case .satellite: (.init(7, 1.4, -4.4), 8)
        case .taps: (.init(-7, 1.3, -4.3), 8)
        case .garden: (.init(7.2, 1.12, 4.31), 8)
        }
    }
}

struct HallState: Equatable {
    let plan: RoomtonePlan
    let inside: Int
    let queue: Int
    let orders: Int
    let forecastOnly: Bool

    init(plan: RoomtonePlan, inside: Int, queue: Int, orders: Int, forecastOnly: Bool = false) {
        self.forecastOnly = forecastOnly
        self.plan = plan
        self.inside = max(0, inside)
        self.queue = max(0, queue)
        self.orders = forecastOnly ? 0 : max(0, orders)
    }

    init(plan: RoomtonePlan, forecast: RoomtoneForecast) {
        self.init(plan: plan, inside: forecast.peakOccupancy, queue: forecast.maxQueue, orders: 0, forecastOnly: true)
    }

    var floor: String {
        switch plan.floor {
        case .rings: "Rings"
        case .open: "OpenGrid"
        case .runway: "Runway"
        case .islands: "Islands"
        }
    }

    // One representative per group, with separate bounds for the three physical spaces.
    var occupants: Int { min(26, inside / 10 + (inside % 10 == 0 ? 0 : 1)) }
    var waiting: Int { min(6, queue / 6 + (queue % 6 == 0 ? 0 : 1)) }
    var atBar: Int { min(3, occupants / 3, orders / 12) }
    var summary: String {
        let setting = "\(plan.floor.title), \(plan.lighting.title). "
        if forecastOnly { return setting + "Projected peaks of \(inside) inside and \(queue) waiting." }
        return setting + "\(inside) inside, \(queue) waiting, \(orders) open orders."
    }

    func position(_ index: Int) -> (area: HallArea, point: SIMD3<Float>) {
        if index >= occupants {
            let i = index - occupants
            return (.entry, SIMD3(-7.52 + Float(i / 3) * 2.16, 0.045, 3.93 + Float(i % 3) * 0.80))
        }
        if index < atBar {
            return (.bar, SIMD3(-4.46, 0.07, 1.69 - Float(index) * 1.44))
        }
        let i = Float(index - atBar)
        let a = i * 2.39996
        let r = sqrt(i + 0.35) * 0.65
        let z = max(-1.85, 0.7 + r * sin(a))
        let x = cos(a) * r
        let raised = plan.floor == .islands && hypot(abs(x) - 1.62, abs(z - 0.7) - 1.55) < 1.33
        return (.floor, SIMD3(x, raised ? 0.22 : 0.10, z))
    }
}
