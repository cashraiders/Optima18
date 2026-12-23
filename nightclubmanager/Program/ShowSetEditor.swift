import SwiftUI

struct ShowSetEditor: View {
    @Binding var book: ProgramBook
    let plan: RoomtonePlan
    let initial: ShowSet?
    let opened: ShowSet
    @Environment(\.dismiss) private var dismiss
    @State private var item: ShowSet
    @State private var editor: ShowCue?
    @State private var notice: String?
    @State private var discard = false
    @State private var cancel = false

    init(book: Binding<ProgramBook>, plan: RoomtonePlan, set: ShowSet, existing: Bool) {
        _book = book
        self.plan = plan
        self.initial = existing ? set : nil
        self.opened = set
        _item = State(initialValue: set)
    }

    var body: some View {
        let night = ShowNight(plan: plan, book: book)
        Form {
            timing(night)
            booking(night)
            transition(night)
            Section("Opening") {
                ShowLookFields(look: $item.opening, note: $item.note)
                borrowMenu(night)
            }
            cues(night)
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .scrollDismissesKeyboard(.interactively)
        .disabled(item.locked)
        .navigationTitle(item.locked ? "Locked set" : initial == nil ? "New set" : "Edit set")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(item.locked ? "Close" : "Cancel") {
                    if opened == item { dismiss() } else { cancel = true }
                }
            }
            if !item.locked {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit).disabled(item == initial || item.end > night.slots)
                        .accessibilityIdentifier("program.saveSet")
                }
            }
        }
        .sheet(item: $editor) { cue in cueEditor(cue, night) }
        .alert("Set not saved", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("Close") { notice = nil }
        } message: { Text(notice ?? "") }
        .interactiveDismissDisabled(item != opened)
        .confirmationDialog("Discard set changes?", isPresented: $cancel, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
        }
        .confirmationDialog("Trim cues beyond the new ending?", isPresented: $discard, titleVisibility: .visible) {
            Button("Trim and save", role: .destructive) {
                let limit = item.length
                item.cues.removeAll { $0.offset >= limit }
                commit()
            }
        }
    }

    private func commit() {
        guard !item.cues.contains(where: { $0.offset >= item.length }) else { discard = true; return }
        do {
            let result = try book.applying { try $0.save(item, replacing: initial) }
            book = result
            if book == result { dismiss() }
            else { notice = "The running order could not be updated. Check storage and retry." }
        } catch { notice = error.localizedDescription }
    }

    private func timing(_ night: ShowNight) -> some View {
        let openings = night.available(for: item.length, ignoring: item.id)
        return Section {
            Picker("Start", selection: $item.start) {
                ForEach(0..<max(night.slots, item.start + 1), id: \.self) { time in
                    Text(night.plan.clock(at: time)).tag(time)
                }
            }
            Stepper("\(item.length * 15) min · ends \(night.plan.clock(at: item.end))", value: $item.length, in: 1...40)
            if let best = nearest(openings), best != item.start {
                Button("Move to free time at \(night.plan.clock(at: best))") { item.start = best }
            }
            overlapNotice(night)
            if item.end > night.slots {
                Text("Choose a shorter set or an earlier start.").foregroundStyle(RoomInk.destructive)
                if item.start < night.slots {
                    Button("End at closing") { item.length = night.slots - item.start }
                }
            }
        } header: { Text("Booth time") }
    }

    private func nearest(_ choices: [Int]) -> Int? {
        choices.min { abs($0 - item.start) < abs($1 - item.start) }
    }

    @ViewBuilder private func overlapNotice(_ night: ShowNight) -> some View {
        let overlaps = night.conflicts(item)
        if let first = overlaps.first {
            let clash = first.span.clamped(to: item.span)
            Text("Overlaps \(night.cast.performer(first.role)) for \(clash.count * 15) min. Resolve before review.")
                .foregroundStyle(RoomInk.destructive)
            if first.start > item.start {
                Button("Finish at \(night.plan.clock(at: first.start))") { item.length = first.start - item.start }
            }
        }
    }

    private func booking(_ night: ShowNight) -> some View {
        Section("Performer") {
            Picker("Role", selection: $item.role) {
                ForEach(ShowRole.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Music", selection: $item.music) {
                ForEach(RoomtoneMusic.allCases) { Text($0.title).tag($0) }
            }
            Stepper("Tempo \(item.bpm) BPM", value: $item.bpm, in: 60...180)
            let usual = ShowArranger.tempo(item.music)
            if usual != item.bpm {
                Button("Use style tempo of \(usual) BPM") { item.bpm = usual }
            }
            let fits = night.cast.fits(item.role, music: item.music)
            Label(night.cast.performer(item.role), systemImage: fits ? "checkmark.circle" : "info.circle")
                .foregroundStyle(fits ? RoomInk.teal : RoomInk.darkOrange)
            if !fits {
                Text("Pick a compatible performer in Cast or change the music.").font(.footnote)
            }
        }
    }

    private func transition(_ night: ShowNight) -> some View {
        Section("Handoff into this set") {
            Picker("Style", selection: $item.handoff) {
                ForEach(ShowHandoff.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(item.handoff.instructions).font(.footnote)
            if let previous = night.before(item), let warning = item.transitionWarning(after: previous) {
                Text(warning).foregroundStyle(RoomInk.darkOrange)
                let suggested = item.recommendedEntry(after: previous)
                Button("Use \(suggested.rawValue)") { item.handoff = suggested }
            }
        }
    }

    private func cues(_ night: ShowNight) -> some View {
        Section("Lighting cues") {
            ForEach(item.cues) { cue in
                Button { editor = cue } label: {
                    cueLabel(cue, night)
                }
            }.onDelete { item.cues.remove(atOffsets: $0) }
            if let offset = item.cueRoom().first {
                Button("Add cue", systemImage: "plus") {
                    let level = night.target(at: item.start + offset)
                    editor = ShowCue(offset: offset, look: ShowLook(light: item.opening.light, intensity: level))
                }.accessibilityIdentifier("program.addCue")
            } else {
                Text("Every interval has a look. Extend the set for more cue time.").font(.footnote)
            }
        }
    }

    @ViewBuilder private func borrowMenu(_ night: ShowNight) -> some View {
        let others = night.sets.filter { $0.id != item.id }
        if !others.isEmpty {
            Menu("Copy lighting from another set") {
                ForEach(others) { source in
                    Button("\(night.plan.clock(at: source.start)) · \(night.cast.performer(source.role))") {
                        borrowLights(from: source)
                    }
                }
            }
            Text("Scale its lights to this duration. Keep your own operator notes at their current times.")
                .font(.footnote).foregroundStyle(RoomInk.muted)
        }
    }

    private func borrowLights(from source: ShowSet) {
        do {
            item = try item.borrowingLights(from: source)
        } catch ShowError.cue {
            notice = "These cues cannot fit the current duration. Try a longer set or remove outlying cues."
        } catch {
            notice = error.localizedDescription
        }
    }

    private func cueLabel(_ cue: ShowCue, _ night: ShowNight) -> some View {
        VStack(alignment: .leading) {
            Text("\(night.plan.clock(at: item.start + cue.offset)) · \(cue.look.light.title) · \(cue.look.intensity)/10")
            if cue.offset >= item.length {
                Text("Outside this set").foregroundStyle(RoomInk.destructive)
            } else if !cue.note.isEmpty { Text(cue.note).foregroundStyle(RoomInk.muted) }
        }
        .multilineTextAlignment(.leading)
    }

    private func cueEditor(_ cue: ShowCue, _ night: ShowNight) -> some View {
        NavigationStack {
            ShowCueEditor(cue: cue, slots: item.cueRoom(except: cue.id), start: item.start, night: night,
                          replace: item.cues.contains { $0.id == cue.id }) { updated in
                if let updated {
                    do { try item.place(updated) }
                    catch { notice = error.localizedDescription }
                } else {
                    item.cues.removeAll { $0.id == cue.id }
                }
                editor = nil
            }
        }
    }
}

private struct ShowLookFields: View {
    @Binding var look: ShowLook
    @Binding var note: String

    var body: some View {
        Picker("Lighting", selection: $look.light) {
            ForEach(RoomtoneLighting.allCases) { style in
                Label {
                    Text(style.title)
                } icon: {
                    Circle().fill(Color(uiColor: HallStyle.gel(style))).frame(width: 14, height: 14)
                }.tag(style)
            }
        }
        Stepper("Energy \(look.intensity)/10", value: $look.intensity, in: 1...10)
        TextField("Operator note", text: $note, axis: .vertical)
            .lineLimit(1...4).onChange(of: note) { _, value in
                if value.count > 120 { note = String(value.prefix(120)) }
            }
    }
}

private struct ShowCueEditor: View {
    @State var cue: ShowCue
    let slots: [Int]
    let start: Int
    let night: ShowNight
    let replace: Bool
    let save: (ShowCue?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Time in set") {
                Picker("Trigger", selection: $cue.offset) {
                    if !slots.contains(cue.offset) { Text("Outside set").tag(cue.offset) }
                    ForEach(slots, id: \.self) { index in
                        Text(night.plan.clock(at: start + index)).tag(index)
                    }
                }
                if start + cue.offset < night.slots {
                    let target = night.target(at: start + cue.offset)
                    Button("Follow target energy \(target)/10") { cue.look.intensity = target }
                        .disabled(cue.look.intensity == target)
                }
            }
            Section("Look") { ShowLookFields(look: $cue.look, note: $cue.note) }
            if replace { Button("Remove cue", role: .destructive) { save(nil) } }
        }
        .navigationTitle("Cue").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Keep cue") { save(cue) }.disabled(!slots.contains(cue.offset))
                    .accessibilityIdentifier("program.saveCue")
            }
        }
    }
}
