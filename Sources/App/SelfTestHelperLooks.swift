import AppKit
import SwiftUI

// What the user sees of helpers: the lines in the chat, their cursors, the pill, the menu and the switch in Settings. This shows the
// chat, so it goes one after the other with the groups that do.

private func near(_ a: CGPoint?, _ b: CGPoint, within reach: CGFloat = 0.6) -> Bool {
    guard let a else { return false }
    return hypot(a.x - b.x, a.y - b.y) <= reach
}

private let notes = HelperOnShow(id: 11, number: 1, seat: 0, app: "Notes", label: "Adding the list")
private let mail = HelperOnShow(id: 12, number: 2, seat: 1, app: "Mail", label: "Writing the invitation")

extension SelfTest {
    func testHelperLooks() async {
        testHelperColors()
        await testHelperLines()
        await testHelperCursorsShow()
        await testHelperCursorsMakeWay()
        await testHelperCursorsMove()
        guard SafeMode.isOn, let defaults = UserDefaults(suiteName: root.appendingPathComponent("helper-looks").path) else {
            return skip("the pill, the menu and the switch for helpers", "rehearsed in safe mode only")
        }
        testWhereHelpersAreAtWork(defaults)
        await testHelperSwitch(defaults)
    }

    // MARK: Colours

    private func testHelperColors() {
        let picked = (0..<12).map { hue -> AccentColor in
            AccentColor(picked: NSColor(hue: CGFloat(hue) / 12, saturation: 0.8, brightness: 0.9, alpha: 1)) ?? .standard
        }
        var wrong: [String] = []
        for accent in AccentColor.allCases + picked + [.custom(0x808080), .custom(0x000000), .custom(0xFFFFFF)] {
            let two = [accent.helper(seat: 0), accent.helper(seat: 1)]
            if two[0] == two[1] || two.contains(accent) { wrong.append(accent.rawValue) }
        }
        check("the colours of two helpers are never the accent, nor the same", wrong.isEmpty, otherwise: wrong.joined(separator: ", "))
        func two(_ accent: AccentColor) -> [AccentColor] { [accent.helper(seat: 0), accent.helper(seat: 1)] }
        check("they are orange and green, or what is left beside the accent",
              two(.blue) == [.orange, .green] && two(.pink) == [.orange, .green] && two(.graphite) == [.orange, .green]
                  && two(.orange) == [.green, .purple] && two(.green) == [.orange, .purple] && two(.purple) == [.orange, .green])
        check("a colour of one's own rules out the one it is most like",
              two(.custom(0xFF9500)) == [.green, .purple] && two(.custom(0x2BB673)) == [.orange, .purple] && two(.custom(0x8A4DFF)) == [.orange, .green],
              otherwise: [0xFF9500, 0x2BB673, 0x8A4DFF].map { two(.custom($0)).map(\.rawValue).joined(separator: " and ") }.joined(separator: "; "))
    }

    // MARK: Lines in the chat

    /// A view on its own, in a window nobody sees.
    private func shown<Content: View>(_ content: Content, _ size: ChatSize, width: CGFloat = 552) -> (window: NSWindow, view: NSHostingView<AnyView>) {
        let view = NSHostingView(rootView: AnyView(content.frame(width: width * size.scale).fixedSize(horizontal: false, vertical: true)
            .environment(\.chatScale, size.scale).environment(\.accent, .blue).environment(\.colorScheme, .dark)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width * size.scale, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = view
        window.orderFrontRegardless()
        return (window, view)
    }

    private func height<Content: View>(of content: Content, _ size: ChatSize = .standard) async -> CGFloat {
        let (window, view) = shown(content, size)
        defer { window.close() }
        await snooze(0.15)
        view.layoutSubtreeIfNeeded()
        return view.fittingSize.height
    }

    private func picture<Content: View>(of content: Content) async -> Data? {
        let (window, view) = shown(content, .standard)
        defer { window.close() }
        await snooze(0.4)    // past the fade it comes with
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.bitmapData.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.pixelsHigh) }
    }

    /// What VoiceOver is told by a view and all in it.
    private func spoken(_ element: Any, depth: Int = 0) -> [String] {
        guard depth < 12, let element = element as? NSAccessibilityProtocol else { return [] }
        return [element.accessibilityLabel()].compactMap { $0 }.filter { !$0.isEmpty } + (element.accessibilityChildren() ?? []).flatMap { spoken($0, depth: depth + 1) }
    }

    private func testHelperLines() async {
        var wordy = notes
        wordy.step = "Writing down everything that has happened in the garden since the spring, and what is still to be done there before the winter"
        for size in ChatSize.allCases {
            var heights: [CGFloat] = []
            for helpers in [[], [notes], [notes, mail], [wordy]] { heights.append(await height(of: HelperLines(helpers: helpers), size)) }
            let line = 24 * size.scale
            check("\(size.title): the chat has a line for each helper, and one that is too long is cut", heights[0] < 1 && abs(heights[1] - line) <= 1 && abs(heights[2] - 2 * line) <= 1 && heights[3] == heights[1],
                  otherwise: heights.map { "\($0)" }.joined(separator: ", "))
        }
        var later = notes
        later.step = "Adding milk"
        let first = await picture(of: HelperLines(helpers: [notes])), then = await picture(of: HelperLines(helpers: [later]))
        let again = await picture(of: HelperLines(helpers: [notes]))
        check("its words change with what it does", first != nil && first == again && then != nil && first != then)

        // In the chat: above everything else in its lower part, also while Claude asks something.
        guard SafeMode.isOn, let defaults = UserDefaults(suiteName: root.appendingPathComponent("helper-lines").path) else { return }
        let state = AppState(defaults: defaults)
        for (what, approval) in [("while Claude works", nil), ("with a question below them", "Empty the list “Party”")] as [(String, String?)] {
            var heights: [CGFloat] = []
            for helpers in [[], [notes], [notes, mail]] {
                state.setStateForPreview(items: [.user("Hello")], phase: .working, statusLine: "Typing…", approval: approval)
                state.showHelpers(helpers)
                heights.append(await height(of: FooterView(app: state)))
            }
            check("they are in the chat \(what)", abs(heights[1] - heights[0] - HelperLines.height(1)) <= 1 && abs(heights[2] - heights[0] - HelperLines.height(2)) <= 1,
                  otherwise: heights.map { "\($0)" }.joined(separator: ", "))
        }
        let long = (1...40).map { TranscriptItem(kind: .action(title: "Typing “\($0)”", symbol: "keyboard", state: .done), toolUseID: nil) }
        var heights: [CGFloat] = []
        for helpers in 0...2 { heights.append(await height(of: TranscriptView(items: long, helpers: helpers)) + HelperLines.height(helpers)) }
        check("a long conversation makes room for them, so the chat stays as tall as it was", Set(heights.map { Int($0.rounded()) }) == [Int(TranscriptView.maximumHeight)],
              otherwise: heights.map { "\($0)" }.joined(separator: ", "))
        state.showHelpers([])
        state.setStateForPreview()

        let (window, view) = shown(HelperLines(helpers: [later, mail]), .standard)
        await snooze(0.3)
        let words = spoken(view)
        window.close()
        if words.isEmpty {
            skip("VoiceOver reads the lines", "macOS doesn't tell what is in a window while nothing asks for it")
        } else {
            check("VoiceOver says that they are helpers, where they work and what they do",
                  words.contains("Helper in Notes: Adding milk") && words.contains("Helper in Mail: Writing the invitation"), otherwise: words.joined(separator: " | "))
        }
    }

    // MARK: The cursors

    /// A Mac with made-up windows, and the cursors on it.
    @MainActor
    private final class CursorStage {
        static let place = CGRect(x: 120, y: 90, width: 640, height: 460)
        static let notes: pid_t = 501, mail: pid_t = 502, users: pid_t = 777

        let cursors = HelperCursorController()
        /// Front to back.
        var windows: [WindowFacts] = [] { didSet { show() } }
        var usersApp = CursorStage.users

        init() {
            cursors.reducesMotion = { false }
            cursors.usersApp = { [unowned self] in self.usersApp }
            fresh()
        }

        static func window(_ number: UInt32, of app: pid_t, _ frame: CGRect) -> WindowFacts {
            WindowFacts(windowID: number, bundleID: nil, appName: "", processID: app, frame: frame, layer: 0)
        }

        func fresh() {
            cursors.leaveAll()
            usersApp = Self.users
            windows = [Self.window(1, of: Self.notes, Self.place)]
        }

        private func show() {
            var lookup = AppLookup.nothing
            let windows = windows
            lookup.windowsInFront = { windows }
            AppLookup.override = lookup
        }

        func spot(_ x: CGFloat, _ y: CGFloat, from: CGPoint? = nil, presses: Int = 0) -> HelperSpot {
            HelperSpot(from: from.map { CGPoint(x: Self.place.minX + $0.x, y: Self.place.minY + $0.y) }, to: CGPoint(x: Self.place.minX + x, y: Self.place.minY + y),
                       window: Self.place, presses: presses)
        }

        func cursor(_ worker: Int = 11) -> ClaudeCursor? { cursors.cursorForTesting(worker) }
        func isUp(_ worker: Int = 11) -> Bool { cursors.windowForTesting(worker)?.isVisible == true }
        /// Where what is said beside it is on the screen.
        func label(_ worker: Int = 11) -> CGRect? {
            guard let cursor = cursor(worker), cursor.view.label.picture != nil else { return nil }
            let corner = Self.place.insetBy(dx: -HelperCursorController.margin, dy: -HelperCursorController.margin).origin
            return cursor.view.label.frame.offsetBy(dx: corner.x, dy: corner.y)
        }

        /// A helper in Notes, with its cursor on the screen.
        func begin(_ worker: Int = 11) {
            cursors.begin(worker, seat: 0, label: "Adding the list", app: Self.notes)
            cursors.point(worker, at: spot(300, 200, presses: 1))
        }
    }

    private func testHelperCursorsShow() async {
        let formerLookup = AppLookup.override
        defer { AppLookup.override = formerLookup }
        let stage = CursorStage(), cursors = stage.cursors
        cursors.point(5, at: stage.spot(10, 10))
        cursors.say(5, "Nothing")
        cursors.leave(5)
        check("a cursor nobody has begun with does nothing", cursors.showing.isEmpty && !cursors.isLooking)
        cursors.begin(11, seat: 0, label: "Adding the list", app: CursorStage.notes)
        cursors.say(11, "Opening the note")
        check("a helper's cursor isn't there until it points at something", cursors.showing.isEmpty && cursors.windowForTesting(11) == nil)
        cursors.point(11, at: stage.spot(300, 200, presses: 1))
        let window = cursors.windowForTesting(11)
        check("then it shows, at the very spot", cursors.showing == [11] && stage.isUp() && near(stage.cursor()?.view.tipOnScreen, stage.spot(300, 200).to),
              otherwise: "\(cursors.showing), \(String(describing: stage.cursor()?.view.tipOnScreen))")
        check("and presses there, with what the helper does beside it", stage.cursor()?.view.runningAnimations.contains("press") == true && stage.cursor()?.words == "Opening the note" && stage.label() != nil)
        check("its window lets every click through and never has the keyboard", window?.ignoresMouseEvents == true && window?.canBecomeKey == false && window?.canBecomeMain == false)
        check("it lies over its app's window only, above the others and below the menus, in one Space",
              window.map { $0.level > .normal && $0.level < .mainMenu && !$0.collectionBehavior.contains(.canJoinAllSpaces)
                  && $0.frame == Displays.appKitRect(fromGlobal: CursorStage.place.insetBy(dx: -HelperCursorController.margin, dy: -HelperCursorController.margin)) } ?? false,
              otherwise: "\(window?.frame ?? .zero), level \(window?.level.rawValue ?? -1)")
        check("it is one of Wingsuit's windows, which are all left out of Claude's pictures", window.map { NSApp.windows.contains($0) } == true)

        // Claude and two helpers.
        let beside = CGRect(x: 800, y: 90, width: 420, height: 300), third = CGRect(x: 120, y: 580, width: 640, height: 200)
        stage.windows += [CursorStage.window(2, of: CursorStage.mail, beside), CursorStage.window(3, of: 503, third)]
        cursors.accent = .purple
        cursors.begin(12, seat: 1, label: "Writing", app: CursorStage.mail)
        cursors.point(12, at: HelperSpot(to: CGPoint(x: 900, y: 200), window: beside))
        cursors.begin(0, seat: nil, label: "", app: 503)
        cursors.point(0, at: HelperSpot(to: CGPoint(x: 300, y: 650), window: third))
        func colors() -> [AccentColor?] { [0, 11, 12].map { stage.cursor($0)?.accent } }
        check("two helpers and Claude each have one, in colours of their own", cursors.showing == [0, 11, 12] && colors() == [.purple, .orange, .green], otherwise: "\(cursors.showing) \(colors())")
        cursors.accent = .orange
        check("another accent colour is taken on at once, by the helpers' too", colors() == [.orange, .green, .purple], otherwise: "\(colors())")
        check("with nothing to say, there is no label", stage.cursor(0)?.view.label.picture == nil && stage.cursor(12)?.view.label.picture != nil)
        cursors.say(0, "Making a list")
        check("until there is", stage.cursor(0)?.view.label.picture != nil && cursors.showing.contains(0))

        cursors.leave(12)
        check("one that is done fades away, and the others stay", cursors.showing == [0, 11])
        cursors.say(12, "Too late")
        cursors.point(12, at: HelperSpot(to: CGPoint(x: 900, y: 200), window: beside))
        check("and doesn't come back", cursors.showing == [0, 11])
        let left = [0, 11].compactMap { cursors.windowForTesting($0) }
        cursors.begin(11, seat: 0, label: "Next", app: CursorStage.mail)
        check("one that goes to another app leaves the one it was in", cursors.showing == [0] && stage.cursor()?.words == "Next")
        cursors.leaveAll()
        check("when all are stopped, none is left", cursors.showing.isEmpty)
        check("nor any of their windows, a moment later", await waitUntil(1) { left.count == 2 && left.allSatisfy { !$0.isVisible } && !cursors.isLooking })
    }

    /// It never lies over anything but the window it works in.
    private func testHelperCursorsMakeWay() async {
        let formerLookup = AppLookup.override
        defer { AppLookup.override = formerLookup }
        let stage = CursorStage(), cursors = stage.cursors
        let place = CursorStage.place, own = CursorStage.window(1, of: CursorStage.notes, place)
        let tip = stage.spot(300, 200).to
        /// Has the cursor show, changes something, and tells whether it has gone at once, window and all.
        func goes(_ change: () -> Void) async -> Bool {
            stage.fresh()
            stage.begin()
            let showed = stage.isUp() && cursors.showing == [11]
            change()
            // Within one look, or two on a busy Mac: without a fade, which would be longer.
            let gone = await waitUntil(0.1) { !stage.isUp() && stage.cursor()?.isOnScreen == false }
            return showed && gone
        }
        func stays(_ change: () -> Void) async -> Bool {
            stage.fresh()
            stage.begin()
            change()
            await snooze(0.35)
            return stage.isUp() && cursors.showing == [11]
        }
        check("once another app's window lies over the spot, the cursor is gone",
              await goes { stage.windows = [CursorStage.window(8, of: CursorStage.users, CGRect(x: tip.x - 20, y: tip.y - 20, width: 30, height: 30)), own] })
        check("and once one lies over the end of what is said beside it",
              await goes { stage.windows = [CursorStage.window(8, of: CursorStage.users, CGRect(x: (stage.label()?.maxX ?? 0) - 4, y: tip.y, width: 200, height: 200)), own] })
        check("one that covers something else in the window doesn't matter",
              await stays { stage.windows = [CursorStage.window(8, of: CursorStage.users, CGRect(x: place.minX, y: place.minY, width: 100, height: 100)), own] })
        check("nor does what belongs to the window, such as a sheet",
              await stays { stage.windows = [CursorStage.window(8, of: CursorStage.notes, place.insetBy(dx: 60, dy: 60)), own] })
        check("another window of the same app does", await goes { stage.windows = [CursorStage.window(8, of: CursorStage.notes, place.offsetBy(dx: 40, dy: 40)), own] })
        check("also one in the very same place", await goes { stage.windows = [CursorStage.window(8, of: CursorStage.notes, place), own] })
        check("once its window has moved, the cursor is gone", await goes { stage.windows = [CursorStage.window(1, of: CursorStage.notes, place.offsetBy(dx: 12, dy: 0))] })
        check("once it has another size", await goes { stage.windows = [CursorStage.window(1, of: CursorStage.notes, CGRect(origin: place.origin, size: CGSize(width: 500, height: 400)))] })
        check("once it is minimized, hidden or in another Space", await goes { stage.windows = [] })
        check("and once the user is in that app themselves", await goes { stage.usersApp = CursorStage.notes })
        check("then nothing looks any more", await waitUntil(1) { !cursors.isLooking })

        // It isn't shown for a moment first.
        cursors.point(11, at: stage.spot(320, 220))
        check("while the user is there, it doesn't come up at all", cursors.showing.isEmpty && !stage.isUp() && !cursors.isLooking)
        stage.usersApp = CursorStage.users
        stage.windows = [CursorStage.window(8, of: CursorStage.users, CGRect(x: 0, y: 0, width: 3000, height: 2000)), own]
        cursors.point(11, at: stage.spot(320, 220))
        cursors.say(11, "Adding eggs")
        check("nor while its window is covered", cursors.showing.isEmpty && !stage.isUp() && !cursors.isLooking)
        stage.windows = [own]
        cursors.say(11, "Adding bread")
        check("words alone don't bring it back to where it wasn't seen", cursors.showing.isEmpty && !stage.isUp())
        cursors.point(11, at: stage.spot(100, 100))
        check("it is back the next time it is used, with what the helper does by then",
              cursors.showing == [11] && stage.isUp() && stage.cursor()?.words == "Adding bread" && near(stage.cursor()?.view.tipOnScreen, stage.spot(100, 100).to))
        // Its window where it is now.
        let moved = place.offsetBy(dx: 30, dy: 20)
        stage.windows = [CursorStage.window(1, of: CursorStage.notes, moved)]
        cursors.point(11, at: HelperSpot(to: CGPoint(x: moved.minX + 50, y: moved.minY + 60), window: moved))
        check("in a window that has been moved, it is in the right place at once", cursors.showing == [11] && near(stage.cursor()?.view.tipOnScreen, CGPoint(x: moved.minX + 50, y: moved.minY + 60)),
              otherwise: "\(String(describing: stage.cursor()?.view.tipOnScreen))")
        cursors.leaveAll()
        _ = await waitUntil(1) { !cursors.isLooking }
    }

    private func testHelperCursorsMove() async {
        let formerLookup = AppLookup.override
        defer { AppLookup.override = formerLookup }
        let stage = CursorStage(), cursors = stage.cursors, place = CursorStage.place
        stage.begin()
        cursors.point(11, at: stage.spot(500, 300))
        check("from one spot to the next it glides", stage.cursor()?.view.runningAnimations.contains("move") == true)
        cursors.point(11, at: stage.spot(200, 120, from: CGPoint(x: 60, y: 100)))
        let isHeld = stage.cursor()?.view.isPressed == true
        check("for a selection it travels along it, pressed, and lets go", isHeld && near(stage.cursor()?.view.tipOnScreen, stage.spot(200, 120).to)
              ? await waitUntil(1) { stage.cursor()?.view.isPressed == false } : false, otherwise: "pressed: \(isHeld)")
        check("and stays where that ends", near(stage.cursor()?.view.tipOnScreen, stage.spot(200, 120).to) && cursors.showing == [11])

        stage.windows = [CursorStage.window(8, of: CursorStage.users, CGRect(x: place.minX, y: place.minY, width: 150, height: 150)), CursorStage.window(1, of: CursorStage.notes, place)]
        cursors.point(11, at: stage.spot(300, 220, from: CGPoint(x: 60, y: 100)))
        check("where another window covers the beginning of a selection, it shows at its end", cursors.showing == [11] && near(stage.cursor()?.view.tipOnScreen, stage.spot(300, 220).to))
        stage.windows = [CursorStage.window(1, of: CursorStage.notes, place)]

        // What is said stays over the window, wherever the spot is in it.
        var outside: [String] = []
        for (x, y) in [(4, 4), (636, 4), (4, 456), (636, 456), (320, 456)] as [(CGFloat, CGFloat)] {
            cursors.point(11, at: stage.spot(x, y))
            if stage.label().map({ place.contains($0) }) != true || cursors.showing != [11] { outside.append("\(Int(x)), \(Int(y))") }
        }
        check("what is said beside it stays within its window, in the corners too", outside.isEmpty, otherwise: outside.joined(separator: "; "))
        var widths: [CGFloat] = []
        for size in ChatSize.allCases {
            cursors.labelScale = size.scale
            widths.append(stage.label()?.width ?? 0)
        }
        check("it is as large as the chat", widths == widths.sorted() && Set(widths).count == 3 && widths[0] > 0, otherwise: "\(widths)")
        cursors.showsLabel = false
        check("switched off in Settings, only the arrow is left", stage.label() == nil && cursors.showing == [11] && stage.isUp())
        cursors.say(11, "Adding cheese")
        check("whatever is said", stage.label() == nil)
        cursors.showsLabel = true
        check("switched on again, it says what the helper does by then", stage.label() != nil && stage.cursor()?.words == "Adding cheese")

        // A window with room for the arrow alone.
        let tiny = CGRect(x: 200, y: 200, width: 60, height: 60)
        stage.windows = [CursorStage.window(4, of: CursorStage.notes, tiny)]
        cursors.point(11, at: HelperSpot(to: CGPoint(x: 220, y: 220), window: tiny))
        check("in a very small window the arrow shows without words", cursors.showing == [11] && stage.label() == nil)
        stage.windows = [CursorStage.window(1, of: CursorStage.notes, place)]
        cursors.point(11, at: stage.spot(100, 100))
        check("which are back where there is room", cursors.showing == [11] && stage.label() != nil)

        cursors.reducesMotion = { true }
        cursors.point(11, at: stage.spot(400, 300, presses: 2))
        check("with Reduce Motion it is there without gliding or pressing",
              stage.cursor()?.view.runningAnimations.isDisjoint(with: ["move", "press"]) == true && near(stage.cursor()?.view.tipOnScreen, stage.spot(400, 300).to),
              otherwise: "\(stage.cursor()?.view.runningAnimations ?? [])")
        cursors.point(11, at: stage.spot(200, 120, from: CGPoint(x: 60, y: 100)))
        check("and at the end of a selection at once", stage.cursor()?.view.isPressed == false && stage.cursor()?.view.runningAnimations.contains("move") == false
              && near(stage.cursor()?.view.tipOnScreen, stage.spot(200, 120).to))
        cursors.leaveAll()
        _ = await waitUntil(1) { !cursors.isLooking }
    }

    // MARK: The pill, the menu and the icon

    /// With the chat closed: there is none here.
    private func testWhereHelpersAreAtWork(_ defaults: UserDefaults) {
        let state = AppState(defaults: defaults), pill = state.backgroundPill
        let menus = MenuController(app: state)
        pill.follow(state)
        func lines() -> [String] {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            let above = menu.items.prefix { $0.title != "Stop Claude" }
            return above.count == menu.items.count ? ["no Stop Claude"] : above.map { $0.isEnabled ? "enabled: \($0.title)" : $0.title }
        }
        func tip() -> String? { MenuController.background(state.backgroundApp, isInBackground: state.leavesScreenToUser, state.helpers) }
        state.setStateForPreview(items: [.user("Hello")], phase: .working, statusLine: "Typing…")
        for (claudes, helpers, words, rows, icon) in [
            ("Notes", [], "Working in Notes", ["Working in Notes, in the background"], "Wingsuit: Claude is working in Notes, in the background"),
            ("Calendar", [notes], "Working in Calendar and Notes", ["Working in Calendar, in the background", "Helper in Notes: Adding the list"],
             "Wingsuit: Claude is working in Calendar and Notes, in the background"),
            ("Calendar", [notes, mail], "Working in 3 apps", ["Working in Calendar, in the background", "Helper in Notes: Adding the list", "Helper in Mail: Writing the invitation"],
             "Wingsuit: Claude is working in Calendar, Notes and Mail, in the background"),
            (nil, [notes], "Working in Notes", ["Working in the background", "Helper in Notes: Adding the list"], "Wingsuit: Claude is working in Notes, in the background"),
            (nil, [], "Working in the background", ["Working in the background"], "Wingsuit: Claude is working in the background"),
        ] as [(String?, [HelperOnShow], String, [String], String)] {
            state.setBackgroundForPreview(claudes)
            state.showHelpers(helpers)
            let what = ([claudes].compactMap { $0 } + helpers.map { "a helper in \($0.app)" }).joined(separator: ", ")
            check("the pill, the menu and the icon say where Claude and its helpers work: \(what.isEmpty ? "nowhere yet" : what)",
                  pill.isShowing && pill.words == words && lines() == rows && tip() == icon, otherwise: "\(pill.words) / \(lines().joined(separator: " | ")) / \(tip() ?? "nothing")")
        }
        state.setBackgroundForPreview("Notes", needsScreen: true)
        check("the pill still says when Claude needs the screen", pill.words == BackgroundWording.needsScreen)
        state.setBackgroundForPreview(nil, isOn: false)
        state.showHelpers([notes])
        check("while a helper is at work, they say so whatever Claude itself does", pill.isShowing && pill.words == "Working in Notes" && lines() == ["Helper in Notes: Adding the list"]
              && tip() == "Wingsuit: Claude is working in Notes, in the background", otherwise: "\(pill.words) / \(lines().joined(separator: " | ")) / \(tip() ?? "nothing")")
        state.showHelpers([])
        check("once none is, nothing is said any more", !pill.isShowing && lines().isEmpty && tip() == nil)
        state.setStateForPreview()
    }

    // MARK: Settings

    private func testHelperSwitch(_ defaults: UserDefaults) async {
        defaults.removeObject(forKey: "usesHelpers")
        let state = AppState(defaults: defaults), level = state.askLevel
        check("the switch for helpers is as Wingsuit comes, until it is used", state.usesHelpers == Helpers.isOnByDefault)
        let tab = ClaudeSettingsTab(app: state, actions: SettingsActions()).formStyle(.grouped).toggleStyle(.switch)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 1600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: tab)
        defer { window.close() }
        func views<Kind: NSView>(_ kind: Kind.Type, in view: NSView?) -> [Kind] {
            guard let view else { return [] }
            return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
        }
        func switches() async -> [NSControl.StateValue] {
            await snooze(0.4)
            window.layoutIfNeeded()
            return views(NSSwitch.self, in: window.contentView).map(\.state)
        }

        for on in [true, false] {
            state.setUsesHelpers(!on)
            let before = await switches()
            state.setUsesHelpers(on)
            let after = await switches()
            let changed = zip(before, after).filter { $0 != $1 }
            check("\(on ? "on" : "off"), it is kept, and one switch in Settings shows it", defaults.object(forKey: "usesHelpers") as? Bool == on && AppState(defaults: defaults).usesHelpers == on
                  && before.count == after.count && changed.count == 1 && changed.first?.1 == (on ? .on : .off), otherwise: "\(before.map(\.rawValue)) → \(after.map(\.rawValue))")
        }

        // With a careful level Claude works alone, and the switch says so. It stays as it is, for when the level is changed back.
        state.setUsesHelpers(true)
        let on = await switches()
        for level in AskLevel.allCases {
            state.setAskLevel(level)
            let now = await switches()
            check("“\(level.title)” leaves the switch as it is", state.usesHelpers && defaults.bool(forKey: "usesHelpers") && now == on, otherwise: "\(on.map(\.rawValue)) → \(now.map(\.rawValue))")
        }
        state.setAskLevel(level)
        state.setUsesHelpers(Helpers.isOnByDefault)
    }
}
