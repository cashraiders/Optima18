import XCTest
import SceneKit
@testable import nightclubmanager

@MainActor
final class HallTests: XCTestCase {
    func testConcurrentRequestsWaitForTheSameTemplate() async throws {
        let library = HallLibrary()
        let requests = (0..<8).map { _ in
            Task { @MainActor in
                await library.prepare()
                return library.asset.map { ObjectIdentifier($0.root) }
            }
        }
        for request in requests {
            let identity = await request.value
            XCTAssertNotNil(identity)
            XCTAssertEqual(identity, library.asset.map { ObjectIdentifier($0.root) })
        }
        XCTAssertFalse(library.failed)
    }

    func testEveryMeshHasOneMeaningAndEveryZoneHasAnEditor() {
        let names = HallArea.allCases.flatMap(\.nodes)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Set(HallArea.allCases.compactMap(\.zone)), Set(RoomtoneZone.allCases))
        for area in HallArea.allCases {
            for name in area.nodes { XCTAssertEqual(HallArea.resolve(name), area) }
        }
        XCTAssertNil(HallArea.resolve("Building"))
        for floor in RoomtoneFloor.allCases {
            var plan = RoomtonePlan()
            plan.floor = floor
            let sample = HallState(plan: plan, forecast: RoomtoneProjection.calculate(plan))
            XCTAssertEqual(HallArea.resolve(sample.floor), .floor)
        }
    }

    func testCrowdIsBoundedAndFollowsTheShift() {
        let plan = RoomtonePlan()
        let closed = HallState(plan: plan, inside: -1, queue: -1, orders: -1)
        XCTAssertEqual(closed.occupants + closed.waiting, 0)
        let full = HallState(plan: plan, inside: .max, queue: .max, orders: .max)
        XCTAssertEqual(full.occupants, 26)
        XCTAssertEqual(full.atBar, 3)
        XCTAssertEqual(full.waiting, 6)
        for i in 0..<(full.occupants + full.waiting) {
            let spot = full.position(i)
            XCTAssertTrue(abs(spot.point.x) < 10 && abs(spot.point.z) < 7)
            XCTAssertEqual(spot.area, i < 3 ? .bar : (i < 26 ? .floor : .entry))
        }
        var session = LiveShiftSession(plan: plan, seed: 17)
        XCTAssertTrue(session.advance(choice: nil))
        let shift = HallState(plan: plan, inside: session.inside, queue: session.queue, orders: session.orders)
        XCTAssertEqual(shift.inside, 11)
        XCTAssertEqual(shift.occupants, 2)
    }

    func testRehearsalTotalsNeverTurnIntoPendingOrders() {
        let plan = RoomtonePlan()
        let forecast = RoomtoneProjection.calculate(plan)
        XCTAssertGreaterThan(forecast.barServes, 0)
        let preview = HallState(plan: plan, forecast: forecast)
        XCTAssertEqual(preview.atBar, 0)
        XCTAssertEqual(preview.orders, 0)
        XCTAssertEqual(preview.inside, forecast.peakOccupancy)
        XCTAssertTrue(preview.summary.contains("Projected peaks"))
        let live = HallState(plan: plan, inside: 47, queue: 9, orders: 18)
        XCTAssertEqual(live.atBar, 1)
        XCTAssertTrue(live.summary.contains("18 open orders"))
    }

    func testLocalModelAndCameraMatchBlender() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "SolarHall", withExtension: "usdz"))
        let asset = try await HallAsset.load(url)
        let bounds = asset.root.boundingBox
        XCTAssertEqual(bounds.max.x - bounds.min.x, 20, accuracy: 0.02)
        XCTAssertEqual(bounds.max.z - bounds.min.z, 14, accuracy: 0.02)
        for name in HallArea.allCases.flatMap(\.nodes) {
            let part = try XCTUnwrap(asset.root.childNode(withName: name, recursively: true), name)
            XCTAssertNotNil(part.childNodes.first?.geometry, name)
        }
        let booth = try XCTUnwrap(asset.root.childNode(withName: "Booth", recursively: true))
        XCTAssertEqual(booth.worldPosition.z, -3.97, accuracy: 0.01)
        XCTAssertNotNil(UIImage(named: "SolarWall"))
        let view = HallRenderer(asset: asset)
        view.frame = CGRect(x: 0, y: 0, width: 350, height: 245)
        view.layoutIfNeeded()
        var plan = RoomtonePlan()
        for floor in RoomtoneFloor.allCases {
            plan.floor = floor
            let state = HallState(plan: plan, inside: 0, queue: 0, orders: 0)
            view.apply(state, focus: .floor, reset: 0, animate: false, active: true)
            XCTAssertFalse(view.isPlaying)
            let root = try XCTUnwrap(view.scene?.rootNode)
            let visible = HallArea.floor.nodes.dropFirst().filter { root.childNode(withName: $0, recursively: true)?.isHidden == false }
            XCTAssertEqual(visible, [state.floor])
        }
        let state = HallState(plan: plan, inside: 80, queue: 17, orders: 3)
        view.apply(state, focus: .stage, reset: 0, animate: true, active: true)
        let count = view.scene?.rootNode.childNodes.count
        XCTAssertTrue(view.isPlaying)
        let guest = try XCTUnwrap(view.scene?.rootNode.childNodes.first { $0.name == "Guest" })
        guest.simdPosition.y += 0.06
        view.apply(state, focus: .stage, reset: 0, animate: false, active: false)
        XCTAssertEqual(guest.simdPosition.y, state.position(0).point.y, accuracy: 0.001)
        let stagePosition = view.pointOfView?.simdPosition
        view.pointOfView?.simdPosition = [7, 8, 9]
        view.apply(state, focus: .stage, reset: 1, animate: false, active: true)
        XCTAssertEqual(view.pointOfView?.simdPosition, stagePosition)
        view.apply(state, focus: nil, reset: 1, animate: true, active: false)
        XCTAssertNil(view.selection)
        XCTAssertEqual(view.scene?.rootNode.childNodes.count, count)
        XCTAssertFalse(view.isPlaying)
        view.detach()
        XCTAssertNil(view.scene)
        XCTAssertNil(view.onSelect)
    }

    func testRepeatedHostRemovalReleasesCamerasAndViews() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "SolarHall", withExtension: "usdz"))
        let asset = try await HallAsset.load(url)
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        for _ in 0..<3 {
            weak var oldView: HallRenderer?
            weak var oldScene: SCNScene?
            autoreleasepool {
                let view = HallRenderer(asset: asset)
                view.frame = CGRect(x: 0, y: 0, width: 350, height: 245)
                host.addSubview(view)
                view.layoutIfNeeded()
                oldView = view
                oldScene = view.scene
                view.apply(HallState(plan: .init(), inside: 210, queue: 14, orders: 72),
                           focus: nil, reset: 0, animate: true, active: true)
                view.removeFromSuperview()
                view.detach()
            }
            SCNTransaction.flush()
            // UIKit releases render callbacks on a subsequent display cycle.
            for _ in 0..<40 where oldView != nil || oldScene != nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertNil(oldView)
            XCTAssertNil(oldScene)
        }
    }
}
