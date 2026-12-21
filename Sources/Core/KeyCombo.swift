import Foundation

enum KeyModifier: String, CaseIterable, Hashable {
    case command, shift, option, control, function

    var symbol: String {
        switch self {
        case .function: return "fn "
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    /// The key's name, for people who do not read the symbols.
    var spokenName: String {
        switch self {
        case .function: return "Fn"
        case .control: return "Control"
        case .option: return "Option"
        case .shift: return "Shift"
        case .command: return "Command"
        }
    }

    /// The order Apple writes modifiers in.
    static let displayOrder: [KeyModifier] = [.function, .control, .option, .shift, .command]

    static let aliases: [String: KeyModifier] = [
        "cmd": .command, "command": .command, "meta": .command, "super": .command, "win": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "alt": .option, "option": .option, "opt": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "⌃": .control,
        "fn": .function, "function": .function,
    ]
}

/// Keys that sit in the same physical place on every keyboard layout.
enum NamedKey: String, CaseIterable {
    case returnKey, tab, space, backspace, forwardDelete, escape
    case up, down, left, right, home, end, pageUp, pageDown
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12

    /// macOS virtual key code.
    var keyCode: UInt16 {
        switch self {
        case .returnKey: return 36
        case .tab: return 48
        case .space: return 49
        case .backspace: return 51
        case .escape: return 53
        case .forwardDelete: return 117
        case .home: return 115
        case .end: return 119
        case .pageUp: return 116
        case .pageDown: return 121
        case .left: return 123
        case .right: return 124
        case .down: return 125
        case .up: return 126
        case .f1: return 122
        case .f2: return 120
        case .f3: return 99
        case .f4: return 118
        case .f5: return 96
        case .f6: return 97
        case .f7: return 98
        case .f8: return 100
        case .f9: return 101
        case .f10: return 109
        case .f11: return 103
        case .f12: return 111
        }
    }

    var symbol: String {
        switch self {
        case .returnKey: return "↩"
        case .tab: return "⇥"
        case .space: return "Space"
        case .backspace: return "⌫"
        case .forwardDelete: return "⌦"
        case .escape: return "⎋"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        default: return rawValue.uppercased()
        }
    }

    /// What is printed on the key, or what people call it.
    var spokenName: String {
        switch self {
        case .returnKey: return "Return"
        case .tab: return "Tab"
        case .space: return "Space"
        case .backspace: return "Delete"
        case .forwardDelete: return "Forward Delete"
        case .escape: return "Esc"
        case .up: return "Up Arrow"
        case .down: return "Down Arrow"
        case .left: return "Left Arrow"
        case .right: return "Right Arrow"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        default: return rawValue.uppercased()
        }
    }

    /// Lower-case names with separators removed.
    static let aliases: [String: NamedKey] = {
        var table: [String: NamedKey] = [
            "return": .returnKey, "enter": .returnKey, "kpenter": .returnKey,
            "tab": .tab,
            "space": .space, "spacebar": .space,
            "backspace": .backspace, "delete": .backspace,
            "forwarddelete": .forwardDelete, "fwddelete": .forwardDelete, "del": .forwardDelete,
            "escape": .escape, "esc": .escape,
            "up": .up, "uparrow": .up, "arrowup": .up,
            "down": .down, "downarrow": .down, "arrowdown": .down,
            "left": .left, "leftarrow": .left, "arrowleft": .left,
            "right": .right, "rightarrow": .right, "arrowright": .right,
            "home": .home, "end": .end,
            "pageup": .pageUp, "pgup": .pageUp, "prior": .pageUp,
            "pagedown": .pageDown, "pgdn": .pageDown, "pgdown": .pageDown, "next": .pageDown,
        ]
        for number in 1...12 {
            table["f\(number)"] = NamedKey(rawValue: "f\(number)")
        }
        return table
    }()
}

enum KeyTarget: Equatable {
    case named(NamedKey)
    /// A printable character, lower-cased. Which physical key produces it depends on the layout.
    case character(Character)
}

struct KeyCombo: Equatable {
    var modifiers: Set<KeyModifier>
    var key: KeyTarget

    struct ParseError: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    /// Spelled-out names for punctuation, so "cmd+plus" works as well as "cmd++".
    static let characterAliases: [String: Character] = [
        "plus": "+", "minus": "-", "hyphen": "-", "equal": "=", "equals": "=",
        "comma": ",", "period": ".", "dot": ".", "slash": "/", "backslash": "\\",
        "semicolon": ";", "quote": "'", "apostrophe": "'", "backtick": "`", "grave": "`",
        "leftbracket": "[", "bracketleft": "[", "rightbracket": "]", "bracketright": "]",
    ]

    /// Parses text such as "cmd+shift+t", "Return", "ctrl+a" or "page_down".
    static func parse(_ text: String) throws -> KeyCombo {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ParseError(description: "No key was given.")
        }

        // "+" separates the parts, but can also be the key itself.
        var parts: [String]
        if trimmed == "+" {
            parts = ["+"]
        } else if trimmed.hasSuffix("++") {
            parts = trimmed.dropLast(2).split(separator: "+", omittingEmptySubsequences: false).map(String.init) + ["+"]
        } else {
            parts = trimmed.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        }
        parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.contains(where: \.isEmpty) else {
            throw ParseError(description: "\"\(trimmed)\" is not a valid shortcut. Write it like cmd+t.")
        }

        let keyToken = parts.removeLast()
        var modifiers = Set<KeyModifier>()
        for part in parts {
            guard let modifier = KeyModifier.aliases[part.lowercased()] else {
                throw ParseError(description: "Unknown modifier \"\(part)\". Use cmd, shift, alt, ctrl or fn.")
            }
            modifiers.insert(modifier)
        }

        if keyToken.count == 1, let character = keyToken.lowercased().first {
            // "G" by itself is the capital letter. In "cmd+C" the capital is only a way of writing.
            if modifiers.isEmpty, keyToken != String(character) { modifiers.insert(.shift) }
            return KeyCombo(modifiers: modifiers, key: .character(character))
        }

        let normalized = keyToken.lowercased().filter { $0 != "_" && $0 != "-" && $0 != " " }
        if let named = NamedKey.aliases[normalized] {
            return KeyCombo(modifiers: modifiers, key: .named(named))
        }
        if let character = characterAliases[normalized] {
            return KeyCombo(modifiers: modifiers, key: .character(character))
        }
        if KeyModifier.aliases[normalized] != nil {
            throw ParseError(description: "\"\(trimmed)\" has only modifier keys. Add the key to press, like cmd+c.")
        }
        throw ParseError(description: "Unknown key \"\(keyToken)\".")
    }

    /// The shortcut the way macOS writes it, for example ⇧⌘Z.
    var displayString: String {
        let prefix = KeyModifier.displayOrder.filter(modifiers.contains).map(\.symbol).joined()
        switch key {
        case .named(let named): return prefix + named.symbol
        case .character(let character): return prefix + String(character).uppercased()
        }
    }

    /// The shortcut in words, for example Shift-Command-Z.
    var spokenString: String {
        let names = KeyModifier.displayOrder.filter(modifiers.contains).map(\.spokenName)
        let last: String
        switch key {
        case .named(let named): last = named.spokenName
        case .character(let character): last = String(character).uppercased()
        }
        return (names + [last]).joined(separator: "-")
    }
}

/// Key codes for the US layout. Used only when the current layout has no key
/// for a character (for example a Cyrillic layout asked for ⌘C).
enum USKeyboard {
    static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
    ]
}
