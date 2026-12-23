import SwiftUI

struct RoomNightDesk: View {
    @State private var area: HallArea?
    @State private var editingHall = false
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var liveShift: LiveShiftStore
    @EnvironmentObject private var router: RoomtoneCoordinator
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 44
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s0) {
                masthead
                deskHeading.padding(.top, RoomSpace.s16).padding(.bottom, RoomSpace.s14)
                venuePreview
                NavigationLink {
                    LiveShiftView { plan, inside, queue, orders in
                        ShiftHall(state: HallState(plan: plan, inside: inside, queue: queue, orders: orders,
                                                   forecastOnly: liveShift.current == nil))
                    }.modifier(ShiftFeedback())
                } label: {
                    RoomActionLabel(title: liveShift.isActive ? "Resume shift" : "Live shift", symbol: "play.fill")
                }.buttonStyle(.plain).padding(.top, RoomSpace.s12)
                .accessibilityIdentifier("desk.live")
                Button { router.showRun(studio.runRehearsal()) } label: {
                    Label("Run rehearsal", systemImage: "waveform")
                        .font(.headline).foregroundStyle(RoomInk.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
                }
                .buttonStyle(.plain).padding(.top, RoomSpace.s9)
                .accessibilityIdentifier("desk.run")
                outlook.padding(.top, RoomSpace.s23)
                departments.padding(.top, RoomSpace.s23)
            }
            .padding(.horizontal, RoomInk.gutter).padding(.bottom, RoomSpace.s24)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
        .background(RoomPaper())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $editingHall) {
            HallEditor(plan: studio.plan, area: area)
        }
    }

    private var masthead: some View {
        HStack(spacing: RoomSpace.s8) {
            RoomSignalMark().frame(width: 26)
            Text("ROOMTONE").font(.system(size: 17, weight: .heavy)).tracking(1.7)
            Spacer()
            if studio.canUndo || studio.canRedo {
                HStack(spacing: RoomSpace.s4) {
                    if studio.canUndo {
                        historyAction("Undo plan edit", icon: "arrow.uturn.backward", id: "desk.undo") {
                            studio.undoLastEdit()
                        }
                    }
                    if studio.canRedo {
                        historyAction("Redo plan edit", icon: "arrow.uturn.forward", id: "desk.redo") {
                            studio.redoLastEdit()
                        }
                    }
                }
            } else {
                Label("\(studio.plan.expectedGuests) guests", systemImage: "person.2")
                    .font(.roomCode(11)).foregroundStyle(RoomInk.muted)
            }
        }
        .frame(minHeight: 44)
        .foregroundStyle(RoomInk.ink).padding(.vertical, RoomSpace.s4)
        .overlay(alignment: .bottom) {
            Rectangle().fill(RoomInk.line).frame(height: 1).offset(y: 3)
        }
    }

    private func historyAction(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RoomInk.onDark).frame(width: HallStyle.hitSize, height: HallStyle.hitSize)
                .background(RoomInk.surface, in: Circle())
                .overlay { Circle().strokeBorder(RoomInk.line) }
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
    }

    private var deskHeading: some View {
        HStack(alignment: .bottom, spacing: RoomSpace.s8) {
            VStack(alignment: .leading, spacing: RoomSpace.s3) {
                RoomCaption(title: "Venue operations", color: RoomInk.darkOrange)
                Text("Night desk").font(.roomDisplay(titleSize)).tracking(-1.6)
                    .foregroundStyle(RoomInk.ink).accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if !typeSize.isAccessibilitySize {
                HStack(spacing: RoomSpace.s5) {
                    Image(systemName: "calendar").font(.roomCode(11))
                    Text(studio.plan.eventDate, format: .dateTime.month(.abbreviated).day()).textCase(.uppercase)
                        .font(.roomCode(10))
                }
                .foregroundStyle(RoomInk.muted).padding(.bottom, RoomSpace.s5)
            }
        }
    }

    private var venuePreview: some View {
        VStack(spacing: RoomSpace.s0) {
            Button { router.edit(.event) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: RoomSpace.s4) {
                        Text(studio.plan.title).font(.title3.bold()).multilineTextAlignment(.leading)
                        Text("Doors " + RoomClock.label(studio.plan.openingHour) + "   /   " + studio.plan.lighting.title)
                            .font(.subheadline.monospacedDigit()).foregroundStyle(RoomInk.muted)
                    }
                    Spacer()
                    Image(systemName: "square.and.pencil").foregroundStyle(RoomInk.darkOrange)
                }.padding(.horizontal, RoomSpace.s15).padding(.vertical, RoomSpace.s12).contentShape(Rectangle())
            }
            .foregroundStyle(RoomInk.ink).buttonStyle(.plain)
            .accessibilityLabel("Edit current plan, \(studio.plan.title)")
            .accessibilityValue(studio.plan.lighting.title + ", " + studio.plan.floor.title)
            .accessibilityIdentifier("desk.plan")
            HallViewport(state: HallState(plan: studio.plan, forecast: studio.forecast), enabled: !editingHall && router.presentation == nil && router.tab == .desk) {
                area = $0
                editingHall = true
            }.aspectRatio(1.47, contentMode: .fit)
            Button {
                area = nil
                editingHall = true
            } label: {
                HStack {
                    Label("Edit club in 3D", systemImage: "cube.transparent").font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline)
                }.foregroundStyle(RoomInk.darkOrange)
                    .padding(.horizontal, RoomSpace.s15).frame(minHeight: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("desk.club")
        }
        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
        .overlay { RoundedRectangle(cornerRadius: RoomInk.sheetRadius).strokeBorder(RoomInk.line).allowsHitTesting(false) }
    }

    private var outlook: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s11) {
            HStack(alignment: .lastTextBaseline) {
                Text("Room outlook").font(.system(.title3, weight: .bold)).foregroundStyle(RoomInk.ink)
                Spacer()
                RoomCaption(title: "Projection", color: RoomInk.muted)
            }
            let forecast = studio.forecast
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: RoomSpace.s8)) : AnyLayout(HStackLayout(spacing: RoomSpace.s7))
            layout {
                RoomMeter(label: "Peak floor", value: "\(forecast.peakOccupancy)", unit: "guests", tint: RoomInk.lime, fill: RoomInk.stone, ratio: Double(forecast.peakOccupancy) / Double(max(1,forecast.capacity)))
                RoomMeter(label: "Door wait", value: "\(forecast.waitMinutes)", unit: "min", tint: RoomInk.darkOrange, fill: RoomInk.blush, ratio: Double(forecast.waitMinutes) / Double(max(30,forecast.waitMinutes)))
                RoomMeter(label: "Guest mood", value: "\(forecast.satisfaction)", unit: "/100", tint: RoomInk.teal, fill: RoomInk.mist, ratio: Double(forecast.satisfaction) / 100)
            }
        }
    }

    private var departments: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s7) {
            HStack {
                Text("Departments").font(.system(.title3, weight: .bold)).foregroundStyle(RoomInk.ink)
                Spacer()
                Button { router.tab = .workbench } label: {
                    HStack(spacing: RoomSpace.s4) {
                        Text("View all")
                        Image(systemName: "arrow.right")
                    }.font(.caption.weight(.semibold))
                }.buttonStyle(.plain).foregroundStyle(RoomInk.darkOrange)
            }
            department("Floor & zones", detail: studio.plan.floor.title, icon: "square.3.layers.3d", section: .floor)
            department("Music & talent", detail: studio.plan.music.title, icon: "record.circle", section: .music)
            department("Crew roster", detail: "\(studio.plan.floorCrew + studio.plan.barCrew + studio.plan.doorCrew) on shift", icon: "person.2", section: .team)
        }
    }

    private func department(_ name: String, detail: String, icon: String, section: RoomDepartment) -> some View {
        Button { router.edit(section) } label: {
            HStack(spacing: RoomSpace.s12) {
                Image(systemName: icon).foregroundStyle(RoomInk.darkOrange).font(.system(size: 18, weight: .medium))
                    .frame(width: 36, height: 36).background(RoomInk.blush, in: RoundedRectangle(cornerRadius: RoomRadius.r9))
                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(RoomInk.ink)
                Spacer()
                Text(detail).font(.caption).foregroundStyle(RoomInk.muted).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(RoomInk.muted)
            }
            .padding(.vertical, RoomSpace.s7).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(RoomInk.line).frame(height: 0.6) }
        }.buttonStyle(.plain)
    }
}

private struct RoomMeter: View {
    let label: String
    let value: String
    let unit: String
    let tint: Color
    let fill: Color
    let ratio: Double

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s7) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(tint)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: RoomSpace.s3) {
                    Text(value).font(.roomCode(25, weight: .bold))
                    Text(unit).font(.roomCode(9))
                }
                VStack(alignment: .leading, spacing: RoomSpace.s0) {
                    Text(value).font(.roomCode(23, weight: .bold))
                    Text(unit).font(.roomCode(9))
                }
            }.foregroundStyle(RoomInk.ink)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.15))
                    Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, ratio)))
                }
            }.frame(height: 3).accessibilityHidden(true)
        }
        .padding(.horizontal, RoomSpace.s11).padding(.vertical, RoomSpace.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        .accessibilityElement(children: .combine)
    }
}
