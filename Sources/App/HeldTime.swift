import SwiftUI

// The moving parts of the interface go by the clock (see Overlay.swift): the dots while Claude is busy, the ring
// where it clicked, the circles. For the pictures of the README, the clock can be held still at any moment, so that
// they come out the same every time, and the demo can be drawn frame by frame.

private struct HeldTimeKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    /// The moment the moving parts show. Nil, as always in the app itself: now.
    var heldTime: Date? {
        get { self[HeldTimeKey.self] }
        set { self[HeldTimeKey.self] = newValue }
    }
}
