import SwiftUI

struct ShiftLog: View {
    let shift: LiveShiftSession

    var body: some View {
        if !shift.ticket.choices.isEmpty {
            VStack(alignment: .leading, spacing: RoomSpace.s12) {
                Text("Decision log").font(.headline)
                ForEach(shift.ticket.choices.indices.reversed(), id: \.self) { hour in
                    let cue = shift.schedule[hour]
                    let action = cue.responses[shift.ticket.choices[hour]]
                    VStack(alignment: .leading, spacing: RoomSpace.s3) {
                        Text("\(shift.plan.clock(at: hour * 4 + 1))  ·  \(cue.title)")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(RoomInk.muted)
                        Text("\(action.title)  ·  \(action.cost == 0 ? "Free" : shiftMoney(-action.cost))")
                            .font(.headline)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A completed session keeps its own rehearsal baseline even after the desk
/// has been edited for a later event.
struct ShiftReport: View {
    let shift: LiveShiftSession

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s16) {
            RoomCaption(title: "Seed \(shift.ticket.seed)  /  End of shift", color: RoomInk.darkOrange)
            Text(shift.plan.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ShiftMetricStrip(values: [
                ("Satisfaction", "\(shift.satisfaction)%", "live.satisfaction"),
                ("Margin", shiftMoney(shift.net), "live.net"),
                ("Next fund", "$\(shift.nextBudget)", "live.nextBudget")
            ])
            .padding(.vertical, RoomSpace.s12)
            .padding(.horizontal, RoomSpace.s10)
            .background(RoomInk.mist, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
            let forecast = shift.forecast
            VStack(alignment: .leading, spacing: RoomSpace.s10) {
                Text("Compared with rehearsal").font(.headline)
                comparison("Satisfaction", value: shift.satisfaction, expected: forecast.satisfaction, suffix: "%")
                comparison("Margin", value: shift.net, expected: forecast.net, cash: true)
                comparison("Peak inside", value: shift.peakInside, expected: forecast.peakOccupancy)
                comparison("Peak queue", value: shift.peakQueue, expected: forecast.maxQueue)
                comparison("Serves", value: shift.served, expected: forecast.barServes)
            }
            Text("At close, \(shift.admitted) of \(shift.plan.expectedGuests) guests had entered. \(shift.orders) orders were left open and \(shift.stock) serves remained in stock.")
                .font(.callout).foregroundStyle(RoomInk.muted)
            VStack(alignment: .leading, spacing: RoomSpace.s8) {
                Text("Funding for the next night").font(.headline)
                LabeledContent("Guaranteed", value: "$120")
                LabeledContent("Broke even", value: shift.net >= 0 ? "+$60" : "$0")
                LabeledContent("Satisfaction of 85% or more", value: shift.satisfaction >= 85 ? "+$100" : "$0")
                LabeledContent("Half the unused fund, up to $80", value: "+$\(min(80, shift.reserve / 2))")
                Text("You spent $\(shift.spent) of the $\(shift.ticket.budget) fund. These costs are included in the margin.")
                    .foregroundStyle(RoomInk.muted)
            }
            .font(.callout.monospacedDigit())
            ShiftLog(shift: shift)
        }
    }

    private func comparison(_ title: String, value: Int, expected: Int, suffix: String = "", cash: Bool = false) -> some View {
        let baseline = cash ? shiftMoney(expected) : "\(expected)\(suffix)"
        let final = cash ? shiftMoney(value) : "\(value)\(suffix)"
        return LabeledContent(title, value: "\(baseline) → \(final)")
            .font(.callout.monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), rehearsal \(baseline), actual \(final)")
    }
}

struct ShiftHistorySheet: View {
    @EnvironmentObject private var store: LiveShiftStore
    @Environment(\.dismiss) private var dismiss
    let reuse: (LiveShiftSession) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.history) { shift in
                        NavigationLink {
                            ScrollView {
                                VStack(alignment: .leading, spacing: RoomSpace.s16) {
                                    ShiftReport(shift: shift)
                                    if !store.isActive {
                                        Button { reuse(shift) } label: {
                                            RoomActionLabel(title: "Use plan and seed", symbol: "arrow.counterclockwise")
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("live.reuse")
                                        Text("Copies the setup to your desk and selects this seed. The current opening fund stays in place. You can undo the plan change on the desk.")
                                            .font(.callout).foregroundStyle(RoomInk.muted)
                                    }
                                }
                                .padding(RoomInk.gutter)
                            }
                            .background(RoomPaper())
                            .navigationTitle("Shift report")
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            VStack(alignment: .leading, spacing: RoomSpace.s5) {
                                Text(shift.plan.title).font(.headline)
                                Text(shift.ticket.opened, format: RoomClock.recorded)
                                    .font(.caption).foregroundStyle(RoomInk.muted)
                                Text("Seed \(shift.ticket.seed)   ·   \(shift.satisfaction)%   ·   \(shiftMoney(shift.net))")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(RoomInk.teal)
                            }
                            .padding(.vertical, RoomSpace.s5)
                        }
                    }
                } footer: {
                    Text("Completed shifts \(store.completedCount). The most recent \(ShiftBook.historyLimit) reports are kept on this device.")
                }
                .listRowBackground(RoomInk.surface)
            }
            .foregroundStyle(RoomInk.ink)
            .scrollContentBackground(.hidden).background(RoomInk.paper)
            .navigationTitle("Shift history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
