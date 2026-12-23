import Foundation

/// Editable inputs for one shift. The same value is used by department drafts,
/// the working desk, the rehearsal engine and the document bridge.
nonisolated struct RoomtonePlan: Codable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case title, eventDate, openingHour, durationHours, expectedGuests
        case theme, floor, lighting, music, dj, artist, zones
        case doorCrew, barCrew, floorCrew, bar, stock, arrival
    }

    var title = "Afterhours Assembly"
    var eventDate = Calendar.current.startOfDay(for: Date())
    var openingHour = 22
    var durationHours = 6
    var expectedGuests = 320
    var theme: RoomtoneTheme = .afterhours
    var floor: RoomtoneFloor = .rings
    var lighting: RoomtoneLighting = .amber
    var music: RoomtoneMusic = .house
    var dj: RoomtoneDJ = .orbit
    var artist: RoomtoneArtist = .resident
    var zones: Set<RoomtoneZone> = [.lounge]
    var doorCrew = 3
    var barCrew = 3
    var floorCrew = 3
    var bar: RoomtoneBar = .shortList
    var stock = 480
    var arrival: RoomtoneArrival = .rolling

    /// The venue timeline uses 15-minute slots, including soundchecks
    /// before doors and all service, performance and admission times.
    func clock(at quarter: Int) -> String {
        let local = ((openingHour * 4 + quarter) % 96 + 96) % 96
        return String(format: "%02d:%02d", local / 4, local % 4 * 15)
    }

    var isValidForDesk: Bool {
        var normalized = self
        normalized.normalizeWorkspace()
        return normalized == self
    }

    /// Local editors clamp stepper input. The transfer service compares a
    /// normalized copy to the file before committing any change.
    mutating func normalizeWorkspace() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.components(separatedBy: .controlCharacters).joined(separator: " ")
        title = String(cleaned.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty || title.utf8.count > 1024 { title = "Untitled session" }
        if !(-62_135_596_800..<253_402_300_800).contains(eventDate.timeIntervalSince1970) {
            eventDate = Calendar.current.startOfDay(for: Date())
        }
        openingHour = min(23, max(0, openingHour))
        durationHours = min(10, max(3, durationHours))
        expectedGuests = min(1200, max(40, expectedGuests))
        doorCrew = min(10, max(1, doorCrew))
        barCrew = min(12, max(1, barCrew))
        floorCrew = min(12, max(1, floorCrew))
        stock = min(3000, max(40, stock))
    }
}

/// Hourly totals for arrivals, admissions and serves. Occupancy and queue
/// represent interval peaks, while satisfaction is weighted by guest count.
nonisolated struct RoomtoneHour: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let clock: String
    let arrivals: Int
    let admitted: Int
    let occupancy: Int
    let queue: Int
    let serves: Int
    let satisfaction: Int
}

/// Reproducible summary of one modeled shift, with the original hourly series.
nonisolated struct RoomtoneForecast: Codable, Equatable, Sendable {
    let maxQueue: Int
    let waitMinutes: Int
    let satisfaction: Int
    let peakOccupancy: Int
    let capacity: Int
    let barServes: Int
    let net: Int
    let hours: [RoomtoneHour]
    let notes: [String]
}

/// A frozen forecast and the exact plan that produced it.
nonisolated struct RoomtoneRun: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let plan: RoomtonePlan
    let forecast: RoomtoneForecast
}
