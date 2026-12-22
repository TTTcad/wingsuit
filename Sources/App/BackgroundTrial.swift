#if DEBUG
import AppKit
import SwiftUI
import WebKit

// Trying the background for real, between two processes. Only in debug builds, and only by hand or for the live tests:
//
//     Wingsuit --try-background [--pictures]
//
// works the way Claude does, through the router and macOS's Accessibility, in the windows of a second copy that it starts:
//
//     Wingsuit --background-window <folder>
//
// After each step it looks at what those windows wrote down themselves, and it prints what worked. It can reach no other
// app: it is told that there is none. It uses its own files and log, sends no event but to that second copy, and takes
// pictures only of that copy's windows, and only with --pictures. It needs the Accessibility permission, and for pictures
// that for the screen, and never makes macOS ask for either: without them it says so, shows nothing and ends with 77.

@MainActor
enum BackgroundTrial {
    /// Runs as one of the two, if that is what this process was started for. Then it never returns.
    static func runIfAsked(_ arguments: [String]) {
        if let index = arguments.firstIndex(of: "--background-window"), index + 1 < arguments.count { TrialWindows.run(arguments[index + 1]) }
        guard arguments.contains("--try-background") else { return }
        func end(_ why: String, _ status: Int32) -> Never {
            print(why)
            exit(status)
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wingsuit-try-background-\(getpid())", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { end("No folder could be made for it.", 74) }
        AppPaths.testRoot = folder
        SafeMode.isOn = true
        let takesPictures = arguments.contains("--pictures")
        guard AXIsProcessTrusted() else { end("Nothing was tried: Accessibility isn't allowed for whoever started this, in System Settings › Privacy & Security.", 77) }
        guard !takesPictures || CGPreflightScreenCaptureAccess() else { end("Nothing was tried: Screen & System Audio Recording isn't allowed for whoever started this.", 77) }
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let trial = Trial(folder, takesPictures: takesPictures)
        Task {
            let status = await trial.run()
            trial.end()
            exit(status)
        }
        // Should anything hang, it is over all the same.
        DispatchQueue.global().asyncAfter(deadline: .now() + 240) { _exit(75) }
        application.run()
        exit(70)
    }
}

// MARK: - The one that works like Claude

@MainActor
private final class Trial {
    private let folder: URL
    private let takesPictures: Bool
    private let windows = Process()
    private let leash = Pipe()
    private let router: ToolRouter
    private let input = InputController()
    private let capturer = ScreenCapturer()
    /// Under an identifier of its own: Claude never works in Wingsuit's own windows, which these are, in a way.
    private var app = MenuApp(processID: 0, name: "Background Trial", bundleID: "test.wingsuit.background-trial")
    private var hasFailed = false
    private var count = (worked: 0, all: 0)
    /// Whatever went anywhere but to the second copy. There must be nothing.
    private var strays: [String] = []
    private var last = BackgroundReply(.failure(""))
    private var pictures = 0

    init(_ folder: URL, takesPictures: Bool) {
        self.folder = folder
        self.takesPictures = takesPictures
        router = ToolRouter(capturer: capturer, input: input, overlay: OverlayController())
    }

    /// The second copy goes once its input ends.
    func end() { try? leash.fileHandleForWriting.close() }

    func run() async -> Int32 {
        windows.executableURL = Bundle.main.executableURL
        windows.arguments = ["--background-window", folder.path]
        windows.standardInput = leash
        do { try windows.run() } catch {
            print("The window to work in could not be started: \(error.localizedDescription)")
            return 74
        }
        guard await reaches(10, { $0["log"] != nil }) else {
            print("The window to work in never came up.")
            return 74
        }
        app.processID = windows.processIdentifier
        setUp()

        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pointer = NSEvent.mouseLocation
        router.beginTurn(mode: .act, ask: .never)
        // Nobody should be at the Mac meanwhile. If somebody is, whatever they go to is theirs.
        router.background.front.moves.count = .live
        await tryAppKit()
        await tryDialogsAndMenus()
        await tryKeys()
        await tryTwoWindows()
        await trySwiftUI()
        await tryPage()
        await tryStayingBehind(front)
        router.endTurn()

        report("the app in front stayed the same", NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "")
        report("the pointer stayed where it was", NSEvent.mouseLocation == pointer, "")
        report("nothing went anywhere else", strays.isEmpty, strays.joined(separator: ", "))
        print("\(count.worked) of \(count.all) worked." + (takesPictures ? " The pictures are in \(folder.path)" : ""))
        return hasFailed ? 1 : 0
    }

    /// The real thing, but for the one app alone.
    private func setUp() {
        let app = app
        // A picture of the whole screen is never taken, nor anything sent to it, should something try.
        capturer.pictureForTesting = Self.blank
        input.recorder = { [weak self] event in self?.strays.append("event \(event.type.rawValue) for the whole Mac") }
        router.offLimitsApps = { [] }
        router.requestApproval = { [weak self] _ in
            self?.strays.append("a question")
            return .denied
        }
        let live = MenuHooks.live
        router.menuHooks = MenuHooks(appInFront: live.appInFront, app: { OffLimits.namesMatch($0, app.name) ? app : nil },
                                     bringForward: { [weak self] _ in self?.strays.append("an app to the front") }, menus: { _ in live.menus(app) })
        var hooks = BackgroundHooks.live
        hooks.open = { [weak self] name in
            self?.strays.append("opening \(name)")
            return false
        }
        hooks.openPage = { [weak self] _ in
            self?.strays.append("opening a page")
            return nil
        }
        hooks.runningApps = { [app] }
        hooks.isRunning = { [weak self] _ in self?.windows.isRunning ?? false }
        hooks.interface = { _ in AppInterface.live(app.processID) }
        hooks.post = { [weak self] event, processID in
            guard processID == app.processID else { return self?.strays.append("an event for another app") ?? () }
            event.postToPid(processID)
        }
        let takesPictures = takesPictures
        hooks.picture = { asked, window, others, capturer in
            guard takesPictures, asked == app else { throw CaptureError.failed("this trial takes none") }
            return try await LiveWindowPicture.take(of: window, in: app, besides: others, capturer)
        }
        router.backgroundHooks = hooks
    }

    private static var blank: CGImage? {
        CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }

    // MARK: Steps

    @discardableResult
    private func call(_ tool: String, _ arguments: JSONValue) async -> BackgroundReply {
        let result = await router.call(name: tool, arguments: arguments)
        last = BackgroundReply(result)
        for case .image(let data, _) in result.content {
            guard takesPictures, let picture = Data(base64Encoded: data) else { continue }
            pictures += 1
            try? picture.write(to: folder.appendingPathComponent(String(format: "%02d-%@.jpg", pictures, tool)))
        }
        return last
    }

    /// Works a control by what the last whole list called it.
    private func click(_ list: BackgroundReply, _ control: String, _ more: [String: JSONValue] = [:]) async {
        await call("click", .object(more.merging(["control": .int(list.number(control))]) { $1 }))
    }

    private func report(_ what: String, _ worked: Bool, _ why: @autoclosure () -> String) {
        count.all += 1
        if worked { count.worked += 1 } else { hasFailed = true }
        print((worked ? "works   " : "FAILS   ") + what + (worked ? "" : "\n          " + why().replacingOccurrences(of: "\n", with: "\n          ")))
    }

    /// What the windows last wrote down about themselves.
    private var state: [String: JSONValue] {
        (try? Data(contentsOf: folder.appendingPathComponent(TrialWindows.stateFile))).flatMap { try? JSONValue.parse($0) }?.objectValue ?? [:]
    }

    private func reaches(_ seconds: Double, _ isSo: ([String: JSONValue]) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if isSo(state) { return true }
            guard Date() < deadline else { return false }
            await snooze(0.05)
        }
    }

    /// Reports whether the windows say that a step has come about.
    private func expect(_ what: String, _ isSo: ([String: JSONValue]) -> Bool) async {
        let worked = await reaches(2, isSo)
        let now = state
        report(what, worked, "Claude was told: \(last.text.prefix(500))\nThe windows say: \(now.sorted { $0.key < $1.key }.map { "\($0.key) = \(String(decoding: $0.value.serialized(), as: UTF8.self))" }.joined(separator: ", "))")
    }

    // MARK: What is tried

    private func tryAppKit() async {
        let began = Date()
        let list = await call("use_app", ["app": .string(app.name), "window": "Real AppKit"])
        report("reading a window of AppKit's, in \(Int(Date().timeIntervalSince(began) * 1000)) ms", !list.isError && list.number("button “Save”") > 0 && !list.text.contains("secret"), list.text)
        if takesPictures { report("a picture of that window alone, while it is behind the others", list.hasPicture, list.text) }
        await click(list, "button “Save”")
        await expect("pressing a button") { $0["log"]?.arrayValue?.contains("Save") == true }
        await click(list, "checkbox “Tick”")
        await expect("a checkbox") { $0["tick"] == true }
        await click(list, "text field “Your name”")
        await call("type_text", ["text": " é 🎉", "press_enter": true])
        await expect("typing into a field, at its end") { $0["field"] == "hello world é 🎉" }
        await expect("Return in it") { $0["log"]?.arrayValue?.contains("field entered") == true }
        await click(list, "text area")
        await call("type_text", ["text": "\nThe end"])
        await expect("typing into a longer text") { $0["text"]?.stringValue?.hasSuffix("Line 80\nThe end") == true }
        let before = state["scrolled"]?.doubleValue ?? 0
        await call("scroll", ["control": .int(list.number("text area")), "direction": "up", "amount": 5])
        await expect("scrolling it") { abs(($0["scrolled"]?.doubleValue ?? before) - before) > 50 }
        await click(list, "row “Name 1, Kind 1”")
        await click(list, "row “Name 3, Kind 3”", ["modifiers": ["cmd"]])
        await expect("selecting rows") { $0["rows"] == [1, 3] }
        await click(list, "tab “Second”")
        await expect("a tab") { $0["tab"] == "Second" }
        await call("choose_menu", ["control": .int(list.number("pop-up menu")), "path": ["Medium"]])
        await expect("choosing from a pop-up menu") { $0["size"] == "Medium" }
        await click(list, "password field")
        report("a password field is left alone", last.isError && state["password"] == "secret", last.text)
        if takesPictures, let mapping = router.background.place?.mapping, let frame = router.background.place?.window?.frame {
            // The middle of the Save button, from the top left of the window.
            let spot = mapping.imagePoint(screenX: Double(frame.minX) + 65, screenY: Double(frame.maxY) - 455)
            let presses = state["log"]?.arrayValue?.filter { $0 == "Save" }.count ?? 0
            await call("click", ["x": .double(spot.x), "y": .double(spot.y)])
            await expect("clicking by a place in the picture") { ($0["log"]?.arrayValue?.filter { $0 == "Save" }.count ?? 0) > presses }
        }
    }

    private func tryDialogsAndMenus() async {
        var list = await call("use_app", ["app": .string(app.name), "window": "Real AppKit"])
        await click(list, "button “Dialog…”")
        report("a dialog is noticed, and is all that is listed", last.text.contains("button “Send Now”") && !last.text.contains("button “Save”"), last.text)
        await call("press_key", ["keys": "escape"])
        await expect("Esc closes it") { $0["dialog"] == false && $0["log"]?.arrayValue?.contains("Cancel") == true }
        await call("press_key", ["keys": "cmd+s"])
        await expect("a shortcut, by its menu item") { $0["menu"]?.arrayValue?.contains("Keep") == true }
        await call("choose_menu", ["path": ["File", "Mark"]])
        await expect("an item of the menus") { $0["menu"]?.arrayValue?.contains("Mark") == true }
        await call("press_key", ["keys": "cmd+c"])
        report("⌘C is left alone, as the clipboard is the user's", last.isError, last.text)
        await call("press_key", ["keys": "cmd+n"])
        report("a new window is followed", last.text.contains("A new window came up, “Another”"), last.text)
        list = await call("use_app", ["app": .string(app.name), "window": "Real AppKit"])
        report("and left again", list.text.contains("“Real AppKit”"), list.text)
    }

    /// Keys and the wheel, sent to the app alone. Whether an app takes them while it isn't in front is up to it.
    private func tryKeys() async {
        let list = await call("use_app", ["app": .string(app.name), "window": "Keys Only"])
        report("a window that says nothing about what is in it", !list.isError, list.text)
        await call("press_key", ["keys": "down"])
        await expect("a key sent to the app alone") { $0["keys"]?.stringValue?.isEmpty == false }
        await call("press_key", ["keys": "x"])
        await expect("a letter sent to the app alone") { $0["keys"]?.stringValue?.contains("x") == true }
        guard takesPictures, let mapping = router.background.place?.mapping else { return }
        await call("scroll", ["x": .int(mapping.imageWidth / 2), "y": .int(mapping.imageHeight / 2), "direction": "down", "amount": 3])
        await expect("the wheel, turned for the app alone") { ($0["wheel"]?.doubleValue ?? 0) != 0 }
    }

    /// An app hands keys and menus to whichever of its windows is in use there. Each of these notes what it got.
    private func tryTwoWindows() async {
        for (ours, other) in [("Draft One", "Draft Two"), ("Draft Two", "Draft One")] {
            let list = await call("use_app", ["app": .string(app.name), "window": .string(ours)])
            await click(list, "text area")
            let theirs = state[other]?.stringValue
            await call("press_key", ["keys": "x"])
            await expect("a key goes to “\(ours)” and not to the other window") { $0[ours]?.stringValue?.hasSuffix("x") == true && $0[other]?.stringValue == theirs }
            await call("choose_menu", ["path": ["File", "Mark Uppermost"]])
            await expect("and so does what is chosen from the menus") { $0["marked"]?.arrayValue?.last?.stringValue == ours }
        }
        // An item like most in Edit and Format looks for the window with the keyboard. In an app that isn't in front, none has it.
        await call("choose_menu", ["path": ["File", "Mark Window"]])
        report("an item that only works in front is said to be dimmed", last.isError && last.text.contains("is dimmed right now"), last.text)
        // A button that puts up a menu of its own: it says nothing of that beforehand.
        let list = last.number("button “More…”") > 0 ? last : await call("screenshot", [:])
        await click(list, "button “More…”")
        report("a menu that a button turns out to open is closed again", last.text.contains("which opened a menu"), last.text)
        await snooze(0.3)
        report("so none lies on the screen", BackgroundHooks.live.openMenus(app.processID).isEmpty, "\(BackgroundHooks.live.openMenus(app.processID))")
        await call("choose_menu", ["control": .int(list.number("button “More…”")), "path": ["Green"]])
        await expect("and it can be chosen from") { $0["menu"]?.arrayValue?.contains("Green") == true }
    }

    private func trySwiftUI() async {
        _ = await call("use_app", ["app": .string(app.name), "window": "Real SwiftUI"])
        await snooze(0.5)    // it begins to say what is in it once it has been asked
        let list = await call("screenshot", [:])
        report("reading a window of SwiftUI's", list.number("button “Press here”") > 0, list.text)
        await click(list, "button “Press here”")
        await expect("a SwiftUI button") { $0["swift log"] == ["pressed"] }
        await click(list, "switch “A switch”")
        await expect("a SwiftUI switch") { $0["swift switch"] == true }
        await click(list, "text field “Name”", ["clicks": 3])
        await call("type_text", ["text": "Zoë"])
        await expect("a SwiftUI field") { $0["swift name"] == "Zoë" }
        await click(list, "row “Item 1”")
        await expect("a row of a SwiftUI list") { $0["swift row"] == 1 }
        await call("choose_menu", ["control": .int(list.number("pop-up menu “Pick”")), "path": ["Two"]])
        await expect("a SwiftUI picker") { $0["swift pick"] == 2 }
    }

    /// A page as Safari shows them. It is drawn by a process of its own.
    private func tryPage() async {
        _ = await call("use_app", ["app": .string(app.name), "window": "A Page"])
        var list = last
        for _ in 0..<10 where list.number("button “Go”") < 0 {
            await snooze(0.3)
            list = await call("screenshot", [:])
        }
        report("reading a web page", list.number("button “Go”") > 0, list.text)
        await click(list, "button “Go”")
        await expect("a button on a page") { $0["page"]?["go"] == 1 }
        await click(list, "text field “City”")
        await call("type_text", ["text": "Oslo"])
        await expect("a field on a page") { $0["page"]?["city"] == "Oslo" }
        await click(list, "text area “Message”")
        await call("type_text", ["text": "Hello there"])
        await expect("a longer text on a page") { $0["page"]?["message"] == "Hello there" }
        await click(list, "checkbox “Agree”")
        await expect("a checkbox on a page") { $0["page"]?["agree"] == true }
        await call("choose_menu", ["control": .int(list.number("pop-up menu “Colour”")), "path": ["Blue"]])
        await expect("a pop-up menu on a page") { $0["page"]?["colour"] == "blue" }
        if let some = ["link “Down here”", "text area “Message”"].first(where: { list.number($0) > 0 }) {
            await call("scroll", ["control": .int(list.number(some)), "direction": "down", "amount": 5])
            await expect("scrolling a page") { ($0["page"]?["scrolled"]?.doubleValue ?? 0) > 20 }
        }
    }

    /// An app that comes to the front by itself goes back.
    private func tryStayingBehind(_ front: pid_t?) async {
        let list = await call("use_app", ["app": .string(app.name), "window": "Real AppKit"])
        report("the window never had the keyboard, and its app was never in front", state["came forward"] == 0 && state["had keyboard"] == false, "\(state)")
        await click(list, "button “Come Forward”")
        let isBack = await reaches(2.5) { _ in NSWorkspace.shared.frontmostApplication?.processIdentifier == front }
        await snooze(0.4)
        report("an app that comes forward is put back", isBack && NSWorkspace.shared.frontmostApplication?.processIdentifier == front, last.text)
        // macOS may not have let it come forward at all. Then this proves nothing.
        print("          It came forward \(state["came forward"]?.intValue ?? 0) times.")
    }
}

// MARK: - The one that is worked in

@MainActor
private final class TrialWindows: NSObject, NSApplicationDelegate {
    static let stateFile = "windows.json"

    static func run(_ folder: String) -> Never {
        // It is gone as soon as the one that started it is, and after a few minutes at the latest.
        DispatchQueue.global().async {
            while !FileHandle.standardInput.availableData.isEmpty {}
            _exit(0)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 300) { _exit(75) }
        AppPaths.testRoot = URL(fileURLWithPath: folder)
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true, "NSQuitAlwaysKeepsWindows": false])
        let application = NSApplication.shared
        let delegate = TrialWindows(URL(fileURLWithPath: folder).appendingPathComponent(stateFile))
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
        exit(0)
    }

    private let file: URL
    private let controls = RealControls(isShown: true)
    private var windows: [NSWindow] = []
    private let keys = KeysOnly(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    private let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 420))
    private var pageState: JSONValue = .null
    private var chosen: [String] = []
    private var drafts: [Draft] = []
    private var cameForward = 0
    private var hadKeyboard = false
    private var written = Data()

    init(_ file: URL) {
        self.file = file
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenus()
        page.loadHTMLString("""
            <!DOCTYPE html><html lang="en"><title>A Page</title><body style="font: 15px system-ui; padding: 20px">
            <p><button onclick="go = (window.go || 0) + 1; window.go = go">Go</button> <label>City <input id="city"></label></p>
            <p><label>Message<br><textarea id="message" rows="4" cols="40"></textarea></label></p>
            <p><label><input type="checkbox" id="agree"> Agree</label>
               <label>Colour <select id="colour"><option value="red">Red</option><option value="blue">Blue</option></select></label></p>
            <div style="height: 900px"></div><p><a href="#top">Down here</a></p></body></html>
            """, baseURL: nil)
        drafts = ["Draft One", "Draft Two"].map { Draft($0, chose: { [weak self] in self?.chosen.append($0) }) }
        windows = [controls.makeAppKitWindow(), controls.makeSwiftUIWindow(), make("Keys Only", keys), make("A Page", page)] + drafts
        windows[2].initialFirstResponder = keys
        for (index, window) in windows.enumerated() {
            window.setFrameOrigin(NSPoint(x: 120 + 40 * index, y: 120 + 30 * index))
            // Behind whatever the user has open: that is where it has to work.
            window.orderBack(nil)
        }
        windows[2].makeFirstResponder(keys)
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.write() } }
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.askPage() } }
    }

    func applicationDidBecomeActive(_ notification: Notification) { cameForward += 1 }

    private func make(_ title: String, _ content: NSView) -> NSWindow {
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.contentView = content
        return window
    }

    private func makeMenus() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [(title: String, key: String, action: Selector?)]) {
            let menu = NSMenu(title: title)
            for item in items {
                let entry = NSMenuItem(title: item.title, action: item.action, keyEquivalent: item.key)
                if [#selector(chose(_:)), #selector(another(_:)), #selector(markUppermost(_:))].contains(item.action) { entry.target = self }
                menu.addItem(entry)
            }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            bar.addItem(holder)
        }
        menu("Background Trial", [("Hide", "h", #selector(NSApplication.hide(_:))), ("Quit", "q", #selector(NSApplication.terminate(_:)))])
        menu("File", [("New Window", "n", #selector(another(_:))), ("Keep", "s", #selector(chose(_:))), ("Mark", "", #selector(chose(_:))),
                      ("Mark Window", "", #selector(Draft.markWindow(_:))), ("Mark Uppermost", "", #selector(markUppermost(_:)))])
        menu("Edit", [("Copy", "c", #selector(NSText.copy(_:))), ("Select All", "a", #selector(NSText.selectAll(_:)))])
        NSApp.mainMenu = bar
    }

    @objc private func chose(_ sender: NSMenuItem) { chosen.append(sender.title) }
    /// As an app does that sees to its menus itself: it takes the uppermost of its windows for the one that is meant.
    @objc private func markUppermost(_ sender: NSMenuItem) { NSApp.orderedWindows.first { $0.isVisible }.map { Draft.marked.append($0.title) } }
    @objc private func another(_ sender: NSMenuItem) {
        let window = make("Another", NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200)))
        windows.append(window)
        window.setFrameOrigin(NSPoint(x: 300, y: 300))
        window.orderBack(nil)
    }

    private func askPage() {
        page.evaluateJavaScript("""
            JSON.stringify({ go: window.go || 0, city: document.getElementById("city").value, message: document.getElementById("message").value,
                             agree: document.getElementById("agree").checked, colour: document.getElementById("colour").value, scrolled: window.scrollY })
            """) { [weak self] answer, _ in
            guard let text = answer as? String, let value = try? JSONValue.parse(Data(text.utf8)) else { return }
            self?.pageState = value
        }
    }

    /// Writes down how everything stands, whenever that has changed.
    private func write() {
        if NSApp.keyWindow != nil { hadKeyboard = true }
        var state = controls.state
        state["menu"] = .array(chosen.map { .string($0) })
        state["keys"] = .string(keys.typed)
        state["wheel"] = .double(keys.turned)
        state["page"] = pageState
        for draft in drafts { state[draft.title] = .string(draft.text.string) }
        state["marked"] = .array(Draft.marked.map { .string($0) })
        state["came forward"] = .int(cameForward)
        state["had keyboard"] = .bool(hadKeyboard)
        let data = JSONValue.object(state).serialized(sortedKeys: true)
        guard data != written else { return }
        written = data
        try? data.write(to: file, options: .atomic)
    }
}

/// One of two windows alike, as an app's documents are.
private final class Draft: NSWindow {
    static var marked: [String] = []
    let text: NSTextView
    private let chose: (String) -> Void

    init(_ title: String, chose: @escaping (String) -> Void) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 220)), scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 40, width: 320, height: 180)
        text = scroll.documentView as! NSTextView    // it was made with one
        self.chose = chose
        super.init(contentRect: content.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        self.title = title
        let more = NSButton(title: "More…", target: self, action: #selector(openMenu(_:)))
        more.frame = NSRect(x: 10, y: 6, width: 90, height: 28)
        content.addSubview(scroll)
        content.addSubview(more)
        contentView = content
    }

    @objc func markWindow(_ sender: Any?) { Self.marked.append(title) }

    @objc private func openMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for title in ["Red", "Green"] {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }
    @objc private func choose(_ sender: NSMenuItem) { chose(sender.title) }
}

/// A view that says nothing about itself, as in a game, and notes the keys and turns of the wheel that reach it.
private final class KeysOnly: NSView {
    private(set) var typed = ""
    private(set) var turned = 0.0
    override var acceptsFirstResponder: Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    override func keyDown(with event: NSEvent) { typed += event.characters ?? "?" }
    override func scrollWheel(with event: NSEvent) { turned += event.scrollingDeltaY }
}
#endif
