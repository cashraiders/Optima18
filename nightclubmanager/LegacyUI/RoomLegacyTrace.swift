import SwiftUI

/// SwiftUI report shell around the native timeline. Keeping the type-scaled
/// readout outside the graph lets it grow without clipping chart annotations.
struct RoomLegacyTrace: View {
    let forecast: RoomtoneForecast
    @State private var ledger: RoomTraceLedger

    init(forecast: RoomtoneForecast) {
        self.forecast = forecast
        _ledger = State(initialValue: RoomTraceLedger(forecast: forecast))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            HStack {
                RoomCaption(title: "Hourly projection", color: RoomInk.onDark)
                Spacer()
                Text(ledger.peakLegend).font(.roomCode(11)).foregroundStyle(RoomInk.teal)
            }
            if let index = ledger.cursor {
                RoomTraceAdapter(ledger: $ledger).frame(height: 148)
                VStack(alignment: .leading, spacing: RoomSpace.s4) {
                    Text(ledger.readingText(at: index))
                        .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(RoomInk.onDark)
                    if let context = ledger.selectedContext {
                        Text(context).font(.caption).foregroundStyle(RoomInk.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            } else {
                Text("This take has no hourly readings. Run the setup again to inspect the timeline.")
                    .font(.subheadline).foregroundStyle(RoomInk.muted)
            }
        }
        .padding(RoomSpace.s16)
        .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomRadius.r16))
        .onChange(of: forecast) { _, updated in
            ledger = RoomTraceLedger(forecast: updated, channel: ledger.channel)
        }
    }
}

/// The adapter keeps UIKit's native segment selection and SwiftUI's readout
/// in sync without dispatching callbacks from a representable update.
struct RoomTraceAdapter: UIViewControllerRepresentable {
    @Binding var ledger: RoomTraceLedger

    final class Coordinator: RoomTraceSelectionDelegate {
        var selection: Binding<RoomTraceLedger>

        init(selection: Binding<RoomTraceLedger>) {
            self.selection = selection
        }

        func didInspect(_ ledger: RoomTraceLedger) {
            selection.wrappedValue = ledger
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $ledger)
    }

    func makeUIViewController(context: Context) -> RoomTraceController {
        let controller = RoomTraceController(ledger: ledger)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: RoomTraceController, context: Context) {
        context.coordinator.selection = $ledger
        controller.display(ledger)
    }

    static func dismantleUIViewController(_ controller: RoomTraceController, coordinator: Coordinator) {
        controller.delegate = nil
    }
}
