import SwiftUI

// What the chat shows of attachments: the chips above the text field, the buttons for
// selected text, the highlight while something is dragged over the chat, and what went
// with each of the user's requests.

/// The chips above the text field, one per attachment, each with a button that takes it away.
struct AttachmentChipsRow: View {
    @ObservedObject var tray: AttachmentTray
    @Environment(\.chatScale) private var scale

    var body: some View {
        if !tray.isEmpty {
            FlowLayout(spacing: 6 * scale) {
                ForEach(tray.chips) { chip in
                    AttachmentChip(chip: chip) { tray.remove(chip.id) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(tray.chips.count == 1 ? "1 attachment" : "\(tray.chips.count) attachments")
        }
    }
}

struct AttachmentChip: View {
    let chip: AttachmentTray.Chip
    let remove: () -> Void
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    var body: some View {
        HStack(spacing: 6 * scale) {
            preview
            Text(chip.label.title)
                .chatFont(12, weight: .medium)
                .foregroundStyle(chip.isLoading ? Ink.secondary : Ink.primary)
                .lineLimit(1)
                .truncationMode(chip.attachment?.kind == .selection ? .tail : .middle)
                .frame(maxWidth: 150 * scale, alignment: .leading)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .chatFont(8.5, weight: .bold)
                    .foregroundStyle(Color.white.opacity(hovering ? 0.95 : 0.6))
                    .frame(width: 16 * scale, height: 16 * scale)
                    .background(Circle().fill(Color.white.opacity(hovering ? 0.2 : 0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Remove")
            .accessibilityLabel("Remove \(chip.label.title)")
        }
        .padding(.leading, (hasThumbnail ? 3 : 8) * scale)
        .padding(.trailing, 4 * scale)
        .padding(.vertical, 3 * scale)
        .background(RoundedRectangle(cornerRadius: 9 * scale, style: .continuous).fill(Ink.raised))
        .overlay(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
        .fixedSize()
        .help(help)
        .accessibilityElement(children: .contain)
    }

    private var hasThumbnail: Bool { chip.thumbnail != nil && !chip.isLoading }

    /// Every chip is as tall as one with a thumbnail, so a row of them lines up.
    @ViewBuilder
    private var preview: some View {
        if chip.isLoading {
            ProgressView()
                .controlSize(.mini)
                .frame(width: 14 * scale, height: 22 * scale)
                .accessibilityLabel("Adding")
        } else if let thumbnail = chip.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 22 * scale, height: 22 * scale)
                .clipShape(RoundedRectangle(cornerRadius: 5.5 * scale, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5 * scale, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
                .accessibilityHidden(true)
        } else {
            Image(systemName: chip.label.symbol)
                .chatFont(11, weight: .medium)
                .foregroundStyle(Ink.secondary)
                .frame(width: 14 * scale, height: 22 * scale)
                .accessibilityHidden(true)
        }
    }

    /// The whole of what the chip says, when it is cut short.
    private var help: String {
        guard let attachment = chip.attachment else { return "Adding \(chip.pendingTitle)…" }
        switch attachment.kind {
        case .selection:
            let app = attachment.source?.appName.map { " in \($0)" } ?? ""
            return "Text you selected\(app)"
        case .area:
            // The remark tells Claude which off-limits apps were left out of the picture.
            return attachment.remark == nil ? "An area of the screen you marked"
                : "An area of the screen you marked, without the apps you’ve put off limits"
        case .otherFile where attachment.isFolder:
            return "\(attachment.name): Claude gets only its name"
        case .otherFile:
            // Why, when it is not just the kind of file.
            let why = attachment.remark.map { ". \($0)" } ?? ""
            return "\(attachment.name): Claude gets only its name, not what is in it\(why)"
        case .picture, .textFile, .pdf:
            return attachment.isComplete ? attachment.name : "\(attachment.name): only the start goes to Claude"
        }
    }
}

/// What Claude can do with selected text, one click each.
struct QuickActionsRow: View {
    @ObservedObject var app: AppState
    @ObservedObject var tray: AttachmentTray
    @Environment(\.chatScale) private var scale

    var body: some View {
        if tray.hasSelection {
            HStack(spacing: 6 * scale) {
                ForEach(tray.quickActions) { action in
                    Button {
                        app.runQuickAction(action)
                    } label: {
                        HStack(spacing: 5 * scale) {
                            Image(systemName: action.symbol)
                                .chatFont(10.5, weight: .semibold)
                            Text(action.title)
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(app.isBusy || app.voiceState != .off)
                    .help(action.help(userLanguage: AppState.userLanguage))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Laid over the chat while files or pictures are dragged over it.
struct DropHighlight: View {
    @ObservedObject var app: AppState
    @ObservedObject var tray: AttachmentTray
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack {
            if tray.isDropTargeted {
                let refused = tray.dropIsRefused
                RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius - 3)
                    .fill(Color.black.opacity(0.6))
                    .overlay(
                        RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius - 3)
                            .strokeBorder(refused ? AnyShapeStyle(Color.white.opacity(0.35)) : AnyShapeStyle(accent.gradient),
                                          style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    )
                    .padding(3)
                    .transition(.opacity)
                // A card of its own, so it reads well whatever the chat shows behind it.
                VStack(spacing: 7 * scale) {
                    Image(systemName: refused ? "nosign" : "paperclip")
                        .chatFont(24, weight: .semibold)
                        .foregroundStyle(refused ? AnyShapeStyle(Color.white.opacity(0.7)) : AnyShapeStyle(accent.gradient))
                    Text(refused ? "Can’t attach this now" : "Drop to attach")
                        .chatFont(15, weight: .semibold)
                        .foregroundStyle(Ink.primary)
                    Text(refused ? app.dropRefusal : app.isBusy ? "Claude gets it with what you add next." : "Claude gets it with your next request.")
                        .chatFont(12)
                        .foregroundStyle(Ink.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 26 * scale)
                .padding(.vertical, 18 * scale)
                .frame(maxWidth: 330 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                        .fill(Color(white: 0.12))
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                )
                .padding(20 * scale)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(reducesMotion ? nil : .easeOut(duration: 0.15), value: tray.isDropTargeted)
    }
}

/// What went with a request of the user's, above it in the conversation.
struct SentAttachmentsRow: View {
    let labels: [AttachmentLabel]
    @Environment(\.chatScale) private var scale

    var body: some View {
        // In a line if they fit, otherwise one under the other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5 * scale) { chips }
            VStack(alignment: .trailing, spacing: 4 * scale) { chips }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Attached: " + labels.map(\.title).joined(separator: ", "))
    }

    private var chips: some View {
        ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
            HStack(spacing: 4 * scale) {
                Image(systemName: label.symbol)
                    .chatFont(9.5, weight: .medium)
                Text(label.title)
                    .chatFont(11)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 140 * scale)
            }
            .foregroundStyle(Ink.secondary)
            .padding(.horizontal, 7 * scale)
            .padding(.vertical, 3 * scale)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .fixedSize()
        }
    }
}
