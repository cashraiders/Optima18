import Foundation

nonisolated struct FinanceReport {
    let plan: RoomtonePlan
    let book: FinanceBook

    func heading(_ title: String) -> [String] {
        let date = plan.eventDate.formatted(date: .abbreviated, time: .omitted)
        return ["Roomtone · \(title) · USD", "\(plan.title) · \(date) · \(plan.clock(at: 0))"]
    }

    func totals(_ total: FinanceTotals) -> [String] {
        ["Sales \(ClubMoney.display(total.sales)) · Costs \(ClubMoney.display(total.costs))",
         "Net \(ClubMoney.display(total.net)) · Margin \(ClubMoney.percent(total.net, of: total.sales))"]
    }

    func ticketSheet(_ report: FinanceForecast) -> String {
        var rows = heading("Door pricing")
        rows.append("First arrivals use tiers in order. All remaining admissions pay the walk-up rate.")
        for item in report.batches {
            let places = item.places.map { "\($0) places" } ?? "Remaining admissions"
            rows.append("\(item.name) · \(places) · \(ClubMoney.display(item.price))")
        }
        return rows.joined(separator: "\n")
    }

    func budget(_ report: FinanceForecast) -> String {
        var rows = heading("Projected budget")
        rows.append("\(report.guests) admissions · \(report.model.barServes) serves")
        rows += totals(report.totals)
        for group in [FinanceCategory.Kind.sales, .costs] {
            rows += report.totals.lines(group).map { "\($0.name) · \(ClubMoney.display($0.value))" }
        }
        rows.append("Before doors · \(ClubMoney.display(report.openingBalance()))")
        rows += report.timeline().map { "\($0.title) · \(ClubMoney.display($0.net)) · Balance \(ClubMoney.display($0.cumulative))" }
        rows += report.notes()
        return rows.joined(separator: "\n")
    }

    func reconciliation() -> String {
        let cash = book.actual(.cash)
        let till = book.till
        var rows = heading("Drawer count")
        rows.append("Opening \(ClubMoney.display(till.opening)) · Cash net \(ClubMoney.display(cash.net))")
        rows.append("Transfers \(ClubMoney.display(cash.transfers)) · Expected \(ClubMoney.display(till.expected(cash)))")
        if let variance = till.variance(cash), let deposit = till.deposit() {
            rows += till.breakdown()
            rows.append("Counted \(ClubMoney.display(till.countedTotal())) · Difference \(ClubMoney.display(variance))")
            rows.append("Retain up to \(ClubMoney.display(till.retain)) · Deposit \(ClubMoney.display(deposit))")
        } else { rows.append("Count outstanding") }
        return rows.joined(separator: "\n")
    }

    func statement() -> String {
        let posted = book.actual()
        let forecast = FinanceForecast(plan: plan, budget: book.budget)
        var rows = heading("Posted results")
        rows += totals(posted)
        for account in FinanceAccount.allCases {
            rows.append(account.rawValue + " net · " + ClubMoney.display(book.actual(account).net))
        }
        rows.append("Differences from budget · \(ClubMoney.display(posted.net - forecast.totals.net)) net")
        rows += posted.differences(from: forecast.totals).map { "\($0.name) · \(ClubMoney.display($0.value))" }
        rows += book.warnings(for: plan)
        return rows.joined(separator: "\n")
    }

    func journal(_ entries: [FinanceEntry]) -> RoomCSVDocument {
        var rows = ["ID,Hour,Time,Label,Category,Account,Status,Signed cents,Reverses"]
        for item in entries {
            let fields = [item.id.uuidString, String(item.hour), RoomCSVDocument.text(item.time(plan)), RoomCSVDocument.text(item.name),
                          item.category.rawValue, item.account.rawValue, item.pending ? "Pending" : "Posted",
                          String(item.signed()), item.reversalOf?.uuidString ?? ""]
            rows.append(fields.joined(separator: ","))
        }
        return RoomCSVDocument(rows: rows)
    }

    func comparison(_ report: FinanceForecast) -> RoomCSVDocument {
        var rows = ["Category,Budget cents,Posted cents,Change in net cents"]
        let posted = book.actual()
        for kind in [FinanceCategory.Kind.sales, .costs] {
            let planned = report.totals.lines(kind, includeZero: true)
            let current = posted.lines(kind, includeZero: true)
            for (base, new) in zip(planned, current) {
                rows.append("\(base.name),\(base.value),\(new.value),\(new.value - base.value)")
            }
        }
        rows.append("Net,\(report.totals.net),\(posted.net),\(posted.net - report.totals.net)")
        return RoomCSVDocument(rows: rows)
    }
}
