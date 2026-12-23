import SwiftUI
import UIKit

/// UIKit owns hit testing for the floor plan. One accessible control covers
/// each rendered room; the caller decides how to present the inspection.
@MainActor
protocol RoomPlateInspectionDelegate: AnyObject {
    func inspect(_ bay: RoomBlueprint.Bay)
}

/// Keeps the legacy layer renderer independent of the surrounding form state.
/// No gesture relationship with the parent's vertical scroll view is required.
final class RoomPlateView: UIView {
    weak var delegate: RoomPlateInspectionDelegate?

    private let imageLayer = CALayer()
    private let selectedOutline = CAShapeLayer()
    private var blueprint: RoomBlueprint?
    private var inspected: RoomBlueprint.Bay?
    private var previousSize: CGSize = .zero
    private var previousScale: CGFloat = 0
    private let bays = RoomBlueprint.Bay.inReadingOrder
    private(set) var controls: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(RoomInk.night)
        isAccessibilityElement = false
        layer.addSublayer(imageLayer)
        selectedOutline.strokeColor = UIColor(RoomInk.onDark).cgColor
        selectedOutline.fillColor = nil
        selectedOutline.lineWidth = 1.5
        layer.addSublayer(selectedOutline)

        for (index, bay) in bays.enumerated() {
            let hotspot = UIButton(type: .custom)
            hotspot.tag = index
            hotspot.accessibilityIdentifier = "floor.bay.\(index)"
            hotspot.accessibilityLabel = bay.label
            hotspot.addTarget(self, action: #selector(didSelectRoom), for: .touchUpInside)
            addSubview(hotspot)
            controls.append(hotspot)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The SwiftUI adapter can repeat an update when unrelated inputs change.
    /// Only actual artwork changes invalidate the scale-sensitive raster.
    func display(_ next: RoomBlueprint, inspecting target: RoomBlueprint.Bay?) {
        guard blueprint != next || inspected != target else { return }
        if blueprint != next { previousSize = .zero }
        blueprint = next
        inspected = target
        for (bay, button) in zip(bays, controls) {
            button.accessibilityValue = next.inspection(of: bay)
            button.isSelected = bay == target
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let blueprint, bounds.width > 0, bounds.height > 0 else { return }

        let scale = traitCollection.displayScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if previousSize != bounds.size || previousScale != scale {
            let plate = RoomPlateEngraver.shared.plate(for: blueprint, size: bounds.size, scale: scale)
            imageLayer.contents = plate?.cgImage
            imageLayer.contentsScale = scale
            imageLayer.frame = bounds
            previousSize = bounds.size
            previousScale = scale
        }
        let transform = CGAffineTransform(scaleX: bounds.width / RoomBlueprint.drawingSize.width,
                                          y: bounds.height / RoomBlueprint.drawingSize.height)
        for (bay, button) in zip(bays, controls) {
            button.frame = bay.drawingBounds.applying(transform)
        }
        selectedOutline.frame = bounds
        selectedOutline.path = inspected.map { bay in
            let focus = bay.drawingBounds.applying(transform).insetBy(dx: -2, dy: -2)
            return UIBezierPath(roundedRect: focus, cornerRadius: RoomRadius.r3).cgPath
        }
    }

    @objc private func didSelectRoom(_ sender: UIButton) {
        delegate?.inspect(bays[sender.tag])
    }
}
