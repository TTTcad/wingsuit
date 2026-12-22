import AppKit

// Apps in full screen, and games: pictures of a screen that stands still, what Claude is told about an app
// that fills the screen, the edges where the menu bar and the Dock come out, and keys, buttons and movements
// of the mouse as games want them.

extension ToolRouter {
    // MARK: Between Spaces

    /// The longest a display is waited for while it slides to another Space, in seconds. It normally takes one at most.
    static let longestSlide = 2.5
    /// The new Space draws itself once more as it comes to rest.
    private static let restAfterSlide = 0.08
    /// For so long after macOS has told of another Space, in seconds, it may still be on its way, or an app still
    /// growing into full screen.
    static let settlesWithin = 1.2
    /// How long an app that has come to the front gets to begin sliding into view, when it has windows only in another Space.
    private static let longestWaitForSlide = 0.8

    /// Waits while Claude's display slides from one Space to another. Doesn't wait at all otherwise.
    func waitForSpace(on display: CGDirectDisplayID? = nil, stopped: () -> Bool) async {
        let display = display ?? displayID
        guard spaces.isSliding(display) else { return }
        let deadline = Date().addingTimeInterval(Self.longestSlide)
        while spaces.isSliding(display), Date() < deadline, !stopped(), !Task.isCancelled { await snooze(0.03) }
        if !stopped() { await snooze(Self.restAfterSlide) }
    }

    /// A picture of a display that isn't on its way from one Space to another: taken again if that began meanwhile,
    /// and shortly after another Space has come, until two in a row are the same. Only the first must succeed:
    /// should a later one fail, the one before it is still good.
    func standingStill(_ display: CGDirectDisplayID, stopped: () -> Bool, _ take: () async throws -> Screenshot) async throws -> Screenshot {
        await waitForSpace(on: display, stopped: stopped)
        var shot = try await take()
        if spaces.isSliding(display), !stopped() {
            await waitForSpace(on: display, stopped: stopped)
            if let next = try? await take() { shot = next }
        }
        while spaces.sinceChange() < Self.settlesWithin, !stopped(), !Task.isCancelled {
            await snooze(0.1)
            guard let next = try? await take() else { break }
            let isStill = SettleRule.isStill(ScreenSignature(shot.image), ScreenSignature(next.image))
            shot = next
            if isStill { break }
        }
        return shot
    }

    /// Whether another Space is about to slide into view, for which one more picture is needed: the action brought
    /// an app to the front that has windows, but none here. Waits until it does, a moment at most.
    func anotherSpaceIsComing(stopped: () -> Bool) async -> Bool {
        guard let front = frontAppProcessID(), let before = frontBeforeAction, front != before, spaces.isOnlyElsewhere(front) else { return false }
        frontBeforeAction = front    // waited for once
        let deadline = Date().addingTimeInterval(Self.longestWaitForSlide)
        while Date() < deadline, !stopped(), !Task.isCancelled {
            if spaces.isSliding(displayID) || !spaces.isOnlyElsewhere(front) { return true }
            await snooze(0.04)
        }
        return false
    }

    // MARK: What Claude is told

    /// Whether the app in front fills a display.
    func fullScreen(on display: CGDirectDisplayID) -> (look: FullScreen, app: MenuApp)? {
        guard let app = menuHooks.appInFront() else { return nil }
        let look = FullScreen.look(AppLookup.current.windowsInFront(), front: app.processID, display: Displays.bounds(display),
                                   hasMenuBar: Displays.hasMenuBar(display))
        return look == .no ? nil : (look, app)
    }

    /// With the first picture of a request that shows an app in full screen: how to get at its menus. Nothing about an
    /// off-limits app, whose menus Claude can't use: the picture's caption already says that it is left out.
    func fullScreenNote(on display: CGDirectDisplayID) -> String? {
        guard let (look, app) = fullScreen(on: display), app.processID != toldOfFullScreen,
              !OffLimits.contains(offLimitsApps(), app.bundleID) else { return nil }
        toldOfFullScreen = app.processID
        // Which app it is stays out of the log.
        Log.write("The app in front is in full screen")
        return look.note(app: app.name, mayOperate: mode.mayOperate)
    }

    /// Whether there is nothing on a picture. `bytes`: its size as a JPEG: one with something on it is larger
    /// than this, and needs no closer look.
    static func emptiness(of shot: Screenshot, bytes: Int) -> EmptyPicture? {
        guard bytes < 60_000, let empty = EmptyPicture.look(ScreenSignature(shot.image).pixels) else { return nil }
        Log.write("The picture of the screen came back empty")
        return empty
    }

    // MARK: The edges

    /// The edge of Claude's display a spot is at, if a hidden menu bar or Dock may come out there.
    func edgeToPushAgainst(at point: CGPoint) -> ScreenEdge? {
        let bounds = Displays.bounds(displayID)
        guard let edge = ScreenEdge.at(point, of: bounds), edge == .top || edge == spaces.dockEdge() else { return nil }
        // Hidden in full screen. On a desktop, both can be set to hide themselves.
        if let look = fullScreen(on: displayID)?.look { return look == .barsHidden ? edge : nil }
        guard edge == .top else { return spaces.dockIsHidden(displayID) ? edge : nil }
        let windows = AppLookup.current.windowsInFront()
        return !windows.isEmpty && Displays.hasMenuBar(displayID) && !FullScreen.menuBarIsOut(windows, display: bounds) ? edge : nil
    }

    /// Waits for what comes out at an edge, and says how the screen settles after that. The menu bar's window
    /// tells when it has slid out all the way; the Dock gets as long as it usually takes.
    func waitForBar(at edge: ScreenEdge?, stopped: () -> Bool) async -> SettleRule {
        guard edge == .top else { return .edge }
        let bounds = Displays.bounds(displayID)
        let deadline = Date().addingTimeInterval(ScreenEdge.longestSlide)
        while Date() < deadline, !stopped(), !Task.isCancelled {
            if FullScreen.menuBarIsOut(AppLookup.current.windowsInFront(), display: bounds) { return .light }
            await snooze(0.05)
        }
        return .light
    }

    // MARK: Games

    static let userTookMouse = "The user took the mouse, so it was left to them. See where things stand before you go on."

    /// Whether a game seems to be in front: it has taken over the mouse, or lies on top of the menu bar. A few keys in
    /// a row are then pressed as slowly as a game may need, and otherwise as quickly as ever.
    var aGameSeemsToBeInFront: Bool { input.aGameHasMouse || fullScreen(on: displayID)?.look == .barsCovered }

    /// Where something is done that has no place of its own, such as a click that leaves the mouse alone, and the part
    /// of the app's window around it, as far as that is on the display Claude sees.
    ///
    /// That is where the pointer is, if a click there reaches the app in front. It often doesn't: the user has moved the
    /// pointer to the chat to allow this very action, or Wingsuit has put it back where they had it, over another app.
    /// The game that has taken over the mouse shows no pointer, so nobody would notice. Then it is a place in the app's
    /// own window: such a game doesn't look at where the pointer is.
    func placeInApp(stopped: @escaping () -> Bool) async throws -> (point: CGPoint, area: CGRect) {
        guard lastMapping != nil else { throw ToolFailure("Take a screenshot first, so you know what is in front.") }
        // Not from somewhere on its way back from the action before.
        let deadline = Date().addingTimeInterval(input.lending.longestWait)
        while input.lending.isOut, !input.lending.isHeld, Date() < deadline, !stopped(), !Task.isCancelled { await snooze(0.005) }
        guard let front = menuHooks.appInFront() else { throw ToolFailure("Nothing was done: no app is in front. Open the app first, for example with open_app.") }

        let display = Displays.bounds(displayID), pointer = input.pointerLocation()
        let own = AppLookup.current.windowsInFront().filter { $0.processID == front.processID && $0.layer >= 0 }
        /// The app's window that a click at a spot would reach.
        func window(at spot: CGPoint) -> CGRect? {
            guard display.contains(spot), !ownWindowCovers(spot), let inFront = windowsInFront(at: [spot]).first ?? nil,
                  own.contains(where: { $0.windowID == inFront.number }) else { return nil }
            return inFront.frame.intersection(display)
        }
        // Claude has just put it there itself, in the same list: that is the place it means, whatever is there.
        if input.lending.isHeld { return (pointer, window(at: pointer) ?? display) }
        if !isUnderBar(pointer), let area = window(at: pointer) { return (pointer, area) }
        let spots = PlacesInApp.spots(in: own.map { $0.frame.intersection(display) })
        // Under the chat only if there is nothing else: a click there has to pass through it.
        for spot in spots.filter({ !isUnderBar($0) }) + spots.filter(isUnderBar) {
            if let area = window(at: spot) { return (spot, area) }
        }
        throw ToolFailure("Nothing was done: the app in front has no window in reach on the display in your screenshot. Take a new screenshot to see where things stand, of another display if the app is there.")
    }

    /// What came of a click, held down or not.
    static func clickOutcome(_ held: InputController.Held, of seconds: Double?) -> ActOutcome {
        guard let seconds else { return .done("Clicked.", settle: .pointer) }
        switch held.ending {
        case .whole:
            return .done("Clicked and held for \(HandTiming.words(seconds)).", settle: .pointer)
        case .stopped:
            return .notDone("The button was let go after \(HandTiming.words(held.seconds)) of \(HandTiming.words(seconds)). \(stoppedMessage)")
        case .usersHand:
            Log.write("A held click ended early: the user took the mouse")
            return .cutShort("The button was let go after \(HandTiming.words(held.seconds)) of \(HandTiming.words(seconds)). \(userTookMouse)")
        }
    }

    /// Holds keys down, or presses one while others are held. `interrupted`: true once the keys would go elsewhere.
    func holdKeys(_ keys: KeyPresses, _ arguments: ToolArguments, _ offLimitsWatch: OffLimitsWatch,
                  or interrupted: @escaping () -> Bool) async throws -> ActOutcome {
        let seconds = keys.seconds ?? 0
        saysWhatItDoes(.pressKey, arguments, lasting: seconds * Double(keys.times))
        let (presses, held) = try await input.hold(keys, shouldAbort: watchingOffLimitsForKeys(offLimitsWatch, or: interrupted))
        talk.keysEnded()
        if held.ending == .whole { return .done(keys.done + ".", settle: .light) }
        // Every key has been let go by now.
        let sofar = keys.times > 1 ? "The keys were let go after \(presses) of \(keys.times) presses"
            : keys.seconds.map { "The keys were let go after \(HandTiming.words(held.seconds)) of \(HandTiming.words($0))" } ?? "The keys were not pressed"
        if let app = offLimitsWatch.app { return .notDone(sofar + ". " + OffLimits.keysRefusal(app.name)) }
        return .cutShort(sofar + ": " + (whyKeysGiveWay ?? (talk.isQuiet ? Self.focusMoved : Self.userStillTalks)))
    }

    /// Moves the mouse by an amount, for games that have taken it over.
    func moveMouse<Result>(by amount: MouseMove, _ arguments: ToolArguments, stopped: @escaping () -> Bool,
                           then: (ActOutcome, _ stopped: @escaping () -> Bool) async -> Result) async throws -> Result {
        let place = try await placeInApp(stopped: stopped)
        let bounds = Displays.bounds(displayID)
        guard let mapping = lastMapping, mapping.covers(bounds) else {
            throw ToolFailure("The display has changed since the last screenshot. Take a new screenshot first.")
        }
        let dx = amount.right * bounds.width / Double(max(mapping.imageWidth, 1))
        let dy = amount.down * bounds.height / Double(max(mapping.imageHeight, 1))
        let offLimitsWatch = OffLimitsWatch(points: [place.point])
        // Like a pointer put somewhere, it stays there for the picture, and in a list for what comes next: also
        // after this action is over, so that goes by the request's own `stopped`, not the action's.
        let requestStopped = stopped
        let use = try await usingPointer(for: .moveMouse, arguments, at: [place.point], inPlace: true, resting: true, stopped: stopped) { stopped in
            let moved = await input.moveBy(dx: dx, dy: dy, from: place.point, within: place.area, shouldAbort: watchingOffLimits(offLimitsWatch, or: stopped))
            guard moved else {
                input.lending.giveBack()
                return await then(.notDone(offLimitsWatch.app.map { OffLimits.refusal($0.name) } ?? "The mouse was stopped on its way. \(Self.stoppedMessage)"), stopped)
            }
            await snooze(InputController.restBeforePress)
            input.lending.hold(at: input.pointerLocation(), stopped: requestStopped)
            return await then(.done("Moved the mouse \(amount.words).", settle: .light), stopped)
        }
        switch use {
        case .used(let result): return result
        case .notUsed(let outcome): return await then(outcome, stopped)
        }
    }
}
