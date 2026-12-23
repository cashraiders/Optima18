import CoreGraphics
import Foundation

/// Hourly metrics use two distinct aggregation rules. Occupancy and queue
/// readings are snapshots of peaks. Drink service is cumulative within an hour.
nonisolated enum RoomTraceChannel: Int, CaseIterable {
    case floor, queue, bar

    var title: String {
        switch self {
        case .floor: "Floor"
        case .queue: "Queue"
        case .bar: "Bar"
        }
    }

    func reading(at hour: RoomtoneHour) -> Int {
        switch self {
        case .floor: hour.occupancy
        case .queue: hour.queue
        case .bar: hour.serves
        }
    }

    func unit(for count: Int) -> String {
        switch self {
        case .floor: count == 1 ? "guest inside at peak" : "guests inside at peak"
        case .queue: "waiting at peak"
        case .bar: count == 1 ? "serve" : "serves"
        }
    }
}

/// Value-type adapter shared by the UIKit timeline and the SwiftUI detail panel.
/// The cursor uses array offsets so midnight and non-sequential archived IDs
/// cannot reorder a shift or redirect a tap to another hour.
nonisolated struct RoomTraceLedger: Equatable {
    let forecast: RoomtoneForecast
    let channel: RoomTraceChannel
    let levels: [Int]
    let peakIndex: Int?
    private(set) var cursor: Int?

    init(forecast: RoomtoneForecast, channel: RoomTraceChannel = .floor) {
        self.forecast = forecast
        self.channel = channel
        let levels = forecast.hours.map { max(0, channel.reading(at: $0)) }
        self.levels = levels
        // A flat zero series has no peak. Keep the first hour inspectable.
        if let highest = levels.max(), highest > 0 {
            peakIndex = levels.firstIndex(of: highest)
        } else {
            peakIndex = nil
        }
        cursor = peakIndex ?? levels.indices.first
    }

    mutating func inspect(hourAt index: Int) {
        guard levels.indices.contains(index) else { return }
        cursor = index
    }

    /// Bar heights are relative to the busiest hour for this metric.
    /// A zero series has no artificial minimum-height bars.
    func heightRatio(at index: Int) -> CGFloat {
        guard let peakIndex, levels.indices.contains(index) else { return 0 }
        return CGFloat(levels[index]) / CGFloat(levels[peakIndex])
    }

    var peakLegend: String {
        guard let peakIndex else { return "No peak" }
        return "Peak " + forecast.hours[peakIndex].clock
    }

    func readingText(at index: Int) -> String {
        let amount = levels[index]
        return "\(forecast.hours[index].clock) · \(amount) \(channel.unit(for: amount))"
    }

    /// Local context is computed from the archived forecast, never the active
    /// working plan, which may have changed capacity between rehearsals.
    var selectedContext: String? {
        guard let cursor else { return nil }
        let hour = forecast.hours[cursor]
        switch channel {
        case .floor:
            return "\(share(hour.occupancy, of: forecast.capacity)) of modeled capacity · Mood \(hour.satisfaction)/100"
        case .queue:
            return "\(hour.arrivals) arrivals · \(hour.admitted) admitted this hour"
        case .bar:
            return "\(share(hour.serves, of: forecast.barServes)) of the shift’s \(forecast.barServes) serves"
        }
    }

    private func share(_ part: Int, of total: Int) -> String {
        guard total > 0 else { return "0%" }
        let fraction = Double(part) / Double(total)
        return fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}
