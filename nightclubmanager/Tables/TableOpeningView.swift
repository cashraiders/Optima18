import SwiftUI

struct TableOpeningView: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var profile = TableSearchProfile()
    @State private var order = TableOpeningOrder.start
    @State private var exact = false

    var body: some View {
        let scan = TableOpportunities(book: book, plan: plan, profile: profile)
        List {
            search()
            if scan.gaps.isEmpty { noResults() }
            else {
                totals(scan)
                results(scan)
                share(scan)
            }
        }
        .tablePage("Find openings")
    }

    private func search() -> some View {
        Section("Party profile") {
            Stepper("Group · \(profile.size)", value: $profile.size, in: 1...24)
            Stepper("Stay · \(profile.duration * 15) min", value: $profile.duration, in: 1...(plan.durationHours * 4))
            Stepper("From \(plan.clock(at: profile.from))", value: $profile.from, in: 0...(plan.durationHours * 4 - 1))
            advancedFilters()
        }.listRowBackground(RoomInk.surface)
    }

    private func advancedFilters() -> some View {
        DisclosureGroup("Room, access & budget") {
            Picker("Room", selection: $profile.room) {
                Text("Any room").tag(TableRoom?.none)
                ForEach(TableRoom.openRooms(plan), id: \.self) { room in Text(room.name).tag(Optional(room)) }
            }
            Toggle("Step-free access", isOn: $profile.stepFree)
            Toggle("Limit minimum spend", isOn: $profile.capped)
            if profile.capped {
                Stepper("Up to \(shiftMoney(profile.budget))", value: $profile.budget, in: 0...10_000, step: 25)
            }
        }
    }

    private func noResults() -> some View {
        Section {
            Text("No openings for this party profile.").font(.headline)
            if profile.from + profile.duration > plan.durationHours * 4 {
                Button("Move to latest possible start") { profile.from = plan.durationHours * 4 - profile.duration }
            }
            Button("Search for one guest from doors") {
                profile = TableSearchProfile(size: 1, duration: 1)
                exact = false
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func totals(_ scan: TableOpportunities) -> some View {
        Section {
            Text(scan.potential()).font(.roomDisplay(28))
            Text(scan.summary()).foregroundStyle(RoomInk.muted)
            if let peak = scan.widestChoice() { peakButton(peak) }
        } header: {
            Text("All openings from \(plan.clock(at: profile.from))")
        } footer: {
            Text("Potential assumes every available turn is booked at the current minimum. Each table’s reset is included.")
        }.listRowBackground(RoomInk.night)
    }

    private func peakButton(_ peak: (slot: Int, count: Int)) -> some View {
        Button {
            profile.from = peak.slot
            exact = true
        } label: {
            Label("Most choice · \(peak.count) tables at \(plan.clock(at: peak.slot))", systemImage: "clock")
        }
    }

    private func results(_ scan: TableOpportunities) -> some View {
        let filtered = scan.sorted(by: order).filter { !exact || $0.window.lowerBound == profile.from }
        return Section("Browse openings") {
            Toggle("Only starts at \(plan.clock(at: profile.from))", isOn: $exact)
            Picker("Sort", selection: $order) {
                ForEach(TableOpeningOrder.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }
            if filtered.isEmpty { Button("Show later starts") { exact = false } }
            ForEach(filtered) { item in openingRow(item) }
        }.listRowBackground(RoomInk.surface)
    }

    private func openingRow(_ item: TableOpening) -> some View {
        NavigationLink {
            TableOpeningDetail(plan: plan, book: $book, opening: item, start: item.window.lowerBound)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.station.name).font(.headline)
                Text(item.options(plan)).foregroundStyle(RoomInk.teal)
                Text("\(item.station.seats) seats · \(item.turns) turns · \(shiftMoney(item.station.minimum)) each")
                    .foregroundStyle(RoomInk.muted).font(.footnote)
            }.padding(.vertical, 4)
        }
    }

    private func share(_ scan: TableOpportunities) -> some View {
        Section {
            ShareLink(item: scan.shiftBrief()) { Label("Share all suggested turns", systemImage: "square.and.arrow.up") }
        } footer: {
            Text("The list contains every opening from the selected time. It omits existing party labels.")
        }.listRowBackground(RoomInk.surface)
    }
}

private struct TableOpeningDetail: View {
    let plan: RoomtonePlan
    @Binding var book: TableBook
    let opening: TableOpening
    @State var start: Int
    @State private var draft: TableDraft?
    @State private var warning: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            terms()
            suggestedTurns()
            reservation()
        }
        .tablePage(opening.station.name)
        .sheet(item: $draft) { item in
            NavigationStack { TableRequestEditor(plan: plan, book: $book, draft: item) }
        }
        .onChange(of: book) { dismiss() }
        .opsWarning($warning)
    }

    private func terms() -> some View {
        Section {
            Text(opening.profile.description(plan)).font(.headline)
            Text(opening.station.features()).foregroundStyle(RoomInk.muted)
            LabeledContent("Potential", value: shiftMoney(opening.potential))
        }.listRowBackground(RoomInk.night)
    }

    private func suggestedTurns() -> some View {
        Section {
            ForEach(opening.packedStarts(), id: \.self) { slot in
                Button { start = slot } label: {
                    Label(window(at: slot), systemImage: slot == start ? "checkmark.circle.fill" : "circle")
                }.accessibilityAddTraits(slot == start ? .isSelected : [])
            }
        } header: {
            Text("Suggested turns")
        } footer: {
            Text("\(opening.unusedMinutes()) min left after visits and internal resets. Choose any start below to book one party.")
        }.listRowBackground(RoomInk.surface)
    }

    private func window(at slot: Int) -> String {
        TableText.window(plan, start: slot, end: slot + opening.profile.duration)
    }

    private func reservation() -> some View {
        Section("Selected turn") {
            Stepper(window(at: start), value: $start, in: opening.window.lowerBound...opening.latest)
            Button("Create reservation", action: reserve).disabled(book.parties.count >= 128)
        }.listRowBackground(RoomInk.surface)
    }

    private func reserve() {
        do {
            let request = try opening.request(at: start, in: book, plan: plan)
            draft = TableDraft(request: request, stationID: opening.station.id)
        } catch { warning = error.localizedDescription }
    }
}
