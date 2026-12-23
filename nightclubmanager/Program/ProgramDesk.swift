import SwiftUI

private enum ShowPanel: Identifiable {
    case editor(ShowSet, existing: Bool), arrange(ShowTool?), cast, run, report

    var id: String {
        switch self {
        case .editor(let set, _): set.id.uuidString
        case .arrange(let tool): tool?.rawValue ?? "arrange"
        case .cast: "cast"
        case .run: "run"
        case .report: "report"
        }
    }
    var managesDismissal: Bool {
        if case .editor = self { return true }
        return false
    }
}

/// The show's binding is the same book that the venue stores and undoes.
/// Every multi-set action produces one revision, including automatic repairs.
struct ProgramDesk: View {
    @Binding var book: ProgramBook
    let plan: RoomtonePlan
    let propose: (RoomtonePlan) -> Void
    @State private var panel: ShowPanel?
    @State private var query = ""
    @State private var role: ShowRole?
    @State private var error: String?
    @State private var removing: ShowSet?

    var body: some View {
        let night = ShowNight(plan: plan, book: book)
        let issues = night.preflight()
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s18) {
                overview(night)
                commandDeck(night)
                if !night.sets.isEmpty {
                    if !issues.isEmpty { warnings(issues, night) }
                    proposal(night, blocked: issues.contains(where: \.critical))
                    trackList(night)
                }
            }
            .padding(RoomInk.gutter)
        }
        .background(RoomPaper())
        .navigationTitle("Show order").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $panel) { item in
            NavigationStack {
                destination(item, night)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if !item.managesDismissal {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { panel = nil }
                            }
                        }
                    }
            }
            .tint(RoomInk.darkOrange)
        }
        .alert("Change unavailable", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Close") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Remove this set and its cues?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { item in
            Button("Remove set", role: .destructive) { edit { try $0.remove(item) } }
        }
    }

    @ViewBuilder private func destination(_ item: ShowPanel, _ night: ShowNight) -> some View {
        switch item {
        case .editor(let set, let existing):
            ShowSetEditor(book: $book, plan: plan, set: set, existing: existing)
        case .arrange(let tool):
            ShowPreview(book: $book, plan: plan, tool: tool)
        case .cast:
            ShowCastPicker(book: $book, night: night)
        case .run:
            ShowPlayback(night: night)
        case .report:
            ShowReport(night: night)
        }
    }

    private func edit(_ change: (inout ProgramBook) throws -> Void) {
        do { book = try book.applying(change) }
        catch { self.error = error.localizedDescription }
    }

    private func overview(_ night: ShowNight) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s12) {
            RoomCaption(title: "\(night.plan.clock(at: 0)) – \(night.plan.clock(at: night.slots))   /   main booth", color: RoomInk.teal)
            Text(plan.title).font(.title2.bold())
            ShowGraph(night: night)
            if night.sets.isEmpty {
                Text("Build a running order from the crowd forecast or start with a single set. Each column covers 15 minutes.")
                    .foregroundStyle(RoomInk.muted).font(.subheadline)
            } else {
                Text("\(night.sets.count) sets · \(night.sets.reduce(0) { $0 + $1.cues.count }) cues · \(night.energyScore())% energy match")
                    .font(.subheadline.monospacedDigit())
            }
        }
        .padding(RoomSpace.s16)
        .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
    }

    private func addSet(_ night: ShowNight) {
        do {
            let item = try ShowArranger(book: book, plan: night.plan).nextSet()
            panel = .editor(item, existing: false)
        } catch { self.error = error.localizedDescription }
    }

    private func commandDeck(_ night: ShowNight) -> some View {
        VStack(spacing: RoomSpace.s8) {
            if night.sets.isEmpty {
                Button { panel = .arrange(nil) } label: {
                    RoomActionLabel(title: "Arrange the night", symbol: "wand.and.stars")
                }.buttonStyle(.plain).accessibilityIdentifier("program.arrange")
            } else {
                Button { panel = .run } label: {
                    RoomActionLabel(title: "Run sheet", symbol: "play.fill")
                }.buttonStyle(.plain).accessibilityIdentifier("program.run")
            }
            HStack {
                Button("Add set", systemImage: "plus") { addSet(night) }
                    .disabled(!night.assignments.contains(where: \.isEmpty))
                    .accessibilityIdentifier("program.add")
                Spacer()
                if !night.sets.isEmpty {
                    Menu {
                        Button("Arrange the night") { panel = .arrange(nil) }
                        ForEach(ShowTool.allCases.filter { $0 != .cover || night.runningTime(.guest) > 0 }) { tool in
                            Button(tool.rawValue) { panel = .arrange(tool) }
                        }
                    } label: { Label("Arrange", systemImage: "wand.and.stars") }
                    .accessibilityIdentifier("program.arrange")
                }
            }.buttonStyle(.bordered).tint(RoomInk.darkOrange)
            if !night.sets.isEmpty {
                Button { panel = .cast } label: {
                    BenchModuleRow(title: "Cast", subtitle: castSummary(night), symbol: "music.mic")
                }.buttonStyle(.plain).accessibilityIdentifier("program.cast")
                Button { panel = .report } label: {
                    BenchModuleRow(title: "Show report", subtitle: "Inspect crowd fit, handoffs and booth time.", symbol: "chart.xyaxis.line")
                }.buttonStyle(.plain).accessibilityIdentifier("program.report")
            }
        }
    }

    private func castSummary(_ night: ShowNight) -> String {
        let names = night.runningTime(.guest) > 0
            ? "\(night.cast.dj.title) + \(night.cast.performer(.guest))"
            : night.cast.dj.title
        return "\(names) · $\(night.cast.fee(for: night.sets))"
    }

    private func warnings(_ issues: [ShowIssue], _ night: ShowNight) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s10) {
            BenchHeading("Preflight", caption: "Resolve red flags before sending the show to the desk.")
            ForEach(issues) { issue in
                let color = issue.critical ? RoomInk.destructive : RoomInk.darkOrange
                Button { resolve(issue, night) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(night.plan.clock(at: issue.time)).font(.callout.monospacedDigit())
                        Text(issue.reason).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .frame(minHeight: 44).foregroundStyle(color)
                }
                .accessibilityHint(issue.critical ? "Review a blocking conflict" : "Review a transition")
            }
        }
    }

    private func resolve(_ issue: ShowIssue, _ night: ShowNight) {
        guard let item = night.sets.first(where: { $0.id == issue.setID }) else {
            panel = .arrange(nil)
            return
        }
        if item.role == .guest && night.cast.artist == .resident { panel = .cast }
        else if item.locked { error = ShowError.locked.localizedDescription }
        else { panel = .editor(item, existing: true) }
    }

    private func proposal(_ night: ShowNight, blocked: Bool) -> some View {
        let next = night.recommendation()
        return VStack(alignment: .leading, spacing: RoomSpace.s8) {
            Text("Desk setup").font(.headline)
            Text("\(next.music.title) · \(next.lighting.title)").foregroundStyle(RoomInk.teal)
            Text("The longest styles and selected performers go to the desk. Set times and individual cues stay in the show.")
                .font(.footnote).foregroundStyle(RoomInk.muted)
            if next != plan || blocked {
                Button("Review desk changes") { propose(next) }
                    .buttonStyle(.bordered).disabled(blocked)
                    .accessibilityIdentifier("program.propose")
            } else {
                Label("Matches the desk", systemImage: "checkmark.circle").foregroundStyle(RoomInk.lime)
            }
        }
    }

    private func trackList(_ night: ShowNight) -> some View {
        let matches = night.matches(query, role: role)
        return VStack(alignment: .leading, spacing: RoomSpace.s12) {
            BenchHeading("Running order", caption: "Times follow the current door hour. Locks protect a set from automatic edits.")
            Picker("Performer", selection: $role) {
                Text("Both").tag(ShowRole?.none)
                ForEach(ShowRole.allCases) { Text($0.rawValue).tag(Optional($0)) }
            }.pickerStyle(.segmented)
            TextField("Find a time, style or cue", text: $query).textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                Button("Clear filters") { query = ""; role = nil }.frame(minHeight: 44)
            }
            ForEach(matches) { set in
                setRow(set, night)
            }
        }
    }

    private func setRow(_ item: ShowSet, _ night: ShowNight) -> some View {
        HStack {
            Button { panel = .editor(item, existing: true) } label: {
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    Text(night.interval(item.span)).font(.caption.monospacedDigit()).foregroundStyle(RoomInk.teal)
                    Text(night.cast.performer(item.role)).font(.headline)
                    Text("\(item.music.title) · \(item.bpm) BPM · \(item.cues.count) cues").font(.subheadline)
                    if !item.note.isEmpty { Text(item.note).font(.footnote).foregroundStyle(RoomInk.muted) }
                    if item.locked { Label("Locked", systemImage: "lock").font(.caption) }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain).accessibilityIdentifier("program.set.\(item.start)")
            Menu {
                Button(item.locked ? "Unlock set" : "Lock set") { edit { try $0.toggleLock(item.id) } }
                if !item.locked {
                    transforms(item, night)
                    Button("Remove set", role: .destructive) { removing = item }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("Options at \(night.plan.clock(at: item.start))")
        }
        .padding(RoomSpace.s14)
        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
    }

    @ViewBuilder private func transforms(_ item: ShowSet, _ night: ShowNight) -> some View {
        if item.length > 1 {
            Menu("Split at") {
                ForEach(Array(item.span.dropFirst()), id: \.self) { time in
                    Button(night.plan.clock(at: time)) { edit { try $0.split(item.id, at: time) } }
                }
            }
        }
        if let following = night.after(item), !following.locked {
            Button("Swap with next") { edit { try $0.swap(item.id, following.id) } }
            Button("Join with next") { edit { try $0.join(item.id, following.id) } }
        }
        if night.available(for: item.length).contains(where: { $0 >= item.end }) {
            Button("Repeat in next opening") {
                do { book = try ShowArranger(book: book, plan: plan).repeatSet(item) }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

/// Bars show the energy actually cued. The tick is the forecast target.
/// Blank time and double bookings remain visible in every overview.
struct ShowGraph: View {
    let night: ShowNight
    var marker: Int?
    var body: some View {
        VStack(spacing: RoomSpace.s8) {
            Canvas { context, size in
                let width = size.width / CGFloat(night.slots)
                for slot in 0..<night.slots {
                    let frame = CGRect(x: CGFloat(slot) * width, y: 0, width: width, height: size.height)
                    drawColumn(slot, in: frame, context: &context)
                }
            }
            .frame(height: 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Energy match \(night.energyScore()) percent")
            HStack {
                Text("Energy").foregroundStyle(RoomInk.teal)
                Spacer()
                Text("Target").foregroundStyle(RoomInk.orange)
                Spacer()
                Text("Conflict").foregroundStyle(RoomInk.destructive)
            }.font(.caption)
        }
    }

    private func drawColumn(_ slot: Int, in bounds: CGRect, context: inout GraphicsContext) {
        let items = night.covering(slot)
        let track = bounds.insetBy(dx: 1, dy: 0)
        context.fill(Path(track), with: .color(RoomInk.surface))
        if let set = items.first {
            let height = bounds.height * CGFloat(set.look(at: slot).intensity) / 10
            let bar = CGRect(x: track.minX, y: track.maxY - height, width: track.width, height: height)
            context.fill(Path(bar), with: .color(items.count > 1 ? RoomInk.destructive : RoomInk.teal))
        }
        let y = max(0, track.maxY - bounds.height * CGFloat(night.target(at: slot)) / 10)
        let tick = CGRect(x: track.minX, y: y, width: track.width, height: 3)
        context.fill(Path(tick), with: .color(RoomInk.orange))
        if marker == slot { context.stroke(Path(track), with: .color(RoomInk.ink), lineWidth: 2) }
    }
}
