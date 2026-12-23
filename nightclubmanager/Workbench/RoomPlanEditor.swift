import SwiftUI

struct RoomPlanEditor: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    var section: RoomDepartment = .event

    var body: some View {
        RoomtoneEditingSession(section: section, plan: studio.plan)
    }
}

private struct RoomtoneEditingSession: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RoomtonePlan
    @State private var discardPrompt = false
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 35
    private let section: RoomDepartment
    private let initial: RoomtonePlan

    init(section: RoomDepartment, plan: RoomtonePlan) {
        self.section = section
        self.initial = plan
        _draft = State(initialValue: plan)
    }

    var body: some View {
        VStack(spacing: RoomSpace.s0) {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s22) {
                    VStack(alignment: .leading, spacing: RoomSpace.s6) {
                        Text(section.title)
                            .font(.roomDisplay(titleSize))
                            .foregroundStyle(RoomInk.darkOrange)
                            .accessibilityAddTraits(.isHeader)
                        Text(section.explanation)
                            .font(.subheadline)
                            .foregroundStyle(RoomInk.muted)
                    }
                    switch section {
                    case .event: RoomEventDesk(draft: $draft)
                    case .floor: RoomDressingDesk(draft: $draft)
                    case .music: RoomBookingDesk(draft: $draft)
                    case .team: RoomCrewDesk(draft: $draft)
                    case .bar: RoomPourDesk(draft: $draft)
                    case .doors: RoomArrivalDesk(draft: $draft)
                    }
                }
                .padding(.horizontal, RoomInk.gutter)
                .padding(.top, RoomSpace.s8)
                .padding(.bottom, RoomSpace.s24)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            commitBar
        }
        .background { RoomPaper() }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(RoomInk.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if draft == initial { dismiss() } else { discardPrompt = true }
                }
            }
        }
        .interactiveDismissDisabled(draft != initial)
        .confirmationDialog("Discard changes to this department?", isPresented: $discardPrompt, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) { }
        }
        .tint(RoomInk.darkOrange)
    }

    private var commitBar: some View {
        VStack(spacing: RoomSpace.s0) {
            Divider()
            Button { saveDepartment() } label: {
                RoomActionLabel(title: "Save changes", symbol: "checkmark")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("department.save")
            .disabled(section == .event && cleanTitle.isEmpty)
            .opacity(section == .event && cleanTitle.isEmpty ? 0.45 : 1)
            .frame(maxWidth: 680)
            .padding(.horizontal, RoomInk.gutter)
            .padding(.vertical, RoomSpace.s10)
        }
        .frame(maxWidth: .infinity)
        .background(RoomInk.paper)
    }

    private var cleanTitle: String {
        draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func saveDepartment() {
        studio.editPlan { plan in
            switch section {
            case .event:
                plan.title = cleanTitle
                plan.theme = draft.theme
                plan.eventDate = draft.eventDate
                plan.openingHour = draft.openingHour
                plan.durationHours = draft.durationHours
                plan.expectedGuests = draft.expectedGuests
            case .floor:
                plan.floor = draft.floor
                plan.lighting = draft.lighting
                plan.zones = draft.zones
            case .music:
                plan.music = draft.music
                plan.dj = draft.dj
                plan.artist = draft.artist
            case .team:
                plan.doorCrew = draft.doorCrew
                plan.barCrew = draft.barCrew
                plan.floorCrew = draft.floorCrew
            case .bar:
                plan.bar = draft.bar
                plan.stock = draft.stock
            case .doors:
                plan.arrival = draft.arrival
                plan.doorCrew = draft.doorCrew
            }
        }
        dismiss()
    }
}

struct BenchOptionList<Option: RoomtoneChoice>: View {
    @Binding var selection: Option

    var body: some View {
        VStack(spacing: RoomSpace.s7) {
            ForEach(Array(Option.allCases)) { option in
                BenchChoiceRow(title: option.title, detail: option.detail, selected: selection == option) {
                    selection = option
                }
            }
        }
    }
}

struct BenchAmountSlider: View {
    let label: String
    let limits: ClosedRange<Int>
    @Binding var amount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s2) {
            BenchQuantity(label, value: $amount, in: limits)
            Slider(value: Binding(get: { Double(amount) }, set: { amount = Int($0.rounded()) }), in: Double(limits.lowerBound)...Double(limits.upperBound), step: 1)
                .padding(.horizontal, RoomSpace.s4)
                .accessibilityLabel(label)
                .accessibilityValue(amount.formatted())
            HStack {
                Text(limits.lowerBound.formatted())
                Spacer()
                Text(limits.upperBound.formatted())
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(RoomInk.muted)
            .accessibilityHidden(true)
        }
    }
}

private struct RoomEventDesk: View {
    @Binding var draft: RoomtonePlan

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s16) {
            VStack(alignment: .leading, spacing: RoomSpace.s7) {
                Text("Night name").font(.headline)
                TextField("Name this night", text: $draft.title)
                    .font(.headline)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .padding(RoomSpace.s13)
                    .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
                    .overlay { RoundedRectangle(cornerRadius: RoomRadius.r12).strokeBorder(RoomInk.line) }
                    .onChange(of: draft.title) { _, value in
                        if value.count > 64 { draft.title = String(value.prefix(64)) }
                    }
                if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Enter a name to save this night.")
                        .font(.footnote)
                        .foregroundStyle(RoomInk.darkOrange)
                }
            }
            DatePicker("Event date", selection: $draft.eventDate, displayedComponents: .date)
                .font(.headline)
            Picker("Opening time", selection: $draft.openingHour) {
                ForEach(0..<24, id: \.self) { hour in Text(RoomClock.label(hour)).tag(hour) }
            }
            .font(.headline)
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .overlay(alignment: .leading) { Text("Opening time").font(.headline).accessibilityHidden(true) }
            BenchQuantity("Duration in hours", value: $draft.durationHours, in: 3...10)
            BenchAmountSlider(label: "Expected guests", limits: 40...1200, amount: $draft.expectedGuests)
            Divider()
            BenchHeading("Party theme")
            BenchOptionList(selection: $draft.theme)
        }
        .foregroundStyle(RoomInk.ink)
    }
}
