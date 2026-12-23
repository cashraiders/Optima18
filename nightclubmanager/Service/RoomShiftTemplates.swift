import Foundation

/// A date-free server bill. Importing it changes the shift setup but preserves the user's calendar day.
nonisolated struct RoomShiftTemplate: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let openingHour: Int
    let durationHours: Int
    let expectedGuests: Int
    let theme: RoomtoneTheme
    let floor: RoomtoneFloor
    let lighting: RoomtoneLighting
    let music: RoomtoneMusic
    let dj: RoomtoneDJ
    let artist: RoomtoneArtist
    let zones: [RoomtoneZone]
    let doorCrew: Int
    let barCrew: Int
    let floorCrew: Int
    let bar: RoomtoneBar
    let stock: Int
    let arrival: RoomtoneArrival

    func rehearsal(on date: Date) -> RoomtonePlan {
        RoomtonePlan(title: title, eventDate: date, openingHour: openingHour, durationHours: durationHours,
                     expectedGuests: expectedGuests, theme: theme, floor: floor, lighting: lighting,
                     music: music, dj: dj, artist: artist, zones: Set(zones), doorCrew: doorCrew,
                     barCrew: barCrew, floorCrew: floorCrew, bar: bar, stock: stock, arrival: arrival)
    }

    /// Reject out-of-range values before they can appear in the preview or affect a saved plan.
    func validateTemplate() throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        let proposed = rehearsal(on: Date(timeIntervalSinceReferenceDate: 0))
        guard (1...48).contains(id.utf8.count),
              id.unicodeScalars.allSatisfy(allowed.contains),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.rangeOfCharacter(from: .controlCharacters) == nil,
              Set(zones).count == zones.count, proposed.isValidForDesk else { throw RoomCueIssue.format }
    }

    /// The bundled copy comes from the same size-and-stock calculation as the public API.
    static let houseBills: [RoomShiftTemplate] = {
        guard let location = Bundle.main.url(forResource: "HouseShifts", withExtension: "json"),
              let data = try? Data(contentsOf: location),
              let bills = try? JSONDecoder().decode([RoomShiftTemplate].self, from: data)
        else { return [] }
        return bills
    }()
}

/// One versioned response keeps staff presets and cue content consistent across a reconnect.
nonisolated struct RoomShiftCatalog: Codable, Sendable, Equatable {
    let version: Int
    let deck: RoomCueDeck
    let templates: [RoomShiftTemplate]

    func validateCatalog() throws {
        try deck.validate()
        guard version == 2, (1...32).contains(templates.count),
              Set(templates.map(\.id)).count == templates.count else { throw RoomCueIssue.format }
        try templates.forEach { try $0.validateTemplate() }
    }

    static func decodeCatalog(_ data: Data) throws -> Self {
        guard let result = try? JSONDecoder().decode(Self.self, from: data) else { throw RoomCueIssue.format }
        try result.validateCatalog()
        return result
    }
}
