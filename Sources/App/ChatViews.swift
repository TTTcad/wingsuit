import SwiftUI

// The chat's size, and the row that shows where the user is in a task Claude shows step by step.

// MARK: - Chat size

private struct ChatScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// How much bigger or smaller than Standard the chat is drawn (Settings › Chat size).
    var chatScale: CGFloat {
        get { self[ChatScaleKey.self] }
        set { self[ChatScaleKey.self] = newValue }
    }
}

extension View {
    /// The system font, at a size given for the Standard chat, scaled to the chat size chosen in Settings.
    func chatFont(_ size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> some View {
        modifier(ChatFont(size: size, weight: weight, design: design))
    }
}

private struct ChatFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight?
    let design: Font.Design?
    @Environment(\.chatScale) private var scale

    func body(content: Content) -> some View {
        content.font(.system(size: ChatSize.fontSize(size, scale: scale), weight: weight, design: design))
    }
}

// MARK: - Steps

/// While a step Claude showed waits for the user: which step it is, Back and Next Step.
struct StepBar: View {
    @ObservedObject var app: AppState
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 8 * scale) {
            if let progress = app.stepProgress {
                StepCount(progress: progress)
            }
            Spacer(minLength: 0)
            if app.offersBack {
                Button {
                    app.goBackAStep()
                } label: {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "chevron.left")
                            .chatFont(10, weight: .bold)
                        Text("Back")
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(app.isBusy)
                .help("Show the step before this one again")
                .transition(.opacity)
            }
            Button("Next Step") { app.nextStep() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(app.isBusy)
        }
        .animation(.easeInOut(duration: 0.2), value: app.offersBack)
    }
}

/// “Step 2 of 5”, and a dot for each step when there are not too many.
struct StepCount: View {
    let progress: StepProgress
    @Environment(\.chatScale) private var scale
    @Environment(\.accent) private var accent

    /// More steps than this are only counted, not drawn.
    static let mostDots = 12

    var body: some View {
        HStack(spacing: 8 * scale) {
            Text(progress.title)
                .chatFont(12, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
            if let total = progress.total, total > 1, total <= Self.mostDots {
                HStack(spacing: 3 * scale) {
                    ForEach(1...total, id: \.self) { step in
                        Capsule()
                            .fill(step == progress.number ? AnyShapeStyle(accent.gradient)
                                  : AnyShapeStyle(Color.white.opacity(step < progress.number ? 0.42 : 0.14)))
                            .frame(width: (step == progress.number ? 13 : 5) * scale, height: 5 * scale)
                    }
                }
            }
        }
        .padding(.leading, 4 * scale)
        .fixedSize()
        .animation(.easeInOut(duration: 0.25), value: progress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.title)
    }
}
