import SwiftUI

/// A turntable with a radial level meter. The display link is scoped to the
/// splash and stops on dismissal. Reduce Motion freezes a complete frame.
struct RoomSpindleSplash: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("venue.motion") private var motion = true
    private var quiet: Bool { reduced || !motion }
    @State private var started = Date()

    var body: some View {
        VStack(spacing: RoomSpace.s21) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: quiet)) { timeline in
                let phase = quiet ? 0 : timeline.date.timeIntervalSince(started) * 4
                Canvas { graphics, size in
                    graphics.translateBy(x: size.width / 2, y: size.height / 2)
                    graphics.fill(Path(ellipseIn: CGRect(x: -56, y: -56, width: 112, height: 112)),
                                  with: .color(RoomInk.night))
                    for groove in 0..<6 {
                        let radius = CGFloat(52 - groove * 4)
                        let disc = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
                        graphics.stroke(Path(ellipseIn: disc), with: .color(RoomInk.line), lineWidth: 0.8)
                    }
                    for tick in 0..<72 {
                        var arm = graphics
                        let angle = Double(tick) * Double.pi / 36
                        arm.rotate(by: .radians(angle))
                        let wave = 0.5 + 0.5 * sin(phase * 2 + angle * 5)
                        let length = 5 + 18 * wave * wave
                        let bar = CGRect(x: -1.6, y: -62 - length, width: 3.2, height: length)
                        arm.fill(Path(roundedRect: bar, cornerRadius: RoomRadius.r2), with: .color(
                            tick.isMultiple(of: 9) ? RoomInk.teal : RoomInk.orange.opacity(0.42 + wave * 0.58)))
                    }
                    graphics.rotate(by: .radians(phase))
                    graphics.fill(Path(ellipseIn: CGRect(x: -23, y: -23, width: 46, height: 46)),
                                  with: .color(RoomInk.orange))
                    graphics.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)),
                                  with: .color(RoomInk.night))
                    graphics.fill(Path(ellipseIn: CGRect(x: 10, y: -9, width: 5, height: 5)),
                                  with: .color(RoomInk.onDark))
                }
            }.frame(width: 188, height: 188)
            Text("ROOMTONE").font(.system(size: 22, weight: .heavy)).tracking(3).foregroundStyle(RoomInk.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoomPaper())
        .accessibilityElement(children: .ignore).accessibilityLabel("Opening Roomtone")
    }
}

struct RoomDeskGuide: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @State private var lights: RoomtoneLighting?
    let finish: () -> Void
    @State private var page = 0
    @ScaledMetric(relativeTo: .title) private var headingSize: CGFloat = 38

    var body: some View {
        VStack(spacing: RoomSpace.s0) {
            HStack(spacing: RoomSpace.s9) {
                RoomSignalMark()
                Text("ROOMTONE").font(.headline.weight(.heavy)).tracking(1.7)
                Spacer()
                Button(action: finish) {
                    Text("Skip guide").font(.subheadline)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
            }.padding(.horizontal, RoomInk.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s16) {
                    cover
                    RoomCaption(title: page == 0 ? "01 / 02    Build a plan" : "02 / 02    Rehearse the shift", color: RoomInk.darkOrange)
                    Text(page == 0 ? "Set the room." : "Read the rush.").font(.roomDisplay(headingSize)).tracking(-1)
                    Text(page == 0
                         ? "Choose the lighting for your first shift. You can change it later by tapping the stage on the night desk."
                         : "Start a live shift and decide what to do when a queue builds up. Run a rehearsal first to see the busiest hour.")
                        .font(.body).foregroundStyle(RoomInk.muted).fixedSize(horizontal: false, vertical: true)
                    if page == 0 {
                        Picker("Lighting", selection: Binding(
                            get: { lights ?? studio.plan.lighting },
                            set: { lights = $0 }
                        )) {
                            ForEach(RoomtoneLighting.allCases) { light in Text(light.title).tag(light) }
                        }.pickerStyle(.menu).tint(RoomInk.ink).accessibilityIdentifier("guide.lighting")
                            .frame(minHeight: 44).padding(.horizontal, RoomSpace.s12)
                            .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r10))
                        Text((lights ?? studio.plan.lighting).detail).font(.callout).foregroundStyle(RoomInk.teal)
                    }
                    HStack(alignment: .top, spacing: RoomSpace.s12) {
                        Image(systemName: page == 0 ? "slider.horizontal.3" : "chart.bar.xaxis")
                            .foregroundStyle(RoomInk.darkOrange).font(.title3)
                        Text(page == 0
                             ? "Open Workbench to set the floor, music, bookings, crew, bar and arrivals."
                             : "Open Reports to inspect a saved take, restore its setup or share the shift brief.")
                            .font(.subheadline)
                    }.padding(RoomSpace.s15).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
                }.padding(RoomInk.gutter).frame(maxWidth: 590).frame(maxWidth: .infinity)
            }
            Button {
                if page == 0 { page = 1 } else {
                    if let lights {
                        studio.editPlan { $0.lighting = lights }
                        guard studio.plan.lighting == lights else { return }
                    }
                    finish()
                }
            } label: {
                RoomActionLabel(title: page == 0 ? "Continue" : "Open night desk", symbol: page == 0 ? "arrow.forward.circle" : "dial.medium")
            }.buttonStyle(.plain).padding(.horizontal, RoomInk.gutter).padding(.vertical, RoomSpace.s10)
                .accessibilityIdentifier("guide.advance")
        }.foregroundStyle(RoomInk.ink).background(RoomPaper())
    }

    private var cover: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Image(page == 0 ? "SolarWall" : "DeckSleeve").resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped()
            }
            if page == 1 {
                LinearGradient(colors: [RoomInk.night.opacity(0.98), RoomInk.night.opacity(0.3)], startPoint: .bottom, endPoint: .top)
                VStack(alignment: .leading, spacing: RoomSpace.s9) {
                    RoomCaption(title: "Reading a rehearsal", color: RoomInk.lime)
                    Label("Floor load", systemImage: "person.2")
                    Label("Door queue", systemImage: "clock")
                    Label("Bar demand", systemImage: "cup.and.saucer")
                }.font(.headline).foregroundStyle(RoomInk.onDark).padding(RoomSpace.s18)
            }
        }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
    }
}
