import Foundation

/// do_actions: a short list of actions Claude is sure of, carried out one after
/// another in a single tool call, with one screenshot at the end.
enum ActionBatch {
    static let maximumActions = 10
    /// The tools a list can hold, by the name Claude gives in "action".
    static let tools: [ToolName] = [.click, .drag, .scroll, .typeText, .pressKey, .chooseMenu, .moveMouse, .wait]

    /// One action of the list.
    struct Step: Equatable {
        var tool: ToolName
        /// Its arguments, the same as for the tool by itself.
        var arguments: JSONValue
    }

    /// How far a list got: its first `done` actions were done, in order, and the one at
    /// `failedAt`, if any, was tried and did not work. The others were not done.
    struct Progress: Equatable {
        var done: Int
        var failedAt: Int?
    }

    /// Why a list cannot be carried out, in words for Claude.
    struct Problem: Error, Equatable, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// Reads the list Claude sent. Each action's own arguments are checked
    /// afterwards, the way the tool of that name checks them.
    static func steps(from input: JSONValue) throws -> [Step] {
        let list: [JSONValue]
        do {
            list = try ToolArguments(input).array("actions")
        } catch let error as ToolArguments.ArgumentError {
            throw Problem(error.description)
        }
        guard !list.isEmpty else {
            throw Problem("\"actions\" is empty. Give at least one action.")
        }
        guard list.count <= maximumActions else {
            throw Problem("\"actions\" holds \(list.count) actions. Give at most \(maximumActions) at a time.")
        }
        return try list.enumerated().map { index, item in
            let number = index + 1
            guard var members = item.objectValue else {
                throw Problem("Action \(number) must be an object, such as {\"action\": \"click\", \"x\": 100, \"y\": 200}.")
            }
            guard let name = members["action"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !name.isEmpty else {
                throw Problem("Action \(number) has no \"action\". It must be one of \(toolList).")
            }
            guard let tool = ToolName(rawValue: ActionDescriber.shortName(name)), tools.contains(tool) else {
                throw Problem("Action \(number): “\(ActionDescriber.preview(name, limit: 40))” cannot be part of a list. It must be one of \(toolList).")
            }
            members["action"] = nil
            return Step(tool: tool, arguments: .object(members))
        }
    }

    /// "click, drag, scroll, type_text, press_key, choose_menu, move_mouse or wait"
    static var toolList: String {
        let names = tools.map(\.rawValue)
        return names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "")
    }

    /// What to tell Claude about an action that is not right, naming it.
    static func problem(at index: Int, _ step: Step, _ message: String) -> String {
        "Action \(index + 1) (\(step.tool.rawValue)): \(message)"
    }

    /// Whether a list does anything on the computer. Waiting does not, so a list of
    /// nothing but waits is treated like a wait. A list that cannot be read is
    /// treated as one that does, so that every rule for actions applies to it.
    static func operatesComputer(_ input: JSONValue) -> Bool {
        guard let steps = try? steps(from: input) else { return true }
        return steps.contains { $0.tool.operatesComputer }
    }

    /// How many spots on the screen an action works on, which are circled when the user is asked.
    static func spotCount(_ tool: ToolName) -> Int {
        switch tool {
        case .click, .scroll, .moveMouse: return 1
        case .drag: return 2
        default: return 0
        }
    }

    /// The same for one action as Claude gave it: a click made without moving the mouse, and a
    /// movement by an amount, are at no spot of the screenshot.
    static func spotCount(_ step: Step) -> Int {
        let arguments = ToolArguments(step.arguments)
        switch step.tool {
        case .click where ClickHow(arguments).inPlace: return 0
        // By its number, in a window Claude works in in the background.
        case .click where arguments.has("control"), .scroll where arguments.has("control"): return 0
        case .moveMouse where MouseMove.isByAmount(arguments): return 0
        default: return spotCount(step.tool)
        }
    }

    /// A spot in pixels of the screenshot.
    struct Spot: Equatable {
        var x: Double
        var y: Double
    }

    /// The spots a list works on, in order: the place of each click, scroll and
    /// pointer move, and both ends of each drag. Nil where an action does not say.
    static func spots(_ steps: [Step]) -> [Spot?] {
        steps.flatMap { step -> [Spot?] in
            let arguments = ToolArguments(step.arguments)
            func spot(_ x: String, _ y: String) -> Spot? {
                guard let x = (try? arguments.optionalDouble(x)) ?? nil, let y = (try? arguments.optionalDouble(y)) ?? nil else { return nil }
                return Spot(x: x, y: y)
            }
            switch spotCount(step) {
            case 1: return [spot("x", "y")]
            case 2: return [spot("from_x", "from_y"), spot("to_x", "to_y")]
            default: return []
            }
        }
    }

    /// How far apart, in pixels of the screenshot, two spots may be and still count
    /// as the same place: one circle shows both. Two circles that close would lie on
    /// top of each other, and the number of one would hide the other's.
    static let sameSpotDistance = 3.0

    /// The number of the circle that shows each spot, counted from 1 in the order the
    /// circles first come up. Spots at the same place share one circle.
    static func circleNumbers(_ spots: [Spot?]) -> [Int] {
        var circles: [Spot?] = []
        return spots.map { spot in
            if let spot, let index = circles.firstIndex(where: { circle in
                circle.map { hypot($0.x - spot.x, $0.y - spot.y) <= sameSpotDistance } ?? false
            }) {
                return index + 1
            }
            circles.append(spot)
            return circles.count
        }
    }

    /// Whether an action goes to wherever the keyboard is: keys do, and so does an item chosen from
    /// the menus of the app in front, unless Claude names the app.
    static func sendsKeys(_ step: Step) -> Bool {
        switch step.tool {
        case .typeText, .pressKey: return true
        case .chooseMenu: return ((try? MenuPath.namedApp(ToolArguments(step.arguments))) ?? nil) == nil
        default: return false
        }
    }

    /// Whether the keys of the actions after this one may rightly go somewhere
    /// else than before it: a click or a drag puts them where it was made, and a
    /// shortcut, Return or Esc can bring another window or app to the front.
    static func movesKeyboard(_ step: Step) -> Bool {
        let arguments = ToolArguments(step.arguments)
        switch step.tool {
        case .click, .drag, .chooseMenu:
            return true
        case .pressKey:
            return (try? KeyPresses(arguments))?.mayMoveKeyboard ?? true
        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            let pressesReturn = ((try? arguments.optionalBool("press_enter")) ?? nil) ?? false
            return pressesReturn || text.contains(where: \.isNewline)
        default:
            return false
        }
    }

    /// Where in a list a wait is.
    static func waitPlace(at index: Int, in steps: [Step]) -> WaitPlace {
        guard index == steps.count - 1 else { return .inList }
        return steps[..<index].contains { $0.tool.operatesComputer } ? .afterAction : .byItself
    }

    /// How long the screen gets between two actions: a moment after anything that
    /// can open a menu, move the content or take the keyboard elsewhere, and as long
    /// as a pointer move by itself gets, for whatever shows once the pointer rests.
    /// Nil for none: keys that follow plain typing go in order, and a wait has waited.
    /// `pointed`: how the screen settles once the pointer has been put somewhere, which depends on where.
    static func settleRule(after step: Step, before next: Step, pointed: SettleRule = .hover) -> SettleRule? {
        if step.tool == .wait { return nil }
        // Turning the view of a game brings nothing up that would have to be waited for: what comes next, such
        // as a click there, goes in order.
        let turns = step.tool == .moveMouse && MouseMove.isByAmount(ToolArguments(step.arguments))
        if step.tool == .moveMouse, !turns { return pointed }
        // Keys on their way must have arrived first: a menu item is chosen without waiting in line behind them.
        if next.tool == .chooseMenu { return .between }
        if turns || sendsKeys(step) && sendsKeys(next) && !movesKeyboard(step) { return nil }
        return .between
    }
}
