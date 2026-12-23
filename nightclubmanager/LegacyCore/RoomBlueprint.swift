import CoreGraphics
import Foundation

/// A plan reduced to the values that determine the bitmap. Title, date and
/// staffing edits can reuse the same drawing, including across saved takes.
nonisolated struct RoomBlueprint: Hashable {
    let floor: RoomtoneFloor
    let lighting: RoomtoneLighting
    let zones: Set<RoomtoneZone>

    var capacity: Int {
        zones.reduce(floor.places) { $0 + $1.places }
    }

    /// The schematic always shows the four annexes, including the closed ones.
    /// Their positions stay fixed as zones open so a selection keeps its meaning.
    enum Bay: Hashable {
        case main
        case annex(RoomtoneZone)

        static let inReadingOrder: [Self] = [.main] + RoomtoneZone.allCases.map(Self.annex)

        var symbol: String {
            switch self {
            case .main: "square.3.layers.3d"
            case .annex(.terrace): "sun.horizon"
            case .annex(.lounge): "sofa"
            case .annex(.secondRoom): "speaker.wave.2"
            case .annex(.sideBar): "cup.and.saucer"
            }
        }

        var label: String {
            switch self {
            case .main: "Main floor"
            case .annex(.terrace): "Terrace"
            case .annex(.lounge): "Lounge"
            case .annex(.secondRoom): "Room 02"
            case .annex(.sideBar): "Side bar"
            }
        }

        /// Shared by Core Graphics and UIKit hit testing. Coordinates are in
        /// drawing units, before applying the device's display scale.
        var drawingBounds: CGRect {
            switch self {
            case .main: CGRect(x: 6, y: 8, width: 187, height: 123)
            case .annex(.terrace): CGRect(x: 202, y: 8, width: 63, height: 58)
            case .annex(.lounge): CGRect(x: 272, y: 8, width: 63, height: 58)
            case .annex(.secondRoom): CGRect(x: 202, y: 73, width: 63, height: 58)
            case .annex(.sideBar): CGRect(x: 272, y: 73, width: 63, height: 58)
            }
        }
    }

    static let drawingSize = CGSize(width: 341, height: 139)

    func isOpen(_ bay: Bay) -> Bool {
        switch bay {
        case .main: true
        case .annex(let zone): zones.contains(zone)
        }
    }

    func inspection(of bay: Bay) -> String {
        switch bay {
        case .main:
            "\(floor.title) · \(floor.places) places · \(lighting.title)"
        case .annex(let zone):
            if isOpen(bay) {
                "\(zone.title) · Open · \(zone.places) places"
            } else {
                "\(zone.title) · Closed · Adds \(zone.places) places"
            }
        }
    }
}
