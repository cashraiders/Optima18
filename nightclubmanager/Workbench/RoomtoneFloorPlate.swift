import SwiftUI

/// SwiftUI owns the inspector line and the selected bay across form edits.
/// The same plate is used by the read-only workbench and the draft editor.
struct RoomtoneFloorPlate: View {
    let floor: RoomtoneFloor
    let lighting: RoomtoneLighting
    let zones: Set<RoomtoneZone>
    @State private var inspected: RoomBlueprint.Bay?

    var body: some View {
        let plan = RoomBlueprint(floor: floor, lighting: lighting, zones: zones)
        VStack(alignment: .leading, spacing: RoomSpace.s6) {
            HStack {
                Label("FLOOR STUDY", systemImage: "square.3.layers.3d")
                    .foregroundStyle(RoomInk.onDark)
                Spacer()
                Text("\(plan.capacity) PLACES")
                    .foregroundStyle(RoomInk.teal)
            }
            .font(.system(.caption2, design: .monospaced, weight: .semibold))
            .padding(.horizontal, RoomSpace.s6)
            RoomPlateAdapter(plan: plan, inspected: $inspected)
                .aspectRatio(RoomBlueprint.drawingSize.width / RoomBlueprint.drawingSize.height, contentMode: .fit)
            Label(inspected.map { plan.inspection(of: $0) } ?? "Tap a room to inspect its capacity.",
                  systemImage: inspected?.symbol ?? "hand.tap")
                .font(.caption)
                .foregroundStyle(RoomInk.muted)
                .padding(.horizontal, RoomSpace.s6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, RoomSpace.s14)
        .padding(.horizontal, RoomSpace.s10)
        .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomRadius.r16))
    }
}

/// Converts UIKit selection events into a value binding. No view or controller
/// is retained by the coordinator, and teardown detaches the delegate.
struct RoomPlateAdapter: UIViewRepresentable {
    let plan: RoomBlueprint
    @Binding var inspected: RoomBlueprint.Bay?

    final class Coordinator: RoomPlateInspectionDelegate {
        var selection: Binding<RoomBlueprint.Bay?>

        init(selection: Binding<RoomBlueprint.Bay?>) {
            self.selection = selection
        }

        func inspect(_ bay: RoomBlueprint.Bay) {
            selection.wrappedValue = bay
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $inspected)
    }

    func makeUIView(context: Context) -> RoomPlateView {
        let view = RoomPlateView()
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: RoomPlateView, context: Context) {
        context.coordinator.selection = $inspected
        uiView.display(plan, inspecting: inspected)
    }

    static func dismantleUIView(_ uiView: RoomPlateView, coordinator: Coordinator) {
        uiView.delegate = nil
    }
}
