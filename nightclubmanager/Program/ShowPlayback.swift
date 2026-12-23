import SwiftUI

struct ShowPlayback: View {
    let night: ShowNight
    @State private var practice: ShowRehearsal
    @State private var track = CallTrack.stage
    @State private var missedOnly = false
    @State private var reset = false
    @Environment(\.scenePhase) private var phase

    init(night: ShowNight) {
        self.night = night
        _practice = State(initialValue: ShowRehearsal(night))
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s16) {
                    monitor().id("monitor")
                    controls()
                    practiceStatus(reader)
                    playbackOptions()
                    calls(reader)
                }.padding(RoomInk.gutter)
            }
        }
        .background(RoomPaper())
        .navigationTitle("Run sheet")
        .task(id: tickerKey) { await runClock() }
        .onChange(of: phase) { _, value in
            if value != .active { practice.seek(practice.slot) }
        }
        .confirmationDialog("Clear checks and return to opening?", isPresented: $reset, titleVisibility: .visible) {
            Button("Restart rehearsal", role: .destructive) { practice.restart() }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: night.callSheet(track), subject: Text(night.plan.title)) {
                    Image(systemName: "square.and.arrow.up")
                }.accessibilityLabel("Share \(track.rawValue) sheet")
            }
        }
    }

    // Updating speed resets the next tick without leaving a second clock running.
    private var tickerKey: Int { practice.playing ? practice.secondsPerStep : 0 }

    private func runClock() async {
        while practice.playing && phase == .active {
            do { try await Task.sleep(for: .seconds(practice.secondsPerStep)) }
            catch { return }
            guard !Task.isCancelled, phase == .active else { return }
            practice.tick()
        }
    }

    private func monitor() -> some View {
        let slot = practice.slot
        return VStack(alignment: .leading, spacing: RoomSpace.s8) {
            HStack(alignment: .firstTextBaseline) {
                Text(night.plan.clock(at: slot)).font(.title.bold().monospacedDigit())
                    .accessibilityIdentifier("program.time")
                Spacer()
                Text(practice.countdown()).foregroundStyle(RoomInk.teal).font(.footnote)
            }
            if let state = scene(at: slot) {
                ShiftHall(state: state)
            } else {
                ShowGraph(night: night, marker: slot)
            }
            Text(night.callTitle(slot, track: .stage)).font(.headline)
            if let lights = night.lightSummary(at: slot) {
                Text(lights).foregroundStyle(RoomInk.teal).font(.subheadline)
            }
            Text(night.breakdown(at: slot)).foregroundStyle(RoomInk.muted)
            if slot < night.slots {
                Text("Projected floor \(night.occupancy[slot]) · target \(night.target(at: slot))/10")
                    .font(.footnote.monospacedDigit())
            }
        }
    }

    /// Show the exact cue lighting on the club. The estimated audience is
    /// interpolated from the desk, and is never written to a live shift.
    private func scene(at slot: Int) -> HallState? {
        let active = night.covering(slot)
        guard active.count == 1, night.occupancy.indices.contains(slot) else { return nil }
        var plan = night.plan
        plan.lighting = active[0].look(at: slot).light
        return HallState(plan: plan, inside: night.occupancy[slot], queue: 0, orders: 0, forecastOnly: true)
    }

    private func controls() -> some View {
        VStack(spacing: RoomSpace.s8) {
            Slider(value: Binding(get: { Double(practice.slot) }, set: { practice.seek(Int($0.rounded())) }),
                   in: 0...Double(night.slots), step: 1)
                .accessibilityLabel("Show time").accessibilityValue(night.plan.clock(at: practice.slot))
            HStack {
                Button { practice.jump(forward: false) } label: {
                    Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Previous call").disabled(practice.slot == 0)
                Spacer()
                Button { play() } label: {
                    Label(practice.playing ? "Pause" : practice.slot == night.slots ? "Restart" : "Play",
                          systemImage: practice.playing ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(RoomInk.onAccent)
                        .background(RoomInk.orange, in: Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("program.play")
                Spacer()
                Button { practice.jump(forward: true) } label: {
                    Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Next call").accessibilityIdentifier("program.nextCall")
                    .disabled(practice.slot == night.slots)
            }
        }
    }

    private func play() {
        if practice.slot == practice.end && !practice.checked.isEmpty {
            reset = true
        } else {
            practice.playOrPause()
        }
    }

    private func practiceStatus(_ reader: ScrollViewProxy) -> some View {
        let missed = practice.remaining()
        return VStack(alignment: .leading, spacing: RoomSpace.s8) {
            if practice.times.contains(practice.slot) {
                let marked = practice.checked.contains(practice.slot)
                Button { practice.markCurrent() } label: {
                    Label(marked ? "Call checked" : "Check this call",
                          systemImage: marked ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.bordered).frame(minHeight: 44).accessibilityIdentifier("program.check")
            }
            ProgressView(value: Double(practice.checked.count), total: Double(practice.times.count)) {
                Text("\(practice.checked.count) of \(practice.times.count) calls checked")
            }.tint(RoomInk.teal).font(.footnote)
            if !missed.isEmpty, missed.first != practice.slot {
                Button("Review \(missed.count) unchecked calls") {
                    practice.revisit()
                    missedOnly = true
                    track = .stage
                    reader.scrollTo("monitor", anchor: .top)
                }.frame(minHeight: 44)
            }
            Text("Checks are for this rehearsal. Closing the sheet clears them.")
                .foregroundStyle(RoomInk.muted).font(.footnote)
        }
    }

    private func playbackOptions() -> some View {
        DisclosureGroup("Playback options") {
            VStack {
                Toggle("Pause at new calls", isOn: $practice.stopAtCall)
                Stepper("\(practice.secondsPerStep) s per 15 min", value: $practice.secondsPerStep, in: 1...8)
                Button("Clear checks and rewind") { reset = true }
                    .frame(minHeight: 44).disabled(practice.slot == 0 && practice.checked.isEmpty)
            }.padding(.top, RoomSpace.s10)
        }
    }

    private func calls(_ reader: ScrollViewProxy) -> some View {
        let schedule = night.calls(track).filter { !missedOnly || !practice.checked.contains($0) }
        return VStack(alignment: .leading, spacing: RoomSpace.s10) {
            Picker("Share and display", selection: $track) {
                ForEach(CallTrack.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented)
            Toggle("Unchecked only", isOn: $missedOnly)
            Text("Share includes all calls on this track.").font(.footnote).foregroundStyle(RoomInk.muted)
            if schedule.isEmpty { Text("All visible calls checked.").foregroundStyle(RoomInk.teal) }
            ForEach(schedule, id: \.self) { time in
                Button {
                    practice.seek(time)
                    reader.scrollTo("monitor", anchor: .top)
                } label: { callRow(time) }.buttonStyle(.plain)
            }
        }
    }

    private func callRow(_ time: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: practice.checked.contains(time) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(RoomInk.teal)
            Text(night.plan.clock(at: time)).font(.footnote.monospacedDigit()).foregroundStyle(RoomInk.darkOrange)
            VStack(alignment: .leading) {
                Text(night.callTitle(time, track: track)).font(.headline)
                Text(night.breakdown(at: time)).font(.subheadline).foregroundStyle(RoomInk.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityValue(practice.checked.contains(time) ? "Checked" : "Unchecked")
    }
}
