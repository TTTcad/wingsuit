import Foundation

/// What the user's hands are doing. When Claude goes on by itself with something they asked for earlier, it takes the
/// pointer and the keyboard over, and the chat no longer takes what they type. So it waits until their hands rest.
struct Hands: Equatable {
    /// Seconds since they last pressed a key.
    var sinceKey: Double
    /// Seconds since they last pressed a mouse button, dragged or scrolled.
    var sinceClick: Double
    /// They hold a mouse button down, as in the middle of a drag.
    var holdsButton = false
    /// Seconds since they last typed in the chat, while the chat has the keyboard. Nil if it hasn't, or they never did.
    var sinceTypingInChat: Double?

    /// How long it takes until somebody has stopped, rather than thinks of the next word, in seconds.
    static let keyRest = 5.0
    static let clickRest = 2.0
    /// Longer in the chat: a request half written there is hidden while Claude works.
    static let chatRest = 30.0

    /// They are off the keyboard and the mouse.
    var rest: Bool {
        sinceKey >= Self.keyRest && sinceClick >= Self.clickRest && !holdsButton
            && sinceTypingInChat.map { $0 >= Self.chatRest } ?? true
    }

    static let away = Hands(sinceKey: 1e9, sinceClick: 1e9)
}
