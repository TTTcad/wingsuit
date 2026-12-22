import AppKit
import SwiftUI

// The pictures of the README are drawn from the real interface, at moments of their own choosing: its moving parts can
// be held still for that, and go by the clock otherwise. What they show has to be what people meet: the same shortcut, and
// the same course of things. The pictures themselves are looked at when they are made (Scripts/pictures.sh), and the page
// they are on by the unit tests (Tests/PageTests.swift).

extension SelfTest {
    func testPage() async {
        #if DEBUG
        check("--pictures draws the pictures of the README, or only those named",
              LaunchMode.parse(["Wingsuit", "--pictures", "/tmp/pictures"]) == .pictures(directory: "/tmp/pictures", only: nil)
                  && LaunchMode.parse(["Wingsuit", "--pictures", "/tmp/pictures", "--only", "hero,demo"])
                      == .pictures(directory: "/tmp/pictures", only: ["hero", "demo"]))
        testWhatThePicturesShow()
        testWhatThePageSaysOfThem()
        testLabelsInPictures()
        testShadowsInPictures()
        #endif
        check("and without it, Wingsuit starts as always", LaunchMode.parse(["Wingsuit"]) == .normal(relaunch: false))

        func moment(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        let size = CGSize(width: 160, height: 120)

        // The dots while Claude is busy.
        func dots(at time: Date?) async -> [UInt8] { await look(of: ActivityDots().environment(\.heldTime, time), size: size) }
        let early = await dots(at: moment(0.3)), late = await dots(at: moment(0.75))
        let again = await dots(at: moment(0.3))
        check("the dots stand still at a moment", !early.isEmpty && early == again)
        check("and look different at another", early != late)

        // The ring where Claude has clicked, and the circles.
        let overlay = OverlayModel()
        func drawn(at time: Date?) async -> [UInt8] { await look(of: OverlayView(model: overlay).environment(\.heldTime, time), size: size) }
        let nothing = await drawn(at: moment(0.1))
        overlay.ripples = [ClickRipple(point: CGPoint(x: 80, y: 60), startedAt: moment(0))]
        let small = await drawn(at: moment(0.1)), wide = await drawn(at: moment(0.3))
        let smallAgain = await drawn(at: moment(0.1)), over = await drawn(at: moment(ClickRipple.duration + 0.1))
        check("the ring stands still at a moment", small != nothing && small == smallAgain)
        check("spreads by another, and is gone in the end", wide != small && wide != nothing && over == nothing)
        overlay.ripples = []
        overlay.highlights = [HighlightItem(point: CGPoint(x: 80, y: 50), label: "Here", number: nil)]
        let circle = await drawn(at: moment(0.2)), circleAgain = await drawn(at: moment(0.2)), circleLater = await drawn(at: moment(0.6))
        check("so do the circles", circle != nothing && circle == circleAgain && circle != circleLater)
        overlay.highlights = []

        // In the app itself, nothing holds them.
        check("by themselves, the moving parts go by the clock", EnvironmentValues().heldTime == nil)
        let clicked = ClickRipple(point: .zero)
        check("a click's ring begins when it is made", abs(clicked.startedAt.timeIntervalSinceNow) < 1)
        overlay.ripples = [ClickRipple(point: CGPoint(x: 80, y: 60))]
        let fresh = await drawn(at: nil)
        await snooze(ClickRipple.duration + 0.2)
        let gone = await drawn(at: nil)
        check("spreads, and is gone by itself", fresh != nothing && gone == nothing)
    }

    #if DEBUG
    /// The README and its pictures show Wingsuit as people meet it.
    private func testWhatThePicturesShow() {
        // Its shortcut is the first that macOS doesn't use, and macOS uses Control-Space where there are keyboards to switch between.
        let usual = HotKeyChoice.firstAvailable(systemShortcuts: [])
        let otherwise = HotKeyChoice.firstAvailable(systemShortcuts: [SystemShortcut(keyCode: usual.keyCode, modifiers: usual.modifiers)])
        check("the pictures have the shortcut most people get", Pictures.shortcut == usual)
        // Read from where the self-test is run: the top of the repository. Somewhere else, there is nothing to look at.
        if let page = FileManager.default.contents(atPath: "README.md").map({ String(decoding: $0, as: UTF8.self) }), page.contains("Wingsuit") {
            let key = "(?:Control|Option|Shift|Command)"
            let named = page.ranges(of: try! Regex("\\b\(key)(?:-\(key))*-Space\\b")).map { String(page[$0]) }
            check("the README names it too, and once the next one, which people get where macOS uses the first",
                  named.count > 2 && named.filter { $0 == otherwise.spokenName }.count == 1
                      && named.allSatisfy { $0 == usual.spokenName || $0 == otherwise.spokenName }, otherwise: "\(named)")
        }

        // The demo begins with something said. So the microphone comes on again after the answer, for a few seconds.
        guard let defaults = UserDefaults(suiteName: root.appendingPathComponent("page").path) else { return }
        let app = AppState(defaults: defaults)
        let chats = DemoStory.chats
        check("in the demo, Wingsuit listens on after the answer, as it does unless that is turned off",
              app.keepsListeningAfterReplies && chats.first == .listening(0) && Array(chats.suffix(2)) == [.listeningOn, .done])
        let moments = stride(from: 0, to: DemoStory.end, by: DemoStory.each).filter { DemoStory.chat(at: $0) == .listeningOn }
        check("for as long as it does when nothing more is said",
              abs(Double(moments.count) * DemoStory.each - app.pressOnceTimings.forFollowUp.firstWords) < 0.1, otherwise: "\(moments.count) pictures")
        check("with the dot and the microphone in the menu bar", DemoStory.Chat.listeningOn.isListening && !DemoStory.Chat.done.isListening)
        let listed = chats.compactMap { chat -> [TranscriptItem.Kind]? in if case .working(let steps, _) = chat { return steps } else { return nil } }
        check("and the chat goes on listing what Claude did", listed.last == DemoStory.steps && DemoStory.steps.count == 3)
        // Where a picture of the screen goes along with a request, Claude has no need to look first.
        for (request, steps) in [(DemoStory.request, DemoStory.steps), (Pictures.invitation, Pictures.answering), (Pictures.game, Pictures.playing)] {
            check("“\(request)”: Claude looks at the screen first only if no picture of it goes along",
                  (steps.first == Pictures.step(.screenshot)) == !FirstLook.isWorthIt(request, mode: .act))
        }
        check("what the page shows is on from the start: the label beside Claude's cursor, simple things done at once, and looking things up",
              app.showsWhatClaudeDoes && app.doesSimpleThingsInstantly && app.looksThingsUp)
    }

    /// Who can't see the pictures reads what they show. That is the same as in them.
    private func testWhatThePageSaysOfThem() {
        guard let page = FileManager.default.contents(atPath: "README.md").map({ String(decoding: $0, as: UTF8.self) }), page.contains("Wingsuit") else { return }
        let news = Pictures.news, taught = Pictures.taught
        let said: [(picture: String, words: [String])] = [
            ("hero-light", [Pictures.invitation, Pictures.reply, Pictures.words(.typeText, Pictures.typing)]),
            ("demo", [DemoStory.request, DemoStory.answer]),
            ("instant", [Pictures.saidInstantly(Pictures.simpleRequest, .darkMode(true)) ?? "nothing"]),
            ("beside", [BackgroundWording.working(in: Pictures.listsApp)]),
            ("folders", [Pictures.tidyRequest, Pictures.tidiedLine, "Undo"]),
            ("talk", [Pictures.words(.click, Pictures.inviting), Pictures.correction]),
            ("tell", [Pictures.watchRequest, news.told.line, news.told.detail, news.oven.name, WaitWording.status(news.oven, now: news.now)]),
            ("cursor", [Pictures.words(.click, Pictures.ticking)]),
            ("asks", [Pictures.question, Pictures.shortcut.spokenName, "say yes or no"]),
            ("teach", [TeachWording.watching, TeachWording.steps(taught.steps.count), taught.steps.last.map(TeachWording.line) ?? "nothing", TeachWording.cancel, TeachWording.done]),
            ("fullscreen", [Pictures.words(.drag, Pictures.moving), Pictures.game]),
        ]
        for (picture, words) in said {
            let pattern = try! Regex<(Substring, Substring)>("<img[^>]*src=\"docs/images/\(picture)\\.[a-z]+\"[^>]*alt=\"([^\"]*)\"")
            let text = page.firstMatch(of: pattern).map { String($0.output.1) } ?? ""
            // macOS puts a narrow space into times.
            let missing = words.filter { !text.contains($0.replacingOccurrences(of: "\u{202F}", with: " ")) }
            check("the page says what the picture “\(picture)” does", !text.isEmpty && missing.isEmpty, otherwise: "\(missing)")
        }
        check("the simple thing in the picture is one the page names", page.contains("“\(Pictures.simpleRequest)”"))
    }

    /// The label beside Claude's cursor is where the app puts it, and says what the chat says.
    private func testLabelsInPictures() {
        let words = CursorWords(text: "Opening Settings", size: 1), tip = CGPoint(x: 200, y: 100), screen = CGSize(width: 660, height: 667)
        let size = LabelPicture.of(words.text, accent: .standard, scale: 1, pixels: 2)?.size ?? .zero
        let place = LabelPlace.frame(tip: tip, size: size, display: screen).origin
        check("in a picture, the label is where it is in the app", size.width > 40 && words.corner(beside: tip, cursor: 1, on: screen) == place)
        let twice = words.corner(beside: tip, cursor: 2, on: screen)
        check("and twice as far from a cursor twice as large", twice == CGPoint(x: tip.x + 2 * (place.x - tip.x), y: tip.y + 2 * (place.y - tip.y)))

        let acting = stride(from: 0, to: DemoStory.end, by: DemoStory.each).map { DemoStory.moment(at: $0, on: screen) }.filter { $0.cursor != nil }
        var differ: [String] = [], count = 0
        for moment in acting {
            guard case .working(_, let status) = moment.chat, status != "Thinking…" else { continue }
            count += 1
            if ActionLabel.status(moment.label?.text ?? "") != status { differ.append("\(moment.label?.text ?? "nothing") beside “\(status)”") }
        }
        check("in the demo, it says what the chat says, all the while Claude does something", count > 20 && differ.isEmpty, otherwise: "\(count), \(differ.first ?? "")")
        // Nearer to the edge it would go to the other side, which looks like a leap.
        let right = LabelPlace.right, times = CGFloat(DemoStory.cursorSize)
        check("and stays to the lower right of the cursor", acting.allSatisfy { moment in
            guard let cursor = moment.cursor else { return false }
            return abs(moment.labelCorner.x - cursor.x - right.width * times) < 0.5 && abs(moment.labelCorner.y - cursor.y - right.height * times) < 0.5
        })
    }

    /// Around a window in a picture, there is a soft shadow and nothing else: no dark specks where its corners are.
    private func testShadowsInPictures() {
        guard let defaults = UserDefaults(suiteName: root.appendingPathComponent("page").path) else { return }
        let studio = Studio(folder: root, defaults: defaults)
        let stage = Stage(CGSize(width: 220, height: 180))
        let frame = CGRect(x: 50, y: 40, width: 120, height: 90)
        stage.draw(studio.scenery(Color.white.frame(width: stage.size.width, height: stage.size.height), isDark: false), at: .zero)
        stage.window(studio.scenery(ExampleWindow(title: "", colors: .light) { Color.white }.frame(width: frame.width, height: frame.height), isDark: false),
                     at: frame.origin)
        let pixels = stage.pixels, width = Int(stage.size.width * stage.scale)
        /// The darkest of the pixels in a part of the stage, from 0 to 255. All of it is grey, but for the window's buttons.
        func darkest(_ part: CGRect) -> UInt32 {
            var darkest: UInt32 = 255
            for y in Int(part.minY * stage.scale)..<Int(part.maxY * stage.scale) {
                for x in Int(part.minX * stage.scale)..<Int(part.maxX * stage.scale) { darkest = min(darkest, pixels[y * width + x] >> 8 & 0xFF) }
            }
            return darkest
        }
        // Each side of the window, a little way out and in: its middle, and where its two corners begin.
        let sides = [
            [frame.midX, frame.minX + 6, frame.maxX - 14].map { CGRect(x: $0, y: frame.minY - 2, width: 8, height: 4) },
            [frame.midX, frame.minX + 6, frame.maxX - 14].map { CGRect(x: $0, y: frame.maxY - 2, width: 8, height: 4) },
            [frame.midY, frame.minY + 6, frame.maxY - 14].map { CGRect(x: frame.minX - 2, y: $0, width: 4, height: 8) },
            [frame.midY, frame.minY + 6, frame.maxY - 14].map { CGRect(x: frame.maxX - 2, y: $0, width: 4, height: 8) },
        ].map { $0.map(darkest) }
        check("a window in a picture has a shadow, the most below it", !stage.lacksSomething && sides.allSatisfy { $0[0] < 240 } && sides[1][0] < sides[0][0],
              otherwise: "\(sides)")
        check("and nothing darker than that where its corners begin", sides.allSatisfy { min($0[1], $0[2]) + 6 >= $0[0] }, "\(sides)")
    }
    #endif

    /// The pixels of a view, drawn in a window nobody sees, off the screen.
    private func look<Content: View>(of content: Content, size: CGSize) async -> [UInt8] {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: .borderless, backing: .buffered,
                              defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        await snooze(0.12)
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return [] }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.bitmapData else { return [] }
        return [UInt8](UnsafeBufferPointer(start: data, count: bitmap.bytesPerRow * bitmap.pixelsHigh))
    }
}
