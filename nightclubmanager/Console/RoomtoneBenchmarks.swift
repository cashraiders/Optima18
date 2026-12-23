import Combine
import Foundation

/// Strategies compare the latest rehearsal against a different take. Ties
/// favor the most recent prior run because the archive is newest first.
enum RoomBenchmarkStrategy: String, CaseIterable {
    case previous = "Previous take"
    case quickest = "Shortest wait"
    case happiest = "Highest mood"
    case mostServed = "Most bar serves"

    func reference(in candidates: ArraySlice<RoomtoneRun>) -> RoomtoneRun? {
        switch self {
        case .previous: candidates.first
        case .quickest: candidates.min { $0.forecast.waitMinutes < $1.forecast.waitMinutes }
        case .happiest: candidates.min { $0.forecast.satisfaction > $1.forecast.satisfaction }
        case .mostServed: candidates.min { $0.forecast.barServes > $1.forecast.barServes }
        }
    }
}

/// A comparison keeps both source records so a report can be opened even
/// when two rehearsals have the same title or event date.
struct RoomBenchmarkPair {
    let latest: RoomtoneRun
    let reference: RoomtoneRun
    let strategy: RoomBenchmarkStrategy
}

enum RoomBenchmarkFactory {
    /// Scope the search to loaded takes. Requesting the next page expands
    /// the candidate set without forcing a full archive decode on startup.
    static func makePair(_ runs: [RoomtoneRun], using strategy: RoomBenchmarkStrategy) -> RoomBenchmarkPair? {
        guard let latest = runs.first, let reference = strategy.reference(in: runs.dropFirst()) else { return nil }
        return RoomBenchmarkPair(latest: latest, reference: reference, strategy: strategy)
    }
}

/// Recompute on insertion, removal, paging or a strategy change. Publishing
/// through the property wrapper ties the subscription to this view model.
@MainActor
final class RoomtoneBenchmarks: ObservableObject {
    @Published var strategy: RoomBenchmarkStrategy = .previous
    @Published private(set) var pair: RoomBenchmarkPair?

    init(studio: RoomtoneStudio) {
        studio.$runs.combineLatest($strategy.removeDuplicates())
            .map { runs, strategy in RoomBenchmarkFactory.makePair(runs, using: strategy) }
            .assign(to: &$pair)
    }
}
