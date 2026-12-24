import SwiftUI

enum RoomDepartment: String, CaseIterable, Identifiable {
    case event, floor, music, team, bar, doors

    var id: Self { self }

    var title: String {
        switch self {
        case .event: "Night brief"
        case .floor: "Floor & lighting"
        case .music: "Music & bookings"
        case .team: "Shift crew"
        case .bar: "Bar service"
        case .doors: "Door policy"
        }
    }

    var symbol: String {
        switch self {
        case .event: "calendar"
        case .floor: "square.3.layers.3d"
        case .music: "record.circle"
        case .team: "person.3"
        case .bar: "waterbottle"
        case .doors: "door.left.hand.open"
        }
    }

    var explanation: String {
        switch self {
        case .event: "Set the date, theme and size of the night."
        case .floor: "Dress the dance floor and decide which rooms to open."
        case .music: "Set the sound, hire a resident DJ and book an optional guest."
        case .team: "Allocate staff to entry, bar service and the floor."
        case .bar: "Choose a service style and stock the opening shift."
        case .doors: "Set the arrival pattern and the number of people on the door."
        }
    }

    func summary(of plan: RoomtonePlan) -> String {
        switch self {
        case .event: "\(plan.theme.title) · \(plan.expectedGuests.formatted()) guests"
        case .floor: "\(plan.floor.title) · \(plan.zones.count + 1) open \(plan.zones.count == 0 ? "room" : "rooms")"
        case .music: "\(plan.music.title) · \(plan.dj.title)"
        case .team: "\(plan.doorCrew) door · \(plan.barCrew) bar · \(plan.floorCrew) floor"
        case .bar: "\(plan.bar.title) · \(plan.stock.formatted()) serves"
        case .doors: "\(plan.arrival.title) · \(plan.doorCrew) on door"
        }
    }
}

struct RoomWorkbenchView: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var router: RoomtoneCoordinator
    @EnvironmentObject private var venue: RoomtoneVenueContainer
    @State private var showOperations = false
    @State private var showNights = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s22) {
                VStack(alignment: .leading, spacing: RoomSpace.s6) {
                    Text("Night plan")
                        .font(.system(.largeTitle, design: .default, weight: .bold))
                        .tracking(-1.1)
                        .foregroundStyle(RoomInk.darkOrange)
                        .accessibilityAddTraits(.isHeader)
                    Text(studio.plan.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(RoomInk.ink)
                    Text("\(studio.plan.eventDate.formatted(.dateTime.locale(RoomClock.locale).weekday(.abbreviated).month(.abbreviated).day()))  ·  \(studio.plan.durationHours)-hour shift")
                        .font(.subheadline)
                        .foregroundStyle(RoomInk.muted)
                }
                nightFiles()
                RoomtoneFloorPlate(floor: studio.plan.floor, lighting: studio.plan.lighting, zones: studio.plan.zones)
                VStack(alignment: .leading, spacing: RoomSpace.s0) {
                    BenchHeading("Departments")
                        .padding(.bottom, RoomSpace.s4)
                    ForEach(RoomDepartment.allCases) { section in
                        Button { router.edit(section) } label: {
                            BenchModuleRow(title: section.title, subtitle: section.summary(of: studio.plan), symbol: section.symbol)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("department." + section.rawValue)
                        Divider().overlay(RoomInk.line)
                    }
                }
                VStack(alignment: .leading, spacing: RoomSpace.s12) {
                    BenchHeading("Rehearsal")
                    setupSearch()
                    Button {
                        router.showRun(studio.runRehearsal())
                    } label: {
                        Label("Run this plan", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 49)
                            .foregroundStyle(RoomInk.onAccent)
                            .background(RoomInk.orange, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
                    }
                    .buttonStyle(.plain)
                    Button { router.presentation = .lab } label: {
                        BenchModuleRow(title: "Scenario lab", subtitle: "Compare how a change affects this plan.", symbol: "slider.horizontal.3")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, RoomSpace.s20)
            .padding(.top, RoomSpace.s12)
            .padding(.bottom, RoomSpace.s28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background { RoomPaper() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Operations") { showOperations = true }
                    .foregroundStyle(RoomInk.darkOrange)
                    .accessibilityIdentifier("workbench.operations")
            }
        }
        .fullScreenCover(isPresented: $showOperations) {
            OperationsHome(store: venue.operations)
        }
        .fullScreenCover(isPresented: $showNights, onDismiss: { venue.nights.close() }) {
            NightFilesHome(store: venue.nights)
        }
    }

    private func nightFiles() -> some View {
        Button { showNights = true } label: {
            BenchModuleRow(title: "Night files", subtitle: "Tables, finances and shift handover", symbol: "folder")
                .padding(.horizontal, RoomSpace.s14)
                .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workbench.nights")
    }

    private func setupSearch() -> some View {
        NavigationLink {
            PlanSearchDesk(request: PlanSearchRequest(source: studio.plan))
        } label: {
            BenchModuleRow(title: "Find a setup", subtitle: "Compare crew and service options within budget.", symbol: "scope")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workbench.search")
    }
}
