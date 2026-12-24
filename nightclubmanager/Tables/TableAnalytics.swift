import SwiftUI
import Charts

struct TableAnalytics: View {
    private enum Page: String, CaseIterable {
        case floor = "Floor", orders = "Service", ledger = "Closeout"
    }
    let plan: RoomtonePlan
    @Binding var book: TableBook
    @State private var page: Page = .floor
    @State private var slot = 0

    var body: some View {
        let report = TableReport(book: book, plan: plan)
        List {
            picker()
            switch page {
            case .floor: floor(report)
            case .orders: orders(report)
            case .ledger: ledger(report)
            }
        }
        .tablePage("Occupancy & closeout")
    }

    private func picker() -> some View {
        Picker("Report", selection: $page) {
            ForEach(Page.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }.pickerStyle(.segmented).listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func floor(_ report: TableReport) -> some View {
        Section {
            Text(report.coverage()).font(.headline)
            LabeledContent("Table time reserved", value: "\(report.utilization())%")
            if let peak = report.peak() { peakLabel(peak) }
            occupancyChart(report.timeline())
            Stepper("Inspect \(plan.clock(at: slot))", value: $slot, in: 0...(plan.durationHours * 4 - 1))
            Text(report.load(at: slot).narrative(plan)).font(.footnote).foregroundStyle(RoomInk.muted)
        } footer: {
            Text("Each bar shows planned guests at open tables per 15 minutes. A seated or closed visit keeps its reserved window.")
        }.listRowBackground(RoomInk.night)
        roomRows(report)
        statusRows(report)
        Section {
            ShareLink(item: report.seatingBrief()) {
                Label("Share seating brief", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("Includes table assignments and party labels. Notes and payment details are excluded.")
        }.listRowBackground(RoomInk.surface)
    }

    private func peakLabel(_ peak: TableLoad) -> some View {
        Button { slot = peak.slot } label: {
            LabeledContent("Peak", value: "\(peak.guests) guests at \(plan.clock(at: peak.slot))")
        }.accessibilityHint("Inspect this time")
    }

    private func occupancyChart(_ series: [TableLoad]) -> some View {
        Chart(series) { point in
            BarMark(x: .value("Time", point.slot), y: .value("Guests", point.guests))
                .foregroundStyle(point.slot == slot ? RoomInk.darkOrange : RoomInk.teal)
                .accessibilityLabel(plan.clock(at: point.slot))
                .accessibilityValue("\(point.guests) guests")
            if point.slot == slot {
                RuleMark(x: .value("Selected", point.slot))
                    .foregroundStyle(RoomInk.darkOrange)
            }
        }
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, to: series.count, by: 8))) { point in
                if let quarter = point.as(Int.self) { AxisValueLabel(plan.clock(at: quarter)) }
            }
        }
        .frame(height: 154)
    }

    private func roomRows(_ report: TableReport) -> some View {
        Section("Open rooms") {
            ForEach(TableRoom.openRooms(plan), id: \.self) { room in
                VStack(alignment: .leading, spacing: 6) {
                    Text(room.name).font(.headline)
                    ProgressView(value: Double(report.utilization(in: room)), total: 100).tint(RoomInk.lime)
                    Text(report.roomSummary(room)).font(.footnote).foregroundStyle(RoomInk.muted)
                }.padding(.vertical, 4)
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func statusRows(_ report: TableReport) -> some View {
        Section("Guest flow") {
            ForEach(TableStatus.allCases, id: \.self) { status in
                LabeledContent {
                    Text("\(book.count(status)) parties · \(report.guests(status)) guests")
                } label: {
                    Label(status.rawValue, systemImage: status.symbol()).foregroundStyle(status.tint())
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func orders(_ report: TableReport) -> some View {
        let sales = report.courseSales()
        Section {
            LabeledContent("Delivered", value: shiftMoney(sales.reduce(0) { $0 + $1.revenue }))
            LabeledContent("Queued", value: "\(book.docket(stage: .queued, course: nil).count) lines")
            LabeledContent("Ready", value: "\(book.docket(stage: .ready, course: nil).count) lines")
            NavigationLink("Open service queue") { TableDocket(plan: plan, book: $book) }
        }.listRowBackground(RoomInk.night)
        if sales.isEmpty {
            Text("Delivered and voided items will appear here.").listRowBackground(RoomInk.surface)
        } else {
            Section {
                ForEach(sales) { sale in saleRow(sale) }
            } header: {
                Text("By category")
            } footer: {
                Text("Category revenue counts delivered items before minimum adjustments.")
            }.listRowBackground(RoomInk.surface)
        }
        adjustments(report)
    }

    private func saleRow(_ sale: TableSales) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(sale.course.rawValue, value: shiftMoney(sale.revenue)).font(.headline)
            Text("\(sale.quantity) delivered · \(sale.voided) voided")
            Text(sale.averagePrice()).font(.footnote).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    }

    private func adjustments(_ report: TableReport) -> some View {
        let closed = report.checks.filter { $0.status == .closed }
        let adjustment = closed.reduce(0) { $0 + $1.topUp }
        return Section("Closed checks") {
            LabeledContent("Visits", value: "\(closed.count)")
            LabeledContent("Minimum adjustments", value: shiftMoney(adjustment))
            LabeledContent("Billed", value: shiftMoney(closed.reduce(0) { $0 + $1.bill }))
            LabeledContent("Per guest", value: report.averageSpend())
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func ledger(_ report: TableReport) -> some View {
        cashSummary(report)
        deposits(report)
        tenders(report)
        balances(report)
        ShareLink(item: report.closeoutBrief()) {
            Label("Share simulated closeout", systemImage: "square.and.arrow.up")
        }.listRowBackground(RoomInk.surface)
    }

    private func cashSummary(_ report: TableReport) -> some View {
        Section {
            RoomCaption(title: "Received", color: RoomInk.teal)
            Text(shiftMoney(report.received)).font(.roomDisplay(34))
            LabeledContent("Total commitments", value: shiftMoney(report.expected))
            LabeledContent("Outstanding", value: shiftMoney(report.expected - report.received))
        } footer: {
            Text("Commitments cover reserved minimums, open and closed checks, and retained deposits. Returned deposits are excluded.")
        }.listRowBackground(RoomInk.night)
    }

    private func deposits(_ report: TableReport) -> some View {
        let amounts = report.depositTotals()
        return Section("Deposits") {
            LabeledContent("Held for reservations", value: shiftMoney(amounts.pending))
            LabeledContent("Credited to checks", value: shiftMoney(amounts.applied))
            LabeledContent("Forfeited", value: shiftMoney(amounts.kept))
            LabeledContent("Returned on cancellation", value: shiftMoney(amounts.refunded))
        }.listRowBackground(RoomInk.surface)
    }

    private func tenders(_ report: TableReport) -> some View {
        Section("Payments after deposits") {
            ForEach(TableTender.allCases, id: \.self) { method in
                LabeledContent(method.rawValue, value: shiftMoney(report.paymentTotal(method)))
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func balances(_ report: TableReport) -> some View {
        let outstanding = report.openBalances()
        return Section("Unpaid seated visits") {
            if outstanding.isEmpty { Text("No balances due from seated parties.").foregroundStyle(RoomInk.muted) }
            ForEach(outstanding) { item in TablePartyLink(plan: plan, book: $book, party: item) }
        }.listRowBackground(RoomInk.surface)
    }
}
