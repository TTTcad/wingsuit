import Foundation

/// Which microphone Wingsuit listens with.
///
/// What macOS uses by itself is often not the best one there is: with a Bluetooth headset on, it is the headset's, which sounds worse
/// than the Mac's own and puts the headset in the mode it uses for calls. So Wingsuit picks one by what is connected to the Mac:
/// one plugged in for the purpose first, then the Mac's own, then a display's or a camera's, and a Bluetooth headset's last.
/// Settings can have it use the one macOS uses, or a certain one, instead.
enum MicrophoneChoice: Equatable {
    /// The one macOS uses.
    case usual
    /// This one instead, by the number macOS knows it by.
    case instead(UInt32)
    /// None: the only one is a Bluetooth headset's, and it is for “Hey Wingsuit”, which listens all the time.
    case none

    /// A microphone, as macOS describes it.
    struct Device: Equatable {
        var id: UInt32
        /// What macOS always calls it, also once it was unplugged and is back.
        var identifier = ""
        var name = ""
        var kind: Kind
    }

    enum Kind: Equatable, CaseIterable {
        /// Plugged in, by USB or another cable, or into the headphone jack.
        case wired
        /// The Mac's own.
        case builtIn
        /// Part of a display, which stands further away than the Mac as a rule.
        case display
        /// Part of a camera, which sits on top of a display as a rule.
        case camera
        case bluetooth
        /// Anything else, such as one made up by an app, or an iPhone's: never picked by itself.
        case other
    }

    /// How a device is connected, as macOS says it.
    enum Connection: Equatable { case builtIn, cable, display, bluetooth, other }

    /// What Settings has it use.
    enum Wanted: Hashable {
        case automatic
        case likeMac
        /// This one, whenever it is connected. The name is only for Settings.
        case one(identifier: String, name: String)

        /// As it is kept in the preferences.
        var saved: String {
            switch self {
            case .automatic: return "automatic"
            case .likeMac: return "mac"
            case .one(let identifier, let name): return "one\n\(identifier)\n\(name)"
            }
        }

        init(saved: String?) {
            let parts = (saved ?? "").split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if parts.first == "mac", parts.count == 1 {
                self = .likeMac
            } else if parts.first == "one", parts.count == 3, !parts[1].isEmpty {
                self = .one(identifier: parts[1], name: parts[2])
            } else {
                self = .automatic
            }
        }
    }

    // MARK: Choosing

    /// The order in which one is picked.
    static let order: [Kind] = [.wired, .builtIn, .display, .camera, .bluetooth]

    /// - Parameters:
    ///   - usual: the microphone macOS uses; nil if it uses none.
    ///   - all: every microphone macOS knows of.
    ///   - lidIsClosed: the Mac is a laptop with its lid closed, which cuts off its own microphone.
    ///   - silent: those that delivered nothing a moment ago, such as a dock's with no microphone plugged into it. By their identifiers.
    ///   - isForWakeWord: it is to listen all the time, and a Bluetooth headset would sound worse for as long as it does.
    static func choose(_ wanted: Wanted = .automatic, usual: Device?, all: [Device], lidIsClosed: Bool, silent: Set<String> = [], isForWakeWord: Bool = false) -> MicrophoneChoice {
        func isCutOff(_ device: Device) -> Bool { device.kind == .builtIn && lidIsClosed }
        func choice(_ device: Device) -> MicrophoneChoice { device.id == usual?.id ? .usual : .instead(device.id) }
        func fits(_ device: Device) -> Bool { !isForWakeWord || device.kind != .bluetooth }

        switch wanted {
        case .one(let identifier, _):
            if let device = all.last(where: { $0.identifier == identifier }), !isCutOff(device), fits(device) { return choice(device) }
        case .likeMac:
            guard let usual, !fits(usual) else { return .usual }
        case .automatic:
            break
        }
        let possible = all.filter { fits($0) && !isCutOff($0) }
        for works in [true, false] {
            for kind in order {
                let some = possible.filter { $0.kind == kind && silent.contains($0.identifier) != works }
                // Of several, the one macOS uses; otherwise the one connected last, as macOS numbers them one after another.
                if let device = some.first(where: { $0.id == usual?.id }) ?? some.max(by: { $0.id < $1.id }) { return choice(device) }
            }
        }
        guard let usual, !fits(usual) else { return .usual }
        return .none
    }

    // MARK: What a microphone is

    /// What else is connected now. A display's microphone, or a camera's, is connected by USB as others are, and only its name tells.
    struct Around: Equatable {
        /// What the displays are called, other than the Mac's own.
        var displays: [String] = []
        /// There is one more whose name macOS doesn't tell, as it shows the same as another.
        var hasUnnamedDisplay = false
        /// What the cameras connected by USB are called, and boxes that take in another device's picture.
        var cameras: [String] = []
        /// What displays were called that were connected before: one that is off, or shows another computer, can still have its microphone connected.
        var earlierDisplays: [String] = []

        var hasDisplay: Bool { hasUnnamedDisplay || !displays.isEmpty }
    }

    static func kind(_ connection: Connection, identifier: String, name: String, around: Around = Around()) -> Kind {
        switch connection {
        case .bluetooth: return .bluetooth
        case .display: return .display
        case .other: return .other
        case .builtIn:
            // What is plugged into the headphone jack is the Mac's own, too, as macOS has it.
            return identifier.contains("HeadphoneInput") || name.lowercased().contains("external microphone") ? .wired : .builtIn
        case .cable:
            let words = Self.words(name)
            if !displayWords.isDisjoint(with: words) || (around.displays + around.earlierDisplays).contains(where: { isPart(words, of: $0) }) { return .display }
            if words.contains(where: { cameraWords.contains($0) || $0.hasSuffix("cam") }) || around.cameras.contains(where: { isCamera($0, words, identifier) }) { return .camera }
            // A display's can be called after its maker or its chip alone, such as “LG USB Audio”, and nothing tells it from others then.
            // While there is a display, it is taken for that one's: better the Mac's own than one across the desk.
            if around.hasDisplay, words.allSatisfy({ saysNothing.contains($0) || makersOfDisplays.contains($0) || Int($0) != nil }) { return .display }
            if around.hasUnnamedDisplay, !makersOfDisplays.isDisjoint(with: words), !saysMicrophone(words) { return .display }
            return .wired
        }
    }

    private static let displayWords: Set<String> = ["display", "displays", "monitor", "ultrafine", "ultrawide", "ultrasharp", "odyssey"]
    private static let cameraWords: Set<String> = ["webcam", "camera", "cam", "brio", "facetime"]
    /// Makers of displays make microphones and headsets, too.
    private static let makersOfDisplays: Set<String> = ["acer", "aoc", "asus", "benq", "dell", "eizo", "gigabyte", "hp", "huawei", "iiyama", "innocn", "lenovo", "lg", "lge",
                                                        "msi", "philips", "samsung", "sony", "viewsonic", "xiaomi"]
    private static let saysNothing: Set<String> = ["usb", "usb2", "usb3", "audio", "hd", "the", "pro", "input", "device", "pnp", "sound", "codec", "generic", "advanced", "stereo", "realtek", "conexant", "synaptics",
                                                   "digital", "analog", "line", "in"]
    private static func saysMicrophone(_ words: [String]) -> Bool { words.contains { ["microphone", "mic", "headset", "headphones", "headphone"].contains($0) } }

    /// Whether a microphone by these words belongs to this display: all of the display's name is in it, or its model number.
    private static func isPart(_ name: [String], of display: String) -> Bool {
        let wanted = words(display), known = Set(name)
        guard !wanted.isEmpty else { return false }
        if wanted.count > 1, wanted.allSatisfy(known.contains) { return true }
        return wanted.contains { word in
            word.count >= 5 && !saysNothing.contains(word) && word.contains(where: \.isNumber) && word.contains(where: \.isLetter) && known.contains(word)
        }
    }

    /// Whether a microphone is part of this camera: macOS's own name for it holds the camera's, or the one it goes by does, or the other way round.
    private static func isCamera(_ camera: String, _ name: [String], _ identifier: String) -> Bool {
        if identifier.components(separatedBy: ":").contains(camera) { return true }
        let wanted = words(camera), known = Set(name)
        guard !wanted.isEmpty, !known.isEmpty else { return false }
        return Set(wanted) == known || (!known.isSubset(of: saysNothing) && known.isSubset(of: wanted)) || (!Set(wanted).isSubset(of: saysNothing) && known.isSuperset(of: wanted))
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}

/// Remembers which microphones belong to a display, for when that is off or shows another computer: macOS no longer lists it then, but its microphone can
/// still be connected, and must not be taken for one the user plugged in.
struct DisplaysSeen {
    /// What the displays were called, the last one last.
    private(set) var names: [String]
    static let most = 12
    /// Those taken for a display's, by what macOS calls each, with its number: that is a new one once it was unplugged and is back.
    private var taken: [String: UInt32] = [:]

    init(names: [String] = []) { self.names = names }

    /// What is connected now, with what the displays before were called.
    mutating func look(_ around: MicrophoneChoice.Around) -> MicrophoneChoice.Around {
        for name in around.displays where !name.isEmpty && names.last != name {
            names = names.filter { $0 != name }.suffix(Self.most - 1) + [name]
        }
        var around = around
        around.earlierDisplays = names.filter { !around.displays.contains($0) }
        return around
    }

    /// These devices, all there are now. While a display is connected, each is what it seems.
    mutating func settled(_ devices: [MicrophoneChoice.Device], _ around: MicrophoneChoice.Around) -> [MicrophoneChoice.Device] {
        let settled = devices.map { device in
            var device = device
            if !around.hasDisplay, device.kind == .wired, taken[device.identifier] == device.id { device.kind = .display }
            return device
        }
        taken = Dictionary(settled.filter { $0.kind == .display && !$0.identifier.isEmpty }.map { ($0.identifier, $0.id) }, uniquingKeysWith: { $1 })
        return settled
    }
}

/// Tells a microphone that delivers nothing, such as a dock's with no microphone plugged into it, or one with its switch off. Any other hears
/// at least the room and its own hiss from the first moment on.
struct SilentMicrophone {
    /// What its sound tells, each once at the most.
    enum Finding: Equatable {
        /// It has been silent for so long, and never anything else.
        case silent
        /// All it has delivered for a long time is a little hiss.
        case hisses
        /// It has heard something.
        case works
    }

    /// Quieter than this, in dBFS, nothing is connected.
    static let silence = -90.0
    /// A dock can hiss a little with nothing plugged into it. Louder than this, in dBFS, somebody or something was heard.
    static let hiss = -65.0
    /// It takes some a moment until they deliver, in seconds.
    static let patience = 0.6
    /// Whoever delivers no piece of sound at all by then doesn't work.
    static let longestWithoutSound = 1.2
    /// A hiss this long, in seconds, is one, or a very quiet room.
    static let longestHiss = 45.0

    private var since: Double?
    private var silentSince: Double?
    private var isSilentSoFar = true
    private var isToldToHiss = false
    private var works = false
    /// It has delivered sound, and nothing but a little hiss.
    var onlyHissed: Bool { since != nil && !works }

    /// The next piece of its sound.
    mutating func hear(_ decibels: Double, at time: Double) -> Finding? {
        guard !works else { return nil }
        let begun = since ?? time
        since = begun
        if decibels >= Self.hiss {
            works = true
            return .works
        }
        if decibels >= Self.silence { isSilentSoFar = false }
        if isSilentSoFar, time - begun >= Self.patience {
            isSilentSoFar = false    // said once is enough
            return .silent
        }
        guard !isToldToHiss, time - begun >= Self.longestHiss else { return nil }
        isToldToHiss = true
        return .hisses
    }
}

/// The microphones that aren't picked for now, unless there is no other, as they delivered nothing. Each gets another chance: something may have been
/// plugged into it, or it was switched on. But the first words are lost when it turns out to be silent still, so that takes longer every time.
struct PassedOverMicrophones {
    private struct One {
        /// Until when, for a request, and for “Hey Wingsuit”: that listens all the time, and can try again without anything being lost.
        var until = 0.0, untilForWakeWord = 0.0
        var times = 0, failures = 0, hisses = 0
    }

    private var ones: [String: One] = [:]
    private var haveWorked: Set<String> = []
    /// What is connected, with the number macOS has for each: that is a new one once it was unplugged and is back.
    private var numbers: [String: UInt32] = [:]

    static func seconds(times: Int) -> Double { min(600 * pow(4, Double(max(times, 1) - 1)), 4 * 3600) }
    /// One that can't be turned on may only need a moment, as while the Mac wakes up. So may the Mac's own, whatever is wrong: it is always there.
    static func secondsAfterFailure(times: Int) -> Double { min(5 * pow(4, Double(max(times, 1) - 1)), 600) }
    static let secondsForWakeWord = 600.0
    /// A quiet room sounds like a hiss, too, and there the other one hears “Hey Wingsuit” as well.
    static let secondsAfterHiss = 1800.0
    /// So many requests in a row in which nobody was heard, and nothing louder than a hiss.
    static let hissesInARow = 2

    mutating func wasSilent(_ identifier: String, _ kind: MicrophoneChoice.Kind, byWakeWord: Bool, at now: Double) {
        guard kind != .builtIn else { return failed(identifier, at: now) }
        var one = ones[identifier] ?? One()
        one.times = max(one.times + (byWakeWord ? 0 : 1), 1)
        one.hisses = 0
        one.until = now + Self.seconds(times: one.times)
        one.untilForWakeWord = now + Self.secondsForWakeWord
        ones[identifier] = one
    }

    mutating func failed(_ identifier: String, at now: Double) {
        var one = ones[identifier] ?? One()
        one.failures += 1
        one.until = max(one.until, now + Self.secondsAfterFailure(times: one.failures))
        one.untilForWakeWord = max(one.untilForWakeWord, now + Self.secondsAfterFailure(times: one.failures))
        ones[identifier] = one
    }

    /// For “Hey Wingsuit”, or in a whole request. Not the Mac's own, nor a headset's: those are always connected, and the room may be as quiet. For “Hey Wingsuit”,
    /// neither is one that has heard something before: that room is quiet most of the day.
    mutating func hissed(_ identifier: String, _ kind: MicrophoneChoice.Kind, byWakeWord: Bool, at now: Double) {
        guard kind != .builtIn, kind != .bluetooth else { return }
        var one = ones[identifier] ?? One()
        if byWakeWord {
            guard !haveWorked.contains(identifier) else { return }
            one.untilForWakeWord = now + Self.secondsAfterHiss
        } else {
            one.hisses += 1
        }
        ones[identifier] = one
        if one.hisses >= Self.hissesInARow { wasSilent(identifier, kind, byWakeWord: false, at: now) }
    }

    mutating func works(_ identifier: String) {
        ones[identifier] = nil
        haveWorked.insert(identifier)
    }

    /// What is connected now, by their identifiers, with their numbers. Those that were unplugged start afresh when they are back, also if nobody looked meanwhile.
    mutating func connected(_ now: [String: UInt32]) {
        let same = Set(now.filter { numbers[$0.key, default: $0.value] == $0.value }.keys)
        ones = ones.filter { same.contains($0.key) }
        haveWorked.formIntersection(same)
        numbers = now
    }

    func now(forWakeWord: Bool, at time: Double) -> Set<String> {
        Set(ones.filter { time < (forWakeWord ? $0.value.untilForWakeWord : $0.value.until) }.keys)
    }
}
