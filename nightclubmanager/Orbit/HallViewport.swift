import SwiftUI

private struct HallBridge: UIViewRepresentable {
    let asset: HallAsset
    let state: HallState
    let focus: HallArea?
    let reset: Int
    let motion: Bool
    let active: Bool
    let select: (HallArea) -> Void

    func makeUIView(context: Context) -> HallRenderer { HallRenderer(asset: asset) }

    func updateUIView(_ scene: HallRenderer, context: Context) {
        scene.onSelect = select
        scene.apply(state, focus: focus, reset: reset, animate: motion, active: active)
    }

    static func dismantleUIView(_ scene: HallRenderer, coordinator: ()) { scene.detach() }
}

struct HallViewport: View {
    @ObservedObject private var library = HallLibrary.shared
    @Environment(\.accessibilityReduceMotion) private var quiet
    @Environment(\.scenePhase) private var phase
    @AppStorage("venue.motion") private var motion = true
    @State private var visible = false
    let state: HallState
    var focus: HallArea?
    var reset = 0
    var enabled = true
    var select: (HallArea) -> Void

    var body: some View {
        ZStack {
            RadialGradient(colors: [RoomInk.stone, RoomInk.night], center: .center, startRadius: 10, endRadius: 210)
            if let asset = library.asset {
                HallBridge(asset: asset, state: state, focus: focus, reset: reset,
                           motion: motion && !quiet, active: visible && enabled && phase == .active, select: select)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Club model")
                    .accessibilityValue(state.summary)
                    .accessibilityIdentifier("hall.model")
                    .accessibilityActions {
                        ForEach(HallArea.allCases) { area in Button(area.rawValue) { select(area) } }
                    }
            } else if library.failed {
                VStack {
                    Text("The model could not open. You can still choose an area by name.").font(.callout)
                    Button("Reload model") { Task { await library.prepare() } }.frame(minHeight: 44)
                }.padding()
            } else {
                ProgressView("Opening the room…")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task { await library.prepare() }
    }
}

struct ShiftHall: View {
    let state: HallState
    @State private var focus: HallArea?
    @State private var reset = 0
    var body: some View {
        HallViewport(state: state, focus: focus, reset: reset) { focus = $0; reset += 1 }
            .frame(height: 220)
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button("Show entire club") { focus = nil; reset += 1 }
                    ForEach(HallArea.allCases) { area in Button(area.rawValue) { focus = area; reset += 1 } }
                } label: {
                    Image(systemName: "viewfinder").frame(width: 44, height: 44)
                        .foregroundStyle(RoomInk.ink).background(RoomInk.night.opacity(0.78), in: Circle())
                }.accessibilityLabel("Choose viewing angle").accessibilityValue(focus?.rawValue ?? "Entire club")
            }
    }
}

struct HallEditor: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RoomtonePlan
    @State private var focus: HallArea?
    @State private var reset = 0
    @State private var failedSave = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(plan: RoomtonePlan, area: HallArea?) {
        _draft = State(initialValue: plan)
        _focus = State(initialValue: area)
    }

    var body: some View {
        let forecast = RoomtoneProjection.calculate(draft)
        NavigationStack {
            GeometryReader { proxy in
                let height = min(380, max(176, proxy.size.height * (typeSize.isAccessibilitySize ? 0.3 : 0.43)))
                VStack(spacing: RoomSpace.s0) {
                    HallViewport(state: HallState(plan: draft, forecast: forecast), focus: focus, reset: reset) { focus = $0; reset += 1 }
                        .frame(height: height)
                    HStack {
                        Menu {
                            ForEach(HallArea.allCases) { area in
                                Button(area.rawValue) { focus = area; reset += 1 }
                                    .accessibilityIdentifier("area." + area.rawValue)
                            }
                        } label: {
                            Label(focus?.rawValue ?? "Choose an area", systemImage: "chevron.up.chevron.down")
                                .font(.headline).frame(minHeight: HallStyle.hitSize)
                        }.accessibilityIdentifier("hall.areas")
                        Spacer()
                        Button { focus = nil; reset += 1 } label: {
                            Image(systemName: "viewfinder").frame(width: 44, height: 44)
                        }.accessibilityLabel("Reset view").accessibilityIdentifier("hall.reset")
                    }.foregroundStyle(RoomInk.darkOrange)
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: RoomSpace.s14) {
                            if let focus { controls(focus) }
                            else {
                                Text("Tap an area to edit it. Drag sideways to rotate and pinch to zoom.")
                                    .foregroundStyle(RoomInk.muted)
                                ForEach(HallArea.allCases) { area in
                                    Button { focus = area } label: {
                                        HStack {
                                            Text(area.rawValue)
                                            Spacer()
                                            if let zone = area.zone {
                                                Text(draft.zones.contains(zone) ? "Open" : "Closed").font(.callout)
                                                    .foregroundStyle(RoomInk.muted)
                                            }
                                            Image(systemName: "chevron.right")
                                        }.frame(minHeight: 44).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    .accessibilityIdentifier("hall." + area.rawValue)
                                }
                            }
                            Divider()
                            let difference = forecast.net - studio.forecast.net
                            Text("Projected margin").font(.headline)
                            Text(shiftMoney(forecast.net) + "  ·  " + (difference == 0 ? "Unchanged" :
                                (difference > 0 ? "+" : "") + shiftMoney(difference) + " vs. desk"))
                                .font(.body.monospacedDigit()).foregroundStyle(RoomInk.teal)
                                .accessibilityIdentifier("hall.forecast")
                            Text("\(forecast.capacity) places   ·   \(forecast.waitMinutes) min at the door")
                                .font(.callout).foregroundStyle(RoomInk.muted)
                            Text("Figures represent groups. Closed rooms are dimmed. Changes apply to the next shift.")
                                .font(.footnote).foregroundStyle(RoomInk.muted)
                        }.padding(.vertical, RoomSpace.s16).frame(maxWidth: .infinity, alignment: .leading)
                    }.id(focus)
                }
                .padding(.horizontal, RoomInk.gutter)
            }
            .background(RoomPaper()).foregroundStyle(RoomInk.ink)
            .navigationTitle("Club setup").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        studio.editPlan { $0 = draft }
                        if studio.plan == draft { dismiss() } else { failedSave = true }
                    }.disabled(studio.plan == draft).accessibilityIdentifier("hall.save")
                }
            }
            .alert("Plan not saved", isPresented: $failedSave) {
                Button("OK") { studio.storageNotice = nil }
            } message: { Text(studio.storageNotice ?? "Check your available storage and try again.") }
        }
    }

    @ViewBuilder private func controls(_ area: HallArea) -> some View {
        switch area {
        case .stage:
            choices("Lighting", $draft.lighting)
            choices("Music", $draft.music)
        case .floor:
            choices("Layout", $draft.floor)
            Stepper("Floor crew  \(draft.floorCrew)", value: $draft.floorCrew, in: 1...12)
        case .bar:
            choices("Menu", $draft.bar)
            Stepper("Bartenders  \(draft.barCrew)", value: $draft.barCrew, in: 1...12)
        case .entry:
            Stepper("Door hosts  \(draft.doorCrew)", value: $draft.doorCrew, in: 1...10)
            choices("Arrival pattern", $draft.arrival)
        default:
            if let zone = area.zone {
                Toggle("Open " + zone.title.lowercased(), isOn: Binding(
                    get: { draft.zones.contains(zone) },
                    set: { if $0 { draft.zones.insert(zone) } else { draft.zones.remove(zone) } }
                )).tint(RoomInk.orange).frame(minHeight: HallStyle.hitSize)
                Text(zone.detail).foregroundStyle(RoomInk.muted)
            }
        }
    }

    private func choices<T: RoomtoneChoice>(_ label: String, _ option: Binding<T>) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            let layout = typeSize > .large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(label).font(.headline)
                if typeSize <= .large { Spacer() }
                Picker(label, selection: option) {
                    ForEach(Array(T.allCases)) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.menu).tint(RoomInk.darkOrange).labelsHidden()
                .accessibilityIdentifier("hall." + label).frame(minHeight: 44)
            }
            Text(option.wrappedValue.detail).font(.callout).foregroundStyle(RoomInk.muted)
        }
    }
}
