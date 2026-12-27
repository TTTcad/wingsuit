import CoreGraphics
import Foundation

/// The few words that say what Claude is doing, such as “Opening Settings”: beside its cursor,
/// and in the chat's status line. They are Claude's own, given along with the action, or else
/// plain ones worked out here, such as “Clicking”.
enum ActionLabel {
    /// The argument every action can have, for Claude's own words.
    static let argument = "label"
    /// As many characters as fit beside the cursor without getting in the way.
    static let longest = 40

    /// The words for an action.
    static func words(_ tool: ToolName, _ arguments: ToolArguments) -> String {
        given(in: arguments) ?? standard(tool, arguments)
    }

    /// The words Claude gave, fit to show. Nil if it gave none: that never keeps an action from being done.
    static func given(in arguments: ToolArguments) -> String? {
        ((try? arguments.optionalString(argument)) ?? nil).flatMap(cleaned)
    }

    /// `text` on one line, without anything that isn't text, and not too long. Nil if nothing is left of it.
    static func cleaned(_ text: String) -> String? {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                kept.append(" ")
            case .format:
                // What joins the parts of some emoji stays. The others hide in a text, or turn it around.
                if scalar == "\u{200D}" { kept.append(scalar) }
            case .surrogate, .privateUse, .unassigned:
                break
            default:
                kept.append(scalar)
            }
        }
        var words = String(kept).split(separator: " ").joined(separator: " ")
        // Quotes around all of it, and dots at the end: the status line adds its own.
        for (opening, closing) in [("“", "”"), ("\"", "\""), ("«", "»"), ("‘", "’"), ("'", "'")] as [(Character, Character)]
        where words.count > 2 && words.first == opening && words.last == closing {
            words = String(words.dropFirst().dropLast())
        }
        while let last = words.last, " ….,;:".contains(last) { words.removeLast() }
        while words.first == " " { words.removeFirst() }
        guard words.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return capitalized(MemoryRowWording.shortened(words, limit: longest))
    }

    /// With a capital first letter, unless the first word has one of its own, as “iPhone” does.
    private static func capitalized(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        guard let first = word.first, first.isLowercase, !word.contains(where: \.isUppercase) else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// The words for an action Claude gave none for. What is typed is never in them.
    static func standard(_ tool: ToolName, _ arguments: ToolArguments) -> String {
        switch tool {
        case .click:
            if ClickHow(arguments).seconds != nil { return "Holding the button" }
            return ActionDescriber.clicking(arguments)
        case .drag: return "Dragging"
        case .scroll: return "Scrolling"
        case .typeText: return "Typing…"
        case .pressKey: return (try? KeyPresses(arguments))?.label ?? "Pressing a key"
        case .moveMouse: return MouseMove.isByAmount(arguments) ? "Moving the mouse" : "Pointing"
        case .chooseMenu: return "Choosing " + ((try? MenuPath(arguments))?.lastTitle ?? "from a menu")
        case .doActions:
            guard let first = (try? ActionBatch.steps(from: .object(arguments.members)))?.first else { return "Working" }
            return words(first.tool, ToolArguments(first.arguments))
        case .wait, .openApp, .openURL, .useApp, .bringToFront, .screenshot, .highlight, .clearHighlights, .requestApproval, .remember, .forget,
             .watchFor, .setTimer, .stopWaiting, .learnTask, .listFiles, .readFile, .changeFiles, .newFile, .undoFiles, .startHelper, .waitForHelpers:
            return ActionDescriber.describe(toolName: tool.rawValue, input: .object(arguments.members)).title
        }
    }

    /// The chat's status line for something Claude does: the same words as beside its cursor.
    static func status(toolName: String, input: JSONValue) -> String {
        guard let tool = ToolName(rawValue: ActionDescriber.shortName(toolName)) else {
            return status(ActionDescriber.describe(toolName: toolName, input: input).title)
        }
        guard tool.operatesComputer else { return status(ActionDescriber.describe(toolName: toolName, input: input).title) }
        return status(words(tool, ToolArguments(input)))
    }

    static func status(_ words: String) -> String {
        words.hasSuffix("…") ? words : words + "…"
    }

    // MARK: In the history

    /// Whether a title has a word in common with something Claude typed, give or take its ending, such as the name of a
    /// document that Claude gave it. The history never holds what was typed, so it leaves such a title out. That can cost
    /// it a title now and then, and never keeps one too many. (Claude's own words need no comparing: once it has typed
    /// something, the history keeps none of them. They could say it in other words.)
    static func sharesWords(_ title: String, with typed: [String]) -> Bool {
        let own = pieces(of: title)
        return typed.contains { !own.isDisjoint(with: pieces(of: $0)) }
    }

    /// The words of a text, each by its beginning, without case and accents. Where words aren't set apart by spaces, as
    /// in Chinese, every two characters in a row.
    private static func pieces(of text: String) -> Set<String> {
        var pieces = Set<String>()
        let simple = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        for word in simple.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where word.count >= 2 {
            if word.unicodeScalars.contains(where: runsOn) {
                for (first, second) in zip(word, word.dropFirst()) { pieces.insert(String([first, second])) }
            } else {
                pieces.insert(String(word.prefix(4)))
            }
        }
        return pieces
    }

    /// Whether a character is of a script that sets words apart in its own way, or not at all: Thai, Lao, Burmese and
    /// Khmer, Japanese, Chinese and Korean.
    private static func runsOn(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return true
        default: return false
        }
    }
}

/// Where the label goes, beside the tip of Claude's cursor.
enum LabelPlace {
    /// Room between the arrow and the label, from the tip: the arrow itself lies to the lower right of it.
    static let right = CGSize(width: 15, height: 17)
    /// On the other side the arrow isn't in the way.
    static let left: CGFloat = 8
    static let above: CGFloat = 9
    /// How near to the edges of the display it comes.
    static let margin: CGFloat = 6

    /// Below the tip and to its right, as the Mac shows what a pointer carries; on the other side
    /// where there is no room. Always whole, on the display. Measured from the display's top-left corner.
    static func frame(tip: CGPoint, size: CGSize, display: CGSize) -> CGRect {
        var origin = CGPoint(x: tip.x + right.width, y: tip.y + right.height)
        if origin.x + size.width > display.width - margin { origin.x = tip.x - left - size.width }
        if origin.y + size.height > display.height - margin { origin.y = tip.y - above - size.height }
        // A label wider than the room on either side covers a little of the arrow rather than leave the display.
        origin.x = min(max(origin.x, margin), max(display.width - margin - size.width, margin))
        origin.y = min(max(origin.y, margin), max(display.height - margin - size.height, margin))
        return CGRect(origin: origin, size: size)
    }
}
