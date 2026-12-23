import Foundation

/// A response affects the next three quarters. The following hour always opens
/// with a neutral quarter so a manager can see the room settle before a new cue.
nonisolated struct ShiftResponse: Equatable, Sendable {
    let title: String
    let detail: String
    var cost = 0
    var door = 0
    var bar = 0
    var mood = 0
    var stock = 0
    var demand = 1.0
    var dwell = 1.0
}

nonisolated enum ShiftCue: Int, CaseIterable, Sendable {
    case door, crate, mixer, encore, rain, lights, rush, sound

    var title: String {
        switch self {
        case .door: "Slow check-in"
        case .crate: "Last delivery"
        case .mixer: "Prep station down"
        case .encore: "Encore request"
        case .rain: "Rain at the door"
        case .lights: "Lighting reset"
        case .rush: "Group orders"
        case .sound: "Booth changeover"
        }
    }

    var question: String {
        switch self {
        case .door: "The guest list needs a second check. Who can cover the door?"
        case .crate: "The supplier has one more crate. Will the bar need it?"
        case .mixer: "A mixer is out. Keep the full menu or switch to quick pours?"
        case .encore: "The crowd wants a longer set. Can the room handle longer stays?"
        case .rain: "Guests are arriving with wet coats. Where should they check them?"
        case .lights: "The lighting desk lost a preset. How should the crew recover?"
        case .rush: "Guests want table service. Is the bar ready for more orders?"
        case .sound: "The next DJ needs a sound check. How will you cover the break?"
        }
    }

    var responses: [ShiftResponse] {
        switch self {
        case .door:
            [
                .init(title: "Call a host", detail: "6 more entries per quarter", cost: 50, door: 6),
                .init(title: "Use one list", detail: "6 fewer entries per quarter", door: -6)
            ]
        case .crate:
            [
                .init(title: "Buy 60 serves", detail: "Add 60 to stock for the night", cost: 90, stock: 60),
                .init(title: "Trim the menu", detail: "20% fewer orders, −3 mood", mood: -3, demand: 0.8)
            ]
        case .mixer:
            [
                .init(title: "Hire a barback", detail: "8 more serves per quarter, +3 mood", cost: 55, bar: 8, mood: 3),
                .init(title: "Offer quick pours", detail: "3 more serves per quarter, −5 mood", bar: 3, mood: -5)
            ]
        case .encore:
            [
                .init(title: "Extend the set", detail: "25% longer stays, +6 mood", cost: 80, mood: 6, dwell: 1.25),
                .init(title: "Start the handover", detail: "20% shorter stays, −3 mood", mood: -3, dwell: 0.8)
            ]
        case .rain:
            [
                .init(title: "Staff a coat rail", detail: "3 more entries per quarter, +4 mood", cost: 45, door: 3, mood: 4),
                .init(title: "Use the lobby", detail: "3 fewer entries per quarter, −3 mood", door: -3, mood: -3)
            ]
        case .lights:
            [
                .init(title: "Bring in a tech", detail: "Restore the show, +7 mood", cost: 60, mood: 7),
                .init(title: "Run a static wash", detail: "10% shorter stays, −4 mood", mood: -4, dwell: 0.9)
            ]
        case .rush:
            [
                .init(title: "Open table service", detail: "40% more orders, 4 more serves per quarter", cost: 40, bar: 4, demand: 1.4),
                .init(title: "Keep one line", detail: "10% more orders, −2 mood", mood: -2, demand: 1.1)
            ]
        case .sound:
            [
                .init(title: "Book a warm-up", detail: "15% longer stays, +5 mood", cost: 65, mood: 5, dwell: 1.15),
                .init(title: "Play the house mix", detail: "15% fewer orders, −2 mood", mood: -2, demand: 0.85)
            ]
        }
    }

    /// Seeded Fisher–Yates with SplitMix64. Never depend on Swift's per-launch
    /// hash order or system random generator when replaying a saved event list.
    static func schedule(seed: Int, hours: Int) -> [Self] {
        var state = UInt64(truncatingIfNeeded: seed)
        var deck = allCases
        var result: [Self] = []
        while result.count < hours {
            for index in deck.indices.dropFirst().reversed() {
                state &+= 0x9E3779B97F4A7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                let other = Int((z ^ (z >> 31)) % UInt64(index + 1))
                deck.swapAt(index, other)
            }
            if deck.first == result.last { deck.swapAt(0, 1) }
            result.append(contentsOf: deck.prefix(hours - result.count))
        }
        return result
    }
}
