import Foundation

nonisolated enum NightFileIssue: LocalizedError {
    case invalid, version, tooLarge, missing, stale, busy, duplicate, duration, closed, limit

    var errorDescription: String? {
        switch self {
        case .invalid: "Check the night file and its details. Choose a valid Roomtone night export."
        case .version: "This night was saved with a different file version."
        case .tooLarge: "A night file can hold up to 4 MB. Export fewer departments or remove old entries."
        case .missing: "The night is no longer available. Reopen the file shelf."
        case .stale: "This file changed since you opened it. Return to the shelf and reload."
        case .busy: "Wait for the file shelf to finish loading."
        case .duplicate: "A file with this identifier already exists. Import a fresh copy."
        case .duration: "Changing shift length would move records outside the night. Create a new file from the desk."
        case .closed: "Reopen the archived night before editing it."
        case .limit: "Keep up to 64 night files. Export and delete an older file to free a slot."
        }
    }
}

nonisolated enum NightDepartment: String, CaseIterable, Identifiable, Codable, Sendable {
    case tables = "Table service", finance = "Financial desk", handover = "Shift handover"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .tables: "chair.lounge"
        case .finance: "banknote"
        case .handover: "checklist"
        }
    }

    func summary(in file: NightFile) -> String {
        switch self {
        case .tables: file.tables.summary()
        case .finance: file.finance.summary()
        case .handover: file.handover.summary()
        }
    }

    func hasRecords(in file: NightFile) -> Bool {
        switch self {
        case .tables: file.tables != TableBook()
        case .finance: file.finance != FinanceBook()
        case .handover: file.handover != HandoverBook()
        }
    }
}

nonisolated struct NightFile: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var plan: RoomtonePlan
    var notes = ""
    var pinned = false
    var archived = false
    var tables = TableBook()
    var finance = FinanceBook()
    var handover = HandoverBook()

    init(plan: RoomtonePlan, id: UUID = UUID()) {
        self.id = id
        self.plan = plan
    }

    func validate() throws {
        guard plan.isValidForDesk, notes.count <= 1200, notes.utf8.count <= 8192,
              !(pinned && archived) else { throw NightFileIssue.invalid }
        try tables.validate(for: plan)
        try finance.validate()
        guard finance.ledger.allSatisfy({ $0.hour == 10 || $0.hour < plan.durationHours }) else {
            throw FinanceError("A journal entry falls after the end of this night.")
        }
        try handover.validate(for: plan)
    }

    mutating func updatePlan(_ newPlan: RoomtonePlan) throws {
        guard newPlan.durationHours == plan.durationHours else { throw NightFileIssue.duration }
        guard newPlan.isValidForDesk else { throw NightFileIssue.invalid }
        plan = newPlan
    }

    mutating func clear(_ section: NightDepartment) {
        switch section {
        case .tables: tables = .init()
        case .finance: finance = .init()
        case .handover: handover = .init()
        }
    }

    /// A transfer always gets its own identity so even importing the same
    /// export twice cannot overwrite the original or its edit history.
    func copy(including selection: Set<NightDepartment>, withNotes: Bool) -> Self {
        var next = NightFile(plan: plan)
        if selection.contains(.tables) { next.tables = tables }
        if selection.contains(.finance) { next.finance = finance }
        if selection.contains(.handover) { next.handover = handover }
        if withNotes { next.notes = notes }
        return next
    }

    func brief(includeNotes: Bool) -> String {
        let outlook = RoomtoneProjection.calculate(plan)
        var lines = [
            plan.title, plan.eventDate.formatted(RoomClock.eventDay),
            "\(plan.clock(at: 0)) – \(plan.clock(at: plan.durationHours * 4)) · \(plan.expectedGuests) expected",
            "Desk forecast · \(outlook.peakOccupancy) peak · \(outlook.waitMinutes) min wait · \(outlook.barServes) serves"
        ]
        for department in NightDepartment.allCases where department.hasRecords(in: self) {
            lines.append("\(department.rawValue) · \(department.summary(in: self))")
        }
        if includeNotes && !notes.isEmpty { lines.append(notes) }
        return lines.joined(separator: "\n")
    }
}

nonisolated enum NightDocument {
    static let maximum = 4 * 1024 * 1024
    private struct Header: Codable {
        let format: String
        let version: Int

        func check() throws {
            guard format == "roomtone.night" else { throw NightFileIssue.invalid }
            guard version == 1 else { throw NightFileIssue.version }
        }
    }
    private struct Payload: Codable {
        let format: String
        let version: Int
        let file: NightFile
    }

    static func encode(_ file: NightFile) throws -> Data {
        try file.validate()
        let bytes = try JSONEncoder().encode(Payload(format: "roomtone.night", version: 1, file: file))
        guard bytes.count <= maximum else { throw NightFileIssue.tooLarge }
        return bytes
    }

    static func decode(_ data: Data) throws -> NightFile {
        guard data.count <= maximum else { throw NightFileIssue.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw NightFileIssue.invalid }
        try header.check()
        guard let payload = try? decoder.decode(Payload.self, from: data) else { throw NightFileIssue.invalid }
        try payload.file.validate()
        return payload.file
    }

    static func load(_ url: URL) throws -> NightFile {
        try decode(RoomtoneFileReader.read(url, limit: maximum + 1))
    }

    @concurrent static func readSelection(_ url: URL) async throws -> NightFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try load(url)
        try Task.checkCancellation()
        return file
    }
}
