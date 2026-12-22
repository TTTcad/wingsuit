import Foundation

/// What macOS is told once Wingsuit has let the pointer show again. Whether it does is looked at a few times, as macOS takes a few
/// milliseconds to tell. Hidden after all of these, it is an app that hides it.
///
/// While somebody types, macOS hides the pointer until the mouse moves. A made-up move of Claude’s uses that up without showing it, and
/// after that no real move would bring it back, for as long as that app is in front. So macOS is told once more.
struct PointerAfterwards: Equatable {
    enum Step: Equatable {
        /// It shows: the mouse moves it.
        case connect
        /// Look again after so many seconds.
        case look(after: Double)
        /// It is to stay hidden only until the mouse moves.
        case hideUntilMoved
    }

    private static let waits = [0.002, 0.004, 0.008, 0.016, 0.03]
    private var looks = 0

    /// What to do now that it has been looked at.
    mutating func next(shows: Bool) -> Step {
        if shows { return .connect }
        guard looks < Self.waits.count else { return .hideUntilMoved }
        looks += 1
        return .look(after: Self.waits[looks - 1])
    }
}
