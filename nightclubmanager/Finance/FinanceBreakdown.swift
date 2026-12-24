import SwiftUI
import Charts

struct FinanceBreakdown: View {
    let report: FinanceForecast

    var body: some View {
        List {
            overview()
            targets()
            categories(.sales)
            categories(.costs)
            charges()
            batches()
            timeline()
            notes()
            export()
        }.financePage("Forecast & break-even")
    }

    private func overview() -> some View {
        let totals = report.totals
        return Section {
            financeHero("Projected margin · " + ClubMoney.percent(totals.net, of: totals.sales),
                        totals.net, note: "\(report.guests) admitted · \(report.model.barServes) serves")
            financeAmount("Sales", totals.sales)
            financeAmount("Costs", totals.costs)
            financeAmount("Change from base plan", totals.net - report.model.net * 100, signed: true)
        }.listRowBackground(RoomInk.night)
    }

    private func targets() -> some View {
        Section {
            rateRow("Walk-up to break even", target: 0)
            if report.budget.target > 0 {
                financeAmount("Net target", report.budget.target)
                rateRow("Walk-up for target", target: report.budget.target)
            }
            if let serves = report.requiredServes(for: report.budget.target) {
                LabeledContent("Serves for target", value: "\(serves)")
            } else {
                Text("Extra serves cannot cover this target at the current contribution per drink.")
            }
        } header: { Text("Break-even") }
        footer: {
            Text("Each estimate changes one input. Turnout, tier sales and other prices stay fixed. Required serves can exceed available stock or service capacity.")
        }
    }

    private func rateRow(_ title: String, target: Int) -> some View {
        LabeledContent(title, value: report.requiredRate(for: target).map(ClubMoney.display) ?? "Unreachable")
    }

    private func categories(_ kind: FinanceCategory.Kind) -> some View {
        let total = kind == .sales ? report.totals.sales : report.totals.costs
        return Section(kind.rawValue) {
            ForEach(report.totals.lines(kind)) { line in
                VStack(spacing: 5) {
                    financeAmount(line.name, abs(line.value))
                    ProgressView(value: Double(abs(line.value)), total: Double(max(1, total)))
                        .tint(kind == .sales ? RoomInk.teal : RoomInk.darkOrange)
                }.padding(.vertical, 4)
            }
            if total == 0 { Text("No \(kind.rawValue.lowercased()) projected.") }
        }
    }

    private func charges() -> some View {
        let plan = report.plan
        return Section("Base costs") {
            DisclosureGroup("Crew · \(plan.durationHours) hours") {
                ForEach(CrewRole.allCases, id: \.self) { role in
                    let count = role.staffing(in: plan)
                    financeAmount("\(count) × \(role.rawValue)", count * role.basePay * plan.durationHours * 100)
                }
            }
            DisclosureGroup("Artists & production") {
                ForEach(FinanceCharge.artists(plan) + FinanceCharge.production(plan)) { line in
                    financeAmount(line.name, line.amount)
                }
            }
        }
    }

    private func batches() -> some View {
        Section("Door detail") {
            ForEach(Array(report.batches.enumerated()), id: \.offset) { _, item in
                DisclosureGroup(item.name + " · \(item.sold) sold") {
                    financeAmount("Each", item.price)
                    financeAmount("Discounts", item.savings)
                    financeAmount("Receipts", item.gross)
                    financeAmount("Fees", item.fees)
                    financeAmount("After fees", item.gross - item.fees)
                }
            }
            if let average = report.averageTicket() { financeAmount("Average ticket", average) }
        }
    }

    private func timeline() -> some View {
        let hours = report.timeline()
        return Section {
            financeAmount("Opening cover needed", report.workingCapital())
            financeAmount("Before doors", report.openingBalance(), signed: true)
            LabeledContent("First break-even", value: report.firstPositiveHour() ?? "Not reached")
            balanceChart(hours)
            ForEach(hours) { hour in hourRow(hour) }
        } header: { Text("Cash flow") }
        footer: {
            Text("All base costs and flat items settle before doors. Hourly balances include that hour’s results. Break-even uses the end of the first hour with a nonnegative balance.")
        }
    }

    private func balanceChart(_ hours: [FinanceHour]) -> some View {
        Chart {
            RuleMark(y: .value("Zero", 0)).foregroundStyle(RoomInk.muted)
            ForEach(hours) { hour in
                BarMark(x: .value("Hour", hour.title), y: .value("Balance in USD", Double(hour.cumulative) / 100))
                    .foregroundStyle(hour.cumulative >= 0 ? RoomInk.teal : RoomInk.darkOrange)
            }
        }
        .chartXAxis(.hidden)
        .frame(height: 130)
        .accessibilityLabel("Projected balance by hour")
    }

    private func hourRow(_ hour: FinanceHour) -> some View {
        DisclosureGroup("\(hour.title) · \(ClubMoney.display(hour.cumulative))") {
            LabeledContent("Admissions", value: "\(hour.guests)")
            LabeledContent("Serves", value: "\(hour.serves)")
            financeAmount("Hourly change", hour.net, signed: true)
        }
    }

    @ViewBuilder private func notes() -> some View {
        let notes = report.notes()
        if !notes.isEmpty {
            Section("Review") {
                ForEach(notes, id: \.self) { Text($0).font(.subheadline) }
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func export() -> some View {
        let sheet = FinanceReport(plan: report.plan, book: FinanceBook(budget: report.budget))
        return ShareLink(item: sheet.budget(report)) {
            Label("Share projected budget", systemImage: "square.and.arrow.up")
        }
    }
}

struct FinanceScenarios: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    @State private var test = FinanceStress()
    @State private var capture = false
    @State private var name = ""
    @State private var usingPreset: FinancePreset?

    var body: some View {
        let base = FinanceForecast(plan: plan, budget: book.budget)
        let result = test.calculate(base)
        List {
            comparison(base, result)
            scenarios()
            factors()
            curve(base)
            financeDifferences(result.totals.differences(from: base.totals))
            presets(base)
        }
        .financePage("Compare scenarios")
        .sheet(isPresented: $capture) { captureSheet() }
        .sheet(item: $usingPreset) { preset in
            FinancePresetView(plan: plan, book: $book, preset: preset)
        }
    }

    private func comparison(_ base: FinanceForecast, _ result: FinanceForecast) -> some View {
        Section {
            financeHero("Scenario net", result.totals.net, note: "\(ClubMoney.display(base.totals.net)) before changes")
            financeAmount("Net difference", result.totals.net - base.totals.net, signed: true)
            financeAmount("Walk-up", result.budget.doorPrice)
            LabeledContent("Admissions", value: "\(base.guests) → \(result.guests)")
            LabeledContent("Bar serves", value: "\(base.model.barServes) → \(result.model.barServes)")
            LabeledContent("Peak wait", value: "\(base.model.waitMinutes) → \(result.model.waitMinutes) min")
        } footer: {
            Text("These changes are temporary. The model recalculates attendance, queues and serves. Pricing changes alone do not change turnout.")
        }.listRowBackground(RoomInk.night)
    }

    private func scenarios() -> some View {
        Section {
            Menu("Load a stress test") {
                ForEach(FinanceStress.cases(), id: \.0) { name, sample in
                    Button(name) { test = sample }
                }
            }
            Button("Reset scenario") { test = FinanceStress() }.disabled(test == FinanceStress())
        }
    }

    private func factors() -> some View {
        Section("Scenario inputs") {
            Stepper("Turnout · \(test.turnout)%", value: $test.turnout, in: 50...150, step: 5)
            Stepper("Bar demand · \(test.demand)%", value: $test.demand, in: 50...150, step: 5)
            Stepper("Service speed · \(test.staffSpeed)%", value: $test.staffSpeed, in: 50...150, step: 5)
            Stepper("Stock · \(test.supply)%", value: $test.supply, in: 0...150, step: 5)
            Stepper("Walk-up change · \(ClubMoney.display(test.premium * 100))", value: $test.premium, in: -25...25)
        }
    }

    private func curve(_ base: FinanceForecast) -> some View {
        let points = test.turnoutCurve(base)
        return Section {
            Chart {
                RuleMark(y: .value("Target", Double(base.budget.target) / 100))
                    .foregroundStyle(RoomInk.darkOrange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(points, id: \.0) { turnout, net in
                    LineMark(x: .value("Turnout %", turnout), y: .value("Net USD", Double(net) / 100))
                        .foregroundStyle(RoomInk.teal)
                        .symbol(.circle)
                }
            }.frame(height: 144).padding(.vertical, 6)
            if let first = points.first(where: { $0.1 >= base.budget.target }) {
                LabeledContent("First sample at target", value: "\(first.0)%")
            } else { Text("No sample reaches the target.") }
            DisclosureGroup("Show results") {
                ForEach(points, id: \.0) { turnout, net in financeAmount("\(turnout)%", net, signed: true) }
            }
        } header: { Text("Turnout sensitivity") }
        footer: {
            Text("The dashed line is your net target. Samples run from 50% to 150% turnout with the other scenario inputs unchanged.")
        }
    }

    private func presets(_ base: FinanceForecast) -> some View {
        Section {
            Button { name = ""; capture = true } label: { Label("Save working budget", systemImage: "bookmark") }
                .disabled(book.presets.count >= 8)
            ForEach(book.presets) { preset in
                Button { usingPreset = preset } label: {
                    financeAmount(preset.name, base.withBudget(preset.budget).totals.net, signed: true)
                }
            }.onDelete { book.presets.remove(atOffsets: $0) }
        } header: { Text("Saved budgets") }
        footer: {
            Text("Save up to eight sets of rates, tiers, targets and extra items. Estimates use the original turnout and exclude temporary stress tests.")
        }
    }

    private func captureSheet() -> some View {
        FinanceEditor(title: "Save budget", commit: {
            try book.capture(name.trimmingCharacters(in: .whitespacesAndNewlines))
        }) {
            TextField("Budget name", text: $name)
            financeAmount("Walk-up", book.budget.doorPrice)
            LabeledContent("Tiers", value: "\(book.budget.tiers.count)")
            LabeledContent("Extra items", value: "\(book.budget.extras.count)")
        }
    }
}

private struct FinancePresetView: View {
    let plan: RoomtonePlan
    @Binding var book: FinanceBook
    let preset: FinancePreset
    @Environment(\.dismiss) private var dismiss
    @State private var restore = false

    var body: some View {
        let original = FinanceForecast(plan: plan, budget: book.budget)
        let alternative = original.withBudget(preset.budget)
        NavigationStack {
            List {
                changes(original, alternative)
                financeDifferences(alternative.totals.differences(from: original.totals))
                NavigationLink("View saved forecast") { FinanceBreakdown(report: alternative) }
                Button("Use this budget") { restore = true }.disabled(preset.budget == book.budget)
            }
            .financePage(preset.name)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Replace current budget?", isPresented: $restore) {
                Button("Replace budget", role: .destructive) { book.budget = preset.budget; dismiss() }
            } message: { Text("Replaces current rates, tiers, target and extra items. The journal stays intact.") }
        }
    }

    private func changes(_ base: FinanceForecast, _ saved: FinanceForecast) -> some View {
        Section {
            financeHero("Saved budget", saved.totals.net, note: "\(ClubMoney.display(base.totals.net)) current net")
            financeAmount("Net difference", saved.totals.net - base.totals.net, signed: true)
            financeAmount("Saved target", saved.budget.target)
            financeAmount("Saved walk-up", saved.budget.doorPrice)
            LabeledContent("Tiers", value: "\(saved.budget.tiers.count)")
            LabeledContent("Extra items", value: "\(saved.budget.extras.count)")
        }
    }
}
