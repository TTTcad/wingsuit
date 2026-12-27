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
            if toolName == WebLookup.toolName { return ActionDescription(title: WebLookup.title(input: input), symbol: WebLookup.symbol) }
            return ActionDescription(title: "Working", symbol: "gearshape")
        }
        // Claude's own words for it, such as “Opening Settings”, say more than “Clicking”. What is typed is always shown as it is.
        let label = ActionLabel.given(in: arguments)

        switch tool {
        case .screenshot:
            return ActionDescription(title: "Looking at your screen", symbol: "eye")

        case .click:
            let standard = ClickHow(arguments).seconds == nil ? clicking(arguments) : "Holding the mouse button"
            return ActionDescription(title: label ?? standard, symbol: "cursorarrow.click")

        case .drag:
            return ActionDescription(title: label ?? "Dragging", symbol: "hand.draw")

        case .scroll:
            let direction = ((try? arguments.optionalString("direction")) ?? nil) ?? ""
            let suffix = ToolCatalog.scrollDirections.contains(direction) ? " \(direction)" : ""
            return ActionDescription(title: label ?? "Scrolling\(suffix)", symbol: "arrow.up.and.down")

        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            return ActionDescription(title: "Typing “\(preview(text))”", symbol: "keyboard")

        case .pressKey:
            let keys = ((try? arguments.optionalString("keys")) ?? nil) ?? ""
            let standard = (try? KeyPresses(arguments))?.title ?? "Pressing \(keys.isEmpty ? "a key" : preview(keys))"
            return ActionDescription(title: label ?? standard, symbol: "command")

        case .chooseMenu:
            let path = (try? MenuPath(arguments))?.shown
            return ActionDescription(title: label ?? "Choosing \(path.map { preview($0, limit: 60) } ?? "from a menu")", symbol: "filemenu.and.selection")

        case .moveMouse:
            let standard = MouseMove.isByAmount(arguments) ? "Moving the mouse" : "Moving the pointer"
            return ActionDescription(title: label ?? standard, symbol: "cursorarrow.motionlines")

        case .openApp:
            let name = preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: "Opening \(name.isEmpty ? "an app" : name)", symbol: "macwindow")

        case .openURL:
            let address = ((try? arguments.optionalString("url")) ?? nil) ?? ""
            let host = URLComponents(string: address)?.host ?? address
            return ActionDescription(title: "Opening \(preview(host.isEmpty ? "a web page" : host, limit: 50))", symbol: "globe")

        case .useApp:
            let name = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: name.isEmpty ? "Going back to the whole screen" : "Working in \(name)", symbol: "macwindow.on.rectangle")

        case .bringToFront:
            let name = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: "Bringing \(name.isEmpty ? "the app" : name) to the front", symbol: "macwindow")

        case .wait:
            return ActionDescription(title: "Waiting a moment", symbol: "hourglass")

        case .doActions:
            guard let steps = try? ActionBatch.steps(from: input) else {
                return ActionDescription(title: "Doing a few things", symbol: "list.number")
            }
            let described = steps.map { describe(toolName: $0.tool.rawValue, input: $0.arguments) }
            if described.count == 1, let only = described.first { return only }
            // "Clicking, typing “hello” and pressing Return"
            let titles = described.enumerated().map { index, item in index == 0 ? item.title : inMidSentence(item.title) }
            let title = titles.count <= 3
                ? titles.dropLast().joined(separator: ", ") + " and " + (titles.last ?? "")
                : titles.prefix(2).joined(separator: ", ") + " and \(titles.count - 2) more"
            return ActionDescription(title: title, symbol: "list.number")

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

        case .remember:
            return ActionDescription(title: "Saving to memory", symbol: "brain")

        case .forget:
            return ActionDescription(title: "Removing from memory", symbol: "brain")

        case .watchFor:
            let name = preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: name.isEmpty ? "Starting to watch the screen" : "Watching for “\(name)”", symbol: "eye")

        case .setTimer:
            if let seconds = (try? arguments.optionalDouble("seconds")) ?? nil {
                return ActionDescription(title: "Setting a timer for \(WaitClock.length(seconds))", symbol: WaitWording.timer)
            }
            let time = WaitWording.reminderTime(((try? arguments.optionalString("at")) ?? nil) ?? "")
            return ActionDescription(title: time.isEmpty ? "Setting a timer" : "Setting a reminder for \(time)", symbol: WaitWording.timer)

        case .stopWaiting:
            return ActionDescription(title: "Stopping the wait", symbol: "eye.slash")

        case .listFiles:
            let folder = lastName(arguments, "folder")
            return ActionDescription(title: folder.map { "Looking through \($0)" } ?? "Looking through a folder", symbol: "folder")

        case .readFile:
            return ActionDescription(title: "Reading \(lastName(arguments, "path") ?? "a file")", symbol: "doc.text")

        case .changeFiles:
            guard let list = try? FileChangeInput(input) else { return ActionDescription(title: "Changing files", symbol: "folder.badge.gearshape") }
            return ActionDescription(title: FileWording.sentence(FileCounts(list), .doing), symbol: "folder.badge.gearshape")

        case .newFile:
            return ActionDescription(title: "Making \(lastName(arguments, "path") ?? "a text file")", symbol: "doc.badge.plus")

        case .undoFiles:
            return ActionDescription(title: "Undoing the last change to files", symbol: "arrow.uturn.backward")

        case .learnTask:
            return ActionDescription(title: "Getting ready to watch you", symbol: "eye")

        case .startHelper:
            let name = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return ActionDescription(title: HelperWording.row(app: name.isEmpty ? "an app" : name, label: label ?? ""), symbol: "person.2")

        case .waitForHelpers:
            return ActionDescription(title: HelperWording.waiting(Helpers.atOnce), symbol: "person.2")
        }
    }

    /// What a path leads to, by its name in quotes.
    private static func lastName(_ arguments: ToolArguments, _ key: String) -> String? {
        let path = ((try? arguments.optionalString(key)) ?? nil) ?? ""
        return FolderRules.parts(of: path).last.map { FileWording.quoted($0, limit: 48) }
    }

    /// "Clicking", "Right-clicking" and so on.
    static func clicking(_ arguments: ToolArguments) -> String {
        let clicks = (try? arguments.optionalInt("clicks")) ?? nil
        let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased()
        if button == "right" { return "Right-clicking" }
        return clicks == 2 ? "Double-clicking" : clicks == 3 ? "Triple-clicking" : "Clicking"
    }

    /// Without its capital first letter, unless that belongs to the word, as in “URL”.
    private static func inMidSentence(_ title: String) -> String {
        if let second = title.dropFirst().first, second.isUppercase { return title }
        return title.prefix(1).lowercased() + title.dropFirst()
    }

    /// What the user is asked to allow when every action needs their OK.
    /// The spots it mentions are circled on the screen meanwhile.
    static func approvalQuestion(toolName: String, input: JSONValue) -> String {
        guard let tool = ToolName(rawValue: shortName(toolName)) else { return "Do the next step" }
        if tool == .doActions { return listQuestion(input) }
        return lines([ActionBatch.Step(tool: tool, arguments: input)], typingLimit: 200).first ?? "Do the next step"
    }

    /// One question for a whole list of actions, one numbered line each. When
    /// more than one spot is circled, each line says which circles are its own.
    static func listQuestion(_ input: JSONValue) -> String {
        guard let steps = try? ActionBatch.steps(from: input), !steps.isEmpty else { return "Do a few things" }
        if steps.count == 1 { return lines(steps, typingLimit: 200).first ?? "Do a few things" }
        let numbered = lines(steps, typingLimit: 80).enumerated().map { "\($0.offset + 1). \($0.element)" }
        return "Do these \(steps.count) things, one after another:\n" + numbered.joined(separator: "\n")
    }

    /// What each action does, in words for the user. Spots at the same place share a
    /// circle (see `ActionBatch.circleNumbers`), the way they are shown on the screen.
    private static func lines(_ steps: [ActionBatch.Step], typingLimit: Int) -> [String] {
        let numbers = ActionBatch.circleNumbers(ActionBatch.spots(steps))
        let numbered = Set(numbers).count > 1
        var shown = Set<Int>()
        var next = 0
        return steps.map { step in
            let count = ActionBatch.spotCount(step)
            let own = Array(numbers[next..<next + count])
            next += count
            let again = count > 0 && own.allSatisfy(shown.contains)
            shown.formUnion(own)
            return question(step.tool, step.arguments, circles: numbered && count > 0 ? own : nil, again: again,
                            typingLimit: typingLimit)
        }
    }

    /// `circles`: the numbers of the circles that show where the action is, when there are
    /// several. `again`: an earlier action of the same question works on that spot too.
    private static func question(_ tool: ToolName, _ input: JSONValue, circles: [Int]?, again: Bool = false,
                                 typingLimit: Int = 200) -> String {
        let arguments = ToolArguments(input)
        let spot = (circles?.first.map { "circle \($0)" } ?? "the circled spot") + (again ? " again" : "")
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
            let how = ClickHow(arguments)
            return verb.prefix(1).uppercased() + verb.dropFirst() + " " + (how.inPlace ? "without moving the mouse" : spot)
                + (how.seconds.map { " and hold for \(HandTiming.words($0))" } ?? "")
        case .drag:
            // The left button goes without saying.
            let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased() ?? "left"
            let with = ToolCatalog.mouseButtons.contains(button) && button != "left" ? " with the \(button) button" : ""
            // Without numbers, the drag's two ends are the one circle showing.
            guard let ends = circles, ends.count == 2, ends[0] != ends[1] else {
                return "Drag\(with) at \(circles?.first.map { "circle \($0)" } ?? "the circled spot")"
            }
            return "Drag\(with) from circle \(ends[0]) to circle \(ends[1])"
        case .scroll:
            let direction = ((try? arguments.optionalString("direction")) ?? nil)?.lowercased() ?? ""
            let way = ToolCatalog.scrollDirections.contains(direction) ? " \(direction)" : ""
            return "Scroll\(way) at \(spot)"
        case .moveMouse:
            if MouseMove.isByAmount(arguments) {
                return "Move the mouse \((try? MouseMove.amount(arguments))??.words ?? "a little")"
            }
            return "Move the pointer to \(spot)"
        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            let pressesReturn = ((try? arguments.optionalBool("press_enter")) ?? nil) ?? false
            return typingQuestion(text, pressesReturn: pressesReturn, limit: typingLimit)
        case .pressKey:
            if let keys = try? KeyPresses(arguments) { return keys.question }
            let keys = ((try? arguments.optionalString("keys")) ?? nil) ?? ""
            return "Press \(keys.isEmpty ? "a key" : preview(keys))"
        case .chooseMenu:
            let app = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return "Choose \((try? MenuPath(arguments))?.shown ?? "something from a menu")" + (app.isEmpty ? "" : " in \(app)")
        case .openApp:
            let name = preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 60)
            return "Open \(name.isEmpty ? "an app" : name)"
        case .openURL:
            let address = preview(((try? arguments.optionalString("url")) ?? nil) ?? "", limit: 160)
            return "Open \(address.isEmpty ? "a web page" : address)"
        case .useApp:
            let name = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 60)
            return name.isEmpty ? "Go back to the whole screen" : "Work in \(name), in the background"
        case .bringToFront:
            let name = preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 60)
            return "Bring \(name.isEmpty ? "the app" : name) to the front"
        case .wait:
            let seconds = min(max(((try? arguments.optionalDouble("seconds")) ?? nil) ?? 1, 0.2), 10)
            if abs(seconds - 1) < 0.05 { return "Wait a second" }
            let shown = seconds == seconds.rounded() ? String(Int(seconds)) : String(format: "%.1f", seconds)
            return "Wait \(shown) seconds"
        case .doActions:
            return listQuestion(input)
        case .screenshot, .highlight, .clearHighlights, .requestApproval, .remember, .forget, .watchFor, .setTimer, .stopWaiting, .learnTask,
             .listFiles, .readFile, .changeFiles, .newFile, .undoFiles, .startHelper, .waitForHelpers:
            return describe(toolName: tool.rawValue, input: input).title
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
