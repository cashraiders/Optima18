import Foundation

nonisolated struct HandoverTask: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var note = ""
    var role: CrewRole = .door
    var post: Int?
    var priority: HandoverPriority = .standard
    var start = 0
    var length = 1
    var after: UUID?
    var completed: Int?

    var end: Int { start + length }
    var owner: String { role.rawValue + (post.map { " #\($0)" } ?? " · unassigned") }

    func validate() throws {
        try HandoverFault.check(title, "the check name", limit: 96)
        try HandoverFault.check(note, "a check note", limit: 240, optional: true)
        guard HandoverClock.limits.contains(start), (1...8).contains(length), HandoverClock.limits.contains(end),
              post.map({ (1...(role == .door ? 10 : 12)).contains($0) }) ?? true,
              completed.map(HandoverClock.limits.contains) ?? true else {
            throw HandoverFault("Choose a valid post and a check of 15 to 120 minutes within venue hours.")
        }
    }

    func overlaps(_ other: Self) -> Bool {
        start < other.end && other.start < end
    }

    func matches(_ text: String) -> Bool {
        text.isEmpty || [title, note, owner].contains { $0.localizedCaseInsensitiveContains(text) }
    }

    func status(at quarter: Int) -> String {
        if let completed { return completed > end ? "Done late" : "Done" }
        if quarter >= end { return "Overdue" }
        if quarter >= start { return "Due now" }
        return "Upcoming"
    }

    func copy(for quarter: Int) -> Self {
        var next = self
        next.id = UUID()
        next.completed = nil
        next.post = nil
        next.start = quarter
        return next
    }

    static func scheduled(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.priority != rhs.priority { return lhs.priority.rank < rhs.priority.rank }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

nonisolated struct HandoverPost: Hashable, Identifiable, Sendable {
    let role: CrewRole
    let number: Int
    var id: String { "\(role.rawValue) #\(number)" }

    static func roster(_ plan: RoomtonePlan, role: CrewRole? = nil) -> [Self] {
        CrewRole.allCases.filter { role == nil || role == $0 }.flatMap { team in
            (1...team.staffing(in: plan)).map { Self(role: team, number: $0) }
        }
    }
}

nonisolated struct HandoverBoard: Codable, Equatable, Sendable {
    var tasks = [HandoverTask]()

    func validate() throws {
        try HandoverFault.collection(tasks, "checks", max: 160)
        for task in tasks { try task.validate() }
        let indexed = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        for item in tasks {
            if let id = item.after {
                guard let prior = indexed[id], prior.end <= item.start else {
                    throw HandoverFault("The prerequisite must finish before this check starts.")
                }
                if let time = item.completed, prior.completed.map({ $0 <= time }) != true {
                    throw HandoverFault("Complete prerequisite checks first and keep their timestamps in order.")
                }
            }
        }
    }

    func task(_ id: UUID) -> HandoverTask? {
        tasks.first { $0.id == id }
    }

    func prerequisites(for item: HandoverTask) -> [HandoverTask] {
        tasks.filter { $0.id != item.id && $0.end <= item.start }.sorted(by: HandoverTask.scheduled)
    }

    func dependents(of id: UUID) -> [HandoverTask] {
        tasks.filter { $0.after == id }.sorted(by: HandoverTask.scheduled)
    }

    func blocking(_ item: HandoverTask) -> HandoverTask? {
        guard let id = item.after, let prior = task(id), prior.completed == nil else { return nil }
        return prior
    }

    func conflicting(with item: HandoverTask) -> [HandoverTask] {
        guard let post = item.post else { return [] }
        return tasks.filter { $0.id != item.id && $0.role == item.role && $0.post == post && item.overlaps($0) }
    }

    func warning(_ item: HandoverTask, plan: RoomtonePlan) -> String? {
        if item.completed != nil { return nil }
        if item.end > HandoverClock(plan: plan).span.upperBound { return "Outside the shift" }
        guard let post = item.post else { return "Needs a post" }
        if post > item.role.staffing(in: plan) { return "Post no longer on the desk" }
        if let conflict = conflicting(with: item).first { return "Overlaps · \(conflict.title)" }
        return nil
    }

    mutating func save(_ item: HandoverTask) throws {
        var draft = self
        if let index = tasks.firstIndex(where: { $0.id == item.id }) { draft.tasks[index] = item }
        else { draft.tasks.append(item) }
        try draft.validate()
        self = draft
    }

    mutating func toggle(_ id: UUID, at time: Int) throws {
        guard var item = task(id) else { throw HandoverFault("This check was removed.") }
        if item.completed != nil && dependents(of: id).contains(where: { $0.completed != nil }) {
            throw HandoverFault("Reopen dependent checks first.")
        }
        item.completed = item.completed == nil ? time : nil
        try save(item)
    }

    mutating func remove(_ id: UUID) throws {
        guard dependents(of: id).isEmpty else { throw HandoverFault("Remove this prerequisite from later checks first.") }
        tasks.removeAll { $0.id == id }
    }

    mutating func repeatCheck(_ item: HandoverTask, step: Int, through end: Int) throws {
        guard step >= item.length, step <= 40, end <= HandoverClock.limits.upperBound, item.end + step <= end else {
            throw HandoverFault("Leave room for at least one full repeat before the end time.")
        }
        var draft = self
        for time in stride(from: item.start + step, through: end - item.length, by: step) {
            draft.tasks.append(item.copy(for: time))
        }
        try draft.validate()
        self = draft
    }

    func assigned(to post: HandoverPost) -> [HandoverTask] {
        tasks.filter { $0.role == post.role && $0.post == post.number }.sorted(by: HandoverTask.scheduled)
    }

    func candidates(_ item: HandoverTask, plan: RoomtonePlan) -> [HandoverPost] {
        let eligible = HandoverPost.roster(plan, role: item.role)
        let others = tasks.filter { $0.role == item.role && $0.id != item.id }
        let busy = Set(others.filter { item.overlaps($0) }.compactMap(\.post))
        let load = others.reduce(into: [Int:Int]()) { counts, task in
            if let post = task.post { counts[post, default: 0] += task.length }
        }
        return eligible.filter { !busy.contains($0.number) }.sorted {
            load[$0.number, default: 0] < load[$1.number, default: 0]
        }
    }

    /// Keep completed calls and existing assignments unless a rebuild was requested.
    /// Place urgent work first. Gaps are visible in the preview and remain unassigned.
    func allocating(_ plan: RoomtonePlan, rebuild: Bool) -> Self {
        var next = self
        if rebuild {
            for index in tasks.indices where tasks[index].completed == nil { next.tasks[index].post = nil }
        }
        let pending = next.tasks.indices.filter { next.tasks[$0].completed == nil && next.tasks[$0].post == nil }
        let order = pending.sorted {
            let lhs = tasks[$0], rhs = tasks[$1]
            if lhs.priority != rhs.priority { return lhs.priority.rank < rhs.priority.rank }
            if lhs.length != rhs.length { return lhs.length > rhs.length }
            return lhs.start < rhs.start
        }
        for index in order where tasks[index].end <= HandoverClock(plan: plan).span.upperBound {
            let first = next.candidates(tasks[index], plan: plan).first
            next.tasks[index].post = first?.number
        }
        return next
    }

    func changes(from other: Self) -> [HandoverTask] {
        tasks.filter { other.task($0.id)?.post != $0.post }.sorted(by: HandoverTask.scheduled)
    }

    func peak(for role: CrewRole, plan: RoomtonePlan) -> (quarter: Int, count: Int)? {
        let calls = tasks.filter { $0.role == role }
        let span = HandoverClock(plan: plan).span
        let loads = span.map { time in
            (quarter: time, count: calls.filter { $0.start <= time && time < $0.end }.count)
        }
        return loads.filter { $0.count > 0 }.max { $0.count < $1.count }
    }

    func nextOpening(for item: HandoverTask, plan: RoomtonePlan) -> HandoverTask? {
        let last = dependents(of: item.id).map(\.start).min() ?? HandoverClock(plan: plan).span.upperBound
        guard item.end < last else { return nil }
        var trial = item
        for time in (item.start + 1)...(last - item.length) {
            trial.start = time
            if let post = candidates(trial, plan: plan).first {
                trial.post = post.number
                return trial
            }
        }
        return nil
    }

    func matches(_ filter: HandoverFilter, plan: RoomtonePlan, now: Int) -> [HandoverTask] {
        tasks.filter { task in
            if let role = filter.role, task.role != role { return false }
            if let phase = filter.phase, HandoverClock(plan: plan).phase(task.start) != phase { return false }
            if !task.matches(filter.text) { return false }
            switch filter.status {
            case .all: return true
            case .open: return task.completed == nil
            case .due: return task.completed == nil && task.start <= now
            case .urgent: return task.completed == nil && task.priority == .urgent
            case .done: return task.completed != nil
            case .gap: return warning(task, plan: plan) != nil
            case .blocked: return blocking(task) != nil
            }
        }.sorted(by: HandoverTask.scheduled)
    }
}

nonisolated struct HandoverFilter: Equatable {
    enum Status: String, CaseIterable {
        case all = "All", open = "Pending", due = "Due", urgent = "Urgent", done = "Done"
        case gap = "Coverage gaps", blocked = "Blocked"
    }
    var status = Status.all
    var text = ""
    var role: CrewRole?
    var phase: HandoverPhase?
}
