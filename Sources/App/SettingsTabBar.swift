import SwiftUI

/// The row of tabs at the top of Settings: a symbol over each title, as in the toolbar of a Mac
/// app's settings. The tab on show is picked out, and its symbol has the accent color.
struct SettingsTabBar: View {
    /// Always as tall, so the window knows how much room the settings under it have.
    static let height: CGFloat = 62

    let selection: SettingsTab
    let accent: AccentColor
    let choose: (SettingsTab) -> Void
    @LocalState private var hovered: SettingsTab?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                Button { choose(tab) } label: {
                    label(tab, isSelected: tab == selection)
                }
                .buttonStyle(SettingsTabButtonStyle(isSelected: tab == selection, isHovered: hovered == tab))
                .onHover { inside in
                    if inside {
                        hovered = tab
                    } else if hovered == tab {
                        hovered = nil
                    }
                }
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(tab == selection ? .isSelected : [])
            }
        }
        .padding(.top, 3)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height, alignment: .top)
    }

    private func label(_ tab: SettingsTab, isSelected: Bool) -> some View {
        VStack(spacing: 3) {
            // Filled on show, so the light colors of the accent stand out on a light window too.
            Image(systemName: tab.symbol)
                .symbolVariant(isSelected ? .fill : .none)
                .font(.system(size: 18))
                .foregroundStyle(isSelected ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(.secondary))
                .frame(height: 24)
            Text(tab.title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 62)
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// A tab: picked out with a soft rounded shade when on show, a fainter one under the pointer,
/// and a deeper one while pressed.
private struct SettingsTabButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(shade(isPressed: configuration.isPressed)))
            )
    }

    private func shade(isPressed: Bool) -> Double {
        if isPressed { return 0.12 }
        if isSelected { return 0.075 }
        return isHovered ? 0.04 : 0
    }
}
