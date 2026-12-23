import Foundation

/// A document contains the working setup only. Run history, undo state and host
/// settings are local and never cross the export boundary.
nonisolated enum RoomtonePlanTransfer {
    static let byteLimit = 64 * 1024
    private static let format = "roomtone.shift"
    private static let version = 1

    private struct ShiftDocument: Codable {
        let format: String
        let version: Int
        let plan: RoomtonePlan
    }

    /// The venue date is a civil day. A file opened across time zones must keep
    /// the advertised day of the event, even when local midnight moves in UTC.
    private static func venueDayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }

    static func encode(_ plan: RoomtonePlan) throws -> Data {
        guard plan.isValidForDesk else { throw RoomtoneTransferIssue.values }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .formatted(venueDayFormatter())
        let document = ShiftDocument(format: format, version: version, plan: plan)
        let data = try encoder.encode(document)
        guard data.count <= byteLimit else { throw RoomtoneTransferIssue.length }
        return data
    }

    /// Imported values are rejected as a unit. Unlike interactive input, a file
    /// must never silently clip attendance, crew or stock to an editor limit.
    static func decode(_ data: Data) throws -> RoomtonePlan {
        guard data.count <= byteLimit else { throw RoomtoneTransferIssue.length }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["format", "version", "plan"],
              object["format"] as? String == format,
              let rawPlan = object["plan"] as? [String: Any],
              Set(rawPlan.keys) == Set(RoomtonePlan.CodingKeys.allCases.map(\.stringValue)),
              let rawZones = rawPlan["zones"] as? [String],
              Set(rawZones).count == rawZones.count else { throw RoomtoneTransferIssue.format }
        let decoder = JSONDecoder()
        let formatter = venueDayFormatter()
        decoder.dateDecodingStrategy = .formatted(formatter)
        guard let document = try? decoder.decode(ShiftDocument.self, from: data),
              rawPlan["eventDate"] as? String == formatter.string(from: document.plan.eventDate)
        else { throw RoomtoneTransferIssue.format }
        guard document.version == version else { throw RoomtoneTransferIssue.version }
        guard document.plan.isValidForDesk else { throw RoomtoneTransferIssue.values }
        return document.plan
    }
}

/// Each failure is actionable from the document picker without exposing file paths.
nonisolated enum RoomtoneTransferIssue: LocalizedError, Equatable {
    case length, format, version, values

    var errorDescription: String? {
        switch self {
        case .length: "Choose a Roomtone plan no larger than 64 KB."
        case .format: "Choose a complete Roomtone plan exported as JSON."
        case .version: "This plan uses a different file version. Export it with this version of Roomtone."
        case .values: "Check the night name, date, crew, guest count and stock in the source plan."
        }
    }
}
