import SwiftUI
import UIKit

/// The host owns the selected value. A weak delegate breaks the ownership
/// path from a SwiftUI representable back to its hosting controller.
@MainActor
protocol RoomTraceSelectionDelegate: AnyObject {
    func didInspect(_ ledger: RoomTraceLedger)
}

/// The entire hour is tappable, including the empty space above short bars.
/// A zero value keeps its timeline label but has no painted column.
final class RoomTraceColumn: UIControl {
    private let bar = CAShapeLayer()
    private let tick = UILabel()
    private var ratio: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        layer.addSublayer(bar)
        tick.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        tick.textAlignment = .center
        tick.adjustsFontSizeToFitWidth = true
        tick.isAccessibilityElement = false
        addSubview(tick)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func display(_ ledger: RoomTraceLedger, at index: Int) {
        isSelected = ledger.cursor == index
        tag = index
        accessibilityIdentifier = "trace.hour.\(index)"
        accessibilityLabel = ledger.readingText(at: index)
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        tick.text = String(ledger.forecast.hours[index].clock.prefix(2))
        tick.textColor = UIColor(isSelected ? RoomInk.orange : RoomInk.onDark)
        ratio = ledger.heightRatio(at: index)
        bar.fillColor = UIColor(isSelected ? RoomInk.orange : RoomInk.teal).cgColor
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let labelHeight = tick.intrinsicContentSize.height
        tick.frame = CGRect(x: 0, y: bounds.maxY - labelHeight, width: bounds.width, height: labelHeight)
        let baseline = max(0, tick.frame.minY - RoomSpace.s6)
        let height = min(baseline, ratio * baseline)
        let width = max(0, bounds.width - RoomSpace.s6)
        let column = CGRect(x: (bounds.width - width) / 2, y: baseline - height, width: width, height: height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.frame = bounds
        bar.path = UIBezierPath(roundedRect: column, cornerRadius: RoomRadius.r3).cgPath
        CATransaction.commit()
    }
}

/// UIKit's segmented control and native hit testing stay together, independent
/// of the report navigation stack. The controller also supports standalone use.
final class RoomTraceController: UIViewController {
    weak var delegate: RoomTraceSelectionDelegate?

    let selector = UISegmentedControl(items: RoomTraceChannel.allCases.map(\.title))
    private let rail = UIStackView()
    private(set) var columns: [RoomTraceColumn] = []
    private(set) var ledger: RoomTraceLedger

    init(ledger: RoomTraceLedger) {
        self.ledger = ledger
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let stack = UIStackView(arrangedSubviews: [selector, rail])
        stack.axis = .vertical
        stack.spacing = RoomSpace.s14
        view = stack
        selector.selectedSegmentTintColor = UIColor(RoomInk.orange)
        selector.backgroundColor = UIColor(RoomInk.surface)
        selector.setTitleTextAttributes([.foregroundColor: UIColor(RoomInk.onAccent)], for: .selected)
        selector.setTitleTextAttributes([.foregroundColor: UIColor(RoomInk.onDark)], for: .normal)
        selector.addTarget(self, action: #selector(changeChannel), for: .valueChanged)
        rail.axis = .horizontal
        rail.distribution = .fillEqually
        selector.setContentHuggingPriority(.required, for: .vertical)
        selector.setContentCompressionResistancePriority(.required, for: .vertical)
        paintColumns()
    }

    func display(_ next: RoomTraceLedger) {
        guard next != ledger else { return }
        ledger = next
        if isViewLoaded { paintColumns() }
    }

    private func paintColumns() {
        selector.selectedSegmentIndex = ledger.channel.rawValue
        while columns.count > ledger.levels.count {
            columns.removeLast().removeFromSuperview()
        }
        while columns.count < ledger.levels.count {
            let column = RoomTraceColumn()
            column.addTarget(self, action: #selector(inspectColumn), for: .touchUpInside)
            rail.addArrangedSubview(column)
            columns.append(column)
        }
        for (offset, column) in columns.enumerated() {
            column.display(ledger, at: offset)
        }
    }

    @objc private func changeChannel() {
        guard let channel = RoomTraceChannel(rawValue: selector.selectedSegmentIndex) else { return }
        display(RoomTraceLedger(forecast: ledger.forecast, channel: channel))
        delegate?.didInspect(ledger)
    }

    @objc private func inspectColumn(_ sender: RoomTraceColumn) {
        var next = ledger
        next.inspect(hourAt: sender.tag)
        display(next)
        delegate?.didInspect(ledger)
    }
}
