import Foundation

nonisolated enum CallTrack: String, Identifiable, CaseIterable {
    case stage = "All calls", handovers = "Sets", lights = "Lighting"
    var id: Self { self }
}

nonisolated struct ShowChange: Identifiable {
    let time: Int
    let bpmChange: Int
    let energyChange: Int
    let performerChanges: Bool
    let style: ShowHandoff
    let warning: String?
    var id: Int { time }
}

/// Operations summaries use scheduled minutes for planning costs and the
/// projected crowd to rank the impact of missed lighting and handoffs.
extension ShowNight {
    nonisolated func transitions() -> [ShowChange] {
        var result: [ShowChange] = []
        for slot in 1..<slots {
            let from = covering(slot - 1), to = covering(slot)
            guard from.count == 1, to.count == 1, let a = from.first, let b = to.first,
                  a.id != b.id else { continue }
            result.append(ShowChange(time: slot, bpmChange: b.bpm - a.bpm,
                                     energyChange: b.opening.intensity - a.lastLook.intensity,
                                     performerChanges: a.role != b.role, style: b.handoff,
                                     warning: b.transitionWarning(after: a)))
        }
        return result
    }

    nonisolated func busiestChange() -> ShowChange? {
        transitions().filter(\.performerChanges).max { occupancy[$0.time] < occupancy[$1.time] }
    }

    nonisolated func weakestStretch() -> Range<Int>? {
        var streaks: [Range<Int>] = []
        for time in 0..<slots {
            let acts = covering(time)
            guard acts.count != 1 || !acts[0].look(at: time).meets(target(at: time)) else { continue }
            if let last = streaks.last, last.upperBound == time {
                streaks[streaks.count - 1] = last.lowerBound..<(time + 1)
            } else {
                streaks.append(time..<(time + 1))
            }
        }
        return streaks.max { audience(in: $0) < audience(in: $1) }
    }

    nonisolated func advice(at slot: Int) -> String {
        let active = covering(slot)
        if active.count > 1 { return "Resolve the overlap before rehearsing this part." }
        guard let act = active.first else { return "Fill the gap with a set." }
        let target = target(at: slot)
        let actual = act.look(at: slot).intensity
        if actual < target - 1 { return "Lift energy from \(actual) toward \(target) for the growing floor." }
        if actual > target + 1 { return "Soften the look from \(actual) toward \(target)." }
        if !cast.fits(act.role, music: act.music) {
            return "Try another performer with a specialty in \(act.music.title)."
        }
        return "Energy and style fit this part of the night."
    }

    nonisolated func calls(_ filter: CallTrack) -> [Int] {
        eventTimes().filter { time in
            if time == slots || time == 0 { return true }
            switch filter {
            case .stage: return true
            case .handovers: return sets.contains { $0.start == time || $0.end == time }
            case .lights:
                let now = covering(time), prior = covering(time - 1)
                if now.count != 1 || prior.count != 1 { return true }
                let mark = now[0]
                return mark.look(at: time) != prior[0].look(at: time - 1)
                    || mark.cues.contains { $0.offset == time - mark.start }
            }
        }
    }

    nonisolated func callTitle(_ time: Int, track: CallTrack) -> String {
        let active = covering(time)
        if time == slots { return "Doors close" }
        if active.isEmpty { return "Open time" }
        if active.count > 1 { return "Stage conflict" }
        let item = active[0]
        if track == .lights {
            let look = item.look(at: time)
            return "\(look.light.title) · \(look.intensity)/10"
        }
        return "\(cast.performer(item.role)) · \(item.bpm) BPM"
    }

    nonisolated func lightSummary(at index: Int) -> String? {
        let playing = covering(index)
        guard playing.count == 1 else { return nil }
        let look = playing[0].look(at: index)
        return "\(look.light.title) · energy \(look.intensity)/10"
    }

    nonisolated func callSheet(_ track: CallTrack) -> String {
        var lines = [plan.title, "\(plan.clock(at: 0)) – \(plan.clock(at: slots)) · \(track.rawValue)"]
        let blockers = preflight().filter(\.critical)
        if !blockers.isEmpty { lines.append("Draft • \(blockers.count) blocking issues") }
        for time in calls(track) {
            let heading = "\(plan.clock(at: time))  \(callTitle(time, track: track))"
            var row = [heading, breakdown(at: time)]
            if track == .stage, let lights = lightSummary(at: time) { row.append(lights) }
            lines.append(row.joined(separator: " / "))
        }
        if !blockers.isEmpty {
            lines.append("Resolve before opening")
            lines += blockers.map { "\(plan.clock(at: $0.time))  \($0.reason)" }
        }
        return lines.joined(separator: "\n")
    }

    nonisolated func soundcheck(_ role: ShowRole, lead: Int) -> String? {
        guard let start = sets.first(where: { $0.role == role })?.start else { return nil }
        let minutes = (start - lead) * 15
        if minutes < 0 { return "\(abs(minutes)) min before doors" }
        return plan.clock(at: start - lead)
    }

    nonisolated func restWindows(_ role: ShowRole) -> [Range<Int>] {
        let appearances = sets.filter { $0.role == role }
        var end: Int?
        var gaps = [Range<Int>]()
        for set in appearances {
            if let end, set.start > end { gaps.append(end..<set.start) }
            end = max(set.end, end ?? 0)
        }
        return gaps
    }

    nonisolated func lightingChanges() -> [Int] {
        (1..<slots).filter { time in
            let previous = covering(time - 1)
            let current = covering(time)
            guard previous.count == 1, current.count == 1 else { return false }
            return previous[0].look(at: time - 1).light != current[0].look(at: time).light
        }
    }
}

/// A rehearsal is transient. Marks belong to this pass and never alter
/// the saved timetable. Moving backward keeps the operator's checked calls.
nonisolated struct ShowRehearsal: Equatable {
    let times: [Int]
    let end: Int
    private(set) var slot = 0
    private(set) var checked = Set<Int>()
    private(set) var playing = false
    var stopAtCall = true
    var secondsPerStep = 3

    init(_ night: ShowNight) {
        times = night.eventTimes()
        end = night.slots
    }

    mutating func playOrPause() {
        if playing { playing = false; return }
        if slot == end { restart() }
        playing = true
    }

    mutating func restart() {
        slot = 0
        playing = false
        checked.removeAll()
    }

    mutating func seek(_ newTime: Int) {
        slot = min(end, max(0, newTime))
        playing = false
    }

    mutating func jump(forward: Bool) {
        if forward { seek(times.first { $0 > slot } ?? end) }
        else { seek(times.last { $0 < slot } ?? 0) }
    }

    mutating func tick() {
        guard playing, slot < end else { return }
        slot += 1
        if slot == end || (stopAtCall && times.contains(slot) && !checked.contains(slot)) {
            playing = false
        }
    }

    mutating func markCurrent() {
        guard times.contains(slot) else { return }
        if !checked.insert(slot).inserted { checked.remove(slot) }
    }

    mutating func revisit() {
        guard let next = times.first(where: { !checked.contains($0) }) else { return }
        seek(next)
    }

    func remaining() -> [Int] {
        times.filter { !checked.contains($0) && $0 <= slot }
    }

    func countdown() -> String {
        guard let next = times.first(where: { $0 > slot }) else { return "End of show" }
        return "Next call in \((next - slot) * 15) min"
    }
}
