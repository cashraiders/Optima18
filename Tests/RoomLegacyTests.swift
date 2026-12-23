import SwiftUI
import UIKit
import XCTest
@testable import nightclubmanager

/// Regression coverage for the UIKit rendering layer, including the value-only
/// boundary that supplies its inputs from a saved SwiftUI rehearsal.
final class RoomLegacyTests: XCTestCase {
    func testBlueprintCapacityMatchesProjectionForEveryFloorAndZoneCombination() {
        let zones = RoomtoneZone.allCases
        for layout in RoomtoneFloor.allCases {
            for mask in 0..<(1 << zones.count) {
                var plan = RoomtonePlan()
                plan.floor = layout
                plan.zones = Set(zones.indices.filter { (mask & (1 << $0)) != 0 }.map { zones[$0] })
                let plate = RoomBlueprint(floor: layout, lighting: plan.lighting, zones: plan.zones)
                XCTAssertEqual(plate.capacity, RoomtoneProjection.calculate(plan).capacity)
                XCTAssertTrue(plate.isOpen(.main))
                for zone in zones {
                    XCTAssertEqual(plate.isOpen(.annex(zone)), plan.zones.contains(zone))
                    XCTAssertTrue(plate.inspection(of: .annex(zone)).contains(String(zone.places)))
                }
            }
        }
    }

    func testDrawingAndHitAreasAreDistinctAndContained() {
        let canvas = CGRect(origin: .zero, size: RoomBlueprint.drawingSize)
        let bays = RoomBlueprint.Bay.inReadingOrder
        XCTAssertEqual(bays.count, RoomtoneZone.allCases.count + 1)
        for bay in bays {
            XCTAssertTrue(canvas.contains(bay.drawingBounds))
            XCTAssertGreaterThanOrEqual(bay.drawingBounds.height, 44)
            for other in bays where bay != other {
                XCTAssertFalse(bay.drawingBounds.intersects(other.drawingBounds))
            }
        }
    }

    func testSavedHourOrderAndPeakTieAcrossMidnight() {
        let ledger = RoomTraceLedger(forecast: savedNight())
        XCTAssertEqual(ledger.levels, [20, 40, 40])
        XCTAssertEqual(ledger.cursor, 1)
        XCTAssertEqual(ledger.peakLegend, "Peak 00:00")
        XCTAssertEqual(ledger.heightRatio(at: 0), 0.5)
        XCTAssertEqual(ledger.heightRatio(at: 1), 1)
        XCTAssertTrue(ledger.selectedContext?.contains("78/100") == true)
        XCTAssertEqual(ledger.readingText(at: 0), "23:00 · 20 guests inside at peak")
    }

    func testInspectorRetainsLastValidHourAndShowsAdmissionContext() {
        var ledger = RoomTraceLedger(forecast: savedNight(), channel: .queue)
        XCTAssertEqual(ledger.peakIndex, 0)
        ledger.inspect(hourAt: 2)
        ledger.inspect(hourAt: 3)
        ledger.inspect(hourAt: -1)
        XCTAssertEqual(ledger.cursor, 2)
        XCTAssertEqual(ledger.selectedContext, "5 arrivals · 8 admitted this hour")
        XCTAssertEqual(ledger.heightRatio(at: 4), 0)
    }

    func testBarLedgerUsesServesAndSingularUnits() {
        var ledger = RoomTraceLedger(forecast: savedNight(), channel: .bar)
        XCTAssertEqual(ledger.levels, [1, 4, 5])
        XCTAssertEqual(ledger.cursor, 2)
        XCTAssertTrue(ledger.selectedContext?.contains("50") == true)
        ledger.inspect(hourAt: 0)
        XCTAssertEqual(ledger.readingText(at: 0), "23:00 · 1 serve")
    }

    func testZeroQueueHasNoFabricatedPeakOrBar() {
        var plan = RoomtonePlan()
        plan.expectedGuests = 40
        plan.doorCrew = 10
        let reading = RoomTraceLedger(forecast: RoomtoneProjection.calculate(plan), channel: .queue)
        XCTAssertEqual(reading.levels.max(), 0)
        XCTAssertNil(reading.peakIndex)
        XCTAssertEqual(reading.cursor, 0)
        XCTAssertEqual(reading.heightRatio(at: 0), 0)
    }

    func testArchiveWithoutHourlySamplesHasNoSelection() throws {
        let record = RoomtoneForecast(maxQueue: 0, waitMinutes: 0, satisfaction: 0, peakOccupancy: 0,
                                      capacity: 0, barServes: 0, net: 0, hours: [], notes: [])
        let ledger = RoomTraceLedger(forecast: record)
        XCTAssertNil(ledger.cursor)
        XCTAssertNil(ledger.selectedContext)
        XCTAssertEqual(ledger.peakLegend, "No peak")
        XCTAssertEqual(ledger.heightRatio(at: 0), 0)
    }

    @MainActor
    func testBitmapCacheReusesRasterAndSeparatesLightingFloorZoneAndScale() async throws {
        let renderer = RoomPlateEngraver()
        let size = RoomBlueprint.drawingSize
        let first = RoomBlueprint(floor: .rings, lighting: .amber, zones: [.lounge])
        let image = try XCTUnwrap(renderer.plate(for: first, size: size, scale: 1))
        XCTAssertTrue(image === renderer.plate(for: first, size: size, scale: 1))
        XCTAssertNil(renderer.plate(for: first, size: .zero, scale: 1))
        XCTAssertNil(renderer.plate(for: first, size: size, scale: 0))
        let retina = try XCTUnwrap(renderer.plate(for: first, size: size, scale: 2))
        XCTAssertEqual(retina.cgImage?.width, Int(size.width) * 2)
        XCTAssertFalse(image === retina)
        for floor in RoomtoneFloor.allCases {
            for light in RoomtoneLighting.allCases {
                let revised = RoomBlueprint(floor: floor, lighting: light, zones: [.terrace])
                let variant = try XCTUnwrap(renderer.plate(for: revised, size: size, scale: 1))
                XCTAssertFalse(image === variant)
                XCTAssertEqual(image.size, variant.size)
            }
        }
    }

    @MainActor
    func testFloorSelectionTravelsThroughBindingAndDismantles() async throws {
        let plan = RoomBlueprint(floor: .runway, lighting: .prism, zones: [.lounge])
        let view = RoomPlateView(frame: CGRect(origin: .zero, size: RoomBlueprint.drawingSize))
        var selected: RoomBlueprint.Bay?
        let adapter = RoomPlateAdapter(plan: plan, inspected: Binding(get: { selected }, set: { selected = $0 }))
        let bridge = adapter.makeCoordinator()
        view.delegate = bridge
        view.display(plan, inspecting: selected)
        view.layoutIfNeeded()
        XCTAssertEqual(view.controls.count, RoomBlueprint.Bay.inReadingOrder.count)
        for (index, control) in view.controls.enumerated() {
            let bay = RoomBlueprint.Bay.inReadingOrder[index]
            XCTAssertEqual(control.frame, bay.drawingBounds)
            control.sendActions(for: .touchUpInside)
            XCTAssertEqual(selected, bay)
            view.display(plan, inspecting: selected)
            XCTAssertTrue(control.isSelected)
            XCTAssertEqual(control.accessibilityValue, plan.inspection(of: bay))
        }
        RoomPlateAdapter.dismantleUIView(view, coordinator: bridge)
        XCTAssertNil(view.delegate)
    }

    @MainActor
    func testTraceSegmentAndHourSelectionsReachTheSwiftUIBinding() async throws {
        var reading = RoomTraceLedger(forecast: savedNight())
        let adapter = RoomTraceAdapter(ledger: Binding(get: { reading }, set: { reading = $0 }))
        let bridge = adapter.makeCoordinator()
        let controller = RoomTraceController(ledger: reading)
        controller.delegate = bridge
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 148)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.columns.count, 3)
        for channel in RoomTraceChannel.allCases {
            controller.selector.selectedSegmentIndex = channel.rawValue
            controller.selector.sendActions(for: .valueChanged)
            XCTAssertEqual(reading.channel, channel)
            for (index, column) in controller.columns.enumerated() {
                column.sendActions(for: .touchUpInside)
                XCTAssertEqual(reading.cursor, index)
                XCTAssertTrue(column.isSelected)
                XCTAssertTrue(column.accessibilityTraits.contains(.selected))
                XCTAssertEqual(column.accessibilityLabel, reading.readingText(at: index))
            }
        }
        let updated = RoomTraceLedger(forecast: RoomtoneProjection.calculate(RoomtonePlan()))
        controller.display(updated)
        XCTAssertEqual(controller.columns.count, updated.levels.count)
        controller.display(reading)
        XCTAssertEqual(controller.columns.count, 3)
        RoomTraceAdapter.dismantleUIViewController(controller, coordinator: bridge)
        XCTAssertNil(controller.delegate)
    }

    @MainActor
    func testControlsAndCoordinatorsReleaseWithoutRetainCycles() async {
        weak var timeline: RoomTraceController?
        weak var chartBridge: RoomTraceAdapter.Coordinator?
        weak var floorView: RoomPlateView?
        weak var floorBridge: RoomPlateAdapter.Coordinator?
        autoreleasepool {
            let plan = RoomBlueprint(floor: .rings, lighting: .wash, zones: [])
            let ledger = RoomTraceLedger(forecast: savedNight())
            let controller = RoomTraceController(ledger: ledger)
            let chart = RoomTraceAdapter(ledger: .constant(ledger)).makeCoordinator()
            controller.delegate = chart
            controller.loadViewIfNeeded()
            timeline = controller
            chartBridge = chart
            let plate = RoomPlateView(frame: CGRect(origin: .zero, size: RoomBlueprint.drawingSize))
            let inspector = RoomPlateAdapter(plan: plan, inspected: .constant(nil)).makeCoordinator()
            plate.delegate = inspector
            plate.display(plan, inspecting: .main)
            plate.layoutIfNeeded()
            floorView = plate
            floorBridge = inspector
        }
        XCTAssertNil(chartBridge)
        XCTAssertNil(timeline)
        XCTAssertNil(floorBridge)
        XCTAssertNil(floorView)
    }

    private func savedNight() -> RoomtoneForecast {
        let hours = [
            RoomtoneHour(id: 5, clock: "23:00", arrivals: 24, admitted: 20, occupancy: 20, queue: 4, serves: 1, satisfaction: 67),
            RoomtoneHour(id: 7, clock: "00:00", arrivals: 20, admitted: 21, occupancy: 40, queue: 3, serves: 4, satisfaction: 78),
            RoomtoneHour(id: 12, clock: "01:00", arrivals: 5, admitted: 8, occupancy: 40, queue: 0, serves: 5, satisfaction: 94)
        ]
        return RoomtoneForecast(maxQueue: 4, waitMinutes: 15, satisfaction: 83, peakOccupancy: 40,
                                capacity: 50, barServes: 10, net: 200, hours: hours, notes: [])
    }
}
