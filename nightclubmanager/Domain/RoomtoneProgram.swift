import Foundation

/// Stable raw values are shared by older UserDefaults snapshots, JSON shift files and the public catalog. Display strings may change independently.
nonisolated protocol RoomtoneChoice: RawRepresentable, CaseIterable, Identifiable, Codable, Hashable where RawValue == String {
    var title: String { get }
    var detail: String { get }
}

extension RoomtoneChoice {
    nonisolated var id: String { rawValue }
}

/// Sets dwell time and per-guest drink demand. A matching genre contributes to the projected mood score.
nonisolated enum RoomtoneTheme: String, RoomtoneChoice {
    case afterhours, listening, disco, warehouse, sunrise, showcase

    var title: String {
        switch self {
        case .afterhours: "Afterhours"
        case .listening: "Listening session"
        case .disco: "Disco social"
        case .warehouse: "Warehouse night"
        case .sunrise: "Sunrise club"
        case .showcase: "Artist showcase"
        }
    }

    var detail: String {
        switch self {
        case .afterhours: "A steady late-night session built around the resident booth."
        case .listening: "Small-group listening with longer stays and quieter service."
        case .disco: "An easy-moving social with frequent trips to the bar."
        case .warehouse: "A floor-led bill with a concentrated mid-set peak."
        case .sunrise: "A slow opening that gathers momentum in the final hours."
        case .showcase: "A featured set with guests arriving close to the headline slot."
        }
    }

    var accentMusic: Set<RoomtoneMusic> {
        switch self {
        case .afterhours: [.house, .ukGarage]
        case .listening: [.ambient, .brokenBeat]
        case .disco: [.disco, .house]
        case .warehouse: [.techno, .brokenBeat]
        case .sunrise: [.ambient, .house]
        case .showcase: [.ukGarage, .techno]
        }
    }

    var serviceFactor: Double {
        switch self {
        case .listening: 0.80
        case .disco: 1.16
        case .warehouse: 0.94
        case .sunrise: 0.88
        case .showcase: 1.06
        case .afterhours: 1.00
        }
    }

    var dwellHours: Double {
        switch self {
        case .listening: 3.2
        case .disco: 2.4
        case .warehouse: 3.0
        case .sunrise: 2.5
        case .showcase: 2.0
        case .afterhours: 2.8
        }
    }
}

/// Available dance-floor layouts with their modeled capacity and setup costs. Both renderers and the projection use this same capacity.
nonisolated enum RoomtoneFloor: String, RoomtoneChoice {
    case rings, runway, islands, open

    var title: String {
        switch self {
        case .rings: "Halo rings"
        case .runway: "Light runway"
        case .islands: "Lamp islands"
        case .open: "Open grid"
        }
    }

    var detail: String {
        switch self {
        case .rings: "Suspended light rings mark a central floor for 210 guests."
        case .runway: "Twin light strips define a long-axis floor for 185 guests."
        case .islands: "Low-lit gathering pockets create a floor for 160 guests."
        case .open: "Perimeter lighting leaves a wide floor for 235 guests."
        }
    }

    var places: Int {
        switch self {
        case .rings: 210
        case .runway: 185
        case .islands: 160
        case .open: 235
        }
    }

    var dressingCost: Int {
        switch self {
        case .rings: 180
        case .runway: 150
        case .islands: 130
        case .open: 90
        }
    }
}

/// Genre requested for the evening. A DJ or guest can favor multiple musical directions.
nonisolated enum RoomtoneMusic: String, RoomtoneChoice {
    case house, disco, ukGarage, techno, ambient, brokenBeat

    var title: String {
        switch self {
        case .house: "Deep house"
        case .disco: "Modern disco"
        case .ukGarage: "UK garage"
        case .techno: "Dub techno"
        case .ambient: "Ambient"
        case .brokenBeat: "Broken beat"
        }
    }

    var detail: String {
        switch self {
        case .house: "A rolling four-on-the-floor program for long blends."
        case .disco: "Bright edits and vocal hooks for a social dance floor."
        case .ukGarage: "Syncopated percussion with a strong peak-time lift."
        case .techno: "Dub textures over a continuous driving pulse."
        case .ambient: "Beat-light selections for seated listening and decompression."
        case .brokenBeat: "Off-center drums for a groove-led listening session."
        }
    }
}

/// A fictional guest slot with a booking cost and stylistic fit. The resident-only choice leaves the guest slot empty.
nonisolated enum RoomtoneArtist: String, RoomtoneChoice {
    case resident, mira, relay, juno, echo, sable

    var title: String {
        switch self {
        case .resident: "No guest artist"
        case .mira: "Mira Vale"
        case .relay: "Relay Unit"
        case .juno: "Juno Haze"
        case .echo: "Echo Atlas"
        case .sable: "Sable North"
        }
    }

    var detail: String {
        switch self {
        case .resident: "Keep the booth with your selected DJ for the full program."
        case .mira: "Virtual house and disco headliner with a melodic set. Fee $650."
        case .relay: "Virtual garage and broken-beat duo with a punchy peak slot. Fee $780."
        case .juno: "Virtual disco and garage selector for a vocal-led floor. Fee $550."
        case .echo: "Virtual ambient and house artist with a long-form set. Fee $460."
        case .sable: "Virtual techno and broken-beat headliner. Fee $850."
        }
    }

    var fee: Int {
        switch self {
        case .resident: 0
        case .mira: 650
        case .relay: 780
        case .juno: 550
        case .echo: 460
        case .sable: 850
        }
    }

    func suits(_ genre: RoomtoneMusic) -> Bool {
        switch self {
        case .resident: true
        case .mira: genre == .house || genre == .disco
        case .relay: genre == .ukGarage || genre == .brokenBeat
        case .juno: genre == .disco || genre == .ukGarage
        case .echo: genre == .ambient || genre == .house
        case .sable: genre == .techno || genre == .brokenBeat
        }
    }
}

/// Additional rooms adjust capacity, opening costs and available service points. Each zone can open at most once per plan.
nonisolated enum RoomtoneZone: String, RoomtoneChoice {
    case terrace, lounge, secondRoom, sideBar

    var title: String {
        switch self {
        case .terrace: "Terrace"
        case .lounge: "Listening lounge"
        case .secondRoom: "Second room"
        case .sideBar: "Side bar"
        }
    }

    var detail: String {
        switch self {
        case .terrace: "Add 45 places outdoors. Opening cost $110."
        case .lounge: "Add 35 quieter places for a break. Opening cost $85."
        case .secondRoom: "Add a 75-place satellite floor. Opening cost $180."
        case .sideBar: "Add 20 places and a faster service station. Opening cost $120."
        }
    }

    var places: Int {
        switch self {
        case .terrace: 45
        case .lounge: 35
        case .secondRoom: 75
        case .sideBar: 20
        }
    }

    var openingCost: Int {
        switch self {
        case .terrace: 110
        case .lounge: 85
        case .secondRoom: 180
        case .sideBar: 120
        }
    }
}

/// Per-bartender throughput and modeled contribution per drink for each service style.
nonisolated enum RoomtoneBar: String, RoomtoneChoice {
    case shortList, highballs, zeroProof, fullMenu

    var title: String {
        switch self {
        case .shortList: "Short list"
        case .highballs: "Highball counter"
        case .zeroProof: "Zero-proof bar"
        case .fullMenu: "Full menu"
        }
    }

    var detail: String {
        switch self {
        case .shortList: "A compact menu at 35 serves per bartender per hour."
        case .highballs: "Built-to-order classics at 29 serves per bartender per hour."
        case .zeroProof: "A fresh alcohol-free menu at 32 serves per bartender per hour."
        case .fullMenu: "A longer cocktail list at 21 serves per bartender per hour."
        }
    }

    var hourlyServes: Int {
        switch self {
        case .shortList: 35
        case .highballs: 29
        case .zeroProof: 32
        case .fullMenu: 21
        }
    }

    var grossPerServe: Int {
        switch self {
        case .shortList: 7
        case .highballs: 9
        case .zeroProof: 6
        case .fullMenu: 12
        }
    }
}

/// Maps a fraction of the shift to an unnormalized arrival weight. The projection normalizes all weights together to preserve turnout.
nonisolated enum RoomtoneArrival: String, RoomtoneChoice {
    case rolling, earlyRush, headliner, lateWave

    var title: String {
        switch self {
        case .rolling: "Rolling arrivals"
        case .earlyRush: "Doors rush"
        case .headliner: "Headliner wave"
        case .lateWave: "Late arrivals"
        }
    }

    var detail: String {
        switch self {
        case .rolling: "A gradual build with guests arriving throughout the night."
        case .earlyRush: "A large share of the guest list arrives in the opening hour."
        case .headliner: "Arrivals bunch around the middle of the bill."
        case .lateWave: "The busiest arrival window falls in the final third."
        }
    }

    func intensity(at fraction: Double) -> Double {
        let center: Double
        let width: Double
        switch self {
        case .rolling: (center, width) = (0.36, 0.30)
        case .earlyRush: (center, width) = (0.12, 0.13)
        case .headliner: (center, width) = (0.47, 0.12)
        case .lateWave: (center, width) = (0.68, 0.15)
        }
        let offset = (fraction - center) / width
        return 0.14 + exp(-0.5 * offset * offset)
    }
}

/// Resident roster used by the booking editor, cue presets and program-fit calculation.
nonisolated enum RoomtoneDJ: String, RoomtoneChoice {
    case orbit, tess, moss, drift, vela, transit

    var title: String {
        switch self {
        case .orbit: "Orbit Line"
        case .tess: "Tess Coil"
        case .moss: "Low Moss"
        case .drift: "Drift Index"
        case .vela: "Vela Arc"
        case .transit: "Transit Deck"
        }
    }

    var detail: String {
        switch self {
        case .orbit: "House specialist with a slow-building warm-up. Booking $240."
        case .tess: "Disco selector for vocal edits and late-floor singalongs. Booking $260."
        case .moss: "Ambient resident with a textured listening set. Booking $200."
        case .drift: "Broken-beat resident for an off-grid opening set. Booking $230."
        case .vela: "Dub techno specialist for extended blends. Booking $270."
        case .transit: "UK garage selector for the peak-time handover. Booking $280."
        }
    }

    var specialty: RoomtoneMusic {
        switch self {
        case .orbit: .house
        case .tess: .disco
        case .moss: .ambient
        case .drift: .brokenBeat
        case .vela: .techno
        case .transit: .ukGarage
        }
    }

    var fee: Int {
        switch self {
        case .orbit: 240
        case .tess: 260
        case .moss: 200
        case .drift: 230
        case .vela: 270
        case .transit: 280
        }
    }
}

/// Lighting treatment determines both the diagram palette and setup expense.
nonisolated enum RoomtoneLighting: String, RoomtoneChoice {
    case amber, prism, wash, stripes, dusk

    var title: String {
        switch self {
        case .amber: "Amber glow"
        case .prism: "Prism canopy"
        case .wash: "Soft wash"
        case .stripes: "Strip lights"
        case .dusk: "Dusk lanterns"
        }
    }

    var detail: String {
        switch self {
        case .amber: "Warm side lighting traces the dance floor. Setup $40."
        case .prism: "Suspended reflectors scatter color above the booth. Setup $95."
        case .wash: "Broad pools of diffuse light suit quieter sets. Setup $35."
        case .stripes: "Repeating light bars emphasize rhythmic sets. Setup $75."
        case .dusk: "Low lanterns give the room a softer silhouette. Setup $55."
        }
    }

    var setupCost: Int {
        switch self {
        case .amber: 40
        case .prism: 95
        case .wash: 35
        case .stripes: 75
        case .dusk: 55
        }
    }
}
