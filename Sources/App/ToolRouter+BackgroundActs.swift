import AppKit

// What Claude does in the window it works in in the background: clicks, text, keys, scrolling, menus, web pages, and lists
// of these. An app hands keys, shortcuts and menus to whichever of its windows is in use there, and the user may be in the
// same app, or in the very same window. So before anything is done, it is looked at where it would end up.

extension ToolRouter {
    // MARK: Where the user is

    /// Where the user is, from the window Claude works in.
    enum Presence: Equatable {
        /// In another app.
        case away
        /// In the same app, in another window.
        case beside
        /// In that very window.
        case here
    }

    /// While the user is in the window Claude works in, it leaves everything there to them for so long after they last typed,
    /// clicked or scrolled, in seconds.
    static let userComesFirstFor = 4.0

    func presence(in place: BackgroundWork.Place, stopped: () -> Bool = { false }) async -> Presence {
        guard await userIsOrComes(to: place, stopped: stopped) else { return .away }
        guard let window = place.window else { return .beside }
        let inUse = await place.ui.asking { WindowInUse.now($0) }
        // Without a word from the app about which one is in use, it is the only one there is, or may be any.
        if inUse == window.element || inUse == nil && place.others.isEmpty { return .here }
        return .beside
    }

    /// Whether they are in the app, or on their way there.
    private func userIsOrComes(to place: BackgroundWork.Place, stopped: () -> Bool = { false }) async -> Bool {
        await background.front.userIsOrComes(to: place.app.processID, backgroundHooks, stopped: stopped) {
            await place.ui.asking { $0.value($0.app, .isInFront)?.flag } == true
        }
    }

    /// Sees to it that keys, shortcuts and menus go to Claude's window. Returns why they don't, for Claude.
    private func leadToWindow(_ place: BackgroundWork.Place, _ presence: Presence) async -> String? {
        if presence == .beside { return BackgroundWording.goesElsewhere("", place.app.name, isUsers: true) }
        guard presence == .away, let window = place.window else { return nil }
        let before = await place.ui.asking { WindowInUse.now($0) }
        if before == window.element { return nil }
        // One in the Dock would come out of it. Without another window, there is nowhere else they could go.
        if !window.isMinimized, await place.ui.asking({ WindowInUse.make(window.element, $0) }) {
            if background.place?.inUseBefore == nil, let before { background.place?.inUseBefore = (before, window.element) } else { background.place?.inUseBefore?.ours = window.element }
            return nil
        }
        guard !place.others.isEmpty || before != nil else { return nil }
        let title = await place.ui.asking { ui in WindowInUse.now(ui).flatMap { ui.value($0, .title)?.text } ?? "" }
        return BackgroundWording.goesElsewhere(title, place.app.name, isUsers: false)
    }

    // MARK: The user has something to say

    /// Right before something is done in the window: finding the control, or a menu item, takes a moment, and so does the user's
    /// answer to a question. If they have begun to say something meanwhile, it waits for that, and isn't done once Claude has
    /// words to read, just as on the screen. Returns what to tell Claude if it isn't to be done.
    private func givingWayInBackground(_ place: BackgroundWork.Place, stopped: () -> Bool) async -> ActOutcome? {
        let isAlone = !background.front.userIsIn(place.app.processID, backgroundHooks)
        return await givingWayInList(leavingUserAlone: isAlone, stopped: stopped).map { .cutShort($0) }
    }

    /// The same for keys, shortcuts and menu items, which end up in whatever window is in use in the app: the user may have come
    /// to it since that was looked at.
    private func whyNotNow(_ place: BackgroundWork.Place, stopped: () -> Bool) async -> ActOutcome? {
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        let presence = await presence(in: place, stopped: stopped)
        // That can have waited for them for a moment, in which they may have pressed Stop.
        if stopped() { return .notDone(Self.stoppedMessage) }
        if presence == .here, background.front.moves.sinceAnything < Self.userComesFirstFor { return .cutShort(BackgroundWording.userIsHere) }
        return await leadToWindow(place, presence).map { .notDone($0) }
    }

    /// Tells from now on, while keys go to Claude's window one after another, whether the user has come to the app, or gone on in that very
    /// window if they were there: their keys and Claude's would mix, or Claude's go to whatever they are in. Asked right before each key.
    /// - Parameter began: when it was looked at for the last time where they are.
    private func userComes(to place: BackgroundWork.Place, since began: Double, stopped: @escaping () -> Bool) -> () async -> Bool {
        let front = background.front, wasElsewhere = !front.userIsIn(place.app.processID, backgroundHooks)
        return { await self.userIsOrComes(to: place, stopped: stopped) && (wasElsewhere || front.moves.sinceAnything < UsersMoves.now - began) }
    }

    /// Keys on their way to an app alone never wait for the user, who has the keyboard all the while. They end once there are
    /// words for Claude, which may be about what it is typing.
    private var wordsEndKeys: Bool { talk.hasWordsForClaude }

    // MARK: Checks

    /// The checks an action makes before anything is done, or the user is asked.
    func checkInBackground(_ step: ActionBatch.Step) throws {
        let arguments = ToolArguments(step.arguments)
        try validate(step.tool, arguments)
        guard let place = background.place else { throw ToolFailure(BackgroundWording.needsPlace) }
        if OffLimits.contains(offLimitsApps(), place.app.bundleID) { throw ToolFailure(OffLimits.refusal(place.app.name)) }
        if helper != nil, let refusal = try refusalForHelper(step.tool, arguments, in: place) { throw ToolFailure(refusal) }
        switch step.tool {
        case .click:
            let button = try arguments.optionalString("button")?.lowercased() ?? "left"
            let held = try modifiers(arguments)
            if button == "right" || held.contains(.control) { throw ToolFailure(BackgroundWording.rightClick) }
            let how = try ClickHow(checking: arguments)
            if button == "middle" || how.inPlace { throw ToolFailure(BackgroundWording.noPointer) }
            if how.seconds != nil { throw ToolFailure(BackgroundWording.noHolding) }
            try checkAim(arguments, in: place)
        case .scroll:
            try checkAim(arguments, in: place)
        case .drag:
            for (x, y) in [("from_x", "from_y"), ("to_x", "to_y")] { _ = try picturePoint(arguments, x, y, in: place) }
        case .pressKey:
            guard try KeyPresses(arguments).isPlain else { throw ToolFailure(BackgroundWording.noHolding) }
        case .moveMouse:
            throw ToolFailure(BackgroundWording.noPointer)
        case .chooseMenu:
            if let named = try arguments.optionalString("app")?.trimmed, !named.isEmpty, !AppNameGuess.isMeant(named, for: place.app.name),
               menuHooks.app(named)?.processID != place.app.processID {
                throw ToolFailure("Not done: you are working in \(place.app.name). Call use_app for the other app first.")
            }
            if let number = try arguments.optionalInt("control") {
                guard let control = place.book.control(number), place.book.isThere(number) else { throw ToolFailure(BackgroundWording.unknownControl(number)) }
                guard control.kind.opensMenu || place.menuButtons.contains(control.element) else {
                    throw ToolFailure("Not done: \(number) is \(ControlHand.words(control.kind, control.name)), not a pop-up menu.")
                }
            }
        default: break
        }
    }

    /// What a helper leaves to the lead, as far as the call itself tells.
    private func refusalForHelper(_ tool: ToolName, _ arguments: ToolArguments, in place: BackgroundWork.Place) throws -> String? {
        if let refusal = HelperRules.refusal(for: tool, hasPlace: true) { return refusal }
        switch tool {
        case .typeText: return HelperRules.refusal(toType: try textToType(arguments), pressesReturn: try arguments.optionalBool("press_enter") ?? false, in: place.app.bundleID)
        case .pressKey: return try KeyPresses(arguments).combo.flatMap { HelperRules.refusal(for: $0, in: place.app.bundleID) }
        default: return nil
        }
    }

    private func checkAim(_ arguments: ToolArguments, in place: BackgroundWork.Place) throws {
        guard place.window != nil else { throw ToolFailure("Not done. " + Self.withoutWindow(place)) }
        guard let number = try arguments.optionalInt("control") else {
            guard arguments.has("x") || arguments.has("y") else { throw ToolFailure(BackgroundWording.needsPlace) }
            _ = try picturePoint(arguments, "x", "y", in: place)
            return
        }
        guard place.book.control(number) != nil, place.book.isThere(number) else { throw ToolFailure(BackgroundWording.unknownControl(number)) }
    }

    /// Where a place in the latest picture of the window was on the screen then.
    private func picturePoint(_ arguments: ToolArguments, _ xKey: String, _ yKey: String, in place: BackgroundWork.Place) throws -> CGPoint {
        let x = try arguments.double(xKey), y = try arguments.double(yKey)
        guard let mapping = place.mapping else { throw ToolFailure("Not done: there is no picture of the window to go by. Give the number of a control.") }
        guard mapping.contains(imageX: x, imageY: y) else {
            throw ToolFailure("\(String(format: "(%.0f, %.0f)", x, y)) is outside the latest picture of the window, which is \(mapping.imageWidth)×\(mapping.imageHeight) pixels. Use coordinates from that picture.")
        }
        let point = mapping.screenPoint(imageX: x, imageY: y)
        return CGPoint(x: point.x, y: point.y)
    }

    private func modifiers(_ arguments: ToolArguments) throws -> Set<KeyModifier> {
        Set(try (arguments.optionalArray("modifiers") ?? []).compactMap { $0.stringValue.flatMap { KeyModifier.aliases[$0.lowercased()] } })
    }

    // MARK: What is meant

    /// What an action means, once it has been found in the window.
    private enum Aim {
        /// `window`: the one it is in, which can be a small one over Claude's.
        case at(AppElement, window: AppElement, point: CGPoint?, number: Int?)
        case problem(ActOutcome)
    }

    /// Where a place in the picture is now: the user may have moved the window since.
    private func pointNow(_ arguments: ToolArguments, _ xKey: String, _ yKey: String, in place: BackgroundWork.Place) async throws -> Result<CGPoint, Message> {
        let then = try picturePoint(arguments, xKey, yKey, in: place)
        guard let window = place.window, let frame = await place.ui.asking({ $0.frame(window.element) }) else { return .success(then) }
        guard abs(frame.width - place.pictured.width) < 2, abs(frame.height - place.pictured.height) < 2 else { return .failure(.init(BackgroundWording.changedSize)) }
        return .success(CGPoint(x: then.x + frame.minX - place.pictured.minX, y: then.y + frame.minY - place.pictured.minY))
    }

    private func aim(_ arguments: ToolArguments, in place: BackgroundWork.Place) async throws -> Aim {
        guard let window = place.window else { return .problem(.notDone("Not done. " + Self.withoutWindow(place))) }
        // Once the user is in another window of the app, what lies over Claude's can be that one's.
        var palettes = place.palettes
        let isBeside = await presence(in: place) == .beside
        if isBeside, !palettes.isEmpty {
            let (all, inUse) = await place.ui.asking { (BackgroundWindow.all(of: $0) ?? [], WindowInUse.now($0)) }
            let own = await smallWindows(of: place, over: window, among: all, inUse: inUse, floating: newMenus(in: place)).own
            palettes = palettes.filter { palette in own.contains { $0.element == palette.element } }
        }
        var point: CGPoint?
        if arguments.has("x"), arguments.has("y") {
            switch try await pointNow(arguments, "x", "y", in: place) {
            case .success(let now): point = now
            case .failure(let message): return .problem(.cutShort(message.text))
            }
        }
        if let number = try arguments.optionalInt("control") {
            guard let control = place.book.control(number), place.book.isThere(number) else { return .problem(.notDone(BackgroundWording.unknownControl(number))) }
            let small = palette(of: control, in: place)
            if let small, !palettes.contains(where: { $0.element == small }) { return .problem(.cutShort(BackgroundWording.unknownControl(number))) }
            let (isThere, now) = await place.ui.asking { ui -> (Bool, WindowControl?) in
                guard ui.isThere(control.element) else { return (false, nil) }
                // What can be seen of it has moved along with the window.
                let frame = control.palette == nil && !control.clip.isInfinite ? ui.frame(window.element) : nil
                let clip = frame.map { control.clip.offsetBy(dx: $0.minX - window.frame.minX, dy: $0.minY - window.frame.minY) } ?? control.clip
                return (true, WindowReader.look(at: control.element, clip: clip, of: ui))
            }
            guard isThere else { return .problem(.cutShort(BackgroundWording.unknownControl(number))) }
            // A row can stand for something else once its list has moved on.
            if let now {
                var likeness = place.book.likeness(number, now)
                if likeness == .alike {
                    let listed = palettes
                    let contents = await place.ui.asking { WindowReader.read(window.element, palettes: listed, of: $0) }
                    likeness = place.book.hasMoved(number, in: contents) ? .other : .same
                }
                if likeness == .other { return .problem(.cutShort(BackgroundWording.otherControl(number, now: ControlHand.words(now.kind, now.name)))) }
            }
            return .at(control.element, window: small ?? window.element, point: point, number: number)
        }
        guard let point else { return .problem(.notDone(BackgroundWording.needsPlace)) }
        let others = Set((place.others + place.theirs).map(\.element)), own = isBeside ? Set(palettes.map(\.element)) : nil
        guard let hit = await place.ui.asking({ ControlHand.hit(at: point, in: window.element, others: others, palettes: own, $0) }) else {
            return .problem(.notDone(BackgroundWording.cannot("There is nothing of the window at that spot.")))
        }
        return .at(hit.element, window: hit.window, point: point, number: place.book.number(of: hit.element))
    }

    /// The small window that a control is in, if it is in one.
    private func palette(of control: WindowControl, in place: BackgroundWork.Place) -> AppElement? {
        control.palette.flatMap { title in place.palettes.first { $0.title == title && $0.frame == control.clip } ?? place.palettes.first { $0.title == title } }?.element
    }

    /// The control an element is, or is a part of.
    private nonisolated static func controlAround(_ element: AppElement, in window: AppElement, _ ui: AppInterface) -> WindowControl? {
        guard let links = ElementLink.chain(from: element, upTo: window, ui) else { return nil }
        return links.lazy.filter { $0.kind != nil }.compactMap { WindowReader.look(at: $0.element, of: ui) }.first
    }

    // MARK: Doing it

    /// Carries out one action in the window, by itself or as part of a list.
    /// - Parameters:
    ///   - allowed: the control the user has allowed it for, if they were asked: nothing else is worked.
    ///   - isInList: more is to follow, so a key that may have been ignored has to show first.
    func actInBackground(_ tool: ToolName, _ arguments: ToolArguments, allowed: AppElement? = nil, isInList: Bool = false,
                         stopped: @escaping () -> Bool) async throws -> ActOutcome {
        guard let place = background.place else { return .notDone(BackgroundWording.needsPlace) }
        if let gone = hasQuit(place) { return .notDone(gone) }
        if OffLimits.contains(offLimitsApps(), place.app.bundleID) {
            leaveBackground()
            return .notDone(OffLimits.refusal(place.app.name))
        }
        if tool.operatesComputer || ActionLabel.given(in: arguments) != nil { says(tool, arguments) }
        var presence = Presence.away
        if tool.operatesComputer {
            presence = await self.presence(in: place, stopped: stopped)
            // The user comes first in the window they are in: a click would take their caret, and another note their text.
            if presence == .here, background.front.moves.sinceAnything < Self.userComesFirstFor { return .cutShort(BackgroundWording.userIsHere) }
            background.front.acting(in: place.app.processID, by: background.worker)
            background.acted = (UsersMoves.now, backgroundHooks.openMenus(place.app.processID))
        }
        defer { if tool.operatesComputer { background.front.acting(in: place.app.processID, by: background.worker) } }

        switch tool {
        case .click:
            return try await clickInBackground(arguments, place, allowed: allowed, stopped: stopped)

        case .drag:
            guard let window = place.window else { return .notDone(BackgroundWording.needsPlace) }
            guard case .success(let from) = try await pointNow(arguments, "from_x", "from_y", in: place),
                  case .success(let to) = try await pointNow(arguments, "to_x", "to_y", in: place) else { return .cutShort(BackgroundWording.changedSize) }
            if let said = await givingWayInBackground(place, stopped: stopped) { return said }
            if stopped() { return .notDone("Nothing was dragged. \(Self.stoppedMessage)") }
            await pointOut(at: to, from: from, in: place)
            return await take(await place.ui.asking { ControlHand.selectText(from: from, to: to, in: window.element, $0) }, number: nil, settle: .light)

        case .scroll:
            return try await scrollInBackground(arguments, place, allowed: allowed, isInList: isInList, stopped: stopped)
        case .typeText:
            return try await typeInBackground(arguments, place, presence, isInList: isInList, stopped: stopped)
        case .pressKey:
            return try await pressInBackground(arguments, place, presence, isInList: isInList, stopped: stopped)
        case .chooseMenu:
            return try await chooseInBackground(arguments, place, presence, stopped: stopped)
        case .openURL:
            return try await openPageInBackground(arguments, place, stopped: stopped)

        case .wait:
            let call = try WaitCall(arguments)
            // In a list, the chat would go on saying what the action before it was.
            if call.seconds > Self.shortWait { says(tool, arguments) }
            return .done(await waitInBackground(call, stopped: stopped), settle: .none)

        case .moveMouse: return .notDone(BackgroundWording.noPointer)
        default: return .notDone("\(tool.rawValue) can't be done here.")
        }
    }

    private func clickInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, allowed: AppElement?, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let aim: (element: AppElement, window: AppElement, point: CGPoint?, number: Int?)
        switch try await self.aim(arguments, in: place) {
        case .problem(let outcome): return outcome
        case .at(let element, let window, let point, let number): aim = (element, window, point, number)
        }
        // Earlier actions of a list can have changed what is at that spot since the user allowed it.
        if let allowed, await place.ui.asking({ Self.controlAround(aim.element, in: aim.window, $0) })?.element != allowed { return .cutShort(BackgroundWording.changedWhileDeciding) }
        if let refusal = await whyNotClicked(aim.element, in: aim.window, of: place) { return .notDone(refusal) }
        let sheet = aim.window == place.window?.element ? place.sheet : nil
        let click = ControlHand.Click(point: aim.point, times: min(max(try arguments.optionalInt("clicks") ?? 1, 1), 3), holding: try modifiers(arguments), sheet: sheet)
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was clicked. \(Self.stoppedMessage)") }
        await pointOut(aim.element, at: aim.point, presses: click.times, in: place)
        let outcome = await working(place.ui, stopped: stopped, until: { await self.hasOpenMenu(place, from: aim.element) }) {
            ControlHand.click(aim.element, click, in: aim.window, $0)
        }
        // A button can open a menu although it doesn't say so: "+" or Share, say. It would take the user's keys.
        if await closeMenu(in: place, from: aim.element) {
            let control = await place.ui.asking { Self.controlAround(aim.element, in: aim.window, $0) }
            if let control { background.place?.menuButtons.insert(control.element) }
            let number = aim.number ?? control.flatMap { place.book.number(of: $0.element) }
            return .cutShort(BackgroundWording.openedMenu(control.map { ControlHand.words($0.kind, $0.name) } ?? "it", number: number))
        }
        return await take(outcome, number: aim.number, settle: .pointer)
    }

    /// Has a control worked, and doesn't wait for what comes of it: an app that shows a dialog only answers again
    /// once that has closed. Nor for an app that doesn't answer once the user presses Stop: nothing is done in it then.
    /// - Parameter isEnough: something has come of it that has to be dealt with at once.
    private func working(_ ui: AppInterface, stopped: () -> Bool, until isEnough: () async -> Bool, _ hand: @escaping @Sendable (AppInterface) -> ControlHand.Outcome) async -> ControlHand.Outcome {
        guard !ui.isOwnProcess else { return await ui.asking(hand) }
        let hasBegun = Locked(false), answer = Locked<ControlHand.Outcome?>(nil)
        var watched = ui
        let perform = ui.perform
        watched.perform = { element, action in
            hasBegun.withValue { $0 = true }
            return perform(element, action)
        }
        let watchedUI = watched
        Task.detached(priority: .userInitiated) {
            let outcome = hand(watchedUI)
            answer.withValue { $0 = outcome }
        }
        let began = Date()
        var round = 0
        while true {
            if let outcome = answer.withValue({ $0 }) { return outcome }
            let waited = Date().timeIntervalSince(began)
            round += 1
            // The press doesn't come back while a menu is open. Looking for one takes a moment itself.
            if waited > 0.04, round % 8 == 0, hasBegun.withValue({ $0 }), await isEnough() { return .done("Clicked it.") }
            if waited > 0.5, hasBegun.withValue({ $0 }) { return .done("Clicked it. The app is still busy with what came of that.") }
            if waited > 10 || stopped() { return .noAnswer }
            await snooze(0.004)
        }
    }

    /// What came of working a control, for Claude.
    private func take(_ outcome: ControlHand.Outcome, number: Int?, settle: SettleRule) async -> ActOutcome {
        func puts(textInto into: AppElement?) async {
            guard let into, let place = background.place else { return }
            let window = place.window?.element, listed = place.listedKind(of: into)
            background.place?.typing = await place.ui.asking { ui in
                // Some apps say that something else has the keyboard. As long as that stays so, text still goes here.
                let focus = window.flatMap { WindowInUse.focus(in: $0, ui) }
                let kind = WindowReader.look(at: into, of: ui)?.kind ?? listed
                return .init(element: into, kind: kind ?? .textField, isKindOpen: kind == nil, besides: focus == into ? nil : focus)
            }
        }
        switch outcome {
        case .done(let words, let into):
            await puts(textInto: into)
            return .done(words, settle: settle)
        case .partly(let words, let into):
            await puts(textInto: into)
            return .cutShort(words)
        case .cannot(let why): return .notDone(BackgroundWording.cannot(why))
        case .opensMenu(_, let words): return .notDone(BackgroundWording.opensMenu(words, number: number))
        case .gone: return .cutShort("Not done: that isn't in the window any more. Go by the new list.")
        case .noAnswer: return .notDone(BackgroundWording.notAnswering(background.place?.app.name ?? "The app"))
        }
    }

    // MARK: Menus that lie over what the user is doing

    /// Where the app has menus open that weren't when Claude's last action began. None if the user has clicked since: with
    /// that, any that was open has closed, so what is there now is theirs.
    func newMenus(in place: BackgroundWork.Place) -> [CGRect] {
        guard let acted = background.acted, background.front.moves.sinceClick > UsersMoves.now - acted.at else { return [] }
        return backgroundHooks.openMenus(place.app.processID).filter { !acted.menus.contains($0) }
    }

    /// Whether a menu has come up because of Claude. Other things, such as a list of suggestions, lie as high as menus do.
    private func hasOpenMenu(_ place: BackgroundWork.Place, from button: AppElement?) async -> Bool {
        let places = newMenus(in: place)
        guard !places.isEmpty else { return false }
        return await place.ui.asking { OpenMenu.find(from: button, at: places, $0) != nil }
    }

    /// Closes a menu that came up because of Claude: it would lie over what the user is doing and take their keys, until
    /// they close it themselves. Whether there was one.
    /// - Parameter button: what was pressed. Nil if any will do.
    func closeMenu(in place: BackgroundWork.Place, from button: AppElement?) async -> Bool {
        guard await hasOpenMenu(place, from: button) else { return false }
        // Also after Stop, which nothing else in the app is done after.
        let ui = backgroundHooks.interface(place.app)
        for round in 0..<6 where round == 0 || !newMenus(in: place).isEmpty {
            let places = newMenus(in: place)
            let isClosed = round < 3 ? await ui.asking { OpenMenu.close(from: button, at: places, $0) } : false
            // An open menu takes the keys its app gets, whatever window is in use.
            if !isClosed { await BackgroundKeys(app: place.app.processID, post: backgroundHooks.post).press(NamedKey.escape.keyCode, []) }
            await snooze(0.06)
        }
        Log.write(newMenus(in: place).isEmpty ? "A menu that opened in the background was closed again" : "A menu that opened in the background doesn't close")
        return true
    }

    /// A menu that takes long to open comes when nobody chooses from it any more. For a while, whatever becomes of the
    /// request, it is closed as soon as it does.
    private func closeMenuThatComes(in place: BackgroundWork.Place, from button: AppElement?, seconds: Double = 8) {
        background.lateMenu?.cancel()
        background.lateMenu = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline, !Task.isCancelled {
                await snooze(0.1)
                guard let self, !Task.isCancelled, self.backgroundHooks.isRunning(place.app) else { return }
                if await self.closeMenu(in: place, from: button) { return }
            }
        }
    }

    // MARK: Text and keys

    /// Where text goes.
    private enum Keyboard {
        case field(BackgroundWork.TypingPlace)
        /// It was in a field, and has gone on to something that takes no text. What both are.
        case moved(from: String, to: String)
        case nowhere
        /// The app doesn't say in time what is there.
        case silent
    }

    /// Where text goes: where the app says its keyboard is, which can have gone on by itself, as when Return in a list makes the
    /// next line. An app that doesn't say has it where Claude put it last.
    private func keyboard(in place: BackgroundWork.Place, _ presence: Presence) async -> Keyboard {
        guard let window = place.window else { return .nowhere }
        let known = background.place?.typing
        let (typing, focus, isInField, look) = await place.ui.asking { ui -> (BackgroundWork.TypingPlace?, AppElement?, Bool, WindowControl?) in
            var typing = known.flatMap { ui.isThere($0.element) ? $0 : nil }
            if var open = typing, open.isKindOpen, let kind = WindowReader.look(at: open.element, of: ui)?.kind {
                (open.kind, open.isKindOpen) = (kind, false)
                typing = open
            }
            guard let focus = WindowInUse.focus(in: window.element, ui) else { return (typing, nil, false, nil) }
            let isInField = typing.map { $0.element == focus || $0.besides == focus || ElementLink.chain(from: focus, upTo: $0.element, ui) != nil } ?? false
            return (typing, focus, isInField, isInField ? nil : WindowReader.look(at: focus, of: ui))
        }
        if let typing, !typing.isKindOpen, known?.isKindOpen == true { background.place?.typing = typing }
        guard let focus, !isInField else { return typing.map { $0.isKindOpen ? .silent : .field($0) } ?? .nowhere }
        // In the window the user is in, that is where they are themselves.
        if presence != .here, let kind = look?.kind ?? place.listedKind(of: focus), kind.takesText || kind == .password {
            let now = BackgroundWork.TypingPlace(element: focus, kind: kind)
            background.place?.typing = now
            return .field(now)
        }
        guard let typing else { return .nowhere }
        let before = await words(for: typing)
        return .moved(from: before, to: look.map { ControlHand.words($0.kind, $0.name) } ?? "something else in the window")
    }

    /// The same for the list Claude gets, with how much of the text there is selected.
    func caret(in place: BackgroundWork.Place, _ presence: Presence) async -> ControlBook.Caret? {
        guard case .field(let field) = await keyboard(in: place, presence), field.kind != .password else { return nil }
        return await place.ui.asking { ui in .init(element: field.element, selected: ui.value(field.element, .selectedRange)?.range?.length ?? 0) }
    }

    /// “the text field “Title””.
    private func words(for field: BackgroundWork.TypingPlace) async -> String {
        guard let ui = background.place?.ui else { return "the \(field.kind.words)" }
        let name = await ui.asking { WindowReader.look(at: field.element, of: $0)?.name ?? "" }
        let listed = background.place.flatMap { place in place.book.number(of: field.element).flatMap(place.book.control) }?.name ?? ""
        return ControlHand.words(field.kind, name.isEmpty ? listed : name)
    }

    /// What the last text that was put in a field and didn't show there tells: the ways that have done nothing in it, of which one that was only
    /// slow to show it is none, and whether this very text is there by now.
    private func lastTry(in field: AppElement, _ text: String, chromes: AppElement?) async -> (vain: Set<ControlTyping.Way>, hasArrived: Bool) {
        guard let place = background.place else { return ([], false) }
        var hasArrived = false
        if let unclear = place.unclear, unclear.element == field {
            background.place?.unclear = nil
            let now = await place.ui.asking { ui -> TextState in
                if let chromes { ui.catchUp(chromes) }
                return TextState(of: field, ui)
            }
            let isThere = unclear.before.tookIn(unclear.text, now: now)
            if unclear.didNothing, !isThere { background.place?.vain[field, default: []].insert(unclear.way) }
            hasArrived = isThere && unclear.text == text
        }
        return (background.place?.vain[field] ?? [], hasArrived)
    }

    private func typeInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, _ presence: Presence, isInList: Bool, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let text = try textToType(arguments)
        let pressesReturn = try arguments.optionalBool("press_enter") ?? false
        guard let window = place.window else { return .notDone(BackgroundWording.noFocus) }
        let field: BackgroundWork.TypingPlace
        switch await keyboard(in: place, presence) {
        case .field(let found): field = found
        case .moved(let from, let to): return .notDone(BackgroundWording.keyboardMoved(from: from, to: to))
        case .nowhere: return .notDone(BackgroundWording.noFocus)
        case .silent: return .notDone(BackgroundWording.silentField(place.app.name))
        }
        if let problem = ControlTyping.problem(text, in: field.kind) { return .notDone(problem) }
        let isOnChromesPage = place.isOnChromesPage(field.element), isChromes = await place.ui.asking { isOnChromesPage || $0.isChromes(field.element) }
        let name = await words(for: field), chromes = isChromes ? window.element : nil
        let (vain, hasArrived) = await lastTry(in: field.element, text, chromes: chromes)
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was typed. \(Self.stoppedMessage)") }
        await pointOut(field.element, in: place)

        var isSure = true
        let isLong = field.kind == .textArea, patience = place.engine.patience
        func noteUnclear(_ before: TextState, _ way: ControlTyping.Way, didNothing: Bool) {
            background.place?.unclear = .init(element: field.element, way: way, before: before, text: text, didNothing: didNothing)
        }
        // Never a second time.
        let outcome: ControlTyping.Outcome = hasArrived ? .done(isSure: true)
            : await place.ui.asking { ControlTyping.type(text, into: field.element, isLong: isLong, besides: vain, chromes: chromes, patience: patience, $0) }
        switch outcome {
        case .done(let sure): isSure = sure
        case .unclear(let before, let way):
            noteUnclear(before, way, didNothing: true)
            return .cutShort(BackgroundWording.mayBeThere(name))
        case .noWay:
            // Things may be otherwise the next time.
            background.place?.vain[field.element] = nil
            return .notDone(BackgroundWording.takesNoText(name))
        case .gone: return .cutShort("Nothing was typed: that field isn't in the window any more. Go by the new list.")
        case .silent: return .notDone(BackgroundWording.silentField(place.app.name))
        case .noAnswer: return .cutShort("The app didn't answer while the text was put in, so it may be there or not. Look before you type it again.")
        case .needsKeys(let before):
            if let problem = await sendText(text, into: field, name, place, stopped: stopped) { return problem }
            if !before.saysSomething {
                isSure = false
            } else if !(await place.ui.asking { ControlTyping.shows(text, in: field.element, since: before, chromes: chromes, patience: patience, $0) }) {
                if stopped() { return .notDone("The text was sent, and the field doesn't show it. \(Self.stoppedMessage)") }
                // Whether it did anything at all, the look that follows may tell.
                noteUnclear(before, .keys, didNothing: false)
                background.mayBeIgnored = true
                return .cutShort(BackgroundWording.mayBeTyped(name, place.app.name))
            }
        }
        // Anything typed later goes on from there.
        if background.place?.typing == nil { background.place?.typing = field }
        let typed = hasArrived ? BackgroundWording.hasArrived(name)
            : isSure ? "Typed the text into \(name)" : "Sent the text to \(name), which doesn't say what it holds, so check the picture"
        guard pressesReturn else { return .done(typed + ".", settle: .light) }
        if stopped() { return .notDone("\(typed), but Return was not pressed. \(Self.stoppedMessage)") }
        // It sends what was typed, or starts a search: not once the user has said something else.
        if wordsEndKeys { return .cutShort("\(typed), but Return was not pressed: \(Self.userSpokeMidway)") }
        if let refusal = await whyNotPressed(.returnKey, typingIn: field.kind, in: place) { return .cutShort("\(typed). Return was not pressed. \(refusal)") }
        switch await place.ui.asking({ ControlTyping.pressReturn(in: field.element, field.kind, window: window.element, $0) }) {
        case .done, .partly: return .done(typed + " and pressed Return.", settle: .pointer)
        case .cannot(let why): return .cutShort("\(typed). Return was not pressed: \(why)")
        default: break
        }
        if let refusal = await whyNotNow(place, stopped: stopped) { return .cutShort("\(typed). Return was not pressed. \(refusal.words)") }
        guard await place.ui.asking({ WindowInUse.put(in: field.element, $0) }) else { return .cutShort("\(typed). Return was not pressed. \(BackgroundWording.notInField(name, place.app.name))") }
        let isDrawnByChromes = place.engine.isChromes
        let before = isInList ? await place.ui.asking { ui in
            if isDrawnByChromes { ui.catchUp(window.element) }
            return KeyTrace(in: window.element, ui)
        } : nil
        if stopped() { return .notDone("\(typed), but Return was not pressed. \(Self.stoppedMessage)") }
        await BackgroundKeys(app: place.app.processID, post: backgroundHooks.post).press(NamedKey.returnKey.keyCode, [])
        // What follows in a list may need it to have been taken.
        if let before { background.mayBeIgnored = !(await place.ui.asking { before.changes(Self.keyShows, in: window.element, isChromes: isDrawnByChromes, $0) }) }
        return .done(typed + " and sent Return to the app.", settle: .pointer)
    }

    /// How many characters go out before it is looked at once more where they go.
    private static let typedAtOnce = 40

    /// Sends a text to the app as keys, once the app itself says that its keyboard is in the field they are for, and for as long
    /// as it does. Returns what came between, if something did.
    private func sendText(_ text: String, into field: BackgroundWork.TypingPlace, _ name: String, _ place: BackgroundWork.Place,
                          stopped: @escaping () -> Bool) async -> ActOutcome? {
        let began = UsersMoves.now
        // Return sends in a chat on a web page, and ⇧Return goes up a cell in a spreadsheet. Nothing tells one page from another, so the helper says which.
        if helper != nil, text.contains(where: \.isNewline) { return .notDone(HelperRules.breaksAreKeys) }
        if let refusal = await whyNotNow(place, stopped: stopped) { return refusal }
        let userHasCome = userComes(to: place, since: began, stopped: stopped)
        let keys = BackgroundKeys(app: place.app.processID, post: backgroundHooks.post)
        let characters = Array(text)
        var sent = 0, hasCome = false
        while sent < characters.count {
            let isFirst = sent == 0
            let isThere = await place.ui.asking { isFirst ? WindowInUse.put(in: field.element, $0) : WindowInUse.isIn(field.element, $0) }
            if stopped() || !isThere || wordsEndKeys { break }
            // Tab and Return can take the keyboard somewhere else: that is looked at right after each.
            let most = characters[sent..<min(sent + Self.typedAtOnce, characters.count)]
            let part = most.firstIndex { $0 == "\t" || $0.isNewline }.map { most[...$0] } ?? most
            let went = await keys.type(String(part)) {
                if await userHasCome() { hasCome = true }
                return hasCome || stopped() || self.wordsEndKeys
            }
            sent += went
            if went < part.count { break }
            if part.last == "\t" { await snooze(0.04) }
        }
        guard sent < characters.count else { return nil }
        if stopped() { return .notDone(sent == 0 ? "Nothing was typed. \(Self.stoppedMessage)" : "Typing stopped after \(sent) of \(characters.count) characters. \(Self.stoppedMessage)") }
        if wordsEndKeys { return .cutShort(sent == 0 ? Self.userSpokeMessage : "Typing ended after \(sent) of \(characters.count) characters: \(Self.userSpokeMidway)") }
        // It may be them that the field has lost the keyboard to.
        if !hasCome { hasCome = await userHasCome() }
        guard sent > 0 else { return hasCome ? .cutShort(BackgroundWording.userIsHere) : .notDone(BackgroundWording.notInField(name, place.app.name)) }
        return .cutShort("Typing ended after \(sent) of \(characters.count) characters: " + (hasCome ? BackgroundWording.userCameMidway : "the app's keyboard is no longer in \(name). See where things stand before you go on."))
    }

    private func pressInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, _ presence: Presence, isInList: Bool,
                                   stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let keys = try KeyPresses(arguments)
        guard let combo = keys.combo, keys.isPlain else { return .notDone(BackgroundWording.noHolding) }
        if let refusal = BackgroundRules.refusal(for: combo, in: place.app.bundleID) { return .notDone(BackgroundWording.cannot(refusal)) }
        let key = try input.resolve(combo)
        guard !isForTheWholeMac(combo, key) else {
            return .notDone(BackgroundWording.cannot("\(combo.displayString) is one of macOS's own shortcuts, so no single app gets it."))
        }
        if stopped() { return .notDone("Nothing was pressed. \(Self.stoppedMessage)") }

        // The field that keys are meant for, if they are meant for one.
        var field: BackgroundWork.TypingPlace?
        if case .field(let found) = await keyboard(in: place, presence) { field = found }
        // All the text of a field, without its menu, which is often dimmed while the app isn't in front.
        if combo == KeyCombo(modifiers: [.command], key: .character("a")), let field, field.kind.takesText {
            let isDone = await place.ui.asking { ui -> Bool in
                // Without a word on how much there is, its menu has to do.
                guard let length = TextState(of: field.element, ui).length else { return false }
                return ui.set(field.element, .selectedRange, .range(NSRange(location: 0, length: length))) == nil
            }
            if isDone { return .done("Selected all the text in \(await words(for: field)). Typing replaces it.", settle: .light) }
        }
        let isShortcut = combo.modifiers.contains(.command) || combo.modifiers.contains(.control)
        if isShortcut {
            if let refusal = await leadToWindow(place, await self.presence(in: place, stopped: stopped)) { return .notDone(refusal) }
            if let outcome = try await pressItemOf(combo, times: keys.times, place, stopped: stopped) { return outcome }
        }
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was pressed. \(Self.stoppedMessage)") }
        if helper != nil, let refusal = HelperRules.refusal(for: combo, in: place.app.bundleID, isInField: field != nil) { return .notDone(refusal) }
        if case .named(let key) = combo.key, let refusal = await whyNotPressed(key, typingIn: field?.kind, in: place) { return .notDone(refusal) }
        await pointOut(field?.element, in: place)
        if let window = place.window, combo.modifiers.isEmpty, keys.times == 1 {
            var outcome: ControlHand.Outcome?
            if combo.key == .named(.returnKey) {
                let field = field
                outcome = await place.ui.asking { ControlTyping.pressReturn(in: field?.element, field?.kind, window: window.element, $0) }
            } else if combo.key == .named(.escape) {
                outcome = await place.ui.asking { ControlTyping.pressEscape(window: window.element, $0) }
            }
            if let outcome { return await take(outcome, number: nil, settle: .pointer) }
        }
        return await sendKey(combo, key, times: keys.times, for: field, place, presence, isInList: isInList, stopped: stopped)
    }

    /// Chooses the menu item that a shortcut stands for, so many times over. Nil if there is none: then the keys themselves
    /// are sent.
    private func pressItemOf(_ combo: KeyCombo, times: Int, _ place: BackgroundWork.Place, stopped: @escaping () -> Bool) async throws -> ActOutcome? {
        let menus = menuHooks.menus(place.app), keys = combo.displayString
        var pressed = 0, changes = 0
        /// Some of it is done, or nothing is.
        func ended(_ why: String, orElse outcome: ActOutcome) -> ActOutcome {
            pressed == 0 ? outcome : .cutShort("Pressed \(keys) \(pressed) of \(times) times: \(why)")
        }
        func wasStopped() -> ActOutcome {
            .notDone((pressed == 0 ? "Nothing was pressed. " : "Pressed \(keys) \(pressed) of \(times) times. ") + Self.stoppedMessage)
        }
        var userHasCome: () async -> Bool = { false }
        var search = await MenuChooser.find(combo, in: menus, stopped: stopped)
        while true {
            let way: [MenuChooser.Step]
            switch search {
            case .stopped: return wasStopped()
            case .notThere: return pressed == 0 ? nil : ended("nothing in the menus has that shortcut any more.", orElse: .notDone(""))
            case .found(let found): way = found
            }
            guard let entry = way.last?.entry else { return nil }
            let titles = way.map(\.entry.title)
            if let refusal = BackgroundRules.refusal(action: entry.action) { return .notDone(BackgroundWording.cannot(refusal)) }
            if helper != nil, let refusal = HelperRules.refusal(toChooseBy: titles) { return .notDone(refusal) }
            guard entry.isEnabled else {
                return ended("\(MenuPath.shown(titles)) is dimmed now.", orElse: .notDone(BackgroundWording.cannot("\(keys) stands for \(MenuPath.shown(titles)), which is dimmed right now. Some of an app's menu items only work while it is in front.")))
            }
            // Reading the menus took a moment. Looked at once more right before the item is chosen.
            if pressed == 0 {
                let began = UsersMoves.now
                if let why = await whyNotNow(place, stopped: stopped) { return why }
                userHasCome = userComes(to: place, since: began, stopped: stopped)
            } else if wordsEndKeys {
                return ended(Self.userSpokeMidway, orElse: .notDone(""))
            } else if await userHasCome() {
                return ended(BackgroundWording.userCameMidway, orElse: .notDone(""))
            }
            if stopped() { return wasStopped() }
            switch await MenuChooser.choose(way, menus) {
            case .chosen:
                pressed += 1
                if pressed == times { return .done("Pressed \(keys)\(times > 1 ? " \(times) times" : ""), which is \(MenuPath.shown(titles)).", settle: .pointer) }
                await snooze(0.05)
            case .refused:
                return ended("\(place.app.name) didn't take it any more.", orElse: .notDone(BackgroundWording.cannot("\(place.app.name) didn't take \(keys).")))
            case .changed:
                // As when “Undo Typing” has become “Undo Paste”.
                changes += 1
                guard changes < MenuChooser.tries + times else { return ended("the menus keep changing.", orElse: .notDone(MenuTitles.keepsChanging(titles))) }
                search = await MenuChooser.find(combo, in: menus, stopped: stopped)
            }
        }
    }

    /// How long a key gets to show that it was taken, in seconds.
    private nonisolated static let keyShows = 0.5

    /// The key itself, to that app alone, which hands it to whatever has the keyboard in the window in use there.
    private func sendKey(_ combo: KeyCombo, _ key: (keyCode: UInt16, flags: CGEventFlags), times: Int, for field: BackgroundWork.TypingPlace?, _ place: BackgroundWork.Place,
                         _ presence: Presence, isInList: Bool, stopped: @escaping () -> Bool) async -> ActOutcome {
        // Looking through the menus took a moment, and the user may have come to the app.
        let began = UsersMoves.now
        if let refusal = await whyNotNow(place, stopped: stopped) { return refusal }
        let userHasCome = userComes(to: place, since: began, stopped: stopped)
        if let field, field.besides == nil, !(await place.ui.asking { WindowInUse.put(in: field.element, $0) }) {
            return .notDone(BackgroundWording.notInField(await words(for: field), place.app.name))
        }
        let isTab = combo.key == .named(.tab) && combo.modifiers.isSubset(of: [.shift])
        let window = place.window?.element, isDrawnByChromes = place.engine.isChromes
        let before = isTab || isInList ? await place.ui.asking { ui in
            if isDrawnByChromes, let window { ui.catchUp(window) }
            return window.map { KeyTrace(in: $0, ui) }
        } : nil
        let sender = BackgroundKeys(app: place.app.processID, post: backgroundHooks.post)
        for time in 0..<times {
            func wasStopped() -> ActOutcome { .notDone("Pressed \(combo.displayString) \(time) of \(times) times. \(Self.stoppedMessage)") }
            if stopped() { return wasStopped() }
            if time > 0, wordsEndKeys { return .cutShort("Pressed \(combo.displayString) \(time) of \(times) times: \(Self.userSpokeMidway)") }
            if await userHasCome() { return .cutShort(time == 0 ? BackgroundWording.userIsHere : "Pressed \(combo.displayString) \(time) of \(times) times: \(BackgroundWording.userCameMidway)") }
            // Whether they come was waited for, for a moment perhaps.
            if stopped() { return wasStopped() }
            // The one before can have brought up a dialog.
            if time > 0, case .named(let named) = combo.key, let refusal = await whyNotPressed(named, typingIn: field?.kind, in: place) {
                return .cutShort("Pressed \(combo.displayString) \(time) of \(times) times: \(refusal)")
            }
            await sender.press(key.keyCode, key.flags)
            if time + 1 < times { await snooze(0.03) }
        }
        let sent = "Sent \(combo.displayString)\(times > 1 ? " \(times) times" : "") to the app"
        background.mayBeIgnored = true
        guard let before, let window else { return .done(sent + ".", settle: .light) }

        // Another key that follows, or some text, would go wrong if this one was ignored.
        let hasShown = await place.ui.asking { before.changes(Self.keyShows, in: window, isChromes: isDrawnByChromes, $0) }
        if hasShown { background.mayBeIgnored = false }
        guard isTab, let from = before.focus else { return .done(sent + ".", settle: .light) }
        guard hasShown, let now = await place.ui.asking({ ui in WindowInUse.focus(in: window, ui).map { ($0, WindowReader.look(at: $0, of: ui)) } }), now.0 != from else {
            let still = await place.ui.asking { WindowReader.look(at: from, of: $0) }
            return .cutShort(BackgroundWording.ignoredTab(combo.displayString, still.map { ControlHand.words($0.kind, $0.name) } ?? "the same place"))
        }
        // Goes where the keyboard is by now.
        if let current = background.place, case .field = await keyboard(in: current, presence) {} else { background.place?.typing = nil }
        return .done("\(sent): the keyboard is in \(now.1.map { ControlHand.words($0.kind, $0.name) } ?? "something else") now.", settle: .light)
    }

    /// Whether macOS takes a shortcut for itself, whatever app is meant.
    private func isForTheWholeMac(_ combo: KeyCombo, _ key: (keyCode: UInt16, flags: CGEventFlags)) -> Bool {
        if combo.modifiers.contains(.command), combo.key == .named(.tab) || combo.key == .named(.space) { return true }
        guard !combo.modifiers.isDisjoint(with: [.command, .control]) else { return false }
        var modifiers = NSEvent.ModifierFlags()
        for (flag, modifier) in [(CGEventFlags.maskCommand, NSEvent.ModifierFlags.command), (.maskShift, .shift), (.maskAlternate, .option), (.maskControl, .control)]
        where key.flags.contains(flag) { modifiers.insert(modifier) }
        return !SafeMode.isOn && SystemShortcut.enabled().contains { $0.keyCode == UInt32(key.keyCode) && $0.modifiers == modifiers }
    }

    // MARK: Scrolling, menus and pages

    private func scrollInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, allowed: AppElement?, isInList: Bool, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        guard let way = ScrollWay(rawValue: try scrollDirection(arguments)) else { return .notDone(BackgroundWording.needsPlace) }
        let notches = min(max(try arguments.optionalInt("amount") ?? 5, 1), 30)
        let aim: (element: AppElement, window: AppElement, point: CGPoint?)
        switch try await self.aim(arguments, in: place) {
        case .problem(let outcome): return outcome
        case .at(let found, let window, let spot, _): aim = (found, window, spot)
        }
        if let allowed, await place.ui.asking({ Self.controlAround(aim.element, in: aim.window, $0) })?.element != allowed { return .cutShort(BackgroundWording.changedWhileDeciding) }
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was scrolled. \(Self.stoppedMessage)") }
        await pointOut(aim.element, at: aim.point, in: place)
        switch await place.ui.asking({ ControlScrolling.scroll(aim.element, way, notches: notches, in: aim.window, $0) }) {
        case .done(let words): return .done(words, settle: .light)
        case .gone: return .cutShort("Not done: that isn't in the window any more. Go by the new list.")
        case .noAnswer: return .notDone(BackgroundWording.notAnswering(place.app.name))
        case .needsWheel: break
        }
        let frame = await place.ui.asking { $0.frame(aim.element) }
        guard let point = aim.point ?? frame.map({ CGPoint(x: $0.midX, y: $0.midY) }) else { return .notDone(BackgroundWording.cannot("There is nothing there that scrolls.")) }
        // The wheel goes to whichever of the app's windows is uppermost there. In use, Claude's is.
        let isCovered = await place.ui.asking { ui in ui.element(point).flatMap { ui.window(of: $0) }.map { $0 != aim.window } ?? false }
        if isCovered, let refusal = await whyNotNow(place, stopped: stopped) { return refusal }
        if stopped() { return .notDone("Nothing was scrolled. \(Self.stoppedMessage)") }
        await BackgroundKeys(app: place.app.processID, post: backgroundHooks.post).scroll(way, notches: notches, at: point)
        // What was scrolled has moved. In a list, what follows waits to see that.
        background.mayBeIgnored = !(isInList ? await place.ui.asking { ui in ui.waits(Self.keyShows) { ui.frame(aim.element) != frame } } : false)
        return .done("Sent the app \(notches) turn\(notches == 1 ? "" : "s") of the wheel, to scroll \(way.rawValue).", settle: .light)
    }

    private func chooseInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, _ presence: Presence, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let path = try MenuPath(arguments)
        if let number = try arguments.optionalInt("control") { return try await chooseFromPopUp(path, number, place, stopped: stopped) }
        // An app's menus are about the window in use there.
        if let refusal = await leadToWindow(place, presence) { return .notDone(refusal) }
        let menus = menuHooks.menus(place.app)
        var titles = path.titles
        for attempt in 0..<MenuChooser.tries {
            let way: [MenuChooser.Step]
            switch await MenuChooser.find(path, in: place.app, menus, inStillMenu: attempt > 0, refusal: { entry, menu, count in
                menu == 0 ? BackgroundRules.appleMenu : BackgroundRules.refusal(for: entry, menu: menu, of: count).map { BackgroundWording.cannot($0) }
            }, stopped: stopped) {
            case .stopped: return .notDone("Nothing was chosen. \(Self.stoppedMessage)")
            case .problem(let problem):
                let isDimmed = problem.contains(" is dimmed right now")
                return .notDone(problem + (isDimmed ? " Some items are dimmed only because the app isn't in front: bring_to_front would tell." : ""))
            case .found(let found): way = found
            }
            titles = way.map(\.entry.title)
            if helper != nil, let refusal = HelperRules.refusal(toChooseBy: titles) { return .notDone(refusal) }
            // Reading the menus took a moment. Looked at once more right before the item is chosen.
            if let why = await whyNotNow(place, stopped: stopped) { return why }
            if stopped() { return .notDone("Nothing was chosen. \(Self.stoppedMessage)") }
            switch await MenuChooser.choose(way, menus) {
            case .chosen: return .done("Chose \(MenuPath.shown(titles)).", settle: .pointer)
            case .refused: return .notDone(BackgroundWording.cannot("\(place.app.name) didn't take \(MenuPath.shown(titles))."))
            case .changed: Log.write("A menu changed just as an item was to be chosen; looking for it again")
            }
        }
        return .notDone(MenuTitles.keepsChanging(titles))
    }

    /// An item of a pop-up menu in the window. It has to open for that, for a moment, and would take the user's keys
    /// meanwhile: so that waits for a pause in their typing.
    private func chooseFromPopUp(_ path: MenuPath, _ number: Int, _ place: BackgroundWork.Place, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        guard let control = place.book.control(number), place.book.isThere(number) else { return .notDone(BackgroundWording.unknownControl(number)) }
        guard path.titles.count == 1 else { return .notDone("Nothing was chosen: for a pop-up menu, path has just the title of the item.") }
        let pause = 0.6, moves = background.front.moves
        let isQuiet: Bool? = await waiting(3, stopped, looking: 0.05) { moves.sinceKey >= pause ? true : nil }
        if stopped() { return .notDone("Nothing was chosen. \(Self.stoppedMessage)") }
        guard isQuiet == true else { return .cutShort(BackgroundWording.userTypesElsewhere) }
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was chosen. \(Self.stoppedMessage)") }
        let name = ControlHand.words(control.kind, control.name)
        let hooks = backgroundHooks, app = place.app.processID, isHelper = helper != nil
        await pointOut(control.element, presses: 1, in: place)
        // Two of them open at once would take each other's keys.
        let chosen = await background.front.turns.run { () -> PopUpMenu.Outcome? in
            // The user can have gone on typing while somebody else had their turn.
            let isQuiet: Bool? = await waiting(3, stopped, looking: 0.05) { moves.sinceKey >= pause ? true : nil }
            guard isQuiet == true, !stopped() else { return nil }
            background.lateMenu?.cancel()
            let outcome = await place.ui.asking {
                PopUpMenu.choose(path.titles[0], from: control.element, named: name, isOnPage: control.isInWebPage, refusal: { isHelper ? HelperRules.refusal(toChoose: $0) : nil },
                                 openMenus: { hooks.openMenus(app) }, $0)
            }
            // Should it have stayed open all the same, whatever came of it.
            if outcome != .opensNone { _ = await closeMenu(in: place, from: nil) }
            return outcome
        }
        guard let outcome = chosen else { return stopped() ? .notDone("Nothing was chosen. \(Self.stoppedMessage)") : .cutShort(BackgroundWording.userTypesElsewhere) }
        switch outcome {
        case .chosen(let title): return .done("Chose “\(title)” in \(name).", settle: .pointer)
        case .problem(let problem): return .notDone(problem)
        case .opensNone:
            // It may yet, when nobody chooses from it any more.
            closeMenuThatComes(in: place, from: control.isInWebPage ? nil : control.element)
            return .cutShort(BackgroundWording.opensNoMenu(name))
        case .gone: return .cutShort(BackgroundWording.unknownControl(number))
        }
    }

    /// Opens a web page in the user's browser, which stays where it is, and goes on there.
    private func openPageInBackground(_ arguments: ToolArguments, _ place: BackgroundWork.Place, stopped: @escaping () -> Bool) async throws -> ActOutcome {
        let (url, host) = try webAddress(arguments)
        var hasOpened = false
        if let refusal = try offLimitsRefusal(.openURL, arguments, points: []) { return .notDone(refusal) }
        // Where the user is, the page would open over what they have in front of them.
        let opensIn = AppLookup.current.appForURL(url)
        if let refusal = whyNotOpened(in: opensIn) { return .notDone(refusal) }
        if let opensIn, let front = backgroundHooks.frontApp(), front.bundleID == opensIn.bundleID, background.front.userIsIn(front.processID, backgroundHooks) {
            return .notDone(BackgroundWording.browserIsUsers(opensIn.name))
        }
        // In the browser Claude works in, it opens in the window in use there.
        if let opensIn, opensIn.bundleID == place.app.bundleID { _ = await leadToWindow(place, .away) }
        if let said = await givingWayInBackground(place, stopped: stopped) { return said }
        if stopped() { return .notDone("Nothing was opened. \(Self.stoppedMessage)") }
        let hooks = backgroundHooks
        // macOS says which app took it once that has: one that hangs would keep Claude, and the next request, waiting for ever.
        let answer: MenuApp?
        do {
            answer = try await background.front.turns.run {
                if stopped() { throw CancellationError() }
                hasOpened = true
                background.front.acting(in: nil, by: background.worker)
                if SafeMode.isOn { openingRecorder?(.webPage(url)) }
                return try await inTime(15, stopped) { await hooks.openPage(url) }
            }
        } catch {
            guard hasOpened else { return .notDone("Nothing was opened. \(Self.stoppedMessage)") }
            return stopped() ? .notDone("Opened \(host). \(Self.stoppedMessage)") : .cutShort("\(host) is slow to open and may still be on its way.")
        }
        guard let browser = answer else { return .notDone("The address could not be opened.") }
        if stopped() { return .notDone("Opened \(host). \(Self.stoppedMessage)") }
        if browser.processID == place.app.processID, let window = place.window, await place.ui.asking({ WindowInUse.now($0) }) == window.element { return .done("Opened \(host).", settle: .openedPage) }
        switch await enter(browser, titled: nil, justOpened: true, stopped: stopped) {
        case .failure(let message): return .cutShort("Opened \(host) in \(browser.name). \(message.text)")
        case .success(let notes): return .done("Opened \(host). " + notes.joined(separator: " "), settle: .openedPage)
        }
    }

    // MARK: Asking first

    /// What came of asking the user about actions.
    enum Asked {
        /// What to tell Claude, as it isn't to be done.
        case refused(MCPToolResult)
        /// Go ahead, with each of these controls, by the place of its action in the list, and with no other.
        case allowed([Int: AppElement])
    }

    /// With “Before every action” chosen, the user is asked about each action, or about a list of them at once. Nothing is
    /// circled, as the window may be covered: the question says which control is meant.
    func askInBackground(_ steps: [ActionBatch.Step], before what: String, useID: String?, stopped: @escaping () -> Bool) async throws -> Asked {
        var lines: [String] = []
        var meant: [Int: WindowControl] = [:]
        /// The control a step is about, or why there is none.
        func control(of step: ActionBatch.Step) async throws -> Result<WindowControl?, Problem> {
            guard let place = background.place, step.tool == .click || step.tool == .scroll else { return .success(nil) }
            switch try await aim(ToolArguments(step.arguments), in: place) {
            case .problem(let outcome): return .failure(Problem(outcome: outcome))
            case .at(let element, let window, _, _): return .success(await place.ui.asking { Self.controlAround(element, in: window, $0) })
            }
        }
        for (index, step) in steps.enumerated() {
            var target: String?
            switch try await control(of: step) {
            case .success(let control):
                meant[index] = control
                target = control.map(shownToUser)
            case .failure(let problem):
                // Nothing is asked about that would only fail. Later in a list, what comes before it may still change that.
                guard index == 0 else { break }
                switch problem.outcome {
                case .notDone(let message): return .refused(.failure(message))
                case .cutShort(let message), .done(let message, _):
                    noteEndedEarly(useID)
                    return .refused(await afterBackgroundAction(message, settle: .none, stopped: stopped))
                }
            }
            lines.append(BackgroundWording.question(step.tool, ToolArguments(step.arguments), target: target))
        }
        let question = steps.count == 1 && steps[0].tool == .useApp ? lines[0] : BackgroundWording.question(steps: lines, app: background.place?.app.name ?? "the app")
        if let refusal = await ask(question, circling: [], watchingKeys: false, before: what, useID: useID, stopped: stopped) { return .refused(refusal) }
        // Deciding takes a while. What the user allowed is only done if it is still the same that is meant.
        for (index, asked) in meant {
            guard case .success(let now?) = try await control(of: steps[index]), now.element == asked.element, now.kind == asked.kind, now.name == asked.name else {
                Log.write("Not done: a control changed while the user decided")
                noteEndedEarly(useID)
                return .refused(await afterBackgroundAction(BackgroundWording.changedWhileDeciding, settle: .none, stopped: stopped))
            }
        }
        return .allowed(meant.mapValues(\.element))
    }

    private struct Problem: Error { var outcome: ActOutcome }

    /// A control as the user knows it: one without a name by what is beside it.
    private func shownToUser(_ control: WindowControl) -> String {
        let beside = control.name.isEmpty ? background.place.flatMap { place in place.book.number(of: control.element).flatMap(place.book.control) }?.beside : nil
        return ControlHand.words(control.kind, control.name) + (beside.map { " beside “\($0)”" } ?? "")
    }

    // MARK: Lists

    /// do_actions in the background: the same rules as for a list on the screen, but the user's own clicks and keys
    /// meanwhile are their own business.
    func doActionsInBackground(_ input: JSONValue, coveredByApproval: Bool, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult {
        let steps: [ActionBatch.Step]
        do { steps = try ActionBatch.steps(from: input) } catch { return .failure("Nothing was done: \(Self.explanation(of: error))") }
        for (index, step) in steps.enumerated() {
            do { try checkInBackground(step) } catch {
                return .failure("Nothing was done. " + ActionBatch.problem(at: index, step, Self.explanation(of: error)))
            }
        }
        var done: [String] = []
        var failedAt: Int?
        defer { if let useID { listProgress[useID] = ActionBatch.Progress(done: done.count, failedAt: failedAt) } }
        Log.write("A list of \(steps.count) actions, in the background")
        let actions = steps.filter { $0.tool.operatesComputer }.count
        func mustAsk() -> Bool { askLevel == .everyAction && actions > 0 && !(coveredByApproval && actions == 1) }
        let asked = mustAsk()
        var allowed: [Int: AppElement] = [:]
        do {
            if asked {
                switch try await askInBackground(steps, before: "a list", useID: useID, stopped: stopped) {
                case .refused(let result): return result
                case .allowed(let controls): allowed = controls
                }
            }
        } catch { return .failure("Nothing was done: \(Self.explanation(of: error))") }

        /// Ends the list before its end: how far it got, then why it ends there, with the window as it is now.
        func stop(_ reason: String, partly: Bool = false) async -> MCPToolResult {
            let lead = Self.account(done, of: steps.count)
            if stopped() { return .failure("\(lead) Then: \(reason.contains(Self.stoppedMessage) ? reason : "\(reason) \(Self.stoppedMessage)")") }
            guard partly || !done.isEmpty else { return .failure("\(lead) Then: \(reason)") }
            noteEndedEarly(useID)
            return await afterBackgroundAction("\(lead) Then: \(reason)", settle: .none, stopped: stopped)
        }

        pictureBeforeList = lastPicture
        defer { (waitPlace, pictureBeforeList) = (.byItself, nil) }
        for (index, step) in steps.enumerated() {
            waitPlace = ActionBatch.waitPlace(at: index, in: steps)
            // The user is saying something: the list waits. Once there are words for Claude, it ends here.
            if index > 0, let place = background.place, case .cutShort(let said)? = await givingWayInBackground(place, stopped: stopped) { return await stop(said) }
            if step.tool.operatesComputer, let refusal = refusalToAct(step.tool, useID) ?? countAction() { return await stop(refusal.words) }
            if stopped() { return await stop(Self.stoppedMessage) }
            if step.tool.operatesComputer, !asked, mustAsk() {
                return await stop("The user has just chosen to be asked before every action, so the rest was not done. Do the rest again: Wingsuit asks the user first.")
            }
            let isLast = index == steps.count - 1
            do {
                switch try await actInBackground(step.tool, ToolArguments(step.arguments), allowed: allowed[index], isInList: !isLast, stopped: stopped) {
                case .notDone(let message):
                    return await stop(message)
                case .cutShort(let summary):
                    return await stop(summary, partly: true)
                case .done(let summary, let settle):
                    if !isLast, background.mayBeIgnored {
                        // Told all the same what the picture says of it.
                        return await stop("\(summary) \(BackgroundWording.mayBeIgnored)", partly: true)
                    }
                    done.append(summary)
                    if isLast {
                        Log.write("Did \(done.count) of \(steps.count) actions")
                        return await afterBackgroundAction(Self.account(done, of: steps.count), settle: settle, stopped: stopped)
                    }
                    // Whatever it brings up gets a moment. Text is there as soon as it is put in.
                    if step.tool != .typeText, step.tool != .wait { await snooze(0.12) }
                    // An app the user keeps to themselves has come up because of it, and was hidden again.
                    if background.front.broughtOffLimitsApp(for: background.worker) { return await stop("The rest was not done.", partly: true) }
                    // The rest was planned for the window that was there, with nothing over it.
                    if let followed = await followWindows(looksForDialog: true) {
                        return await stop("\(followed) The rest was not done: it was meant for the window before.", partly: true)
                    }
                }
            } catch {
                failedAt = index
                return await stop(Self.explanation(of: error))
            }
        }
        return .failure("Nothing was done: the list is empty.")
    }
}

private extension ToolRouter.ActOutcome {
    /// What Claude is told.
    var words: String {
        switch self {
        case .done(let words, _), .cutShort(let words), .notDone(let words): return words
        }
    }
}

private extension MCPToolResult {
    var words: String { content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ") }
}

// MARK: - Shortcuts in the menus

extension MenuChooser {
    /// What came of looking for the item a shortcut stands for.
    enum ShortcutSearch {
        /// The way to it, from the menu bar down. It may be dimmed.
        case found([Step])
        case notThere
        case stopped
    }

    /// The menu item that a shortcut stands for, wherever in the app's menus it is. The Apple menu, the first, is
    /// about the whole Mac and left out.
    static func find(_ combo: KeyCombo, in menus: MenuSource, stopped: @escaping () -> Bool) async -> ShortcutSearch {
        let end = ProcessInfo.processInfo.systemUptime + 1.5
        func steps(in level: MenuLevel) -> [Step] {
            zip(level.nodes, level.entries).enumerated().map { Step(node: $1.0, entry: $1.1, index: $0, count: level.count) }
        }
        var waiting: [[Step]] = []
        switch await look(under: nil, menus, until: end, stopped) {
        case .level(let bar): waiting = steps(in: bar).dropFirst().map { [$0] }
        case .stopped: return .stopped
        case .nothing, .tooSlow: return .notThere
        }
        while !waiting.isEmpty {
            let way = waiting.removeFirst()
            switch await look(under: way.last?.node, menus, until: end, stopped) {
            case .stopped: return .stopped
            case .tooSlow: return .notThere
            case .nothing: continue
            case .level(let level):
                for step in steps(in: level) where !step.entry.title.isEmpty {
                    if step.entry.hasSubmenu {
                        // Looked through once all the menus themselves have been.
                        if way.count < 3 { waiting.append(way + [step]) }
                    } else if MenuShortcut.isMeant(combo, by: step.entry) {
                        return .found(way + [step])
                    }
                }
            }
        }
        return .notThere
    }
}
