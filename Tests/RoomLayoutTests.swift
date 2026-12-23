import XCTest
import SwiftUI
@testable import nightclubmanager

/// Capture production views at the actual simulator window size. This complements
/// the interaction suite and does not add a preview mode to the application.
@MainActor
final class RoomLayoutTests: XCTestCase {
    private func renderer(in view: UIView) -> HallRenderer? {
        if let hall = view as? HallRenderer { return hall }
        for child in view.subviews {
            if let hall = renderer(in: child) { return hall }
        }
        return nil
    }

    // A cold Metal layer can still show the empty radial gradient after layout.
    // Sample the actual window, including the SceneKit layer, before attaching it.
    private func hasRenderedHall(_ image: UIImage, in window: UIWindow) -> Bool {
        guard let hall = renderer(in: window), !hall.bounds.isEmpty else { return false }
        let frame = hall.convert(hall.bounds, to: window)
        let pixels = frame.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        guard let crop = image.cgImage?.cropping(to: pixels),
              let sample = CGContext(data: nil, width: 40, height: 32, bitsPerComponent: 8,
                                     bytesPerRow: 40 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        sample.draw(crop, in: CGRect(x: 0, y: 0, width: 40, height: 32))
        guard let bytes = sample.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        var lit = 0
        for index in stride(from: 0, to: 40 * 32 * 4, by: 4) {
            if max(bytes[index], bytes[index + 1], bytes[index + 2]) > 120 { lit += 1 }
        }
        return lit > 45
    }

    func testVenueScreensInDeviceWindow() async throws {
        let suite = "Roomtone.Windows." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let venue = RoomtoneVenueContainer(defaults: defaults)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let oldKey = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        defer {
            window.isHidden = true
            window.rootViewController = nil
            oldKey?.makeKey()
            venue.resetVenue()
            defaults.removePersistentDomain(forName: suite)
        }

        func capture<V: View>(_ name: String, _ screen: V, large: Bool = false) async throws {
            let view = screen
                .environmentObject(venue.liveShift).environmentObject(venue.studio)
                .environmentObject(venue.router).environmentObject(venue.library)
                .environmentObject(venue.benchmarks).environmentObject(venue)
                .environment(\.locale, RoomClock.locale)
                .environment(\.dynamicTypeSize, large ? .accessibility1 : .large)
                .defaultAppStorage(defaults).tint(RoomInk.orange)
            let controller = UIHostingController(rootView: view)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(430))
            window.layoutIfNeeded()
            let bounds = window.bounds
            XCTAssertGreaterThan(bounds.height, 400)
            XCTAssertEqual(controller.view.bounds.width, bounds.width, accuracy: 1)
            let renderer = UIGraphicsImageRenderer(bounds: bounds)
            func snapshot() -> UIImage {
                renderer.image { _ in
                    _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
                }
            }
            var image = snapshot()
            if ["Desk", "Stage", "LargeType", "Brief", "Cue", "RunSheet"].contains(name) {
                for _ in 0..<18 {
                    if hasRenderedHall(image, in: window) { break }
                    try await Task.sleep(for: .milliseconds(350))
                    image = snapshot()
                }
                XCTAssertTrue(hasRenderedHall(image, in: window), "Model missing in " + name)
            }
            let png = try XCTUnwrap(image.pngData())
            XCTAssertGreaterThan(png.count, 10_000, name)
            let item = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            item.lifetime = .keepAlways
            item.name = "StoreWindow-" + name
            add(item)
            window.isHidden = true
            window.rootViewController = nil
        }

        await HallLibrary.shared.prepare()
        XCTAssertNotNil(HallLibrary.shared.asset)
        defaults.set(true, forKey: RoomtoneCoordinator.guideKey)
        let plan = venue.studio.plan
        let run = venue.studio.runRehearsal()
        venue.studio.editPlan { $0.doorCrew += 1 }
        venue.studio.runRehearsal()
        for (tab, name) in [(DeskTab.desk, "Desk"), (.workbench, "Workbench"), (.reports, "Reports"),
                            (.library, "Library"), (.settings, "Settings")] {
            venue.router.tab = tab
            try await capture(name, RoomtoneVenueShell())
        }
        venue.router.tab = .desk
        for department in RoomDepartment.allCases {
            try await capture(department.rawValue, NavigationStack { RoomPlanEditor(section: department) })
        }
        try await capture("Rehearsal", NavigationStack { RoomRehearsalReadout(run: run) })
        try await capture("Sensitivity", RoomSensitivityLab())
        try await capture("Templates", RoomTemplateShelf(templates: venue.library.templates))
        let bill = try XCTUnwrap(venue.library.templates.first)
        try await capture("Roster", RoomRosterEditor(original: bill, current: bill) { _ in })
        try await capture("Source", RoomCueSourceEditor(library: venue.library))
        try await capture("Stage", HallEditor(plan: plan, area: .stage))
        try await capture("LargeType", HallEditor(plan: plan, area: .entry), large: true)
        let operations = venue.operations
        let program = try ShowArranger(book: operations.book.program, plan: plan).arrange(.init(order: .headline))
        operations.binding(\.program).wrappedValue = program
        operations.binding(\.guests).wrappedValue = try GuestBook.fromDesk(plan)
        XCTAssertEqual(operations.revision, 2)
        try await capture("RunSheet", NavigationStack {
            ShowPlayback(night: ShowNight(plan: plan, book: operations.book.program))
        })
        try await capture("OpeningCheck", NavigationStack {
            OpeningCheck(store: operations, plan: plan)
        })

        func live() -> some View {
            NavigationStack {
                LiveShiftView { plan, inside, queue, orders in
                    ShiftHall(state: .init(plan: plan, inside: inside, queue: queue, orders: orders))
                }
            }
        }
        try await capture("Brief", live())
        venue.liveShift.start(plan: plan, seed: 17)
        venue.liveShift.step()
        try await capture("Cue", live())
        for hour in 0..<plan.durationHours {
            venue.liveShift.step(choice: hour == 0 ? 0 : 1)
            venue.liveShift.jump()
        }
        XCTAssertEqual(venue.liveShift.completedCount, 1)
        XCTAssertEqual(venue.liveShift.openingBudget, 357)
        try await capture("Closing", live())
        try await capture("History", ShiftHistorySheet { _ in })
    }
}
