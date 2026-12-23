import Foundation

nonisolated enum ShowRole: String, CaseIterable, Codable, Identifiable {
    case host = "Resident", guest = "Guest"
    var id: Self { self }
}

nonisolated enum ShowHandoff: String, CaseIterable, Identifiable, Codable {
    case cut = "Cut", blend = "Beat mix", fade = "Fade out"
    var id: Self { self }

    /// The console displays the tempo and energy limits used in the handoff check.
    var instructions: String {
        switch self {
        case .cut: "Switch immediately. Avoid energy jumps over four steps."
        case .blend: "Keep tempos within 6 BPM and energy within two steps."
        case .fade: "Clear the decks between sets. Any tempo change works."
        }
    }
}

nonisolated struct ShowLook: Equatable, Codable, Sendable {
    var light: RoomtoneLighting
    var intensity: Int

    func meets(_ target: Int) -> Bool {
        abs(target - intensity) <= 1
    }
}

/// A cue moves with the set. At offset zero the desk always takes the opening look.
nonisolated struct ShowCue: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var offset: Int
    var look: ShowLook
    var note = ""
}

/// Show times are whole 15-minute slots elapsed since doors opened.
/// A set owns its beginning but never its ending, including at midnight.
nonisolated struct ShowSet: Equatable, Codable, Identifiable, Sendable {
    var id = UUID()
    var start: Int
    var length: Int
    var role: ShowRole
    var music: RoomtoneMusic
    var bpm: Int
    var opening: ShowLook
    var handoff = ShowHandoff.blend
    var locked = false
    var note = ""
    var cues: [ShowCue] = []

    var end: Int { start + length }
    var span: Range<Int> { start..<end }
    var lastLook: ShowLook { cues.last?.look ?? opening }

    func look(at index: Int) -> ShowLook {
        cues.last { $0.offset <= index - start }?.look ?? opening
    }

    /// Compare stage time in each look, counting the opening interval too.
    func durations() -> [RoomtoneLighting: Int] {
        var result: [RoomtoneLighting: Int] = [:]
        for slot in span { result[look(at: slot).light, default: 0] += 1 }
        return result
    }

    func cueRoom(except id: UUID? = nil) -> [Int] {
        let used = Set(cues.filter { $0.id != id }.map(\.offset))
        return (1..<length).filter { !used.contains($0) }
    }

    mutating func place(_ cue: ShowCue) throws {
        guard cueRoom(except: cue.id).contains(cue.offset) else { throw ShowError.cue }
        cues.removeAll { $0.id == cue.id }
        cues.append(cue)
        cues.sort { $0.offset < $1.offset }
    }

    /// Scale the lighting pattern only. Instructions belong to a performer,
    /// so the destination keeps its own notes at their original offsets.
    func borrowingLights(from source: ShowSet) throws -> ShowSet {
        guard !locked else { throw ShowError.locked }
        try validate()
        let resized = try ShowArranger.rescale(source, to: span)
        var result = self
        result.opening = resized.opening
        result.cues = resized.cues.map { cue in
            ShowCue(offset: cue.offset, look: cue.look)
        }
        for cue in cues where !cue.note.isEmpty {
            if let i = result.cues.firstIndex(where: { $0.offset == cue.offset }) {
                result.cues[i].note = cue.note
            } else {
                let active = resized.look(at: start + cue.offset)
                try result.place(ShowCue(offset: cue.offset, look: active, note: cue.note))
            }
        }
        return result
    }

    /// Trim by absolute stage times. A new beginning inherits the last active
    /// lighting state and any note at the cut belongs to the new operator.
    func portion(_ slots: Range<Int>) -> ShowSet {
        var copy = self
        copy.start = slots.lowerBound
        copy.length = slots.count
        copy.opening = look(at: copy.start)
        if copy.start != start {
            copy.id = UUID()
            copy.note = cues.first { $0.offset + start == copy.start }?.note ?? ""
            copy.handoff = .blend
        }
        copy.cues = cues.compactMap { cue in
            var moved = cue
            moved.offset += start - copy.start
            return (1..<slots.count).contains(moved.offset) ? moved : nil
        }
        return copy
    }

    func recommendedEntry(after previous: ShowSet) -> ShowHandoff {
        let jump = abs(opening.intensity - previous.lastLook.intensity)
        if abs(bpm - previous.bpm) <= 6 && jump <= 2 { return .blend }
        return jump <= 4 ? .cut : .fade
    }

    func transitionWarning(after previous: ShowSet) -> String? {
        guard previous.end == start else { return nil }
        let tempo = abs(bpm - previous.bpm)
        let jump = abs(opening.intensity - previous.lastLook.intensity)
        switch handoff {
        case .blend where tempo > 6: return "A \(tempo) BPM jump is too wide for a beat mix."
        case .blend where jump > 2, .cut where jump > 4:
            return "The energy changes by \(jump) steps at this handoff."
        default: return nil
        }
    }

    func validate() throws {
        guard (0..<40).contains(start), (1...40).contains(length), end <= 40,
              (60...180).contains(bpm), (1...10).contains(opening.intensity), note.count <= 120 else {
            throw ShowError.set
        }
        var previous = 0
        for cue in cues {
            guard cue.offset > previous, cue.offset < length, (1...10).contains(cue.look.intensity),
                  cue.note.count <= 120 else { throw ShowError.cue }
            previous = cue.offset
        }
    }
}

nonisolated enum ShowError: LocalizedError {
    case set, cue, limit, changed, locked, boundary, noSpace, overlap, incompatible

    var errorDescription: String? {
        switch self {
        case .set: "Use a 15-minute grid, valid tempo and an energy level from 1 to 10."
        case .cue: "A cue must have a unique time inside its set and a valid lighting level."
        case .limit: "Use at most 40 sets. Each set and cue needs its own identity."
        case .changed: "The running order has changed. Close this editor and open the latest version."
        case .locked: "Unlock this set before changing its time or contents."
        case .boundary: "Choose a cut inside the set, leaving time on each side."
        case .noSpace: "There is no open interval long enough for this change."
        case .overlap: "Clear the overlapping sets before using this tool."
        case .incompatible: "Join adjacent sets with the same performer, genre and tempo."
        }
    }
}

/// Saved drafts can still have stage conflicts. Structural validation rejects
/// impossible records, while preflight checks the actual desk's shorter night.
nonisolated struct ProgramBook: Equatable, Codable, Sendable {
    var dj: RoomtoneDJ?
    var artist: RoomtoneArtist?
    var sets: [ShowSet] = []

    func validate() throws {
        guard sets.count <= 40 else { throw ShowError.limit }
        var ids = Set<UUID>()
        for set in sets {
            try set.validate()
            guard ids.insert(set.id).inserted else { throw ShowError.limit }
            for cue in set.cues where !ids.insert(cue.id).inserted { throw ShowError.limit }
        }
    }

    func ordered() -> [ShowSet] {
        sets.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    func editableIndex(_ id: UUID) throws -> Int {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { throw ShowError.changed }
        guard !sets[index].locked else { throw ShowError.locked }
        return index
    }

    mutating func toggleLock(_ id: UUID) throws {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { throw ShowError.changed }
        sets[index].locked.toggle()
    }

    mutating func save(_ set: ShowSet, replacing before: ShowSet?) throws {
        try set.validate()
        if let before {
            let index = try editableIndex(before.id)
            guard before == sets[index], set.id == before.id else { throw ShowError.changed }
            sets[index] = set
        } else {
            guard sets.count < 40, !sets.contains(where: { $0.id == set.id }) else { throw ShowError.limit }
            sets.append(set)
        }
    }

    mutating func remove(_ set: ShowSet) throws {
        let index = try editableIndex(set.id)
        guard sets[index] == set else { throw ShowError.changed }
        sets.remove(at: index)
    }

    mutating func split(_ id: UUID, at time: Int) throws {
        let i = try editableIndex(id)
        let item = sets[i]
        guard item.start < time && time < item.end else { throw ShowError.boundary }
        guard sets.count < 40 else { throw ShowError.limit }
        sets.replaceSubrange(i...i, with: [item.portion(item.start..<time), item.portion(time..<item.end)])
    }

    mutating func join(_ first: UUID, _ next: UUID) throws {
        let i = try editableIndex(first)
        let j = try editableIndex(next)
        var a = sets[i]
        let b = sets[j]
        guard a.end == b.start, a.music == b.music, a.role == b.role, a.bpm == b.bpm else {
            throw ShowError.incompatible
        }
        if a.lastLook != b.opening || !b.note.isEmpty {
            a.cues.append(ShowCue(offset: a.length, look: b.opening, note: b.note))
        }
        for var cue in b.cues {
            cue.offset += a.length
            a.cues.append(cue)
        }
        a.length += b.length
        sets[i] = a
        sets.remove(at: j)
    }

    /// Swap adjacent blocks without moving anything after the pair, even
    /// when their durations differ. Cues remain attached to the performer.
    mutating func swap(_ first: UUID, _ next: UUID) throws {
        let i = try editableIndex(first)
        let j = try editableIndex(next)
        guard sets[i].end == sets[j].start else { throw ShowError.noSpace }
        sets[j].start = sets[i].start
        sets[i].start = sets[j].end
    }

    /// All changes to the draft are checked together. The original book
    /// remains intact if a compound command fails partway through.
    func applying(_ edit: (inout ProgramBook) throws -> Void) throws -> ProgramBook {
        var copy = self
        try edit(&copy)
        try copy.validate()
        return copy
    }
}
