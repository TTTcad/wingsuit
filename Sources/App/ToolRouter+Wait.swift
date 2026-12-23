import AppKit

// Waiting, for as long as it takes: the wait tool, on the screen and in the background, and an app that comes to the
// front. When a wait is over is decided in Settling.swift (`WaitWatch`).

extension ToolRouter {
    /// Waits until what Claude waits for seems to be there, or for the whole time, where Claude wants that or more of a list
    /// follows. Ends early as well on Stop, and once the user has said something, which Claude is to hear.
    /// Returns what to tell Claude.
    /// - Parameters:
    ///   - inWindow: it is about the window Claude works in in the background, and not about the screen.
    ///   - mayEnd: false while something other than what the picture shows is waited for.
    ///   - look: takes a picture to compare with the others. It gives up once `over` is true.
    func carryOutWait(_ call: WaitCall, inWindow: Bool = false, mayEnd: () -> Bool = { true }, stopped: @escaping () -> Bool,
                      look: (_ over: @escaping () -> Bool) async throws -> CGImage) async -> String {
        let began = Date(), deadline = began.addingTimeInterval(call.seconds)
        let isCutShort = { [talk] in stopped() || talk.hasWordsForClaude }
        // Stays true once this has ended: a look that is still under way then has nothing more to say.
        var hasEnded = false
        defer { hasEnded = true }
        let over = { hasEnded || isCutShort() || Date() >= deadline }
        func idle(_ seconds: Double) async {
            let end = min(Date().addingTimeInterval(seconds), deadline)
            while !over(), Date() < end { await snooze(min(0.1, max(end.timeIntervalSinceNow, 0.01))) }
        }
        // Too short to end before its time, or not to: nothing to look at.
        guard !call.isWhole, waitPlace != .inList, call.seconds > WaitWatch.stillFor else {
            await idle(call.seconds)
            return Self.waited
        }

        let seen = waitPlace == .byItself ? lastPicture : pictureBeforeList
        var watch = WaitWatch(before: seen.map { ScreenSignature($0) }, followsAction: waitPlace == .afterAction)
        while !over() {
            let lookBegan = Date()
            guard let picture = try? await look(over) else {
                if over() { break }
                // Without pictures to go by, the whole time.
                await idle(call.seconds)
                return Self.waited
            }
            let elapsed = Date().timeIntervalSince(began)
            // While the user is saying something, Claude waits for that, whatever the screen does.
            if watch.isOver(afterSeeing: ScreenSignature(picture), at: elapsed), !over(), mayEnd(), talk.isQuiet(sharingKeyboard: !leavesUserAlone(.wait)) {
                Log.write(String(format: "Waited %.1f of %.0f s", elapsed, call.seconds))
                return watch.words(after: elapsed, isOver: true, inWindow: inWindow)
            }
            await idle(WaitWatch.pause(lookTook: Date().timeIntervalSince(lookBegan)))
        }
        return isCutShort() || !watch.hasLooked ? Self.waited : watch.words(after: call.seconds, isOver: false, inWindow: inWindow)
    }

    /// What Claude hears of a wait nothing was looked at in, or that was cut short, which it is told apart from this.
    static let waited = "Waited."

    /// The same for the window Claude works in in the background.
    func waitInBackground(_ call: WaitCall, stopped: @escaping () -> Bool) async -> String {
        // While the user is in that app themselves, Claude may be waiting for them to leave it.
        let isFree = { [weak self] in
            guard let self, let place = self.background.place else { return false }
            return !self.background.front.userIsIn(place.app.processID, self.backgroundHooks)
        }
        return await carryOutWait(call, inWindow: true, mayEnd: isFree, stopped: stopped) { over in
            // These pictures aren't Claude's: its places are still those of the one it has.
            let place = self.background.place
            defer {
                if let place, self.background.place?.app == place.app {
                    self.background.place?.mapping = place.mapping
                    self.background.place?.pictured = place.pictured
                }
            }
            // An app that doesn't answer mustn't make it any longer.
            return try await self.inTime(WaitCall.longest, over) { try await self.captureWindow(stopped: over).image }
        }
    }

    /// Reports an app that has come to the front, with a picture as soon as its window is there and drawn: at once if it was on
    /// the screen all along, and not before it has one, within reason, if it is just starting.
    /// `windowsBefore`: the windows on the screen as it was told to come, front to back.
    func afterBringingForward(_ summary: String, windowsBefore: [WindowFacts], stopped: @escaping () -> Bool) async -> MCPToolResult {
        let windows = { AppLookup.current.windowsInFront() }
        guard !windowsBefore.isEmpty, let app = frontAppProcessID() else { return await afterAction(summary, settle: .openedApp, stopped: stopped) }
        // The app is in front a moment before its windows are.
        let deadline = Date().addingTimeInterval(OpenedWindow.wasBehind(app, before: windowsBefore) ? 0.2 : 0)
        var wasThere = OpenedWindow.wasThere(of: app, before: windowsBefore, now: windows())
        while !wasThere, Date() < deadline, !stopped() {
            await snooze(0.04)
            wasThere = OpenedWindow.wasThere(of: app, before: windowsBefore, now: windows())
        }
        return await afterAction(summary, settle: wasThere ? .broughtForward : .startedApp, stopped: stopped) {
            OpenedWindow.isThere(of: app, before: windowsBefore, now: windows())
        }
    }
}
