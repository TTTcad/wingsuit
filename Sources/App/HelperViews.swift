import AppKit
import SwiftUI

// What the chat shows of helpers while they work, their colours, and where Claude and they are at work, for the pill and the menu bar icon.

extension AccentColor {
    /// The colour of a helper, for the lines in the chat and its cursor. Never the accent, which is Claude's own, and never the
    /// other helper's.
    func helper(seat: Int) -> AccentColor {
        let colors: [AccentColor] = [.orange, .green, .purple]
        let taken = colors.contains(self) ? self : isCustom ? colors.min { hueDistance(to: $0) < hueDistance(to: $1) } : nil
        let free = colors.filter { $0 != taken }
        return free[max(seat, 0) % free.count]
    }

    private var isCustom: Bool { if case .custom = self { return true } else { return false } }

    /// How far apart two are on the colour wheel, from 0 to a half.
    private func hueDistance(to other: AccentColor) -> CGFloat {
        func hue(_ color: RGB) -> CGFloat { NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).hueComponent }
        let distance = abs(hue(startRGB) - hue(other.startRGB))
        return min(distance, 1 - distance)
    }
}

extension HelperOnShow {
    /// The apps that are worked in, Claude's own first, each once.
    static func apps(_ claudes: String?, _ helpers: [HelperOnShow]) -> [String] {
        ([claudes].compactMap { $0 } + helpers.map(\.app)).reduce(into: []) { apps, app in
            if !apps.contains(app) { apps.append(app) }
        }
    }
}

/// The arrow of Claude's cursor.
struct CursorShape: Shape {
    func path(in rect: CGRect) -> Path {
        let arrow = ArrowPicture.shape, box = arrow.boundingBoxOfPath
        let scale = min(rect.width / box.width, rect.height / box.height)
        return Path(arrow).applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale)
            .translatedBy(x: -box.midX, y: -box.midY))
    }
}

/// One line for each helper at work, at the top of the chat's lower part: where it works and what it does right now.
struct HelperLines: View {
    let helpers: [HelperOnShow]
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Of one line, at the Standard chat size.
    private static let lineHeight: CGFloat = 24
    /// Of all of them, with the room below them.
    static func height(_ count: Int) -> CGFloat { count == 0 ? 0 : CGFloat(count) * lineHeight + FooterView.spacing }

    /// They come into view softly, and are gone at once.
    private var coming: AnyTransition {
        reducesMotion ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.15)), removal: .identity)
    }

    var body: some View {
        if !helpers.isEmpty {
            VStack(spacing: 0) {
                ForEach(helpers) { helper in
                    line(helper).transition(coming)
                }
            }
            // Level with what Claude did, in the conversation above.
            .padding(.leading, 2 * scale)
            .transition(coming)
        }
    }

    private func line(_ helper: HelperOnShow) -> some View {
        HStack(spacing: 9 * scale) {
            CursorShape()
                .fill(accent.helper(seat: helper.seat).gradient)
                .frame(width: 22 * scale, height: 12 * scale)
            Text(HelperWording.line(helper))
                .chatFont(12.5)
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: Self.lineHeight * scale)
        .contentShape(Rectangle())
        .help(HelperWording.line(helper))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HelperWording.row(app: helper.app, label: helper.step ?? helper.label))
    }
}
