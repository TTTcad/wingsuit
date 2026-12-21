import Foundation

/// Which microphone listens for “Hey Wingsuit”.
///
/// Listening through a Bluetooth headset's microphone puts the headset in the mode it uses for calls, in
/// which everything it plays sounds worse; for as long as the switch is on, as listening never stops.
/// So while macOS uses such a microphone, the Mac's own is used instead, or one plugged in. With none
/// other, Wingsuit doesn't listen for “Hey Wingsuit” until the headset is put away.
enum WakeMicrophone: Equatable {
    /// The one macOS uses.
    case usual
    /// This one instead, by the number macOS knows it by.
    case instead(UInt32)
    /// None: the only one is a Bluetooth headset's.
    case none

    /// A microphone, as macOS describes it.
    struct Device: Equatable {
        var id: UInt32
        var kind: Kind
    }

    enum Kind: Equatable {
        /// The Mac's own.
        case builtIn
        case bluetooth
        /// Plugged in, by USB or another cable.
        case wired
        /// Anything else, such as one made up by an app, or an iPhone's: never used instead.
        case other
    }

    /// - Parameters:
    ///   - usual: the microphone macOS uses; nil if it uses none.
    ///   - all: every microphone macOS knows of.
    ///   - lidIsClosed: the Mac is a laptop with its lid closed, which cuts off its own microphone.
    static func choose(usual: Device?, all: [Device], lidIsClosed: Bool) -> WakeMicrophone {
        guard let usual, usual.kind == .bluetooth else { return .usual }
        let ownFirst = all.filter { $0.kind == .builtIn && !lidIsClosed } + all.filter { $0.kind == .wired }
        return ownFirst.first.map { .instead($0.id) } ?? .none
    }
}
