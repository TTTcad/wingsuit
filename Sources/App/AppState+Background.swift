import AppKit

// What the user sees and hears of Claude at work in the background: the chat, the menu bar and the pill at the top of the
// screen all say it with the same words.

extension AppState {
    /// Where Claude works in the background right now. Nil unless it does.
    var backgroundPlace: String? { leavesScreenToUser ? BackgroundWording.place(backgroundApp) : nil }

    /// Whether Esc stops Claude where the user is. While they go on in another app, it is meant for that app, unless the
    /// chat has the keyboard.
    var escapeStopsClaude: Bool { !leavesScreenToUser || chatHasKeyboard }

    /// Whether Claude is told to work in the background whenever it can. Not for a Rewrite (`typesOver`): what goes over a
    /// selection is typed where that is, in front. Nor once the user has said that they want this on the screen.
    func alwaysInBackground(typesOver: Bool) -> Bool { worksInBackground && !typesOver && placeSaid != .screen }

    /// Where the user wants a request done, by what they have said (`placeSaid`), and by the switch in Settings.
    func backgroundWish(mode: AssistMode, typesOver: Bool) -> BackgroundWish {
        guard mode.mayOperate, !typesOver else { return .none }
        switch placeSaid {
        case .background?: return .asked
        case .screen?: return .none
        case nil: return worksInBackground ? .always : .none
        }
    }

    /// The app the user is in, if that is most likely what a request is about with “Work in the background when possible” on, as they name no other. Told so,
    /// and with a picture of it, Claude begins right there, rather than try the background first, where their own window can't be used.
    func appMeantInFront(_ words: RequestWords, mode: AssistMode, wish: BackgroundWish, attachments: Int) -> MenuApp? {
        // What comes by itself, as after a timer, has nothing to do with what is there by now.
        guard sendsFirstLook, mode.mayOperate, wish == .always, words.areTheUsers, words.context == nil, attachments == 0,
              // Claude may go on in the window it worked in last, unless the words plainly point at the screen.
              !router.background.windowWasLeft || MeantInFront.isPlain(words.text),
              let app = router.usersOwnApp(), !AppsNamed(in: words.text, among: instant.catalog.apps).hasOther(than: app.name, app.bundleID),
              FirstLook.isWorthIt(words.text, mode: mode, folders: files.folders.folders.map(\.label)) else { return nil }
        return app
    }

    /// Whether the request in progress names an app, in words of the user's own.
    private func requestNames(_ app: MenuApp) -> Bool {
        lastWords.areTheUsers && AppsNamed(in: lastWords.text, among: instant.catalog.apps).has(app.name, app.bundleID)
    }

    /// Keeps `chatHasKeyboard` up to date, and gives the chat its keyboard back when an app of Claude's has taken it while the user was
    /// writing there. Called once, with the chat's window: working in the background also learns here what it asks the app for.
    func followChatKeyboard() {
        router.background.isNamed = { [weak self] in self?.requestNames($0) ?? false }
        chatKeyboardWatch = panel.map { ChatKeyboardWatch($0.window) { [weak self] has in
            if self?.chatHasKeyboard != has { self?.chatHasKeyboard = has }
        } }
        router.background.front.chat = .init(
            hasKeyboard: { [weak self] in self?.panel?.isKey == true },
            lostKeyboardAt: { [weak self] in self?.panel?.isVisible == true && self?.panel?.isKey != true ? self?.chatKeyboardWatch?.lostAt : nil },
            giveKeyboardBack: { [weak self] in
                Log.write("The chat gets the keyboard back, which another app had taken")
                if self?.phase == .working { self?.typeWhileWorking() } else { self?.giveChatTheKeyboard() }
            })
    }
}

/// Tells when a window gets the keyboard, and when it loses it, for as long as it is kept.
@MainActor
final class ChatKeyboardWatch {
    private var observers: [NSObjectProtocol] = []
    /// When it last lost it, by the time since the Mac was started.
    private(set) var lostAt: Double?

    init(_ window: NSWindow, _ changed: @escaping @MainActor (Bool) -> Void) {
        for (name, has) in [(NSWindow.didBecomeKeyNotification, true), (NSWindow.didResignKeyNotification, false)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if !has { self?.lostAt = UsersMoves.now }
                    changed(has)
                }
            })
        }
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
}
