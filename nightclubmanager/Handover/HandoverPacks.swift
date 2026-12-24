import Foundation

nonisolated enum HandoverPack: String, CaseIterable {
    case setup = "Before doors", service = "Peak service", close = "Last calls", zones = "Extra rooms"

    func suggestions(_ plan: RoomtonePlan) -> [HandoverTask] {
        switch self {
        case .setup: preparation(plan)
        case .service: peakRounds(plan)
        case .close: finalRounds(plan)
        case .zones: roomChecks(plan)
        }
    }

    private func preparation(_ plan: RoomtonePlan) -> [HandoverTask] {
        let testing = HandoverTask(title: "Test each door scanner", note: "\(plan.doorCrew) door posts", priority: .urgent, start: -4)
        let bar = HandoverTask(title: "Count opening stock", note: "Plan for \(plan.stock) serves", role: .bar, start: -5, length: 2)
        return [
            testing, bar,
            HandoverTask(title: "Brief entry hosts", note: "\(plan.expectedGuests) guests · \(plan.arrival.title)", start: -2, after: testing.id),
            HandoverTask(title: "Set up \(plan.bar.title.lowercased())", role: .bar, start: -3, length: 2, after: bar.id),
            HandoverTask(title: "Walk \(plan.floor.title.lowercased()) with floor lead", role: .floor, start: -4),
            HandoverTask(title: "Check \(plan.lighting.title.lowercased()) cues", role: .floor, start: -3),
            HandoverTask(title: "Confirm booth call with \(plan.dj.title)", role: .floor, start: -2)
        ]
    }

    private func peakRounds(_ plan: RoomtonePlan) -> [HandoverTask] {
        let hours = RoomtoneProjection.calculate(plan).hours
        var suggestions = [HandoverTask]()
        if let rush = hours.max(by: { $0.arrivals < $1.arrivals }) {
            suggestions.append(HandoverTask(title: "Recheck queue cover", note: "Expect \(rush.arrivals) arrivals from \(rush.clock)",
                                            priority: .urgent, start: rush.id * 4 - 1))
        }
        if let busy = hours.max(by: { $0.serves < $1.serves }) {
            suggestions.append(HandoverTask(title: "Top up bar stations", note: "\(busy.serves) projected serves from \(busy.clock)",
                                            role: .bar, start: busy.id * 4 - 1))
        }
        if let full = hours.max(by: { $0.occupancy < $1.occupancy }) {
            suggestions.append(HandoverTask(title: "Check room split at peak", note: "Up to \(full.occupancy) on the floor",
                                            role: .floor, start: full.id * 4))
        }
        for hour in hours where hour.id.isMultiple(of: 2) {
            suggestions.append(HandoverTask(title: "Record guest feedback", role: .floor, priority: .low, start: hour.id * 4 + 2))
        }
        return suggestions
    }

    private func finalRounds(_ plan: RoomtonePlan) -> [HandoverTask] {
        let end = plan.durationHours * 4
        let till = HandoverTask(title: "Close till and count change", role: .bar, priority: .urgent, start: end, length: 2)
        let sweep = HandoverTask(title: "Sweep floor for lost property", role: .floor, start: end + 1)
        return [
            HandoverTask(title: "Call final orders", role: .bar, start: end - 2),
            HandoverTask(title: "Reconcile door count", start: end),
            till, sweep,
            HandoverTask(title: "Record stock variance", role: .bar, start: end + 2, after: till.id),
            HandoverTask(title: "Label and store found items", role: .floor, start: end + 2, after: sweep.id),
            HandoverTask(title: "Return radios and keys", start: end + 3)
        ]
    }

    private func roomChecks(_ plan: RoomtonePlan) -> [HandoverTask] {
        RoomtoneZone.allCases.filter { plan.zones.contains($0) }.flatMap { zone in
            let role: CrewRole = zone == .sideBar ? .bar : .floor
            let check = HandoverTask(title: "Prepare \(zone.title.lowercased())", note: "\(zone.places) additional places", role: role, start: -2)
            return [check, HandoverTask(title: "Clear \(zone.title.lowercased())", role: role, start: plan.durationHours * 4, after: check.id)]
        }
    }

    /// Keep a link to an earlier check when a partially installed pack is added.
    func additions(to board: HandoverBoard, plan: RoomtonePlan) -> [HandoverTask] {
        var mapped = [UUID: UUID]()
        var result = [HandoverTask]()
        for var item in suggestions(plan) {
            if let existing = board.tasks.first(where: { $0.title == item.title && $0.start == item.start && $0.role == item.role }) {
                mapped[item.id] = existing.id
            } else {
                if let id = item.after, let replacement = mapped[id] { item.after = replacement }
                result.append(item)
            }
        }
        return result
    }
}

extension HandoverBoard {
    nonisolated func adding(_ packs: Set<HandoverPack>, plan: RoomtonePlan, staff: Bool) throws -> Self {
        var draft = self
        for pack in HandoverPack.allCases where packs.contains(pack) {
            let items = pack.additions(to: draft, plan: plan)
            draft.tasks.append(contentsOf: items)
        }
        try draft.validate()
        return staff ? draft.allocating(plan, rebuild: false) : draft
    }
}
