import SwiftUI

nonisolated func shiftMoney(_ amount: Int) -> String {
    amount < 0 ? "−$\(-amount)" : "$\(amount)"
}

struct ShiftClockHeader: View {
    let shift: LiveShiftSession
    let running: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var clockSize: CGFloat = 34

    private var status: String {
        if shift.isClosed { return "Closed" }
        if shift.cue != nil { return "Decision" }
        return running ? "Playing" : "Paused"
    }

    var body: some View {
        VStack(spacing: RoomSpace.s9) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading))
                : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
            layout {
                Text(shift.clock).font(.roomDisplay(clockSize)).monospacedDigit()
                    .accessibilityIdentifier("live.clock")
                Text(status).font(.subheadline.bold()).foregroundStyle(RoomInk.darkOrange)
                if !typeSize.isAccessibilitySize { Spacer(minLength: RoomSpace.s0) }
                HStack(spacing: RoomSpace.s5) {
                    Text("Fund").font(.subheadline).foregroundStyle(RoomInk.muted)
                    Text("$\(shift.reserve)").font(.headline.monospacedDigit()).foregroundStyle(RoomInk.lime)
                        .accessibilityIdentifier("live.reserve")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            ProgressView(value: shift.progress).tint(RoomInk.orange)
                .accessibilityLabel("Shift progress")
        }
    }
}

struct ShiftMetricStrip: View {
    let values: [(String, String, String)]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var numberSize: CGFloat = 22

    var body: some View {
        let compact = typeSize <= .large
        let layout = compact
            ? AnyLayout(HStackLayout(alignment: .top, spacing: RoomSpace.s6))
            : AnyLayout(VStackLayout(spacing: RoomSpace.s5))
        layout {
            ForEach(values.indices, id: \.self) { index in
                let field = values[index]
                let inner = compact
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RoomSpace.s3))
                    : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
                inner {
                    Text(field.0).font(.caption.weight(.medium)).foregroundStyle(RoomInk.muted)
                    if !compact { Spacer(minLength: RoomSpace.s0) }
                    Text(field.1).font(.roomDisplay(numberSize)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(index == values.count - 1 ? RoomInk.teal : RoomInk.ink)
                        .accessibilityIdentifier(field.2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct ShiftTransport: View {
    let shift: LiveShiftSession
    @EnvironmentObject private var store: LiveShiftStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let running = store.isRunning
        let layout = typeSize > .large
            ? AnyLayout(VStackLayout(spacing: RoomSpace.s8))
            : AnyLayout(HStackLayout(spacing: RoomSpace.s8))
        layout {
            transportButton(running ? "Pause" : "Play", running ? "pause.fill" : "play.fill",
                            running ? "live.pause" : "live.play", primary: true) {
                if running { store.pause() } else { store.play() }
            }
            if !running {
                transportButton("+15 min", "forward.frame.fill", "live.step") { store.step() }
                let last = shift.ticket.choices.count == shift.plan.durationHours
                transportButton(last ? "Close" : "Next cue", "forward.end.fill", "live.jump") { store.jump() }
            }
        }
    }

    private func transportButton(_ title: String, _ symbol: String, _ identifier: String,
                                 primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: RoomSpace.s4) {
                Image(systemName: symbol)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(primary ? RoomInk.onAccent : RoomInk.ink)
            .padding(.vertical, RoomSpace.s8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(primary ? RoomInk.orange : RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(identifier)
    }
}

struct ShiftChoices: View {
    let shift: LiveShiftSession
    let cue: ShiftCue
    @EnvironmentObject private var store: LiveShiftStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s8) {
            Text(cue.title).font(.headline).foregroundStyle(RoomInk.darkOrange)
                .accessibilityAddTraits(.isHeader)
            Text(cue.question).font(.subheadline).foregroundStyle(RoomInk.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(cue.responses.indices, id: \.self) { index in
                let option = cue.responses[index]
                let affordable = option.cost <= shift.reserve
                Button {
                    guard store.current?.id == shift.id, store.current?.tick == shift.tick else { return }
                    store.step(choice: index)
                } label: {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading))
                        : AnyLayout(HStackLayout())
                    layout {
                        VStack(alignment: .leading, spacing: RoomSpace.s2) {
                            Text(option.title).font(.subheadline.bold())
                            Text(option.detail).font(.caption).foregroundStyle(RoomInk.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: RoomSpace.s2) }
                        Text(affordable ? (option.cost == 0 ? "Free" : "−$\(option.cost)") : "Need $\(option.cost)")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(affordable ? RoomInk.lime : RoomInk.destructive)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, RoomSpace.s12)
                    .padding(.vertical, RoomSpace.s8)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .background(RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
                    .overlay { RoundedRectangle(cornerRadius: RoomRadius.r12).strokeBorder(RoomInk.line) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!affordable)
                .accessibilityIdentifier("live.option.\(index)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Each preview runs a value copy to the next pause, including any fractional
/// order or departure the current quarter will carry into that projection.
struct ShiftPreview: View {
    let shift: LiveShiftSession
    let cue: ShiftCue

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s9) {
            Text("At the next stop").font(.headline)
            ForEach(cue.responses.indices, id: \.self) { index in
                if let result = shift.preview(choice: index) {
                    let title = cue.responses[index].title
                    Text("\(result.clock)  ·  \(title)").font(.subheadline.bold()).foregroundStyle(RoomInk.teal)
                    Text("Queue \(result.queue)  ·  Orders \(result.orders)  ·  Satisfaction \(result.satisfaction)%  ·  Margin \(shiftMoney(result.net))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(RoomInk.muted)
                }
            }
        }.accessibilityElement(children: .combine)
    }
}
