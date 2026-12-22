import AppKit
import Carbon.HIToolbox
import SwiftUI

/// “Teach Wingsuit…”: the user does a task while Wingsuit watches, and Claude writes it up as a saved request.
/// The Mac is made up: what is where on the screen, what has the keyboard, and what the user does.
/// SelfTestTeachMore.swift has what can go wrong while somebody does a task.

// MARK: - A made-up Mac

@MainActor
final class StandInMac {
    static let mail = AppIdentity(bundleID: "test.wingsuit.qxmail", name: "Qx Mail")
    static let web = AppIdentity(bundleID: "test.wingsuit.qxweb", name: "Qx Web")
    static let vault = AppIdentity(bundleID: "test.wingsuit.qxvault", name: "Qx Safe")

    private var report: ((TeachInput) -> Void)?
    private(set) var timesWatched = 0
    var isWatched: Bool { report != nil }
    /// What is at each spot, in which window, and how long it takes to say so.
    private var spots: [(point: CGPoint, seen: Seen<SeenControl>, delay: Double, window: TeachWindow)] = []
    /// Windows that are gone.
    var goneWindows: Set<UInt32> = []
    /// How often a spot was asked about.
    private(set) var timesAsked = 0
    /// Watching ended because Wingsuit quit.
    private(set) var endedAtOnce = false
    var field: Seen<TaughtField> = .nothing {
        // It can still be asked once the keyboard has gone elsewhere.
        didSet { if case .thing(let now) = field { fields[now.id] = now } }
    }
    private var fields: [Int: TaughtField] = [:]
    /// How long the field takes to answer.
    var fieldDelay = 0.005
    var isSecure = false
    var composes = TaughtComposing.no
    var front: AppIdentity? = StandInMac.mail
    /// The window in front at any spot, for an app that doesn't answer.
    var appThere: AppIdentity? = StandInMac.mail
    private(set) var picturesTaken = 0
    /// The apps with a window where the user clicks.
    var appsInPictures: Set<String> = []
    /// Where the off-limits app has its icon in the menu bar.
    var vaultIcon: CGPoint?
    private var nextX = 100.0

    var senses: TeachSenses {
        TeachSenses(
            watch: { report in
                self.timesWatched += 1
                self.report = report
                self.endedAtOnce = false
                return { atOnce in
                    self.report = nil
                    self.endedAtOnce = atOnce
                }
            },
            window: { point, offLimits in
                guard let spot = self.spot(at: point) else { return .thing(Self.window(of: Self.mail)) }
                if case .own = spot.seen { return .own }
                if case .thing(let thing) = spot.seen, OffLimits.contains(offLimits, thing.place.bundleID) { return .offLimits }
                return .thing(spot.window)
            },
            isThere: { !self.goneWindows.contains($0.number) },
            control: { point, _, offLimits in
                self.timesAsked += 1
                guard let spot = self.spot(at: point) else { return .thing(SeenControl(place: Self.place(Self.mail))) }
                if spot.delay > 0 { await snooze(spot.delay) }
                // As it is by then.
                let seen = self.spot(at: point)?.seen ?? spot.seen
                if case .thing(let thing) = seen, OffLimits.contains(offLimits, thing.place.bundleID) { return .offLimits }
                return seen
            },
            field: { offLimits, again in
                await snooze(self.fieldDelay)
                var seen = self.field
                if let again {
                    guard var known = self.fields[again] else { return .nothing }
                    (known.beforeCaret, known.caret) = (nil, nil)
                    seen = .thing(known)
                }
                if case .thing(let field) = seen, OffLimits.contains(offLimits, field.place.bundleID) { return .offLimits }
                return seen
            },
            // The fields are forgotten when the Mac's own senses forget them.
            forget: { self.fields = [:] },
            secureInputIsOn: { self.isSecure },
            composes: { self.composes },
            picture: { _ in
                self.picturesTaken += 1
                return TeachShot(picture: Data("picture \(self.picturesTaken)".utf8), apps: self.appsInPictures)
            }
        )
    }

    var lookup: AppLookup {
        var lookup = AppLookup.nothing
        lookup.frontmostApp = { self.front }
        lookup.appAtPoint = { _ in self.appThere }
        lookup.anyRunning = { !$0.isEmpty }
        lookup.menuBarIcons = { list in
            guard list.contains(Self.vault.bundleID), let icon = self.vaultIcon else { return [] }
            return [AppIcon(app: Self.vault, frame: CGRect(x: icon.x - 10, y: icon.y - 10, width: 20, height: 20))]
        }
        lookup.name = { bundleID in [Self.mail, Self.web, Self.vault].first { $0.bundleID == bundleID }?.name }
        return lookup
    }

    static func place(_ app: AppIdentity, window: String = "Qx Inbox", page: String = "") -> TaughtPlace {
        TaughtPlace(app: app.name, bundleID: app.bundleID, window: window, page: page)
    }

    static func window(of app: AppIdentity, number: UInt32 = 1, isMenu: Bool = false) -> TeachWindow {
        TeachWindow(number: number, isMenu: isMenu, app: TaughtPlace(app: app.name, bundleID: app.bundleID))
    }

    private func spot(at point: CGPoint) -> (point: CGPoint, seen: Seen<SeenControl>, delay: Double, window: TeachWindow)? {
        spots.last { hypot($0.point.x - point.x, $0.point.y - point.y) < 4 }
    }

    /// Puts something on the screen, and returns where. A menu item is in a menu's window.
    func put(_ kind: TaughtControl.Kind?, _ name: String = "", menus: [String] = [], in place: TaughtPlace? = nil, isSecure: Bool = false,
             field: Int? = nil, state: ControlState? = nil, window: UInt32 = 1, isInMenu: Bool? = nil, delay: Double = 0) -> CGPoint {
        let isInMenu = isInMenu ?? (kind == .menuItem)
        return put(.thing(SeenControl(control: kind.map { TaughtControl(kind: $0, name: name, menus: menus) }, place: place ?? Self.place(Self.mail),
                                      isSecure: isSecure, field: field, state: state, isInMenu: isInMenu)), window: window, isMenu: isInMenu, delay: delay)
    }

    func put(_ seen: Seen<SeenControl>, window: UInt32 = 1, isMenu: Bool = false, delay: Double = 0) -> CGPoint {
        nextX += 30
        let point = CGPoint(x: nextX, y: 200)
        var app = appThere ?? Self.mail
        if case .thing(let thing) = seen, let known = [Self.mail, Self.web, Self.vault].first(where: { $0.bundleID == thing.place.bundleID }) { app = known }
        spots.append((point, seen, delay, Self.window(of: app, number: window, isMenu: isMenu)))
        return point
    }

    /// Puts something else in the place of what is at a spot. `window`: another one than before.
    func change(_ point: CGPoint, to kind: TaughtControl.Kind?, _ name: String = "", state: ControlState? = nil, window: UInt32? = nil, isInMenu: Bool = false,
                menuOf: TaughtControl? = nil) {
        guard let index = spots.lastIndex(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < 4 }) else { return }
        spots[index].seen = .thing(SeenControl(control: kind.map { TaughtControl(kind: $0, name: name) }, place: Self.place(Self.mail), state: state,
                                               isInMenu: isInMenu, menuOf: menuOf))
        if let window { spots[index].window = Self.window(of: Self.mail, number: window) }
    }

    // MARK: What the user does

    func does(_ input: TeachInput) { report?(input) }

    func click(_ point: CGPoint, button: TaughtButton = .left, times: Int = 1, held: [KeyModifier] = []) {
        for time in 1...times {
            does(.press(at: point, button: button, times: time, held: held))
            does(.release(at: point, button: button))
        }
    }

    func press(_ key: NamedKey, held: [KeyModifier] = []) {
        does(.key(code: key.keyCode, held: held, characters: key == .returnKey ? "\r" : ""))
    }

    /// The keyboard goes to something that no text can be typed in.
    func focus(_ letters: TaughtField.Letters, id: Int = 50, chosen: String = "") {
        field = .thing(TaughtField(id: id, place: Self.place(Self.mail), letters: letters, chosen: chosen.isEmpty ? nil : TaughtControl(kind: .item, name: chosen)))
    }

    /// The keyboard goes to a text field, with what is in it.
    func focus(_ name: String, id: Int, holds value: String = "", in place: TaughtPlace? = nil, lines: Bool = false, isSecure: Bool = false,
               isTerminal: Bool = false) {
        field = .thing(TaughtField(id: id, control: TaughtControl(kind: .textField, name: name), place: place ?? Self.place(Self.mail),
                                   isSecure: isSecure, isText: true,
                                   holdsLines: lines, isTerminal: isTerminal, value: isSecure ? nil : value, beforeCaret: isSecure ? nil : value,
                                   caret: isSecure ? nil : value.count))
    }

    /// What the field with the keyboard holds now, and how much of it is before the caret.
    func hold(_ value: String, caret: Int? = nil) {
        guard case .thing(var now) = field else { return }
        now.value = value
        now.caret = caret ?? value.count
        now.beforeCaret = String(value.prefix(caret ?? value.count))
        field = .thing(now)
    }

    /// Types a text a key at a time, as somebody quick does. `shows`: it can be seen in the field.
    func type(_ text: String, shows: Bool = true, pace: Double = 0.03) async {
        for character in text {
            if shows, case .thing(let now) = field {
                // Where the caret is.
                var text = Array(now.value ?? "")
                let caret = min(now.caret ?? text.count, text.count)
                text.insert(character, at: caret)
                hold(String(text), caret: caret + 1)
            }
            let code: UInt16 = character == " " ? NamedKey.space.keyCode : character == "\n" ? NamedKey.returnKey.keyCode : 0
            does(.key(code: code, held: [], characters: String(character)))
            await snooze(pace)
        }
    }
}

// MARK: - The checks

extension SelfTest {
    func testTeaching() async {
        guard SafeMode.isOn else {
            skip("teaching Wingsuit a task", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await snooze(0.3)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty && state.phase == .idle }

        check("in safe mode, nothing of the real Mac is watched, asked or pictured",
              TeachSenses.live(capturer: state.router.capturer, offLimits: { [] }).secureInputIsOn() == false && state.teaching.watcher.senses.secureInputIsOn() == false)

        let mac = StandInMac()
        let lookupBefore = AppLookup.override
        let formerUI = state.historyUI
        let formerMode = state.mode
        let formerSaved = state.savedRequests.items
        AppLookup.override = mac.lookup
        state.teaching.watcher.senses = mac.senses
        state.savedRequests.setItemsForPreview([])
        state.setKeepsHistory(true)
        state.history.clear()
        state.mode = .act
        defer {
            state.teaching.cancel()
            state.teaching.watcher.senses = TeachSenses()
            state.teaching.timeLimit = TeachLimits.seconds
            harness.setTeachScript(nil)
            harness.setRefusedModel(nil)
            AppLookup.override = lookupBefore
            state.historyUI = formerUI
            state.mode = formerMode
            state.savedRequests.setItemsForPreview(formerSaved)
            state.offLimits.remove(StandInMac.vault.bundleID)
            state.setHint(nil)
            state.draft = ""
            state.showPanel(focus: false)
        }

        await testTeachingOnce(harness, mac)
        await testWhatIsNoted(harness, mac)
        await testTasksAsPeopleDoThem(harness, mac)
        await testWhatIsNeverNoted(harness, mac)
        await testTeachingEndsByItself(harness, mac)
        await testEscWhileTeaching(harness, mac)
        await testClaudeCannotWriteItUp(harness, mac)
        await testNothingElseBeginsWhileTeaching(harness, mac)
        await testWaysToBeginTeaching(harness, mac)
        await testTeachingFromSettings(harness, mac)
        await testKeysInTheTeachingCard(harness, mac)
        await testTaughtInTheHistory(harness)
        await testTeachingBarPlace(harness, mac)
        testTeachMonitorEvents()
        testWhichAppsAreWoken()
        await testReadingRealControls()
        await testReadingListsAndPages()
        await testWakingApps()
        testDeadKeys()
        testTeachPictures()
        await testTaughtRequestsAsTheyRun(harness, mac)
        await testEditingATaughtRequest()
        testNothingTaughtInTheLog(harness)
    }

    /// Does a short task, up to the card with the texts typed, or the request.
    @discardableResult
    func teach(_ harness: TestHarness, _ mac: StandInMac, typing text: String? = nil) async -> Bool {
        let state = harness.state
        guard state.startTeaching() else { return false }
        mac.click(mac.put(.button, "Qx New"))
        if let text {
            mac.focus("Qx Subject", id: 1)
            await mac.type(text)
        }
        _ = await waitUntil(2) { state.teaching.stepCount >= (text == nil ? 1 : 2) }
        state.teaching.finishWatching()
        return await waitUntil(4) { !state.teaching.isWatching }
    }

    /// What the bar says, below its title.
    private func words(in view: NSView?) -> [String] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { words(in: $0) }
    }

    // MARK: From beginning to end

    private func testTeachingOnce(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        let filesBefore = Set((try? FileManager.default.subpathsOfDirectory(atPath: AppPaths.supportDirectory.path)) ?? [])
        let began = state.startTeaching()
        _ = await waitUntil(2) { teaching.panel?.isVisible == true && state.teachingMark.isShowing }
        check("Wingsuit begins to watch, its bar is there, and the chat is out of the way",
              began && teaching.isWatching && mac.isWatched && teaching.panel?.isVisible == true && !harness.panel.isVisible)
        check("the eye at the top of the screen shows, and the listening dot doesn’t",
              state.teachingMark.isShowing && !state.listeningDot.isShowing && state.teachingMark.windowNumbers.allSatisfy { $0 > 0 })
        check("the bar never takes the keyboard from the app the user is in", teaching.panel?.window.canBecomeKey == false)
        let bar = teaching.panel?.window
        check("the bar floats over every app, on every desktop",
              bar?.level == .floating && bar?.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]) == true)
        teaching.finishWatching()
        check("with nothing done yet, Done does nothing", teaching.isWatching && mac.isWatched)

        // The task.
        mac.click(mac.put(.button, "Qx New Message"))
        mac.focus("Qx To", id: 1)
        await mac.type("sam@example.com")
        mac.press(.tab)
        mac.focus("Qx Subject", id: 2)
        await mac.type("Qx weekly notes")
        check("the bar says what is going on, as it happens", await waitUntil(2) { teaching.stepCount == 4 && teaching.lastStep == "Typing…" },
              otherwise: "\(teaching.stepCount): \(teaching.lastStep)")
        mac.press(.tab)
        mac.focus("Qx Body", id: 3, lines: true)
        await mac.type("Hello all,\nQx all is well")
        mac.click(mac.put(nil, delay: 0.1))
        let noted = await waitUntil(3) { teaching.stepCount == 7 }
        check("each step is noted by the name of what was used", noted && teaching.watcher.notes.steps.map(TeachWording.line) == [
            "Clicked “Qx New Message” in Qx Mail", "Typed in “Qx To”", "Pressed Tab in Qx Mail", "Typed in “Qx Subject”", "Pressed Tab in Qx Mail",
            "Typed in “Qx Body”", "Clicked in Qx Mail",
        ], otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))
        check("nothing has gone to Claude yet", harness.teachMessages.isEmpty)

        teaching.finishWatching()
        let reviewing = await waitUntil(3) { teaching.stage == .reviewing(why: nil) }
        check("Done shows what was typed, before anything goes to Claude",
              reviewing && !mac.isWatched && teaching.notes.texts.map(\.text) == ["sam@example.com", "Qx weekly notes", "Hello all,\nQx all is well"]
                  && teaching.notes.texts.allSatisfy { $0.use == .sameEachTime } && harness.teachMessages.isEmpty,
              otherwise: "\(teaching.stage): \(teaching.notes.texts.map { $0.text ?? "–" })")
        check("the eye has gone", await waitUntil(1) { !state.teachingMark.isShowing })
        teaching.setUse(.askEachTime, ofText: 3)

        teaching.write()
        check("then Claude writes", teaching.stage == .writing)
        let written = await waitUntil(15) { teaching.stage == .written }
        let message = harness.teachMessages.last
        check("Claude has written the request, with a name", written && teaching.name == "Taught task"
              && teaching.request == "Do the task I showed you.\n1. Open the app.", otherwise: "\(teaching.stage): \(teaching.name)")
        check("Claude got the steps and the texts to use each time, never one it is to ask for",
              message?.text.contains("clicked the button “Qx New Message”") == true && message?.text.contains("-----\nQx weekly notes\n-----") == true
                  && message?.text.contains("typed text 3 (to be asked for) in the text field “Qx Body”") == true
                  && message?.text.contains("Qx all is well") == false,
              otherwise: message?.text ?? "nothing")
        // The click after the text to ask for could show it, so only the one before goes.
        let pictures = message?.blocks.filter { $0["type"]?.stringValue == "image" }.count
        check("with a picture of a spot, but none that could show that text", pictures == 1 && mac.picturesTaken == 2,
              otherwise: "\(pictures ?? -1) of \(mac.picturesTaken)")
        let arguments = harness.launchArguments(harness.launches.count - 1)
        check("the Claude that writes has no tools, and keeps nothing",
              arguments.contains("--no-session-persistence") && arguments.contains("--strict-mcp-config") && !arguments.contains("--mcp-config")
                  && arguments.firstIndex(of: "--tools").map { arguments[$0 + 1] } == "", otherwise: arguments.prefix(16).joined(separator: " "))
        check("it ends once it has answered", await waitUntil(5) { kill(pid_t(message?.pid ?? 0), 0) != 0 })

        // Changed, then saved.
        teaching.name = "Qx weekly mail"
        teaching.request += "\n2. Send it."
        state.saveTaughtRequest()
        let saved = state.savedRequests.items.last
        check("saved, it is a request like any other, as the user left it", saved?.name == "Qx weekly mail" && saved?.mode == "act"
              && saved?.text == "Do the task I showed you.\n1. Open the app.\n2. Send it.", otherwise: "\(String(describing: saved))")
        check("the chat, which was open before, is back, and says so",
              await waitUntil(2) { harness.panel.isVisible && teaching.panel?.isVisible == false } && !teaching.isActive
                  && state.hint?.text.contains("Saved “Qx weekly mail”") == true && state.hint?.isNews == true,
              otherwise: "\(teaching.stage), \(state.hint?.text ?? "no hint")")
        check("nothing of what was noted is held any more",
              teaching.notes == TeachNotes() && teaching.watcher.notes == TeachNotes() && teaching.watcher.pictureCount == 0
                  && teaching.request.isEmpty && teaching.name.isEmpty)
        let filesAfter = Set((try? FileManager.default.subpathsOfDirectory(atPath: AppPaths.supportDirectory.path)) ?? [])
        check("and nothing was written to disk but the history", filesAfter.subtracting(filesBefore).isSubset(of: ["history.json"]),
              otherwise: filesAfter.subtracting(filesBefore).joined(separator: ", "))

        let before = harness.received.count
        let ran = saved.map { state.runSavedRequest($0) } ?? false
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("it runs as any request does", ran && harness.received.last?.hasPrefix("[mode: do]") == true
              && harness.received.last?.contains("2. Send it.") == true, otherwise: harness.received.last ?? "nothing")
        state.startNewConversation()
    }

    // MARK: What is noted

    private func testWhatIsNoted(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func lines() -> [String] { teaching.watcher.notes.steps.map(TeachWording.line) }
        /// Begins afresh, lets `body` do something, and gives the steps once there are `count`.
        func notes(_ count: Int, _ body: () async -> Void) async -> [String] {
            teaching.cancel()
            state.startTeaching()
            await body()
            _ = await waitUntil(1.5) { lines().count >= count }
            await snooze(0.1)
            return lines()
        }

        // The first answer comes last.
        let slow = await notes(3) {
            mac.click(mac.put(.button, "Slow", delay: 0.4))
            mac.click(mac.put(.button, "Quick"))
            mac.press(.returnKey)
        }
        check("steps stay in the order they were done, however late an app answers",
              slow == ["Clicked “Slow” in Qx Mail", "Clicked “Quick” in Qx Mail", "Pressed Return in Qx Mail"], otherwise: slow.joined(separator: " | "))

        let clicks = await notes(3) {
            mac.click(mac.put(.item, "Report"), times: 2)
            mac.click(mac.put(.item, "Folder"), button: .right)
            mac.click(mac.put(.item, "Other"), held: [.command])
        }
        check("double-clicks and right-clicks are told apart", clicks == ["Double-clicked “Report” in Qx Mail", "Right-clicked “Folder” in Qx Mail",
                                                                          "Clicked “Other” in Qx Mail"], otherwise: clicks.joined(separator: " | "))

        let dragged = await notes(1) {
            let (from, to) = (mac.put(.item, "Report"), mac.put(.item, "Archive"))
            mac.does(.press(at: from, button: .left, times: 1, held: []))
            mac.does(.drag(at: CGPoint(x: from.x + 10, y: from.y)))
            mac.does(.release(at: to, button: .left))
        }
        check("a drag is one step", dragged == ["Dragged “Report” in Qx Mail"], otherwise: dragged.joined(separator: " | "))

        // A menu held open: the item under the pointer is gone by the time the button is up.
        let menu = await notes(1) {
            let title = mac.put(.menuBarItem, "File")
            let item = mac.put(.menuItem, "Export…", menus: ["File"])
            mac.does(.press(at: title, button: .left, times: 1, held: []))
            await snooze(0.1)
            mac.does(.drag(at: item))
            await snooze(0.1)
            mac.does(.release(at: CGPoint(x: item.x + 8, y: item.y + 5), button: .left))
        }
        check("an item chosen from a menu held open is noted by its menus", menu == ["Chose File › Export… in Qx Mail"], otherwise: menu.joined(separator: " | "))

        let scrolled = await notes(2) {
            let point = mac.put(nil)
            for _ in 0..<30 { mac.does(.scroll(at: point, dx: 0, dy: -12)) }
            mac.does(.scroll(at: point, dx: 0, dy: 3))    // a finger lifting
            mac.does(.key(code: 1, held: [.command], characters: "s"))
        }
        check("scrolling is one step, however long, and shortcuts are written as macOS does", scrolled.first == "Scrolled in Qx Mail" && scrolled.count == 2
              && scrolled.last == "Pressed ⌘S in Qx Mail", otherwise: scrolled.joined(separator: " | "))

        let apps = await notes(2) {
            mac.does(.appeared(StandInMac.mail, opened: false))    // where the user is anyway
            mac.press(.tab, held: [.command])
            mac.does(.appeared(StandInMac.web, opened: false))
            let page = StandInMac.place(StandInMac.web, window: "Qx Shop", page: "https://shop.example.com/orders")
            mac.click(mac.put(.link, "Orders", in: page))
        }
        check("going to another app is a step, by its name", apps == ["Switched to Qx Web", "Clicked “Orders” in Qx Web"], otherwise: apps.joined(separator: " | "))
        check("with the page, without what an address can give away", teaching.watcher.notes.steps.last?.place.page == "https://shop.example.com/orders")

        mac.appThere = StandInMac.web
        let silent = await notes(1) { mac.click(mac.put(.nothing)) }
        check("an app that doesn’t answer is still known by its window", silent == ["Clicked in Qx Web"], otherwise: silent.joined(separator: " | "))
        mac.appThere = StandInMac.mail

        // Sent at once, and its field emptied: what was typed is known all the same.
        let sent = await notes(2) {
            mac.focus("Search", id: 9)
            await mac.type("cats")
            mac.focus("Search", id: 9)
            mac.press(.returnKey)
        }
        check("a search sent at once keeps its words", sent == ["Typed in “Search”", "Pressed Return in Qx Mail"]
              && teaching.watcher.notes.texts.map(\.text) == ["cats"], otherwise: "\(sent) \(teaching.watcher.notes.texts.map { $0.text ?? "–" })")
        // Two messages in a chat: Return sends each, and empties the field.
        let chat = await notes(4) {
            for message in ["On my way", "5 minutes"] {
                mac.focus("Message", id: 12, lines: true)
                await mac.type(message)
                await snooze(0.2)
                mac.press(.returnKey)
                mac.focus("Message", id: 12, lines: true)
                await snooze(0.3)
            }
            mac.click(mac.put(nil))
        }
        check("each message sent in a chat is a text of its own", teaching.watcher.notes.texts.map(\.text) == ["On my way", "5 minutes"]
              && chat.prefix(4) == ["Typed in “Message”", "Pressed Return in Qx Mail", "Typed in “Message”", "Pressed Return in Qx Mail"],
              otherwise: "\(chat) \(teaching.watcher.notes.texts.map { $0.text ?? "–" })")
        // A command in a terminal, and the password it asks for.
        let commands = await notes(3) {
            mac.focus("shell", id: 13, holds: "qx % ", lines: true, isTerminal: true)
            await mac.type("sudo ls")
            await snooze(0.2)
            mac.press(.returnKey)
            mac.focus("shell", id: 13, holds: "qx % sudo ls\nPassword:", lines: true, isTerminal: true)
            await mac.type("hunter2", shows: false, pace: 0.08)
            mac.press(.returnKey)
            mac.focus("shell", id: 13, holds: "qx % sudo ls\nPassword:\nfile1", lines: true, isTerminal: true)
            mac.click(mac.put(nil))
        }
        check("in a terminal, a command is noted, and the password it asks for is not", teaching.watcher.notes.texts.map(\.text) == ["sudo ls"]
              && commands.first == "Typed in “shell”", otherwise: "\(commands) \(teaching.watcher.notes.texts.map { $0.text ?? "–" })")
        let odd = await notes(1) {
            mac.field = .nothing
            await mac.type("typed somewhere odd")
            mac.click(mac.put(nil))
        }
        check("where no app says what kind of field it was, the text isn’t kept, only that something was typed",
              odd.first == "Typed in Qx Mail" && teaching.watcher.notes.texts.map(\.text) == [nil], otherwise: odd.joined(separator: " | "))
        mac.composes = .returnSettles
        _ = await notes(1) {
            mac.focus("Note", id: 4)
            mac.does(.key(code: 0, held: [], characters: "n"))
            await snooze(0.1)
            mac.does(.key(code: 0, held: [], characters: "i"))
            mac.focus("Note", id: 4, holds: "日本")
            await snooze(0.5)
            mac.click(mac.put(nil))
        }
        check("with an input method, the text is what the field makes of the keys", teaching.watcher.notes.texts.map(\.text) == ["日本"],
              otherwise: "\(teaching.watcher.notes.texts.map { $0.text ?? "–" })")
        mac.composes = .no
        mac.field = .nothing
        teaching.cancel()
    }

    // MARK: What is never noted

    private func testWhatIsNeverNoted(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.offLimits.add(StandInMac.vault)
        state.startTeaching()

        // An app that is off limits.
        let vault = StandInMac.place(StandInMac.vault, window: "Qx Secrets")
        mac.does(.appeared(StandInMac.vault, opened: true))
        mac.front = StandInMac.vault
        mac.click(mac.put(.item, "Qx Bank", in: vault))
        mac.focus("Qx Search", id: 5, in: vault)
        await mac.type("bank")
        mac.does(.key(code: 8, held: [.command], characters: "c"))
        await snooze(0.5)
        check("nothing at all is noted in an off-limits app", teaching.stepCount == 0 && teaching.watcher.notes == TeachNotes(),
              otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))
        check("nor a picture held of it", await waitUntil(1) { teaching.watcher.pictureCount == 0 })
        check("and the bar says that Wingsuit looks away", teaching.lookingAway == .offLimits)
        // Its window with the keyboard, over another app that is in front.
        mac.front = StandInMac.mail
        await mac.type("panel")
        await snooze(0.4)
        check("nor when only a panel of it has the keyboard", teaching.watcher.notes == TeachNotes() && !teaching.watcher.isTyping,
              otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))

        // Its icon in the menu bar, which another process may show.
        let icon = mac.put(.menuBarIcon, "Qx Safe", in: TaughtPlace(app: "Qx Center", bundleID: "test.wingsuit.qxcenter"))
        mac.vaultIcon = icon
        mac.click(icon)
        await snooze(0.2)
        check("nor a click on its icon in the menu bar", teaching.watcher.notes == TeachNotes() && teaching.lookingAway == .offLimits,
              otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))
        mac.vaultIcon = nil

        // Back in another app, watching goes on.
        mac.does(.appeared(StandInMac.mail, opened: false))
        mac.click(mac.put(.button, "Qx New"))
        check("back in another app, it goes on", await waitUntil(1) { teaching.stepCount == 1 && teaching.lookingAway == nil },
              otherwise: "\(teaching.stepCount), \(String(describing: teaching.lookingAway))")

        // Password fields.
        mac.click(mac.put(nil, isSecure: true))
        mac.focus("Qx Password", id: 6, isSecure: true)
        await mac.type("hunter2", shows: false)
        await snooze(0.4)
        check("a password field and what is typed there leave no trace", teaching.watcher.notes.steps.count == 1 && teaching.watcher.notes.texts.isEmpty
              && !teaching.watcher.isTyping, otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))
        mac.press(.tab)
        await snooze(0.2)
        check("nor do the keys pressed there", teaching.watcher.notes.steps.count == 1)
        // Typed blind, in a field that doesn't say what it is.
        mac.focus("Qx Terminal", id: 7, holds: "Password:", lines: true)
        await mac.type("hunter2", shows: false, pace: 0.06)
        mac.press(.up)    // in the middle of it, only the field could say
        mac.click(mac.put(.button, "Qx Next"))
        check("a password typed blind isn’t noted either", await waitUntil(2) { teaching.watcher.notes.steps.count == 2 }
              && teaching.watcher.notes.texts.isEmpty, otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))

        // While macOS says that a password field is active.
        mac.isSecure = true
        check("while a password field is active, the bar says that Wingsuit looks away, without a key being pressed",
              await waitUntil(2) { teaching.lookingAway == .password })
        mac.click(mac.put(.button, "Qx Sign In"))
        mac.does(.key(code: 0, held: [], characters: "h"))
        await snooze(0.3)
        check("and nothing is noted, wherever it is", teaching.watcher.notes.steps.count == 2)
        mac.isSecure = false
        check("then it goes on", await waitUntil(2) { teaching.lookingAway == nil })

        // Wingsuit's own windows.
        mac.click(mac.put(.own))
        mac.field = .own
        await mac.type("hello")
        mac.press(.returnKey)
        await snooze(0.4)
        check("nothing is noted in Wingsuit’s own windows", teaching.watcher.notes.steps.count == 2 && teaching.lookingAway == nil,
              otherwise: teaching.watcher.notes.steps.map(TeachWording.line).joined(separator: " | "))
        mac.field = .nothing
        teaching.cancel()
        check("cancelled, everything is forgotten", !teaching.isActive && !mac.isWatched && teaching.watcher.notes == TeachNotes()
              && teaching.watcher.pictureCount == 0)
        state.offLimits.remove(StandInMac.vault.bundleID)
    }

    // MARK: Ending by itself

    private func testTeachingEndsByItself(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func post(_ name: Notification.Name) { state.presence.center.post(name: name, object: nil) }
        let asked = harness.teachMessages.count

        teaching.timeLimit = 0.7
        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        let timeUp = await waitUntil(3) { teaching.stage == .reviewing(why: TeachWording.timeIsUp) }
        check("after ten minutes it stops by itself, keeps what it noted, and says why", timeUp && !mac.isWatched && teaching.notes.steps.count == 1,
              otherwise: "\(teaching.stage)")
        check("and Claude isn’t asked before the user says so", harness.teachMessages.count == asked)
        check("nor is the keyboard taken from whatever they are typing in", teaching.panel?.isKey == false)
        teaching.cancel()
        state.startTeaching()
        check("with nothing noted, it just goes", await waitUntil(3) { !teaching.isActive && !mac.isWatched })
        teaching.timeLimit = TeachLimits.seconds

        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        post(PresenceWatcher.lockedNotification)
        let locked = await waitUntil(2) { teaching.stage == .reviewing(why: Absence.locked.whyTeachingStopped) }
        check("it stops when the Mac locks, and what it noted waits", locked && !mac.isWatched && teaching.notes.steps.count == 1, otherwise: "\(teaching.stage)")
        post(PresenceWatcher.unlockedNotification)
        teaching.cancel()
        state.startTeaching()
        post(NSWorkspace.willSleepNotification)
        check("asleep with nothing noted, it just goes", await waitUntil(2) { !teaching.isActive })
        post(NSWorkspace.didWakeNotification)

        state.startTeaching()
        let button = mac.put(.button, "Qx Next")
        for _ in 0..<(TeachLimits.steps + 20) { mac.click(button) }
        let full = await waitUntil(4) { teaching.stage == .reviewing(why: TeachWording.isFull) }
        check("a very long task ends at \(TeachLimits.steps) steps", full && teaching.notes.steps.count == TeachLimits.steps,
              otherwise: "\(teaching.stage): \(teaching.notes.steps.count)")
        teaching.cancel()

        // Done, with nothing but a password typed.
        state.startTeaching()
        mac.focus("Qx Terminal", id: 8, holds: "Password:", lines: true)
        await mac.type("hu", shows: false, pace: 0.01)
        teaching.finishWatching()
        await snooze(0.8)
        check("Done with nothing worth noting goes on watching", teaching.isWatching && mac.isWatched && teaching.stepCount == 0, otherwise: "\(teaching.stage)")
        mac.field = .nothing
        teaching.cancel()
    }

    // MARK: Esc

    private func testEscWhileTeaching(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        /// Esc as the app hears it from anywhere.
        func escape() -> Bool { teaching.escapePressed() }

        state.startTeaching()
        check("Esc cancels at once while there is nothing to lose", escape() && !teaching.isActive)
        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        teaching.escapeWait = 0.4
        mac.press(.escape)
        let first = escape()
        check("with steps noted, the first Esc only says that a second one cancels, as the task can need the key",
              first && teaching.isWatching && teaching.escapeCancels && mac.isWatched)
        check("and is a step of the task", await waitUntil(1) { teaching.lastStep == "Pressed Esc in Qx Mail" }, otherwise: teaching.lastStep)
        check("after a moment, that is over", await waitUntil(1) { !teaching.escapeCancels })
        _ = escape()
        check("pressed twice, it cancels", escape() && !teaching.isActive && teaching.watcher.notes == TeachNotes())

        // The request is there to look over: Esc in another app has nothing to do with it.
        await teach(harness, mac)
        _ = await waitUntil(10) { teaching.stage == .written }
        check("the second Esc counts in the cards too", teaching.escapePressed() && teaching.stage == .written && teaching.escapePressed()
              && !teaching.isActive, otherwise: "\(teaching.stage)")
        teaching.escapeWait = 3
    }

    // MARK: Claude can't

    private func testClaudeCannotWriteItUp(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func isFailed() -> Bool { if case .failed = teaching.stage { return true } else { return false } }
        func reason() -> String { if case .failed(let reason) = teaching.stage { return reason } else { return "\(teaching.stage)" } }

        harness.setTeachScript([["error": "You've hit your session limit · resets 3:45pm"]])
        await teach(harness, mac)
        let failed = await waitUntil(15, isFailed)
        check("when Claude can’t, the bar says why, and what was noted is still there",
              failed && reason().contains("usage limit") && teaching.notes.steps.count == 1 && teaching.watcher.pictureCount == 1, otherwise: reason())
        harness.setTeachScript([["say": "I would rather not"], ["result": "..."]])
        teaching.write()
        _ = await waitUntil(15, isFailed)
        check("an answer with no request in it is no request", isFailed() && reason().contains("didn’t write"), otherwise: reason())
        harness.setTeachScript([["say": "<name>Unclear</name>\nI can’t tell what the task is. Could you show me once more?"]])
        teaching.write()
        _ = await waitUntil(3) { teaching.stage == .writing }
        _ = await waitUntil(15, isFailed)
        check("nor is a question, which the user gets to read", isFailed() && reason().contains("Could you show me once more?") && teaching.request.isEmpty
              && teaching.notes.steps.count == 1, otherwise: reason())
        harness.setTeachScript([["exit": 3, "stderr": "Something broke"]])
        teaching.write()
        _ = await waitUntil(15, isFailed)
        check("nor is a Claude Code that breaks down", isFailed() && reason().contains("Something broke"), otherwise: reason())
        harness.setTeachScript(nil)
        teaching.write()
        check("Try Again writes it from the same notes", await waitUntil(15) { teaching.stage == .written }
              && harness.teachMessages.last?.text.contains("Qx New") == true, otherwise: "\(teaching.stage)")
        // Not what the user meant: once more, unless they have changed it already.
        var written = harness.teachMessages.count
        teaching.request += " And more."
        teaching.write()
        check("a request the user has changed isn’t written over", !teaching.canWriteAgain && teaching.stage == .written && harness.teachMessages.count == written)
        teaching.request.removeLast(" And more.".count)
        check("one as Claude wrote it can be written once more", teaching.canWriteAgain)
        teaching.write()
        _ = await waitUntil(15) { teaching.stage == .written && harness.teachMessages.count > written }
        written = harness.teachMessages.count - written
        check("from the same notes", written == 1 && teaching.stage == .written && harness.teachMessages.last?.text.contains("Qx New") == true, otherwise: "\(written), \(teaching.stage)")
        // If that comes to nothing, or isn't wanted after all, the one there was is still there.
        let there = teaching.request
        harness.setTeachScript([["error": "API Error: Connection error."]])
        teaching.write()
        _ = await waitUntil(3) { teaching.stage == .writing }
        check("when it can’t be written again, the one there was stays, and the card says why", await waitUntil(15) { teaching.stage == .written } && teaching.request == there
              && teaching.name == "Taught task" && teaching.canWriteAgain,
              otherwise: "\(teaching.stage), \(teaching.problem ?? "no problem")")
        await snooze(0.3)    // the card is there by now
        check("and says so for as long as the card shows it", teaching.problem?.contains("internet connection") == true, otherwise: teaching.problem ?? "no problem")
        harness.setTeachScript([["sleep": 20]])
        teaching.write()
        let isWriting = teaching.stage == .writing
        teaching.cancelWriting()
        check("Cancel goes back to it as well", isWriting && teaching.stage == .written && teaching.request == there && teaching.problem == nil, otherwise: "\(teaching.stage)")
        teaching.cancel()

        // Too slow.
        teaching.writer.timeLimit = 0.8
        harness.setTeachScript([["sleep": 20]])
        await teach(harness, mac)
        check("one that takes too long isn’t waited for", await waitUntil(8, isFailed) && reason().contains("too long"), otherwise: reason())
        // Without a connection, Claude Code tries again by itself. The bar says so, as the chat does, and what it was in the end.
        teaching.writer.timeLimit = 2.5
        harness.setTeachScript([["retry": "unknown"], ["sleep": 20]])
        teaching.write()
        check("without a connection, the bar says so", await waitUntil(6) { teaching.retrying == "No connection. Trying again…" && teaching.stage == .writing },
              otherwise: teaching.retrying ?? "nothing")
        check("and why it was given up in the end", await waitUntil(8, isFailed) && reason().contains("internet connection"), otherwise: reason())
        harness.setTeachScript([["retry": "unknown"], ["sleep": 0.4], ["say": "<name>A</name><request>Open Mail</request>"], ["sleep": 0.6]])
        teaching.writer.timeLimit = 120
        teaching.write()
        var said: [String?] = []
        _ = await waitUntil(15) {
            if said.last != teaching.retrying { said.append(teaching.retrying) }
            return teaching.stage == .written
        }
        check("and once it goes on, no longer", said == [nil, "No connection. Trying again…", nil] || said == ["No connection. Trying again…", nil], otherwise: "\(said)")
        teaching.cancel()
        teaching.writer.timeLimit = 0.5
        harness.setTeachScript([["sleep": 20]])
        await teach(harness, mac)
        _ = await waitUntil(8, isFailed)
        teaching.writer.timeLimit = 120
        // Cancelled while it writes: it ends, and its answer changes nothing.
        let before = harness.teachMessages.count
        teaching.write()
        _ = await waitUntil(8) { harness.teachMessages.count > before }
        let pid = pid_t(harness.teachMessages.last?.pid ?? 0)
        teaching.cancel()
        check("cancelled while Claude writes, that ends too", !teaching.isActive && pid > 0, "\(teaching.stage)")
        check("and its Claude Code with it", await waitUntil(6) { kill(pid, 0) != 0 })
        harness.setTeachScript(nil)

        // The model isn't to be had.
        harness.setRefusedModel("claude-sonnet-5-5")
        await teach(harness, mac)
        let fellBack = await waitUntil(25) { teaching.stage == .written }
        check("a model that Claude turns down makes way for another", fellBack && harness.teachMessages.last?.model == "claude-haiku-5-5",
              otherwise: "\(teaching.stage), \(harness.teachMessages.last?.model ?? "?")")
        harness.setRefusedModel(nil)
        teaching.cancel()

        // Signed out: the checklist says so, and the notes wait.
        harness.setTeachScript([["error": "Not logged in · Please run /login"]])
        await teach(harness, mac)
        _ = await waitUntil(15, isFailed)
        check("signed out, Wingsuit knows, and the notes wait", isFailed() && !state.setup.isReady && teaching.notes.steps.count == 1, otherwise: reason())
        harness.setTeachScript(nil)
        teaching.write()
        check("signed in again, Try Again goes on", await waitUntil(15) { teaching.stage == .written }, otherwise: "\(teaching.stage)")
        check("and Wingsuit is ready for other requests again", state.setup.isReady && !state.setup.signInRejected)

        // No room any more, or saved already.
        let request = teaching.request
        _ = state.savedRequests.add(name: "Twin", text: request, mode: "act")
        state.saveTaughtRequest()
        check("the same request isn’t saved twice, and the card says which it is", teaching.stage == .written
              && teaching.problem == TeachWording.alreadySaved("Twin"), otherwise: teaching.problem ?? "nothing")
        let savedBefore = state.savedRequests.items.count
        teaching.request = request + String(repeating: " and more", count: 1200)
        state.saveTaughtRequest()
        check("one that is too long isn’t saved without its end", teaching.stage == .written && state.savedRequests.items.count == savedBefore,
              otherwise: "\(teaching.stage), \(savedBefore) → \(state.savedRequests.items.count)")
        teaching.request = request
        state.savedRequests.setItemsForPreview((0..<SavedRequestList.limit).map { SavedRequest(name: "\($0)", text: "Request \($0)", mode: "act") })
        state.saveTaughtRequest()
        check("without room for it, it waits", teaching.stage == .written && teaching.problem == TeachWording.noRoom && teaching.request == request)
        teaching.cancel()
        var informed: [String] = []
        state.historyUI.inform = { title, _ in informed.append(title) }
        check("and without room, teaching doesn’t even begin", !state.startTeaching() && !teaching.isActive && informed.count == 1)
        state.savedRequests.setItemsForPreview([])
    }

    // MARK: One thing at a time

    private func testNothingElseBeginsWhileTeaching(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.hidePanel()
        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        let before = harness.received.count
        let calls = teaching.calls

        check("a request doesn’t start in the middle of what the user shows",
              !state.send(TestHarness.request("Do something", [["say": "Done"]]), mode: .act) && state.phase == .idle)
        check("and the bar calls attention to itself", teaching.calls == calls + 1)
        state.startVoice(from: .pressOnce)
        check("nor does listening", state.voiceState == .off)
        state.hotKeyDown()
        state.hotKeyUp()
        check("the shortcut neither talks nor opens the chat", state.voiceState == .off && !harness.panel.isVisible && !state.pushToTalkActive)
        state.askAboutSelection()
        state.askAboutArea()
        check("nor do Ask About an Area and the shortcut for selected text", !harness.panel.isVisible && !state.areaPicker.isShowing
              && !state.selectionReader.isReading)
        check("an update waits", !state.isIdleForUpdate(automatic: false))
        let wasOn = state.listensForWakeWord
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        check("“Hey Wingsuit” waits, and Settings says why", state.wakeListener.status == .paused(.teaching)
              && WakePause.teaching.line == "Paused while you teach Wingsuit.", otherwise: "\(state.wakeListener.status)")
        state.setListensForWakeWord(wasOn)
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Do something", [["say": "Done"]]), mode: .act)
        check("with the chat open, it says why nothing starts", state.hint?.text == TeachWording.watchingHint, otherwise: state.hint?.text ?? "no hint")
        await snooze(0.3)
        check("nothing reached Claude, and watching goes on", harness.received.count == before && teaching.isWatching && mac.isWatched)

        let menus = MenuController(app: state)
        func menu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            return menu
        }
        let titles = menu().items.map(\.title)
        check("the menu bar menu ends it too, from the top", Array(titles.prefix(2)) == [TeachWording.menuDone, TeachWording.menuCancel]
              && menu().items.first { $0.title == TeachWording.title }?.isEnabled == false, otherwise: titles.prefix(4).joined(separator: " | "))
        if let item = menu().items.first(where: { $0.title == TeachWording.menuCancel }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
        check("as it says", !teaching.isActive && !mac.isWatched)
        check("and afterwards it offers to begin again", menu().items.first { $0.title == TeachWording.title }?.isEnabled == true
              && menu().items.first?.title == "Show Wingsuit")
        state.setHint(nil)
        state.draft = ""

        // While Claude works, it is the other way round.
        _ = state.send(TestHarness.request("Work", [["say": "Working"], ["sleep": 20]]), mode: .act)
        _ = await waitUntil(8) { harness.lastAssistantText == "Working" }
        check("while Claude works, the user can’t begin to teach, and the chat says so",
              !state.startTeaching() && !teaching.isActive && harness.kinds.last == .note(TeachWording.busy), otherwise: harness.summary())
        state.stop()
        _ = await waitUntil(8) { state.phase == .idle }
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
    }

    // MARK: Ways to begin

    private func testWaysToBeginTeaching(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.showPanel(focus: false)
        var before = harness.received.count
        state.draft = "Watch me do this"
        state.submitDraft()
        check("“Watch me do this” begins at once, without asking Claude", teaching.isWatching && state.draft.isEmpty && state.phase == .idle
              && harness.received.count == before && !harness.panel.isVisible, otherwise: "\(teaching.stage)")
        teaching.cancel()
        check("cancelled, the chat is back as it was", await waitUntil(1) { harness.panel.isVisible } && state.items.isEmpty)
        _ = state.tray.add({ var picture = Attachment(kind: .selection); picture.text = "Something"; return picture }())
        check("with something attached, the words are for Claude", !state.startsTeaching(RequestWords("Watch me do this"), takesAttachments: true))
        state.tray.clear()

        // In other words: Claude has a tool for it.
        before = harness.received.count
        await turn(harness, "I’d like to show you how I file these", [["tool": "learn_task", "echo": true], ["say": "Go ahead."]], mode: .answer)
        check("asked in other words, Claude’s tool begins it, once Claude’s turn is over", await waitUntil(2) { teaching.isWatching }
              && harness.received.count == before + 1 && harness.toolResults.last?.isError == false
              && harness.toolResults.last?.text.contains("as soon as your turn is over") == true, otherwise: "\(teaching.stage); \(harness.summary())")
        teaching.cancel()
        await turn(harness, "Stop me", [["tool": "learn_task"], ["say": "Go"], ["sleep": 20]]) {
            Task {
                _ = await self.waitUntil(6) { harness.lastAssistantText == "Go" }
                state.stop()
            }
        }
        await snooze(0.3)
        check("but not if the user stopped Claude", !teaching.isActive && !teaching.beginsAfterTurn, otherwise: "\(teaching.stage)")
        state.savedRequests.setItemsForPreview((0..<SavedRequestList.limit).map { SavedRequest(name: "\($0)", text: "Request \($0)", mode: "act") })
        await turn(harness, "Show you", [["tool": "learn_task"], ["say": "No room."]])
        check("nor without room for the request, which Claude is told", !teaching.isActive && harness.toolResults.last?.isError == true
              && harness.toolResults.last?.text.contains("no room") == true, otherwise: harness.toolResults.last?.text ?? "nothing")
        state.savedRequests.setItemsForPreview([])
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }

        // Not set up: the checklist, as for any request.
        state.setup.override?.canControl = false
        state.setup.refreshPermissions()
        check("without Accessibility, nothing could be noted: the checklist says so instead",
              !state.startTeaching() && !teaching.isActive && harness.panel.isVisible && state.showsChecklist)
        state.setup.override?.canControl = true
        state.setup.refreshPermissions()
        _ = await waitUntil(3) { state.setup.isReady }
        state.finishSetup()

        // With the chat closed, the bar itself says that it is saved.
        state.hidePanel()
        await teach(harness, mac)
        _ = await waitUntil(12) { teaching.stage == .written }
        state.saveTaughtRequest()
        guard let saved = state.savedRequests.items.last else { return _ = check("it is saved", false) }
        check("with the chat closed, it stays closed, and the bar says that it is saved", teaching.stage == .saved(saved)
              && !harness.panel.isVisible && teaching.panel?.isVisible == true, otherwise: "\(teaching.stage)")
        check("without keeping the keyboard from the app the user is in", teaching.panel?.isKey == false && teaching.panel?.window.canBecomeKey == false)
        before = harness.received.count
        state.tryTaughtRequest()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("Try It Now runs it", harness.received.last?.contains("Do the task I showed you.") == true && !teaching.isActive
              && teaching.panel?.isVisible == false, otherwise: harness.received.last ?? "nothing")
        state.savedRequests.setItemsForPreview([])
        state.startNewConversation()

        // “Hey Wingsuit” works again as soon as it is saved: that bar makes way, as for the shortcut.
        state.hidePanel()
        let listener = state.wakeListener, voice = state.setup.override?.voice, opensBar = state.opensBarWhileTalking
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        state.setOpensBarWhileTalking(false)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        defer {
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.setOpensBarWhileTalking(opensBar)
            state.setup.override?.voice = voice ?? .allowed
            state.setup.refreshPermissions()
        }
        await teach(harness, mac)
        _ = await waitUntil(12) { teaching.stage == .written }
        let isPaused = !listener.isListening && listener.status == .paused(.teaching)
        state.saveTaughtRequest()
        check("while the bar says that it is saved, Wingsuit listens for “Hey Wingsuit” again", isPaused && listener.isListening && listener.status == .listening && teaching.panel?.isVisible == true,
              otherwise: "paused \(isPaused), then \(listener.status), \(teaching.stage)")
        listener.rehearse(hearing: "Hey Wingsuit")
        check("and said then, it takes the bar away and listens", await waitUntil(1) { state.voiceState == .listening } && !teaching.isActive && !harness.panel.isVisible, otherwise: "\(state.voiceState), \(teaching.stage)")
        state.savedRequests.setItemsForPreview([])
    }

    private func testTeachingFromSettings(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.hidePanel()
        state.settingsTabs.show(.general)
        let window = SettingsWindowController.makeWindow(app: state, view: SettingsView(app: state, recorder: ShortcutRecorder(app: state),
                                                                                       actions: SettingsActions()))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        var opened = 0
        let formerOpen = state.openSettings
        state.openSettings = { opened += 1 }
        defer {
            state.openSettings = formerOpen
            window.orderOut(nil)
        }
        state.startTeaching()
        check("begun in Settings, that window makes way", teaching.isWatching && !window.isVisible)
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        teaching.finishWatching()
        _ = await waitUntil(12) { teaching.stage == .written }
        state.saveTaughtRequest()
        check("and is back afterwards, at Saved, where the new request is", opened == 1 && state.settingsTabs.current == .saved
              && !teaching.isActive && state.savedRequests.items.count == 1 && !harness.panel.isVisible, otherwise: "\(teaching.stage), opened \(opened)")
        state.savedRequests.setItemsForPreview([])
    }

    // MARK: Where the bar is

    private func testTeachingBarPlace(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.hidePanel()
        state.startTeaching()
        _ = await waitUntil(2) { teaching.panel?.isVisible == true }
        guard let bar = teaching.panel else { return _ = check("there is a bar", false) }
        check("the bar and the cards have one width", bar.window.frame.width == TeachRootView.width(at: state.chatSize), "\(bar.window.frame.width)")
        state.showPanel(focus: false)
        await snooze(0.2)
        check("opened meanwhile, the chat makes room for it", harness.panel.isVisible && !harness.panel.window.frame.intersects(bar.window.frame),
              otherwise: "\(harness.panel.window.frame) over \(bar.window.frame)")
        state.hidePanel()

        // Dragged out of the way, it is there again the next time, also once Wingsuit has been opened anew.
        let before = bar.window.frame
        bar.userDragged(to: CGPoint(x: before.minX - 70, y: before.maxY + 50), pointer: CGPoint(x: before.midX, y: before.midY))
        bar.userFinishedDragging()
        let moved = bar.window.frame
        teaching.cancel()
        check("afterwards, the chat has its own place again", !harness.panel.isAside)
        for _ in 0..<2 {
            teaching.panel = nil
            state.startTeaching()
            _ = await waitUntil(2) { teaching.panel?.window.frame.height == moved.height }
            teaching.cancel()
        }
        let now = teaching.panel?.window.frame ?? .zero
        check("dragged aside, it stays there from one time to the next", abs(now.minX - moved.minX) < 1.5 && abs(now.maxY - moved.maxY) < 1.5 && moved.minX < before.minX,
              otherwise: "\(before) → \(moved) → \(now)")
        state.defaults.removeObject(forKey: "teachingBarHome")
        teaching.panel = nil
    }

    // MARK: Keys

    private func testKeysInTheTeachingCard(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func textViews(in view: NSView?) -> [NSTextView] {
            guard let view else { return [] }
            return ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap { textViews(in: $0) }
        }
        func post(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let window = teaching.panel?.window, let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: code) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            await snooze(0.25)
        }

        await teach(harness, mac, typing: "Qx words")
        guard SafeMode.leavesKeyboardAlone == false, let window = teaching.panel?.window else {
            teaching.cancel()
            return skip("keys in the cards", "this part of the test leaves the keyboard alone")
        }
        check("after Done, the card has the keyboard", await waitUntil(2) { window.isKeyWindow }, otherwise: "\(teaching.stage)")
        await post(NamedKey.returnKey.keyCode, "\r")
        check("Return is Continue", await waitUntil(12) { teaching.stage == .written }, otherwise: "\(teaching.stage)")
        check("and the card keeps the keyboard", window.isKeyWindow)

        _ = await waitUntil(2) { !textViews(in: window.contentView).isEmpty }
        guard let editor = textViews(in: window.contentView).first(where: { !$0.isFieldEditor }) else {
            teaching.cancel()
            return _ = check("the request can be edited", false)
        }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        await post(NamedKey.returnKey.keyCode, "\r")
        check("in the request, Return makes a new line, and saves nothing", teaching.stage == .written && teaching.request.hasSuffix("\n")
              && state.savedRequests.items.isEmpty, otherwise: "\(teaching.stage): \(teaching.request.suffix(10))")
        await post(0, "a", [.command])
        let all = editor.selectedRange()
        check("⌘A selects all of it, although Wingsuit has no Edit menu", all.length == (editor.string as NSString).length && all.length > 0,
              otherwise: "\(all)")
        await post(NamedKey.escape.keyCode, "\u{1b}")
        check("the first Esc asks for a second", teaching.stage == .written && teaching.escapeCancels, otherwise: "\(teaching.stage)")
        await post(NamedKey.escape.keyCode, "\u{1b}")
        check("which cancels", !teaching.isActive, otherwise: "\(teaching.stage)")

        // The user went on typing in another app while Claude wrote: the card doesn't take the keyboard back.
        await teach(harness, mac)
        window.resignKey()
        window.orderOut(nil)
        window.orderFrontRegardless()
        _ = await waitUntil(12) { teaching.stage == .written }
        await snooze(0.2)
        check("a request that comes while the user types elsewhere doesn’t take the keyboard", teaching.stage == .written && !window.isKeyWindow)
        teaching.cancel()
    }

    // MARK: History

    private func testTaughtInTheHistory(_ harness: TestHarness) async {
        let state = harness.state
        state.history.clear()
        state.history.add(.taught("Qx weekly mail", mode: "act"))
        let entry = state.history.entries.first
        check("the history says that it was taught, never what was done", entry?.text == "Qx weekly mail" && entry?.origin == .taught
              && entry?.actions.count == 1 && entry?.reply.isEmpty == true)
        guard let entry else { return }
        state.setHint(nil)
        check("Do Again says so when that saved request is gone", !state.doAgain(entry) && state.hint?.text == RedoWording.savedIsGone,
              otherwise: state.hint?.text ?? "no hint")
        _ = state.savedRequests.add(name: "Qx weekly mail", text: TestHarness.request("The weekly mail", [["say": "Sent."]]), mode: "act")
        let before = harness.received.count
        let again = state.doAgain(entry)
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("and runs it when it is there", again && harness.received.last?.contains("The weekly mail") == true, otherwise: harness.received.last ?? "nothing")
        state.setKeepsHistory(false)
        state.history.setOn(false)
        let kept = state.history.entries.count
        state.history.add(.taught("Another", mode: "act"))
        check("with the history off, nothing is kept", state.history.entries.count == kept)
        state.history.setOn(true)
        state.history.clear()
        state.savedRequests.setItemsForPreview([])
        state.startNewConversation()
    }

    // MARK: What macOS tells

    private func testTeachMonitorEvents() {
        let deadKeys = DeadKeys()
        func input(_ make: (CGEventSource?) -> CGEvent?, byWingsuit: Bool = false, _ change: (CGEvent) -> Void = { _ in }) -> TeachInput? {
            guard let event = make(CGEventSource(stateID: .privateState)) else { return nil }
            event.setIntegerValueField(.eventSourceUnixProcessID, value: byWingsuit ? Int64(getpid()) : 1)
            change(event)
            return NSEvent(cgEvent: event).flatMap { TeachMonitor.input(from: $0, deadKeys: deadKeys) }
        }
        let point = CGPoint(x: 310, y: 220)
        func mouse(_ type: CGEventType, _ button: CGMouseButton = .left) -> (CGEventSource?) -> CGEvent? {
            { CGEvent(mouseEventSource: $0, mouseType: type, mouseCursorPosition: point, mouseButton: button) }
        }
        var found: [String] = []
        if case .press(let at, .left, 1, let held)? = input(mouse(.leftMouseDown), { $0.setIntegerValueField(.mouseEventClickState, value: 1) }),
           at == point, held.isEmpty { found.append("click") }
        if case .press(_, .left, 2, [.shift, .command])? = input(mouse(.leftMouseDown), {
            $0.setIntegerValueField(.mouseEventClickState, value: 2)
            $0.flags = [.maskCommand, .maskShift]
        }) { found.append("double-click with keys") }
        if case .press(_, .right, _, [])? = input(mouse(.leftMouseDown), { $0.flags = .maskControl }) { found.append("Control-click") }
        if case .press(_, .right, _, _)? = input(mouse(.rightMouseDown, .right)) { found.append("right-click") }
        if case .release(_, .left)? = input(mouse(.leftMouseUp)) { found.append("release") }
        if case .drag(let at)? = input(mouse(.leftMouseDragged)), at == point { found.append("drag") }
        if case .key(1, [.command], "", false)? = input({ CGEvent(keyboardEventSource: $0, virtualKey: 1, keyDown: true) }, { $0.flags = .maskCommand }) {
            found.append("shortcut")
        }
        if case .key(36, [], _, false)? = input({ CGEvent(keyboardEventSource: $0, virtualKey: 36, keyDown: true) }) { found.append("Return") }
        if case .key(0, [], _, true)? = input({ CGEvent(keyboardEventSource: $0, virtualKey: 0, keyDown: true) }, {
            $0.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        }) { found.append("held down") }
        if case .move(let to)? = input(mouse(.mouseMoved)), to == point { found.append("move") }
        check("clicks, drags and keys are read as they are", found == ["click", "double-click with keys", "Control-click", "right-click", "release",
                                                                       "drag", "shortcut", "Return", "held down", "move"], otherwise: found.joined(separator: ", "))
        check("what Wingsuit does itself is not the user’s", input(mouse(.leftMouseDown), byWingsuit: true) == nil
              && input(mouse(.leftMouseDown), { $0.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker) }) == nil)
    }

    /// Only apps made with Electron are asked to describe their controls, and no code editors.
    private func testWhichAppsAreWoken() {
        func app(_ name: String, holds files: [String]) -> URL {
            let bundle = root.appendingPathComponent("\(name).app")
            for file in files {
                try? FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/\(file)"), withIntermediateDirectories: true)
            }
            return bundle
        }
        let electron = "Frameworks/Electron Framework.framework"
        check("only an app that keeps quiet about its controls is asked for them, and no code editor",
              ControlReader.describesOnlyWhenAsked(app("Chat", holds: [electron]))
                  && !ControlReader.describesOnlyWhenAsked(app("Editor", holds: [electron, "Resources/app/product.json"]))
                  && !ControlReader.describesOnlyWhenAsked(app("Plain", holds: ["Frameworks"])))
        check("an editor of that kind isn’t even asked what it is, as that alone changes it; a browser is, or it says nothing of its pages",
              ControlReader.isCodeEditor(app("Editor", holds: [])) && !ControlReader.isCodeEditor(app("Chat", holds: [])) && !ControlReader.isCodeEditor(app("Plain", holds: [])))
        check("Return only settles a word with the input methods that offer words", ["ja", "zh-Hans", "zh-Hant", "yue-Hant"].allSatisfy { ControlReader.composing(inLanguage: $0) == .returnSettles }
              && ["ko", "vi", "", "jam"].allSatisfy { ControlReader.composing(inLanguage: $0) == .returnGoesThrough })
        // Which apps a picture could show, by their windows.
        let lookupBefore = AppLookup.override
        var lookup = AppLookup.nothing
        lookup.windowsInFront = { [WindowFacts(windowID: 1, bundleID: nil, appName: "", processID: getpid(), frame: CGRect(x: 100, y: 100, width: 300, height: 200),
                                                  layer: 0)] }
        AppLookup.override = lookup
        defer { AppLookup.override = lookupBefore }
        // Which app is asked about a spot: the one whose window takes a press there, and never Wingsuit itself.
        func asks(_ point: CGPoint, offLimits: [String] = []) -> String {
            switch ControlReader.window(at: point, offLimits: offLimits) {
            case .own: return "own"
            case .offLimits: return "off limits"
            case .nothing: return "nothing"
            case .thing(let window): return window.app.bundleID ?? "?"
            }
        }
        let desktop = CGPoint(x: 900, y: 700)
        check("over one of Wingsuit’s own windows, nothing is asked, and on the desktop, the Finder is", asks(CGPoint(x: 150, y: 150)) == "own"
              && asks(desktop) == "com.apple.finder" && asks(desktop, offLimits: ["com.apple.finder"]) == "off limits",
              otherwise: "\(asks(CGPoint(x: 150, y: 150))), \(asks(desktop))")
        let mine = NSRunningApplication.current.bundleIdentifier.map { [$0] } ?? []
        check("a picture knows the apps with windows in it", TeachPicture.apps(in: CGRect(x: 350, y: 250, width: 400, height: 300)) == Set(mine)
              && TeachPicture.apps(in: CGRect(x: 500, y: 100, width: 400, height: 300)).isEmpty)
    }

    /// The part that asks through Accessibility, with real controls in a window of the test's own. An app may ask itself
    /// without any permission, so nothing else on the Mac is looked at.
    private func testReadingRealControls() async {
        let window = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 400, height: 460), styleMask: [.titled, .closable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Qx Practice"
        window.isReleasedWhenClosed = false
        window.level = .floating
        guard let content = window.contentView else { return }
        var top = 420.0
        func add(_ view: NSView, height: Double = 26) {
            view.frame = NSRect(x: 20, y: top - height, width: 240, height: height)
            top -= height + 10
            content.addSubview(view)
        }
        let save = NSButton(title: "Qx Save", target: nil, action: nil)
        let share = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil) ?? NSImage(), target: nil, action: nil)
        share.setAccessibilityLabel("Qx Share")
        let remember = NSButton(checkboxWithTitle: "Qx Remember", target: nil, action: nil)
        let size = NSPopUpButton()
        size.addItems(withTitles: ["Small", "Large"])
        size.setAccessibilityLabel("Qx Size")
        let words = NSTextField(labelWithString: "Qx Hello there")
        let subject = NSTextField(string: "my own words")
        subject.placeholderString = "Qx Subject"
        let label = NSTextField(labelWithString: "Qx To:")
        let to = NSTextField(string: "more words of mine")
        to.setAccessibilityTitleUIElement(label)
        let search = NSSearchField()
        search.placeholderString = "Qx Find"
        let password = NSSecureTextField(string: "hunter2")
        let scroll = NSTextView.scrollableTextView()
        let body = scroll.documentView as? NSTextView
        body?.setAccessibilityLabel("Qx Body")
        body?.string = "Dear all,"
        [save, share, remember, size, words, subject, label, to, search, password].forEach { add($0) }
        add(scroll, height: 60)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        await snooze(0.3)

        /// Here, on the main thread: about itself, an app answers where it asks, and its views can be looked for only there.
        func at(_ view: NSView, offLimits: [String] = [], asksItself: Bool = true) -> Seen<SeenControl> {
            let middle = window.convertToScreen(view.convert(view.bounds, to: nil))
            let point = Displays.globalPoint(fromAppKit: CGPoint(x: middle.minX + min(middle.width / 2, 40), y: middle.midY))
            return ControlReader(offLimits: offLimits, asksItself: asksItself).control(at: point, in: getpid())
        }
        func control(_ view: NSView) -> SeenControl? {
            if case .thing(let thing) = at(view) { return thing }
            return nil
        }
        guard let saved = control(save), saved.control != nil else {
            return skip("real controls", "macOS didn’t let the test ask its own window")
        }
        var wrong: [String] = []
        for (view, kind, name) in [(save, .button, "Qx Save"), (share, .button, "Qx Share"), (remember, .checkbox, "Qx Remember"), (size, .popUpMenu, "Qx Size"),
                                   (words, .text, "Qx Hello there"), (subject, .textField, "Qx Subject"), (to, .textField, "Qx To:"),
                                   (search, .searchField, "Qx Find"), (scroll, .textField, "Qx Body")] as [(NSView, TaughtControl.Kind, String)] {
            let found = control(view)?.control
            if found?.kind != kind || found?.name != name { wrong.append("\(kind) “\(name)”: \(found.map { "\($0.kind) “\($0.name)”" } ?? "nothing")") }
        }
        check("real controls are known by their kind and name, and never by what is typed in them", wrong.isEmpty, otherwise: wrong.joined(separator: " | "))
        let me = NSRunningApplication.current
        check("with the app and the window they are in", saved.place.window == "Qx Practice" && saved.place.bundleID == me.bundleIdentifier && saved.place.page.isEmpty,
              otherwise: "\(saved.place)")
        check("a real password field is known for one", control(password)?.isSecure == true)
        // That would end the app: SwiftUI's views can't be looked for away from the main thread.
        let elsewhere = await ControlReader.away { () -> [Bool] in
            let reader = ControlReader(offLimits: [])
            var own: [Bool] = []
            if case .own = reader.control(at: CGPoint(x: 300, y: 300), in: getpid()) { own.append(true) }
            if case .own = reader.field(again: nil, front: getpid(), among: AskedFields()) { own.append(true) }
            return own
        }
        check("otherwise, Wingsuit never asks itself, so its own windows can’t trip it up", !elsewhere.isEmpty && elsewhere[0], "\(elsewhere)")
        if let bundleID = me.bundleIdentifier, case .offLimits = at(save, offLimits: [bundleID]) {
            check("nothing is read from an app that is off limits", true)
        } else {
            check("nothing is read from an app that is off limits", false)
        }

        // Typing, in real fields.
        guard !SafeMode.leavesKeyboardAlone else { return skip("real fields", "this part of the test leaves the keyboard alone") }
        let asked = AskedFields()
        func field(again: Int? = nil) -> TaughtField? {
            if case .thing(let field) = ControlReader(offLimits: [], asksItself: true).field(again: again, front: getpid(), among: asked) { return field }
            return nil
        }
        window.makeKey()
        window.makeFirstResponder(subject)
        subject.currentEditor()?.selectedRange = NSRange(location: 2, length: 0)
        guard let typed = field() else { return _ = check("the field with the keyboard is found", false) }
        check("a real text field says what is in it, and where the caret is", typed.isText && !typed.holdsLines && !typed.isSecure && typed.value == "my own words"
              && typed.beforeCaret == "my" && typed.control?.name == "Qx Subject", otherwise: "\(typed)")
        check("asked twice, it is the same one", field()?.id == typed.id)
        window.makeFirstResponder(body)
        body?.setSelectedRange(NSRange(location: 9, length: 0))
        let several = field()
        check("so does one of several lines", several?.holdsLines == true && several?.value == "Dear all," && several?.beforeCaret == "Dear all," && several?.id != typed.id,
              otherwise: "\(String(describing: several))")
        subject.stringValue = "my own new words"
        let again = field(again: typed.id)
        check("one that has lost the keyboard can still be asked", again?.value == "my own new words" && again?.beforeCaret == nil && again?.id == typed.id,
              otherwise: "\(String(describing: again))")
        // A long one is read only around the caret.
        body?.string = String(repeating: "word ", count: 5000) + "the end"
        body?.setSelectedRange(NSRange(location: 25_007, length: 0))
        let long = field()
        check("a very long one tells only what is before the caret", long?.value == nil && long?.beforeCaret?.hasSuffix("word the end") == true && (long?.beforeCaret?.count ?? 99) <= 60,
              otherwise: "\(long?.value?.count ?? -1), \(long?.beforeCaret ?? "nothing")")
        window.makeFirstResponder(nil)
    }

    private func testDeadKeys() {
        let keys = DeadKeys()
        let letters = (0..<12).map { UInt16($0) }.filter { KeyboardLayout.character(forKeyCode: $0)?.count == 1 }
        let wrong = letters.filter { keys.characters(forKeyCode: $0, modifiers: 0) != KeyboardLayout.character(forKeyCode: $0) }
        check("keys type what the layout says", !letters.isEmpty && wrong.isEmpty, otherwise: "\(wrong)")
        // An accent waits for its letter.
        guard let e = (0...50).map({ UInt16($0) }).first(where: { DeadKeys().characters(forKeyCode: $0, modifiers: 0) == "e" }) else {
            return skip("accents", "this layout has no e")
        }
        for modifiers in [UInt32(0), UInt32(shiftKey >> 8), UInt32(optionKey >> 8)] {
            for code in (0...50).map({ UInt16($0) }) {
                let keys = DeadKeys()
                guard keys.characters(forKeyCode: code, modifiers: modifiers) == "", let made = keys.characters(forKeyCode: e, modifiers: 0),
                      made.count == 1, made != "e" else { continue }
                check("an accent and the letter after it are one character", made.folding(options: .diacriticInsensitive, locale: nil) == "e", made)
                return
            }
        }
        skip("accents", "this layout has no dead keys")
    }

    private func testTeachPictures() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        check("a picture shows what is around the spot, moved inside at the edge of the screen",
              TeachPicture.rect(around: CGPoint(x: 700, y: 400), in: bounds).contains(CGPoint(x: 700, y: 400))
                  && bounds.contains(TeachPicture.rect(around: CGPoint(x: 3, y: 899), in: bounds))
                  && TeachPicture.rect(around: CGPoint(x: -10, y: 50), in: CGRect(x: -1920, y: 0, width: 1920, height: 1080)).maxX <= 0)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 840, height: 540, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 840, height: 540))
        guard let image = context.makeImage(), let data = TeachPicture.jpeg(of: image, ringAt: CGPoint(x: 0.25, y: 0.25)),
              let source = CGImageSourceCreateWithData(data as CFData, nil), let made = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return _ = check("a small picture can be made", false)
        }
        let radius = made.width * 14 / Int(TeachPicture.area.width)
        let ring = Screenshot.color(of: made, atX: made.width / 4 + radius, y: made.height / 4)
        let middle = Screenshot.color(of: made, atX: made.width / 4, y: made.height / 4)
        check("it is small, with a red ring where the user clicked", made.width == TeachPicture.width && (ring?.red ?? 0) > 200 && (ring?.green ?? 255) < 140
              && (middle?.green ?? 0) > 230, otherwise: "\(made.width) wide, ring \(String(describing: ring)), middle \(String(describing: middle))")
    }

    private func testNothingTaughtInTheLog(_ harness: TestHarness) {
        guard !Log.isDebug else { return info("the log holds nothing of what was taught", "not looked at: debug logging is on") }
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let found = ["Qx ", "sam@example", "hunter2", "Taught task", "shop.example"].filter { log.contains($0) }
        check("the log says that Wingsuit was taught something, and nothing of what", found.isEmpty && log.contains("Teaching: watching"),
              otherwise: found.joined(separator: ", "))
    }
}
