#if DEBUG
import AppKit
import SwiftUI

// The pictures of the README that stand still: the large one at the top, and a small one for each thing Wingsuit can do.
// All of Wingsuit's own parts in them are the real ones.

extension Pictures {
    /// Something Claude does, worded as the chat words it. What Claude calls it itself, as it does a click or a drag, is the
    /// “label” among the arguments.
    static func step(_ tool: ToolName, _ arguments: JSONValue = [:], _ state: TranscriptItem.ActionState = .done) -> TranscriptItem.Kind {
        let action = ActionDescriber.describe(toolName: tool.rawValue, input: arguments)
        return .action(title: action.title, symbol: action.symbol, state: state)
    }

    /// What the chat says it is doing meanwhile.
    static func status(_ tool: ToolName, _ arguments: JSONValue = [:]) -> String {
        ActionLabel.status(toolName: tool.rawValue, input: arguments)
    }

    /// And the label beside Claude's cursor.
    static func words(_ tool: ToolName, _ arguments: JSONValue = [:]) -> String {
        ActionLabel.words(tool, ToolArguments(arguments))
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

    // What is said in the pictures. The README says it too, for those who can't see them, and the self-test compares the two.
    static let invitation = "Tell Sam I’d love to come, and ask what I can bring", reply = "I’d love to! What can I bring?"
    static let typing: JSONValue = ["text": .string(reply)]
    static let simpleRequest = "Turn on Dark Mode"
    static let inviting: JSONValue = ["label": "Inviting Sam Carter"], correction = "No, the other Sam"
    static let watchRequest = "Tell me when the download finishes"
    static let ticking: JSONValue = ["label": "Ticking the sunscreen"]
    static let question = "Send this reply to Sam: “\(reply)”"
    static let game = "You’re black. Your move!", moving: JSONValue = ["label": "Moving the knight"]

    // MARK: At the top of the page

    /// Claude answers a message: once in light, once in dark.
    static func drawHero(_ studio: Studio) {
        let chat = PicturedChat(studio)
        defer { chat.close() }
        chat.app.setStateForPreview(items: [
            .user(invitation), step(.screenshot), step(.click, ["label": "Opening Sam’s message"]), step(.typeText, typing, .running),
        ], phase: .working, statusLine: status(.typeText, typing))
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
            stage.window(studio.scenery(InboxWindow(colors: isDark ? .dark : .light, answer: reply), isDark: isDark), at: inbox)
            stage.chat(picture, at: chatCorner)
            stage.draw(glow(studio, size), in: CGRect(origin: .zero, size: size))
            stage.cursor(at: CGPoint(x: field.midX + 4, y: field.minY + 29), size: 1.5, label: CursorWords(text: words(.typeText, typing), size: 1.3))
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

    /// Something simple, which Wingsuit does itself: day turns into night as Dark Mode comes on, and the pill at the top of the
    /// screen says so.
    static func drawInstant(_ studio: Studio) {
        guard let said = saidInstantly(simpleRequest, .darkMode(true)) else {
            return studio.failed("instant", "“\(simpleRequest)” isn’t done instantly any more")
        }
        func scene(isDark: Bool) -> Stage {
            let stage = smallStage(isDark ? .night : .day, disc: CGPoint(x: isDark ? 0.9 : 0.1, y: 0.3))
            stage.draw(studio.scenery(ExampleMenuBar(app: "Letters", menus: ["File", "Edit"], activity: .resting, isDark: isDark).frame(width: small.width),
                                      isDark: isDark), at: .zero)
            stage.window(studio.scenery(LetterWindow(colors: isDark ? .dark : .light), isDark: isDark), at: CGPoint(x: 24, y: 98))
            return stage
        }
        let stage = scene(isDark: false)
        stage.draw(scene(isDark: true), rightOf: 0.56, 0.44)
        let model = InstantPillModel(), scale: CGFloat = 1.45, room = InstantPillController.shadowRoom * scale
        model.text = said
        model.scale = scale
        model.reducesMotion = true
        model.isOn = true
        let pill = studio.picture(InstantPillView(model: model).padding(room))
        stage.draw(pill, at: CGPoint(x: ((small.width - CGFloat(pill?.width ?? 0) / 2) / 2).rounded(),
                                     y: ExampleMenuBar.height + InstantPillPlacement.gap - room))
        finish(stage, studio, "instant")
    }

    /// What Wingsuit says once it has done something simple by itself: nil if it would leave it to Claude.
    static func saidInstantly(_ request: String, _ detail: InstantDetail) -> String? {
        guard let understood = InstantParser.parse(request, knowing: InstantContext()) else { return nil }
        return InstantWording.text(understood.commands.compactMap { InstantWording.line(for: $0, detail, understood.language) }, understood.language)
    }

    /// Claude is about to pick the wrong one of two, and the user says so.
    static func drawTalking(_ studio: Studio) {
        let stage = smallStage(.dusk), scale: CGFloat = 0.81
        let corner = CGPoint(x: 24, y: 17)
        stage.window(studio.scenery(PeopleWindow(), isDark: false), at: corner)
        let app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.setVoiceSourceForPreview(.pressOnce)
        app.setStateForPreview(draft: correction, phase: .working, statusLine: status(.click, inviting), voice: .listening, voiceLevel: 0.6)
        place(piece(studio, scale: scale, VStack(spacing: 10 * scale) {
            ComposerView(app: app, tray: app.tray)
            TalkingFootnote(app: app).modifier(Footnote())
        }.padding(.horizontal, 14 * scale).padding(.top, 14 * scale).padding(.bottom, 13 * scale)), on: stage, bottom: 16)
        stage.cursor(at: CGPoint(x: corner.x + PeopleWindow.first.x, y: corner.y + PeopleWindow.first.y), size: 1.7,
                     label: CursorWords(text: words(.click, inviting), size: 1.2))
        finish(stage, studio, "talk")
    }

    /// Tell me when: what was asked, what came of it, and what else Wingsuit waits for.
    static func drawTelling(_ studio: Studio) {
        let stage = smallStage(.night, disc: CGPoint(x: 0.13, y: 0.1))
        let (told, oven, now) = news
        let rows: [TranscriptItem.Kind] = [
            .user(watchRequest), step(.watchFor, ["name": "Download"]), .told(told.line, detail: told.detail, symbol: told.symbol),
        ]
        place(piece(studio, VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { TranscriptRow(item: TranscriptItem(kind: $0.element, toolUseID: nil)) }
            WaitingChip(wait: oven, trouble: nil, hold: nil, now: now) {}.padding(.top, 4)
        }.padding(17)), on: stage, bottom: 27)
        finish(stage, studio, "tell")
    }

    /// What Wingsuit says once the download has finished, after twelve minutes, and a timer that goes on. At the time the
    /// menu bars say.
    static var news: (told: WaitTelling, oven: Wait, now: Date) {
        var clock = WaitClock(calendar: Calendar(identifier: .gregorian), locale: Locale(identifier: "en_US"))
        clock.calendar.timeZone = .gmt
        let now = clock.calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 9, minute: 41)) ?? Date(timeIntervalSinceReferenceDate: 0)
        let since = now.addingTimeInterval(-12 * 60)
        let download = Wait(id: "w1", name: "Download", say: "The download has finished", since: since,
                            kind: .watch(Watch(condition: "The download has finished", place: .screen(1), until: since.addingTimeInterval(3600), minutes: 60)))
        let oven = Wait(id: "w2", name: "Oven", say: "Check the oven", since: now.addingTimeInterval(272 - 1200),
                        kind: .timer(Countdown(due: now.addingTimeInterval(272), seconds: 1200)))
        return (WaitWording.telling(.happened(download, late: nil, goesOn: false), now: now, clock: clock), oven, now)
    }

    /// A game that fills the screen, which Claude plays too.
    static func drawFullScreen(_ studio: Studio) {
        guard ChessPiece.canBeDrawn else { return studio.failed("fullscreen", "the font with the chess pieces isn’t there") }
        // Wingsuit's own parts are as large as on a screen of this size, and the game as large as the picture.
        let screen = CGSize(width: 1040, height: 650), whole = CGRect(origin: .zero, size: screen), times = screen.width / small.width
        let stage = Stage(screen, scale: 2 / times)
        stage.draw(studio.scenery(ChessGame(), isDark: true), in: whole)
        let chat = PicturedChat(studio, size: .small)
        defer { chat.close() }
        chat.app.setStateForPreview(items: [.user(game), step(.screenshot), step(.drag, moving, .running)],
                                    phase: .working, statusLine: status(.drag, moving))
        let picture = chat.picture(at: 0.3)
        stage.chat(picture, at: CGPoint(x: screen.width - 30 - CGFloat(picture?.width ?? 0) / 2, y: screen.height - 30 - CGFloat(picture?.height ?? 0) / 2))
        stage.draw(glow(studio, screen), in: whole)
        let knight = ChessGame.frame(ChessGame.moved.to)
        stage.cursor(at: CGPoint(x: (knight.midX + 5) * times, y: (knight.midY + 4.5) * times), press: CursorGlide.pressedScale, size: 3.6,
                     label: CursorWords(text: words(.drag, moving), size: 2.7))
        stage.roundCorners(10 * times)
        studio.keep(stage, as: "fullscreen")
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
        }.padding(.horizontal, 14).padding(.vertical, 12)), on: stage, bottom: 21)
        finish(stage, studio, "steps")
    }

    /// The question before something important.
    static func drawQuestion(_ studio: Studio) {
        let stage = smallStage(.dusk)
        let card = ApprovalCard(request: ApprovalRequest(action: question), canBeAllowed: true,
                                spokenAnswer: .pressing(shortcut)) { _ in }
        let place = place(piece(studio, scale: 0.86, card.padding(13)), on: stage)
        // The user is about to click Allow, at the bottom right.
        stage.arrow(at: CGPoint(x: place.maxX - 34, y: place.maxY - 35))
        finish(stage, studio, "asks")
    }

    /// Claude's cursor at work, with the label that says what it does, and the user's pointer where they left it.
    static func drawCursor(_ studio: Studio) {
        let stage = smallStage(.day)
        let corner = CGPoint(x: 24, y: 24)
        stage.window(studio.scenery(ListWindow(), isDark: false), at: corner)
        let box = CGPoint(x: corner.x + ListWindow.lastBox.x, y: corner.y + ListWindow.lastBox.y)
        stage.draw(ring(studio, small, at: box, after: 0.12), at: .zero)
        stage.cursor(at: CGPoint(x: box.x + 1, y: box.y + 1), size: 2, label: CursorWords(text: words(.click, ticking), size: 1.35))
        stage.arrow(at: CGPoint(x: 306, y: 96), size: 2)
        finish(stage, studio, "cursor")
    }

    /// A box dragged around part of the screen, to ask about just that.
    static func drawArea(_ studio: Studio) {
        let stage = smallStage(.day)
        let corner = CGPoint(x: 24, y: 24)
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
            SavedRequest(name: "Share my screen", text: "Show me how to share my screen", mode: AssistMode.guide.rawValue),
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
            mini.draw(Wallpaper(light: look.light, disc: CGPoint(x: 0.84, y: 0.105)).image(screen, scale: mini.scale), in: whole)
            let chat = PicturedChat(studio, size: look.chat, accent: look.accent), picking: JSONValue = ["label": "Picking a calm playlist"]
            chat.app.setStateForPreview(items: [.user("Play something calm"), step(.openApp, ["name": "Music"]), step(.click, picking, .running)],
                                        phase: .working, statusLine: status(.click, picking))
            place(chat.picture(at: 0.3), on: mini, bottom: 30)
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

/// A letter, being written.
private struct LetterWindow: View {
    static let size = CGSize(width: 352, height: 132)
    let colors: WindowColors

    var body: some View {
        ExampleWindow(title: "Letters", colors: colors) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Dear Maya,")
                Text("Thank you for the photos! The one from the lake is on my wall already.").lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 14, design: .serif))
            .foregroundStyle(colors.text)
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// Two people with the same first name.
private struct PeopleWindow: View {
    static let size = CGSize(width: 352, height: 131)
    private static let row: CGFloat = 44
    /// On the first of them, beside the name, from the window's top left.
    static let first = CGPoint(x: 160, y: ExampleWindowMetrics.barHeight + 4 + row / 2)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "Dinner on Friday", colors: colors) {
            VStack(spacing: 0) {
                person("Sam Carter", "Choir", Color(red: 0.55, green: 0.42, blue: 0.93))
                person("Sam Rivera", "Book club", Color(red: 0.95, green: 0.45, blue: 0.36))
            }
            .padding(.vertical, 4)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func person(_ name: String, _ from: String, _ tint: Color) -> some View {
        HStack(spacing: 11) {
            Circle().fill(tint).frame(width: 29, height: 29)
                .overlay(Text(name.prefix(1)).font(.system(size: 13.5, weight: .semibold, design: .rounded)).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(colors.text)
                Text(from).font(.system(size: 11.5)).foregroundStyle(colors.soft)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(height: Self.row)
    }
}

/// Photos, with a button to share them.
private struct AlbumWindow: View {
    static let size = CGSize(width: 352, height: 138)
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
            .padding(.top, 9)
            .frame(maxHeight: .infinity, alignment: .top)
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
    private static let items = [("Tent", true), ("Flashlight", false), ("Sunscreen", true)]
    /// The middle of the last box to be ticked, from the window's top left. Under it, there is room for a label.
    static let lastBox = CGPoint(x: 31, y: ExampleWindowMetrics.barHeight + 10 + row * 2.5)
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
            .padding(.vertical, 10)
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
    static let peak = CGRect(x: 176, y: 44, width: 94, height: 147)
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
