import Foundation

nonisolated enum ShowOrder: String, CaseIterable, Identifiable {
    case headline = "Peak guest", relay = "Alternating sets", resident = "Resident only"
    var id: Self { self }

    var description: String {
        switch self {
        case .headline: "Center one guest appearance on the busiest available time."
        case .relay: "Start with the resident, then alternate acts at each handoff."
        case .resident: "Schedule only the house DJ in empty space."
        }
    }
}

nonisolated enum ShowCurve: String, CaseIterable, Identifiable {
    case crowd = "Follow the crowd", rise = "Slow build", waves = "Second wind"
    var id: Self { self }

    func level(at slot: Int, night: ShowNight) -> Int {
        let t = Double(slot) / Double(max(1, night.slots - 1))
        switch self {
        case .crowd: return night.target(at: slot)
        case .rise: return 2 + Int((8 * t).rounded())
        case .waves: return 3 + Int((6 * abs(sin(2 * .pi * t))).rounded())
        }
    }
}

nonisolated struct ShowRecipe: Equatable {
    var order: ShowOrder = .headline
    var curve: ShowCurve = .crowd
    var length = 4
    var cadence = 2
    var rebuild = false
}

nonisolated enum ShowTool: String, CaseIterable, Identifiable {
    case compact = "Pack sets from opening"
    case scale = "Fit the new closing time"
    case balance = "Match the crowd curve"
    case mix = "Fix risky handoffs"
    case genre = "Match each performer"
    case smooth = "Remove redundant cues"
    case cover = "Cover a late guest"

    var id: Self { self }
    var explanation: String {
        switch self {
        case .compact: "Move unlocked sets into the earliest available booth windows, preserving their lengths."
        case .scale: "Stretch or shrink a contiguous running order. Every set keeps at least 15 minutes. Cue collisions stop the edit."
        case .balance: "Change the opening and cue levels to follow projected turnout. Keep the chosen colors."
        case .mix: "Choose a cut or fade only where the current transition is too abrupt."
        case .genre: "Use the preferred style of each act and reset their tempos."
        case .smooth: "Drop only repeated looks without notes. Keep instructions at their original times."
        case .cover: "Have the resident cover the guest until arrival. Choose closing time to cover a cancellation."
        }
    }
}

/// Show edits operate on a copy. Nothing reaches the saved running order
/// until the operator explicitly accepts that exact preview.
nonisolated struct ShowArranger {
    let source: ProgramBook
    let night: ShowNight

    init(book: ProgramBook, plan: RoomtonePlan) {
        source = book
        night = ShowNight(plan: plan, book: book)
    }

    static func tempo(_ music: RoomtoneMusic) -> Int {
        switch music {
        case .house: 124
        case .disco: 116
        case .ukGarage: 132
        case .techno: 138
        case .ambient: 84
        case .brokenBeat: 110
        }
    }

    private func selection(_ role: ShowRole) -> RoomtoneMusic {
        if role == .host { return night.cast.dj.specialty }
        let styles = RoomtoneMusic.allCases.filter { night.cast.artist.suits($0) }
        if styles.contains(night.plan.music) { return night.plan.music }
        return styles.first { night.plan.theme.accentMusic.contains($0) } ?? styles.first ?? night.plan.music
    }

    private func look(at index: Int, curve: ShowCurve) -> ShowLook {
        let value = curve.level(at: index, night: night)
        let light: RoomtoneLighting
        switch value {
        case 1...3: light = .dusk
        case 4...6: light = night.plan.lighting
        case 7...8: light = .stripes
        default: light = .prism
        }
        return ShowLook(light: light, intensity: value)
    }

    func makeSet(in span: Range<Int>, role: ShowRole, recipe: ShowRecipe) -> ShowSet {
        let genre = selection(role)
        let opening = look(at: span.lowerBound, curve: recipe.curve)
        var item = ShowSet(start: span.lowerBound, length: span.count, role: role,
                           music: genre, bpm: Self.tempo(genre), opening: opening)
        for offset in stride(from: recipe.cadence, to: span.count, by: recipe.cadence) {
            let next = look(at: span.lowerBound + offset, curve: recipe.curve)
            guard item.lastLook != next else { continue }
            item.cues.append(ShowCue(offset: offset, look: next))
        }
        if let prior = night.before(item) { item.handoff = item.recommendedEntry(after: prior) }
        return item
    }

    func nextSet() throws -> ShowSet {
        guard source.sets.count < 40, let gap = night.windows(where: { $0 == 0 }).first else {
            throw ShowError.noSpace
        }
        let interval = gap.lowerBound..<min(gap.lowerBound + 4, gap.upperBound)
        return makeSet(in: interval, role: .host, recipe: ShowRecipe())
    }

    /// Avoid leaving very short tails. Residual time is spread among the
    /// nearest whole number of sets instead of appending a single stray cue.
    private func divide(_ gap: Range<Int>, every length: Int) -> [Range<Int>] {
        guard !gap.isEmpty else { return [] }
        let count = max(1, (gap.count + length / 2) / length)
        var start = gap.lowerBound
        var intervals = [Range<Int>]()
        for index in 1...count {
            let end = gap.lowerBound + gap.count * index / count
            intervals.append(start..<end)
            start = end
        }
        return intervals
    }

    private func guestSpan(_ gaps: [Range<Int>], duration: Int) -> Range<Int>? {
        let candidates = gaps.compactMap { gap -> Range<Int>? in
            guard let peak = night.bestSlot(in: gap) else { return nil }
            let length = min(duration, gap.count)
            let start = min(max(gap.lowerBound, peak - length / 2), gap.upperBound - length)
            return start..<(start + length)
        }
        return candidates.max { night.audience(in: $0) < night.audience(in: $1) }
    }

    private func lineup(_ gaps: [Range<Int>], recipe: ShowRecipe, hasGuest: Bool) -> [ShowSet] {
        let headline = recipe.order == .headline && !hasGuest ? guestSpan(gaps, duration: recipe.length) : nil
        var output: [ShowSet] = []
        for gap in gaps {
            if let headline, gap.overlaps(headline) {
                let left = divide(gap.lowerBound..<headline.lowerBound, every: recipe.length)
                let right = divide(headline.upperBound..<gap.upperBound, every: recipe.length)
                output += left.map { makeSet(in: $0, role: .host, recipe: recipe) }
                output.append(makeSet(in: headline, role: .guest, recipe: recipe))
                output += right.map { makeSet(in: $0, role: .host, recipe: recipe) }
            } else {
                for span in divide(gap, every: recipe.length) {
                    let relay = recipe.order == .relay && !output.count.isMultiple(of: 2)
                    output.append(makeSet(in: span, role: relay ? .guest : .host, recipe: recipe))
                }
            }
        }
        return output
    }

    func arrange(_ recipe: ShowRecipe) throws -> ProgramBook {
        guard (2...8).contains(recipe.length), (1...4).contains(recipe.cadence) else { throw ShowError.boundary }
        return try source.applying { draft in
            if recipe.rebuild { draft.sets.removeAll { !$0.locked } }
            let base = ShowNight(plan: night.plan, book: draft)
            guard !base.assignments.contains(where: { $0.count > 1 }) else { throw ShowError.overlap }
            let gaps = base.windows { $0 == 0 }
            guard !gaps.isEmpty else { throw ShowError.noSpace }
            let additions = lineup(gaps, recipe: recipe, hasGuest: draft.sets.contains { $0.role == .guest })
            if additions.contains(where: { $0.role == .guest }), night.cast.artist == .resident {
                draft.artist = RoomtoneArtist.allCases.filter { $0 != .resident && $0.suits(night.plan.music) }
                    .min { $0.fee < $1.fee }
            }
            draft.sets += additions
            let revised = ShowArranger(book: draft, plan: night.plan)
            let ids = Set(additions.map(\.id))
            for i in draft.sets.indices where ids.contains(draft.sets[i].id) {
                var set = draft.sets[i]
                if set.role == .guest { revised.matchAct(&set) }
                draft.sets[i] = set
            }
            revised.repairHandoffs(&draft, only: ids)
        }
    }

    func repeatSet(_ original: ShowSet) throws -> ProgramBook {
        guard let next = night.available(for: original.length).first(where: { $0 >= original.end }) else {
            throw ShowError.noSpace
        }
        return try source.applying { draft in
            var copy = original
            copy.id = UUID()
            copy.start = next
            copy.locked = false
            for i in copy.cues.indices { copy.cues[i].id = UUID() }
            if let preceding = night.before(copy) { copy.handoff = copy.recommendedEntry(after: preceding) }
            try draft.save(copy, replacing: nil)
        }
    }

    func correct(_ tool: ShowTool, arrival: Int? = nil) throws -> ProgramBook {
        try source.applying { draft in
            switch tool {
            case .compact: try compact(&draft)
            case .scale: try stretch(&draft)
            case .mix: repairHandoffs(&draft)
            case .genre:
                for i in draft.sets.indices where !draft.sets[i].locked { matchAct(&draft.sets[i]) }
            case .balance:
                for i in draft.sets.indices where !draft.sets[i].locked { align(&draft.sets[i]) }
            case .smooth:
                for i in draft.sets.indices where !draft.sets[i].locked { simplify(&draft.sets[i]) }
            case .cover:
                try replaceGuest(in: &draft, until: arrival ?? night.slots)
            }
        }
    }

    /// Keep absolute lighting times and operator notes, even when arrival
    /// falls inside a guest block. A protected set blocks the whole edit.
    private func replaceGuest(in draft: inout ProgramBook, until arrival: Int) throws {
        guard (0...night.slots).contains(arrival) else { throw ShowError.boundary }
        guard night.windows(where: { $0 > 1 }).isEmpty else { throw ShowError.overlap }
        var touched = Set<UUID>()
        var result: [ShowSet] = []
        for item in night.sets {
            guard item.role == .guest, item.start < arrival else {
                result.append(item)
                continue
            }
            guard !item.locked else { throw ShowError.locked }
            var cover = item.portion(item.start..<min(item.end, arrival))
            cover.role = .host
            matchAct(&cover)
            result.append(cover)
            touched.insert(cover.id)
            if arrival < item.end {
                let guest = item.portion(arrival..<item.end)
                result.append(guest)
                touched.insert(guest.id)
            } else if let next = night.after(item) {
                touched.insert(next.id)
            }
        }
        guard !touched.isEmpty else { return }
        draft.sets = result
        if !result.contains(where: { $0.role == .guest }) { draft.artist = .resident }
        repairHandoffs(&draft, only: touched)
    }

    private func compact(_ draft: inout ProgramBook) throws {
        draft.sets = night.sets.filter(\.locked)
        var cursor = 0
        for var item in night.sets where !item.locked {
            let starts = ShowNight(plan: night.plan, book: draft).available(for: item.length)
            guard let start = starts.first(where: { $0 >= cursor }) else { throw ShowError.noSpace }
            item.start = start
            cursor = item.end
            draft.sets.append(item)
        }
    }

    private func stretch(_ draft: inout ProgramBook) throws {
        guard !night.sets.contains(where: \.locked) else { throw ShowError.locked }
        guard let total = night.sets.last?.end, night.sets.count <= night.slots else { throw ShowError.noSpace }
        var originalTime = 0, targetTime = 0
        draft.sets = try night.sets.enumerated().map { index, item in
            guard item.start == originalTime else { throw item.start < originalTime ? ShowError.overlap : .noSpace }
            let left = night.sets.count - index - 1
            let boundary = Int((Double(item.end * night.slots) / Double(total)).rounded())
            let end = min(night.slots - left, max(targetTime + 1, boundary))
            defer { targetTime = end; originalTime = item.end }
            return try Self.rescale(item, to: targetTime..<end)
        }
    }

    static func rescale(_ item: ShowSet, to span: Range<Int>) throws -> ShowSet {
        var changed = item
        changed.start = span.lowerBound
        changed.length = span.count
        changed.cues = try item.cues.map { cue in
            var copy = cue
            copy.offset = Int((Double(cue.offset * span.count) / Double(item.length)).rounded())
            guard (1..<span.count).contains(copy.offset) else { throw ShowError.cue }
            return copy
        }
        try changed.validate()
        return changed
    }

    private func repairHandoffs(_ draft: inout ProgramBook, only ids: Set<UUID>? = nil) {
        let sorted = draft.ordered()
        for (prior, item) in zip(sorted, sorted.dropFirst()) where !item.locked {
            guard ids?.contains(item.id) ?? true, item.transitionWarning(after: prior) != nil,
                  let i = draft.sets.firstIndex(where: { $0.id == item.id }) else { continue }
            draft.sets[i].handoff = item.recommendedEntry(after: prior)
        }
    }

    private func align(_ set: inout ShowSet) {
        guard set.start < night.slots else { return }
        set.opening.intensity = night.target(at: set.start)
        for i in set.cues.indices {
            let time = set.start + set.cues[i].offset
            if time < night.slots { set.cues[i].look.intensity = night.target(at: time) }
        }
    }

    private func matchAct(_ set: inout ShowSet) {
        let style = selection(set.role)
        set.music = style
        set.bpm = Self.tempo(style)
    }

    private func simplify(_ set: inout ShowSet) {
        var previous = set.opening
        set.cues.removeAll { cue in
            defer { previous = cue.look }
            return cue.look == previous && cue.note.isEmpty
        }
    }
}
