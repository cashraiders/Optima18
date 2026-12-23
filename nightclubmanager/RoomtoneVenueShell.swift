import SwiftUI

/// SwiftUI owns routes and presentation. UIKit controllers only own the
/// immediate interaction state of their embedded chart or drawing.
struct RoomtoneVenueShell: View {
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var router: RoomtoneCoordinator
    @AppStorage(RoomtoneCoordinator.guideKey) private var didLearnDesk = false

    var body: some View {
        Group {
            if !didLearnDesk {
                RoomDeskGuide { didLearnDesk = true }
            } else {
                tabs
            }
        }
        .alert("Local storage", isPresented: Binding(
            get: { studio.storageNotice != nil },
            set: { if !$0 { studio.storageNotice = nil } }
        )) {
            Button("OK") { studio.storageNotice = nil }
        } message: { Text(studio.storageNotice ?? "") }
    }

    private var tabs: some View {
        TabView(selection: $router.tab) {
            NavigationStack { RoomNightDesk() }
                .tabItem { Label("Desk", systemImage: "dial.medium") }.tag(DeskTab.desk)
            NavigationStack { RoomWorkbenchView() }
                .tabItem { Label("Workbench", systemImage: "slider.horizontal.3") }.tag(DeskTab.workbench)
            NavigationStack { RoomReportShelf() }
                .tabItem { Label("Reports", systemImage: "chart.bar.xaxis") }.tag(DeskTab.reports)
            NavigationStack { RoomLibraryView() }
                .tabItem { Label("Library", systemImage: "rectangle.stack") }.tag(DeskTab.library)
            NavigationStack { RoomPreferences() }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(DeskTab.settings)
        }
        .sheet(item: $router.presentation) { page in
            switch page {
            case .report(let run):
                NavigationStack { RoomRehearsalReadout(run: run) }
            case .editor(let section):
                NavigationStack { RoomPlanEditor(section: section) }
            case .lab:
                RoomSensitivityLab()
            }
        }
    }
}
