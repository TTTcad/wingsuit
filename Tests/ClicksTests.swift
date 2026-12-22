import CoreGraphics
import Foundation

// Unit tests for quicker actions: smaller screenshots, settling after an action,
// and lists of actions done in one go (do_actions).

func runClicksTests() {
    section("Smaller screenshots")
    do {
        // This Mac: 2880×1800 pixels shown as 1440×900 points.
        let size = ImageSizing.screenshotSize(width: 2880, height: 1800)
        expectEqual(size.width, 1148); expectEqual(size.height, 718)
        let before = ImageSizing.modelSize(width: 2880, height: 1800)
        expectEqual(before.width, 1389, "the size screenshots had until now"); expectEqual(before.height, 868)
        let share = Double(ImageSizing.tokens(width: size.width, height: size.height))
            / Double(ImageSizing.tokens(width: before.width, height: before.height))
        expect(share > 0.62 && share < 0.72, "about two-thirds of the image tokens: \(share)")
        expectEqual(ImageSizing.tokens(width: 1148, height: 718), 41 * 26)
        expectEqual(ImageSizing.tokens(width: 28, height: 28), 1)
        expectEqual(ImageSizing.tokens(width: 29, height: 1), 2)

        // Other displays come out the same way, from the same budget.
        for (width, height) in [(2880, 1800), (2560, 1600), (3024, 1964), (5120, 2880), (3840, 2160), (1920, 1080),
                                (1800, 2880), (3440, 1440), (1512, 982), (6016, 3384), (1600, 2560)] {
            let fitted = ImageSizing.screenshotSize(width: width, height: height)
            let tokens = ImageSizing.tokens(width: fitted.width, height: fitted.height)
            expect(tokens <= ImageSizing.screenshotTokens, "\(width)×\(height) → \(fitted): \(tokens) tokens")
            expect(tokens > ImageSizing.screenshotTokens * 9 / 10, "and not much less: \(width)×\(height) → \(fitted)")
            expect(ImageSizing.fits(width: fitted.width, height: fitted.height,
                                    maxEdge: ImageSizing.maxEdge, maxTokens: ImageSizing.maxVisualTokens),
                   "Claude does not resize it: \(fitted)")
            expect(fitted.width <= width && fitted.height <= height, "it never grows")
            let shape = Double(fitted.width) / Double(fitted.height), wanted = Double(width) / Double(height)
            expect(abs(shape - wanted) / wanted < 0.01, "\(width)×\(height) keeps its shape: \(fitted)")
        }
        let small = ImageSizing.screenshotSize(width: 1024, height: 640)
        expect(small.width == 1024 && small.height == 640, "a small screen is left as it is")
        let tiny = ImageSizing.screenshotSize(width: 1, height: 1)
        expect(tiny.width == 1 && tiny.height == 1)

        // Coordinates in the smaller picture still land exactly where Claude means.
        let mapping = ScreenMapping(imageWidth: size.width, imageHeight: size.height,
                                    displayX: 0, displayY: 0, displayWidth: 1440, displayHeight: 900)
        var point = mapping.screenPoint(imageX: 574, imageY: 359)
        expect(abs(point.x - 720) < 0.001 && abs(point.y - 450) < 0.001, "the middle is the middle: \(point)")
        point = mapping.screenPoint(imageX: 0, imageY: 0)
        expect(point.x == 0 && point.y == 0)
        point = mapping.screenPoint(imageX: Double(size.width), imageY: Double(size.height))
        expect(point.x == 1439 && point.y == 899, "the far corner stays on the display: \(point)")
        var worst = 0.0
        for x in stride(from: 0.0, through: Double(size.width - 1), by: 37) {
            for y in stride(from: 0.0, through: Double(size.height - 1), by: 23) {
                let onScreen = mapping.screenPoint(imageX: x, imageY: y)
                let back = mapping.imagePoint(screenX: onScreen.x, screenY: onScreen.y)
                worst = max(worst, abs(back.x - x), abs(back.y - y))
            }
        }
        expect(worst < 0.001, "every pixel maps to the screen and back: off by \(worst)")
        // A point on the screen is never more than a point away from where a pixel puts it.
        expect(1440.0 / Double(size.width) < 1.3 && 900.0 / Double(size.height) < 1.3, "a pixel is less than 1.3 points")
        // A display that is elsewhere, at another size.
        let second = DisplayPicture.mapping(for: (2560, 1440), at: CGPoint(x: 1440, y: -200))
        let middle = second.screenPoint(imageX: Double(second.imageWidth) / 2, imageY: Double(second.imageHeight) / 2)
        expect(abs(middle.x - (1440 + 1280)) < 0.001 && abs(middle.y - (-200 + 720)) < 0.001, "\(middle)")
    }

    section("Settling after an action")
    do {
        let width = ScreenSignature.width
        let blank = ScreenSignature(pixels: [UInt8](repeating: 200, count: width * ScreenSignature.height))
        func drawn(_ rect: (x: Int, y: Int, width: Int, height: Int), shade: UInt8 = 60, on base: ScreenSignature) -> ScreenSignature {
            var pixels = base.pixels
            for row in rect.y..<(rect.y + rect.height) {
                for column in rect.x..<(rect.x + rect.width) { pixels[row * width + column] = shade }
            }
            return ScreenSignature(pixels: pixels)
        }
        let caret = drawn((100, 50, 1, 6), on: blank)
        let clock = drawn((440, 1, 12, 4), on: blank)
        let spinner = drawn((240, 150, 6, 6), on: blank)
        let menu = drawn((200, 20, 60, 80), on: blank)
        let menuWithItem = drawn((205, 60, 50, 8), shade: 120, on: menu)
        let page = drawn((0, 30, width, 200), shade: 240, on: blank)

        expect(SettleRule.isStill(blank, blank))
        expect(SettleRule.isStill(blank, caret), "a caret that blinks is no change")
        expect(SettleRule.isStill(blank, clock), "nor is the clock")
        expect(SettleRule.isStill(blank, spinner), "nor a spinner")
        expect(!SettleRule.isStill(blank, menu), "a menu that opens is")
        expect(!SettleRule.isStill(menu, menuWithItem), "and so is an item lighting up in it")
        expect(!SettleRule.isStill(blank, page), "and a page")
        expect(!SettleRule.isStill(blank, ScreenSignature(pixels: [1, 2])), "and a picture of another size")

        /// Plays a settling through: the pictures in turn (the last one again and again),
        /// each taking `taking` seconds. Gives how many were looked at, the time the last
        /// one was done, and which one was used. `before`: the screen before the action.
        func play(_ rule: SettleRule, _ pictures: [ScreenSignature], taking: Double = 0.03,
                  before: ScreenSignature? = nil) -> (looks: Int, at: Double, used: Int) {
            var watch = SettleWatch(rule, before: before)
            var now = watch.firstPause
            var index = 0
            while true {
                now += taking
                guard let pause = watch.pause(afterSeeing: pictures[min(index, pictures.count - 1)], at: now, lookTook: taking) else {
                    return (watch.looks, now, min(index, pictures.count - 1))
                }
                expect(pause > 0 && pause <= rule.interval + 0.0001, "a pause is never longer than the interval: \(pause)")
                now += pause
                index += 1
                if index > 1000 { return (watch.looks, now, -1) }
            }
        }

        var played = play(.pointer, [blank])
        expectEqual(played.looks, 2, "a still screen: two looks that agree")
        expect(played.at < 0.3, "and soon after the click: \(played.at) s, where it used to be 0.6 s")
        played = play(.pointer, [blank, caret, blank, caret])
        expectEqual(played.looks, 2, "a blinking caret does not hold it up")
        played = play(.pointer, [blank, menu, menuWithItem, page, page])
        expectEqual(played.looks, 5, "while the screen changes, it waits")
        expectEqual(played.used, 4, "and uses the picture once it is still")
        let flicker = (0..<50).map { $0 % 2 == 0 ? blank : page }
        played = play(.pointer, flicker)
        expect(played.at >= SettleRule.pointer.maximum - 0.05 && played.at <= SettleRule.pointer.maximum + 0.0001,
               "a screen that never stops changing: no longer than the most it may take, \(played.at) s")
        played = play(.pointer, flicker, taking: 0.4)
        expect(played.looks <= 2 && played.at <= SettleRule.pointer.maximum + 0.0001,
               "slow pictures make no longer a wait: \(played.looks) looks, the last done by \(played.at) s")
        played = play(.between, [blank])
        expect(played.at < 0.25, "between the actions of a list, quicker still: \(played.at) s")
        played = play(.between, flicker)
        expect(played.at <= SettleRule.between.maximum + 0.0001, "and never longer than \(SettleRule.between.maximum) s: \(played.at)")
        played = play(.between, flicker, taking: 0.15)
        expect(played.at <= SettleRule.between.maximum + 0.0001, "not even by a slow picture: \(played.looks) looks, done by \(played.at) s")

        // Until the screen shows that the app has reacted, it is not yet as the action leaves it.
        played = play(.pointer, [blank], before: blank)
        expect(played.at >= SettleRule.pointer.maximum - 0.05 && played.at <= SettleRule.pointer.maximum + 0.0001,
               "a screen that looks as it did before the click is looked at for as long as a click used to wait: \(played.at) s")
        played = play(.pointer, [blank, blank, menu, menu, menu], before: blank)
        expect(played.looks == 4 && played.used == 3, "a menu that opens late is in the picture: \(played)")
        expect(played.at < SettleRule.pointer.maximum, "and the picture comes once it is still: \(played.at) s")
        played = play(.pointer, [menu, menu], before: blank)
        expect(played.looks == 2 && played.at < 0.3, "a screen that has reacted at once is not held up: \(played)")
        played = play(.pointer, [caret, blank, caret, blank], before: blank)
        expect(played.at >= SettleRule.pointer.maximum - 0.05, "a blinking caret is not a reaction: \(played.at) s")
        played = play(.pointer, [menu, blank, blank], before: blank)
        expect(played.looks == 3 && played.used == 2, "a change that came and went counts: \(played)")
        played = play(.light, [blank], before: blank)
        expect(played.looks == 2 && played.at < 0.3, "typing and keys need not change the screen: \(played)")
        played = play(.between, [blank], before: blank)
        expect(played.at >= SettleRule.between.maximum - 0.05 && played.at <= SettleRule.between.maximum + 0.0001,
               "between the actions of a list, up to \(SettleRule.between.maximum) s: \(played.at)")

        expect(SettleRule.none.looksOnce && SettleWatch(.none).firstPause == 0, "after waiting: one picture, at once")
        var once = SettleWatch(.none)
        expectEqual(once.pause(afterSeeing: blank, at: 0), nil)
        for rule in [SettleRule.pointer, .light, .hover, .openedApp, .openedPage, .between] {
            expect(rule.minimum < rule.maximum && rule.interval > 0 && !rule.looksOnce, "\(rule)")
        }
        // Never longer than the old fixed waits, and as long as the old ones where those were longer.
        expect(SettleRule.pointer.minimum <= 0.1 && SettleRule.pointer.maximum >= 0.6, "a click used to wait 0.6 s")
        expect(SettleRule.light.minimum <= 0.1 && SettleRule.light.maximum >= 0.5, "typing and scrolling used to wait 0.5 s")
        expect(SettleRule.between.maximum <= 0.3, "between the actions of a list, at most 0.3 s")
        // What is slow to show first gets its first look as late as it always did.
        expect(SettleRule.hover.minimum >= 0.5, "moving the pointer used to wait 0.5 s, for a menu or a tip to show")
        expect(SettleRule.openedApp.minimum >= 0.9 && SettleRule.openedApp.maximum > SettleRule.openedApp.minimum,
               "an app used to get 0.9 s")
        expect(SettleRule.openedPage.minimum >= 1.8 && SettleRule.openedPage.maximum > SettleRule.openedPage.minimum,
               "a web page used to get 1.8 s")
        expect(SettleRule.pointer.waitsForChange && SettleRule.between.waitsForChange && SettleRule.openedPage.waitsForChange,
               "after a click, between the actions of a list, and for a page, the screen must have reacted first")
        expect(!SettleRule.light.waitsForChange && !SettleRule.hover.waitsForChange && !SettleRule.openedApp.waitsForChange
                 && !SettleRule.none.waitsForChange, "typing, keys and pointer moves often show nothing")
    }

    section("Lists of actions")
    do {
        func steps(_ input: JSONValue) -> [ActionBatch.Step]? { try? ActionBatch.steps(from: input) }
        func problem(_ input: JSONValue) -> String {
            do {
                _ = try ActionBatch.steps(from: input)
                return ""
            } catch {
                return "\(error)"
            }
        }
        let click: JSONValue = ["action": "click", "x": 10, "y": 20]
        let typing: JSONValue = ["action": "type_text", "text": "hello"]
        let enter: JSONValue = ["action": "press_key", "keys": "return"]

        let list = steps(["actions": [click, typing, enter]])
        expectEqual(list?.map(\.tool), [.click, .typeText, .pressKey])
        expectEqual(list?.first?.arguments, ["x": 10, "y": 20], "each action keeps its own arguments, without its name")
        expectEqual(steps(json(#"{"actions":"[{\"action\":\"wait\",\"seconds\":2}]"}"#))?.first,
                    ActionBatch.Step(tool: .wait, arguments: ["seconds": 2]), "a list sent as text is read too")
        expectEqual(steps(["actions": [["action": " Click ", "x": 1, "y": 2], ["action": "mcp__wingsuit__move_mouse", "x": 1, "y": 2]]])?.map(\.tool),
                    [.click, .moveMouse], "names in any case, or with the server's prefix")
        expectEqual(steps(["actions": .array(Array(repeating: typing, count: 10))])?.count, 10, "ten at most")
        for tool in ActionBatch.tools {
            expectEqual(steps(["actions": [["action": .string(tool.rawValue)]]])?.first?.tool, tool, "\(tool.rawValue) can be in a list")
        }

        expect(problem([:]).contains("Missing required argument \"actions\""), problem([:]))
        expect(problem(["actions": []]).contains("is empty"), problem(["actions": []]))
        expect(problem(["actions": .array(Array(repeating: typing, count: 11))]).contains("at most 10"))
        expect(problem(["actions": "click"]).contains("must be a list"), problem(["actions": "click"]))
        expect(problem(["actions": [click, 5]]).hasPrefix("Action 2 must be an object"), problem(["actions": [click, 5]]))
        expect(problem(["actions": [["x": 1, "y": 2]]]).hasPrefix("Action 1 has no \"action\". It must be one of click, drag, scroll, type_text, press_key, choose_menu, move_mouse or wait."))
        expect(problem(["actions": [["action": 3]]]).hasPrefix("Action 1 has no \"action\""))
        for name in ["open_app", "open_url", "screenshot", "do_actions", "highlight", "clear_highlights", "request_approval", "teleport"] {
            expect(problem(["actions": [click, ["action": .string(name)]]]).hasPrefix("Action 2: “\(name)” cannot be part of a list."), name)
        }
        expectEqual(ActionBatch.problem(at: 1, ActionBatch.Step(tool: .typeText, arguments: [:]), "text is empty."),
                    "Action 2 (type_text): text is empty.")
        for tool in ActionBatch.tools {
            expect(tool.operatesComputer || tool == .wait, "\(tool.rawValue) is an action")
        }
        expect(ToolName.doActions.operatesComputer, "a list is refused wherever the computer must not be operated")

        // What each action does to the keyboard, and the moments between them.
        func step(_ tool: ToolName, _ arguments: JSONValue = [:]) -> ActionBatch.Step { ActionBatch.Step(tool: tool, arguments: arguments) }
        let clicking = step(.click, ["x": 1, "y": 2]), dragging = step(.drag), scrolling = step(.scroll), moving = step(.moveMouse)
        let typed = step(.typeText, ["text": "hi"]), typedLines = step(.typeText, ["text": "hi\nthere"])
        let typedAndSent = step(.typeText, ["text": "hi", "press_enter": true])
        let returnKey = step(.pressKey, ["keys": "return"]), escape = step(.pressKey, ["keys": "esc"])
        let tab = step(.pressKey, ["keys": "tab"]), arrow = step(.pressKey, ["keys": "down", "repeat": 3])
        let selectAll = step(.pressKey, ["keys": "cmd+a"]), control = step(.pressKey, ["keys": "ctrl+e"])
        let waiting = step(.wait, ["seconds": 1])

        for keys in [typed, typedLines, returnKey, tab, selectAll] { expect(ActionBatch.sendsKeys(keys)) }
        for other in [clicking, dragging, scrolling, moving, waiting] { expect(!ActionBatch.sendsKeys(other)) }
        for moves in [clicking, dragging, returnKey, escape, selectAll, control, typedLines, typedAndSent, step(.pressKey, ["keys": "???+"])] {
            expect(ActionBatch.movesKeyboard(moves), "\(moves) may take the keyboard elsewhere")
        }
        for stays in [typed, tab, arrow, scrolling, moving, waiting, step(.pressKey, ["keys": "shift+left"])] {
            expect(!ActionBatch.movesKeyboard(stays), "\(stays) leaves the keyboard where it is")
        }

        func settle(_ step: ActionBatch.Step, _ next: ActionBatch.Step) -> SettleRule? {
            ActionBatch.settleRule(after: step, before: next)
        }
        expectEqual(settle(clicking, typed), .between, "a click before typing: the field must have the keyboard first")
        expectEqual(settle(clicking, clicking), .between, "a menu must be open before its item is clicked")
        expectEqual(settle(typed, returnKey), nil, "keys after plain typing go in order")
        expect(settle(typed, tab) == nil && settle(tab, typed) == nil)
        expectEqual(settle(arrow, returnKey), nil)
        expectEqual(settle(returnKey, typed), .between, "Return may open or send something")
        expect(settle(typedAndSent, typed) == .between && settle(typedLines, typed) == .between)
        expectEqual(settle(selectAll, typed), .between, "so may a shortcut")
        expectEqual(settle(typed, clicking), .between, "typing can bring up suggestions")
        expectEqual(settle(scrolling, clicking), .between, "the page may still be moving")
        expectEqual(settle(moving, clicking), .hover, "a menu that shows once the pointer rests gets as long as by itself")
        expectEqual(settle(dragging, typed), .between)
        expectEqual(settle(waiting, clicking), nil, "a wait has waited already")

        expectEqual(ActionBatch.tools.map { ActionBatch.spotCount($0) }, [1, 2, 1, 0, 0, 0, 1, 0])

        // A list of nothing but waits goes by the rules for a wait: it does nothing on the computer.
        let aWait: JSONValue = ["action": "wait", "seconds": 1]
        expect(!ActionBatch.operatesComputer(["actions": [aWait]]) && !ActionBatch.operatesComputer(["actions": [aWait, ["action": "wait"]]]),
               "a list of waits is a wait")
        expect(ActionBatch.operatesComputer(["actions": [aWait, click]]), "a wait with an action is a list of actions")
        expect(ActionBatch.operatesComputer(["actions": [typing]]) && ActionBatch.operatesComputer(["actions": [["action": "scroll"]]]))
        expect(ActionBatch.operatesComputer("nonsense") && ActionBatch.operatesComputer(["actions": []])
                 && ActionBatch.operatesComputer(["actions": [aWait, ["action": "open_app"]]]),
               "a list that cannot be read goes by the rules for actions")

        // The spots a list works on, and the circles that show them.
        typealias Spot = ActionBatch.Spot
        let spotted = steps(["actions": [click, typing, ["action": "drag", "from_x": 1, "from_y": 2, "to_x": 30, "to_y": 40],
                                         ["action": "scroll", "x": "5", "y": 6, "direction": "down"], ["action": "move_mouse", "x": 7, "y": 8],
                                         ["action": "click", "x": 9]]]) ?? []
        expectEqual(ActionBatch.spots(spotted), [Spot(x: 10, y: 20), Spot(x: 1, y: 2), Spot(x: 30, y: 40), Spot(x: 5, y: 6), Spot(x: 7, y: 8), nil],
                    "every click, both ends of a drag, every scroll and pointer move, in order")
        expectEqual(ActionBatch.circleNumbers([Spot(x: 10, y: 20), Spot(x: 10, y: 20), Spot(x: 300, y: 200), Spot(x: 10, y: 20)]), [1, 1, 2, 1],
                    "one circle for each place")
        expectEqual(ActionBatch.circleNumbers([Spot(x: 10, y: 20), Spot(x: 12, y: 22)]), [1, 1], "a pixel or two apart is the same place")
        expectEqual(ActionBatch.circleNumbers([Spot(x: 10, y: 20), Spot(x: 14, y: 20)]), [1, 2], "a few pixels apart is another one")
        expectEqual(ActionBatch.circleNumbers([Spot(x: 0, y: 0), Spot(x: 3, y: 0), Spot(x: 6, y: 0)]), [1, 1, 2],
                    "measured from where a circle first came up, so that circles do not creep")
        expectEqual(ActionBatch.circleNumbers([nil, nil, Spot(x: 1, y: 1)]), [1, 2, 3], "a spot that does not say where has a circle of its own")
        expectEqual(ActionBatch.circleNumbers([]), [])
    }

    section("Describing lists of actions")
    do {
        let click: JSONValue = ["action": "click", "x": 10, "y": 20]
        let typing: JSONValue = ["action": "type_text", "text": "hello"]
        let enter: JSONValue = ["action": "press_key", "keys": "return"]
        func described(_ actions: JSONValue) -> ActionDescription {
            ActionDescriber.describe(toolName: "mcp__wingsuit__do_actions", input: ["actions": actions])
        }
        expectEqual(described([click, typing, enter]), ActionDescription(title: "Clicking, typing “hello” and pressing Return", symbol: "list.number"))
        expectEqual(described([click, typing]).title, "Clicking and typing “hello”")
        expectEqual(described([click]), ActionDescription(title: "Clicking", symbol: "cursorarrow.click"), "a list of one is that one action")
        expectEqual(described([typing, click, enter, click, enter]).title, "Typing “hello”, clicking and 3 more")
        expectEqual(described([["action": "scroll", "x": 1, "y": 2, "direction": "down"], ["action": "wait"]]).title,
                    "Scrolling down and waiting a moment")
        expectEqual(described("nonsense"), ActionDescription(title: "Doing a few things", symbol: "list.number"))
        expectEqual(ActionDescriber.describe(toolName: "do_actions", input: [:]).title, "Doing a few things")

        func question(_ actions: JSONValue) -> String {
            ActionDescriber.approvalQuestion(toolName: "mcp__wingsuit__do_actions", input: ["actions": actions])
        }
        expectEqual(question([click, typing, enter]), "Do these 3 things, one after another:\n1. Click the circled spot\n2. Type “hello”\n3. Press Return",
                    "one question for the whole list, with each action in its own line")
        expectEqual(question([click, ["action": "click", "x": 100, "y": 100, "button": "right"],
                              ["action": "drag", "from_x": 200, "from_y": 200, "to_x": 300, "to_y": 300],
                              ["action": "scroll", "x": 400, "y": 400, "direction": "down"], ["action": "move_mouse", "x": 500, "y": 500]]),
                    "Do these 5 things, one after another:\n1. Click circle 1\n2. Right-click circle 2\n3. Drag from circle 3 to circle 4\n4. Scroll down at circle 5\n5. Move the pointer to circle 6",
                    "each spot is circled with its own number")
        expectEqual(question([["action": "drag", "from_x": 1, "from_y": 1, "to_x": 9, "to_y": 9]]), "Drag from circle 1 to circle 2",
                    "a list of one is asked about as the action by itself")
        expectEqual(question([click]), "Click the circled spot")
        expectEqual(question([["action": "type_text", "text": "Dear Sam,\nsee you"], ["action": "wait", "seconds": 2]]),
                    "Do these 2 things, one after another:\n1. Type “Dear Sam, ⏎ see you”, pressing Return at ⏎\n2. Wait 2 seconds",
                    "a line break still shows where Return is pressed")
        let long = question([click, ["action": "type_text", "text": .string(String(repeating: "b", count: 300))]])
        let typingLine = long.split(separator: "\n").last ?? ""
        expect(typingLine.hasSuffix("…” (300 characters)") && typingLine.count < 120, "a long text is shortened more in a list: \(typingLine)")
        expectEqual(question([["action": "wait"], ["action": "wait", "seconds": 0.5], ["action": "wait", "seconds": 99]]),
                    "Do these 3 things, one after another:\n1. Wait a second\n2. Wait 0.5 seconds\n3. Wait 10 seconds")
        expectEqual(question([click, ["action": "press_key", "keys": "cmd+shift+t", "repeat": 2]]),
                    "Do these 2 things, one after another:\n1. Click the circled spot\n2. Press Shift-Command-T 2 times")
        expectEqual(ActionDescriber.approvalQuestion(toolName: "do_actions", input: "nonsense"), "Do a few things")

        // One place, one circle, however often it comes up: circles drawn on top of each other
        // would show only the last one's number.
        expectEqual(question([click, click, ["action": "type_text", "text": "2"]]),
                    "Do these 3 things, one after another:\n1. Click the circled spot\n2. Click the circled spot again\n3. Type “2”",
                    "a button pressed twice")
        expectEqual(question([click, ["action": "click", "x": 300, "y": 200], ["action": "click", "x": 11, "y": 21, "clicks": 2]]),
                    "Do these 3 things, one after another:\n1. Click circle 1\n2. Click circle 2\n3. Double-click circle 1 again",
                    "back to a place already circled, a pixel off")
        expectEqual(question([["action": "scroll", "x": 50, "y": 60, "direction": "down"], ["action": "scroll", "x": 50, "y": 60, "direction": "down"],
                              ["action": "move_mouse", "x": 99, "y": 99], ["action": "move_mouse", "x": 50, "y": 60]]),
                    "Do these 4 things, one after another:\n1. Scroll down at circle 1\n2. Scroll down at circle 1 again\n3. Move the pointer to circle 2\n4. Move the pointer to circle 1 again")
        expectEqual(question([click, ["action": "drag", "from_x": 10, "from_y": 20, "to_x": 90, "to_y": 90], ["action": "click", "x": 90, "y": 90]]),
                    "Do these 3 things, one after another:\n1. Click circle 1\n2. Drag from circle 1 to circle 2\n3. Click circle 2 again",
                    "a drag from a place already circled")
        expectEqual(question([["action": "drag", "from_x": 10, "from_y": 20, "to_x": 11, "to_y": 20]]), "Drag at the circled spot",
                    "a drag that goes nowhere shows one circle")
        expectEqual(question([click, ["action": "drag", "from_x": 50, "from_y": 50, "to_x": 50, "to_y": 51]]),
                    "Do these 2 things, one after another:\n1. Click circle 1\n2. Drag at circle 2")
        expectEqual(ActionDescriber.approvalQuestion(toolName: "drag", input: ["from_x": 10, "from_y": 20, "to_x": 10, "to_y": 20]),
                    "Drag at the circled spot", "and so does one by itself")
        expectEqual(ActionDescriber.approvalQuestion(toolName: "mcp__wingsuit__drag", input: ["from_x": 10, "from_y": 20, "to_x": 90, "to_y": 20]),
                    "Drag from circle 1 to circle 2")
        expectEqual(ActionDescriber.approvalQuestion(toolName: "click", input: ["x": 10, "y": 20]), "Click the circled spot")
        expectEqual(ActionDescriber.approvalQuestion(toolName: "open_app", input: ["name": "Notes"]), "Open Notes")
    }

    section("The do_actions tool")
    do {
        let tool = ToolCatalog.tools.first { $0.name == ToolName.doActions.rawValue }
        expect(tool?.description.contains("one screenshot at the end") == true, tool?.description ?? "missing")
        let actions = tool?.inputSchema["properties"]?["actions"]
        expectEqual(actions?["type"], "array")
        expectEqual(actions?["minItems"], 1)
        expectEqual(actions?["maxItems"], .int(ActionBatch.maximumActions))
        expectEqual(tool?.inputSchema["required"], ["actions"])
        let item = actions?["items"]
        expectEqual(item?["required"], ["action"])
        expectEqual(item?["properties"]?["action"]?["enum"], .array(ActionBatch.tools.map { .string($0.rawValue) }))
        // Every argument of every tool a list can hold is there, just as that tool has it. What it is, the tool says: once is enough.
        for listed in ActionBatch.tools {
            let own = ToolCatalog.tools.first { $0.name == listed.rawValue }?.inputSchema["properties"]?.objectValue ?? [:]
            expect(!own.isEmpty || listed == .wait, "\(listed.rawValue) has arguments")
            for (key, schema) in own {
                var shape = schema.objectValue ?? [:]
                expect(shape.removeValue(forKey: "description") != nil || key == "direction", "\(listed.rawValue) says what \(key) is")
                expectEqual(item?["properties"]?[key], .object(shape), "\(listed.rawValue): \(key)")
            }
        }
        expect(Prompts.system.contains("do_actions"), "Claude is told when to use it")
        expect(Prompts.system.contains("With [ask: important] or [ask: changes], never put an action that needs asking into do_actions together with other actions"),
               "and to ask about risky steps by themselves")
        expect(!Prompts.system.contains("Never put an action that needs asking"),
               "but not with [ask: every], where every action needs asking and Wingsuit asks about a list at once")
        expect(Prompts.system.contains("[ask: every]") && Prompts.system.contains("For do_actions, do not ask yourself"))
        expect(AskLevel.everyAction.detail.contains("a few quick steps in a row asked about together"),
               "Settings says a few steps may come as one question: \(AskLevel.everyAction.detail)")
        expect(Prompts.system.contains("as soon as the screen stops changing"), "and that a screenshot comes as soon as the screen is still")
        expect(!Prompts.system.contains("Use one tool at a time and look at the result"), "no longer one tool at a time, always")
    }
}

/// Builds the mapping of a screenshot of a display the way the app does.
private enum DisplayPicture {
    static func mapping(for points: (Int, Int), at origin: CGPoint) -> ScreenMapping {
        let pixels = ImageSizing.screenshotSize(width: points.0 * 2, height: points.1 * 2)
        return ScreenMapping(imageWidth: pixels.width, imageHeight: pixels.height,
                             displayX: Double(origin.x), displayY: Double(origin.y),
                             displayWidth: Double(points.0), displayHeight: Double(points.1))
    }
}
