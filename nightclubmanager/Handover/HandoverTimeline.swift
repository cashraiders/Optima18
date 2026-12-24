import Foundation

nonisolated enum HandoverSource: String, CaseIterable {
    case check = "Checks", ticket = "Issues", asset = "Equipment", property = "Lost & found"
}

nonisolated struct HandoverEvent: Identifiable {
    let source: HandoverSource
    let target: UUID
    let time: Int
    let title: String
    let caption: String
    let role: CrewRole
    let id: String
    init(_ source: HandoverSource, _ target: UUID, _ time: Int, _ title: String, _ caption: String, _ role: CrewRole, key: String) {
        self.source = source
        self.target = target
        self.time = time
        self.title = title
        self.caption = caption
        self.role = role
        id = source.rawValue + target.uuidString + key
    }
}

extension HandoverBook {
    nonisolated func timeline(source: HandoverSource?, role: CrewRole?) -> [Int:[HandoverEvent]] {
        var events = [HandoverEvent]()
        if source == nil || source == .check { events += checklistEvents() }
        if source == nil || source == .ticket { events += issueEvents() }
        if source == nil || source == .asset { events += equipmentEvents() }
        if source == nil || source == .property { events += propertyEvents() }
        return Dictionary(grouping: events.filter { role == nil || $0.role == role }, by: \.time)
    }

    private nonisolated func checklistEvents() -> [HandoverEvent] {
        checks.tasks.map { item in
            let caption = item.completed == nil ? item.owner + " · planned" : item.owner + " · done"
            return HandoverEvent(.check, item.id, item.completed ?? item.start, item.title, caption, item.role, key: "call")
        }
    }

    private nonisolated func issueEvents() -> [HandoverEvent] {
        log.tickets.flatMap { item in
            var events = item.entries.map { entry in
                HandoverEvent(.ticket, item.id, entry.time, item.title, entry.state.rawValue, item.role, key: entry.id.uuidString)
            }
            if let review = item.review {
                events.append(HandoverEvent(.ticket, item.id, review, item.title, "Follow-up", item.role, key: "review"))
            }
            return events
        }
    }

    private nonisolated func equipmentEvents() -> [HandoverEvent] {
        workshop.assets.flatMap { item in
            item.visits.map { visit in
                HandoverEvent(.asset, item.id, visit.time, item.name, visit.condition.rawValue, item.role, key: visit.id.uuidString)
            }
        }
    }

    private nonisolated func propertyEvents() -> [HandoverEvent] {
        property.records.flatMap { item in
            let title = item.item.rawValue + " · " + item.reference
            var events = [HandoverEvent(.property, item.id, item.time, title, item.kind.rawValue, item.area, key: "arrival")]
            if let closed = item.closed {
                events.append(HandoverEvent(.property, item.id, closed, title, item.state, item.area, key: "closed"))
            }
            return events
        }
    }
}
