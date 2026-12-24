import SwiftUI
import Charts

struct HandoverReview: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var role: CrewRole?
    @State private var selectedHour: Int?

    var body: some View {
        let audit = HandoverAudit(clock: clock, book: book, role: role)
        List {
            scope(audit)
            activity(audit.hours())
            checks(audit)
            delays(audit.lateChecks())
            workload(audit)
            issues(audit)
            issueTable(audit)
            assets(audit)
            property(audit)
        }.handoverPage("Shift review")
    }

    private func scope(_ audit: HandoverAudit) -> some View {
        Section {
            handoverRoleFilter($role)
            ShareLink(item: audit.summary()) { Label("Share totals", systemImage: "square.and.arrow.up") }
        } footer: {
            Text("Review all recorded work, including entries after the manual clock. Shared totals exclude notes, aliases and item descriptions.")
        }.listRowBackground(RoomInk.night)
    }

    @ViewBuilder private func activity(_ hours: [HandoverAudit.Interval]) -> some View {
        if !hours.isEmpty {
            Section {
                chart(hours)
                if let time = selectedHour, let sample = hours.first(where: { $0.start == time }) {
                    hourDetail(sample)
                }
                DisclosureGroup("Hourly breakdown") {
                    ForEach(hours) { hour in hourDetail(hour) }
                }
            } header: {
                Text("Activity by hour")
            } footer: {
                Text("Tap a bar for details. Checks count at their scheduled start and again at completion. Empty hours are hidden.")
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func chart(_ hours: [HandoverAudit.Interval]) -> some View {
        Chart(hours) { hour in
            ForEach(["Planned", "Done", "Reported"], id: \.self) { series in
                let value = series == "Planned" ? hour.planned : series == "Done" ? hour.completed : hour.reports
                BarMark(x: .value("Hour", clock.label(hour.start)), y: .value("Count", value))
                    .foregroundStyle(by: .value("Series", series))
                    .position(by: .value("Series", series))
            }
        }
        .chartForegroundStyleScale(["Planned": RoomInk.muted, "Done": RoomInk.teal, "Reported": RoomInk.darkOrange])
        .chartXSelection(value: hourSelection(hours))
        .frame(height: 180).padding(.vertical, 8)
    }

    private func hourSelection(_ hours: [HandoverAudit.Interval]) -> Binding<String?> {
        Binding(get: { selectedHour.map(clock.label) }, set: { label in
            if let label { selectedHour = hours.first { clock.label($0.start) == label }?.start }
        })
    }

    private func hourDetail(_ sample: HandoverAudit.Interval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            RoomCaption(title: clock.label(sample.start), color: RoomInk.teal)
            Text("\(sample.planned) planned · \(sample.completed) done · \(sample.reports) reported").font(.subheadline)
        }.accessibilityElement(children: .combine)
    }

    private func checks(_ audit: HandoverAudit) -> some View {
        Section {
            ForEach(HandoverPhase.allCases, id: \.self) { phase in
                phaseRow(phase, audit: audit)
            }
            LabeledContent("Completed on time", value: audit.onTimeRate())
        } header: { Text("Completion") } footer: {
            Text("On time means recorded at or before the scheduled end. A dash means there are no observations.")
        }.listRowBackground(RoomInk.surface)
    }

    private func phaseRow(_ phase: HandoverPhase, audit: HandoverAudit) -> some View {
        let counts = audit.progress(phase)
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(phase.rawValue, value: "\(counts.done) / \(counts.total)")
            if counts.total > 0 {
                ProgressView(value: Double(counts.done), total: Double(counts.total)).tint(RoomInk.teal)
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func delays(_ items: [HandoverTask]) -> some View {
        if !items.isEmpty {
            Section("Finished late · \(items.count)") {
                ForEach(items) { task in
                    NavigationLink { HandoverCheckDetail(clock: clock, book: $book, id: task.id) } label: {
                        let delay = ((task.completed ?? task.end) - task.end) * 15
                        LabeledContent(task.title, value: "+\(delay) min")
                    }
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func workload(_ audit: HandoverAudit) -> some View {
        Section {
            LabeledContent("Unstaffed", value: "\(audit.unstaffedMinutes()) min")
            ForEach(audit.minutesByPost(), id: \.post.id) { row in
                LabeledContent(row.post.id, value: "\(row.done) / \(row.assigned) min")
            }
        } header: { Text("Post workload") } footer: {
            Text("Completed and assigned minutes use scheduled durations. Overlapping checks count separately.")
        }.listRowBackground(RoomInk.surface)
    }

    private func issues(_ audit: HandoverAudit) -> some View {
        Section {
            LabeledContent("First reply", value: audit.medianLabel(audit.responseMinutes()))
            LabeledContent("Time to close", value: audit.medianLabel(audit.resolutionMinutes()))
            LabeledContent("Ever reopened", value: "\(audit.reopened())")
            if let ticket = audit.longestWait() { waiting(ticket) }
        } header: { Text("Issue response") } footer: {
            Text("Median minutes from report to first update or final closure. Unanswered reports use the current board time.")
        }.listRowBackground(RoomInk.surface)
    }

    private func waiting(_ item: HandoverTicket) -> some View {
        NavigationLink { HandoverTicketDetail(clock: clock, book: $book, id: item.id) } label: {
            handoverLabel("Longest unanswered · \(item.age(at: book.now)) min", item.title, symbol: "clock")
        }
    }

    @ViewBuilder private func issueTable(_ audit: HandoverAudit) -> some View {
        if !audit.tickets.isEmpty {
            Section("Issues · open / total") {
                ForEach(audit.categories(), id: \.topic) { value in
                    LabeledContent(value.topic.rawValue, value: "\(value.pending) / \(value.total)")
                }
            }.listRowBackground(RoomInk.surface)
        }
    }

    private func assets(_ audit: HandoverAudit) -> some View {
        let status = audit.assetChanges()
        return Section("Equipment") {
            LabeledContent("Restored to ready", value: "\(status.recovered)")
            LabeledContent("Out of use", value: "\(status.failed)")
            LabeledContent("Total spend", value: "$\(book.workshop.spending(role: role))")
            let items = audit.topCosts()
            if !items.isEmpty { repairCosts(items) }
        }.listRowBackground(RoomInk.surface)
    }

    private func repairCosts(_ items: [HandoverAsset]) -> some View {
        DisclosureGroup("Highest service costs") {
            ForEach(items) { item in
                NavigationLink { HandoverAssetDetail(clock: clock, book: $book, id: item.id) } label: {
                    LabeledContent(item.tag, value: "$\(item.cost())")
                }
            }
        }
    }

    private func property(_ audit: HandoverAudit) -> some View {
        let outstanding = audit.waitingProperty()
        return Section {
            LabeledContent("Missing reports", value: "\(outstanding.missing)")
            LabeledContent("In storage", value: "\(outstanding.stored)")
            LabeledContent("Returned", value: audit.returns())
            LabeledContent("Median time to return", value: audit.medianLabel(audit.turnaroundMinutes()))
        } header: { Text("Lost & found") } footer: {
            Text("Returns are measured against found items in the selected area. A pair counts as one found item.")
        }.listRowBackground(RoomInk.surface)
    }
}
