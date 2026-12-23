import SwiftUI

struct BenchHeading: View {
    let title: String
    let caption: String?

    init(_ title: String, caption: String? = nil) {
        self.title = title
        self.caption = caption
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s5) {
            Text(title)
                .font(.system(.title3, design: .default, weight: .bold))
                .foregroundStyle(RoomInk.ink)
                .accessibilityAddTraits(.isHeader)
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(RoomInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BenchChoiceRow: View {
    let title: String
    let detail: String
    let selected: Bool
    var multiple = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: RoomSpace.s12) {
                VStack(alignment: .leading, spacing: RoomSpace.s4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(RoomInk.ink)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(RoomInk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: RoomSpace.s4)
                Image(systemName: selected ? (multiple ? "checkmark.square.fill" : "checkmark.circle.fill") : (multiple ? "square" : "circle"))
                    .font(.title3)
                    .foregroundStyle(selected ? RoomInk.darkOrange : RoomInk.muted)
                    .accessibilityHidden(true)
            }
            .padding(RoomSpace.s14)
            .background(selected ? RoomInk.orange.opacity(0.08) : RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
            .overlay {
                RoundedRectangle(cornerRadius: RoomRadius.r13)
                    .strokeBorder(selected ? RoomInk.darkOrange : RoomInk.line, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(selected ? "Selected" : "Available")
        .accessibilityIdentifier("choice." + title)
    }
}

struct BenchQuantity: View {
    let label: String
    let range: ClosedRange<Int>
    let step: Int
    @Binding var value: Int

    init(_ label: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) {
        self.label = label
        self.range = range
        self.step = step
        _value = value
    }

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            VStack(alignment: .leading, spacing: RoomSpace.s3) {
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(RoomInk.muted)
                Text(value.formatted())
                    .font(.system(.title3, design: .monospaced, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(RoomInk.ink)
            }
        }
        .padding(.horizontal, RoomSpace.s15)
        .padding(.vertical, RoomSpace.s8)
        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        .overlay {
            RoundedRectangle(cornerRadius: RoomRadius.r13)
                .strokeBorder(RoomInk.line, lineWidth: 1)
        }
        .accessibilityValue(value.formatted())
    }
}

struct BenchValueCard: View {
    let label: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s8) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(RoomInk.darkOrange)
                .accessibilityHidden(true)
            Text(value)
                .font(.system(.title3, design: .monospaced, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(RoomInk.ink)
            Text(label)
                .font(.footnote.weight(.medium))
                .foregroundStyle(RoomInk.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(RoomSpace.s12)
        .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        .overlay {
            RoundedRectangle(cornerRadius: RoomRadius.r13)
                .strokeBorder(RoomInk.line, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct BenchModuleRow: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: RoomSpace.s13) {
            ZStack {
                RoundedRectangle(cornerRadius: RoomRadius.r11)
                    .fill(RoomInk.orange.opacity(0.10))
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(RoomInk.darkOrange)
            }
            .frame(width: 42, height: 42)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: RoomSpace.s3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(RoomInk.ink)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(RoomInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: RoomSpace.s2)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(RoomInk.muted)
                .accessibilityHidden(true)
        }
        .padding(.vertical, RoomSpace.s13)
        .contentShape(Rectangle())
    }
}
