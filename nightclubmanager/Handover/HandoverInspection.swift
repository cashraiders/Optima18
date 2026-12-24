import SwiftUI

/// A fast round is limited to ready assets that have reached their next planned
/// inspection. Exceptions need their own service entry and condition review.
nonisolated struct HandoverInspection {
    let time: Int
    var ids = Set<UUID>()
    var note = ""

    func eligible(in workshop: HandoverWorkshop, team: CrewRole?) -> [HandoverAsset] {
        workshop.filtered(.due, text: "", now: time).filter {
            $0.condition == .ready && $0.visits.count < 24 && (team == nil || $0.role == team)
        }
    }

    func exceptions(in workshop: HandoverWorkshop) -> [HandoverAsset] {
        workshop.filtered(.due, text: "", now: time).filter {
            $0.condition != .ready || $0.visits.count >= 24
        }
    }

    mutating func toggle(_ id: UUID) {
        if ids.contains(id) { ids.remove(id) }
        else { ids.insert(id) }
    }

    func nextRounds(in workshop: HandoverWorkshop) -> [Int:[HandoverAsset]] {
        let selection = workshop.assets.filter { ids.contains($0.id) }
        return Dictionary(grouping: selection) { time + $0.interval }
    }

    func record(in workshop: HandoverWorkshop) throws -> HandoverWorkshop {
        let available = Set(eligible(in: workshop, team: nil).map(\.id))
        guard !ids.isEmpty && ids.isSubset(of: available) else {
            throw HandoverFault("Choose ready assets still due for a check.")
        }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = workshop
        for index in result.assets.indices where ids.contains(result.assets[index].id) {
            let entry = HandoverService(time: time, note: trimmed)
            result.assets[index].visits.append(entry)
        }
        try result.validate()
        return result
    }
}

struct HandoverInspectionDesk: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State var inspection: HandoverInspection
    @State private var team: CrewRole?
    @State private var message: String?
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            instructions()
            choices(inspection.eligible(in: book.workshop, team: team))
            exceptions(inspection.exceptions(in: book.workshop))
            if !inspection.ids.isEmpty {
                savePanel()
                followUps()
            }
        }
        .handoverPage("Inspection round").handoverWarning($message)
        .confirmationDialog("Record \(inspection.ids.count) inspections?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Log inspections", action: commit)
        } message: { Text("Each selected asset gets a ready status and the same inspection note.") }
    }

    private func instructions() -> some View {
        Section {
            LabeledContent("Round time", value: clock.label(inspection.time))
            handoverRoleFilter($team)
            if !inspection.ids.isEmpty { Button("Clear selection") { inspection.ids.removeAll() } }
        } footer: {
            Text("Select each ready asset you checked. Record repairs, spending and condition changes from the asset itself.")
        }.listRowBackground(RoomInk.night)
    }

    private func choices(_ items: [HandoverAsset]) -> some View {
        Section("Due for inspection · \(items.count)") {
            if items.isEmpty { Text("No ready assets due for this team.").foregroundStyle(RoomInk.muted) }
            ForEach(items) { item in
                let selected = inspection.ids.contains(item.id)
                Button { inspection.toggle(item.id) } label: {
                    handoverLabel(item.tag + " · " + item.name, "Due " + clock.label(item.nextDue),
                                  symbol: selected ? "checkmark.circle.fill" : "circle")
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func exceptions(_ items: [HandoverAsset]) -> some View {
        if !items.isEmpty {
            Section("Separate review · all teams") {
                ForEach(items) { item in
                    NavigationLink { HandoverAssetDetail(clock: clock, book: $book, id: item.id) } label: {
                        handoverLabel(item.tag + " · " + item.name, item.visits.count == 24 ? "Service log full" : item.condition.rawValue,
                                      symbol: "wrench.and.screwdriver")
                    }
                }
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func savePanel() -> some View {
        Section {
            TextField("Inspection note", text: $inspection.note, axis: .vertical)
            Button("Log \(inspection.ids.count) inspections") { confirming = true }
        } footer: { Text("Selection includes all teams. Complete any checklist entries separately.") }
            .listRowBackground(RoomInk.surface)
    }

    private func followUps() -> some View {
        let next = inspection.nextRounds(in: book.workshop)
        return Section("Next checks after recording") {
            ForEach(next.keys.sorted(), id: \.self) { time in
                let names = (next[time] ?? []).map(\.tag).joined(separator: ", ")
                LabeledContent(time <= clock.span.upperBound ? clock.label(time) : "After shift", value: names)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func commit() {
        do {
            book.workshop = try inspection.record(in: book.workshop)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
