import Foundation

/// A short, friendly line for something Claude is doing, shown in the transcript.
struct ActionDescription: Equatable {
    var title: String
    /// SF Symbol name.
    var symbol: String
}

enum ActionDescriber {
    /// "mcp__wingsuit__click" gives "click".
    static func shortName(_ qualifiedName: String) -> String {
        let prefix = ToolCatalog.qualifiedPrefix
        return qualifiedName.hasPrefix(prefix) ? String(qualifiedName.dropFirst(prefix.count)) : qualifiedName
    }

    static func describe(toolName: String, input: JSONValue) -> ActionDescription {
        let arguments = ToolArguments(input)
        guard let tool = ToolName(rawValue: shortName(toolName)) else {
            return ActionDescription(title: "Working", symbol: "gearshape")
        }

        switch tool {
        case .screenshot:
            return ActionDescription(title: "Looking at your screen", symbol: "eye")

        case .click:
            let clicks = (try? arguments.optionalInt("clicks")) ?? nil
            let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased()
            let title: String
            if button == "right" {
                title = "Right-clicking"
            } else if clicks == 2 {
                title = "Double-clicking"
            } else if clicks == 3 {
                title = "Triple-clicking"
            } else {
                title = "Clicking"
            }
            return ActionDescription(title: title, symbol: "cursorarrow.click")

        case .drag:
            return ActionDescription(title: "Dragging", symbol: "hand.draw")

        case .scroll:
            let direction = ((try? arguments.optionalString("direction")) ?? nil) ?? ""
            let suffix = ToolCatalog.scrollDirections.contains(direction) ? " \(direction)" : ""
            return ActionDescription(title: "Scrolling\(suffix)", symbol: "arrow.up.and.down")

        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            return ActionDescription(title: "Typing “\(preview(text))”", symbol: "keyboard")

        case .pressKey:
            let keys = ((try? arguments.optionalString("keys")) ?? nil) ?? ""
            let shown = (try? KeyCombo.parse(keys))?.spokenString ?? keys
            return ActionDescription(title: "Pressing \(shown.isEmpty ? "a key" : preview(shown))", symbol: "command")

        case .moveMouse:
            return ActionDescription(title: "Moving the pointer", symbol: "cursorarrow.motionlines")

        case .openApp:
            let name = preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: "Opening \(name.isEmpty ? "an app" : name)", symbol: "macwindow")

        case .openURL:
            let address = ((try? arguments.optionalString("url")) ?? nil) ?? ""
            let host = URLComponents(string: address)?.host ?? address
            return ActionDescription(title: "Opening \(preview(host.isEmpty ? "a web page" : host, limit: 50))", symbol: "globe")

        case .wait:
            return ActionDescription(title: "Waiting a moment", symbol: "hourglass")

        case .highlight:
            let items = ((try? arguments.optionalArray("items")) ?? nil) ?? []
            let first = items.first.flatMap { (try? ToolArguments($0).optionalString("label")) ?? nil }
            let label = preview(first ?? "", limit: 40)
            var title = label.isEmpty ? "Showing you where" : "Circling “\(label)”"
            if !label.isEmpty, items.count > 1 { title += " and \(items.count - 1) more" }
            return ActionDescription(title: title, symbol: "scope")

        case .clearHighlights:
            return ActionDescription(title: "Clearing the circles", symbol: "circle.dashed")

        case .requestApproval:
            return ActionDescription(title: "Asking for your OK", symbol: "hand.raised")
        }
    }

    /// What the user is asked to allow when every action needs their OK.
    /// The spots it mentions are circled on the screen meanwhile.
    static func approvalQuestion(toolName: String, input: JSONValue) -> String {
        let arguments = ToolArguments(input)
        guard let tool = ToolName(rawValue: shortName(toolName)) else { return "Do the next step" }
        switch tool {
        case .click:
            // The click exactly as it is made: the button, how many times, and the keys held.
            let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased() ?? "left"
            let clicks = min(max(((try? arguments.optionalInt("clicks")) ?? nil) ?? 1, 1), 3)
            let names = ((try? arguments.optionalArray("modifiers")) ?? nil) ?? []
            let held = Set(names.compactMap { $0.stringValue.flatMap { KeyModifier.aliases[$0.lowercased()] } })
            let count = ["click", "double-click", "triple-click"][clicks - 1]
            var verb: String
            switch button {
            case "right": verb = clicks == 1 ? "right-click" : "right \(count)"
            case "middle": verb = clicks == 1 ? "middle-click" : "middle \(count)"
            default: verb = count
            }
            verb = (KeyModifier.displayOrder.filter(held.contains).map(\.spokenName) + [verb]).joined(separator: "-")
            return verb.prefix(1).uppercased() + verb.dropFirst() + " the circled spot"
        case .drag:
            return "Drag from circle 1 to circle 2"
        case .scroll:
            let direction = ((try? arguments.optionalString("direction")) ?? nil)?.lowercased() ?? ""
            let way = ToolCatalog.scrollDirections.contains(direction) ? " \(direction)" : ""
            return "Scroll\(way) at the circled spot"
        case .moveMouse:
            return "Move the pointer to the circled spot"
        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            let pressesReturn = ((try? arguments.optionalBool("press_enter")) ?? nil) ?? false
            return typingQuestion(text, pressesReturn: pressesReturn)
        case .pressKey:
            let keys = ((try? arguments.optionalString("keys")) ?? nil) ?? ""
            let shown = (try? KeyCombo.parse(keys))?.spokenString ?? keys
            let times = min(max(((try? arguments.optionalInt("repeat")) ?? nil) ?? 1, 1), 50)
            return "Press \(shown.isEmpty ? "a key" : preview(shown))\(times > 1 ? " \(times) times" : "")"
        case .openApp:
            let name = preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 60)
            return "Open \(name.isEmpty ? "an app" : name)"
        case .openURL:
            let address = preview(((try? arguments.optionalString("url")) ?? nil) ?? "", limit: 160)
            return "Open \(address.isEmpty ? "a web page" : address)"
        case .screenshot, .wait, .highlight, .clearHighlights, .requestApproval:
            return describe(toolName: toolName, input: input).title
        }
    }

    /// What typing `text` does, for the user to allow. A line break in it presses
    /// Return, which sends what is in a chat, and a tab moves to the next field,
    /// so both are shown where they are, along with a Return pressed at the end.
    static func typingQuestion(_ text: String, pressesReturn: Bool, limit: Int = 200) -> String {
        let breaks = text.filter(\.isNewline).count
        let tabs = text.filter { $0 == "\t" }.count
        // Nothing but line breaks: only Return is pressed.
        if breaks == text.count {
            let returns = breaks + (pressesReturn ? 1 : 0)
            return returns == 0 ? "Type some text" : returns == 1 ? "Press Return" : "Press Return \(returns) times"
        }
        var shown = ""
        var afterMark = false
        for character in text {
            let mark: String? = character.isNewline ? "⏎" : character == "\t" ? "⇥" : nil
            if let mark {
                if !afterMark, !shown.isEmpty { shown += " " }
                shown += mark
                afterMark = true
            } else {
                if afterMark { shown += " " }
                shown.append(character)
                afterMark = false
            }
        }
        var question = shown.count > limit
            ? "Type “\(shown.prefix(limit))…” (\(text.count) characters)"
            : "Type “\(shown)”"
        // Counted in full, as some may be past the part shown.
        func pressing(_ key: String, at mark: String, _ count: Int) -> String? {
            count == 0 ? nil : count == 1 ? "\(key) at \(mark)" : "\(key) at each \(mark) (\(count) times)"
        }
        let keys = [pressing("Tab", at: "⇥", tabs), pressing("Return", at: "⏎", breaks)].compactMap { $0 }
        if !keys.isEmpty { question += ", pressing " + keys.joined(separator: " and ") }
        if pressesReturn { question += ", then press Return" }
        return question
    }

    /// One line, shortened, safe to show in a small row.
    static func preview(_ text: String, limit: Int = 48) -> String {
        let singleLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard singleLine.count > limit else { return singleLine }
        return String(singleLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
