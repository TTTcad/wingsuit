import Foundation

/// What keeps something from being watched for now, from one look to the next, and when the user is to hear of it.
struct WatchSight: Equatable {
    struct Timings: Equatable {
        /// How long a window may be minimized, hidden, not showing or without a picture before the user is told, in seconds.
        var untilSaid = 6.0
        /// The same once Claude has seen that the window shows something else: they may only be having a quick look there.
        var untilSaidElsewhere = 30.0
    }

    /// What is in the way now. Once it is gone, watching goes on.
    var trouble: WatchTrouble? { hidden ?? (elsewhereSince == nil ? nil : .showsSomethingElse) }

    private let timings: Timings
    /// Why there is nothing to be seen, and since when.
    private var hidden: WatchTrouble?
    private var hiddenSince: Double?
    /// Since when Claude has said that it shows something else.
    private var elsewhereSince: Double?
    /// What the user has been told of already. They needn't hear of it each time.
    private var said: Set<WatchTrouble> = []
    /// They have been told since it was last in sight. One reason is enough, should there be another meanwhile.
    private var hasSpoken = false

    init(timings: Timings = Timings()) {
        self.timings = timings
    }

    /// A look found nothing to see.
    mutating func cannotSee(_ why: WatchTrouble, at time: Double) {
        hidden = why
        hiddenSince = hiddenSince ?? time
    }

    /// A look saw it. True if it was out of sight until now.
    mutating func sees() -> Bool {
        defer { isInSightAgain() }
        guard hidden != nil else { return false }
        (hidden, hiddenSince) = (nil, nil)
        return true
    }

    /// Claude has looked, and found what it is about there, or something else.
    mutating func shows(somethingElse: Bool, at time: Double) {
        elsewhereSince = somethingElse ? elsewhereSince ?? time : nil
        isInSightAgain()
    }

    private mutating func isInSightAgain() {
        if trouble == nil { hasSpoken = false }
    }

    /// What the user is to be told now, if anything. It counts as said then.
    mutating func hasToSay(at time: Double) -> WatchTrouble? {
        guard let trouble, !hasSpoken, !said.contains(trouble) else { return nil }
        let since = hidden != nil ? hiddenSince : elsewhereSince
        guard let since, time - since >= (hidden != nil ? timings.untilSaid : timings.untilSaidElsewhere) else { return nil }
        said.insert(trouble)
        hasSpoken = true
        return trouble
    }
}
