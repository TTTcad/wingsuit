import Foundation

// Who has the say while Wingsuit listens without having been asked to: listening on after a reply, and
// “Hey Wingsuit”. The user's own doing comes first: pressing the shortcut, or typing in the chat.

/// What a press of the shortcut does while Wingsuit listens on after a reply. The user is taking over, so listening
/// goes on as after a press of the shortcut, the way the shortcut is set to work, with what was heard so far. It is
/// never just cancelled: that would leave the user talking to nobody.
enum PressWhileListeningOn: Equatable {
    /// As after a single press: it ends once the user has been quiet, a second press sends at once, and two
    /// quick presses cancel.
    case goesOnAsPressOnce
    /// As while the shortcut is held down, with "Press once to talk" off: it ends, and what was heard goes, once
    /// the shortcut is let go.
    case goesOnWhileHeld
    /// The last words are being worked out: they go, as they would have, and the press does what it does
    /// whenever that is so.
    case asUsual

    static func of(isFinishing: Bool, pressOnceToTalk: Bool) -> PressWhileListeningOn {
        if isFinishing { return .asUsual }
        return pressOnceToTalk ? .goesOnAsPressOnce : .goesOnWhileHeld
    }
}

extension ShortcutPress {
    /// Whether a press of the shortcut follows the rules of "Press once to talk" (see `action`): when that is on;
    /// and, whatever it is set to, while a request is taken down after “Hey Wingsuit”, as after a single press.
    static func followsPressOnceRules(pressOnceToTalk: Bool, duringWakeRequest: Bool) -> Bool {
        pressOnceToTalk || duringWakeRequest
    }
}

/// What “Hey Wingsuit” makes of what is in the chat's text field. It never takes over what the user is typing
/// there, nor sends it.
enum WakeWhileTyping: Equatable {
    /// Nothing typed waits to be sent: what is said is taken down as usual.
    case listens
    /// Something typed waits in the text field: it stays there, as it is, and only what is said is sent.
    case keepsTypedTextAside
    /// The user is typing in the chat: the words are not taken for them calling Wingsuit.
    case passesOver

    /// Someone who typed in the chat less than this long ago, in seconds, is still typing.
    static let stillTyping = 3.0

    /// - Parameters:
    ///   - chatHasKeyboard: the chat is open, and what is typed goes into it.
    ///   - typedText: what is in its text field.
    ///   - secondsSinceTyping: how long ago the user last typed in it; nil if they never did.
    static func of(chatHasKeyboard: Bool, typedText: String, secondsSinceTyping: Double?) -> WakeWhileTyping {
        if chatHasKeyboard, let seconds = secondsSinceTyping, seconds >= 0, seconds < stillTyping { return .passesOver }
        return typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .listens : .keepsTypedTextAside
    }
}
