import SwiftUI

/// Compares the chosen service condition now and across the full scenario grid.
struct RoomSensitivityLab: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var headingSize: CGFloat = 36
    @State private var choices = RoomtoneTrialSelection()
    @State private var reading: RoomtoneLabReading?
    @State private var range: RoomtoneOperatingRange?

    private var sweep: RoomtoneSweepRequest {
        RoomtoneSweepRequest(plan: studio.plan, response: choices.response)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s18) {
                    VStack(alignment: .leading, spacing: RoomSpace.s7) {
                        RoomCaption(title: "Scenario rehearsal", color: RoomInk.darkOrange)
                        Text("Sensitivity lab").font(.roomDisplay(headingSize)).foregroundStyle(RoomInk.darkOrange)
                            .accessibilityAddTraits(.isHeader)
                        Text("Change the crowd or the conditions, then compare one adjustment to your current setup.")
                            .font(.subheadline).foregroundStyle(RoomInk.muted)
                    }
                    VStack(spacing: RoomSpace.s0) {
                        choiceControl("Crowd", icon: "person.3", value: choices.crowd.title,
                                      description: choices.crowd.detail, available: RoomtoneDemand.allCases,
                                      selection: $choices.crowd, name: \.title)
                        Divider().overlay(RoomInk.line)
                        choiceControl("Conditions", icon: "slider.horizontal.3", value: choices.friction.title,
                                      description: choices.friction.detail, available: RoomtoneFriction.allCases,
                                      selection: $choices.friction, name: \.title)
                        Divider().overlay(RoomInk.line)
                        choiceControl("Adjustment", icon: "arrow.triangle.branch", value: choices.response.title,
                                      description: choices.response.detail, available: RoomtoneResponse.allCases,
                                      selection: $choices.response, name: \.title)
                    }
                    .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
                    .overlay { RoundedRectangle(cornerRadius: RoomInk.sheetRadius).strokeBorder(RoomInk.line) }

                    if let reading {
                        comparisonPanel(reading)
                        if choices.response != .hold {
                            if choices.response.adaptPlan(studio.plan) != studio.plan {
                                Button {
                                    studio.editPlan { $0 = choices.response.adaptPlan($0) }
                                    dismiss()
                                } label: {
                                    RoomActionLabel(title: "Apply adjustment to plan", symbol: "checkmark")
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("lab.apply")
                            } else {
                                Label("Your plan already includes this setup.", systemImage: "checkmark.circle")
                                    .font(.subheadline).foregroundStyle(RoomInk.teal)
                            }
                        }
                    }
                    if let range, range.request == sweep {
                        operatingRange(range)
                    }
                }
                .padding(RoomInk.gutter).frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(RoomPaper())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(RoomInk.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(RoomInk.darkOrange)
        .onChange(of: choices, initial: true) { _, _ in refreshTrial() }
        .onChange(of: studio.plan) { _, _ in refreshTrial() }
        .task(id: sweep) {
            let request = sweep
            guard let result = await RoomtoneOperatingRange.evaluate(request),
                  !Task.isCancelled, request == sweep else { return }
            range = result
        }
    }

    private func refreshTrial() {
        let baseline = choices.crowd.calculation(friction: choices.friction, response: .hold)(studio.plan)
        let adjusted = choices.response == .hold ? baseline :
            choices.crowd.calculation(friction: choices.friction, response: choices.response)(studio.plan)
        reading = RoomtoneLabReading(unadjusted: baseline, adjusted: adjusted)
    }

    private func choiceControl<Option: Hashable & Identifiable>(
        _ label: String, icon: String, value: String, description: String,
        available: [Option], selection: Binding<Option>, name: KeyPath<Option, String>
    ) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s3) {
            Menu {
                Picker(label, selection: selection) {
                    ForEach(available) { element in
                        Text(element[keyPath: name]).tag(element)
                    }
                }
            } label: {
                HStack(spacing: RoomSpace.s11) {
                    Image(systemName: icon)
                        .foregroundStyle(RoomInk.darkOrange)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: RoomSpace.s3) {
                        RoomCaption(title: label)
                        Text(value).font(.headline).foregroundStyle(RoomInk.ink)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold)).foregroundStyle(RoomInk.darkOrange)
                }
                .contentShape(Rectangle())
                .frame(minHeight: 44)
            }
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityIdentifier("lab." + label.lowercased())
            Text(description).font(.caption).foregroundStyle(RoomInk.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, RoomSpace.s26 + RoomSpace.s11)
        }.padding(.horizontal, RoomSpace.s15).padding(.vertical, RoomSpace.s9)
    }

    private func operatingRange(_ summary: RoomtoneOperatingRange) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            Text("Operating range").font(.title3.bold()).foregroundStyle(RoomInk.ink)
            Text("How often does each setup meet a target across all \(summary.trials) crowd and service combinations?")
                .font(.subheadline).foregroundStyle(RoomInk.muted)
            Grid(alignment: .leading, horizontalSpacing: RoomSpace.s12, verticalSpacing: RoomSpace.s10) {
                GridRow {
                    Text("Target")
                    Text("Current")
                    Text("Adjusted")
                }.font(.caption.weight(.semibold)).foregroundStyle(RoomInk.muted)
                Divider().gridCellUnsizedAxes(.horizontal)
                resultRow("Wait ≤ 15 min", summary.baseline.manageableWait, summary.revised.manageableWait)
                resultRow("Mood ≥ 80", summary.baseline.strongMood, summary.revised.strongMood)
                resultRow("Costs covered", summary.baseline.costCovered, summary.revised.costCovered)
                resultRow("All three targets", summary.baseline.allTargets, summary.revised.allTargets)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RoomSpace.s15)
            .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        }
    }

    private func comparisonPanel(_ reading: RoomtoneLabReading) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s10) {
            Text("Under these conditions").font(.title3.bold()).foregroundStyle(RoomInk.ink)
            Grid(alignment: .leading, horizontalSpacing: RoomSpace.s12, verticalSpacing: RoomSpace.s10) {
                GridRow {
                    Text("Projection")
                    Text("Current setup")
                    Text("Adjusted")
                }.font(.caption.weight(.semibold)).foregroundStyle(RoomInk.muted)
                Divider().gridCellUnsizedAxes(.horizontal)
                resultRow("Door wait", reading.unadjusted.waitMinutes, reading.adjusted.waitMinutes, unit: "m")
                resultRow("Peak line", reading.unadjusted.maxQueue, reading.adjusted.maxQueue)
                resultRow("Peak inside", reading.unadjusted.peakOccupancy, reading.adjusted.peakOccupancy)
                resultRow("Guest mood", reading.unadjusted.satisfaction, reading.adjusted.satisfaction, unit: "/100")
                resultRow("Bar serves", reading.unadjusted.barServes, reading.adjusted.barServes)
                resultRow("Margin (USD)", reading.unadjusted.net, reading.adjusted.net)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RoomSpace.s15)
            .background(RoomInk.mist, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        }
    }

    private func resultRow(_ label: String, _ original: Int, _ adjusted: Int, unit: String = "") -> some View {
        GridRow {
            Text(label).font(.subheadline)
            Text(original.formatted() + unit).foregroundStyle(RoomInk.muted)
            Text(adjusted.formatted() + unit).fontWeight(.semibold).foregroundStyle(RoomInk.teal)
        }
        .font(.system(.subheadline, design: .monospaced)).foregroundStyle(RoomInk.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), current setup \(original)\(unit), adjusted \(adjusted)\(unit)")
    }
}

private struct RoomtoneTrialSelection: Equatable {
    var crowd: RoomtoneDemand = .walkup
    var friction: RoomtoneFriction = .listCheck
    var response: RoomtoneResponse = .doorHost
}

private struct RoomtoneLabReading {
    var unadjusted: RoomtoneForecast
    var adjusted: RoomtoneForecast
}
