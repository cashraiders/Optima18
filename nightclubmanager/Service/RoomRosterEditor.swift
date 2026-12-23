import SwiftUI

struct RoomRosterEditor: View {
    @EnvironmentObject private var library: RoomCueLibraryStore
    @Environment(\.dismiss) private var dismiss
    let original: RoomShiftTemplate
    let preview: (RoomShiftTemplate) -> Void
    @State private var guests: Int
    @State private var hours: Int
    @State private var checking = false
    @State private var feedback: String?

    init(original: RoomShiftTemplate, current: RoomShiftTemplate, preview: @escaping (RoomShiftTemplate) -> Void) {
        self.original = original
        self.preview = preview
        _guests = State(initialValue: current.expectedGuests)
        _hours = State(initialValue: current.durationHours)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s16) {
                    Text(original.title).font(.title2.bold())
                    VStack(spacing: RoomSpace.s12) {
                        Stepper("\(guests) guests", value: $guests, in: 40...1200)
                            .accessibilityIdentifier("library.template.guests")
                        Slider(value: Binding(get: { Double(guests) }, set: { guests = Int($0.rounded()) }),
                               in: 40...1200, step: 1)
                            .accessibilityLabel("Guest count")
                            .accessibilityValue("\(guests)")
                        Stepper("\(hours) hours", value: $hours, in: 3...10)
                            .accessibilityIdentifier("library.template.hours")
                    }
                    .font(.headline)
                    .disabled(checking)
                    if let review = try? original.reviewRoster(guests: guests, hours: hours) {
                        let shift = review.template
                        VStack(alignment: .leading, spacing: RoomSpace.s9) {
                            RoomCaption(title: "Staff and stock", color: RoomInk.teal)
                            Text("\(shift.doorCrew) door · \(shift.barCrew) bar · \(shift.floorCrew) floor")
                                .font(.headline)
                            Text("\(shift.stock) opening serves")
                            Text("Peak demand reaches \(review.peakArrivals) arrivals in 15 minutes.")
                            if review.understaffedDoor {
                                Label("Peak demand exceeds the maximum door team’s pace.", systemImage: "person.2")
                                    .foregroundStyle(RoomInk.darkOrange)
                            }
                            if review.waitingAtClose > 0 {
                                Text("Even with instant entry, room limits could leave \(review.waitingAtClose) waiting at close.")
                                    .foregroundStyle(RoomInk.darkOrange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RoomSpace.s16)
                        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
                        Button {
                            preview(shift)
                            dismiss()
                        } label: { RoomActionLabel(title: "Preview changes", symbol: "checkmark") }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.template.preview")
                        if let host = library.origin {
                            Text("Optional check with \(host.host() ?? "your host"). Sends the public template code, version, guest count and hours.")
                                .font(.footnote).foregroundStyle(RoomInk.muted)
                            Button(checking ? "Checking…" : "Check with host") { checking = true }
                                .disabled(checking)
                                .frame(minHeight: 44)
                                .font(.headline).foregroundStyle(RoomInk.darkOrange)
                                .accessibilityIdentifier("library.template.check")
                                .task(id: checking) {
                                    guard checking else { return }
                                    feedback = nil
                                    do {
                                        _ = try await RoomCueWire().checkRoster(original, guests: guests, hours: hours, at: host)
                                        try Task.checkCancellation()
                                        feedback = "The live planner agrees with this estimate."
                                    } catch {
                                        guard !Task.isCancelled else { return }
                                        feedback = (error as? RoomCueIssue) == .format
                                            ? "The host returned a different estimate or template. Your local preview is unchanged."
                                            : "Live check unavailable. You can still use the local estimate."
                                    }
                                    checking = false
                                }
                            if let feedback { Text(feedback).font(.subheadline) }
                        } else {
                            Text("Calculated on this device. Connect a live catalog in Library to compare with the host.")
                                .font(.footnote).foregroundStyle(RoomInk.muted)
                        }
                    } else {
                        Text("This setup cannot be sized. Try a different guest count or duration.")
                    }
                }
                .padding(RoomInk.gutter)
                .foregroundStyle(RoomInk.ink)
            }
            .background(RoomPaper())
            .navigationTitle("Size the shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: guests) { feedback = nil }
            .onChange(of: hours) { feedback = nil }
            .onChange(of: library.origin) { checking = false; feedback = nil }
        }
        .tint(RoomInk.darkOrange)
    }
}
