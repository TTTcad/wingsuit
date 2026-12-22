import AppKit

// choose_menu: an item from the menus of the app in front, by its titles. To every rule it is an action like a
// click: the mode, the user's OK, off-limits apps, Stop, lists and the history.

extension ToolRouter {
    static let noAppForMenusMessage = "Nothing was chosen: no app is in front. Open the app first, for example with open_app."
    static let otherAppInFrontMessage = "Nothing was chosen: another app came to the front, or the user clicked somewhere, so it may no longer be meant for what is there. See where things stand before you go on."

    /// The app whose menus an action means: the one it names, or the one in front.
    enum MenuTarget {
        case app(MenuApp, isNamed: Bool)
        /// There is none, and why, in words for Claude.
        case none(String)
    }

    func menuTarget(_ arguments: ToolArguments) throws -> MenuTarget {
        if let name = try MenuPath.namedApp(arguments) {
            guard let app = menuHooks.app(name) else {
                return .none("Nothing was chosen: “\(ActionDescriber.preview(name, limit: 40))” isn't open. Open it first, with open_app.")
            }
            return .app(app, isNamed: true)
        }
        guard let app = menuHooks.appInFront() else { return .none(Self.noAppForMenusMessage) }
        return .app(app, isNamed: false)
    }

    /// What the user is asked about a menu item, and what is done once they allow it.
    struct MenuQuestion {
        /// With the app's name, and the titles just as the app has them.
        var asked: JSONValue
        /// The item with these very titles, and no other: they are what the user has seen.
        var allowed: JSONValue
        /// Why there is nothing to ask, in words for Claude.
        var problem: String?
    }

    /// Before the user is asked about a menu item: looks whether it is there at all, so nothing is asked about
    /// that would only fail.
    func menuItemToAskAbout(_ input: JSONValue, stopped: @escaping () -> Bool) async throws -> MenuQuestion {
        let arguments = ToolArguments(input)
        let path = try MenuPath(arguments)
        let app: MenuApp
        switch try menuTarget(arguments) {
        case .none(let problem): return MenuQuestion(asked: input, allowed: input, problem: problem)
        case .app(let target, let isNamed):
            app = target
            // An app that isn't in front dims more of its menus than it will once it is. Asked about in Claude's words,
            // it is looked for by those afterwards.
            if isNamed, menuHooks.appInFront()?.processID != app.processID { return MenuQuestion(asked: input, allowed: input) }
        }
        switch await MenuChooser.find(path, in: app, menuHooks.menus(app), stopped: stopped) {
        case .found(let way):
            var members = arguments.members
            members["path"] = .array(way.map { .string($0.entry.title) })
            var allowed = members
            allowed[MenuPath.exactArgument] = true
            members["app"] = .string(app.name)
            return MenuQuestion(asked: .object(members), allowed: .object(allowed))
        case .problem(let problem):
            return MenuQuestion(asked: input, allowed: input, problem: problem)
        case .stopped:
            return MenuQuestion(asked: input, allowed: input, problem: Self.stoppedMessage)
        }
    }

    /// Finds the item, and chooses it. `keysMoved` turns true once the app in front may no longer be the one
    /// this was meant for, as for keys.
    func chooseMenuItem(_ arguments: ToolArguments, keysMoved: () -> Bool, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let path = try MenuPath(arguments)
        let app: MenuApp
        switch try menuTarget(arguments) {
        case .none(let problem): return .notDone(problem)
        case .app(let target, let isNamed):
            app = target
            if isNamed, menuHooks.appInFront()?.processID != app.processID, let problem = await bringForward(app, stopped: stopped) {
                return problem
            }
        }
        let menus = menuHooks.menus(app)
        var titles = path.titles
        for attempt in 0..<MenuChooser.tries {
            let way: [MenuChooser.Step]
            switch await MenuChooser.find(path, in: app, menus, inStillMenu: attempt > 0, stopped: stopped) {
            case .stopped:
                return .notDone("Nothing was chosen. \(Self.stoppedMessage)")
            case .problem(let problem):
                // Allowed was the very item in the question. Claude sees how things are now, and asks about another.
                return path.isExact ? .cutShort(Self.noLongerAsAllowed(problem)) : .notDone(problem)
            case .found(let found):
                way = found
            }
            titles = way.map(\.entry.title)
            // Reading the menus took a moment. Looked at once more right before the item is chosen.
            if let said = await givingWayInList(stopped: stopped) { return .cutShort(said) }
            if stopped() { return .notDone("Nothing was chosen. \(Self.stoppedMessage)") }
            if let refusal = try offLimitsRefusal(.chooseMenu, arguments, points: []) { return .notDone(refusal) }
            guard menuHooks.appInFront()?.processID == app.processID, !keysMoved() else {
                Log.write("Not done: another app came to the front before a menu item was chosen")
                return .cutShort(Self.otherAppInFrontMessage)
            }
            switch await MenuChooser.choose(way, menus) {
            case .chosen: return .done("Chose \(MenuPath.shown(titles)) in \(app.name).", settle: .pointer)
            case .refused: return .notDone("Nothing was chosen: \(app.name) didn't take \(MenuPath.shown(titles)). Try it another way.")
            case .changed: Log.write("A menu changed just as an item was to be chosen; looking for it again")
            }
        }
        return .notDone(MenuTitles.keepsChanging(titles))
    }

    private static func noLongerAsAllowed(_ problem: String) -> String {
        "What the user allowed can't be done any more. \(problem) Whatever you choose now, the user will be asked about it."
    }

    /// Brings the app Claude named to the front, and waits until it is there. Returns what came of it if it isn't.
    private func bringForward(_ app: MenuApp, stopped: @escaping () -> Bool) async -> ActOutcome? {
        await menuHooks.bringForward(app)
        let deadline = Date().addingTimeInterval(3)
        while menuHooks.appInFront()?.processID != app.processID, Date() < deadline, !stopped() { await snooze(0.05) }
        if stopped() { return .notDone("Nothing was chosen. \(Self.stoppedMessage)") }
        guard menuHooks.appInFront()?.processID == app.processID else {
            return .notDone("Nothing was chosen: \(app.name) didn't come to the front. Try open_app, then choose_menu once more.")
        }
        // In a Space of its own, it is only there once the screen has stopped sliding. Its menus know of its window then.
        await waitForSpace(stopped: stopped)
        await snooze(0.1)
        return nil
    }
}
