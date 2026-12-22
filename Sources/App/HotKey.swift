import AppKit
import Carbon.HIToolbox

/// The keyboard shortcut that summons the app: press it once to talk, or twice to open the bar.
/// With "Press once to talk" off, or while voice can't work, tap it to open the bar, and hold it to talk.
struct HotKeyChoice: Equatable, Identifiable {
    /// How it is saved, e.g. "control-shift-space", or "keys-40-786432" for one the user recorded.
    let id: String
    let keyCode: UInt32
    /// Only Control, Option, Shift and Command.
    let modifiers: NSEvent.ModifierFlags

    private init(id: String, keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Any combination of keys, for example one recorded in Settings.
    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        let relevant = modifiers.intersection(SystemShortcut.relevantModifiers)
        if let known = Self.all.first(where: { $0.keyCode == keyCode && $0.modifiers == relevant }) {
            self = known
        } else {
            self.init(id: "keys-\(keyCode)-\(relevant.rawValue)", keyCode: keyCode, modifiers: relevant)
        }
    }

    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if modifiers.contains(.command) { value |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { value |= UInt32(shiftKey) }
        if modifiers.contains(.option) { value |= UInt32(optionKey) }
        if modifiers.contains(.control) { value |= UInt32(controlKey) }
        return value
    }

    /// The modifiers in the order Apple writes them, with their symbol and name.
    private var modifierKeys: [(symbol: String, name: String)] {
        var keys: [(symbol: String, name: String)] = []
        if modifiers.contains(.control) { keys.append(("⌃", "Control")) }
        if modifiers.contains(.option) { keys.append(("⌥", "Option")) }
        if modifiers.contains(.shift) { keys.append(("⇧", "Shift")) }
        if modifiers.contains(.command) { keys.append(("⌘", "Command")) }
        return keys
    }

    /// The symbols of the modifiers, in the order Apple writes them, e.g. "⌃⇧".
    static func symbols(of flags: NSEvent.ModifierFlags) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text
    }

    /// The key that goes with the modifiers.
    var key: KeyName { KeyName(keyCode: keyCode) }

    /// Whether `other` is pressed with the same keys. The two shortcuts never share them: one
    /// press would do two things.
    func hasSameKeys(as other: HotKeyChoice?) -> Bool {
        guard let other else { return false }
        return keyCode == other.keyCode
            && modifiers.intersection(SystemShortcut.relevantModifiers) == other.modifiers.intersection(SystemShortcut.relevantModifiers)
    }

    /// The shortcut the way macOS writes it, e.g. "⌃⇧Space".
    var title: String { modifierKeys.map(\.symbol).joined() + key.symbol }

    /// The keys to press: what is printed on each, as on a Mac keyboard, and its name.
    var keys: [(cap: String, name: String)] {
        modifierKeys.map { ("\($0.symbol) \($0.name.lowercased())", $0.name) } + [(key.cap, key.name)]
    }

    /// The shortcut in words, e.g. "Control-Shift-Space".
    var spokenName: String { keys.map(\.name).joined(separator: "-") }

    /// What an `NSMenuItem` needs to show the shortcut beside it, or nil if it can't.
    var menuKeyEquivalent: String? { key.menuKeyEquivalent }

    private static let space: UInt32 = 49

    /// In order of preference. The first one that macOS is not already using becomes the default.
    static let all: [HotKeyChoice] = [
        HotKeyChoice(id: "control-space", keyCode: space, modifiers: [.control]),
        HotKeyChoice(id: "control-shift-space", keyCode: space, modifiers: [.control, .shift]),
        HotKeyChoice(id: "option-shift-space", keyCode: space, modifiers: [.option, .shift]),
        HotKeyChoice(id: "shift-command-space", keyCode: space, modifiers: [.shift, .command]),
        HotKeyChoice(id: "control-option-space", keyCode: space, modifiers: [.control, .option]),
        HotKeyChoice(id: "option-space", keyCode: space, modifiers: [.option]),
    ]

    /// The shortcut saved under `id`, if it is one that can be used.
    static func choice(id: String?) -> HotKeyChoice? {
        guard let id else { return nil }
        if let known = all.first(where: { $0.id == id }) { return known }
        let parts = id.split(separator: "-")
        guard parts.count == 3, parts[0] == "keys", let keyCode = UInt32(parts[1]), keyCode < 128,
              let flags = UInt(parts[2]) else { return nil }
        let choice = HotKeyChoice(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: flags))
        // macOS may have taken it since; the bar then says so, and the user picks another.
        return choice.problem(systemShortcuts: []) == nil ? choice : nil
    }

    /// The first shortcut macOS itself is not using, e.g. for switching keyboard languages or Spotlight.
    static func firstAvailable(systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> HotKeyChoice {
        all.first { !$0.isUsedBySystem(systemShortcuts) } ?? all[1]
    }

    func isUsedBySystem(_ systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> Bool {
        let wanted = modifiers.intersection(SystemShortcut.relevantModifiers)
        return systemShortcuts.contains { $0.keyCode == keyCode && $0.modifiers == wanted }
    }

    /// Why this can't be the shortcut, in a sentence for the user, or nil if it can.
    /// A shortcut that works everywhere takes its keys away from every app, so it
    /// must not be one used for typing, or one that apps use for their own commands.
    func problem(systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> String? {
        if key.named == .escape {
            return "Esc stops Claude, so it can’t be the shortcut."
        }
        let strong = modifiers.intersection([.control, .option, .command])
        let freeStanding = key.isFunctionKey
        if strong.isEmpty, !freeStanding {
            return "Add ⌃, ⌥ or ⌘ to it, so it doesn’t get in the way of typing."
        }
        if strong == [.command], !freeStanding, key.named != .space {
            return "Apps use \(title) for their own commands. Add ⌃ or ⌥ to it."
        }
        if strong == [.option], !freeStanding, key.named != .space {
            return "\(title) is used for typing. Add ⌃ or ⌘ to it."
        }
        if isUsedBySystem(systemShortcuts) {
            return "macOS already uses \(title). Pick another, or switch it off in System Settings › Keyboard › Keyboard Shortcuts."
        }
        return nil
    }
}

/// What a key is called, from its key code. Letters and other characters are
/// looked up in the keyboard layout in use, so they read as they are printed.
struct KeyName: Equatable {
    let keyCode: UInt32
    let named: NamedKey?
    /// For the shortcut written out, e.g. "Space", "↩", "F5" or "K".
    let symbol: String
    /// As printed on the key cap of a Mac keyboard, e.g. "space", "return", "F5" or "K".
    let cap: String
    /// In words, e.g. "Space", "Return", "F5" or "K".
    let name: String
    let isFunctionKey: Bool
    let menuKeyEquivalent: String?

    /// Function keys past F12, which `NamedKey` does not cover.
    private static let higherFunctionKeys: [UInt32: Int] = [105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20]
    private static let keypad: [UInt32: String] = [
        65: ".", 67: "*", 69: "+", 71: "Clear", 75: "/", 76: "Enter", 78: "-", 81: "=",
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
    ]

    init(keyCode: UInt32) {
        self.keyCode = keyCode
        let named = NamedKey.allCases.first { UInt32($0.keyCode) == keyCode }
        self.named = named
        if let named {
            let number = named.rawValue.hasPrefix("f") ? Int(named.rawValue.dropFirst()) : nil
            isFunctionKey = number != nil
            symbol = named.symbol
            name = named.spokenName
            switch named {
            case .space: cap = "space"
            case .returnKey: cap = "return"
            case .tab: cap = "tab"
            case .backspace: cap = "delete"
            case .forwardDelete: cap = "⌦"
            case .escape: cap = "esc"
            case .up, .down, .left, .right: cap = named.symbol
            case .home: cap = "home"
            case .end: cap = "end"
            case .pageUp: cap = "page up"
            case .pageDown: cap = "page down"
            default: cap = named.symbol
            }
            menuKeyEquivalent = Self.menuKeyEquivalent(for: named, functionNumber: number)
        } else if let number = Self.higherFunctionKeys[keyCode] {
            isFunctionKey = true
            symbol = "F\(number)"
            cap = symbol
            name = symbol
            menuKeyEquivalent = UnicodeScalar(NSF1FunctionKey + number - 1).map { String(Character($0)) }
        } else if let printed = Self.keypad[keyCode] {
            isFunctionKey = false
            symbol = "Keypad \(printed)"
            cap = "keypad \(printed.lowercased())"
            name = "Keypad \(printed)"
            menuKeyEquivalent = nil
        } else {
            isFunctionKey = false
            let typed = KeyboardLayout.character(forKeyCode: UInt16(truncatingIfNeeded: keyCode))
            if let typed, typed.count == 1, typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                symbol = typed.uppercased()
                cap = symbol
                name = symbol
                menuKeyEquivalent = typed.lowercased()
            } else {
                symbol = "Key \(keyCode)"
                cap = "key \(keyCode)"
                name = symbol
                menuKeyEquivalent = nil
            }
        }
    }

    private static func menuKeyEquivalent(for key: NamedKey, functionNumber: Int?) -> String? {
        func special(_ code: Int) -> String? { UnicodeScalar(code).map { String(Character($0)) } }
        if let functionNumber { return special(NSF1FunctionKey + functionNumber - 1) }
        switch key {
        case .space: return " "
        case .returnKey: return "\r"
        case .tab: return "\t"
        case .backspace: return special(NSBackspaceCharacter)
        case .forwardDelete: return special(NSDeleteFunctionKey)
        case .escape: return "\u{1b}"
        case .up: return special(NSUpArrowFunctionKey)
        case .down: return special(NSDownArrowFunctionKey)
        case .left: return special(NSLeftArrowFunctionKey)
        case .right: return special(NSRightArrowFunctionKey)
        case .home: return special(NSHomeFunctionKey)
        case .end: return special(NSEndFunctionKey)
        case .pageUp: return special(NSPageUpFunctionKey)
        case .pageDown: return special(NSPageDownFunctionKey)
        default: return nil
        }
    }
}

/// A shortcut macOS has claimed for itself in System Settings › Keyboard › Keyboard Shortcuts.
struct SystemShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: NSEvent.ModifierFlags

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// The shortcuts that are switched on. A shortcut registered by an app does
    /// not fire while macOS uses the same keys, so these are avoided.
    static func enabled() -> [SystemShortcut] {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") else { return [] }
        return parse(all)
    }

    static func parse(_ table: [String: Any]) -> [SystemShortcut] {
        var result: [SystemShortcut] = []
        for (_, entry) in table {
            guard let entry = entry as? [String: Any],
                  (entry["enabled"] as? NSNumber)?.boolValue == true,
                  let value = entry["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [NSNumber], parameters.count >= 3 else { continue }
            let keyCode = parameters[1].intValue
            guard keyCode >= 0, keyCode < 0xFFFF else { continue }    // 65535 means "no key"
            let flags = NSEvent.ModifierFlags(rawValue: UInt(truncatingIfNeeded: parameters[2].intValue))
                .intersection(relevantModifiers)
            result.append(SystemShortcut(keyCode: UInt32(keyCode), modifiers: flags))
        }
        return result
    }
}

extension HotKeyChoice {
    /// For "Ask about selected text", in order of preference: the first one that macOS is not
    /// using and that is not the main shortcut becomes the default.
    static let selectionChoices: [HotKeyChoice] = [
        HotKeyChoice(keyCode: 7, modifiers: [.control, .shift]),             // ⌃⇧X
        HotKeyChoice(keyCode: 7, modifiers: [.control, .option]),            // ⌃⌥X
        HotKeyChoice(keyCode: 14, modifiers: [.control, .shift]),            // ⌃⇧E
        HotKeyChoice(keyCode: 7, modifiers: [.control, .option, .shift]),    // ⌃⌥⇧X
    ]

    /// The default shortcut for asking about selected text.
    static func standardForSelection(besides main: HotKeyChoice,
                                     systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> HotKeyChoice {
        selectionChoices.first { !$0.hasSameKeys(as: main) && !$0.isUsedBySystem(systemShortcuts) }
            ?? selectionChoices.first { !$0.hasSameKeys(as: main) } ?? selectionChoices[0]
    }

    /// How "Ask about selected text" is saved when it is switched off.
    static let offID = "off"
}

/// Registers the app's system-wide shortcuts: the main one, which reports when it goes down and
/// comes back up, and the one that asks about selected text. One handler serves both; each has
/// a number of its own, which no other `HotKeyCenter` uses.
@MainActor
final class HotKeyCenter {
    enum Slot: CaseIterable {
        case main, selection
    }

    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?
    /// The shortcut that asks about selected text was pressed.
    var onSelectionPressed: (() -> Void)?

    // Also read when the center goes away.
    nonisolated(unsafe) private var references: [Slot: EventHotKeyRef] = [:]
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?
    private(set) var registeredChoices: [Slot: HotKeyChoice] = [:]
    /// The main shortcut.
    var registered: HotKeyChoice? { registeredChoices[.main] }

    /// The shortcuts whose keys Claude is pressing at this moment, for the app in front. They stay chosen, and macOS
    /// has their keys back.
    private var aside: Set<Slot> = []

    private static let signature: OSType = 0x574E_4753    // "WNGS"
    private static var nextNumber: UInt32 = 0
    /// Carbon's number for each slot, different in every `HotKeyCenter`.
    let numbers: [Slot: UInt32]

    init() {
        Self.nextNumber += 2
        numbers = [.main: Self.nextNumber - 1, .selection: Self.nextNumber]
    }

    deinit {
        // A handler left behind would be handed this center after it is gone.
        for reference in references.values { UnregisterEventHotKey(reference) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    /// Returns false if macOS refused the shortcut.
    @discardableResult
    func register(_ choice: HotKeyChoice) -> Bool {
        register(choice, for: .main)
    }

    /// Puts `choice` in a slot, in place of what was there. Returns false if macOS refused it.
    @discardableResult
    func register(_ choice: HotKeyChoice, for slot: Slot) -> Bool {
        unregister(slot)
        installHandlerIfNeeded()

        let status = claim(choice, for: slot)
        let what = slot == .main ? "Shortcut" : "Shortcut for selected text"
        guard status == noErr else {
            Log.write("\(what) \(choice.title) could not be registered (\(status))")
            return false
        }
        registeredChoices[slot] = choice
        Log.write("\(what) registered: \(choice.title)")
        return true
    }

    /// Asks macOS for the keys.
    private func claim(_ choice: HotKeyChoice, for slot: Slot) -> OSStatus {
        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: numbers[slot] ?? 0)
        let status = RegisterEventHotKey(choice.keyCode, choice.carbonModifiers, identifier,
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr else { return status }
        references[slot] = reference
        return reference == nil ? OSStatus(eventInternalErr) : noErr
    }

    /// Gives back the main shortcut.
    func unregister() {
        unregister(.main)
    }

    func unregister(_ slot: Slot) {
        if let reference = references[slot] { UnregisterEventHotKey(reference) }
        references[slot] = nil
        registeredChoices[slot] = nil
        aside.remove(slot)
    }

    /// The shortcuts that pressing these keys sets off, whoever presses them.
    func slots(withKey keyCode: UInt32, _ modifiers: NSEvent.ModifierFlags) -> [Slot] {
        let held = modifiers.intersection(SystemShortcut.relevantModifiers)
        return Slot.allCases.filter { slot in
            registeredChoices[slot].map { $0.keyCode == keyCode && $0.modifiers.intersection(SystemShortcut.relevantModifiers) == held } ?? false
        }
    }

    /// Lets the keys of these shortcuts through to the app in front, until `comeBack`.
    func stepAside(_ slots: [Slot]) {
        for slot in slots {
            guard let reference = references[slot] else { continue }
            UnregisterEventHotKey(reference)
            references[slot] = nil
            aside.insert(slot)
        }
    }

    /// Those that stepped aside work again. False if macOS refuses one: then it is no longer registered.
    @discardableResult
    func comeBack() -> Bool {
        var worked = true
        for slot in aside {
            guard let choice = registeredChoices[slot], claim(choice, for: slot) != noErr else { continue }
            registeredChoices[slot] = nil
            worked = false
        }
        aside = []
        return worked
    }

    /// Whether macOS hands Wingsuit the keys of this shortcut now.
    func isListening(for slot: Slot) -> Bool { references[slot] != nil }

    func unregisterAll() {
        for slot in Slot.allCases { unregister(slot) }
    }

    /// Gives back every shortcut and stops listening, for a center that is no longer needed.
    func invalidate() {
        unregisterAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }

    /// Passes a press or release on to whoever wants it. Returns false if the number is not one of this center's.
    @discardableResult
    func dispatch(number: UInt32, pressed: Bool) -> Bool {
        guard let slot = numbers.first(where: { $0.value == number })?.key else { return false }
        switch (slot, pressed) {
        case (.main, true): onPressed?()
        case (.main, false): onReleased?()
        case (.selection, true): onSelectionPressed?()
        case (.selection, false): break
        }
        return true
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let fetched = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                            EventParamType(typeEventHotKeyID), nil,
                                            MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard fetched == noErr, identifier.signature == HotKeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let kind = GetEventKind(event)
            guard kind == UInt32(kEventHotKeyPressed) || kind == UInt32(kEventHotKeyReleased) else {
                return OSStatus(eventNotHandledErr)
            }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let number = identifier.id
            // Carbon delivers these on the main thread, from the main run loop.
            let handled = MainActor.assumeIsolated {
                center.dispatch(number: number, pressed: kind == UInt32(kEventHotKeyPressed))
            }
            // Another center's shortcut: it has a handler of its own.
            return handled ? noErr : OSStatus(eventNotHandledErr)
        }, eventTypes.count, &eventTypes, context, &handlerRef)
        if status != noErr {
            Log.write("Shortcut handler could not be installed (\(status))")
        }
    }
}
