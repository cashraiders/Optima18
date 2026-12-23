import SwiftUI
import Charts

struct SeasonPlanner: View {
    @Binding var book: SeasonBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var selected = ClubDay(Date())
    @State private var query = ""
    @State private var confirmedOnly = false
    @State private var acrossMonths = false
    @State private var editor: CalendarEdit?
    @State private var warning: String?
    @State private var started = false

    private var filtered: [ClubBooking] {
        book.search(month: acrossMonths ? nil : selected, query: query, confirmedOnly: confirmedOnly)
    }

    var body: some View {
        List {
            Section {
                monthPicker()
                dayGrid()
                dayActions()
            } footer: {
                Text("Orange dots mark bookings. Outlined circles mark holds. Dark days block setup through cleanup, including overnight hours.")
            }.listRowBackground(RoomInk.surface)
            Section {
                Toggle("Include all months", isOn: $acrossMonths)
                Toggle("Confirmed only", isOn: $confirmedOnly)
                TextField("Search nights, artists or notes", text: $query)
                if !filtered.isEmpty {
                    NavigationLink { SeasonBudget(events: filtered) } label: {
                        Label("Season forecast", systemImage: "chart.xyaxis.line")
                    }.accessibilityIdentifier("season.forecast")
                }
            } header: {
                Text("Agenda · \(filtered.count) \(filtered.count == 1 ? "night" : "nights")")
            }.listRowBackground(RoomInk.surface)
            if filtered.isEmpty {
                ContentUnavailableView("No nights here", systemImage: "calendar",
                    description: Text("Schedule your desk plan or change the agenda filters."))
                    .listRowBackground(Color.clear)
            }
            ForEach(filtered) { item in
                NavigationLink {
                    BookingDetail(book: $book, id: item.id, desk: plan, propose: propose)
                } label: {
                    agendaRow(item)
                }
                .accessibilityIdentifier("season.night")
                .listRowBackground(RoomInk.surface)
            }
            if !book.dark.isEmpty { closures() }
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .navigationTitle("Season calendar").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !started {
                let initial = ClubDay(plan.eventDate)
                selected = initial.date() == nil ? ClubDay(Date()) : initial
                started = true
            }
        }
        .sheet(item: $editor) { edit in
            CalendarEditor(book: $book, edit: edit) { day in
                selected = day
                query = ""
                confirmedOnly = false
            }
        }
        .opsWarning($warning)
    }

    private func monthPicker() -> some View {
        HStack {
            monthButton(-1)
            Spacer()
            Button { selected = ClubDay(Date()) } label: {
                Text((selected.date() ?? Date()).formatted(.dateTime.month(.wide).year()))
                    .font(.headline).foregroundStyle(RoomInk.ink)
            }.accessibilityHint("Show today")
            Spacer()
            monthButton(1)
        }.buttonStyle(.borderless)
    }

    private func monthButton(_ direction: Int) -> some View {
        let next = selected.adding(.month, direction)
        return Button {
            if let next { selected = next }
        } label: {
            Image(systemName: direction == 1 ? "chevron.right" : "chevron.left").frame(width: 44, height: 44)
        }.disabled(next == nil).accessibilityLabel(direction == 1 ? "Next month" : "Previous month")
    }

    private func dayGrid() -> some View {
        let days = selected.grid()
        let byDay = Dictionary(grouping: book.bookings, by: \.day)
        return ScrollView(.horizontal, showsIndicators: true) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 0), count: 7), spacing: 1) {
                ForEach(["Mo","Tu","We","Th","Fr","Sa","Su"], id: \.self) { name in
                    Text(name).font(.caption).foregroundStyle(RoomInk.muted)
                }
                ForEach(days.indices, id: \.self) { index in
                    if let day = days[index] { dayCell(day, events: byDay[day] ?? []) }
                    else { Color.clear.frame(width: 44, height: 44) }
                }
            }.frame(width: 308)
        }.listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
    }

    private func dayCell(_ day: ClubDay, events: [ClubBooking]) -> some View {
        let closed = book.dark.contains(day)
        let active = day == selected
        let reserved = events.contains(where: \.confirmed)
        return Button { selected = day } label: {
            VStack(spacing: 2) {
                Text("\(day.day)").font(.callout.monospacedDigit()).strikethrough(closed)
                Circle().fill(reserved ? RoomInk.orange : Color.clear)
                    .overlay(Circle().strokeBorder(RoomInk.darkOrange)).frame(width: 6, height: 6)
                    .opacity(events.isEmpty ? 0 : 1)
            }.frame(width: 44, height: 44)
                .foregroundStyle(active ? RoomInk.teal : closed ? RoomInk.muted : RoomInk.ink)
                .background(active ? RoomInk.mist : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(day.date()?.formatted(RoomClock.eventDay) ?? "Unavailable day")
            .accessibilityValue(closed ? "Dark day" : events.count == 1 ? "1 night" : "\(events.count) nights")
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func dayActions() -> some View {
        let closed = book.dark.contains(selected)
        return VStack(alignment: .leading, spacing: 10) {
            Text(selected.date()?.formatted(RoomClock.eventDay) ?? "Unavailable").font(.headline)
            ForEach(book.bookings.filter { $0.day == selected }.sorted(by: SeasonBook.chronological)) { night in
                Text("\(RoomClock.label(night.plan.openingHour)) · \(night.plan.title)").font(.subheadline)
            }
            if !closed {
                Button {
                    var item = ClubBooking(plan: plan)
                    item.day = selected
                    editor = CalendarEdit(draft: item, adding: true)
                } label: { RoomActionLabel(title: "Schedule desk plan", symbol: "calendar.badge.plus") }
                .buttonStyle(.plain).accessibilityIdentifier("season.schedule")
            }
            Button(closed ? "Reopen day" : "Mark as dark day") {
                do { try book.toggleClosure(selected) } catch { warning = error.localizedDescription }
            }.buttonStyle(.borderless).frame(minHeight: 44)
        }
    }

    private func agendaRow(_ item: ClubBooking) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.day.date()?.formatted(RoomClock.eventDay) ?? "Unavailable").font(.caption).foregroundStyle(RoomInk.teal)
            Text(item.plan.title).font(.headline)
            Text("\(RoomClock.label(item.plan.openingHour)) · \(item.confirmed ? "Confirmed" : "Hold") · \(item.plan.dj.title)")
                .font(.subheadline).foregroundStyle(RoomInk.muted)
        }.padding(.vertical, 4)
    }

    private func closures() -> some View {
        Section("Dark days") {
            ForEach(book.dark.sorted(), id: \.self) { day in
                Button(day.date()?.formatted(RoomClock.eventDay) ?? "Unavailable") {
                    selected = day
                    acrossMonths = false
                }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

private struct CalendarEdit: Identifiable {
    let id = UUID()
    var draft: ClubBooking
    let adding: Bool
}

private struct CalendarEditor: View {
    @Binding var book: SeasonBook
    @State var edit: CalendarEdit
    let saved: (ClubDay) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var count = 1
    @State private var weeks = 1
    @State private var warning: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Night name", text: $edit.draft.plan.title)
                    DatePicker("Show date", selection: dateBinding, displayedComponents: .date)
                    Stepper("Doors at \(RoomClock.label(edit.draft.plan.openingHour))", value: $edit.draft.plan.openingHour, in: 0...23)
                    Stepper("Open for \(edit.draft.plan.durationHours) hours", value: $edit.draft.plan.durationHours, in: 3...10)
                    Stepper("Setup · \(edit.draft.setup) h", value: $edit.draft.setup, in: 0...6)
                    Stepper("Cleanup · \(edit.draft.cleanup) h", value: $edit.draft.cleanup, in: 0...6)
                } footer: {
                    Text("The calendar uses venue hours. No daylight saving hour is added to a simulated shift.")
                }
                if edit.adding { seriesControls() }
                Section {
                    Toggle("Confirm booking", isOn: $edit.draft.confirmed)
                    TextField("Production note", text: $edit.draft.note, axis: .vertical)
                } footer: {
                    Text("Confirmed dates are locked until you release them. Keep notes under 200 characters.")
                }
                if let issue = previewIssue {
                    Section {
                        Text(issue).foregroundStyle(RoomInk.destructive)
                        Button("Find next free day", action: findDay)
                    }
                }
            }.navigationTitle(edit.adding ? "New booking" : "Edit night")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).accessibilityIdentifier("season.save")
                    }
                }
                .opsWarning($warning)
        }
    }

    private var dateBinding: Binding<Date> {
        Binding(get: { edit.draft.day.date() ?? Date() }, set: { edit.draft.day = ClubDay($0) })
    }

    private var previewIssue: String? {
        do { _ = try proposedCalendar() }
        catch { return error.localizedDescription }
        return nil
    }

    private func seriesControls() -> some View {
        Section("Weekly series") {
            Stepper("Dates · \(count)", value: $count, in: 1...12)
            if count > 1 {
                Stepper("Every \(weeks) weeks", value: $weeks, in: 1...8)
                if let end = edit.draft.day.adding(.day, 7 * weeks * (count - 1))?.date() {
                    Text("Ends \(end.formatted(RoomClock.eventDay))").foregroundStyle(RoomInk.teal)
                }
            }
        }
    }

    private func proposedCalendar() throws -> SeasonBook {
        var next = book
        var item = edit.draft
        item.plan.title = item.plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.plan = try item.scheduledPlan()
        if edit.adding { try next.insert(item.repeats(count: count, every: weeks)) }
        else { try next.update(item) }
        return next
    }

    private func findDay() {
        var candidate = edit.draft
        candidate.confirmed = false
        if let day = book.nextOpening(for: candidate, after: candidate.day, copying: edit.adding) {
            edit.draft.day = day
        } else {
            warning = "No open slot for this show in the next 60 days. Check the name and hours."
        }
    }

    private func save() {
        do {
            let next = try proposedCalendar()
            book = next
            guard book == next else { throw OperationsIssue.write }
            saved(edit.draft.day)
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

private struct BookingDetail: View {
    @Binding var book: SeasonBook
    let id: UUID
    let desk: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var edit: CalendarEdit?
    @State private var removal = false
    @State private var offset = 7
    @State private var message: String?

    var body: some View {
        Group {
            if let item = book.bookings.first(where: { $0.id == id }) {
                List {
                    Section {
                        Text(item.plan.title).font(.title2.bold())
                        Text("\(item.day.date()?.formatted(RoomClock.eventDay) ?? "") · \(RoomClock.label(item.plan.openingHour))")
                        Text("\(item.setup) h setup · \(item.plan.durationHours) h show · \(item.cleanup) h cleanup")
                        if !item.note.isEmpty { Text(item.note).foregroundStyle(RoomInk.muted) }
                        Button("Compare with desk") {
                            do { propose(try item.scheduledPlan()) } catch { message = error.localizedDescription }
                        }
                        Button(item.confirmed ? "Release to hold" : "Confirm night") {
                            change { try $0.toggleStatus(item.id) }
                        }
                    }
                    editActions(item)
                    if book.related(to: item, wholeSeries: true).count > 1 { seriesActions(item) }
                }
                .confirmationDialog("Remove booking?", isPresented: $removal) {
                    Button("Remove this date", role: .destructive) { remove(item, series: false) }
                    if item.series != nil {
                        Button("Remove entire series", role: .destructive) { remove(item, series: true) }
                    }
                }
            } else { ContentUnavailableView("Booking removed", systemImage: "calendar.badge.minus") }
        }
        .navigationTitle("Booking").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $edit) { value in CalendarEditor(book: $book, edit: value) { _ in } }
        .opsWarning($message)
    }

    private func editActions(_ item: ClubBooking) -> some View {
        Section {
            Button("Copy to another date") {
                guard let day = book.nextOpening(for: item, after: item.day, copying: true),
                      let next = try? item.moved(to: day, copying: true) else {
                    message = "No free time for this booking in the next 60 days."
                    return
                }
                edit = CalendarEdit(draft: next, adding: true)
            }
            if !item.confirmed {
                Button("Edit night") { edit = CalendarEdit(draft: item, adding: false) }
                Button("Preview current desk setup") {
                    do { edit = CalendarEdit(draft: try item.replacingSetup(with: desk), adding: false) }
                    catch { message = error.localizedDescription }
                }
                Button("Remove booking", role: .destructive) { removal = true }
            }
        }
    }

    private func seriesActions(_ item: ClubBooking) -> some View {
        Section("Shift all dates in this series") {
            Stepper("\(offset) days", value: $offset, in: -60...60)
            Button("Move series") { change { try $0.shiftSeries(item, by: offset) } }
                .disabled(offset == 0 || item.confirmed)
        }
    }

    private func change(_ update: (inout SeasonBook) throws -> Void) {
        do {
            var next = book
            try update(&next)
            book = next
            if book != next { throw OperationsIssue.write }
        } catch { message = error.localizedDescription }
    }

    private func remove(_ item: ClubBooking, series: Bool) {
        change { try $0.remove(item, wholeSeries: series) }
        if !book.bookings.contains(where: { $0.id == id }) { dismiss() }
    }
}


private struct SeasonBudget: View {
    let events: [ClubBooking]
    @State private var reserve = 4000
    @State private var overhead = 200
    @State private var turnout = 100
    @State private var result: SeasonReport?

    var body: some View {
        List {
            Section {
                Stepper("Float · \(shiftMoney(reserve))", value: $reserve, in: 0...100_000, step: 500)
                Stepper("Extra cost · \(shiftMoney(overhead))", value: $overhead, in: 0...5000, step: 50)
                Stepper("Turnout · \(turnout)%", value: $turnout, in: 50...150, step: 5)
            } footer: {
                Text("The forecast covers the current agenda. Extra costs apply per night. Your bookings stay unchanged.")
            }
            if let result {
                balanceSheet(result)
                cashChart(result)
                costTable(result)
                ForEach(result.lines) { line in breakdown(line) }
                ShareLink(item: result.shareSummary()) { Label("Share season sheet", systemImage: "square.and.arrow.up") }
            } else { ProgressView("Calculating shows…") }
        }
        .navigationTitle("Season forecast")
        .task(id: [reserve, overhead, turnout]) {
            result = nil
            if let report = try? await SeasonReport.forecast(events: events, reserve: reserve, overhead: overhead, turnout: turnout),
               !Task.isCancelled { result = report }
        }
    }

    private func balanceSheet(_ report: SeasonReport) -> some View {
        let cash = report.cashFlow()
        let ending = cash.last?.balance ?? report.reserve
        let needed = report.requiredFloat()
        return Section("Projected balances") {
            LabeledContent("Closing", value: shiftMoney(ending)).font(.title2.bold())
            LabeledContent("Season margin", value: shiftMoney(ending - report.reserve))
            LabeledContent("Minimum float", value: shiftMoney(needed))
            if needed > report.reserve {
                Text("Add \(shiftMoney(needed - report.reserve)) before the first show to cover every opening.")
                    .foregroundStyle(RoomInk.darkOrange)
                if needed <= 100_000 {
                    Button("Use enough float") { reserve = ((needed + 499) / 500) * 500 }
                }
            }
            if let score = report.guestScore() { LabeledContent("Mood by guest", value: "\(score)%") }
        }
    }

    private func cashChart(_ report: SeasonReport) -> some View {
        let cash = report.cashFlow()
        return Section {
            Chart {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(RoomInk.muted)
                ForEach(Array(cash.enumerated()), id: \.element.id) { index, point in
                    BarMark(x: .value("Show", index + 1), yStart: .value("Opening", point.low),
                            yEnd: .value("Closing", point.balance))
                        .foregroundStyle(point.low < 0 ? RoomInk.orange : RoomInk.teal)
                }
            }.frame(height: 180)
        } header: { Text("Cash during each show") }
          footer: { Text("The lower edge is the balance after paying costs. Orange marks a shortfall before doors.") }
    }

    private func costTable(_ report: SeasonReport) -> some View {
        Group {
            Section("Expenses") {
                ForEach(report.costSplit(), id: \.0) { title, value in LabeledContent(title, value: shiftMoney(value)) }
            }
            Section("Net by theme") {
                ForEach(report.rankByContribution(), id: \.0) { theme, value in LabeledContent(theme.title, value: shiftMoney(value)) }
            }
        }
    }

    private func breakdown(_ line: SeasonLine) -> some View {
        Section(line.event.day.date()?.formatted(RoomClock.eventDay) ?? "Booking") {
            Text(line.event.plan.title).font(.headline)
            LabeledContent("Admitted", value: "\(line.entries)")
            LabeledContent("Net after extras", value: shiftMoney(line.forecast.net - overhead))
            Text(line.narrative()).font(.subheadline).foregroundStyle(RoomInk.muted)
        }
    }
}
