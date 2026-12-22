import CoreGraphics
import Foundation

// Unit tests for what the live tests found on a real Mac (Sources/App/SelfTestLive*.swift).

func runLiveTests() {
    testRecordedSpeech()
    testMisheardGreeting()

    section("The pointer goes back to the nearest whole point")
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Where macOS puts the pointer: it drops what is after the point.
    func lands(_ place: CGPoint, on displays: [CGRect]) -> CGPoint {
        let asked = PointerLoan.wholePoint(nearest: place, on: displays)
        return CGPoint(x: asked.x.rounded(.down), y: asked.y.rounded(.down))
    }
    expectEqual(lands(CGPoint(x: 260.3984375, y: 314.75), on: [display]), CGPoint(x: 260, y: 315), "as seen on a real Mac, where it came back to 260, 314")
    expectEqual(lands(CGPoint(x: 260, y: 315), on: [display]), CGPoint(x: 260, y: 315), "a whole point stays as it is")
    var farthest: CGFloat = 0
    for x in stride(from: 700, to: 702, by: 0.0625) {
        for y in stride(from: 400, to: 402, by: 0.0625) {
            let place = CGPoint(x: x, y: y)
            farthest = max(farthest, PointerLoan.distance(place, lands(place, on: [display])))
        }
    }
    expect(farthest < 0.71, "never further off than half a point each way: \(farthest)")

    // Right at the edges, it stays on the display it was on.
    expectEqual(lands(CGPoint(x: 1439.9, y: 899.6), on: [display]), CGPoint(x: 1439, y: 899), "the far corner")
    expectEqual(lands(CGPoint(x: 0.2, y: 0.4), on: [display]), .zero, "the near one")
    let left = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
    expectEqual(lands(CGPoint(x: -0.3, y: 500.7), on: [display, left]), CGPoint(x: -1, y: 501), "on a display to the left, not over onto the main one")
    expectEqual(lands(CGPoint(x: -1919.8, y: -179.6), on: [display, left]), CGPoint(x: -1920, y: -180), "its near corner")
    expectEqual(lands(CGPoint(x: 0.4, y: 10.2), on: [display, left]), CGPoint(x: 0, y: 10), "beside it, on the main one")

    // Over many clicks, nothing adds up. As in PointerLending: until the user moves the pointer from
    // where it was put back, its home stays the place that was meant.
    let home = CGPoint(x: 611.7, y: 507.6), spot = CGPoint(x: 300, y: 200)
    var meant = home, pointer = home, time = 0.0
    var places: [CGPoint] = []
    var before: PointerLoan?
    for _ in 0..<200 {
        var loan = PointerLoan(home: meant, now: pointer, time: time, after: before)
        loan.willPut(at: spot, from: pointer, time: time + 0.01)
        loan.look(at: spot, time: time + 0.02)
        meant = loan.returnPlace(from: spot, time: time + 0.1, displays: [display])
        pointer = lands(meant, on: [display])
        places.append(pointer)
        before = loan
        time += 1
    }
    expect(places.allSatisfy { $0 == CGPoint(x: 612, y: 508) }, "after 200 clicks it is still where it was after the first: \(places.last ?? .zero)")
    expect(PointerLoan.distance(meant, home) < 0.001, "and its home hasn't moved: \(meant)")
}

/// What speech recognition really reports, recorded on macOS 27 with made-up voices. “*”: the report carried the mark that a
/// phrase has ended, which recognition on this Mac gives about two seconds after the last word. Then it begins again from nothing.
private func testRecordedSpeech() {
    section("Pauses, as speech recognition really reports them")
    func reports(_ all: [String]) -> [(text: String, endsPhrase: Bool)] {
        all.map { $0.hasSuffix("*") ? (String($0.dropLast()), true) : ($0, false) }
    }
    func shortcut(_ all: String...) -> String {
        var spoken = SpokenText()
        for report in reports(all) { spoken.update(report.text, endsPhrase: report.endsPhrase) }
        return spoken.text
    }
    func wake(_ all: String...) -> String? {
        var transcript = WakeTranscript(heard: "Hey Wingsuit")
        for report in reports(all) { transcript?.update(report.text, endsPhrase: report.endsPhrase) }
        return transcript?.request
    }

    // Two seconds of quiet after a short piece: it used to be lost.
    expectEqual(shortcut("Open", "Open Safari", "Open Safari*", "And", "And go", "And go to", "And go to YouTube", "And go to YouTube*", "And go to YouTube"),
                "Open Safari And go to YouTube", "“Open Safari”, a pause, “and go to YouTube”")
    expectEqual(shortcut("Open", "Open Safari", "Open Safari go", "Open Safari go to", "Open Safari go to YouTube", "Open Safari go to YouTube*",
                         "And", "And play", "And play some", "And play some jazz", "Play some jazz*", "Play some jazz"),
                "Open Safari go to YouTube Play some jazz", "three pieces")
    expectEqual(shortcut("Open Notes and write down milk, eggs, and bread", "Open Notes and write down milk, eggs, and bread*", "Then", "Then close", "Then close it",
                         "Then close it*", "Then close it"), "Open Notes and write down milk, eggs, and bread Then close it", "a long piece and a short one")
    // As macOS chooses, it never begins again.
    expectEqual(shortcut("Open", "Open Safari", "Open Safari and", "Open Safari and go", "Open Safari and go to", "Open Safari and go to YouTube", "Open Safari and go to YouTube*"),
                "Open Safari and go to YouTube")
    // While listening for “Hey Wingsuit”.
    var listening = SpokenText(marksPauses: true)
    for report in reports(["Play", "Play Wingsuit", "Play Wingsuit open", "Play Wingsuit open Safari", "Hey Wingsuit open Safari*", "And", "And go", "And go to", "And go to YouTube",
                           "And go to YouTube*", "And go to YouTube"]) { listening.update(report.text, endsPhrase: report.endsPhrase) }
    expectEqual(listening.text, "Hey Wingsuit open Safari\(SpokenText.pauseMark)And go to YouTube", "“Hey Wingsuit”, with a pause in the request")

    // Not recorded, but close by.
    expectEqual(shortcut("Yes*", "Open", "Open Safari"), "Yes Open Safari", "a single word before the pause")
    expectEqual(shortcut("Open Safari*", "Open", "Open the", "Open the calendar"), "Open Safari Open the calendar", "two pieces that begin alike")
    expectEqual(shortcut("Open Mail*", "And", "And write*", "To", "To Dana"), "Open Mail And write To Dana", "one short piece after another")
    expectEqual(shortcut("Open Safari*", "Open Safari"), "Open Safari", "the last report says it all once more")
    expectEqual(shortcut("Open Safari*", "Open Safari and go"), "Open Safari and go", "should it go on after all, nothing is there twice")
    expectEqual(shortcut("Play Wingsuit open Safari*", "Hey Wingsuit open Safari and go"), "Hey Wingsuit open Safari and go", "also written another way")
    expectEqual(shortcut("Open Safari*", ""), "Open Safari", "an empty report changes nothing")
    expectEqual(shortcut("Open Safari*", "", "And go"), "Open Safari And go", "and the pause is still remembered after it")
    expectEqual(wake("Hey Wingsuit", "Hey Wingsuit*", "Open", "Open Safari", "Open Safari*", "And", "And go to YouTube"), "Open Safari And go to YouTube",
                "after “Hey Wingsuit” and a pause, with another pause in the request")
    expectEqual(wake("Hey Wingsuit open Safari*", "And", "And go to YouTube"), "open Safari And go to YouTube")
}

/// Recognition on this Mac hears “Hey Wingsuit” as “Play Wingsuit” with some voices (recorded).
private func testMisheardGreeting() {
    section("“Hey Wingsuit”, heard as “play Wingsuit”")
    enum Call { case yes, perhaps, no }
    func call(_ text: String, startsMidway: Bool = false) -> Call {
        guard let match = WakePhrase.firstMatch(in: text, startsMidway: startsMidway, misheard: .unlessPlayed) else { return .no }
        return match.isDoubtful ? .perhaps : .yes
    }
    for text in ["Play Wingsuit open Safari", "Play Wingsuit what's the weather tomorrow?", "play wing suit, stop", "Um, play Wingsuit, open Mail",
                 "The music is loud. Play Wingsuit pause it", "the music is loud\(SpokenText.pauseMark)play Wingsuit pause it", "Play Wingsuit play some music",
                 "Play Wingsuit on my desktop there is a folder", "Play Wingsuit on this page", "Play Wingsuit for tomorrow remind me to call Dana", "Play Wingsuit for Dana",
                 "Play Wingsuit do this", "Play Wingsuit foot massage near me"] {
        expect(call(text) == .yes, "calls it at once: \(text)")
    }
    expect(call("Play Wingsuit") == .perhaps, "without another word it may be the start of something to play")
    expect(call("So, play Wingsuit.") == .perhaps)
    // Recorded: “footage” is written as “foot” first, and “PS5” as “PS”.
    for text in ["Play Wingsuit foot", "Play Wingsuit mus", "Play Wingsuit play", "Play Wingsuit on", "Play Wingsuit on the", "Play Wingsuit on you", "Play Wingsuit on the PS",
                 "Play Wingsuit for", "Play Wingsuit for my"] {
        expect(call(text) == .perhaps, "nor does this tell yet: \(text)")
        expectEqual(WakePhrase.firstMatch(in: text, misheard: .unlessPlayed)?.secondsOfDoubt, WakePhrase.secondsForAWord, "which gets longer")
    }
    expectEqual(WakePhrase.firstMatch(in: "Play Wingsuit", misheard: .unlessPlayed)?.secondsOfDoubt, WakePhrase.secondsToBeSure)
    for text in ["Play wingsuit videos", "Play wingsuit videos on YouTube", "Play wingsuit flying music", "Play wingsuit footage from last summer", "Play wingsuit games for me",
                 "Play wingsuit on the big screen", "Play wingsuit on YouTube", "Play wingsuit on my TV please", "Play wingsuit on repeat", "Play wingsuit for the kids",
                 "Play wingsuit for me", "Play wingsuit by somebody", "I want to play Wingsuit", "Let's play wingsuit on the PS5", "Can you play wingsuit songs?",
                 "Play some music", "Play the wingsuit video again", "Play wingsuits", "Play wing suits now", "the music is loud play Wingsuit pause it", "Plays Wingsuit", "Play"] {
        expect(call(text) == .no, "doesn't call it: \(text)")
    }
    for word in WakePhrase.playables { expect(call("Play wingsuit \(word)") == .no, "nor does it with “\(word)” after it") }
    expect(call("Play Wingsuit open Safari", startsMidway: true) == .no, "nor in the middle of what was being said")
    // What was heard right stays as it was, and as quick.
    expect(call("Hey Wingsuit") == .yes, "“Hey Wingsuit” needs no other word")
    expect(call("Hey Wingsuit videos") == .yes, "nor does it matter what follows")
    // Only where Wingsuit listens for its name.
    expect(WakePhrase.firstMatch(in: "Play Wingsuit open Safari") == nil, "elsewhere “play” is only “play”")
    expect(WakePhrase.request(in: "Play Wingsuit open Safari") == nil)
    expect(WakePhrase.afterLeadingWords(in: "Play Wingsuit, open Mail") == nil, "also when the user talks to Wingsuit already")

    /// The first report is the one the words were made out in. “*”: marked as the end of a phrase.
    func request(_ reports: String...) -> String? {
        var transcript = WakeTranscript(heard: reports[0].replacingOccurrences(of: "*", with: ""))
        for report in reports.dropFirst() { transcript?.update(report.replacingOccurrences(of: "*", with: ""), endsPhrase: report.hasSuffix("*")) }
        return transcript?.request
    }
    expectEqual(request("Play Wingsuit open", "Play Wingsuit open Safari", "Play Wingsuit open Safari*"), "open Safari", "the request follows the words")
    expectEqual(request("Play Wingsuit open", "Hey Wingsuit open Safari*"), "open Safari", "also once recognition has changed its mind")
    expectEqual(request("Play Wingsuit"), "", "nothing yet")
    expectEqual(request("Play Wingsuit", "Play Wingsuit*", "Open", "Open Safari"), "Open Safari", "after a pause")
    expectEqual(request("Play Wingsuit", "Play Wingsuit*", "Videos", "Videos of cats"), "Videos of cats", "whatever it begins with, now that Wingsuit was called")
    expectEqual(request("Play Wingsuit, play Wingsuit, open Mail"), "open Mail", "said twice in a row")
    expectEqual(request("Hey Wingsuit", "Hey Wingsuit*", "Play", "Play wingsuit", "Play wingsuit videos"), "Play wingsuit videos", "a request that begins the same way is one")
    expectEqual(request("Play Wingsuit", "Play Wingsuit*", "Play", "Play wingsuit videos"), "Play wingsuit videos", "with either greeting")
    expectEqual(request("Hey Wingsuit, play", "Hey Wingsuit, play wingsuit videos"), "play wingsuit videos", "and in the same breath")
    let stop = WakeTranscript(heard: "Play Wingsuit stop")
    expect(WakePhrase.stopIntent(of: stop?.afterLast ?? "") == .stop, "“stop” after it stops Claude")
    expectEqual(WakeTranscript(heard: "Play wingsuit videos. Hey Wingsuit open Mail")?.request, "open Mail", "something to play said before is no part of it")
}
