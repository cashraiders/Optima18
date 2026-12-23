import SwiftUI

struct RoomDressingDesk: View {
    enum Focus: String, CaseIterable {
        case layout = "Layout"
        case lighting = "Lighting"
        case zones = "Zones"
    }

    @Binding var draft: RoomtonePlan
    @State private var focus: Focus = .layout

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s15) {
            RoomtoneFloorPlate(floor: draft.floor, lighting: draft.lighting, zones: draft.zones)
            Picker("Floor settings", selection: $focus) {
                ForEach(Focus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch focus {
            case .layout:
                BenchHeading("Main dance floor")
                BenchOptionList(selection: $draft.floor)
            case .lighting:
                BenchHeading("Lighting treatment")
                BenchOptionList(selection: $draft.lighting)
            case .zones:
                let places = draft.floor.places + draft.zones.reduce(0) { $0 + $1.places }
                BenchHeading("Additional zones", caption: "Current floor plan: \(places.formatted()) modeled places.")
                ForEach(RoomtoneZone.allCases) { zone in
                    BenchChoiceRow(title: zone.title, detail: zone.detail, selected: draft.zones.contains(zone), multiple: true) {
                        if draft.zones.contains(zone) {
                            draft.zones.remove(zone)
                        } else {
                            draft.zones.insert(zone)
                        }
                    }
                }
            }
        }
    }
}

struct RoomBookingDesk: View {
    enum Channel: String, CaseIterable {
        case style = "Sound"
        case booth = "Resident DJ"
        case guest = "Guest artist"
    }

    @Binding var draft: RoomtonePlan
    @State private var channel: Channel = .style

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s15) {
            HStack(alignment: .top, spacing: RoomSpace.s13) {
                Image(systemName: "opticaldisc")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(RoomInk.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: RoomSpace.s4) {
                    Text(draft.dj.title)
                        .font(.title3.bold())
                        .foregroundStyle(RoomInk.onDark)
                    Text(draft.artist == .resident ? draft.music.title : "with \(draft.artist.title) · \(draft.music.title)")
                        .font(.subheadline)
                        .foregroundStyle(RoomInk.onDark.opacity(0.85))
                    Text("Booking total \((draft.dj.fee + draft.artist.fee).formatted(.currency(code: "USD").locale(RoomClock.locale).precision(.fractionLength(0))))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RoomInk.lime)
                        .padding(.top, RoomSpace.s5)
                }
            }
            .padding(RoomSpace.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomRadius.r16))
            Picker("Booking section", selection: $channel) {
                ForEach(Channel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch channel {
            case .style:
                BenchHeading("Music direction")
                BenchOptionList(selection: $draft.music)
            case .booth:
                BenchHeading("Resident roster", caption: "Choose the DJ who will hold the booth for this night.")
                BenchOptionList(selection: $draft.dj)
            case .guest:
                BenchHeading("Guest booking", caption: "Add one virtual artist for a headline set.")
                BenchOptionList(selection: $draft.artist)
            }
        }
    }
}

struct RoomCrewDesk: View {
    @Binding var draft: RoomtonePlan

    var body: some View {
        let forecast = RoomtoneProjection.calculate(draft)
        VStack(alignment: .leading, spacing: RoomSpace.s14) {
            BenchHeading("Staff allocation", caption: "\(draft.doorCrew + draft.barCrew + draft.floorCrew) people booked for a \(draft.durationHours)-hour shift.")
            BenchQuantity("Door hosts", value: $draft.doorCrew, in: 1...10)
            BenchQuantity("Bartenders", value: $draft.barCrew, in: 1...12)
            BenchQuantity("Floor hosts", value: $draft.floorCrew, in: 1...12)
            BenchHeading("Shift forecast", caption: "Estimates for the current crew and guest list.")
                .padding(.top, RoomSpace.s5)
            HStack(spacing: RoomSpace.s8) {
                BenchValueCard(label: "Longest wait", value: "\(forecast.waitMinutes) min", symbol: "clock")
                BenchValueCard(label: "Guest score", value: "\(forecast.satisfaction)/100", symbol: "person.2")
            }
        }
    }
}

struct RoomPourDesk: View {
    @Binding var draft: RoomtonePlan

    var body: some View {
        let forecast = RoomtoneProjection.calculate(draft)
        VStack(alignment: .leading, spacing: RoomSpace.s16) {
            BenchAmountSlider(label: "Opening stock in serves", limits: 40...3000, amount: $draft.stock)
            HStack(spacing: RoomSpace.s8) {
                BenchValueCard(label: "Expected pours", value: forecast.barServes.formatted(), symbol: "drop")
                BenchValueCard(label: "Closing reserve", value: (draft.stock - forecast.barServes).formatted(), symbol: "shippingbox")
            }
            BenchHeading("Service style")
            BenchOptionList(selection: $draft.bar)
        }
    }
}

struct RoomArrivalDesk: View {
    @Binding var draft: RoomtonePlan

    var body: some View {
        let forecast = RoomtoneProjection.calculate(draft)
        VStack(alignment: .leading, spacing: RoomSpace.s16) {
            RoomArrivalPlot(hours: forecast.hours)
            BenchQuantity("Door hosts", value: $draft.doorCrew, in: 1...10)
            HStack(spacing: RoomSpace.s8) {
                BenchValueCard(label: "Peak line", value: forecast.maxQueue.formatted(), symbol: "person.3.sequence")
                BenchValueCard(label: "Longest wait", value: "\(forecast.waitMinutes) min", symbol: "clock")
            }
            BenchHeading("Arrival pattern")
            BenchOptionList(selection: $draft.arrival)
        }
    }
}

private struct RoomArrivalPlot: View {
    let hours: [RoomtoneHour]

    var body: some View {
        let high = max(1, hours.map(\.arrivals).max() ?? 1)
        VStack(alignment: .leading, spacing: RoomSpace.s10) {
            Text("Expected arrivals per hour")
                .font(.headline)
                .foregroundStyle(RoomInk.onDark)
            HStack(alignment: .bottom, spacing: RoomSpace.s4) {
                ForEach(hours) { hour in
                    VStack(spacing: RoomSpace.s3) {
                        Text(hour.arrivals.formatted())
                            .font(.system(.caption2, design: .monospaced, weight: .bold))
                            .foregroundStyle(RoomInk.onDark)
                            .minimumScaleFactor(0.65)
                            .lineLimit(1)
                        RoundedRectangle(cornerRadius: RoomRadius.r2)
                            .fill(hour.arrivals == high ? RoomInk.lime : RoomInk.orange)
                            .frame(height: max(2, 55 * CGFloat(hour.arrivals) / CGFloat(high)))
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                }
            }
            HStack {
                Text(hours.first?.clock ?? "")
                Spacer()
                Text(hours.last?.clock ?? "")
            }
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(RoomInk.onDark)
        }
        .padding(RoomSpace.s16)
        .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomRadius.r16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Expected arrivals per hour")
        .accessibilityValue(hours.map { "\($0.clock), \($0.arrivals) arrivals" }.joined(separator: ". "))
    }
}
