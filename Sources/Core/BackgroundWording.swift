import Foundation

/// What Claude hears while it works in the background, and what the user is asked.
enum BackgroundWording {
    // MARK: For Claude

    /// Added when something can't be done this way.
    static let otherWays = "Try it another way, such as with another control, its number, by x and y, or with choose_menu. If nothing works in the background, call bring_to_front: it asks the user, then you go on with the whole screen."

    static func cannot(_ why: String) -> String { "Not done: \(why) \(otherWays)" }

    static func caption(width: Int, height: Int) -> String {
        "The picture shows only that window, \(width)×\(height) pixels. Coordinates are pixels in it, from its top-left corner."
    }

    static func began(window: String, app: String) -> String {
        "You now work in " + (window.isEmpty ? "a window of \(app)" : "“\(shown(window))”, a window of \(app)") + ", in the background, until your turn ends: the user keeps the screen, the pointer and the keyboard."
    }

    static func otherWindows(_ titles: [String]) -> String? {
        let titles = titles.map(shown).filter { !$0.isEmpty }
        guard !titles.isEmpty else { return nil }
        let listed = titles.prefix(12).map { "“\($0)”" }.joined(separator: ", ")
        return "Its other windows: \(listed)\(titles.count > 12 ? " and \(titles.count - 12) more" : ""). To work in one of them, call use_app with window as well."
    }

    // MARK: The user in the same app

    /// Claude has begun in one window of an app while the user is in another of its windows. What that one is called is their business.
    static func userIsBeside(_ app: String) -> String {
        "The user is in \(app) themselves right now, in another of its windows. While they are, keys, shortcuts and the menus would go there, so use only the controls here, by number or by x and y."
    }

    private static let leaveItToThem = "If it can wait, wait a few seconds until they are in another app, then try again. If it can't, call bring_to_front, which asks them, or leave that part to them."

    /// There is nowhere in the app but where the user is.
    static func userIsInOnly(_ app: String) -> String {
        "Not done: the user is in \(app) themselves right now, and it has no other window to work in. What you do there would change what they are doing. \(leaveItToThem)"
    }
    static func userIsIn(_ app: String) -> String {
        "Not done: the user is in that very window of \(app) right now. What you do there would change what they are doing. \(leaveItToThem)"
    }
    /// The same where that is no reason to stop: they asked for it from there, and it is Claude's to do in front of them.
    static func isHereWithThem(_ app: String) -> String {
        "The user is in \(app) themselves, where they asked for this, so there is nothing to take from them: do it right here, on the whole screen, the ordinary way. No bring_to_front is needed. use_app still takes you to another app in the background."
    }
    /// They have asked from this app, and are somewhere else by now: before Claude has begun, or while it waited for a pause in their typing.
    static func wentElsewhere(_ app: String) -> String {
        "Not done yet: the user was in \(app) and has just gone to another app. Call use_app for \(app) to work there in the background now. If that can't be done, call bring_to_front with its name, which asks them."
    }
    /// Goes after that, if they have added something since, in the app they are in now.
    static func saidMoreIn(_ app: String) -> String {
        " But if what they have said since is about \(app), where they are now, call bring_to_front for \(app) with user_agreed."
    }
    /// An app that Wingsuit was still opening for them as they asked is in front by now, and Claude has only seen what was there before.
    static func hasComeUp(_ app: String) -> String {
        "Not done yet: \(app) has just come to the front, which the user had opened right before they asked for this. Take a screenshot first, then do it there if that is what they mean."
    }
    /// bring_to_front without an app, where what is in front isn't sure to be the one that is meant. `left`: the one they asked from, if they are in another now.
    static func whichApp(left: String?) -> String {
        "Not done: say which app, by its name." + (left.map { " The user was in \($0) as they asked, and has gone to another app since." } ?? "")
    }
    /// They have come to the window Claude works in, and are typing or clicking there.
    static let userIsHere = "Not done yet: the user has come to the window you work in, and is using it right now. \(leaveItToThem)"
    /// Why keys that were going to the window ended part-way.
    static let userCameMidway = "the user is using that app now. See where things stand before you go on."
    static let userCame = "The user has come to this window, and sees what you do in it."

    /// What is sent to the app would end up in another of its windows. `title`: what that is called, unless it is the user's.
    static func goesElsewhere(_ title: String, _ app: String, isUsers: Bool) -> String {
        "Not done: that would go to " + (title.isEmpty ? "another window of \(app)" : "“\(shown(title))”, another window of \(app)") + (isUsers
            ? ", as the user is in it right now. Until they are in another app, only the controls of your window can be used, by number or by x and y. If that isn't enough, wait a moment, or call bring_to_front, which asks them."
            : ", which is the one in use there and stays that. The controls of your window can still be used, by number or by x and y. \(otherWays)")
    }

    static let drawsOnlyWhatIsSeen = "This app stops drawing a window that is completely covered, so the picture can be an old one: go by the list of controls when the two disagree."

    /// Nothing of a window that Chrome's engine draws can be seen, and it hasn't said what is on its page.
    static func pageIsDark(_ app: String) -> String {
        "What is on this page is missing: \(app) only tells once some of its window is in sight, and nothing of it is right now. Tell the user so in plain words and end your turn, "
            + "or call bring_to_front, which asks them, and go on with use_app afterwards. Each new page needs that again, unless a strip of the window stays in sight."
    }

    static func noWindow(_ app: String) -> String {
        "\(app) is open, but has no window. choose_menu works all the same, and often makes one, such as with File › New. You are in the background there now."
    }

    static func onlyElsewhere(_ app: String) -> String {
        "Not done: \(app) only has windows in another Space, or in full screen, where they can't be used in the background. To use them there, call bring_to_front, which asks the user."
    }

    static func minimized(_ app: String) -> String {
        "The window is minimized in the Dock, so there is no picture of it. Its controls can be used all the same."
    }

    static func hidden(_ app: String) -> String { "\(app) is hidden right now, so its picture may be missing or an old one." }

    static func slowToOpen(_ app: String) -> String {
        "\(app) is slow to open and may still be starting. Wait a few seconds, then call use_app once more."
    }

    /// - Parameter opened: the apps that have come along since it was opened, none of them by that name.
    static func unknownName(_ name: String, opened: [String]) -> String {
        "“\(shown(name))” was opened, but no app goes by that name. These have opened since: \(opened.map { "“\(shown($0))”" }.joined(separator: ", ")). Call use_app with the right one."
    }

    static func notAnswering(_ app: String) -> String { "Not done: \(app) isn't answering right now. Wait a moment, then try once more." }

    static func silentField(_ app: String) -> String { "Nothing was typed: \(app) didn't answer in time. Wait a moment, then try once more." }

    /// After something Claude did there, which may have been to quit it.
    static func quitNow(_ app: String) -> String { "\(app) has quit, so you no longer work there." }
    static func hasQuit(_ app: String) -> String { "Not done: \(app) isn't running any more. Call use_app to open it again, if that is still right." }

    static func noSuchWindow(_ title: String, _ app: String, _ titles: [String]) -> String {
        let titles = titles.map(shown).filter { !$0.isEmpty }
        return "Not done: \(app) has no window called “\(shown(title))”. " + (titles.isEmpty ? "None of its windows has a title: leave window out."
            : "Its windows: \(titles.prefix(20).map { "“\($0)”" }.joined(separator: ", ")).")
    }

    static let itself = "Not done: Wingsuit can't work in its own windows. The user has to do that part themselves."
    /// A terminal, or another app made for running commands.
    static func runsCommands(_ app: String) -> String {
        "Not done: \(shown(app)) is made for running commands, and in the background the user couldn't see what is run. If it has to be done there, call bring_to_front."
    }
    static let rewriting = "Not done: this request is about the text the user selected, which is typed over where it is, in front."
    static let blank = "The picture came back empty: some apps don't draw a window that can't be seen. Go by the list of controls."
    static let unchanged = "The window looks the same as before, so it may not have worked: some apps ignore this while they aren't in front."
    /// The same in an app whose picture says nothing about that.
    static let unchangedOrOld = "Nothing shows of that so far. The picture can be an old one, as this app stops drawing a window that is covered, so it doesn't tell whether that worked. Don't do it again without another sign that it didn't."

    static func newWindow(_ title: String, before: String) -> String {
        let name = shown(title), old = shown(before)
        return (name.isEmpty ? "A new window came up" : "A new window came up, “\(name)”") + ", and you now work in that one."
            + (old.isEmpty ? "" : " To go back to the other, call use_app with window “\(old)”.")
    }

    static let newDialog = "A dialog came up over the window."

    static func windowClosed(now title: String?) -> String {
        guard let title else { return "That window has closed, and the app has no other one. choose_menu still works there." }
        return "That window has closed. You now work in " + (title.isEmpty ? "another window of the app." : "“\(shown(title))”, another window of the app.")
    }
    /// The same with the user in what is left of the app.
    static func onlyTheirsLeft(_ app: String) -> String {
        "That window has closed, and the user is in the only other one of \(app) right now, so there is none for you. \(leaveItToThem)"
    }
    /// Claude is in no window of the app, although it has some.
    static func inNoWindow(_ app: String, _ titles: [String]) -> String {
        let titles = titles.map(shown).filter { !$0.isEmpty }
        return "You aren't in a window of \(app) right now. To go on in one, call use_app"
            + (titles.isEmpty ? " again." : " with window: \(titles.prefix(12).map { "“\($0)”" }.joined(separator: ", ")).")
    }

    static let backToScreen = "You are back at the whole screen, and can look at it. Before you do anything there, call bring_to_front: the user is working, and is asked first."
    static let backToScreenFreely = "You are back at the whole screen."
    /// Something that would take the pointer or the keyboard from a user who was promised to keep them.
    static let takesScreen = "Not done: you have been working in the background during this request, and this would take over the user's screen. Work in a window with use_app, or call bring_to_front first, which asks the user."
    /// The same before Claude has begun anywhere, when the user wants the background.
    static let wantsBackground = "Not done: the user wants this done in the background, and that would take over their screen. Begin with use_app. If it can't be done that way, call bring_to_front, which asks them."
    /// The same when only the switch in Settings says so.
    static let prefersBackground = "\(prefers) If they mean what is in front of them, call bring_to_front with user_agreed and no app; if they want to see it on their screen right away, with user_wants_to_see. If it can't be done in the background otherwise, call it without, and it asks them."
    /// The same where they can't mean what is in front of them: they didn't ask from there.
    static let prefersBackgroundElsewhere = "\(prefers) If they want to see it on their screen right away, call bring_to_front with the app's name and user_wants_to_see. If it can't be done in the background otherwise, call it with the name alone, and it asks them."
    private static let prefers = "Not done: the user wants things done in the background when possible, and that would take over their screen. Begin with use_app."
    /// Told what is in front of the user, but the picture that was to come with that didn't.
    static let looksFirst = "Not done: no picture of the screen came with this request. Take a screenshot first, then do it there."
    /// The window was only Claude's until its last turn ended, and it goes on as if it still were.
    static let windowWasLeft = "Not done: you left the window you worked in when your last turn ended, and this would now go to whatever the user is doing. Call use_app to go on there. If you mean the whole screen, take a screenshot first."
    static let opensInFront = "Not done: that would bring the app to the front. use_app opens it in the background instead."
    static let noCircles = "Not done: a circle would lie over what the user is doing. Go back to the whole screen first, with use_app without an app."
    static let noPointer = "Not done: this needs the pointer, which is the user's while you work in the background. \(otherWays)"
    static let noHolding = "Not done: keys and buttons can't be held down in the background. \(otherWays)"
    static let noOtherDisplay = "Not done: you are working in one window. To look at a whole display, go back to the screen first, with use_app without an app."
    static let noControls = "Not done: control is only for a window you work in, and you aren't in one now: each is left when your turn ends. Call use_app first. On the whole screen, give x and y."
    static let needsPlace = "Not done: give control, a number from the list, or x and y."
    static let noFocus = "Not done: no text field in that window has the keyboard, as far as Wingsuit can tell. Click one first, by its number or by x and y, then type."

    /// - Parameters:
    ///   - field: “the text field “Title””, where Claude's text went before.
    ///   - now: what has the keyboard now.
    static func keyboardMoved(from field: String, to now: String) -> String {
        "Not done: the keyboard is no longer in \(field), but in \(now). Click the field you mean, by its number or by x and y, then go on."
    }
    /// The app doesn't say that its keyboard is in the field that keys are meant for.
    static func notInField(_ field: String, _ app: String) -> String {
        "Nothing was sent: \(app) doesn't say that its keyboard is in \(field), so the keys could have gone somewhere else. \(otherWays)"
    }
    /// It was put in, and nothing shows of it: once more could make it two.
    static func mayBeThere(_ field: String) -> String {
        "The text was put into \(field), which doesn't show it so far: it may be there or not. Look before you type it again. If it isn't there, another way is tried next time."
    }
    static func mayBeTyped(_ field: String, _ app: String) -> String {
        "The text was sent to \(app) as keys, but \(field) doesn't show it: it may be there or not, as some editors keep their text somewhere else. Look before you type it again."
    }
    /// It was typed before, didn't show then, and is to be typed once more.
    static func hasArrived(_ field: String) -> String { "The text you typed before is in \(field) after all, so it wasn't typed a second time" }
    static func takesNoText(_ field: String) -> String {
        "Nothing was typed: \(field) doesn't take text while the app isn't in front. \(otherWays)"
    }
    /// Tab went out, and the caret is where it was.
    static func ignoredTab(_ keys: String, _ field: String) -> String {
        "Sent \(keys) to the app, but the keyboard is still in \(field): the app ignores it while it isn't in front. Click the next field by its number."
    }
    /// In the middle of a list.
    static let mayBeIgnored = "Nothing shows of that so far, so the app may have ignored it, and the rest was not done. See where things stand."
    static let userTypes = "Not done yet: the user is typing in that very app right now, and the keys would mix. Wait a moment, then try once more."
    static let userTypesElsewhere = "Not done yet: the user is typing right now, and the menu that opens would take their keys. Wait a moment, then try once more."
    static let changedSize = "Not done: the window has changed its size since the last picture, so the place would be wrong. Go by this one."
    static let changedWhileDeciding = "Not done: what you meant to use changed while the user was deciding, so it may no longer be what they allowed. If it is still right, do it again; the user will be asked again."

    static func unknownControl(_ number: Int) -> String {
        "Not done: there is no control \(number) in the window right now. Use a number from the newest list."
    }

    static func otherControl(_ number: Int, now: String) -> String {
        "Not done: \(number) stands for something else by now, \(now). Go by the new list."
    }

    /// One had opened already by the time that was known.
    static func openedMenu(_ words: String, number: Int?) -> String {
        "Pressed \(words), which opened a menu. That lay over what the user is doing, so Wingsuit closed it again, with nothing chosen. Choose from it with choose_menu instead: control \(number.map(String.init) ?? "with its number") and path with the title of the item."
    }
    static let closedMenu = "A menu had opened over what the user is doing, so Wingsuit closed it again. Choose from a menu with choose_menu."
    /// choose_menu with something that opens no menu of the Mac's.
    static func opensNoMenu(_ words: String) -> String {
        "Nothing was chosen: \(words) was pressed, but no menu of its own came up. It may have opened something in the window itself: then go by the new list, and click what you want there."
    }

    /// The page would open where the user is.
    static func browserIsUsers(_ app: String) -> String {
        "Not done: the user is in \(app) themselves right now, and the page would open there, over what they have in front of them. \(leaveItToThem)"
    }

    static func opensMenu(_ words: String, number: Int?) -> String {
        "Not done: \(words) opens a menu, which would lie over what the user is doing. Choose from it with choose_menu instead: control \(number.map(String.init) ?? "with its number") and path with the title of the item."
    }

    static let rightClick = "Not done: a right-click opens a menu, which would lie over what the user is doing. The same things are often in the app's own menus: use choose_menu. \(otherWays)"

    // MARK: Taking over the screen

    static func hasScreen(_ app: String) -> String {
        "\(app) is in front now, and you have the whole screen: work the ordinary way from here on. use_app takes you back to the background."
    }
    static let screenRefused = "DENIED. The user doesn't want you to take over the screen. Don't ask again during this request. Do what can be done in the background, or say what is left for them to do, and end your turn."
    /// Nobody was asked, and they never stopped typing.
    static func screenInUse(_ app: String) -> String {
        "Not done yet: the user has been typing all along, and their words would have gone to \(app). Do what else can be done in the background, or wait a little, then call bring_to_front once more."
    }
    /// The same of an app or a page that was to come up for them to see.
    static let stillTyping = "Not done yet: the user has been typing all along, and their words would have gone to what comes up. Wait a little, then do it once more, or open it in the background with use_app."
    static let screenNoAnswer = "NO ANSWER. The user did not respond in time; they may be busy or away. Don't take over the screen. Nothing more can be done on the computer during this request: say what is left, and end your turn."

    /// What the user is asked: “Bring Notes to the front and use your screen: the photo has to be dragged into the album”.
    static func takeOver(_ app: String, why: String) -> String {
        let why = ActionDescriber.preview(why, limit: 200).trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
        return "Bring \(app) to the front and use your screen" + (why.isEmpty ? "" : ": \(why)")
    }

    // MARK: For the user

    /// In the pill and the chat, just before Claude takes over the screen without a question.
    static let needsScreen = "Claude needs your screen"

    /// “Working in Notes”: at the top of the screen. Without an app, Claude has only begun, or is between two.
    static func working(in app: String?) -> String {
        app.map { "Working in \(ActionDescriber.preview($0, limit: 22))" } ?? "Working in the background"
    }
    /// “In Notes, in the background”: under what Claude is doing, in the chat.
    static func place(_ app: String?) -> String { app.map { "In \($0), in the background" } ?? "In the background" }
    /// “Working in Notes, in the background”: in the menu bar menu.
    static func menuLine(_ app: String?) -> String { app == nil ? working(in: nil) : working(in: app) + ", in the background" }
    /// “Wingsuit: Claude is working in Notes, in the background”: what the menu bar icon says.
    static func tip(_ app: String?) -> String { "Wingsuit: Claude is working " + (app.map { "in \($0), " } ?? "") + "in the background" }

    /// What a step does, for the user to allow. Nothing is circled: the window may well be covered.
    /// - Parameter target: the control it works on, such as “the button “Save””.
    static func question(_ tool: ToolName, _ arguments: ToolArguments, target: String?) -> String {
        switch tool {
        case .click:
            let times = min(max(((try? arguments.optionalInt("clicks")) ?? nil) ?? 1, 1), 3)
            return "\(["Click", "Double-click", "Triple-click"][times - 1]) \(target ?? "a spot in its window")"
        case .drag: return "Drag across \(target ?? "a part of its window")"
        default: return ActionDescriber.approvalQuestion(toolName: tool.rawValue, input: .object(arguments.members))
                .replacingOccurrences(of: " at the circled spot", with: "")
        }
    }

    static func question(steps: [String], app: String) -> String {
        guard steps.count != 1 else { return "\(steps[0]) in \(app)" }
        return "Do these \(steps.count) things in \(app), one after another:\n" + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    static func shown(_ title: String) -> String { ActionDescriber.preview(title, limit: 60) }
}
