import SwiftUI

struct CrewPayroll: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    @State private var order: CrewSort = .hours
    @State private var workingOnly = true

    var body: some View {
        let report = CrewOutlook(sheet, plan: plan)
        List {
            total(report)
            stations(report)
            balance(report)
            Section("Crew") {
                Picker("Sort", selection: $order) {
                    ForEach(CrewSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show only scheduled crew", isOn: $workingOnly)
                let lines = report.sortedLines(by: order).filter { !workingOnly || !$0.hours.isEmpty }
                if lines.isEmpty { Text("No paid hours yet. Build a rota or assign posts on the hourly board.") }
                ForEach(lines) { line in
                    NavigationLink { CrewCard(line: line, demand: report.demand) } label: { timecard(line) }
                }
            }
            if report.assigned > 0 {
                ShareLink(item: report.paySummary()) { Label("Share simulated payroll", systemImage: "square.and.arrow.up") }
            }
        }
        .crewPage("Timecards & payroll")
    }

    private func total(_ report: CrewOutlook) -> some View {
        Section {
            Text("$\(report.payroll.total)").font(.roomDisplay(36)).foregroundStyle(RoomInk.teal)
            CrewBreakdown(pay: report.payroll)
            LabeledContent("Budget left", value: "$\(report.budgetLeft)")
                .foregroundStyle(report.budgetLeft < 0 ? RoomInk.destructive : RoomInk.ink)
        } header: {
            Text("Simulated payroll")
        } footer: {
            let desk = NightCharges(plan).wages
            Text("The desk budgets $\(desk) for constant staffing. Custom pay and hourly assignments affect only this planner.")
        }
        .listRowBackground(RoomInk.mist)
    }

    private func stations(_ report: CrewOutlook) -> some View {
        let costs = report.costByRole()
        return Section("By post") {
            ForEach(CrewRole.allCases, id: \.self) { role in
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    LabeledContent(role.rawValue, value: "$\(costs[role, default: 0])").font(.headline)
                    ProgressView(value: Double(costs[role, default: 0]), total: Double(max(1, report.payroll.total)))
                    Text(report.roleTotals(role)).font(.footnote).foregroundStyle(RoomInk.muted)
                }
            }
        }
    }

    private func balance(_ report: CrewOutlook) -> some View {
        let allocation = report.lines.map { $0.hours.count }
        let spread = (allocation.max() ?? 0) - (allocation.min() ?? 0)
        return Section("Rotation") {
            LabeledContent("Longest vs. shortest", value: "\(spread)h apart")
            Text(report.scorecard()).font(.footnote)
            if let longest = report.lines.max(by: { $0.hours.count < $1.hours.count }), !longest.hours.isEmpty {
                LabeledContent("Longest shift", value: "\(longest.person.name) · \(longest.hours.count)h")
            }
        }
    }

    private func timecard(_ line: CrewLine) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            LabeledContent(line.person.name, value: "$\(line.pay.total)").font(.headline)
            Text(line.roleSummary()).foregroundStyle(RoomInk.muted).font(.footnote)
        }
    }
}

private struct CrewBreakdown: View {
    let pay: CrewPay
    var body: some View {
        Group {
            LabeledContent("Base hours", value: "$\(pay.straight)")
            LabeledContent("Premiums", value: "$\(pay.extra)")
            LabeledContent("Night bonus", value: "$\(pay.night)")
            LabeledContent("Overtime", value: "$\(pay.overtime)")
        }.monospacedDigit()
    }
}

private struct CrewCard: View {
    let line: CrewLine
    let demand: CrewDemand
    var body: some View {
        List {
            Section("Timecard") {
                LabeledContent("Assigned", value: "\(line.hours.count)h of \(line.person.limit)h")
                Text(line.roleSummary())
                let longest = CrewSheet.longestRun(Set(line.hours.map(\.hour)))
                LabeledContent("Longest stretch", value: "\(longest)h")
                if !line.hours.isEmpty { schedule() }
            }
            Section("Payroll") {
                CrewBreakdown(pay: line.pay)
                LabeledContent("Total", value: "$\(line.pay.total)").foregroundStyle(RoomInk.teal)
            }
        }.crewPage(line.person.name)
    }

    @ViewBuilder private func schedule() -> some View {
        let pauses = line.pauseHours()
        Text(line.itinerary(demand)).font(.body.monospacedDigit())
        if !pauses.isEmpty {
            LabeledContent("Breaks", value: pauses.map { demand.clock($0) }.joined(separator: ", "))
        }
        ShareLink(item: "\(demand.plan.title) · \(line.person.name)\n\(line.itinerary(demand))") {
            Label("Share this call", systemImage: "square.and.arrow.up")
        }
    }
}

/// Inspect the exact preview before adoption, including gaps and pins.
struct CrewReadOnly: View {
    let report: CrewOutlook

    var body: some View {
        List {
            Section("Summary") {
                Text(report.scorecard())
                CrewBreakdown(pay: report.payroll)
            }
            if report.gaps > 0 { remaining() }
            ForEach(report.sortedLines(by: .hours)) { line in
                NavigationLink { CrewCard(line: line, demand: report.demand) } label: { assignment(line) }
            }
        }.crewPage("Rota details")
    }

    private func remaining() -> some View {
        Section("Unfilled posts") {
            ForEach(report.deficitOrder()) { station in
                LabeledContent(report.demand.clock(station.hour) + " · " + station.role.rawValue,
                               value: "\(station.short) open")
            }
        }
        .foregroundStyle(RoomInk.darkOrange)
    }

    private func assignment(_ line: CrewLine) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            Text(line.person.name).font(.headline)
            Text(line.hours.isEmpty ? "Off duty" : line.itinerary(report.demand)).font(.footnote)
            let pins = line.hours.filter(\.pinned)
            if !pins.isEmpty {
                Label(pins.map { report.demand.clock($0.hour) }.joined(separator: ", "), systemImage: "pin.fill")
                    .font(.caption).foregroundStyle(RoomInk.teal)
            }
        }
    }
}

struct CrewHandoff: View {
    @Binding var sheet: CrewSheet
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var method: CrewTransfer = .load

    var body: some View {
        let report = CrewOutlook(sheet, plan: plan)
        List {
            if report.assigned > 0 {
                Section("From the rota") {
                    Picker("Use", selection: $method) {
                        ForEach(CrewTransfer.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Text(description(method)).font(.footnote).foregroundStyle(RoomInk.muted)
                    offer(report.proposal(method), id: "roster")
                }
            }
            Section {
                Text("Use the highest required count per role, including unfilled posts.")
                offer(report.demand.targetPlan(), id: "targets")
            } header: {
                Text("From coverage targets")
            } footer: {
                Text("The desk prices constant crews. It accepts 1–10 door staff and 1–12 each on bar and floor. Counts are limited to these ranges. No pay rules or personal assignments transfer.")
            }
        }.crewPage("Propose desk counts")
    }

    private func description(_ method: CrewTransfer) -> String {
        switch method {
        case .load: "Use the largest assigned team per role across the night."
        case .core: "Use the smallest assigned team per role, including hours with no cover."
        case .average: "Divide each role's staff hours by night length, rounded up."
        }
    }

    @ViewBuilder private func offer(_ option: RoomtonePlan, id: String) -> some View {
        ForEach(CrewRole.allCases, id: \.self) { role in
            LabeledContent(role.rawValue, value: "\(role.staffing(in: plan)) → \(role.staffing(in: option))")
        }
        if option == plan { Text("Already on the desk").foregroundStyle(RoomInk.teal) }
        else {
            Button("Review proposal") { propose(option) }.accessibilityIdentifier("crew.propose." + id)
        }
    }
}

struct CrewVersions: View {
    @Binding var book: CrewBook
    let plan: RoomtonePlan
    @State private var name = ""
    @State private var errorText: String?
    @State private var pending: Change?

    private enum Change {
        case restore(CrewCopy), delete(CrewCopy)
    }

    var body: some View {
        let now = CrewOutlook(book.sheet, plan: plan)
        List {
            if !book.sheet.members.isEmpty && book.copies.count < CrewBook.copyLimit {
                savePanel()
            }
            if book.copies.isEmpty {
                ContentUnavailableView("No saved rotas", systemImage: "calendar",
                                       description: Text("Add crew, then save an assignment version here."))
            }
            ForEach(book.copies) { copy in
                snapshot(copy, current: now)
            }
        }
        .crewPage("Saved rotas")
        .confirmationDialog("Change saved rota?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { action in
            switch action {
            case .restore(let copy): Button("Replace current crew") { restore(copy) }
            case .delete(let copy): Button("Delete \(copy.name)", role: .destructive) {
                book.copies.removeAll { $0.id == copy.id }
            }
            }
        } message: { action in
            switch action {
            case .restore: Text("Restore crew, availability, pay rules and posts. Your current night stays on the desk.")
            case .delete: Text("The current rota will be kept.")
            }
        }
        .alert("Cannot change version", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK") { errorText = nil } } message: { Text(errorText ?? "") }
    }

    private func savePanel() -> some View {
        Section {
            TextField("Version name", text: $name)
            Button("Save current rota") { save() }.disabled(name.isEmpty)
                .accessibilityIdentifier("crew.saveVersion")
        } footer: {
            Text("Save up to \(CrewBook.copyLimit) versions. Each includes the night used when saved.")
        }
    }

    private func snapshot(_ copy: CrewCopy, current: CrewOutlook) -> some View {
        let saved = CrewOutlook(copy.sheet, plan: plan)
        return Section {
            Text("\(copy.plan.title) · \(copy.date.formatted(RoomClock.recorded))").font(.footnote)
            CrewComparison(before: current, after: saved)
            NavigationLink("View saved night") { CrewReadOnly(report: CrewOutlook(copy.sheet, plan: copy.plan)) }
            Button("Restore rota") { pending = .restore(copy) }.disabled(copy.sheet == book.sheet)
            Button("Delete version", role: .destructive) { pending = .delete(copy) }
        } header: { Text(copy.name) } footer: {
            Text("Left is the current rota. Right is this version recalculated for tonight with its own coverage rules.")
        }
    }

    private func save() {
        var next = book
        do {
            try next.capture(name, for: plan)
            book = next
            name = ""
        } catch { errorText = error.localizedDescription }
    }

    private func restore(_ copy: CrewCopy) {
        var next = book
        do {
            try next.restore(copy.id)
            book = next
        } catch { errorText = error.localizedDescription }
    }

}
