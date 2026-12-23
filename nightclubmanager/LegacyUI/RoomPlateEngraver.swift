import SwiftUI
import UIKit

/// Draws the venue in a fixed coordinate system. Selection lives in another
/// layer so that tapping between bays never invalidates the plan bitmap.
@MainActor
final class RoomPlateEngraver {
    static let shared = RoomPlateEngraver()

    private let plates = NSCache<NSString, UIImage>()

    init() {
        // Several scales can coexist while resizing a window. Keep this cache
        // discardable under pressure, independent of the saved rehearsal data.
        plates.countLimit = 12
        plates.totalCostLimit = 8 * 1024 * 1024
    }

    /// The cache key includes the raster scale, not just the requested size in points.
    /// Two displays with the same width may need different backing images.
    func plate(for blueprint: RoomBlueprint, size: CGSize, scale: CGFloat) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        let annexes = blueprint.zones.map(\.rawValue).sorted().joined(separator: "-")
        let key = "\(blueprint.floor.rawValue)/\(blueprint.lighting.rawValue)/\(annexes)/\(width)x\(height)@\(scale)" as NSString
        if let cached = plates.object(forKey: key) { return cached }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.scaleBy(x: size.width / RoomBlueprint.drawingSize.width,
                            y: size.height / RoomBlueprint.drawingSize.height)
            engraveGrid(in: context)
            engraveMainRoom(blueprint, in: context)
            for zone in RoomtoneZone.allCases {
                engraveAnnex(.annex(zone), in: context, blueprint: blueprint)
            }
        }
        let cost = (image.cgImage?.bytesPerRow ?? width * 4) * height
        plates.setObject(image, forKey: key, cost: cost)
        return image
    }

    private func engraveGrid(in context: CGContext) {
        context.setFillColor(UIColor(RoomInk.night).cgColor)
        context.fill(CGRect(origin: .zero, size: RoomBlueprint.drawingSize))
        context.setFillColor(UIColor(RoomInk.muted).withAlphaComponent(0.28).cgColor)
        for column in stride(from: 4, to: 341, by: 9) {
            for row in stride(from: 1, to: 139, by: 9) {
                context.fill(CGRect(x: column, y: row, width: 1, height: 1))
            }
        }
    }

    private func engraveMainRoom(_ plan: RoomBlueprint, in context: CGContext) {
        let room = RoomBlueprint.Bay.main.drawingBounds
        let amber = UIColor(RoomInk.orange)
        context.setFillColor(amber.withAlphaComponent(0.07).cgColor)
        context.fill(room)
        context.setStrokeColor(amber.cgColor)
        context.setLineWidth(1.2)
        // Break the south wall at the two entries. Their offset keeps the
        // drawn stage and the open dance area visually distinct at small sizes.
        context.move(to: CGPoint(x: 46, y: room.maxY))
        for point in [CGPoint(x: room.minX, y: room.maxY), room.origin,
                      CGPoint(x: room.maxX, y: room.minY), CGPoint(x: room.maxX, y: room.maxY),
                      CGPoint(x: 149, y: room.maxY)] {
            context.addLine(to: point)
        }
        context.move(to: CGPoint(x: 66, y: room.maxY))
        context.addLine(to: CGPoint(x: 129, y: room.maxY))
        context.strokePath()
        let booth = CGRect(x: 68, y: 8, width: 63, height: 15)
        context.setFillColor(amber.cgColor)
        context.fill(booth)
        lettering("DJ BOOTH", center: CGPoint(x: booth.midX, y: booth.midY), size: 8, tint: UIColor(RoomInk.onAccent))
        context.setStrokeColor(UIColor(RoomInk.muted).cgColor)
        for x in [CGFloat(17), 172] {
            let cabinet = CGRect(x: x, y: 16, width: 10, height: 16)
            context.stroke(cabinet)
            context.strokeEllipse(in: CGRect(x: x + 2, y: 23, width: 6, height: 6))
        }
        engraveLighting(plan.lighting, in: context)
        engraveDanceFloor(plan.floor, in: context)
        lettering(plan.floor.title.uppercased(), center: CGPoint(x: room.midX, y: 116),
                  size: 9, tint: UIColor(RoomInk.onDark))
    }

    private func engraveLighting(_ lighting: RoomtoneLighting, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let color: UIColor
        switch lighting {
        case .amber: color = UIColor(RoomInk.orange)
        case .wash, .prism: color = UIColor(RoomInk.teal)
        case .stripes, .dusk: color = UIColor(RoomInk.lime)
        }
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(1.25)
        for x in [CGFloat(22), 177] {
            switch lighting {
            case .amber:
                context.fill(CGRect(x: x - 1, y: 47, width: 2, height: 46))
                context.setLineWidth(0.6)
                context.stroke(CGRect(x: x - 4, y: 42, width: 8, height: 56))
            case .wash:
                let colors = [color.withAlphaComponent(0.72).cgColor, color.withAlphaComponent(0).cgColor]
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
                    let center = CGPoint(x: x, y: 70)
                    context.drawRadialGradient(gradient, startCenter: center, startRadius: 2,
                                               endCenter: center, endRadius: 20, options: [.drawsBeforeStartLocation])
                }
            case .prism:
                context.move(to: CGPoint(x: x, y: 41))
                context.addLine(to: CGPoint(x: x + 9, y: 70))
                context.addLine(to: CGPoint(x: x, y: 99))
                context.addLine(to: CGPoint(x: x - 9, y: 70))
                context.closePath()
                context.strokePath()
            case .stripes:
                for y in stride(from: 46, to: 96, by: 12) {
                    context.fill(CGRect(x: x - 8, y: CGFloat(y), width: 16, height: 3))
                }
            case .dusk:
                for y in [CGFloat(48), 70, 92] {
                    context.fillEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                    context.strokeEllipse(in: CGRect(x: x - 6, y: y - 6, width: 12, height: 12))
                }
            }
        }
    }

    private func engraveDanceFloor(_ floor: RoomtoneFloor, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let pigment = UIColor(RoomInk.orange)
        context.setStrokeColor(pigment.cgColor)
        context.setFillColor(pigment.withAlphaComponent(0.18).cgColor)
        context.setLineWidth(1.4)
        switch floor {
        case .rings:
            for radius in [CGFloat(10), 21, 32] {
                let box = CGRect(x: 100 - radius, y: 67 - radius, width: 2 * radius, height: 2 * radius)
                context.strokeEllipse(in: box)
            }
            context.fillEllipse(in: CGRect(x: 90, y: 57, width: 20, height: 20))
        case .runway:
            for index in 0..<4 {
                let strip = CGRect(x: 44, y: 38 + 17 * index, width: 111, height: 9)
                context.fill(strip)
                context.stroke(strip)
            }
        case .islands:
            for origin in [CGPoint(x: 47, y: 41), CGPoint(x: 81, y: 77),
                           CGPoint(x: 105, y: 38), CGPoint(x: 129, y: 75)] {
                let island = CGRect(origin: origin, size: CGSize(width: 27, height: 19))
                context.addPath(UIBezierPath(roundedRect: island, cornerRadius: RoomRadius.r5).cgPath)
                context.drawPath(using: .fillStroke)
            }
        case .open:
            let runway = CGRect(x: 47, y: 39, width: 105, height: 56)
            context.setLineDash(phase: 0, lengths: [5, 3])
            context.stroke(runway)
            context.setFillColor(pigment.cgColor)
            for x in [runway.minX, runway.maxX - 6] {
                for y in [runway.minY, runway.maxY - 6] {
                    context.fill(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
        }
    }

    private func engraveAnnex(_ bay: RoomBlueprint.Bay, in context: CGContext, blueprint: RoomBlueprint) {
        context.saveGState()
        defer { context.restoreGState() }
        let open = blueprint.isOpen(bay)
        let ink = UIColor(open ? RoomInk.teal : RoomInk.muted)
        let box = bay.drawingBounds
        if open {
            context.setFillColor(ink.withAlphaComponent(0.10).cgColor)
            context.fill(box)
        } else {
            context.setLineDash(phase: 0, lengths: [3, 3])
        }
        context.setStrokeColor(ink.cgColor)
        context.setLineWidth(open ? 1.4 : 0.8)
        context.stroke(box)
        let configuration = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        if let symbol = UIImage(systemName: bay.symbol, withConfiguration: configuration) {
            let origin = CGPoint(x: box.midX - symbol.size.width / 2, y: box.midY - 6 - symbol.size.height / 2)
            symbol.withTintColor(ink, renderingMode: .alwaysOriginal).draw(at: origin)
        }
        lettering(bay.label.uppercased(), center: CGPoint(x: box.midX, y: box.maxY - 13), size: 8, tint: ink)
    }

    private func lettering(_ string: String, center: CGPoint, size: CGFloat, tint: UIColor) {
        let style: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: tint
        ]
        let bounds = (string as NSString).size(withAttributes: style)
        let origin = CGPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2)
        (string as NSString).draw(at: origin, withAttributes: style)
    }
}
