import SwiftUI

struct HandoverStarter: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set(HandoverPack.allCases)
    @State private var staff = true
    @State private var message: String?

    var body: some View {
        List {
            Section {
                ForEach(HandoverPack.allCases, id: \.self) { pack in
                    packButton(pack, additions: pack.additions(to: book.checks, plan: clock.plan))
                }
            } footer: {
                Text("Checks with the same name, start time and team are skipped. Service rounds follow the hourly forecast.")
            }.listRowBackground(RoomInk.surface)
            Section {
                Toggle("Fill unassigned posts", isOn: $staff)
                let added = selected.reduce(0) { $0 + $1.additions(to: book.checks, plan: clock.plan).count }
                Button("Add \(added) checks", action: install).disabled(added == 0).accessibilityIdentifier("handover.install")
            } footer: {
                Text("Filling posts includes existing checks without a post. Review any gaps after adding the checks.")
            }.listRowBackground(RoomInk.surface)
            preview()
        }.handoverPage("Build a checklist").handoverWarning($message)
    }

    private func packButton(_ pack: HandoverPack, additions: [HandoverTask]) -> some View {
        let checked = selected.contains(pack) && !additions.isEmpty
        return Button {
            if checked { selected.remove(pack) }
            else { selected.insert(pack) }
        } label: {
            HStack {
                Label(pack.rawValue, systemImage: checked ? "checkmark.circle.fill" : "circle")
                Spacer()
                Text("+\(additions.count)").font(.roomCode(14))
            }
        }.disabled(additions.isEmpty).accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func preview() -> some View {
        let additions = HandoverPack.allCases.filter(selected.contains).flatMap {
            $0.additions(to: book.checks, plan: clock.plan)
        }.sorted(by: HandoverTask.scheduled)
        return Section("Preview") {
            ForEach(additions) { item in
                VStack(alignment: .leading, spacing: 5) {
                    RoomCaption(title: clock.label(item.start) + " · " + item.role.rawValue, color: RoomInk.teal)
                    Text(item.title).font(.headline)
                    if !item.note.isEmpty { Text(item.note).font(.subheadline).foregroundStyle(RoomInk.muted) }
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func install() {
        do {
            book.checks = try book.checks.adding(selected, plan: clock.plan, staff: staff)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}

struct HandoverCoverage: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var showEmpty = false

    var body: some View {
        List {
            overview()
            gaps()
            ForEach(CrewRole.allCases, id: \.self) { team in
                teamRows(team)
            }
        }.handoverPage("Post coverage")
    }

    private func overview() -> some View {
        Section {
            NavigationLink { HandoverAllocation(clock: clock, book: $book) } label: {
                handoverLabel("Assign posts", "Preview a balanced rota for pending work", symbol: "person.2.badge.gearshape")
            }.disabled(book.checks.tasks.isEmpty)
            Toggle("Show unused posts", isOn: $showEmpty)
        } footer: {
            Text("Each crew post can cover one check at a time. Peak demand includes completed checks at their scheduled times.")
        }.listRowBackground(RoomInk.surface)
    }

    @ViewBuilder private func gaps() -> some View {
        let items = book.checks.matches(.init(status: .gap), plan: clock.plan, now: book.now)
        if !items.isEmpty {
            Section("Check cover · \(items.count)") {
                ForEach(items) { item in
                    NavigationLink { HandoverCheckDetail(clock: clock, book: $book, id: item.id) } label: {
                        handoverLabel(item.title, book.checks.warning(item, plan: clock.plan) ?? "", symbol: "exclamationmark.triangle")
                    }
                }
            }.listRowBackground(RoomInk.blush)
        }
    }

    private func teamRows(_ role: CrewRole) -> some View {
        Section(role.rawValue + " · \(role.staffing(in: clock.plan)) posts") {
            if let peak = book.checks.peak(for: role, plan: clock.plan) {
                LabeledContent("Peak · \(clock.label(peak.quarter))", value: "\(peak.count) simultaneous")
                    .foregroundStyle(peak.count > role.staffing(in: clock.plan) ? RoomInk.darkOrange : RoomInk.teal)
            } else {
                Text("No checks assigned to this team.").foregroundStyle(RoomInk.muted)
            }
            ForEach(HandoverPost.roster(clock.plan, role: role)) { post in
                let tasks = book.checks.assigned(to: post)
                if !tasks.isEmpty || showEmpty { postRow(post, tasks: tasks) }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func postRow(_ post: HandoverPost, tasks: [HandoverTask]) -> some View {
        let minutes = tasks.reduce(0) { $0 + $1.length * 15 }
        return NavigationLink { HandoverPostSheet(clock: clock, book: $book, post: post) } label: {
            LabeledContent(post.id, value: "\(tasks.count) checks · \(minutes) min")
        }
    }
}

private struct HandoverAllocation: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @Environment(\.dismiss) private var dismiss
    @State private var rebuild = false

    var body: some View {
        let next = book.checks.allocating(clock.plan, rebuild: rebuild)
        let changes = next.changes(from: book.checks)
        List {
            settings()
            comparison(next)
            Section {
                Button("Apply \(changes.count) changes") { book.checks = next; dismiss() }.disabled(changes.isEmpty)
            }.listRowBackground(RoomInk.surface)
            detail(changes)
        }.handoverPage("Assign posts")
    }

    private func settings() -> some View {
        Section {
            Toggle("Reassign all pending checks", isOn: $rebuild)
        } footer: {
            Text("Urgent checks go first, then longer checks. Each gets the free post with the fewest assigned minutes. Completed checks stay fixed.")
        }.listRowBackground(RoomInk.surface)
    }

    private func comparison(_ next: HandoverBoard) -> some View {
        let filter = HandoverFilter(status: .gap)
        let before = book.checks.matches(filter, plan: clock.plan, now: book.now).count
        let after = next.matches(filter, plan: clock.plan, now: book.now).count
        return Section("Preview") {
            LabeledContent("Coverage gaps", value: "\(before) → \(after)")
            if after > 0 { Text("Some checks still need a post or a new time.").foregroundStyle(RoomInk.darkOrange) }
        }.listRowBackground(RoomInk.night)
    }

    private func detail(_ changes: [HandoverTask]) -> some View {
        Section("Changes") {
            ForEach(changes) { task in
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.headline)
                    Text("\(book.checks.task(task.id)?.owner ?? "") → \(task.owner)").font(.subheadline).foregroundStyle(RoomInk.teal)
                }
            }
        }.listRowBackground(RoomInk.surface)
    }
}

private struct HandoverPostSheet: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    let post: HandoverPost
    @State private var pending = false

    var body: some View {
        let items = book.checks.assigned(to: post).filter { !pending || $0.completed == nil }
        List {
            Section {
                Toggle("Pending only", isOn: $pending)
                ShareLink(item: brief(items)) { Label("Share post sheet", systemImage: "square.and.arrow.up") }.disabled(items.isEmpty)
            } footer: { Text("Includes check names and times. Notes stay in the book.") }
                .listRowBackground(RoomInk.surface)
            calls(items)
        }.handoverPage(post.id)
    }

    private func calls(_ items: [HandoverTask]) -> some View {
        Section("Calls · \(items.count)") {
            ForEach(items) { item in
                NavigationLink { HandoverCheckDetail(clock: clock, book: $book, id: item.id) } label: {
                    handoverLabel(item.title, "\(clock.label(item.start)) – \(clock.label(item.end))",
                                  symbol: item.completed != nil ? "checkmark.circle" : "clock")
                }
            }
        }.listRowBackground(RoomInk.surface)
    }

    private func brief(_ items: [HandoverTask]) -> String {
        let heading = clock.plan.title + " · " + post.id
        return ([heading] + items.map { "\(clock.label($0.start)) – \(clock.label($0.end)) · \($0.title)" }).joined(separator: "\n")
    }
}
