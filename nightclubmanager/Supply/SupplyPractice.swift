import SwiftUI

struct SupplyPrep: View {
    let demand: SupplyDemand
    let shelf: SupplyUnits
    @State private var hour = 0

    var body: some View {
        List {
            prepTimeline()
            if demand.hours.indices.contains(hour) {
                hourBreakdown(hour)
            }
            recipeCosts()
        }
        .supplyPage("Prep sheet")
        .toolbar {
            ShareLink(item: brief()) { Label("Share prep sheet", systemImage: "square.and.arrow.up") }
        }
        .onChange(of: demand.plan) { hour = 0 }
    }

    private func prepTimeline() -> some View {
        let peak = max(1, demand.forecast.hours.map(\.serves).max() ?? 1)
        return Section {
            ForEach(demand.forecast.hours) { slot in
                Button { hour = slot.id } label: {
                    HStack(spacing: RoomSpace.s12) {
                        Text(slot.clock).font(.body.monospacedDigit())
                        ProgressView(value: Double(slot.serves), total: Double(peak))
                            .tint(slot.id == hour ? RoomInk.orange : RoomInk.teal)
                        Text("\(slot.serves)").font(.headline.monospacedDigit())
                    }
                    .foregroundStyle(slot.id == hour ? RoomInk.darkOrange : RoomInk.ink)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("\(slot.clock), \(slot.serves) planned")
                .accessibilityAddTraits(slot.id == hour ? .isSelected : [])
            }
        } header: {
            Text("Select an hour")
        } footer: {
            Text("Exact orders before substitutions. The longest bar marks the busiest hour.")
        }.listRowBackground(RoomInk.surface)
    }

    private func hourBreakdown(_ slot: Int) -> some View {
        let requests = SupplyDemand.counts(demand.hours[slot], pattern: demand.pattern)
        let need = demand.hourSheet(slot)
        return Group {
            Section(demand.forecast.hours[slot].clock + " · Requested") {
                ForEach(demand.mix.drinks) { drink in
                    LabeledContent(drink.title, value: "\(requests[drink] ?? 0)")
                }
            }
            if !need.isEmpty {
                Section("Set aside") {
                    ForEach(need.items) { item in
                        LabeledContent(item.title, value: item.measure(need[item]))
                    }
                    LabeledContent("Cost of portions", value: supplyMoney(need.cost()))
                }
            }
        }
    }

    private func recipeCosts() -> some View {
        let costs = demand.costBreakdown()
        return Section("Full shift by cost") {
            ForEach(costs, id: \.0) { item, cost in
                VStack(alignment: .leading, spacing: RoomSpace.s6) {
                    LabeledContent(item.title, value: supplyMoney(cost))
                    if let peak = demand.peakPrep(for: item) {
                        Text("Peak · \(peak.label), \(item.measure(peak.units))")
                            .font(.footnote).foregroundStyle(RoomInk.muted)
                    }
                    if let first = demand.firstShortage(of: item, from: shelf) {
                        Text("Runs short at \(first.clock)").font(.footnote).foregroundStyle(RoomInk.darkOrange)
                    }
                }
            }
        }
    }

    private func brief() -> String {
        let hours = demand.forecast.hours.map { slot in
            let need = demand.hourSheet(slot.id)
            return "\(slot.clock) · \(slot.serves) requests\n" + (need.isEmpty ? "No prep" : need.summary())
        }
        return ([demand.plan.title, demand.plan.bar.title] + hours + ["Total · " + demand.needed.summary()])
            .joined(separator: "\n\n")
    }
}

struct SupplyDelivery: View {
    @Binding var book: SupplyBook
    let demand: SupplyDemand
    @Environment(\.dismiss) private var dismiss
    @State private var order = SupplyOrder()
    @State private var method: SupplyOrderMethod = .reserve
    @State private var opening: SupplyUnits?
    @State private var edited = false
    @State private var issue: String?
    @State private var confirming = false
    @State private var replace = false

    var body: some View {
        let shelf = book.balance
        List {
            orderSummary(from: shelf)
            controls()
            caseList(from: shelf)
            review(from: shelf)
        }
        .supplyPage("Plan delivery")
        .supplyIssue($issue)
        .onAppear { if opening == nil { recalculate() } }
        .confirmationDialog("Receive \(order.cases.total) simulated cases?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Receive cases", action: receive)
        } message: { Text("Adds \(supplyMoney(order.cost)) of stock to the practice shelves.") }
        .confirmationDialog("Replace custom quantities?", isPresented: $replace, titleVisibility: .visible) {
            Button("Rebuild order", action: recalculate)
        }
    }

    private func orderSummary(from shelf: SupplyUnits) -> some View {
        let incoming = order.received(at: shelf)
        let short = incoming.shortfall(against: demand.needed)
        let left = book.budget * 100 - order.cost
        return Section {
            LabeledContent("Cases", value: "\(order.cases.total)")
            LabeledContent("Delivery", value: supplyMoney(order.cost)).font(.title3.bold())
            LabeledContent(left >= 0 ? "Budget left" : "Over budget", value: supplyMoney(abs(left)))
                .foregroundStyle(left >= 0 ? RoomInk.teal : RoomInk.destructive)
            if short.isEmpty {
                Text("Enough for all \(demand.forecast.barServes) planned orders.").foregroundStyle(RoomInk.teal)
            } else {
                Text("Still short · " + short.summary()).foregroundStyle(RoomInk.darkOrange)
            }
            receiveButton()
        } footer: {
            Text("Delivery costs and budgets are virtual. The budget applies to one delivery.")
        }.listRowBackground(RoomInk.surface)
    }

    private func receiveButton() -> some View {
        let allowed = !order.cases.isEmpty && order.cost <= book.budget * 100
        return Button {
            confirming = true
        } label: {
            RoomActionLabel(title: "Receive delivery", symbol: "shippingbox")
        }
        .buttonStyle(.plain)
        .opacity(allowed ? 1 : 0.55)
        .disabled(!allowed)
        .accessibilityIdentifier("supply.receive")
    }

    private func controls() -> some View {
        Section {
            Picker("Plan", selection: $method) {
                ForEach(SupplyOrderMethod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Stepper("Budget · $\(book.budget)", value: $book.budget, in: 0...10_000, step: 50)
            Stepper("Reserve · \(book.reserve)%", value: $book.reserve, in: 0...50, step: 5)
            if edited {
                Button("Replace custom order with plan") { replace = true }
            }
        } footer: {
            Text(edited ? "Manual quantities stay in place until you rebuild the order." : method.explanation(in: book))
        }
        .onChange(of: method) { if !edited { recalculate() } }
        .onChange(of: book.budget) { if !edited && method == .affordable { recalculate() } }
        .onChange(of: book.reserve) { if !edited && method == .reserve { recalculate() } }
    }

    private func recalculate() {
        order = method.build(for: demand, book: book)
        opening = book.balance
        edited = false
    }

    private func quantity(_ item: SupplyItem) -> Binding<Int> {
        Binding(get: { order.cases[item] }, set: {
            order.setCases($0, for: item, from: book.balance)
            edited = true
        })
    }

    private func caseList(from shelf: SupplyUnits) -> some View {
        Section("Adjust cases") {
            ForEach(SupplyItem.allCases) { item in
                let maxCases = shelf.caseCapacity(for: item)
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    Stepper(value: quantity(item), in: 0...maxCases) {
                        Text("\(item.title) × \(order.cases[item])").font(.headline)
                    }
                    Text("\(item.measure(item.specification.pack)) per case · \(supplyMoney(item.casePrice))")
                    Text("On hand \(shelf[item]) · Planned \(demand.needed[item])")
                        .foregroundStyle(RoomInk.muted)
                }.font(.footnote)
            }
        }
    }

    private func review(from shelf: SupplyUnits) -> some View {
        Section("After delivery") {
            if order.cases.isEmpty {
                Text("No cases selected. Adjust the plan or add cases above.")
            } else {
                let received = order.received(at: shelf)
                ForEach(order.cases.items) { item in
                    LabeledContent(item.title, value: item.splitCases(received[item]))
                }
                ShareLink(item: order.packingList(title: demand.plan.title)) {
                    Label("Share packing list", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private func receive() {
        do {
            guard opening == book.balance else {
                recalculate()
                throw SupplyProblem.stale
            }
            let saved = try $book.postStockChange { try $0.receive(order) }
            if saved { dismiss() }
        } catch { issue = error.localizedDescription }
    }
}

struct SupplyPractice: View {
    @Binding var book: SupplyBook
    let service: SupplyService
    let plan: RoomtonePlan
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var issue: String?

    var body: some View {
        List {
            Section {
                Button("Record practice") { confirm = true }
                    .disabled(service.filled == 0)
                    .accessibilityIdentifier("supply.finish")
            } footer: {
                Text("Recording deducts the portions served from your practice shelves. Inspect any hour before committing.")
            }
            SupplyReadout(service: service)
        }
        .supplyPage("Practice service")
        .supplyIssue($issue)
        .confirmationDialog("Record \(service.filled) serves?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Deduct portions", action: commit)
        } message: { Text("Uses \(supplyMoney(service.used.cost())) of stock. Your live shift stays unchanged.") }
    }

    private func commit() {
        do {
            let saved = try $book.postStockChange { try $0.finish(service, plan: plan) }
            if saved { dismiss() }
        } catch { issue = error.localizedDescription }
    }
}

struct SupplyReadout: View {
    let service: SupplyService

    var body: some View {
        summary()
        timing()
        closing()
        Section {
            ShareLink(item: service.serviceBrief()) {
                Label("Share practice report", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func summary() -> some View {
        Section(service.demand.plan.title) {
            LabeledContent("Served", value: "\(service.filled)")
            LabeledContent("Substituted", value: "\(service.substitutes)")
            LabeledContent("Missed", value: "\(service.missed)")
            LabeledContent("Ingredients", value: supplyMoney(service.used.cost()))
            LabeledContent("After ingredients", value: supplyMoney(service.contribution()))
            if service.filled > 0 { Text(service.mixSummary()).font(.footnote).foregroundStyle(RoomInk.teal) }
            Text(service.guidance()).font(.callout).foregroundStyle(RoomInk.muted)
        }.listRowBackground(RoomInk.surface)
    }

    private func timing() -> some View {
        Section("Hour by hour") {
            ForEach(service.report) { hour in
                NavigationLink {
                    SupplyHourReview(service: service, hour: hour)
                } label: {
                    VStack(alignment: .leading, spacing: RoomSpace.s5) {
                        LabeledContent(hour.slot.clock, value: "\(hour.filled) of \(hour.slot.serves)")
                        Text(hour.message()).font(.footnote)
                            .foregroundStyle(hour.missed > 0 ? RoomInk.darkOrange : RoomInk.muted)
                    }
                }.accessibilityIdentifier("supply.hour.\(hour.id)")
            }
        }
    }

    private func closing() -> some View {
        Section("Closing balance") {
            ForEach(service.opening.items) { item in
                LabeledContent(item.title, value: "\(service.opening[item]) → \(service.remaining[item])")
            }
            LabeledContent("Shelf value", value: supplyMoney(service.remaining.cost()))
        }
    }
}

private struct SupplyHourReview: View {
    let service: SupplyService
    let hour: SupplyHour

    var body: some View {
        List {
            Section("Drinks") {
                ForEach(service.demand.mix.drinks) { drink in
                    drinkLine(drink)
                }
            }
            portionUsage()
            if hour.id + 1 < service.report.count {
                prepForNext(hour.id + 1)
            }
        }
        .supplyPage(hour.slot.clock)
    }

    private func drinkLine(_ drink: SupplyDrink) -> some View {
        let substitutions = hour.swaps[drink] ?? 0
        let rejected = hour.rejected[drink] ?? 0
        return VStack(alignment: .leading, spacing: RoomSpace.s5) {
            Text(drink.title).font(.headline)
            Text("Requested \(hour.requested[drink] ?? 0) · Poured \(hour.poured[drink] ?? 0)")
            if substitutions + rejected > 0 {
                Text("\(substitutions) switched away · \(rejected) missed").foregroundStyle(RoomInk.darkOrange)
            }
        }.font(.callout)
    }

    private func portionUsage() -> some View {
        let used = hour.used
        let shelf = service.stockAfter(hour.id)
        return Section("Shelves after this hour") {
            ForEach(used.items) { item in
                LabeledContent(item.title, value: "\(used[item]) used · \(shelf[item]) left")
            }
            LabeledContent("Cost", value: supplyMoney(used.cost()))
        }
    }

    private func prepForNext(_ next: Int) -> some View {
        let shelf = service.stockAfter(hour.id)
        let missing = shelf.shortfall(against: service.demand.hourSheet(next))
        return Section("Next hour · \(service.report[next].slot.clock)") {
            if missing.isEmpty { Text("The original mix is covered.") }
            else {
                ForEach(missing.items) { item in
                    LabeledContent("Short · " + item.title, value: item.measure(missing[item]))
                }
            }
        }
    }
}
