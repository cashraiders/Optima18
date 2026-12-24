import SwiftUI

/// Stable inventory tags allow a later plan refresh to suggest just the newly
/// needed equipment. A tag in the register always wins over a suggestion.
nonisolated struct HandoverKit {
    let plan: RoomtonePlan

    func candidates(for role: CrewRole) -> [HandoverAsset] {
        switch role {
        case .door: entryKit()
        case .bar: barKit()
        case .floor: roomKit()
        }
    }

    private func entryKit() -> [HandoverAsset] {
        var items = (1...plan.doorCrew).map {
            HandoverAsset(name: "Entry scanner", tag: "SCAN-\($0)", role: .door, inspection: -4, interval: 8)
        }
        if plan.expectedGuests > 250 {
            items.append(.init(name: "Queue counter", tag: "DOOR-COUNT", role: .door, inspection: -2, interval: 4))
        }
        return items
    }

    private func barKit() -> [HandoverAsset] {
        var items = (1...plan.barCrew).map {
            HandoverAsset(name: "Payment terminal", tag: "POS-\($0)", role: .bar, inspection: -3, interval: 12)
        }
        items.append(.init(name: "Main bar cooler", tag: "BAR-COOL", role: .bar, inspection: -5, interval: 8))
        if plan.zones.contains(.sideBar) {
            items.append(.init(name: "Side bar cooler", tag: "SIDE-COOL", role: .bar, inspection: -5, interval: 8))
        }
        return items
    }

    private func roomKit() -> [HandoverAsset] {
        var items = [
            HandoverAsset(name: "Booth mixer", tag: "MIX-1", inspection: -6, interval: 12),
            HandoverAsset(name: "Lighting desk", tag: "LIGHT-1", inspection: -5, interval: 8)
        ]
        for number in 1...plan.floorCrew {
            items.append(.init(name: "Floor radio", tag: "RADIO-\(number)", inspection: -3, interval: 8))
        }
        for zone in RoomtoneZone.allCases where plan.zones.contains(zone) && zone != .sideBar {
            items.append(.init(name: zone.title + " speaker", tag: "PA-" + zone.rawValue.uppercased(), inspection: -4, interval: 12))
        }
        return items
    }

    func additions(to workshop: HandoverWorkshop, teams: Set<CrewRole>) -> [HandoverAsset] {
        let tags = Set(workshop.assets.map { $0.tag.lowercased() })
        return CrewRole.allCases.filter(teams.contains).flatMap(candidates).filter { !tags.contains($0.tag.lowercased()) }
    }

    func installing(in book: HandoverBook, teams: Set<CrewRole>, checks: Bool) throws -> HandoverBook {
        let items = additions(to: book.workshop, teams: teams)
        guard !items.isEmpty else { throw HandoverFault("Choose a team with new equipment.") }
        var result = book
        result.workshop.assets += items
        if checks {
            let kit = HandoverWorkshop(assets: items)
            result.checks = try kit.nextChecks(board: book.checks, through: HandoverClock(plan: plan).span.upperBound)
        }
        try result.validate(for: plan)
        return result
    }
}

struct HandoverKitPicker: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var teams = Set(CrewRole.allCases)
    @State private var checks = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss
    private var kit: HandoverKit { HandoverKit(plan: clock.plan) }

    var body: some View {
        let items = kit.additions(to: book.workshop, teams: teams)
        List {
            groups()
            options(items.count)
            preview(items)
        }.handoverPage("Equipment from plan").handoverWarning($message)
    }

    private func groups() -> some View {
        Section {
            ForEach(CrewRole.allCases, id: \.self) { role in
                let count = kit.additions(to: book.workshop, teams: [role]).count
                let selected = teams.contains(role) && count > 0
                Button { toggle(role) } label: {
                    HStack {
                        Label(role.rawValue, systemImage: selected ? "checkmark.circle.fill" : "circle")
                        Spacer()
                        Text("+\(count)").monospacedDigit()
                    }
                }.accessibilityAddTraits(selected ? .isSelected : []).disabled(count == 0)
            }
        } header: { Text("Select teams") } footer: {
            Text("Recommendations use planned crew counts, extra rooms and guest volume. Existing tags are skipped.")
        }.listRowBackground(RoomInk.surface)
    }

    private func toggle(_ role: CrewRole) {
        if teams.contains(role) { teams.remove(role) }
        else { teams.insert(role) }
    }

    private func options(_ count: Int) -> some View {
        Section {
            Toggle("Schedule first checks", isOn: $checks)
            Button("Add \(count) assets", action: install).disabled(count == 0)
        } footer: {
            Text("New equipment starts ready. Scheduled checks appear unassigned on the board.")
        }.listRowBackground(RoomInk.surface)
    }

    private func preview(_ items: [HandoverAsset]) -> some View {
        Section("New equipment") {
            ForEach(items, id: \.tag) { item in
                handoverLabel(item.name + " · " + item.tag,
                              "First check \(clock.label(item.inspection)) · every \(item.interval * 15) min",
                              symbol: item.role.symbol, accent: RoomInk.teal)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func install() {
        do {
            book = try kit.installing(in: book, teams: teams, checks: checks)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
