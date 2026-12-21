import Foundation

/// The tools Claude is given. Raw values are the names Claude calls.
enum ToolName: String, CaseIterable {
    case screenshot
    case click
    case drag
    case scroll
    case typeText = "type_text"
    case pressKey = "press_key"
    case moveMouse = "move_mouse"
    case openApp = "open_app"
    case openURL = "open_url"
    case wait
    case doActions = "do_actions"
    case highlight
    case clearHighlights = "clear_highlights"
    case requestApproval = "request_approval"
    case remember
    case forget

    /// From the name Claude Code gives it, e.g. "mcp__wingsuit__click".
    init?(qualifiedName: String) {
        guard qualifiedName.hasPrefix(ToolCatalog.qualifiedPrefix) else { return nil }
        self.init(rawValue: String(qualifiedName.dropFirst(ToolCatalog.qualifiedPrefix.count)))
    }

    /// Tools that operate the Mac. They are refused in "Show me how" mode.
    var operatesComputer: Bool {
        switch self {
        case .click, .drag, .scroll, .typeText, .pressKey, .moveMouse, .openApp, .openURL, .doActions:
            return true
        case .screenshot, .wait, .highlight, .clearHighlights, .requestApproval, .remember, .forget:
            return false
        }
    }

    /// Tools that keep what Claude remembers about the user. Allowed in every mode, never asked about.
    var keepsMemory: Bool {
        self == .remember || self == .forget
    }
}

enum ToolCatalog {
    /// The name Claude Code gives a tool from this server, e.g. "mcp__wingsuit__click".
    static let serverName = "wingsuit"
    static var qualifiedPrefix: String { "mcp__\(serverName)__" }

    static let scrollDirections = ["up", "down", "left", "right"]
    static let mouseButtons = ["left", "right", "middle"]
    static let clickModifiers = ["cmd", "shift", "alt", "ctrl"]
    static let maximumHighlights = 6

    private static let xProperty: JSONValue = [
        "type": "number", "description": "Pixels from the left edge of the latest screenshot.",
    ]
    private static let yProperty: JSONValue = [
        "type": "number", "description": "Pixels from the top edge of the latest screenshot.",
    ]

    private static let buttonProperty: JSONValue = [
        "type": "string", "enum": .array(mouseButtons.map { .string($0) }), "description": "Mouse button. Defaults to left.",
    ]
    private static let clicksProperty: JSONValue = [
        "type": "integer", "minimum": 1, "maximum": 3, "description": "1 for a click, 2 for a double-click, 3 for a triple-click. Defaults to 1.",
    ]
    private static let modifiersProperty: JSONValue = [
        "type": "array",
        "items": ["type": "string", "enum": .array(clickModifiers.map { .string($0) })],
        "description": "Keys held down during the click, for example [\"cmd\"] to add to a selection.",
    ]
    private static let directionProperty: JSONValue = ["type": "string", "enum": .array(scrollDirections.map { .string($0) })]
    private static let amountProperty: JSONValue = [
        "type": "integer", "minimum": 1, "maximum": 30, "description": "How far, in notches of roughly three lines of text. Defaults to 5.",
    ]
    private static let textProperty: JSONValue = ["type": "string", "description": "The text to type."]
    private static let pressEnterProperty: JSONValue = [
        "type": "boolean", "description": "Press Return after typing, for example to run a search. Defaults to false.",
    ]
    private static let keysProperty: JSONValue = ["type": "string", "description": "The key or shortcut, such as \"cmd+l\"."]
    private static let repeatProperty: JSONValue = [
        "type": "integer", "minimum": 1, "maximum": 50, "description": "How many times to press it. Defaults to 1.",
    ]
    private static let secondsProperty: JSONValue = [
        "type": "number", "minimum": 0.2, "maximum": 10, "description": "How long to wait. Defaults to 1.",
    ]

    private static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(required.map { .string($0) })]
    }

    static let tools: [MCPTool] = [
        MCPTool(
            name: ToolName.screenshot.rawValue,
            description: "Capture the user's screen as an image. Coordinates used by every other tool are pixels in the most recent screenshot, measured from its top-left corner.",
            inputSchema: schema([
                "display": ["type": "integer", "minimum": 1, "description": "Only when the user has several displays: the number of the one to look at. The tools then work on that display. Leave it out to stay on the current one."],
            ])
        ),
        MCPTool(
            name: ToolName.click.rawValue,
            description: "Click at a point on the screen. Returns a new screenshot taken after the click.",
            inputSchema: schema([
                "x": xProperty,
                "y": yProperty,
                "button": buttonProperty,
                "clicks": clicksProperty,
                "modifiers": modifiersProperty,
            ], required: ["x", "y"])
        ),
        MCPTool(
            name: ToolName.drag.rawValue,
            description: "Press the left mouse button at one point, move to another point, and release. Returns a new screenshot.",
            inputSchema: schema([
                "from_x": xProperty, "from_y": yProperty, "to_x": xProperty, "to_y": yProperty,
            ], required: ["from_x", "from_y", "to_x", "to_y"])
        ),
        MCPTool(
            name: ToolName.scroll.rawValue,
            description: "Scroll with the pointer over a point. The direction is where you want to go in the content: \"down\" reveals what is further down the page. Returns a new screenshot.",
            inputSchema: schema([
                "x": xProperty,
                "y": yProperty,
                "direction": directionProperty,
                "amount": amountProperty,
            ], required: ["x", "y", "direction"])
        ),
        MCPTool(
            name: ToolName.typeText.rawValue,
            description: "Type text into whatever has keyboard focus, exactly as written. Click the field first if it is not focused. A line break in the text presses Return, and in a chat or message box Return sends the message: there, type one line at a time and press shift+return between them. Returns a new screenshot.",
            inputSchema: schema([
                "text": textProperty,
                "press_enter": pressEnterProperty,
            ], required: ["text"])
        ),
        MCPTool(
            name: ToolName.pressKey.rawValue,
            description: "Press one key or keyboard shortcut. Join parts with +, for example cmd+t, cmd+shift+z, ctrl+a, return, escape, tab, space, backspace, forward_delete, up, down, left, right, home, end, page_up, page_down, f1 to f12, or a single character. Modifiers are cmd, shift, alt, ctrl and fn. \"delete\" means backspace. Returns a new screenshot.",
            inputSchema: schema([
                "keys": keysProperty,
                "repeat": repeatProperty,
            ], required: ["keys"])
        ),
        MCPTool(
            name: ToolName.moveMouse.rawValue,
            description: "Move the pointer to a point without clicking, to reveal a hover menu or tooltip. Returns a new screenshot. Then the pointer goes back to where the user had it, so to use something that shows only while the pointer is there, move there and click it in one do_actions list.",
            inputSchema: schema(["x": xProperty, "y": yProperty], required: ["x", "y"])
        ),
        MCPTool(
            name: ToolName.openApp.rawValue,
            description: "Open an application, or switch to it if it is already open, by name: for example Safari, Notes or System Settings. Faster and more reliable than clicking the Dock. Returns a new screenshot.",
            inputSchema: schema([
                "name": ["type": "string", "description": "The application's name as shown in Finder."],
            ], required: ["name"])
        ),
        MCPTool(
            name: ToolName.openURL.rawValue,
            description: "Open a web address in the user's default browser. Only http and https addresses. Returns a new screenshot.",
            inputSchema: schema([
                "url": ["type": "string", "description": "The full address, such as https://www.apple.com."],
            ], required: ["url"])
        ),
        MCPTool(
            name: ToolName.wait.rawValue,
            description: "Pause, then take a new screenshot. Use this while something is loading.",
            inputSchema: schema([
                "seconds": secondsProperty,
            ])
        ),
        MCPTool(
            name: ToolName.doActions.rawValue,
            description: "Do a few actions in one go, in order, with one screenshot at the end. Use it when you are sure of the next steps from the latest screenshot, such as clicking a field, typing into it and pressing Return, or opening a menu and clicking an item whose place you already know. Do not use it when a step depends on seeing what the one before did. Each action takes the same arguments as the tool of that name, with all coordinates from the latest screenshot. Wingsuit waits between actions only as long as the screen needs, stops at the first one that cannot be done, and says how far it got. If any action is not right, none is done.",
            inputSchema: schema([
                "actions": [
                    "type": "array",
                    "minItems": 1,
                    "maxItems": .int(ActionBatch.maximumActions),
                    "description": "The actions, in the order to do them.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "action": ["type": "string", "enum": .array(ActionBatch.tools.map { .string($0.rawValue) }),
                                       "description": "Which tool this action is. The other fields are that tool's arguments."],
                            "x": xProperty, "y": yProperty,
                            "button": buttonProperty, "clicks": clicksProperty, "modifiers": modifiersProperty,
                            "from_x": xProperty, "from_y": yProperty, "to_x": xProperty, "to_y": yProperty,
                            "direction": directionProperty, "amount": amountProperty,
                            "text": textProperty, "press_enter": pressEnterProperty,
                            "keys": keysProperty, "repeat": repeatProperty,
                            "seconds": secondsProperty,
                        ],
                        "required": ["action"],
                    ],
                ],
            ], required: ["actions"])
        ),
        MCPTool(
            name: ToolName.highlight.rawValue,
            description: "Draw circles on the user's screen to show them where to click or look. Each item is a point and a short label such as \"Click here\". Replaces any circles already showing. When the user clicks inside one of them, all of them go away. The circles never appear in screenshots.",
            inputSchema: schema([
                "items": [
                    "type": "array",
                    "minItems": 1,
                    "maxItems": .int(maximumHighlights),
                    "items": [
                        "type": "object",
                        "properties": [
                            "x": xProperty,
                            "y": yProperty,
                            "label": ["type": "string", "description": "A few words shown beside the circle."],
                            "click": ["type": "boolean", "description": "Whether clicking this spot is the whole step. Defaults to true. Set it to false when the user should do something else there, such as type, drag or just look: the circle then stays until they say they are done."],
                        ],
                        "required": ["x", "y", "label"],
                    ],
                ],
            ], required: ["items"])
        ),
        MCPTool(
            name: ToolName.clearHighlights.rawValue,
            description: "Remove every circle from the user's screen.",
            inputSchema: schema([:])
        ),
        MCPTool(
            name: ToolName.requestApproval.rawValue,
            description: "Ask the user for permission before an action that is risky or hard to undo. Describe exactly what you are about to do in one plain sentence. Waits for the user's answer and returns whether they approved. Call it by itself, never together with the action. After an approval you get a new screenshot, because the screen may have changed while the user was deciding: use that one for the next step.",
            inputSchema: schema([
                "action": ["type": "string", "description": "What you are about to do, for example \"Send the email to Sam Lee\"."],
            ], required: ["action"])
        ),
        MCPTool(
            name: ToolName.remember.rawValue,
            description: "Save something about the user to remember in future conversations: a lasting fact or preference they told you or showed you, such as the apps they use, where they keep their files, how they like replies, or the names of their things. One short sentence. Not details that only matter for the task at hand, and never passwords, codes, card, account or ID numbers, or health details unless the user explicitly asks. To change something already remembered, pass its id instead of saving it again. Returns the id.",
            inputSchema: schema([
                "text": ["type": "string", "maxLength": .int(MemoryBook.maximumLength), "description": "What to remember, for example \"Uses Chrome as their main browser.\""],
                "id": ["type": "string", "description": "Only to update something already remembered: its id from the memory list, such as m3."],
            ], required: ["text"])
        ),
        MCPTool(
            name: ToolName.forget.rawValue,
            description: "Delete something you remember about the user, by its id from the memory list, for example when the user asks you to forget it or it is no longer true.",
            inputSchema: schema([
                "id": ["type": "string", "description": "The id from the memory list, such as m3."],
            ], required: ["id"])
        ),
    ]
}
