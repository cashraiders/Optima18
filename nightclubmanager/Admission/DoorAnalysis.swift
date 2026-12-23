import SwiftUI
import Charts

struct DoorAnalysis: View {
    @Binding var book: GuestBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var offset = 0
    @State private var quarter = 0
    @State private var target = 15
    @State private var trial: GuestBook?
    @State private var warning: String?

    var body: some View {
        List {
            if let result = try? GuestOutlook(book, plan: plan, variation: offset) {
                overview(result)
                arrivals(result)
                channels(result)
                alternatives(result)
                if let trial, let next = try? GuestOutlook(trial, plan: plan) {
                    trialSection(trial, before: result, after: next)
                }
                ShareLink(item: result.doorBrief(book)) {
                    Label("Share door brief", systemImage: "square.and.arrow.up")
                }
            } else {
                ContentUnavailableView("No usable windows", systemImage: "clock",
                                       description: Text("Return to the list and check the arrival times."))
            }
        }
        .navigationTitle("Door forecast").navigationBarTitleDisplayMode(.inline)
        .onChange(of: offset) { trial = nil }
        .onChange(of: book) { trial = nil }
        .opsWarning($warning)
    }

    private func overview(_ result: GuestOutlook) -> some View {
        Section {
            Stepper("Show rate · \(offset) points", value: $offset, in: -40...40, step: 5)
            LabeledContent("Expected", value: "\(result.turnout)")
            LabeledContent("Admitted", value: "\(result.doors)")
            LabeledContent("Outside at close", value: "\(result.turnout - result.doors)")
            LabeledContent("Peak wait", value: "\(result.forecast.waitMinutes) min")
            LabeledContent("Door income", value: shiftMoney(result.income))
            Text("Projected margin · \(shiftMoney(result.net))")
                .font(.headline.monospacedDigit()).foregroundStyle(RoomInk.teal)
                .accessibilityIdentifier("guests.margin")
        } footer: {
            Text("Show rates are adjusted by percentage points, within 0–100%. Recorded entries are the minimum. Admission follows the scheduled order, then list order for ties.")
        }
    }

    private func arrivals(_ result: GuestOutlook) -> some View {
        Section("Arrival wave") {
            Chart(result.totals.indices, id: \.self) { slot in
                BarMark(x: .value("Minutes after opening", slot * 15), y: .value("Guests", result.totals[slot]))
                    .foregroundStyle(quarter == slot ? RoomInk.orange : RoomInk.teal)
            }.frame(height: 165)
            if let peak = result.busiestWindow(quarters: 4) {
                Button("Show busiest hour · \(peak.guests) guests") { quarter = peak.start }
            }
            Stepper("Minute \(quarter * 15) · \(result.totals[quarter]) arrivals",
                    value: $quarter, in: 0...(result.totals.count - 1))
            ForEach(result.namedArrivals(slot: quarter, book: book), id: \.0) { name, count in
                LabeledContent(name, value: "\(count)")
            }
        }
    }

    private func channels(_ result: GuestOutlook) -> some View {
        Section("Admission by channel") {
            ForEach(book.byChannel(), id: \.0) { pair in
                let counts = pair.1.map { result.entered[$0.id, default: 0] }
                let total = zip(counts, pair.1).reduce(0) { $0 + $1.0 * $1.1.price }
                LabeledContent(pair.0.rawValue, value: "\(counts.reduce(0,+)) · \(shiftMoney(total))")
            }
        }
    }

    private func alternatives(_ result: GuestOutlook) -> some View {
        Section {
            Stepper("Target wait · \(target) min", value: $target, in: 0...90, step: 5)
            if let option = result.doorAlternative(maximumWait: target) {
                Button("Review \(option.doorCrew) door crew") { propose(option) }
                    .disabled(option == plan || result.turnout == 0)
                if option == plan { Text("Current staffing is the smallest team that meets the target.") }
            } else {
                Text("More staff alone cannot clear these windows. Try spreading arrivals.")
            }
            let fitted = result.closestPlan()
            Button("Review \(fitted.arrival.title) · \(fitted.expectedGuests) guests") { propose(fitted) }
                .disabled(result.turnout < 40 || fitted == plan)
            if offset == 0 {
                Button("Balance flexible windows", action: rebalance).accessibilityIdentifier("guests.balance")
            } else { Button("Reset rates to balance windows") { offset = 0 } }
        } header: { Text("Try a change") }
          footer: {
            Text("Staffing uses the exact guest windows. The desk accepts a fitted pattern and at least 40 guests, with a standard $12 entry. The review shows the resulting desk forecast.")
        }
    }

    private func rebalance() {
        do {
            let alternative = try DoorBalancer.balance(book, plan: plan)
            if alternative == book { warning = "No better schedule found for the flexible groups." }
            else { trial = alternative }
        } catch { warning = error.localizedDescription }
    }

    private func trialSection(_ trial: GuestBook, before: GuestOutlook, after: GuestOutlook) -> some View {
        Section("Proposed windows") {
            LabeledContent("Peak queue", value: "\(before.forecast.maxQueue) → \(after.forecast.maxQueue)")
            LabeledContent("Admitted", value: "\(before.doors) → \(after.doors)")
            LabeledContent("Peak wait", value: "\(before.forecast.waitMinutes) → \(after.forecast.waitMinutes) min")
            LabeledContent("Margin", value: "\(shiftMoney(before.net)) → \(shiftMoney(after.net))")
            ForEach(trial.groups) { moved in
                if let old = book.groups.first(where: { $0.id == moved.id }), old.start != moved.start {
                    VStack(alignment: .leading) {
                        Text(moved.label).font(.headline)
                        Text("\(old.bookingWindow(plan)) → \(moved.bookingWindow(plan))")
                    }
                }
            }
            Button("Save new windows") { book = trial }
            Button("Keep old timing") { self.trial = nil }
        }
    }
}

