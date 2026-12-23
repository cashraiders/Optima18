import SwiftUI
import Charts

struct GuestDesk: View {
    @Binding var book: GuestBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var draft: GuestGroup?
    @State private var query = ""
    @State private var channel: GuestChannel?
    @State private var pending = false
    @State private var warning: String?
    @State private var clearing = false

    var body: some View {
        List {
            if book.groups.isEmpty { starter() }
            else {
                summary()
                filters()
                let shown = book.list(query: query, channel: channel, pending: pending)
                Section("Groups · \(shown.count)") {
                    if shown.isEmpty { Text("No results for these filters.") }
                    ForEach(shown) { item in groupRow(item) }
                }.listRowBackground(RoomInk.surface)
                if book.arrived > 0 {
                    Button("Reset door count", role: .destructive) { clearing = true }
                }
            }
        }
        .navigationTitle("Guest list").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(RoomPaper())
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ForEach(GuestChannel.allCases, id: \.self) { kind in
                        Button(kind.rawValue) { begin(kind) }
                    }
                } label: { Label("New group", systemImage: "plus") }
                .disabled(book.spare == 0 || book.groups.count >= 40)
                .accessibilityIdentifier("guests.add")
            }
        }
        .sheet(item: $draft) { item in
            NavigationStack { GuestForm(book: $book, plan: plan, group: item) }
        }
        .confirmationDialog("Clear all recorded admissions?", isPresented: $clearing) {
            Button("Reset counts", role: .destructive) { book.resetCounts() }
        }
        .opsWarning($warning)
    }

    private func starter() -> some View {
        Section {
            Text("Build a door list").font(.title2.bold())
            Text("Group guests by arrival window. Use anonymous labels. All counts and entrance fees are simulated.")
            Button {
                do { book = try GuestBook.fromDesk(plan) } catch { warning = error.localizedDescription }
            } label: {
                RoomActionLabel(title: "Use \(plan.expectedGuests) guests", symbol: "person.3.sequence")
            }.buttonStyle(.plain).accessibilityIdentifier("guests.useDesk")
            Button("Add a group instead") { begin(.advance) }
        } footer: {
            Text("The desk option creates four windows from the current arrival pattern at $12 per entry.")
        }.listRowBackground(RoomInk.surface)
    }

    private func begin(_ kind: GuestChannel) {
        let start = kind == .walkUp ? plan.durationHours * 2 : 0
        draft = kind.group(label: book.availableLabel(kind.rawValue), size: min(25, book.spare), slot: start)
    }

    private func summary() -> some View {
        let overflow = book.outOfHours(plan)
        return Section {
            LabeledContent("Checked in", value: "\(book.arrived) of \(book.issued)").font(.headline)
                .accessibilityIdentifier("guests.checked")
            ProgressView(value: Double(book.arrived), total: Double(max(1, book.issued))).tint(RoomInk.teal)
            if overflow.isEmpty {
                NavigationLink { DoorAnalysis(book: $book, plan: plan, propose: propose) } label: {
                    Label("Forecast & balance", systemImage: "chart.bar.xaxis")
                }.accessibilityIdentifier("guests.outlook")
            } else {
                Text("Outside opening hours · \(overflow.map(\.label).joined(separator: ", "))")
                    .foregroundStyle(RoomInk.darkOrange)
                Button("Fit flexible windows to this plan") {
                    do { try book.fitWindows(plan) } catch { warning = error.localizedDescription }
                }
            }
            NavigationLink { GuestCounter(book: $book, plan: plan) } label: {
                Label("Door counter", systemImage: "checkmark.circle")
            }.accessibilityIdentifier("guests.counter")
        } footer: {
            Text("Windows follow the current opening hour. They stay on this list when the desk changes.")
        }.listRowBackground(RoomInk.surface)
    }

    private func filters() -> some View {
        Section {
            TextField("Find a group or search waitlist", text: $query)
            Picker("Channel", selection: $channel) {
                Text("All").tag(GuestChannel?.none)
                ForEach(GuestChannel.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Toggle("Still to arrive", isOn: $pending)
        }.listRowBackground(RoomInk.surface)
    }

    private func groupRow(_ item: GuestGroup) -> some View {
        Button { draft = item } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(item.label).font(.headline)
                    if item.pinned { Image(systemName: "pin.fill").accessibilityLabel("Fixed") }
                    Spacer()
                    Text("\(item.arrived)/\(item.issued)").monospacedDigit()
                }
                Text("\(item.channel.rawValue) · \(item.bookingWindow(plan))").foregroundStyle(RoomInk.teal)
                Text("\(item.turnout()) expected · \(shiftMoney(item.price)) · \(item.waiting) waiting")
                    .font(.subheadline).foregroundStyle(RoomInk.muted)
            }.padding(.vertical, 4)
        }.buttonStyle(.plain).accessibilityIdentifier("guests.group")
    }
}

private struct GuestForm: View {
    @Binding var book: GuestBook
    let plan: RoomtonePlan
    @State var group: GuestGroup
    @Environment(\.dismiss) private var dismiss
    @State private var warning: String?
    @State private var mode = Change.details
    @State private var target: UUID?
    @State private var amount = 1
    @State private var deleting = false

    enum Change: String, CaseIterable {
        case details = "Details", split = "Split", move = "Move", release = "Waitlist"
    }
    private var original: GuestGroup? { book.groups.first { $0.id == group.id } }
    private var countLimit: Int {
        guard let original else { return 0 }
        switch mode {
        case .details: return book.spare + original.issued
        case .release: return min(book.spare, original.waiting)
        case .move, .split: return min(original.issued - 1, original.remaining)
        }
    }

    var body: some View {
        Form {
            if original != nil {
                Picker("Edit", selection: $mode) {
                    ForEach(Change.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).onChange(of: mode) { amount = 1 }
            }
            if mode == .details { editFields() }
            else { allocation() }
        }
        .navigationTitle(original == nil ? "New group" : "Guest group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(mode == .details ? "Save" : "Apply") { commit() }
                    .disabled(mode != .details && (countLimit < 1 || (mode == .move && target == nil)))
            }
        }
        .confirmationDialog("Remove this group and its waitlist?", isPresented: $deleting) {
            Button("Remove group", role: .destructive) { commit(removing: true) }
        }
        .opsWarning($warning)
    }

    @ViewBuilder private func editFields() -> some View {
        Section("Invitation") {
            TextField("Group label", text: $group.label)
            Picker("Channel", selection: $group.channel) {
                ForEach(GuestChannel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(group.arrived > 0)
            Stepper("Issued · \(group.issued)", value: $group.issued,
                    in: max(1,group.arrived)...max(1,book.spare + (original?.issued ?? 0)))
            Stepper("Waitlist · \(group.waiting)", value: $group.waiting, in: 0...1200)
            Stepper("Entry · \(shiftMoney(group.price))", value: $group.price, in: 0...100).disabled(group.arrived > 0)
            Stepper("Expected · \(group.chance)%", value: $group.chance, in: 0...100, step: 5)
            Text("\(group.turnout()) projected arrivals · at least \(group.arrived) already in.")
        }
        Section("Timing") {
            timeFields(span: group.span)
            Stepper("Length · \(group.span * 15) min", value: $group.span, in: 1...max(1, plan.durationHours * 4 - group.start))
                .disabled(group.arrived > 0)
            Toggle("Keep this window fixed", isOn: $group.pinned)
        }
        if let original {
            Button("Remove group", role: .destructive) { deleting = true }.disabled(original.arrived > 0)
        }
    }

    private func timeFields(span: Int) -> some View {
        let maxSlot = max(0, plan.durationHours * 4 - span)
        let first = min(group.start, maxSlot)
        return VStack(alignment: .leading) {
            Text("Starts \(first * 15) min after doors")
            Slider(value: Binding(get: { Double(first) }, set: { group.start = Int($0) }), in: 0...Double(max(1, maxSlot)), step: 1)
                .disabled(maxSlot == 0 || (mode == .details && group.arrived > 0))
            if group.start > maxSlot {
                Button("Move to last available slot") { group.start = maxSlot }.disabled(group.arrived > 0 && mode == .details)
            }
        }
    }

    @ViewBuilder private func allocation() -> some View {
        Section {
            if countLimit > 0 {
                Stepper("Places · \(amount)", value: $amount, in: 1...countLimit)
                if mode == .move {
                    Picker("Destination", selection: $target) {
                        Text("Choose group").tag(UUID?.none)
                        ForEach(book.groups.filter { $0.id != group.id }) { Text($0.label).tag(Optional($0.id)) }
                    }
                    Text("Transferred guests take the new group’s price and time.")
                } else if mode == .split, let original {
                    timeFields(span: original.span)
                    Text("The new group keeps its channel and price. Clear the waitlist first.")
                } else { Text("Issue new places to this group’s waiting list.") }
            } else {
                Text(mode == .release ? "No waiting guests or no room left on the list." : "Keep at least one place here. Only unused places can move.")
            }
        } footer: { Text("This action uses the saved group. Unsaved changes in Details are discarded.") }
    }

    private func commit(removing: Bool = false) {
        do {
            var next = book
            if removing { try next.drop(group.id) }
            else {
                switch mode {
                case .details:
                    guard group.end <= plan.durationHours * 4 else { throw DoorIssue.unplaced }
                    try next.save(group)
                case .release: try next.releaseWaitlist(group.id, amount: amount)
                case .split: try next.split(group.id, count: amount, newStart: group.start)
                case .move:
                    guard let target else { throw DoorIssue.missing }
                    try next.transfer(amount, from: group.id, to: target)
                }
            }
            book = next
            guard book == next else { throw OperationsIssue.write }
            dismiss()
        } catch { warning = error.localizedDescription }
    }
}

private struct GuestCounter: View {
    @Binding var book: GuestBook
    let plan: RoomtonePlan
    @State private var slot = 0
    @State private var increment = 1
    @State private var all = true
    @State private var warning: String?

    var body: some View {
        List {
            Section {
                Toggle("Include every window", isOn: $all)
                if !all { Stepper("Minute \(slot * 15) after opening", value: $slot, in: 0...(plan.durationHours * 4 - 1)) }
                Stepper("Batch · \(increment)", value: $increment, in: 1...50)
                Text("\(book.arrived) checked in").font(.title2.bold()).accessibilityIdentifier("counter.total")
                Text("Recorded door income · \(shiftMoney(book.groups.reduce(0) { $0 + $1.price * $1.arrived }))")
            } footer: { Text("Practice counts only. No tickets or payments are processed.") }
            let items = book.groups.filter { all || ($0.start..<$0.end).contains(slot) }
            if items.isEmpty { Text("No arrivals scheduled here.") }
            ForEach(items) { item in controls(item) }
        }.navigationTitle("Door counter").opsWarning($warning)
    }

    private func controls(_ item: GuestGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.label).font(.headline)
            Text("\(item.bookingWindow(plan)) · \(item.remaining) places left")
            HStack {
                Button("Reverse") { record(item, by: -increment) }.disabled(item.arrived < increment)
                Spacer()
                Button("Admit \(increment)") { record(item, by: increment) }.disabled(item.remaining < increment)
                    .accessibilityIdentifier("counter.admit")
            }.buttonStyle(.bordered)
        }
    }

    private func record(_ item: GuestGroup, by change: Int) {
        do { try book.checkIn(item.id, change: change) } catch { warning = error.localizedDescription }
    }
}

