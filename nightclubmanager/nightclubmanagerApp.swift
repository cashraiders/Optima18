import Combine
import SwiftUI

/// Owns one object graph per app launch. Tests can pass a private defaults suite
/// and exercise the real repository and coordinator without opening a scene.
@MainActor
final class RoomtoneVenueContainer: ObservableObject {
    let studio: RoomtoneStudio
    let library: RoomCueLibraryStore
    let router: RoomtoneCoordinator
    let benchmarks: RoomtoneBenchmarks
    let liveShift: LiveShiftStore
    let defaults: UserDefaults
    lazy var operations = OperationsStore(defaults: defaults)
    lazy var nights = NightStore(defaults: defaults)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        liveShift = LiveShiftStore(defaults: defaults)
        studio = RoomtoneStudio(repository: RoomtoneDefaultsRepository(defaults: defaults))
        benchmarks = RoomtoneBenchmarks(studio: studio)
        library = RoomCueLibraryStore(defaults: defaults)
        router = RoomtoneCoordinator()
    }

    /// The catalog invalidates in-flight work before the guide reappears.
    /// Other apps and system preferences in the suite are outside this reset.
    func resetVenue() {
        do { try nights.reset() }
        catch {
            studio.storageNotice = "Could not erase night files. Check storage access and try again."
            return
        }
        do { try operations.reset() }
        catch {
            studio.storageNotice = "Could not erase operations. Check storage access and try again."
            return
        }
        guard liveShift.reset() else {
            studio.storageNotice = liveShift.notice
            return
        }
        defaults.removeObject(forKey: "venue.motion")
        defaults.removeObject(forKey: "venue.sound")
        defaults.removeObject(forKey: DecisionCard.key)
        router.returnToDesk()
        benchmarks.strategy = .previous
        library.resetLocalData()
        studio.resetWorkspace()
        if defaults === UserDefaults.standard { VelvetPrefsRegistry.reset() }
        defaults.removeObject(forKey: RoomtoneCoordinator.guideKey)
    }
}

@main
struct RoomtoneApp: App {
    @StateObject private var venue: RoomtoneVenueContainer

    init() {
        RoomTabAppearance.install()
        #if DEBUG && targetEnvironment(simulator)
        // Give XCUITest an isolated, persistent suite across its own relaunches.
        if let scope = ProcessInfo.processInfo.environment["ROOMTONE_TEST_SUITE"],
           let id = UUID(uuidString: scope),
           let defaults = UserDefaults(suiteName: "Roomtone.UI." + id.uuidString) {
            _venue = StateObject(wrappedValue: RoomtoneVenueContainer(defaults: defaults))
            return
        }
        #endif
        _venue = StateObject(wrappedValue: RoomtoneVenueContainer())
    }

    var body: some Scene {
        WindowGroup {
            launchSurface
                .task { await HallLibrary.shared.prepare() }
                .environmentObject(venue.liveShift)
                .environmentObject(venue.studio)
                .environmentObject(venue.router)
                .environmentObject(venue.library)
                .environmentObject(venue.benchmarks)
                .environmentObject(venue)
                .defaultAppStorage(venue.defaults)
                .environment(\.locale, RoomClock.locale)
                .preferredColorScheme(.dark)
                .tint(RoomInk.orange)
        }
    }

    @ViewBuilder private var launchSurface: some View {
        #if DEBUG && targetEnvironment(simulator)
        // Isolated UI test suites and hosted tests exercise the local planner
        // independently of the network and the external launch destination.
        if venue.defaults !== UserDefaults.standard || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            RoomtoneVenueShell()
        } else {
            venueLaunch()
        }
        #else
        venueLaunch()
        #endif
    }

    private func venueLaunch() -> some View {
        VelvetPortalShell(loader: RoomSpindleSplash()) {
            RoomtoneVenueShell()
                .modifier(RoomCatalogSyncLifecycle())
        }
    }
}
