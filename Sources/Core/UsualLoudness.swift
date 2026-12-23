import Foundation

/// What was known of the user's voice when they had finished: how loud they were, and with which microphone. What they say next, after the reply, is
/// measured by it: it is the same person, in the same place.
struct VoiceHeard: Equatable {
    var microphone: String
    /// In dBFS.
    var loudness: Double
    /// All they said was about as loud: see `NearVoice.usualNow`.
    var isUsual = true
    /// Somebody else could be heard, too, and was left out.
    var othersWereThere = false
}

/// How loud the user usually is, for each microphone: a number in dBFS, learnt from requests that worked, and all that is ever kept of anybody's
/// voice. It tells somebody near from somebody across the room before the user has said much, and makes soft voices louder from their first word on.
struct UsualLoudness: Equatable {
    /// How much one more request counts...
    static let weight = 0.2
    /// ...but the first few count more: the very first may have been a shout.
    static let firstWeight = 0.5
    static let few = 3
    /// Nobody is louder or softer than this, whatever a microphone says.
    static let likely = -60.0 ... -5.0
    /// For so many microphones at most: those used last.
    static let most = 12

    /// The microphones, the one used last at the end.
    private(set) var all: [One] = []
    /// `times`: how many requests it was learnt from, as long as they are few.
    struct One: Equatable { var microphone: String, loudness: Double, times = 1 }

    init() {}

    subscript(microphone: String) -> Double? { all.last { $0.microphone == microphone }?.loudness }

    /// The user was so loud in a request that worked. `called`: with “Hey Wingsuit”, or after a reply, perhaps from across the room. So if they were softer than usual,
    /// that says nothing about how loud they are at their Mac.
    mutating func learn(_ loudness: Double, microphone: String, called: Bool = false) {
        guard loudness.isFinite else { return }
        let now = min(max(loudness, Self.likely.lowerBound), Self.likely.upperBound), before = all.last { $0.microphone == microphone }
        if called, let before, now < before.loudness - NearVoice.softerThanUsual { return }
        all.removeAll { $0.microphone == microphone }
        all.append(before.map { One(microphone: microphone, loudness: $0.loudness + (now - $0.loudness) * ($0.times < Self.few ? Self.firstWeight : Self.weight), times: min($0.times + 1, Self.few)) }
                   ?? One(microphone: microphone, loudness: now))
        all.removeFirst(max(0, all.count - Self.most))
    }

    // MARK: Keeping it

    /// “name=-31.5”, one after another; “name=-31.5 1” as long as that is from a single request, say.
    var saved: [String] { all.map { "\($0.microphone)=\(($0.loudness * 10).rounded() / 10)" + ($0.times < Self.few ? " \($0.times)" : "") } }

    init(saved: [String]) {
        for one in saved.suffix(Self.most) {
            guard let mark = one.lastIndex(of: "=") else { continue }
            let numbers = one[one.index(after: mark)...].split(separator: " ", omittingEmptySubsequences: false), microphone = String(one[..<mark])
            guard let loudness = numbers.first.flatMap({ Double($0) }), Self.likely.contains(loudness) else { continue }
            all.removeAll { $0.microphone == microphone }
            all.append(One(microphone: microphone, loudness: loudness, times: numbers.count > 1 ? min(max(Int(numbers[1]) ?? 1, 1), Self.few) : Self.few))
        }
    }

    static func == (one: UsualLoudness, other: UsualLoudness) -> Bool { one.saved == other.saved }

    /// What a microphone is called here: not its name, nor its number, but something that only tells it from others.
    static func name(of identifier: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in identifier.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 36)
    }
}
