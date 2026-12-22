import AppKit
import ApplicationServices
import Carbon.HIToolbox

// How Wingsuit really watches while the user shows it a task: macOS tells of clicks and keys, Accessibility
// says what they were meant for, and small pictures show the spots. Never used in safe mode.

extension TeachSenses {
    /// The Mac's own. `capturer` leaves out Wingsuit's windows and the off-limits apps, as in every picture.
    /// `offLimits`: the bundle identifiers of the apps the user keeps to themselves.
    static func live(capturer: ScreenCapturer, offLimits: @escaping () -> [String]) -> TeachSenses {
        var senses = TeachSenses()
        guard !SafeMode.isOn else { return senses }
        let fields = AskedFields()
        senses.watch = { report in
            let monitor = TeachMonitor(offLimits: offLimits, report: report)
            return { atOnce in monitor.stop(atOnce: atOnce) }
        }
        senses.forget = { fields.forget() }
        senses.window = { point, offLimits in ControlReader.window(at: point, offLimits: offLimits) }
        senses.isThere = { window in ControlReader.isThere(window) }
        senses.control = { point, window, offLimits in
            let (pid, menu) = (window.pid, window.isMenu ? window.frame : nil)
            return await ControlReader.away { ControlReader(offLimits: offLimits).control(at: point, in: pid, menu: menu) }
        }
        senses.field = { offLimits, again in
            // One of Wingsuit's own windows has the keyboard, such as the card after Done.
            if again == nil, NSApp.keyWindow != nil { return .own }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            return await ControlReader.away { ControlReader(offLimits: offLimits).field(again: again, front: front, among: fields) }
        }
        senses.secureInputIsOn = { IsSecureEventInputEnabled() }
        senses.composes = {
            let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
            guard let kind = TISGetInputSourceProperty(source, kTISPropertyInputSourceType),
                  !CFEqual(Unmanaged<CFString>.fromOpaque(kind).takeUnretainedValue(), kTISTypeKeyboardLayout) else { return .no }
            let languages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages).map { Unmanaged<CFArray>.fromOpaque($0).takeUnretainedValue() as? [String] ?? [] }
            return ControlReader.composing(inLanguage: languages?.first ?? "")
        }
        senses.picture = { point in await TeachPicture.take(around: point, with: capturer) }
        return senses
    }
}

// MARK: - What the user does

/// Tells of the user's clicks and keys in other apps. macOS hands these on as they go to the app they are meant
/// for, and waits for nobody: watching can't slow them down or change them.
@MainActor
final class TeachMonitor {
    private var monitor: Any?
    private var activation: NSObjectProtocol?
    private let deadKeys = DeadKeys()
    private let offLimits: () -> [String]
    /// Apps made with Electron that Wingsuit asked to describe their controls, to be told when it no longer needs that.
    private let woken = WokenApps()

    init(offLimits: @escaping () -> [String], report: @escaping (TeachInput) -> Void) {
        self.offLimits = offLimits
        let kinds: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown,
            .mouseMoved, .scrollWheel, .keyDown,
        ]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: kinds) { [weak self] event in
            guard let self, let input = Self.input(from: event, deadKeys: self.deadKeys) else { return }
            report(input)
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                self?.wake(app)
                guard let bundleID = app.bundleIdentifier else { return }
                // An app that was only just launched has been opened, rather than switched to.
                let isNew = app.launchDate.map { -$0.timeIntervalSinceNow < 15 } ?? false
                report(.appeared(AppIdentity(bundleID: bundleID, name: app.localizedName ?? bundleID), opened: isNew))
            }
        }
        if let front = NSWorkspace.shared.frontmostApplication { wake(front) }
    }

    /// `atOnce`: Wingsuit is quitting, and nothing it leaves for later is done any more.
    func stop(atOnce: Bool = false) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        monitor = nil
        activation = nil
        woken.letAllSleep(atOnce: atOnce)
    }

    /// Some apps describe their controls only once something asks for it. An off-limits app is left alone.
    private func wake(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid != getpid(), !OffLimits.contains(offLimits(), app.bundleIdentifier), let bundle = app.bundleURL else { return }
        woken.wake(pid, bundle)
    }

    /// Nil for what Wingsuit did itself, and for what is of no interest.
    static func input(from event: NSEvent, deadKeys: DeadKeys) -> TeachInput? {
        guard !InputController.isSynthetic(event) else { return nil }
        let point = event.cgEvent?.location ?? Displays.globalPoint(fromAppKit: NSEvent.mouseLocation)
        let held = held(event.modifierFlags)
        switch event.type {
        case .leftMouseDown:
            // Control-click is the other way to right-click.
            return .press(at: point, button: held.contains(.control) ? .right : .left, times: event.clickCount,
                          held: held.filter { $0 != .control })
        case .rightMouseDown: return .press(at: point, button: .right, times: event.clickCount, held: held)
        case .otherMouseDown: return event.buttonNumber == 2 ? .press(at: point, button: .middle, times: event.clickCount, held: held) : nil
        case .leftMouseDragged, .rightMouseDragged: return .drag(at: point)
        case .mouseMoved: return .move(to: point)
        case .leftMouseUp: return .release(at: point, button: .left)
        case .rightMouseUp: return .release(at: point, button: .right)
        case .scrollWheel:
            // One notch of a wheel is a line; a trackpad counts in points.
            let scale = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
            return .scroll(at: point, dx: Double(event.scrollingDeltaX) * scale, dy: Double(event.scrollingDeltaY) * scale)
        case .keyDown:
            return .key(code: event.keyCode, held: held, characters: deadKeys.characters(for: event), isRepeat: event.isARepeat)
        default: return nil
        }
    }

    private static func held(_ flags: NSEvent.ModifierFlags) -> [KeyModifier] {
        let known: [(NSEvent.ModifierFlags, KeyModifier)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        return known.filter { flags.contains($0.0) }.map(\.1)
    }
}

/// The apps that describe their controls only for as long as something wants that. They are asked away from the main thread.
final class WokenApps: @unchecked Sendable {
    /// What is asked of an app, and told to it. The self-test has apps of its own.
    struct Apps: Sendable {
        var isCodeEditor: @Sendable (URL) -> Bool = { ControlReader.isCodeEditor($0) }
        /// False if it didn't answer.
        var askForRole: @Sendable (pid_t) -> Bool = { ControlReader.askForRole($0) }
        var describesOnlyWhenAsked: @Sendable (URL) -> Bool = { ControlReader.describesOnlyWhenAsked($0) }
        /// False if it was awake already, for something else.
        var wake: @Sendable (pid_t) -> Bool = { ControlReader.wake($0) }
        var letSleep: @Sendable (pid_t) -> Void = { ControlReader.letSleep($0) }
    }

    private let apps: Apps
    /// After how long one that didn't answer is asked again, in seconds.
    private let pause: Double
    private let lock = NSLock()
    private var asked: Set<pid_t> = []
    private var awake: Set<pid_t> = []
    private var isOver = false
    private let queue = DispatchQueue(label: "wingsuit.teach.wake", qos: .userInitiated, attributes: .concurrent)

    init(_ apps: Apps = Apps(), pause: Double = 0.7) {
        (self.apps, self.pause) = (apps, pause)
    }

    func wake(_ pid: pid_t, _ bundle: URL) {
        guard lock.withLock({ !isOver && asked.insert(pid).inserted }) else { return }
        // How a code editor of the VS Code family shows text depends on whether anything asks.
        queue.async { if !self.apps.isCodeEditor(bundle) { self.ask(pid, bundle, triesLeft: 6) } }
    }

    private func ask(_ pid: pid_t, _ bundle: URL, triesLeft: Int) {
        guard triesLeft > 0, !lock.withLock({ isOver }) else { return }
        guard apps.askForRole(pid) else {
            // One that is only just opening doesn't answer yet.
            return queue.asyncAfter(deadline: .now() + pause) { self.ask(pid, bundle, triesLeft: triesLeft - 1) }
        }
        guard apps.describesOnlyWhenAsked(bundle), apps.wake(pid) else { return }
        // Watching may have ended meanwhile.
        let isLate = lock.withLock { () -> Bool in
            if !isOver { awake.insert(pid) }
            return isOver
        }
        if isLate { apps.letSleep(pid) }
    }

    /// Tells them all that nothing wants it any more. `atOnce`: Wingsuit is quitting, so they are told before this returns,
    /// all at the same time, and one that doesn't listen is waited for a moment at most.
    func letAllSleep(atOnce: Bool) {
        let pids = lock.withLock { () -> Set<pid_t> in
            isOver = true
            defer { awake = [] }
            return awake
        }
        let done = DispatchGroup()
        for pid in pids { queue.async(group: done) { self.apps.letSleep(pid) } }
        if atOnce { _ = done.wait(timeout: .now() + 0.6) }
    }
}

/// What a key types on the layout in use. An accent typed first, as ^ is before e for ê, goes with the letter
/// after it: the events of other apps' keys don't say so.
@MainActor
final class DeadKeys {
    private var state: UInt32 = 0

    func characters(for event: NSEvent) -> String {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty else {
            state = 0
            return ""
        }
        var modifiers: UInt32 = 0
        if event.modifierFlags.contains(.shift) { modifiers |= UInt32(shiftKey >> 8) }
        if event.modifierFlags.contains(.option) { modifiers |= UInt32(optionKey >> 8) }
        if event.modifierFlags.contains(.capsLock) { modifiers |= UInt32(alphaLock >> 8) }
        return characters(forKeyCode: event.keyCode, modifiers: modifiers) ?? event.characters ?? ""
    }

    /// Nil if the layout can't be read.
    func characters(forKeyCode code: UInt16, modifiers: UInt32) -> String? {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            guard UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()), 0, &state,
                                 characters.count, &length, &characters) == noErr else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }
}

// MARK: - What it was meant for

/// The fields with the keyboard that were asked last, to ask them once more when it has gone elsewhere.
final class AskedFields: @unchecked Sendable {
    private let lock = NSLock()
    private var elements: [(id: Int, element: AXUIElement)] = []

    subscript(id: Int) -> AXUIElement? {
        lock.withLock { elements.last { $0.id == id }?.element }
    }

    func note(_ element: AXUIElement, id: Int) {
        lock.withLock {
            elements.removeAll { $0.id == id }
            elements = elements.suffix(3) + [(id, element)]
        }
    }

    func forget() { lock.withLock { elements = [] } }
}

/// Asks the app at a spot, or the one with the keyboard, what is there, through Accessibility. Only away from the
/// main thread: an app can take its time to answer, or not answer at all. All of it takes about half a second at most.
///
/// Never Wingsuit itself, though: macOS has an app that asks about itself answer right where it asked, and SwiftUI
/// ends an app that looks for its views away from the main thread. So nothing is asked of the whole Mac, whose answer
/// could be one of Wingsuit's own windows. It is settled first which app takes a press at a spot, or has the keyboard.
struct ControlReader {
    static let timeLimit = 0.5

    /// Its own threads, as waiting for an app holds one up, and Swift has only a few for everything.
    private static let queue = DispatchQueue(label: "wingsuit.teach.ask", qos: .userInitiated, attributes: .concurrent)

    static func away<Answer: Sendable>(_ question: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: question()) } }
    }

    /// The window that takes a press at a spot, as macOS has it now. Of an app that is off limits, nothing is asked at all.
    @MainActor
    static func window(at point: CGPoint, offLimits: [String]) -> Seen<TeachWindow> {
        // Wingsuit's icon in the menu bar can be drawn by another process, which would take the press.
        let spot = Displays.appKitRect(fromGlobal: CGRect(origin: point, size: .zero)).origin
        if NSApp.windows.contains(where: { $0.className.contains("StatusBar") && $0.frame.contains(spot) }) { return .own }
        // On the desktop, there is no window of an app's. Its icons are the Finder's.
        var app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        let window = AppLookup.current.windows(at: point).first
        if let window {
            guard window.processID != getpid() else { return .own }
            app = NSRunningApplication(processIdentifier: window.processID)
            // The menu bar isn't an app's either: its menus are those of the app in front.
            if app?.bundleIdentifier == nil { app = NSWorkspace.shared.menuBarOwningApplication }
        }
        guard let app, app.processIdentifier != getpid() else { return .nothing }
        guard !OffLimits.contains(offLimits, app.bundleIdentifier) else { return .offLimits }
        return .thing(TeachWindow(pid: app.processIdentifier, number: window?.windowID ?? 0,
                                  isMenu: window.map { $0.layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) } ?? false, frame: window?.frame ?? .zero,
                                  app: TaughtPlace(app: TeachWording.cleaned(app.localizedName ?? ""), bundleID: app.bundleIdentifier)))
    }

    /// Whether a window is still on the screen. The desktop always is.
    static func isThere(_ window: TeachWindow) -> Bool {
        guard window.number > 0 else { return true }
        let facts = CGWindowListCopyWindowInfo([.optionIncludingWindow], window.number) as? [[String: Any]]
        return facts?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// What Return does with an input method for a language, such as “ja” or “zh-Hans”, while it puts something together.
    static func composing(inLanguage language: String) -> TaughtComposing {
        // They offer words for what is typed, and Return takes one.
        ["ja", "zh", "yue"].contains { language == $0 || language.hasPrefix($0 + "-") } ? .returnSettles : .returnGoesThrough
    }

    /// Bundle identifiers of the apps nothing is ever read from.
    let offLimits: [String]
    /// The self-test asks its own process, on the main thread: that needs no permission.
    private let asksItself: Bool
    private let end = ProcessInfo.processInfo.systemUptime + Self.timeLimit

    init(offLimits: [String], asksItself: Bool = false) {
        self.offLimits = offLimits
        self.asksItself = asksItself
    }

    private var timeLeft: Double { end - ProcessInfo.processInfo.systemUptime }

    // MARK: At a spot

    /// `menu`: where the window is that takes a press there, if it opened as a menu does.
    func control(at point: CGPoint, in pid: pid_t, menu: CGRect? = nil) -> Seen<SeenControl> {
        guard mayAsk(pid) else { return .own }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(Self.timeLimit))
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &found) == .success, let found else { return .nothing }
        let owner: Owner
        switch self.owner(of: found) {
        case .thing(let known): owner = known
        case .offLimits: return .offLimits
        case .own: return .own
        case .nothing: return .nothing
        }

        // From what is at the spot outward, to its window.
        var chain: [ElementFacts] = []
        var elements: [AXUIElement] = []
        var element: AXUIElement? = found
        var page: String?
        while let current = element, chain.count < 14, timeLeft > 0 {
            var (facts, parent, address) = self.facts(of: current)
            if facts.role == "AXDockItem" {
                // Clicking an app's icon in the Dock is using that app.
                if let address, OffLimits.contains(offLimits, Bundle(url: address)?.bundleIdentifier) { return .offLimits }
                // The Dock doesn't say which app a window kept there is of. It may be one that is off limits.
                if facts.subrole == "AXMinimizedWindowDockItem" { (facts.title, facts.label, facts.help) = ("", "", "") }
            }
            if TaughtControl.isSecure(role: facts.role, subrole: facts.subrole) { return .thing(SeenControl(place: self.place(in: owner), isSecure: true)) }
            if facts.role == "AXWebArea" {
                page = address?.absoluteString
                facts.isEditablePage = canBeWrittenIn(current) ?? false
            }
            chain.append(facts)
            elements.append(current)
            if ["AXWindow", "AXApplication", "AXMenuBar"].contains(facts.role) { break }
            element = parent
        }
        guard !chain.isEmpty else { return .nothing }
        // An app's own answer can stop short of what is there, as it does at macOS's own search fields.
        if TaughtControl(chain: chain) == nil {
            for inner in inside(found, at: point) {
                let facts = self.facts(of: inner).facts
                if TaughtControl.isSecure(role: facts.role, subrole: facts.subrole) { return .thing(SeenControl(place: self.place(in: owner), isSecure: true)) }
                chain.insert(facts, at: 0)
                elements.insert(inner, at: 0)
            }
        }
        // The name of a file, say, in a list where names can be changed. Only that is ever read of a text field, for its name.
        var isNameInList = false
        if let index = TaughtControl.nameInList(in: chain), !isInPage(elements[index]) {
            chain[index].isNameInList = true
            chain[index].words = ask(elements[index], [kAXValueAttribute])[kAXValueAttribute] as? String ?? ""
            isNameInList = !chain[index].words.isEmpty
        }
        // One without a name of its own may hold words that say what it is, as a row in a list does. If it doesn't, what is
        // around it may.
        for index in chain.indices.prefix(TaughtControl.reach) {
            guard let kind = TaughtControl.kind(chain[index]) else { continue }
            let facts = chain[index]
            let hasName = ![facts.title, facts.label, facts.filename, facts.words].allSatisfy(\.isEmpty)
            if !hasName, !kind.isTextField { chain[index].inside = words(in: elements[index]) }
            if hasName || !kind.isPassive || !chain[index].inside.isEmpty { break }
        }
        // Clicked on its date or size, a file in a list still goes by its name.
        if TaughtControl(chain: chain)?.kind.isPassive == true, !isNameInList, page == nil,
           let row = chain.firstIndex(where: { $0.role == kAXRowRole }), chain[...row].allSatisfy(\.filename.isEmpty) {
            chain[row].filename = nameField(inRow: elements[row]) ?? ""
        }
        var place = self.place(in: owner)
        if place.page.isEmpty { place.page = TaughtPlace.page(from: page ?? address(beyond: element, app: owner.app) ?? "") }
        let control = TaughtControl(chain: chain)
        // Wingsuit's own icon in the menu bar can be another process's to show.
        if control?.kind == .menuBarIcon, control?.name.hasPrefix("Wingsuit") == true { return .own }
        var seen = SeenControl(control: control, place: place, isNameInList: isNameInList)
        if let control, control.kind.hasState, let index = chain.firstIndex(where: { TaughtControl.kind($0) == control.kind }) {
            seen.state = state(of: elements[index], as: control.kind)
        }
        if control?.kind.isTextField == true || page != nil,
           let index = chain.firstIndex(where: { $0.isEditablePage || (TaughtControl.kind($0)?.isTextField ?? false) }) {
            seen.field = Self.id(of: elements[index])
        }
        // A menu of a web page is part of the page. Any other has a window of its own, over what it was opened from.
        if let menu = chain.lastIndex(where: { $0.role == "AXMenu" }), page == nil, !isInPage(elements[menu]) {
            seen.isInMenu = true
            seen.menuOf = TaughtControl(chain: Array(chain[(menu + 1)...]))
        } else if let menu {
            // Not all that opens like one is a menu. Once it is gone, though, what was behind it is there.
            seen.isInMenu = isShown(elements + [owner.window].compactMap { $0 }, in: menu)
        }
        return .thing(seen)
    }

    /// Whether something is shown in a window, rather than behind it: it, or what it is in, fills most of that window.
    private func isShown(_ elements: [AXUIElement], in window: CGRect) -> Bool {
        elements.reversed().contains { element in
            guard let frame = frame(of: element), window.insetBy(dx: -4, dy: -4).contains(frame) else { return false }
            return frame.width * frame.height * 2 > window.width * window.height
        }
    }

    /// Tells one element from another, for as long as it is there.
    private static func id(of element: AXUIElement) -> Int { Int(bitPattern: CFHash(element)) }

    /// Whether an element is part of a web page: those have attributes of their own.
    private func isInPage(_ element: AXUIElement) -> Bool {
        guard timeLeft > 0 else { return true }
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success, let names = names as? [String] else { return false }
        return names.contains("AXDOMIdentifier") || names.contains("AXDOMClassList")
    }

    /// Whether a page is one to write in as a whole, such as the body of a message in Mail. A page to read can't be given other words.
    /// Nil if it didn't say, or not in time.
    private func canBeWrittenIn(_ page: AXUIElement) -> Bool? {
        guard timeLeft > 0, let pid = Self.pid(of: page), mayAsk(pid) else { return nil }
        AXUIElementSetMessagingTimeout(page, Float(max(timeLeft, 0.05)))
        var can: DarwinBoolean = false
        let answer = AXUIElementIsAttributeSettable(page, kAXValueAttribute as CFString, &can)
        return answer == .cannotComplete ? nil : answer == .success && can.boolValue
    }

    /// How a control stands: on or off, or what it is set to.
    private func state(of element: AXUIElement, as kind: TaughtControl.Kind) -> ControlState? {
        let answers = ask(element, [kAXValueAttribute, kAXValueDescriptionAttribute, kAXMinValueAttribute, kAXMaxValueAttribute])
        let value = answers[kAXValueAttribute]
        let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        switch kind {
        case .checkbox, .toggle, .option:
            return number.map { $0 == 0 ? .off : $0 == 1 ? .on : .mixed }
        case .disclosure:
            return number.map { $0 == 0 ? .closed : .open }
        case .popUpMenu:
            return (value as? String).map { TeachWording.cleaned($0) }.flatMap { $0.isEmpty ? nil : .value($0) }
        case .slider, .stepper:
            let said = TeachWording.cleaned(answers[kAXValueDescriptionAttribute] as? String ?? "")
            guard said.isEmpty else { return .value(said) }
            return number.map { .value(TeachWording.setting($0, from: (answers[kAXMinValueAttribute] as? NSNumber)?.doubleValue,
                                                            to: (answers[kAXMaxValueAttribute] as? NSNumber)?.doubleValue)) }
        default:
            return nil
        }
    }

    private struct Owner {
        let app: NSRunningApplication
        let window: AXUIElement?
    }

    /// Which app an element belongs to, unless it is one to leave alone. What a web page shows can belong to a
    /// helper process of the browser's: then the window it is in says whose it is. Without a real app to go by,
    /// it could be one that is off limits, so it counts as no answer.
    private func owner(of element: AXUIElement) -> Seen<Owner> {
        /// Nil if it may be asked more.
        func leftAlone(_ pid: pid_t) -> Seen<Owner>? {
            if !mayAsk(pid) { return .own }
            return OffLimits.contains(offLimits, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier) ? .offLimits : nil
        }
        // Before anything is asked of it.
        guard let pid = Self.pid(of: element) else { return .nothing }
        if let answer = leftAlone(pid) { return answer }
        let window = Self.element(ask(element, [kAXWindowAttribute])[kAXWindowAttribute])
        let windowPid = window.flatMap(Self.pid)
        if let windowPid, windowPid != pid, let answer = leftAlone(windowPid) { return answer }
        let apps = [windowPid, pid].compactMap { $0 }.compactMap(NSRunningApplication.init(processIdentifier:))
        guard let app = apps.first(where: { $0.bundleIdentifier.map { !$0.hasPrefix("com.apple.WebKit.") } ?? false }) else { return .nothing }
        return .thing(Owner(app: app, window: window))
    }

    private static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid > 0 ? pid : nil
    }

    private static let factNames = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute,
        kAXRoleDescriptionAttribute, kAXTitleUIElementAttribute, kAXParentAttribute, kAXURLAttribute, kAXFilenameAttribute, kAXFocusedAttribute,
    ]

    /// What an element is, what it is in, and the address it stands for.
    private func facts(of element: AXUIElement) -> (facts: ElementFacts, parent: AXUIElement?, address: URL?) {
        let answers = ask(element, Self.factNames)
        func text(_ name: String) -> String { answers[name] as? String ?? "" }
        var facts = ElementFacts(role: text(kAXRoleAttribute), subrole: text(kAXSubroleAttribute), title: text(kAXTitleAttribute),
                                 label: text(kAXDescriptionAttribute), placeholder: text(kAXPlaceholderValueAttribute),
                                 help: text(kAXHelpAttribute), roleDescription: text(kAXRoleDescriptionAttribute),
                                 filename: text(kAXFilenameAttribute), isFocused: answers[kAXFocusedAttribute] as? Bool ?? false)
        if facts.title.isEmpty, let title = Self.element(answers[kAXTitleUIElementAttribute]) {
            let said = ask(title, [kAXValueAttribute, kAXTitleAttribute])
            facts.titleText = said[kAXValueAttribute] as? String ?? said[kAXTitleAttribute] as? String ?? ""
        }
        // Only of a text that is shown. What is in a field that can be typed in is never read for its name.
        if facts.role == kAXStaticTextRole { facts.words = ask(element, [kAXValueAttribute])[kAXValueAttribute] as? String ?? "" }
        let address = answers[kAXURLAttribute].flatMap { CFGetTypeID($0) == CFURLGetTypeID() ? ($0 as! CFURL) as URL : nil }    // checked
        return (facts, Self.element(answers[kAXParentAttribute]), address)
    }

    /// The elements at a spot inside another, by where they say they are, from the outermost in.
    private func inside(_ element: AXUIElement, at point: CGPoint) -> [AXUIElement] {
        var path: [AXUIElement] = []
        var outer = element
        while path.count < 8 {
            var smallest: (element: AXUIElement, area: CGFloat)?
            for child in (ask(outer, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []).prefix(40) where timeLeft > 0.1 {
                guard let frame = frame(of: child), frame.contains(point) else { continue }
                let area = frame.width * frame.height
                if smallest.map({ area < $0.area }) ?? true { smallest = (child, area) }
            }
            guard let smallest else { break }
            path.append(smallest.element)
            outer = smallest.element
        }
        return path
    }

    /// Where an element is on the screen, in global points.
    private func frame(of element: AXUIElement) -> CGRect? {
        let answers = ask(element, [kAXPositionAttribute, kAXSizeAttribute])
        guard let position = answers[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
              let size = answers[kAXSizeAttribute], CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),    // both checked just above
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }

    /// What the name of a row in a list says, if it is a text field, which is how names look that can be changed. Nil while the
    /// user is changing it.
    private func nameField(inRow row: AXUIElement) -> String? {
        for cell in (ask(row, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []).prefix(3) where timeLeft > 0.15 {
            for child in (ask(cell, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []).prefix(4) where timeLeft > 0.15 {
                let answers = ask(child, [kAXRoleAttribute, kAXSubroleAttribute, kAXFocusedAttribute])
                guard answers[kAXRoleAttribute] as? String == kAXTextFieldRole, (answers[kAXSubroleAttribute] as? String ?? "").isEmpty else { continue }
                guard answers[kAXFocusedAttribute] as? Bool != true, !isInPage(child) else { return nil }
                return ask(child, [kAXValueAttribute])[kAXValueAttribute] as? String
            }
        }
        return nil
    }

    /// The first few words shown inside an element.
    private func words(in element: AXUIElement) -> [String] {
        var found: [String] = []
        var level = [element]
        var looked = 0
        for _ in 0..<4 where !level.isEmpty && found.count < 2 {
            var next: [AXUIElement] = []
            for parent in level where timeLeft > 0.1 {
                for child in (ask(parent, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []).prefix(8) where looked < 24 {
                    looked += 1
                    let facts = self.facts(of: child).facts
                    let words = [facts.filename, facts.words, facts.title, facts.label].first { !$0.isEmpty }
                    if let words, TaughtControl.kind(facts)?.isTextField != true { found.append(words) }
                    next.append(child)
                }
            }
            level = next
        }
        return found
    }

    /// The app, the window, and the page it shows if it says so. For a menu, the window it was opened for.
    private func place(in owner: Owner) -> TaughtPlace {
        var place = TaughtPlace(app: TeachWording.cleaned(owner.app.localizedName ?? ""), bundleID: owner.app.bundleIdentifier)
        let root = AXUIElementCreateApplication(owner.app.processIdentifier)
        guard let window = owner.window ?? Self.element(ask(root, [kAXFocusedWindowAttribute])[kAXFocusedWindowAttribute]) else { return place }
        let answers = ask(window, [kAXTitleAttribute, kAXDocumentAttribute])
        place.window = TeachWording.cleaned(answers[kAXTitleAttribute] as? String ?? "")
        // For a document, this is its file, which is nobody's business. For a browser's window, the page.
        place.page = TaughtPlace.page(from: answers[kAXDocumentAttribute] as? String ?? "")
        return place
    }

    /// The page something deep in it belongs to, further out than its name was looked for. Only for web browsers.
    private func address(beyond element: AXUIElement?, app: NSRunningApplication) -> String? {
        guard Self.browsers.contains(app.bundleIdentifier ?? "") else { return nil }
        var element = element
        for _ in 0..<40 {
            guard let current = element, timeLeft > 0 else { return nil }
            let answers = ask(current, [kAXRoleAttribute, kAXParentAttribute, kAXURLAttribute])
            let role = answers[kAXRoleAttribute] as? String
            if role == "AXWebArea" {
                return answers[kAXURLAttribute].flatMap { CFGetTypeID($0) == CFURLGetTypeID() ? ($0 as! CFURL) as URL : nil }?.absoluteString
            }
            if role == nil || role == kAXWindowRole { return nil }
            element = Self.element(answers[kAXParentAttribute])
        }
        return nil
    }

    /// The apps that open web pages, looked up once.
    private static let browsers: Set<String> = {
        guard let page = URL(string: "https://example.com") else { return [] }
        return Set(NSWorkspace.shared.urlsForApplications(toOpen: page).compactMap { Bundle(url: $0)?.bundleIdentifier })
    }()

    // MARK: With the keyboard

    /// What has the keyboard; `front`: the app in front, which has it unless macOS names another. Or the field with
    /// the id `again` among those asked before.
    func field(again: Int?, front: pid_t?, among asked: AskedFields) -> Seen<TaughtField> {
        var found = again.flatMap { asked[$0] }
        if again == nil {
            guard let pid = (asksItself ? nil : Self.processWithKeyboard()) ?? front else { return .nothing }
            guard mayAsk(pid) else { return .own }
            guard !OffLimits.contains(offLimits, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier) else { return .offLimits }
            found = Self.element(ask(AXUIElementCreateApplication(pid), [kAXFocusedUIElementAttribute])[kAXFocusedUIElementAttribute])
        }
        guard let found else { return .nothing }
        let owner: Owner
        switch self.owner(of: found) {
        case .thing(let known): owner = known
        case .offLimits: return .offLimits
        case .own: return .own
        case .nothing: return .nothing
        }
        // Whether it is a password field comes before anything else is read of it.
        let kinds = ask(found, [kAXRoleAttribute, kAXSubroleAttribute])
        let role = kinds[kAXRoleAttribute] as? String ?? ""
        var field = TaughtField(id: again ?? Self.id(of: found))
        field.isSecure = TaughtControl.isSecure(role: role, subrole: kinds[kAXSubroleAttribute] as? String ?? "")
        guard !role.isEmpty else { return field.isSecure ? .thing(field) : .nothing }
        field.place = place(in: owner)
        guard !field.isSecure else { return .thing(field) }

        var (facts, _, _) = self.facts(of: found)
        if role == "AXWebArea" {
            guard let canBeWrittenIn = canBeWrittenIn(found) else { return .nothing }
            facts.isEditablePage = canBeWrittenIn
        }
        guard let isText = facts.takesText(as: role) else { return .nothing }
        field.isText = isText
        field.holdsLines = role == kAXTextAreaRole || facts.isEditablePage
        field.isTerminal = owner.app.bundleIdentifier.map(TaughtField.terminals.contains) ?? false
        asked.note(found, id: field.id)
        guard field.isText else {
            // A list or a page to read with the keyboard is no control that was typed in.
            field.letters = Self.letters(typedIn: role)
            // The icons on the desktop, say, are in no list, but can be chosen by their names all the same.
            if field.letters == .unclear, [kAXGroupRole, kAXScrollAreaRole].contains(role),
               ask(found, [kAXSelectedChildrenAttribute])[kAXSelectedChildrenAttribute] != nil { field.letters = .find }
            if field.letters == .find { field.chosen = chosen(in: found) }
            return .thing(field)
        }
        field.control = TaughtControl(chain: [facts])
        // Nor is anything read of one that is for a password by its name, as while the user has it shown.
        guard !field.isForPassword else { return .thing(field) }
        if facts.isEditablePage { read(page: found, into: &field) } else { read(found, into: &field) }
        // Without the keyboard, a field has no caret to speak of.
        if again != nil, !facts.isFocused { (field.beforeCaret, field.caret) = (nil, nil) }
        return .thing(field)
    }

    /// What becomes of letters typed in something that is no text field.
    static func letters(typedIn role: String) -> TaughtField.Letters {
        switch role {
        case kAXOutlineRole, kAXTableRole, kAXListRole, kAXBrowserRole, kAXRowRole: return .find
        // An app that draws its text itself often says no more than that there is a window, or a part of one.
        case kAXWindowRole, kAXGroupRole, kAXUnknownRole, kAXApplicationRole, kAXLayoutAreaRole, kAXLayoutItemRole, kAXScrollAreaRole, kAXSplitGroupRole,
             kAXCellRole, kAXGridRole, kAXImageRole: return .unclear
        default: return .keys
        }
    }

    /// What is chosen in a list, by its name.
    private func chosen(in list: AXUIElement) -> TaughtControl? {
        let answers = ask(list, [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute])
        let items = [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute].compactMap { answers[$0] as? [AXUIElement] }.first { !$0.isEmpty }
        // Of several, letters chose none in particular.
        guard let items, items.count == 1, let item = items.first else { return nil }
        let facts = self.facts(of: item).facts
        let name = [facts.filename, nameField(inRow: item) ?? "", facts.title, facts.label, facts.words].first { !$0.isEmpty } ?? words(in: item).first ?? ""
        let cleaned = TeachWording.cleaned(name)
        return cleaned.isEmpty ? nil : TaughtControl(kind: .item, name: cleaned)
    }

    /// The process whose window has the keyboard: not always the app in front, as with Spotlight. Only its number is
    /// asked for, of macOS and not of the app.
    private static func processWithKeyboard() -> pid_t? {
        let systemWide = AXUIElementCreateSystemWide()
        // The time limit of the whole Mac's is that of every question that has none of its own, so it is always the
        // same one, here and in SelectionReader.swift.
        AXUIElementSetMessagingTimeout(systemWide, 0.5)
        var app: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &app) == .success else { return nil }
        return element(app).flatMap { pid(of: $0) }
    }

    /// Whether a process may be asked: any but Wingsuit's own, see above.
    private func mayAsk(_ pid: pid_t) -> Bool { asksItself || pid != getpid() }

    /// What is in a text field, and what is before the caret in it.
    private func read(_ element: AXUIElement, into field: inout TaughtField) {
        field.read { words in
            let answers = ask(element, [kAXNumberOfCharactersAttribute, kAXSelectedTextRangeAttribute, Self.marked] + (words ? [kAXValueAttribute] : []))
            return FieldWords(count: answers[kAXNumberOfCharactersAttribute] as? Int, caret: Self.range(answers[kAXSelectedTextRangeAttribute])?.location,
                              unsettled: Self.range(answers[Self.marked])?.length, words: answers[kAXValueAttribute] as? String)
        } part: { part in
            var range = CFRange(location: part.lowerBound, length: part.count)
            return AXValueCreate(.cfRange, &range).flatMap { ask(element, kAXStringForRangeParameterizedAttribute, of: $0) as? String }
        }
    }

    /// The part of a text that an input method hasn't settled yet, as a range.
    private static let marked = "AXTextInputMarkedRange"

    private static func range(_ answer: CFTypeRef?) -> CFRange? {
        guard let answer, CFGetTypeID(answer) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(answer as! AXValue, .cfRange, &range) && range.location >= 0 ? range : nil    // checked just above
    }

    /// The same for a page that is written in as a whole, which knows no numbers: only markers in its text.
    private func read(page: AXUIElement, into field: inout TaughtField) {
        let answers = ask(page, ["AXStartTextMarker", "AXEndTextMarker", "AXSelectedTextMarkerRange"])
        guard let start = answers["AXStartTextMarker"], let end = answers["AXEndTextMarker"], let selected = answers["AXSelectedTextMarkerRange"],
              CFGetTypeID(start) == AXTextMarkerGetTypeID(), CFGetTypeID(end) == AXTextMarkerGetTypeID(),
              CFGetTypeID(selected) == AXTextMarkerRangeGetTypeID() else { return }
        func text(from start: AXTextMarker, to end: AXTextMarker) -> String? {
            let range = AXTextMarkerRangeCreate(nil, start, end)
            guard let length = ask(page, "AXLengthForTextMarkerRange", of: range) as? Int, length <= TaughtField.longest else { return nil }
            return length == 0 ? "" : ask(page, "AXStringForTextMarkerRange", of: range) as? String
        }
        let (first, last) = (start as! AXTextMarker, end as! AXTextMarker)    // both checked just above, as is the range
        let caret = AXTextMarkerRangeCopyStartMarker(selected as! AXTextMarkerRange)
        field.value = text(from: first, to: last)
        if field.value != nil, let before = text(from: first, to: caret) {
            field.beforeCaret = String(before.suffix(60))
            field.caret = before.count
        } else if let line = ask(page, "AXLeftLineTextMarkerRangeForTextMarker", of: caret), CFGetTypeID(line) == AXTextMarkerRangeGetTypeID() {
            // Too much to read: what is before the caret on its line will do.
            field.beforeCaret = text(from: AXTextMarkerRangeCopyStartMarker(line as! AXTextMarkerRange), to: caret).map { String($0.suffix(60)) }
        }
    }

    // MARK: Asking

    /// Several things at once: every question on its own is a trip to the app and back.
    private func ask(_ element: AXUIElement, _ names: [String]) -> [String: CFTypeRef] {
        guard timeLeft > 0, let pid = Self.pid(of: element), mayAsk(pid) else { return [:] }
        AXUIElementSetMessagingTimeout(element, Float(max(timeLeft, 0.05)))
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
              let answers = values as? [CFTypeRef], answers.count == names.count else { return [:] }
        var known: [String: CFTypeRef] = [:]
        for (name, answer) in zip(names, answers) {
            // In place of what it doesn't have, there is an error.
            if CFGetTypeID(answer) == AXValueGetTypeID(), AXValueGetType(answer as! AXValue) == .axError { continue }
            if CFGetTypeID(answer) == CFNullGetTypeID() { continue }
            known[name] = answer
        }
        return known
    }

    /// One thing that depends on another, such as the words in a part of a text.
    private func ask(_ element: AXUIElement, _ name: String, of parameter: CFTypeRef) -> CFTypeRef? {
        guard timeLeft > 0, let pid = Self.pid(of: element), mayAsk(pid) else { return nil }
        AXUIElementSetMessagingTimeout(element, Float(max(timeLeft, 0.05)))
        var answer: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &answer) == .success ? answer : nil
    }

    private static func element(_ answer: CFTypeRef?) -> AXUIElement? {
        guard let answer, CFGetTypeID(answer) == AXUIElementGetTypeID() else { return nil }
        return (answer as! AXUIElement)    // checked just above
    }

    // MARK: Apps that keep quiet

    private static let manual = "AXManualAccessibility"

    /// Whether an app is made with Electron, which has it describe its controls only once it is asked to: without that,
    /// its window would be one big spot without a name.
    static func describesOnlyWhenAsked(_ bundle: URL) -> Bool {
        isMadeWithElectron(bundle) && !isCodeEditor(bundle)
    }

    private static func isMadeWithElectron(_ bundle: URL) -> Bool {
        FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }

    /// Whether it is a code editor of the VS Code family. Being asked changes how those show text, and has them ask the user
    /// about a screen reader.
    static func isCodeEditor(_ bundle: URL) -> Bool {
        isMadeWithElectron(bundle) && FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Resources/app/product.json").path)
    }

    /// Google Chrome and browsers like it describe themselves only once something asks the app what it is, as Apple recommends
    /// for tools such as this one, and their pages once what holds the page is asked as well. That reads two words, and
    /// changes nothing in any other app. False if it didn't answer.
    static func askForRole(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var answer: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &answer) == .success else { return false }
        answer = nil
        // What has the keyboard is the page, as a rule. Otherwise the pointer comes by it soon enough.
        if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &answer) == .success, let focused = element(answer) {
            AXUIElementSetMessagingTimeout(focused, 1)
            AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &answer)
        }
        return true
    }

    /// Asks such an app to describe its controls. False if it does so already, for something else: then it is left as it is.
    static func wake(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var answer: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, manual as CFString, &answer) == .success, answer as? Bool == true { return false }
        // Some versions say that they don't know the word, and do it all the same.
        AXUIElementSetAttributeValue(app, manual as CFString, kCFBooleanTrue)
        return true
    }

    static func letSleep(_ pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        AXUIElementSetAttributeValue(app, manual as CFString, kCFBooleanFalse)
    }
}

// MARK: - Pictures

/// Small pictures of where the user clicked. In memory only: they are never written to a file.
enum TeachPicture {
    /// How much of the screen each shows, in points.
    static let area = CGSize(width: 420, height: 270)
    /// How wide each is at most, in pixels: enough to read what is there.
    static let width = 640

    @MainActor
    static func take(around point: CGPoint, with capturer: ScreenCapturer) async -> TeachShot? {
        let displays = Displays.all()
        let display = displays.first { Displays.bounds($0).contains(point) } ?? CGMainDisplayID()
        let rect = rect(around: point, in: Displays.bounds(display))
        let apps = apps(in: rect)
        guard let taken = try? await capturer.captureArea(rect, of: display) else { return nil }
        let image = SharedImage(taken.image)
        let spot = CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
        let picture = await Task.detached(priority: .utility) { jpeg(of: image.image, ringAt: spot) }.value
        return picture.map { TeachShot(picture: $0, apps: apps) }
    }

    /// The apps with a window in a part of the screen, also one behind others: whether it can be seen isn't looked at.
    @MainActor
    static func apps(in rect: CGRect) -> Set<String> {
        let pids = Set(AppLookup.current.windowsInFront().filter { $0.frame.intersects(rect) }.map(\.processID))
        return Set(pids.compactMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier })
    }

    /// The part of the display around a point, moved inside where the point is near an edge.
    static func rect(around point: CGPoint, in bounds: CGRect) -> CGRect {
        let size = CGSize(width: min(area.width, bounds.width), height: min(area.height, bounds.height))
        return CGRect(x: min(max(point.x - size.width / 2, bounds.minX), bounds.maxX - size.width),
                      y: min(max(point.y - size.height / 2, bounds.minY), bounds.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// The picture, no larger than needed, with a red ring where the user clicked. `spot`: from its top left, as shares of its size.
    static func jpeg(of image: CGImage, ringAt spot: CGPoint) -> Data? {
        let scale = min(CGFloat(width) / CGFloat(max(image.width, 1)), 1)
        let size = (width: max(Int(CGFloat(image.width) * scale), 1), height: max(Int(CGFloat(image.height) * scale), 1))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        let radius = CGFloat(size.width) * 14 / area.width
        // Core Graphics counts from the bottom.
        let center = CGPoint(x: spot.x * CGFloat(size.width), y: (1 - spot.y) * CGFloat(size.height))
        context.setStrokeColor(CGColor(srgbRed: 1, green: 0.16, blue: 0.16, alpha: 0.95))
        context.setLineWidth(max(radius / 6, 2))
        context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        guard let drawn = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, drawn, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A picture handed to a task that shrinks it. Pictures are never changed once made.
    private struct SharedImage: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
}
