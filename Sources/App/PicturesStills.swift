#if DEBUG
import AppKit
import SwiftUI

// The pictures of the README that stand still: the large one at the top, and a small one for each thing Wingsuit can do.
// All of Wingsuit's own parts in them are the real ones.

extension Pictures {
    /// Something Claude does, worded as the chat words it.
    static func step(_ tool: ToolName, _ arguments: JSONValue = [:], _ state: TranscriptItem.ActionState = .done) -> TranscriptItem.Kind {
        let action = ActionDescriber.describe(toolName: tool.rawValue, input: arguments)
        return .action(title: action.title, symbol: action.symbol, state: state)
    }

    /// What the chat says it is doing meanwhile.
    static func status(_ tool: ToolName, _ arguments: JSONValue = [:]) -> String {
        ActionDescriber.describe(toolName: tool.rawValue, input: arguments).title + "…"
    }

    /// The glow around the edge of the screen while Claude works, at rest.
    static func glow(_ studio: Studio, _ size: CGSize, style: GlowStyle = .standard, accent: AccentColor = .standard) -> CGImage? {
        let model = OverlayModel()
        model.reducesMotion = true
        model.glowStyle = style
        model.accent = accent
        model.showsControlGlow = true
        return studio.picture(OverlayView(model: model), size: size, settling: 0.6)
    }

    /// The ring where Claude has just clicked, some moments after it did.
    static func ring(_ studio: Studio, _ size: CGSize, at spot: CGPoint, after seconds: Double, accent: AccentColor = .standard) -> CGImage? {
        let model = OverlayModel()
        model.accent = accent
        model.ripples = [ClickRipple(point: spot, startedAt: Date(timeIntervalSinceReferenceDate: 0))]
        return studio.picture(OverlayView(model: model), size: size, at: seconds, settling: 0.2)
    }

    // MARK: At the top of the page

    /// Claude answers a message: once in light, once in dark.
    static func drawHero(_ studio: Studio) {
        let answer = "I’d love to! What can I bring?"
        let chat = PicturedChat(studio)
        defer { chat.close() }
        chat.app.setStateForPreview(items: [
            .user("Tell Sam I’d love to come, and ask what I can bring"),
            step(.screenshot), step(.click), step(.typeText, ["text": .string(answer)], .running),
        ], phase: .working, statusLine: status(.typeText, ["text": .string(answer)]))
        let picture = chat.picture(at: 0.3), chatHeight = CGFloat(picture?.height ?? 0) / 2

        // The chat lies over a corner of the message, but not over the answer in it.
        let inbox = CGPoint(x: 1040 - InboxWindow.size.width - 34, y: 48)
        let field = InboxWindow.reply.offsetBy(dx: inbox.x, dy: inbox.y)
        let chatCorner = CGPoint(x: 34, y: field.minY + 62)
        let size = CGSize(width: 1040, height: chatCorner.y + chatHeight + 26)
        for isDark in [false, true] {
            // Twice as many pixels as GitHub gives it, for sharp screens.
            let stage = Stage(size, scale: 1680 / size.width)
            let wallpaper = Wallpaper(light: isDark ? .night : .day, disc: CGPoint(x: 0.14, y: 0.27))
            stage.draw(wallpaper.image(size, scale: stage.scale), in: CGRect(origin: .zero, size: size))
            stage.draw(studio.scenery(ExampleMenuBar(app: "Inbox", activity: .working, isDark: isDark).frame(width: size.width), isDark: isDark), at: .zero)
            stage.window(studio.scenery(InboxWindow(colors: isDark ? .dark : .light, answer: answer), isDark: isDark), at: inbox)
            stage.chat(picture, at: chatCorner)
            stage.draw(glow(studio, size), in: CGRect(origin: .zero, size: size))
            stage.cursor(at: CGPoint(x: field.midX + 22, y: field.midY - 4), size: 1.5)
            stage.roundCorners(14)
            studio.keep(stage, as: isDark ? "hero-dark" : "hero-light")
        }
    }

    // MARK: What it can do

    /// How big the small pictures are, in points.
    private static let small = CGSize(width: 400, height: 250)

    private static func smallStage(_ light: Wallpaper.Light, disc: CGPoint? = nil) -> Stage {
        let stage = Stage(small)
        stage.draw(Wallpaper(light: light, disc: disc).image(small, scale: 2), in: CGRect(origin: .zero, size: small))
        return stage
    }

    private static func finish(_ stage: Stage, _ studio: Studio, _ name: String) {
        stage.roundCorners(10)
        studio.keep(stage, as: name)
    }

    /// A piece of the chat on its own.
    private static func piece<Content: View>(_ studio: Studio, width: CGFloat = 360, scale: CGFloat = 0.92, _ content: Content) -> CGImage? {
        studio.picture(ChatPiece(width: width, scale: scale, content: content), at: 0.3)
    }

    /// Puts it in the middle, or so far from the bottom, and tells where that is.
    @discardableResult
    private static func place(_ image: CGImage?, on stage: Stage, bottom: CGFloat? = nil) -> CGRect {
        let size = CGSize(width: CGFloat(image?.width ?? 0) / 2, height: CGFloat(image?.height ?? 0) / 2)
        let y = bottom.map { stage.size.height - $0 - size.height } ?? ((stage.size.height - size.height) / 2).rounded()
        let corner = CGPoint(x: ((stage.size.width - size.width) / 2).rounded(), y: y)
        stage.chat(image, at: corner)
        return CGRect(origin: corner, size: size)
    }

    /// Wingsuit listens: the dot at the top of the screen, and the words as they come.
    static func drawVoice(_ studio: Studio) {
        let stage = smallStage(.dusk, disc: CGPoint(x: 0.8, y: 0.265))
        stage.draw(studio.scenery(ExampleMenuBar(app: "Letters", menus: ["File", "Edit"], activity: .listening, isDark: true).frame(width: small.width), isDark: true),
                   at: .zero)
        let dot = ListeningDotModel()
        dot.isOn = true
        dot.level = 0.6
        let window = ListeningDotController.windowSize
        stage.draw(studio.picture(ListeningDotView(model: dot), size: window),
                   at: CGPoint(x: (small.width - window.width) / 2, y: (ExampleMenuBar.height - window.height) / 2))
        let app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.setVoiceSourceForPreview(.pressOnce)
        app.setStateForPreview(draft: "Open my photos from the lake", voice: .listening, voiceLevel: 0.6)
        place(piece(studio, scale: 0.84, FooterView(app: app)), on: stage, bottom: 36)
        finish(stage, studio, "voice")
    }

    /// Show me how: a circle around what to click, and which step it is.
    static func drawSteps(_ studio: Studio) {
        let stage = smallStage(.day)
        let corner = CGPoint(x: 24, y: 24)
        stage.window(studio.scenery(AlbumWindow(), isDark: false), at: corner)
        let model = OverlayModel()
        let share = CGPoint(x: corner.x + AlbumWindow.share.x, y: corner.y + AlbumWindow.share.y)
        model.highlights = [HighlightItem(point: share, label: "Click Share", number: nil)]
        stage.draw(studio.picture(OverlayView(model: model), size: small, at: 0.12, settling: 0.6), at: .zero)
        let app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.setStateForPreview(mode: .guide, hasHighlights: true, stepIsWaiting: true)
        app.setStepProgressForPreview(StepProgress(number: 1, total: 3))
        let says = TranscriptItem(kind: .assistant("Click Share, at the top right."), toolUseID: nil)
        place(piece(studio, VStack(spacing: 10) {
            TranscriptRow(item: says)
            StepBar(app: app)
        }.padding(.horizontal, 14).padding(.vertical, 12)), on: stage, bottom: 14)
        finish(stage, studio, "steps")
    }

    /// The question before something important.
    static func drawQuestion(_ studio: Studio) {
        let stage = smallStage(.dusk)
        let card = ApprovalCard(request: ApprovalRequest(action: "Send this reply to Sam: “I’d love to! What can I bring?”"), canBeAllowed: true) { _ in }
        let place = place(piece(studio, card.padding(13)), on: stage)
        // The user is about to click Allow, at the bottom right.
        stage.arrow(at: CGPoint(x: place.maxX - 34, y: place.maxY - 35))
        finish(stage, studio, "asks")
    }

    /// Claude's cursor at work, and the user's pointer where they left it.
    static func drawCursor(_ studio: Studio) {
        let stage = smallStage(.day)
        let corner = CGPoint(x: 24, y: 22)
        stage.window(studio.scenery(ListWindow(), isDark: false), at: corner)
        let box = CGPoint(x: corner.x + ListWindow.lastBox.x, y: corner.y + ListWindow.lastBox.y)
        stage.draw(ring(studio, small, at: box, after: 0.12), at: .zero)
        stage.cursor(at: CGPoint(x: box.x + 1, y: box.y + 1), size: 2)
        stage.arrow(at: CGPoint(x: 306, y: 96), size: 2)
        finish(stage, studio, "cursor")
    }

    /// A box dragged around part of the screen, to ask about just that.
    static func drawArea(_ studio: Studio) {
        let stage = smallStage(.day)
        let corner = CGPoint(x: 24, y: 22)
        stage.window(studio.scenery(ChartWindow(), isDark: false), at: corner)
        let picker = AreaPickerView(frame: NSRect(origin: .zero, size: small))
        picker.accent = NSColor(AccentColor.standard.start)
        picker.showForPreview(ChartWindow.peak.offsetBy(dx: corner.x, dy: corner.y))
        let window = Studio.hiddenWindow(small)
        window.contentView = picker
        window.orderFrontRegardless()
        Studio.settle(0.2)
        stage.draw(Studio.picture(of: picker), at: .zero)
        window.orderOut(nil)
        finish(stage, studio, "area")
    }

    /// Claude keeps something in mind.
    static func drawMemory(_ studio: Studio) {
        let stage = smallStage(.night, disc: CGPoint(x: 0.85, y: 0.16))
        let rows: [TranscriptItem.Kind] = [
            .user("I like short answers, by the way"), .memory("Saved to memory"), .assistant("Noted. I’ll keep it short from now on."),
        ]
        place(piece(studio, VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(rows.enumerated()), id: \.offset) { TranscriptRow(item: TranscriptItem(kind: $0.element, toolUseID: nil)) }
        }.padding(17)), on: stage)
        finish(stage, studio, "memory")
    }

    /// Requests saved to run again with a click.
    static func drawSaved(_ studio: Studio) {
        let stage = smallStage(.dusk)
        let app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.savedRequests.setItemsForPreview([
            SavedRequest(name: "Tidy my Downloads", text: "Tidy my Downloads folder", mode: AssistMode.act.rawValue),
            SavedRequest(name: "Start my focus playlist", text: "Start my focus playlist", mode: AssistMode.act.rawValue),
            SavedRequest(name: "What’s on today?", text: "What’s on today?", mode: AssistMode.answer.rawValue),
            SavedRequest(name: "Show me how to share my screen", text: "Show me how to share my screen", mode: AssistMode.guide.rawValue),
        ])
        place(piece(studio, WelcomeView(app: app).padding(.bottom, 14)), on: stage)
        app.savedRequests.setItemsForPreview([])
        finish(stage, studio, "saved")
    }

    /// The same screen in other colours, with each kind of glow and each size of the chat.
    static func drawLooks(_ studio: Studio) {
        let stage = Stage(small)
        let screen = CGSize(width: 720, height: 430)
        let gap: CGFloat = 12
        let width = (small.width - gap) / 2, height = (small.height - gap) / 2
        let looks: [(accent: AccentColor, glow: GlowStyle, chat: ChatSize, light: Wallpaper.Light)] = [
            (.pink, .soft, .standard, .day), (.standard, .rainbow, .small, .night), (.orange, .pulse, .large, .dusk), (.green, .line, .standard, .day),
        ]
        for (index, look) in looks.enumerated() {
            let mini = Stage(screen, scale: 2 * width / screen.width)
            let whole = CGRect(origin: .zero, size: screen)
            mini.draw(Wallpaper(light: look.light).image(screen, scale: mini.scale), in: whole)
            let chat = PicturedChat(studio, size: look.chat, accent: look.accent)
            chat.app.setStateForPreview(items: [.user("Play something calm"), step(.openApp, ["name": "Music"]), step(.click, [:], .running)],
                                        phase: .working, statusLine: status(.click))
            place(chat.picture(at: 0.3), on: mini, bottom: 40)
            chat.close()
            mini.draw(glow(studio, screen, style: look.glow, accent: look.accent), in: whole)
            mini.roundCorners(22)
            stage.draw(mini.lacksSomething ? nil : mini.image,
                       in: CGRect(x: CGFloat(index % 2) * (width + gap), y: CGFloat(index / 2) * (height + gap), width: width, height: height))
        }
        studio.keep(stage, as: "yours")
    }
}

/// A piece of the chat on its own, on the same dark panel as the whole.
private struct ChatPiece<Content: View>: View {
    let width: CGFloat
    let scale: CGFloat
    let content: Content

    var body: some View {
        content
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background(Ink.panelTint)
            .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .environment(\.chatScale, scale)
    }
}

// MARK: - The windows in them

/// Photos, with a button to share them.
private struct AlbumWindow: View {
    static let size = CGSize(width: 352, height: 126)
    /// The middle of the button, from the window's top left.
    static let share = CGPoint(x: size.width - 24, y: ExampleWindowMetrics.barHeight / 2)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "The lake", colors: colors) {
            HStack(spacing: 8) {
                ForEach(Array([Wallpaper(light: .day), Wallpaper(light: .dusk), Wallpaper(light: .night)].enumerated()), id: \.offset) { photo in
                    if let image = photo.element.image(CGSize(width: 104, height: 72), scale: 2) {
                        Image(decorative: image, scale: 2).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .medium)).foregroundStyle(colors.soft)
                .frame(width: 48, height: ExampleWindowMetrics.barHeight - 1)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// Things to pack, most of them packed.
private struct ListWindow: View {
    static let size = CGSize(width: 352, height: 206)
    private static let row: CGFloat = 34
    private static let items = [("Tent", true), ("Sleeping bags", true), ("Flashlight", false), ("Sunscreen", true)]
    /// The middle of the last box to be ticked, from the window's top left.
    static let lastBox = CGPoint(x: 31, y: ExampleWindowMetrics.barHeight + 14 + row * 3.5)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "Camping", colors: colors) {
            VStack(spacing: 0) {
                ForEach(Self.items, id: \.0) { item in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(item.1 ? WindowColors.button : .clear)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(item.1 ? .clear : colors.faint, lineWidth: 1.5))
                            .overlay(Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).opacity(item.1 ? 1 : 0))
                            .frame(width: 18, height: 18)
                        Text(item.0).font(.system(size: 14)).foregroundStyle(item.1 ? colors.faint : colors.text)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Self.row)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// Visitors by month, with a peak to ask about.
private struct ChartWindow: View {
    static let size = CGSize(width: 352, height: 206)
    private static let heights: [CGFloat] = [34, 46, 42, 60, 74, 128, 112, 66, 52, 44]
    /// The part with the peak, from the window's top left.
    static let peak = CGRect(x: 176, y: 44, width: 94, height: 149)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "Visitors", colors: colors) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(Self.heights.enumerated()), id: \.offset) { bar in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.66, blue: 0.98), Color(red: 0.42, green: 0.45, blue: 0.95)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 21, height: bar.element)
                }
            }
            .padding(.bottom, 18)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}
#endif
