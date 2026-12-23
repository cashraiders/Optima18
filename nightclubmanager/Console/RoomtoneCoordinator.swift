import Combine
import SwiftUI

enum DeskTab: Hashable {
    case desk, workbench, reports, library, settings
}

enum RoomPresentation: Identifiable {
    case report(RoomtoneRun)
    case editor(RoomDepartment)
    case lab

    var id: String {
        switch self {
        case .report(let run): run.id.uuidString
        case .editor(let section): "editor-\(section)"
        case .lab: "lab"
        }
    }
}

/// One presentation slot prevents stale report state from overlapping a plan edit.
@MainActor
final class RoomtoneCoordinator: ObservableObject {
    static let guideKey = "roomtone.didLearnDesk.v1"

    @Published var tab: DeskTab = .desk
    @Published var presentation: RoomPresentation?

    func returnToDesk() {
        presentation = nil
        tab = .desk
    }

    func showRun(_ run: RoomtoneRun) {
        presentation = .report(run)
    }

    func edit(_ section: RoomDepartment) {
        presentation = .editor(section)
    }
}
