import AppKit
import Carbon.HIToolbox

enum MouseButton: String {
    case left, right, middle
}

struct InputError: Error, CustomStringConvertible {
    let description: String
}

/// What decides where typed text ends up. While Claude types, none of it
/// changes unless the user switches to another app or clicks somewhere.
struct KeyboardFocus: Equatable {
    /// The process id of the app in front.
    var app: pid_t?
    /// How often a mouse button has gone down since the Mac was started.
    var clicks: UInt32

    @MainActor
    static func current() -> KeyboardFocus {
        guard !SafeMode.isOn else { return KeyboardFocus(app: nil, clicks: 0) }
        let buttons: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        return KeyboardFocus(
            app: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            clicks: buttons.reduce(0) { $0 &+ CGEventSource.counterForEventType(.hidSystemState, eventType: $1) }
        )
    }
}

/// Moves the pointer and presses keys on the user's behalf.
@MainActor
final class InputController {
    /// Stamped on every event this app creates, so its own listeners can tell
    /// Claude's input from the user's.
    static let syntheticEventMarker: Int64 = 0x57494E47

    static var hasPermission: Bool { !SafeMode.isOn && AXIsProcessTrusted() }

    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // The user's own mouse and keys are never held up for what Claude does.
        source?.localEventsSuppressionInterval = 0
        return source
    }()
    private let inputSources = InputSourceGuard()

    /// The user's pointer, which every click, drag, scroll and pointer move borrows: `ToolRouter.usingPointer`.
    private(set) lazy var lending: PointerLending = {
        let isSafe = SafeMode.isOn
        let buttons = isSafe
            ? PointerLending.Buttons(anyIsDown: { [weak self] in self?.userHoldsButtonForTesting == true },
                                     userHoldsOne: { [weak self] in self?.userHoldsButtonForTesting == true },
                                     userJustPressedOne: { [weak self] in self?.userJustPressedForTesting == true })
            : PointerLending.Buttons(anyIsDown: { Self.aButtonIsDown },
                                     userHoldsOne: { [weak self] in Self.aButtonIsDown && self?.sinceUsersPress != nil },
                                     userJustPressedOne: { [weak self] in (self?.sinceUsersPress ?? .infinity) < Self.usersDoubleClick })
        return PointerLending(location: { [weak self] in self?.pointerIfKnown() }, warp: { [weak self] in self?.warpPointer(to: $0) },
                              buttons: buttons, displays: { Displays.all().map(Displays.bounds) },
                              cloak: PointerCloak(calls: isSafe ? .pretend : .system))
    }()

    /// In the self-test's safe mode nothing is sent. A test can look at what would have been.
    var recorder: ((CGEvent) -> Void)?
    /// In the self-test's safe mode, where the pointer would be. Once a test sets it, or an action
    /// first borrows the pointer, it stands in for the real one, which safe mode never moves: it
    /// follows Claude's moves, and goes back, as that would.
    var pointerForTesting: CGPoint?
    /// In safe mode, whether the user is pressing a mouse button, and whether they have only just
    /// done so. The real ones are never looked at.
    var userHoldsButtonForTesting = false
    var userJustPressedForTesting = false
    /// In safe mode, each place the pointer was put back to without an event, in order.
    private(set) var warpsForTesting: [CGPoint] = []

    /// Whether Claude's clicks and keys have somewhere to go.
    var isAvailable: Bool { Self.hasPermission || (SafeMode.isOn && recorder != nil) }

    /// The keys and the mouse button that Claude is holding down at this moment, and where the
    /// button went down or was dragged to. The user may have moved the pointer since.
    private var keysDown: [UInt16] = []
    private var buttonDown: MouseButton?
    private var buttonPlace = CGPoint.zero
    /// When Claude last pressed a button, by the time since the Mac was started.
    private var lastPressAt = -Double.infinity

    /// Lets go of everything, and gives the user their pointer back. For when the app quits in the
    /// middle of a click, a drag or a shortcut: the Mac would think that the key is still down.
    func releaseEverything() {
        if let buttonDown {
            let (_, up, button) = Self.events(for: buttonDown)
            let release = CGEvent(mouseEventSource: source, mouseType: up,
                                  mouseCursorPosition: buttonPlace, mouseButton: button)
            release?.flags = []
            post(release)
        }
        for key in keysDown.reversed() { postKey(key, down: false, flags: []) }
        // What was just sent goes first: getting through later, it would take the pointer away again.
        if lending.isOut, !SafeMode.isOn { usleep(30_000) }
        lending.giveBackNow()
    }

    private func post(_ event: CGEvent?) {
        guard let event else { return }
        keepTrack(of: event)
        if Self.movesPointer.contains(event.type) { lending.willPut(at: event.location) }
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
        if SafeMode.isOn {
            if pointerForTesting != nil, Self.movesPointer.contains(event.type) { pointerForTesting = event.location }
            recorder?(event)
        } else {
            event.post(tap: .cghidEventTap)
        }
    }

    private func keepTrack(of event: CGEvent) {
        switch event.type {
        case .leftMouseDown: buttonDown = .left
        case .rightMouseDown: buttonDown = .right
        case .otherMouseDown: buttonDown = .middle
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: buttonDown = nil
        default: break
        }
        if buttonDown != nil, Self.movesPointer.contains(event.type) { buttonPlace = event.location }
        if Self.presses.contains(event.type) { lastPressAt = ProcessInfo.processInfo.systemUptime }
    }

    private static let presses: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

    private static func events(for button: MouseButton) -> (down: CGEventType, up: CGEventType, button: CGMouseButton) {
        switch button {
        case .left: return (.leftMouseDown, .leftMouseUp, .left)
        case .right: return (.rightMouseDown, .rightMouseUp, .right)
        case .middle: return (.otherMouseDown, .otherMouseUp, .center)
        }
    }

    /// Whether Claude pressed this key or button.
    static func isClaudes(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
    }

    private static let clicksAndKeys: Set<NSEvent.EventType> = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .keyDown, .keyUp, .flagsChanged,
    ]

    /// Whether a click or a key press was made by this app rather than by the
    /// user's own hands. Other events say nothing about that: macOS makes many
    /// of those in the app's own name.
    static func isSynthetic(_ event: NSEvent) -> Bool {
        guard clicksAndKeys.contains(event.type), let cgEvent = event.cgEvent else { return false }
        return cgEvent.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
            || cgEvent.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
    }

    // MARK: Pointer

    private static let movesPointer: Set<CGEventType> = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
    ]

    /// Where the pointer is, in global points measured from the top-left of the main display.
    /// That is where the user has it, except in the moments that Claude has borrowed it (`lending`).
    func pointerLocation() -> CGPoint {
        pointerIfKnown() ?? .zero
    }

    private func pointerIfKnown() -> CGPoint? {
        if SafeMode.isOn, let pointerForTesting { return pointerForTesting }
        return CGEvent(source: nil)?.location
    }

    /// Borrows the pointer for an action, and hides it meanwhile. False while the user is pressing
    /// a mouse button, or while it isn't back from the action before.
    func borrowPointer() -> Bool {
        // From here on, safe mode's stand-in goes there and back as the real pointer would.
        if SafeMode.isOn, pointerForTesting == nil { pointerForTesting = pointerIfKnown() }
        return lending.borrow()
    }

    /// Puts the pointer somewhere without an event: no app hears of it, so a menu or a tip that
    /// Claude has just opened stays as it is.
    private func warpPointer(to point: CGPoint) {
        guard !SafeMode.isOn else {
            warpsForTesting.append(point)
            pointerForTesting = point
            return
        }
        CGWarpMouseCursorPosition(point)
        // Or else macOS holds the mouse still for a quarter of a second after it.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Whether any mouse button is down, whoever pressed it.
    private static var aButtonIsDown: Bool {
        (0..<8).contains { number in
            CGMouseButton(rawValue: number).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
        }
    }

    /// The second click of a double-click of the user's comes within about this many seconds of the first.
    static let usersDoubleClick = 0.25

    /// How many seconds ago the user pressed a mouse button, unless Claude has pressed one since.
    /// macOS counts Claude's own presses too: only one that came clearly after the last of those
    /// is the user's.
    private var sinceUsersPress: Double? {
        let sincePress = Self.presses.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        let sinceClaudes = ProcessInfo.processInfo.systemUptime - lastPressAt
        return sincePress < sinceClaudes - 0.03 ? sincePress : nil
    }

    /// How long the pointer rests on its target before a button goes down or the
    /// wheel turns: long enough for the app there to know where it is, too short to notice.
    static let restBeforePress = 0.015
    /// How long a button is held for a click, and the pause between the clicks of a
    /// double-click: what apps expect from a hand, well inside the double-click time.
    static let clickHold = 0.03
    static let pauseBetweenClicks = 0.07
    /// How long a drag holds the button before it sets out, and the moves it makes from there.
    static let holdBeforeDrag = 0.08
    static let dragMoves = 12
    static let dragMovePause = 0.012
    static var dragTravel: Double { Double(dragMoves) * dragMovePause }

    /// Puts the pointer on a point at once, in a single move: clicks happen without
    /// the pointer travelling there first.
    func move(to target: CGPoint) {
        let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                            mouseCursorPosition: target, mouseButton: .left)
        event?.flags = []
        post(event)
    }

    /// Moves the pointer there, then lets it rest a moment. False if `shouldAbort`
    /// says to stop, before the move or after it: once the user has pressed Stop,
    /// the pointer is theirs again.
    private func arrive(at point: CGPoint, shouldAbort: () -> Bool) async -> Bool {
        if shouldAbort() { return false }
        move(to: point)
        await snooze(Self.restBeforePress)
        return !shouldAbort()
    }

    /// Returns false if `shouldAbort` stopped it before the first click.
    @discardableResult
    func click(at point: CGPoint, button: MouseButton, count: Int, flags: CGEventFlags,
               shouldAbort: () -> Bool = { false }) async -> Bool {
        guard await arrive(at: point, shouldAbort: shouldAbort) else { return false }

        let (downType, upType, cgButton) = Self.events(for: button)
        let clicks = min(max(count, 1), 3)
        await holding(flags) { flags in
            for index in 1...clicks {
                let down = CGEvent(mouseEventSource: source, mouseType: downType,
                                   mouseCursorPosition: point, mouseButton: cgButton)
                down?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                down?.flags = flags
                post(down)
                await snooze(Self.clickHold)

                let up = CGEvent(mouseEventSource: source, mouseType: upType,
                                 mouseCursorPosition: point, mouseButton: cgButton)
                up?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                up?.flags = flags
                post(up)
                if index < clicks {
                    await snooze(Self.pauseBetweenClicks)
                    if shouldAbort() { return }
                }
            }
        }
        return true
    }

    /// How a drag ended.
    enum DragOutcome: Equatable {
        /// Stopped before the button went down: nothing happened.
        case notStarted
        /// Stopped with the button down: it went back to where it began and was let go there,
        /// so nothing is dropped anywhere on the way, such as a file on a folder it passed.
        case takenBack
        /// Let go where it ends.
        case done
    }

    /// `shouldAbort` is asked between steps. When it returns true (the user pressed Stop,
    /// the Mac was locked, or an off-limits app came under where it ends) the drag ends at
    /// once. Once the button is down, it is still let go, but only after the pointer has
    /// gone back to where the drag began. `pressed` is called once the button is down.
    ///
    /// The pointer goes to the start at once, but moves to the end in steps with
    /// the button held: apps only see a drag in the moves between.
    @discardableResult
    func drag(from start: CGPoint, to end: CGPoint, shouldAbort: () -> Bool = { false },
              pressed: () -> Void = {}) async -> DragOutcome {
        guard await arrive(at: start, shouldAbort: shouldAbort) else { return .notStarted }

        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                           mouseCursorPosition: start, mouseButton: .left)
        down?.setIntegerValueField(.mouseEventClickState, value: 1)
        down?.flags = []
        post(down)
        pressed()
        await snooze(Self.holdBeforeDrag)

        let steps = Self.dragMoves
        var stopped = false
        for step in 1...steps {
            if shouldAbort() {
                stopped = true
                break
            }
            let progress = Double(step) / Double(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * progress,
                                y: start.y + (end.y - start.y) * progress)
            let moved = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged,
                                mouseCursorPosition: point, mouseButton: .left)
            moved?.flags = []
            post(moved)
            await snooze(Self.dragMovePause)
        }
        if !stopped {
            await snooze(0.06)
            stopped = shouldAbort()
        }

        // The button is always let go, even when stopped part-way. Stopped, it is first taken
        // back to where the drag began: let go on the way, a file would land in whatever folder
        // or window it was passing, and a row or a slider would end up somewhere nobody chose.
        if stopped {
            let back = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged,
                               mouseCursorPosition: start, mouseButton: .left)
            back?.flags = []
            post(back)
            await snooze(0.05)
        }
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                         mouseCursorPosition: stopped ? start : end, mouseButton: .left)
        up?.setIntegerValueField(.mouseEventClickState, value: 1)
        up?.flags = []
        post(up)
        return stopped ? .takenBack : .done
    }

    /// Scrolls with the pointer over a point. Positive `vertical` reveals content
    /// further down; positive `horizontal` reveals content further right.
    func scroll(at point: CGPoint, vertical: Int, horizontal: Int, shouldAbort: () -> Bool = { false }) async {
        guard await arrive(at: point, shouldAbort: shouldAbort) else { return }

        let linesPerNotch: Int32 = 3
        let notches = max(abs(vertical), abs(horizontal))
        guard notches > 0 else { return }
        for _ in 0..<notches {
            // A positive wheel value scrolls toward the top or left of the content.
            let wheelY: Int32 = vertical == 0 ? 0 : (vertical > 0 ? -linesPerNotch : linesPerNotch)
            let wheelX: Int32 = horizontal == 0 ? 0 : (horizontal > 0 ? -linesPerNotch : linesPerNotch)
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                wheel1: wheelY, wheel2: wheelX, wheel3: 0)
            event?.flags = []
            post(event)
            await snooze(0.012)
            if shouldAbort() { return }
        }
    }

    // MARK: Keyboard

    /// Types text exactly as written, whatever keyboard layout is in use.
    /// Returns how many characters were typed before `shouldAbort` ended it.
    @discardableResult
    func type(_ text: String, shouldAbort: () -> Bool = { false }) async -> Int {
        inputSources.prepareForTyping()
        if inputSources.didSwitch { await snooze(0.15) }

        var typed = 0
        for character in text {
            if shouldAbort() { return typed }
            typed += 1
            if character.isNewline {
                await press(keyCode: NamedKey.returnKey.keyCode, flags: [])
            } else if character == "\t" {
                await press(keyCode: NamedKey.tab.keyCode, flags: [])
            } else {
                postCharacter(String(character))
                await snooze(0.005)
            }
        }
        return typed
    }

    private func postCharacter(_ string: String) {
        let units = Array(string.utf16)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) else { continue }
            // No modifiers, even if the user happens to be holding one: this is text, not a shortcut.
            event.flags = []
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            post(event)
        }
    }

    /// Returns how many times the key was pressed before `shouldAbort` ended it.
    @discardableResult
    func press(_ combo: KeyCombo, repeatCount: Int, shouldAbort: () -> Bool = { false }) async throws -> Int {
        inputSources.prepareForTyping()
        if inputSources.didSwitch { await snooze(0.15) }

        let resolved = try resolve(combo)
        let presses = min(max(repeatCount, 1), 50)
        if shouldAbort() { return 0 }
        var pressed = 0
        await holding(resolved.flags) { flags in
            for index in 0..<presses {
                await press(keyCode: resolved.keyCode, flags: flags)
                pressed += 1
                if index + 1 < presses {
                    await snooze(0.03)
                    if shouldAbort() { return }
                }
            }
        }
        return pressed
    }

    private func press(keyCode: UInt16, flags: CGEventFlags) async {
        let allFlags = flags.union(Self.marks(ofKey: keyCode))
        postKey(keyCode, down: true, flags: allFlags)
        await snooze(0.012)
        postKey(keyCode, down: false, flags: allFlags)
        await snooze(0.012)
    }

    private func postKey(_ keyCode: UInt16, down: Bool, flags: CGEventFlags) {
        keysDown.removeAll { $0 == keyCode }
        if down { keysDown.append(keyCode) }
        let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
        event?.flags = flags
        post(event)
    }

    /// The modifier keys on the left of the keyboard, each with the marks it
    /// leaves on everything that happens while it is down: the general one, and
    /// one that says it is the left key of the two.
    private static let modifierKeys: [(mark: CGEventFlags, keyCode: UInt16, leftMark: UInt64)] = [
        (.maskControl, 59, 0x01), (.maskAlternate, 58, 0x20), (.maskShift, 56, 0x02), (.maskCommand, 55, 0x08),
    ]

    /// Holds modifier keys down while `body` runs, the way a hand would.
    ///
    /// For most apps the marks on the other events are enough, but some parts of
    /// macOS wait for the keys themselves: the app switcher, for one, stays open
    /// until Command comes up. The Fn key is only ever a mark, because pressing
    /// it can open the emoji picker.
    private func holding(_ flags: CGEventFlags, _ body: (CGEventFlags) async -> Void) async {
        let keys = Self.modifierKeys.filter { flags.contains($0.mark) }
        var held = flags.intersection(.maskSecondaryFn)
        for key in keys {
            held.formUnion([key.mark, CGEventFlags(rawValue: key.leftMark)])
            postKey(key.keyCode, down: true, flags: held)
            await snooze(0.01)
        }
        await body(held)
        for key in keys.reversed() {
            held.subtract([key.mark, CGEventFlags(rawValue: key.leftMark)])
            postKey(key.keyCode, down: false, flags: held)
            await snooze(0.01)
        }
    }

    /// Arrow, function and similar keys carry marks of their own. Without them
    /// macOS does not recognise its shortcuts, such as Control-Right for the next desktop.
    static func marks(ofKey keyCode: UInt16) -> CGEventFlags {
        // A private source, so that keys the user happens to be holding do not count.
        let blank = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: keyCode, keyDown: true)
        return blank?.flags.intersection([.maskSecondaryFn, .maskNumericPad]) ?? []
    }

    /// The physical key and modifier flags that produce a shortcut on the current layout.
    func resolve(_ combo: KeyCombo) throws -> (keyCode: UInt16, flags: CGEventFlags) {
        var flags = Self.eventFlags(for: combo.modifiers)
        switch combo.key {
        case .named(let key):
            return (key.keyCode, flags)
        case .character(let character):
            // With Command held, some layouts stop telling shifted characters
            // apart ("+" becomes "="), so the plain lookup is the second try.
            let commandHeld = combo.modifiers.contains(.command)
            if let found = KeyboardLayout.key(for: character, commandHeld: commandHeld)
                ?? (commandHeld ? KeyboardLayout.key(for: character, commandHeld: false) : nil) {
                // Where digits need Shift, as in France, ⌘3 is still pressed without it.
                // With it, it would be ⇧⌘3, which takes a picture of the screen.
                if found.needsShift, !(commandHeld && character.isNumber) { flags.insert(.maskShift) }
                return (found.keyCode, flags)
            }
            // Shortcuts work by the place of the key on layouts that lack the letter.
            // Without ⌘ or ⌃ that place would type something else altogether.
            if commandHeld || combo.modifiers.contains(.control), let fallback = USKeyboard.keyCodes[character] {
                return (fallback, flags)
            }
            throw InputError(description: "This keyboard has no key for “\(character)”. To enter that character, use type_text.")
        }
    }

    static func eventFlags(for modifiers: Set<KeyModifier>) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    /// Puts back the user's input method if it was switched for typing.
    func restoreInputSource() {
        inputSources.restore()
    }
}

/// Looks up which physical key types a character on the keyboard layout in use.
///
/// Shortcuts must be sent as physical keys, and the same character sits on
/// different keys on different layouts (A and Q swap on a French keyboard).
@MainActor
enum KeyboardLayout {
    /// The main block of keys. The numeric keypad is left out so that digits
    /// resolve to the number row.
    private static let candidateKeyCodes: [UInt16] = (0...50).map { UInt16($0) }.filter { ![36, 48, 49].contains($0) }

    static func key(for character: Character, commandHeld: Bool) -> (keyCode: UInt16, needsShift: Bool)? {
        let inputSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        let target = String(character)
        let keyboardType = UInt32(LMGetKbdType())

        return layoutData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (keyCode: UInt16, needsShift: Bool)? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for needsShift in [false, true] {
                var modifiers: UInt32 = 0
                if needsShift { modifiers |= UInt32(shiftKey >> 8) }
                if commandHeld { modifiers |= UInt32(cmdKey >> 8) }
                for keyCode in candidateKeyCodes
                where translate(keyCode: keyCode, modifiers: modifiers, layout: layout, keyboardType: keyboardType) == target {
                    return (keyCode, needsShift)
                }
            }
            return nil
        }
    }

    /// What a key types by itself on the layout in use, for showing it, e.g. "k".
    /// A dead key (such as ^ on a French keyboard) gives the accent it adds.
    nonisolated static func character(forKeyCode keyCode: UInt16) -> String? {
        let inputSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        return layoutData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, keyboardType,
                                        OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                        characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }

    /// What a key types, or nil for a dead key (one that only modifies the next key).
    private static func translate(keyCode: UInt16, modifiers: UInt32,
                                  layout: UnsafePointer<UCKeyboardLayout>, keyboardType: UInt32) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), modifiers, keyboardType,
                                    0, &deadKeyState, characters.count, &length, &characters)
        guard status == noErr, deadKeyState == 0, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}

/// Input methods (for example a transliteration keyboard) rewrite keystrokes as
/// they are typed. While Claude types, a plain keyboard layout is selected, and
/// the user's choice is put back afterwards.
@MainActor
final class InputSourceGuard {
    private var saved: TISInputSource?
    private(set) var didSwitch = false

    func prepareForTyping() {
        didSwitch = false
        guard !SafeMode.isOn else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(current, kTISPropertyInputSourceType) else { return }
        let type = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue()
        if CFEqual(type, kTISTypeKeyboardLayout) { return }

        guard let plain = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        if saved == nil { saved = current }
        if TISSelectInputSource(plain) == noErr {
            didSwitch = true
            Log.write("Switched to a plain keyboard layout while typing")
        }
    }

    func restore() {
        guard let saved else { return }
        TISSelectInputSource(saved)
        self.saved = nil
        didSwitch = false
    }
}
