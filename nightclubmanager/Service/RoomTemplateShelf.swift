import SwiftUI

/// The shift previews are local values, so the operator can review a complete setup offline.
struct RoomTemplateShelf: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var router: RoomtoneCoordinator
    @Environment(\.dismiss) private var dismiss
    let templates: [RoomShiftTemplate]
    @State private var selected: RoomShiftTemplate?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s16) {
                    RoomCaption(title: "Starting setups", color: RoomInk.darkOrange)
                    Text("Shift templates").font(.roomDisplay(36)).foregroundStyle(RoomInk.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose a bill to review its room, roster and stock. Each plan keeps the date on your desk.")
                        .font(.subheadline).foregroundStyle(RoomInk.muted)
                    ForEach(templates) { bill in
                        Button { selected = bill } label: { templateRow(bill) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.template." + bill.id)
                    }
                }
                .padding(RoomInk.gutter)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }
            .background(RoomPaper())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(item: $selected) { bill in
                RoomBookingPreview(original: bill) { chosen in
                    studio.editPlan { $0 = chosen.rehearsal(on: $0.eventDate) }
                    dismiss()
                    router.tab = .desk
                }
            }
        }
        .tint(RoomInk.darkOrange)
    }

    private func templateRow(_ bill: RoomShiftTemplate) -> some View {
        HStack(spacing: RoomSpace.s12) {
            VStack(alignment: .leading, spacing: RoomSpace.s7) {
                RoomCaption(title: bill.theme.title, color: RoomInk.teal)
                Text(bill.title).font(.headline).foregroundStyle(RoomInk.ink)
                Text("\(bill.expectedGuests) guests · \(bill.durationHours)h · \(bill.music.title)")
                    .font(.subheadline).foregroundStyle(RoomInk.muted)
            }
            Spacer(minLength: RoomSpace.s6)
            Image(systemName: "chevron.right").foregroundStyle(RoomInk.darkOrange)
        }
        .multilineTextAlignment(.leading)
        .padding(RoomSpace.s16)
        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
    }
}

private struct RoomBookingPreview: View {
    let original: RoomShiftTemplate
    let apply: (RoomShiftTemplate) -> Void
    @State private var confirming = false
    @State private var editingSize = false
    @State private var sized: RoomShiftTemplate?

    private var bill: RoomShiftTemplate { sized ?? original }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s18) {
                RoomCaption(title: bill.theme.title, color: RoomInk.teal)
                Text(bill.title).font(.roomDisplay(34)).foregroundStyle(RoomInk.ink)
                Text(bill.theme.detail).foregroundStyle(RoomInk.muted)
                VStack(spacing: RoomSpace.s12) {
                    line("Doors", "\(RoomClock.label(bill.openingHour)) · \(bill.durationHours) hours")
                    line("Guests", "\(bill.expectedGuests) · \(bill.arrival.title)")
                    line("Floor", bill.floor.title + " · " + bill.lighting.title)
                    line("Zones", bill.zones.isEmpty ? "Main room only" : bill.zones.map(\.title).joined(separator: ", "))
                    line("Booth", bill.dj.title + " · " + bill.music.title)
                    line("Guest artist", bill.artist.title)
                    line("Crew", "\(bill.doorCrew) door · \(bill.barCrew) bar · \(bill.floorCrew) floor")
                    line("Bar", "\(bill.bar.title) · \(bill.stock) serves")
                }
                .padding(RoomSpace.s16)
                .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
                Text("Staffing follows the busiest quarter-hour. Opening stock includes a 15% reserve, rounded up to ten serves.")
                    .font(.footnote).foregroundStyle(RoomInk.muted)
                Button("Adjust guests and hours") { editingSize = true }
                    .font(.headline).foregroundStyle(RoomInk.darkOrange)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("library.template.size")
                Button { confirming = true } label: {
                    RoomActionLabel(title: "Use this setup", symbol: "checkmark")
                }
                .buttonStyle(.plain).accessibilityIdentifier("library.template.apply")
            }
            .padding(RoomInk.gutter)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
        .background(RoomPaper())
        .navigationTitle("Review setup")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Replace the working plan?", isPresented: $confirming) {
            Button("Apply template") { apply(bill) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Use \(bill.title) for the current date. Rehearsals already saved stay in Reports.") }
        .sheet(isPresented: $editingSize) {
            RoomRosterEditor(original: original, current: bill) { sized = $0 }
        }
    }

    private func line(_ label: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RoomSpace.s12) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(RoomInk.muted)
            Spacer(minLength: RoomSpace.s0)
            Text(detail).font(.subheadline.weight(.semibold)).foregroundStyle(RoomInk.ink)
                .multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
}
