import SwiftUI
import UIKit

/// Numeric colors are shared with UIKit through UIColor(Color). A scene change
/// therefore cannot turn a white chart label into a dark system foreground.
enum RoomInk {
    static let paper = pigment(0x131A24)
    static let surface = pigment(0x1D293A)
    static let ink = pigment(0xF5F8FC)
    static let muted = pigment(0xBAC8DA)
    static let line = pigment(0x36475D)
    static let orange = pigment(0xFF6B2B)
    static let darkOrange = pigment(0xFF965E)
    static let teal = pigment(0x7AE3CC)
    static let lime = pigment(0xDCF684)
    static let night = pigment(0x0B121C)
    static let mist = pigment(0x153439)
    static let blush = pigment(0x3A271F)
    static let stone = pigment(0x233145)
    static let slate = pigment(0x182230)
    static let onDark = ink
    static let onAccent = pigment(0x111823)
    static let destructive = pigment(0xFF9492)
    static let gutter = RoomSpace.s20
    static let sheetRadius = RoomRadius.r17
    static let cardShadow = night.opacity(0.35)
    static let shadowRadius: CGFloat = 12
    static let shadowDrop: CGFloat = 6

    private static func pigment(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16) / 255,
              green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Point values used by both the original view layer and SwiftUI layouts.
enum RoomSpace {
    static let s0: CGFloat = 0
    static let s1: CGFloat = 1
    static let s2: CGFloat = 2
    static let s3: CGFloat = 3
    static let s4: CGFloat = 4
    static let s5: CGFloat = 5
    static let s6: CGFloat = 6
    static let s7: CGFloat = 7
    static let s8: CGFloat = 8
    static let s9: CGFloat = 9
    static let s10: CGFloat = 10
    static let s11: CGFloat = 11
    static let s12: CGFloat = 12
    static let s13: CGFloat = 13
    static let s14: CGFloat = 14
    static let s15: CGFloat = 15
    static let s16: CGFloat = 16
    static let s17: CGFloat = 17
    static let s18: CGFloat = 18
    static let s19: CGFloat = 19
    static let s20: CGFloat = 20
    static let s21: CGFloat = 21
    static let s22: CGFloat = 22
    static let s23: CGFloat = 23
    static let s24: CGFloat = 24
    static let s26: CGFloat = 26
    static let s28: CGFloat = 28
    static let s30: CGFloat = 30
    static let signalGap: CGFloat = 2.8
}

enum RoomRadius {
    static let r2: CGFloat = 2
    static let r3: CGFloat = 3
    static let r5: CGFloat = 5
    static let r8: CGFloat = 8
    static let r9: CGFloat = 9
    static let r10: CGFloat = 10
    static let r11: CGFloat = 11
    static let r12: CGFloat = 12
    static let r13: CGFloat = 13
    static let r16: CGFloat = 16
    static let r17: CGFloat = 17
}

/// Keep the native tab bar's hit testing, accessibility and system behavior.
/// The opaque fallback also keeps text readable with Reduce Transparency on.
enum RoomTabAppearance {
    static func install() {
        let chrome = UITabBarAppearance()
        chrome.configureWithOpaqueBackground()
        chrome.backgroundColor = UIColor(RoomInk.slate)
        chrome.shadowColor = UIColor(RoomInk.line)
        for layout in [chrome.stackedLayoutAppearance, chrome.inlineLayoutAppearance, chrome.compactInlineLayoutAppearance] {
            layout.normal.iconColor = UIColor(RoomInk.muted)
            layout.normal.titleTextAttributes = [.foregroundColor: UIColor(RoomInk.muted)]
            layout.selected.iconColor = UIColor(RoomInk.orange)
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor(RoomInk.orange)]
        }
        let bar = UITabBar.appearance()
        bar.standardAppearance = chrome
        bar.scrollEdgeAppearance = chrome
    }
}

extension Font {
    static func roomDisplay(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold).width(.condensed)
    }
    static func roomCode(_ size: CGFloat = 10, weight: Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct RoomCaption: View {
    let title: String
    var color = RoomInk.muted
    var body: some View {
        Text(title.uppercased())
            .font(.roomCode()).tracking(1.05).foregroundStyle(color)
    }
}

/// A static engineering grid. Paths are reused when the content scrolls.
struct RoomPaper: View {
    private static let grid = Path { path in
        for step in 0...42 {
            let mark = CGFloat(step) * 28
            path.move(to: CGPoint(x: 0, y: mark))
            path.addLine(to: CGPoint(x: 1176, y: mark))
            path.move(to: CGPoint(x: mark, y: 0))
            path.addLine(to: CGPoint(x: mark, y: 1176))
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [RoomInk.slate, RoomInk.paper, RoomInk.paper],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                let origin = CGPoint(x: size.width, y: 0)
                let glow = Gradient(colors: [RoomInk.orange.opacity(0.13), RoomInk.orange.opacity(0)])
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                    glow, center: origin, startRadius: 0, endRadius: 290))
                let gridFade = Gradient(colors: [RoomInk.muted.opacity(0.15), RoomInk.muted.opacity(0.012)])
                context.stroke(Self.grid, with: .radialGradient(gridFade, center: origin,
                               startRadius: 0, endRadius: 600), lineWidth: 0.5)
            }
        }
        .drawingGroup(opaque: true)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct RoomSignalMark: View {
    var color = RoomInk.orange
    var body: some View {
        HStack(spacing: RoomSpace.signalGap) {
            ForEach(Array([11.0, 19.0, 26.0, 15.0, 9.0].enumerated()), id: \.offset) { _, length in
                Capsule().fill(color).frame(width: 3.2, height: length)
            }
        }.rotationEffect(.degrees(12)).accessibilityHidden(true)
    }
}

struct RoomActionLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: RoomSpace.s10) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            Text(title).font(.headline)
            Spacer()
            Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold))
        }
        .foregroundStyle(RoomInk.onAccent).padding(.horizontal, RoomSpace.s17)
        .frame(minHeight: 52)
        .background(RoomInk.orange, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        .contentShape(Rectangle())
    }
}

/// Numbers and dates in shared briefs use the same English formats as the editors.
nonisolated enum RoomClock {
    static let locale = Locale(identifier: "en_US")
    static let recorded = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
    static let timeOnly = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
    static let eventDay = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)

    static func label(_ hour: Int) -> String {
        String(format: "%02d:00", (hour % 24 + 24) % 24)
    }
}

enum HallStyle {
    static let targetFPS = 24
    static let cameraDuration = 0.36
    static let hitSize: CGFloat = 44
    static let idleYaw: Float = 0.26
    static let minZoom: CGFloat = 0.82
    static let maxZoom: CGFloat = 2.45
    static let glow = UIColor(red: 0.17, green: 0.46, blue: 0.47, alpha: 1)
    static let keyLight = UIColor(red: 1, green: 0.87, blue: 0.77, alpha: 1)
    static let fillLight = UIColor(red: 0.77, green: 0.85, blue: 1, alpha: 1)
    static func gel(_ preset: RoomtoneLighting) -> UIColor {
        switch preset {
        case .amber: UIColor(red: 1, green: 0.49, blue: 0, alpha: 1)
        case .prism: UIColor(red: 0.95, green: 0.17, blue: 0.74, alpha: 1)
        case .wash: UIColor(RoomInk.teal)
        case .stripes: UIColor(RoomInk.lime)
        case .dusk: UIColor(red: 0.53, green: 0.42, blue: 1, alpha: 1)
        }
    }
}
