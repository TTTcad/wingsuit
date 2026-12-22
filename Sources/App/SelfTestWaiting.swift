import AppKit

// “Tell me when…” and timers. First the waiting itself, on a made-up Mac: windows that change, close and are
// minimized, a second Claude that answers as it is told, and clocks that can be put forward. None of that needs
// the rest of the app. Then the whole app, with a stand-in for Claude Code that uses the three tools.

extension SelfTest {
    func testWaiting() async {
        guard SafeMode.isOn else {
            skip("waiting", "rehearsed in safe mode only")
            return
        }
        await testWaitingByItself()
        await testWaitingInTheApp()
    }

    /// Everything that needs only `WaitingCenter` and `PlaceLooker`: no chat, no windows, no Claude Code.
    func testWaitingByItself() async {
        await testChoosingAWindow()
        await testWatchingUntilItHappens()
        await testWindowsInFront()
        await testWindowsThatGo()
        await testGoingToAnotherSpace()
        await testShowingSomethingElse()
        await testPutOffLimitsMeanwhile()
        await testWatchingWhileAway()
        await testWatchingEnds()
        await testClaudeOutOfReach()
        await testSeveralAtOnce()
        await testTimersRing()
        await testGoingOnAfterwards()
        await testWhatIsInTheWay()
        await testWaitingIsKept()
        testChipsGoOn()
    }

    /// A made-up Mac, or nil (with a check that says so) if no pictures can be made.
    private func madeUpMac() -> MadeUpMac? {
        let pictures = (0..<6).compactMap { plainScreen(variant: $0) }
        // Made smaller from more pixels, the same window doesn't come out the same: a fine pattern stands for that.
        let close = pictures.compactMap(Self.madeSmallerInAnotherWay)
        guard check("pictures of a made-up window can be made", pictures.count == 6 && close.count == 6, otherwise: "\(pictures.count), \(close.count)") else { return nil }
        return MadeUpMac(pictures: pictures, close: close, file: root.appendingPathComponent("waiting-\(UUID().uuidString).json"))
    }

    /// Waits until Claude isn't being asked anything any more.
    private func settle(_ mac: MadeUpMac) async {
        _ = await waitUntil(5) { mac.answers.isEmpty && !mac.isAnswering && mac.center.canCloseForAMoment }
        await snooze(0.2)
    }

    private static func madeSmallerInAnotherWay(_ picture: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        context.setFillColor(CGColor(gray: 0.6, alpha: 1))
        for row in stride(from: 0, to: 80, by: 16) { context.fill(CGRect(x: 0, y: row, width: picture.width, height: 8)) }
        return context.makeImage()
    }

    // MARK: Which window

    private func testChoosingAWindow() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        let looker = mac.looker
        func outcome(_ app: String, _ title: String? = nil) async -> String {
            switch await looker.choose(app: app, titled: title) {
            case .success(let chosen): return "\(chosen.window.windowID) \(chosen.window.title) +\(chosen.others)"
            case .failure(let problem): return "\(problem)"
            }
        }
        var found = await outcome("safari")
        check("the front window of the app is the one watched", found == "11 Downloads +1", otherwise: found)
        found = await outcome("Safari", "news")
        check("or the one with the title Claude gives", found == "12 News +1", otherwise: found)
        found = await outcome("Safari", "Trash")
        check("one that isn't there is not made up for by another", found == "noWindow(app: \"Safari\")", otherwise: found)
        found = await outcome("Mail")
        check("an app that isn't open can't be watched", found == "notOpen", otherwise: found)
        mac.offLimits = ["com.example.safari"]
        let looks = mac.pictureCount
        found = await outcome("Safari")
        check("nor one that is off limits, of which no picture is taken", found == "offLimits(app: \"Safari\")" && mac.pictureCount == looks, otherwise: found)
        mac.offLimits = []
        mac.change(11) { $0.facts.isOnScreen = false }
        mac.change(12) { $0.facts.isOnScreen = false }
        mac.minimized = [11, 12]
        found = await outcome("Safari")
        check("nor a window that is minimized, and Claude hears why", found == "cannotSee(app: \"Safari\", Wingsuit.WatchTrouble.minimized)"
              || found.contains("minimized"), otherwise: found)
        mac.minimized = []
        mac.isHidden = true
        found = await outcome("Safari")
        check("nor one of a hidden app", found.contains("appHidden"), otherwise: found)
        mac.isHidden = false
        looker.spaceChanged()
        found = await outcome("Safari")
        check("but one on another Space can", found.hasPrefix("11 "), otherwise: found)
        mac.isAllowed = false
        found = await outcome("Safari")
        check("without Screen Recording, nothing can", found == "notAllowed", otherwise: found)
        mac.isAllowed = true

        // A sheet of the app's own over the window is part of the picture; another app's window is not.
        mac.change(11) { $0.facts.isOnScreen = true }
        mac.windows.append(MadeUpMac.window(30, "", pid: 400, frame: CGRect(x: 200, y: 150, width: 400, height: 200)))
        mac.windows.append(MadeUpMac.window(31, "Notes", pid: 900, bundleID: "com.example.notes", frame: CGRect(x: 200, y: 150, width: 400, height: 200)))
        mac.order = [31, 30, 11, 12]
        _ = await outcome("Safari")
        check("a sheet over the window is in the picture, and another app's window isn't", mac.lastParts == [30], otherwise: "\(mac.lastParts)")
        // Some sheets have a title, which nobody sees, just as an ordinary window has one.
        mac.windows.append(MadeUpMac.window(32, "Panel", frame: CGRect(x: 250, y: 160, width: 300, height: 180)))
        mac.order = [32, 30, 11, 12]
        _ = await outcome("Safari", "Downloads")
        check("nor is a window of the same app that is only in front", mac.lastParts == [30], otherwise: "\(mac.lastParts)")
        mac.sheets = [32]
        _ = await outcome("Safari", "Downloads")
        check("but a sheet with a title is, once Accessibility says that it is one", Set(mac.lastParts) == [30, 32], otherwise: "\(mac.lastParts)")
        mac.windows.removeAll { $0.id > 12 }
        mac.order = [11, 12]
        mac.change(11) { $0.facts.isOnScreen = false }
        found = await outcome("Safari", "Downloads")
        check("one that has just gone from the screen can't be watched, and Claude hears that it isn't showing", found.contains("notShowing"), otherwise: found)
    }

    // MARK: Until it happens

    private func testWatchingUntilItHappens() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        guard let wait = await mac.watch("Download in Safari", then: nil) else {
            check("a window can be watched", false)
            return
        }
        check("what is waited for is on the list", mac.center.waits.map(\.name) == ["Download in Safari"] && wait.id == "w1")
        let looks = mac.pictureCount
        let looked = await waitUntil(3) { mac.pictureCount >= looks + 5 }
        check("it is looked at again and again, and Claude isn't asked while nothing changes", looked && mac.questions.isEmpty,
              otherwise: "\(mac.pictureCount - looks) looks, \(mac.questions.count) questions")

        // Something else shows.
        mac.answers = [.no]
        mac.show(1, in: 11)
        var asked = await waitUntil(1) { mac.questions.count == 1 }
        await snooze(0.3)
        check("once something has changed and holds still, Claude is asked, once", asked && mac.questions.count == 1 && mac.told.isEmpty,
              otherwise: "\(mac.questions.count) questions")
        let question = mac.questions.first
        check("with a picture from when it began, one from now, and what is waited for",
              question?.pictures == 2 && question?.text.contains("this to be true: Download in Safari is done") == true
                  && question?.text.contains("a window of Safari") == true, otherwise: question?.text ?? "none")
        check("what isn't so yet goes on being watched for", mac.center.waits.first?.watch?.checks == 1 && mac.center.troubles.isEmpty)

        // A yes that a second look doesn't bear out.
        mac.answers = [.yes, .no]
        mac.show(2, in: 11)
        asked = await waitUntil(2) { mac.questions.count == 3 }
        await snooze(0.2)
        check("a yes counts only once a second look says the same", asked && mac.told.isEmpty && mac.center.waits.count == 1,
              otherwise: "\(mac.questions.count) questions, \(mac.said)")
        let between = mac.questions.count >= 3 ? mac.questions[2].at - mac.questions[1].at : 0
        check("which comes a moment later", between >= mac.center.timings.confirm, otherwise: String(format: "%.2f s", between))

        mac.answers = [.yes, .yes]
        mac.show(3, in: 11)
        let done = await waitUntil(4) { !mac.told.isEmpty }
        check("then the user is told, once, and it is off the list", done && mac.said == ["happened w1"] && mac.center.waits.isEmpty, otherwise: "\(mac.said)")
        let before = (looks: mac.pictureCount, questions: mac.questions.count)
        await snooze(0.3)
        check("and nothing is looked at any more", mac.pictureCount == before.looks && before.questions == 5, otherwise: "\(mac.pictureCount - before.looks) looks")
        check("nor is Wingsuit kept awake for it", mac.center.awake == .nothing && mac.awake.first == .wingsuit && mac.awake.last == .nothing, otherwise: "\(mac.awake)")

        // Something is in its way: the user hears of that once, and it goes on.
        _ = await mac.watch("Export", then: nil)
        mac.told = []
        mac.answers = [.problem, .problem]
        mac.show(4, in: 11)
        asked = await waitUntil(4) { !mac.told.isEmpty }
        check("if it needs the user, they are told, and it is still watched for", asked && mac.said == ["needs user w2"] && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        mac.answers = [.problem]
        let questions = mac.questions.count
        mac.show(5, in: 11)
        asked = await waitUntil(6) { mac.questions.count > questions }
        await snooze(0.4)
        check("but only once", asked && mac.said == ["needs user w2"], otherwise: "\(mac.said)")
        mac.answers = [.yes, .yes]
        mac.show(0, in: 11)
        asked = await waitUntil(8) { mac.told.count == 2 }
        check("and once it happens after all, they hear of that too", asked && mac.said.last == "happened w2", otherwise: "\(mac.said)")

        // Given up in the middle of a question.
        _ = await mac.watch("Render", then: nil)
        mac.told = []
        mac.answers = [.yes, .yes]
        mac.answerTakes = 3
        mac.show(1, in: 11)
        _ = await waitUntil(2) { mac.isAnswering }
        let stoppedAt = Date()
        let stopped = mac.center.stop("w3")
        let ended = await waitUntil(1) { !mac.isAnswering }
        check("given up while Claude looks, the second Claude ends at once", ended && Date().timeIntervalSince(stoppedAt) < 1.5,
              otherwise: String(format: "after %.1f s", Date().timeIntervalSince(stoppedAt)))
        await snooze(0.3)
        check("and an answer that comes after that changes nothing", stopped?.name == "Render" && mac.told.isEmpty && mac.center.waits.isEmpty
              && mac.center.stop("w3") == nil && mac.center.hold == nil, otherwise: "\(mac.said)")
        mac.answerTakes = 0.02

        // The whole display.
        let shown = mac.capturer.pictureForTesting
        _ = try? mac.center.watch(mac.order("Page", minutes: 5), at: .screen(CGMainDisplayID()), first: nil)
        mac.told = []
        mac.answers = [.no]
        var alone = await waitUntil(3) { mac.answers.isEmpty && mac.questions.last?.text.contains("the whole screen") == true }
        check("without a picture from before, Claude soon has a look, with the one there is", alone && mac.questions.last?.pictures == 1,
              otherwise: "\(mac.questions.last.map { "\($0.pictures) pictures" } ?? "none")")
        mac.answers = [.yes, .yes]
        mac.capturer.pictureForTesting = mac.pictures[2]
        alone = await waitUntil(4) { !mac.told.isEmpty }
        check("a whole display is watched the same way", alone && mac.said == ["happened w4"] && mac.questions.last?.pictures == 2, otherwise: "\(mac.said)")
        // An app is put off limits: a picture of everything from before then may show it.
        _ = try? mac.center.watch(mac.order("Page", minutes: 5), at: .screen(CGMainDisplayID()),
                                  first: PlacePicture(image: mac.pictures[2], size: CGSize(width: 720, height: 450)))
        await snooze(0.1)
        mac.offLimits = ["com.example.vault"]
        mac.answers = [.no, .no]
        let askedSoFar = mac.questions.count
        mac.capturer.pictureForTesting = mac.pictures[3]
        alone = await waitUntil(3) { mac.questions.count == askedSoFar + 1 }
        check("a picture of the whole display from before an app was put off limits isn't sent any more", alone && mac.questions.last?.pictures == 1,
              otherwise: "\(mac.questions.last.map { "\($0.pictures) pictures" } ?? "none")")
        _ = mac.center.stopAll()
        mac.offLimits = []
        mac.capturer.pictureForTesting = shown
    }

    // MARK: Windows that go

    private func testWindowsThatGo() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }

        // Minimized, and back.
        _ = await mac.watch("Download", then: nil)
        mac.change(11) { $0.facts.isOnScreen = false }
        mac.minimized = [11]
        var happened = await waitUntil(3) { !mac.told.isEmpty }
        await snooze(0.4)
        check("the user is told that a minimized window can't be watched, once, and it stays on the list",
              happened && mac.said == ["can't see w1 minimized"] && mac.center.troubles == ["w1": .minimized] && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        check("Claude isn't asked meanwhile", mac.questions.isEmpty)
        mac.answers = [.no]
        mac.minimized = []
        mac.change(11) { $0.facts.isOnScreen = true }
        happened = await waitUntil(3) { mac.center.troubles.isEmpty && !mac.questions.isEmpty }
        check("once the window is back, it goes on, and Claude has a look", happened && mac.said.count == 1, otherwise: "\(mac.said), \(mac.questions.count) questions")
        mac.isHidden = true
        mac.change(11) { $0.facts.isOnScreen = false }
        happened = await waitUntil(3) { mac.told.count == 2 }
        check("the same for an app that is hidden", happened && mac.said.last == "can't see w1 appHidden", otherwise: "\(mac.said)")
        mac.isHidden = false
        mac.change(11) { $0.facts.isOnScreen = true }
        _ = await waitUntil(2) { mac.center.troubles.isEmpty }

        // On another Space, it is watched all the same.
        mac.looker.spaceChanged()
        mac.change(11) { $0.facts.isOnScreen = false }
        var looks = mac.pictureCount
        happened = await waitUntil(2) { mac.pictureCount > looks + 5 }
        check("a window on another Space is still pictured", happened && mac.told.count == 2 && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        mac.looker.spaceChanged()
        mac.change(11) { $0.facts.isOnScreen = true }
        await snooze(0.2)

        // Gone while the user stays where they are: a tab behind another one, or closed, though its app keeps the window.
        let asked = mac.questions.count
        mac.change(11) { $0.facts.isOnScreen = false }
        happened = await waitUntil(3) { mac.told.count == 3 }
        check("one that goes while the user is there isn't given up: it may be a tab behind another one, which they are told", happened
              && mac.said.last == "can't see w1 notShowing" && mac.center.troubles == ["w1": .notShowing] && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        check("Claude isn't asked about what it has seen already", mac.questions.count == asked, otherwise: "\(mac.questions.count - asked) more")
        mac.looker.spaceChanged()
        await snooze(0.3)
        check("nor is it taken to be on another Space once the user goes to one", mac.center.troubles == ["w1": .notShowing] && mac.told.count == 3, otherwise: "\(mac.center.troubles)")
        mac.answers = [.no]
        mac.change(11) { $0.facts.isOnScreen = true }
        happened = await waitUntil(3) { mac.center.troubles.isEmpty && mac.questions.count == asked + 1 }
        check("once it shows again, it goes on, and Claude has a look", happened && mac.told.count == 3, otherwise: "\(mac.said), \(mac.questions.count - asked) questions")

        // Put on another Space by hand, while the user stays.
        mac.change(11) { $0.facts.isOnScreen = false }
        happened = await waitUntil(3) { mac.center.troubles == ["w1": .notShowing] }
        await snooze(0.3)
        mac.show(3, in: 11)
        let isDrawn = await waitUntil(3) { mac.center.troubles.isEmpty }
        check("one that goes on changing is somewhere all the same, and is watched there", happened && isDrawn && mac.told.count == 3, otherwise: "\(mac.said), \(mac.center.troubles)")
        mac.change(11) { $0.facts.isOnScreen = true }
        _ = mac.center.stopAll()
        await settle(mac)

        // It goes just after something in it has changed, before Claude was asked about that.
        mac.told = []
        let pace = mac.center.timings.pace
        (mac.center.timings.pace.shortest, mac.center.timings.pace.busy) = (30, 30)
        _ = await mac.watch("Render", then: nil)
        mac.show(5, in: 11)
        looks = mac.pictureCount
        _ = await waitUntil(2) { mac.pictureCount >= looks + 3 }
        let soFar = mac.questions.count
        mac.answers = [.yes]
        mac.change(11) { $0.facts.isOnScreen = false }
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("what changed just before it went is asked about, with the last picture of it", happened && mac.said == ["happened w2"] && mac.questions.count == soFar + 1
              && mac.questions.last?.text.contains("isn't on the screen any more") == true, otherwise: "\(mac.said), \(mac.questions.last?.text ?? "none")")
        mac.center.timings.pace = pace
        mac.change(11) { $0.facts.isOnScreen = true }
        _ = mac.center.stopAll()

        // Closed for good. Its last look says that it hadn't happened.
        mac.told = []
        _ = await mac.watch("Download", then: nil)
        await snooze(0.2)
        mac.nextListing = mac.windows.filter { $0.id != 11 }
        _ = await waitUntil(2) { mac.nextListing == nil }
        await snooze(0.3)
        check("a window that is missing from the list once isn't taken for closed", mac.told.isEmpty && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        let open = mac.windows
        mac.answers = [.no]
        mac.windows.removeAll { $0.id == 11 }
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("a window that is closed for good ends it, and the user hears what happened", happened && mac.said == ["ended w3 windowClosed"] && mac.center.waits.isEmpty,
              otherwise: "\(mac.said)")
        check("after Claude has seen the last picture of it", mac.questions.last?.text.contains("That window has closed since") == true, otherwise: mac.questions.last?.text ?? "none")

        // Closed because it had happened.
        mac.windows = open
        mac.told = []
        _ = await mac.watch("Installer", then: nil)
        await snooze(0.2)
        mac.answers = [.yes]
        mac.windows.removeAll { $0.id == 11 }
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("a window that closes because it is done counts as that", happened && mac.said == ["happened w4"], otherwise: "\(mac.said)")

        // Its app quits.
        mac.windows = open
        mac.told = []
        _ = await mac.watch("News", then: nil)
        await snooze(0.2)
        mac.answers = [.no]
        mac.windows = []
        mac.isRunning = false
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("so does an app that quits, which the user is told", happened && mac.said == ["ended w5 appQuit"]
              && mac.questions.last?.text.contains("The app has quit since") == true, otherwise: "\(mac.said)")
        mac.windows = open
        mac.isRunning = true

        // Put off limits meanwhile.
        mac.told = []
        _ = await mac.watch("News", then: nil)
        await snooze(0.2)
        let questions = mac.questions.count
        mac.offLimits = ["com.example.safari"]
        looks = mac.pictureCount
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("an app put off limits meanwhile isn't looked at again, nor is Claude asked", happened && mac.said == ["ended w6 offLimits"]
              && mac.pictureCount <= looks + 1 && mac.questions.count == questions, otherwise: "\(mac.said), \(mac.pictureCount - looks) looks")
        mac.offLimits = []

        // macOS gives no picture, then does.
        mac.told = []
        _ = await mac.watch("News", then: nil)
        mac.givesPictures = false
        happened = await waitUntil(3) { !mac.told.isEmpty }
        check("if macOS gives no picture, the user is told that too", happened && mac.said == ["can't see w7 noPicture"], otherwise: "\(mac.said)")
        mac.givesPictures = true
        happened = await waitUntil(2) { mac.center.troubles.isEmpty }
        check("and it goes on once it does", happened && mac.center.waits.count == 1)
    }

    /// The user opens another window of the same app, in front of the one that is watched.
    private func testWindowsInFront() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Build", then: nil)
        mac.windows.append(MadeUpMac.window(13, "Another one", frame: CGRect(x: 120, y: 120, width: 720, height: 450)))
        mac.show(4, in: 13)
        mac.order = [13, 11, 12]
        let looks = mac.pictureCount
        _ = await waitUntil(2) { mac.pictureCount >= looks + 5 }
        check("a window of the same app in front of the one watched is in no picture, and nobody asks about it", mac.lastParts.isEmpty && mac.lastSeen == 11
              && mac.questions.isEmpty, otherwise: "\(mac.lastParts), \(mac.questions.count) questions")
        mac.answers = [.yes, .yes]
        mac.show(2, in: 11)
        let told = await waitUntil(3) { !mac.told.isEmpty }
        check("what happens behind it is noticed", told && mac.said == ["happened w1"], otherwise: "\(mac.said)")
        let chosen = try? await mac.looker.choose(app: "Safari", titled: "Downloads").get()
        check("and a window asked for by its title is the one Claude gets a picture of", chosen?.window.windowID == 11 && mac.lastSeen == 11, otherwise: "\(mac.lastSeen)")
    }

    private func testGoingToAnotherSpace() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Download", then: nil)
        await snooze(0.2)
        // macOS has noted that the window is on the screen. Then the user goes, and Wingsuit hears of that first.
        mac.whileListing = { [unowned mac] in
            mac.looker.spaceChanged()
            mac.change(11) { $0.facts.isOnScreen = false }
        }
        _ = await waitUntil(2) { mac.whileListing == nil }
        await snooze(0.7)
        check("going to another Space just as the windows are listed changes nothing", mac.told.isEmpty && mac.center.troubles.isEmpty && mac.center.waits.count == 1,
              otherwise: "\(mac.said), \(mac.center.troubles)")
        mac.looker.spaceChanged()
        mac.change(11) { $0.facts.isOnScreen = true }
        await snooze(0.2)

        // Two things in one window, looked at in turn, and the news of the other Space comes a moment late.
        _ = await mac.watch("Upload", then: nil)
        mac.looker.untilSure = 1
        await snooze(0.2)
        mac.change(11) { $0.facts.isOnScreen = false }
        await snooze(0.3)
        mac.looker.spaceChanged()
        await snooze(1.2)
        check("nor does it with two things in one window and late news of it", mac.told.isEmpty && mac.center.troubles.isEmpty && mac.center.waits.count == 2,
              otherwise: "\(mac.said), \(mac.center.troubles)")
        mac.looker.untilSure = 0.15
        mac.looker.spaceChanged()
        mac.change(11) { $0.facts.isOnScreen = true }
        await snooze(0.2)
        mac.change(11) { $0.facts.isOnScreen = false }
        _ = await waitUntil(3) { mac.center.troubles.count == 2 }
        _ = mac.center.stop("w1")
        await snooze(0.4)
        check("one of them given up, the other still knows where the window went", mac.center.troubles == ["w2": .notShowing], otherwise: "\(mac.center.troubles)")
    }

    // MARK: Another tab

    private func testShowingSomethingElse() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        // The user goes to another tab of the same window, and is back soon.
        _ = await mac.watch("Render", then: nil)
        mac.answers = [.elsewhere, .elsewhere]
        mac.show(1, in: 11)
        var happened = await waitUntil(4) { mac.center.troubles == ["w1": .showsSomethingElse] }
        check("with another tab in the window, it pauses, once Claude has said so twice", happened && mac.questions.count == 2
              && mac.questions.first?.text.hasSuffix("Reply YES, NO, PROBLEM or ELSEWHERE.") == true, otherwise: "\(mac.questions.count) questions, \(mac.center.troubles)")
        mac.answers = [.no]
        mac.show(0, in: 11)
        happened = await waitUntil(4) { mac.center.troubles.isEmpty }
        check("back soon, it goes on, and nobody was bothered", happened && mac.told.isEmpty && mac.center.waits.count == 1, otherwise: "\(mac.said)")

        // For longer.
        mac.answers = [.elsewhere, .elsewhere]
        mac.show(1, in: 11)
        happened = await waitUntil(5) { !mac.told.isEmpty }
        await snooze(0.3)
        check("there for longer, the user is told, once", happened && mac.said == ["can't see w1 showsSomethingElse"], otherwise: "\(mac.said)")
        let asked = mac.questions.count
        mac.answers = [.elsewhere]
        mac.show(3, in: 11)
        happened = await waitUntil(5) { mac.questions.count > asked }
        await snooze(0.5)
        check("while they go on there, asking once is enough to know", happened && mac.questions.count == asked + 1 && mac.said.count == 1
              && mac.center.troubles == ["w1": .showsSomethingElse], otherwise: "\(mac.questions.count - asked) questions, \(mac.said)")
        mac.answers = [.yes, .yes]
        mac.show(4, in: 11)
        happened = await waitUntil(5) { mac.told.count == 2 }
        check("back there, what has happened meanwhile is noticed", happened && mac.said.last == "happened w1", otherwise: "\(mac.said)")

        // Its time runs out there.
        mac.told = []
        _ = await mac.watch("Answer", then: nil, minutes: 1)
        mac.answers = [.elsewhere, .elsewhere]
        mac.show(1, in: 11)
        _ = await waitUntil(5) { !mac.told.isEmpty }
        mac.answers = [.elsewhere, .elsewhere, .elsewhere]
        await mac.passSlowly(65)
        happened = await waitUntil(3) { mac.center.waits.isEmpty }
        check("at the end, Wingsuit doesn't claim that nothing has happened", happened && mac.said == ["can't see w2 showsSomethingElse", "ended w2 outOfSight"], otherwise: "\(mac.said)")

        // Something on the other tab looks like it.
        mac.told = []
        _ = await mac.watch("Page", then: nil)
        let before = mac.questions.count
        mac.answers = [.yes, .elsewhere, .elsewhere, .elsewhere]
        mac.show(2, in: 11)
        happened = await waitUntil(6) { mac.center.troubles["w3"] != nil }
        check("a yes that turns out to be about another tab isn't believed", happened && !mac.said.contains("happened w3") && mac.questions.count == before + 4,
              otherwise: "\(mac.said), \(mac.questions.count - before) questions")
        _ = mac.center.stopAll()

        // Of the whole screen, everything may be about it.
        mac.told = []
        _ = try? mac.center.watch(mac.order("Anything", minutes: 5), at: .screen(CGMainDisplayID()), first: nil)
        mac.answers = [.elsewhere]
        happened = await waitUntil(3) { mac.answers.isEmpty }
        await snooze(0.3)
        check("the whole screen never shows something else", happened && mac.center.troubles.isEmpty && mac.questions.last?.text.hasSuffix("Reply YES, NO or PROBLEM.") == true
              && mac.center.waits.first?.watch?.checks == 1, otherwise: "\(mac.center.troubles), \(mac.questions.last?.text ?? "none")")
    }

    // MARK: Off limits

    /// An app is put off limits while a picture of it waits for its turn to be asked about.
    private func testPutOffLimitsMeanwhile() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        mac.windows.append(MadeUpMac.window(20, "A letter", pid: 500, bundleID: "com.example.notes"))
        let notes = WatchedPlace.window(WatchedWindow(windowID: 20, processID: 500, bundleID: "com.example.notes", appName: "Notes", title: "A letter"))
        mac.thinksOn = true
        _ = try? mac.center.watch(mac.order("Build"), at: .window(mac.front), first: nil)
        _ = await waitUntil(3) { mac.isAnswering }
        let looks = mac.pictureCount
        _ = try? mac.center.watch(mac.order("Letter"), at: notes, first: nil)
        // It is looked at, closely too, and then its turn doesn't come.
        _ = await waitUntil(3) { mac.pictureCount >= looks + 2 }
        await snooze(1)
        mac.offLimits = ["com.example.notes"]
        mac.thinksOn = false
        let ended = await waitUntil(5) { !mac.told.isEmpty }
        check("a picture that waited for its turn isn't sent once its app is off limits", ended && mac.said == ["ended w2 offLimits"]
              && !mac.questions.contains { $0.text.contains("a window of Notes") }, otherwise: "\(mac.said), \(mac.questions.map(\.text))")
        let screen = WatchedPlace.screen(CGMainDisplayID())
        check("nor one of everything on the screen, unless the app was left out of it already", !mac.looker.maySend(screen, takenWithout: [])
              && mac.looker.maySend(screen, takenWithout: ["com.example.notes", "com.example.vault"]) && mac.looker.maySend(.window(mac.front), takenWithout: []))
    }

    // MARK: Away

    private func testWatchingWhileAway() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Download", then: nil, minutes: 1)
        mac.isAway = true
        await snooze(0.2)
        let looks = mac.pictureCount
        mac.answers = [.yes, .yes]
        mac.show(2, in: 11)
        await snooze(0.5)
        check("while the Mac is locked, nothing is looked at", mac.pictureCount == looks && mac.questions.isEmpty && mac.told.isEmpty, otherwise: "\(mac.pictureCount - looks) looks")
        // It ran out in the meantime.
        mac.pass(90)
        await snooze(0.2)
        check("nor does it end then", mac.told.isEmpty && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        mac.isAway = false
        let done = await waitUntil(3) { !mac.told.isEmpty }
        check("back at the Mac, the user hears that it has happened, although its time ran out", done && mac.said == ["happened w1"], otherwise: "\(mac.said)")

        // Asleep without being locked: nothing said that the user was away.
        mac.told = []
        _ = await mac.watch("Upload", then: nil, minutes: 1)
        await snooze(0.2)
        mac.answers = [.no]
        mac.pass(4000)
        await snooze(0.5)
        check("a Mac that was asleep looks a little longer too, before it gives up", mac.told.isEmpty && mac.center.waits.count == 1, otherwise: "\(mac.said)")
        _ = mac.center.stopAll()

        // Locked between the two looks.
        mac.told = []
        mac.questions = []
        _ = await mac.watch("Render", then: nil)
        mac.answers = [.yes, .yes, .yes]
        mac.show(4, in: 11)
        _ = await waitUntil(2) { mac.questions.count == 1 }
        mac.isAway = true
        await snooze(0.5)
        check("locked between the two looks, nothing is said yet", mac.told.isEmpty && mac.questions.count == 1, otherwise: "\(mac.said), \(mac.questions.count) questions")
        mac.isAway = false
        let later = await waitUntil(4) { !mac.told.isEmpty }
        check("afterwards Claude looks twice again", later && mac.said == ["happened w3"] && mac.questions.count == 3, otherwise: "\(mac.said), \(mac.questions.count) questions")

        // Asleep in the middle of a look, long past the end.
        mac.told = []
        mac.answers = [.no, .no]
        _ = await mac.watch("Print", then: nil, minutes: 1)
        await snooze(0.2)
        mac.whileLooking = { [weak mac] in mac?.pass(4000) }
        let slept = await waitUntil(2) { mac.whileLooking == nil }
        await snooze(0.5)
        check("a Mac that fell asleep in the middle of a look looks a little longer as well", slept && mac.told.isEmpty && mac.center.waits.count == 1, otherwise: "\(mac.said)")
    }

    private func testWatchingEnds() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Answer", then: "open it", minutes: 1)
        mac.answers = [.no]
        await snooze(0.2)
        await mac.passSlowly(65)
        var done = await waitUntil(3) { !mac.told.isEmpty }
        check("when its time is over, Claude has a last look, and the user is told that Wingsuit has stopped",
              done && mac.said == ["ended w1 timeUp"] && mac.questions.count == 1 && mac.center.waits.isEmpty && mac.wentOn.isEmpty, otherwise: "\(mac.said), \(mac.questions.count) questions")

        // Its time runs out while its window is minimized.
        mac.told = []
        mac.minimized = [11]
        mac.change(11) { $0.facts.isOnScreen = false }
        let questions = mac.questions.count
        _ = try? mac.center.watch(mac.order("Upload", minutes: 1), at: .window(mac.front), first: nil)
        _ = await waitUntil(2) { !mac.told.isEmpty }
        await mac.passSlowly(65)
        done = await waitUntil(2) { mac.center.waits.isEmpty }
        check("if it couldn't be seen at the end, Wingsuit says that, rather than that nothing happened",
              done && mac.said == ["can't see w2 minimized", "ended w2 outOfSight"] && mac.questions.count == questions, otherwise: "\(mac.said)")
        mac.minimized = []
        mac.change(11) { $0.facts.isOnScreen = true }

        // Never asked about more than so many times.
        mac.told = []
        var worn = Wait(id: "w7", name: "Film", say: "It’s over.", since: Date(), kind: .watch(Watch(condition: "It is over", place: .window(mac.watched), until: Date().addingTimeInterval(600), minutes: 10)))
        worn.watch?.checks = WatchPace.mostChecks - 1
        try? WaitList(waits: [worn]).encoded().write(to: mac.file)
        let center = mac.anotherCenter()
        _ = center.resume()
        mac.answers = [.no, .no]
        done = await waitUntil(3) { !mac.told.isEmpty }
        check("after \(WatchPace.mostChecks) looks, the most there are for one thing, it ends too", done && mac.said == ["ended w7 tooManyChecks"], otherwise: "\(mac.said)")
    }

    // MARK: Claude out of reach

    private func testClaudeOutOfReach() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Download", then: nil)
        _ = await mac.watch("Render", then: nil)

        // The plan is used up.
        mac.answers = [.failed(.usageLimit)]
        mac.show(1, in: 11)
        var happened = await waitUntil(3) { mac.center.hold == .usageLimit }
        await snooze(0.4)
        check("with the plan used up, everything watched for pauses, and the user is told once", happened && mac.said == ["on hold usageLimit: Download, Render"]
              && mac.questions.count == 1, otherwise: "\(mac.said), \(mac.questions.count) questions")
        check("a check that failed doesn't count", mac.center.waits.allSatisfy { $0.watch?.checks == 0 })
        mac.answers = [.no, .no]
        mac.pass(mac.center.timings.usageRetry + 1)
        happened = await waitUntil(3) { mac.center.hold == nil && mac.questions.count >= 2 }
        check("some time later Claude is asked again, and it goes on without another word", happened && mac.said.count == 1, otherwise: "\(mac.said)")

        // No connection: once is nothing to speak of, and it takes a while until the user is told.
        _ = await waitUntil(2) { mac.questions.count >= 3 }
        await snooze(0.2)
        mac.told = []
        mac.questions = []
        mac.answers = [.failed(.offline)]
        mac.show(3, in: 11)
        _ = await waitUntil(3) { mac.questions.count == 1 }
        await snooze(0.1)
        check("one failure alone is nothing to speak of", mac.center.hold == nil && mac.told.isEmpty)
        mac.answers = Array(repeating: .failed(.offline), count: 20)
        happened = await waitUntil(4) { mac.center.hold == .unreachable }
        let tries = mac.questions.count
        await snooze(0.5)
        check("without a connection it pauses quietly, and tries now and then", happened && mac.told.isEmpty && mac.questions.count - tries <= 3,
              otherwise: "\(mac.said), \(mac.questions.count - tries) more tries")
        mac.pass(mac.center.timings.untilUnreachable + 1)
        happened = await waitUntil(3) { !mac.told.isEmpty }
        await snooze(0.3)
        check("if that lasts, the user hears of it, once", happened && mac.said == ["on hold unreachable: Download, Render"], otherwise: "\(mac.said)")
        mac.answers = [.no, .no, .no]
        mac.pass(400)
        happened = await waitUntil(3) { mac.center.hold == nil }
        check("and once Claude answers again, it goes on", happened)
        await settle(mac)

        // Signed out, as Wingsuit knows without asking.
        mac.told = []
        mac.lacks = .signedOut
        happened = await waitUntil(2) { !mac.told.isEmpty }
        let questions = mac.questions.count
        await snooze(0.3)
        check("signed out of Claude, it pauses and says so once, and asks nothing", happened && mac.said == ["on hold signedOut: Download, Render"]
              && mac.questions.count == questions, otherwise: "\(mac.said)")
        happened = await waitUntil(3) { mac.timesRefreshed >= 2 }
        check("now and then it is looked whether that has been put right", happened, otherwise: "\(mac.timesRefreshed) times")
        mac.answers = [.no, .no]
        mac.lacks = nil
        happened = await waitUntil(2) { mac.center.hold == nil && mac.questions.count > questions }
        check("signed in again, it goes on at once", happened, otherwise: "\(mac.questions.count - questions) questions")

        // Claude Code says nothing of it when the user signs in in their own Terminal: only an answer shows that it works.
        await settle(mac)
        mac.told = []
        mac.isRejected = true
        _ = await waitUntil(2) { !mac.told.isEmpty }
        let signedOut = mac.questions.count
        mac.answers = [.failed(.signedOut)]
        mac.pass(mac.center.timings.usageRetry + 1)
        happened = await waitUntil(3) { mac.questions.count == signedOut + 1 }
        await snooze(0.4)
        check("some time later Claude is asked all the same, once, and nothing more is said if that is turned away", happened && mac.questions.count == signedOut + 1
              && mac.said == ["on hold signedOut: Download, Render"] && mac.center.hold == .signedOut, otherwise: "\(mac.questions.count - signedOut) questions, \(mac.said)")
        mac.answers = [.no, .no, .no]
        mac.pass(mac.center.timings.usageRetry + 1)
        happened = await waitUntil(3) { !mac.isRejected && mac.center.hold == nil }
        check("an answer shows that the sign-in works again, and it goes on by itself", happened && mac.said.count == 1, otherwise: "\(mac.said)")

        // Turned away once, as may happen while Claude Code renews its sign-in.
        mac.answers = []
        await settle(mac)
        mac.told = []
        mac.questions = []
        let rejected = mac.timesRejected
        mac.answers = [.failed(.signedOut), .no, .no]
        mac.show(4, in: 11)
        happened = await waitUntil(4) { mac.answers.isEmpty }
        await settle(mac)
        check("one check that is turned away doesn't count as signed out", happened && mac.timesRejected == rejected && mac.told.isEmpty && mac.center.hold == nil, otherwise: "\(mac.said)")
        mac.answers = [.failed(.signedOut), .failed(.signedOut)]
        mac.show(2, in: 11)
        happened = await waitUntil(4) { mac.center.hold == .signedOut }
        check("two in a row do", happened && mac.timesRejected == rejected + 1 && mac.said == ["on hold signedOut: Download, Render"], otherwise: "\(mac.said)")
        mac.isRejected = false
        _ = await waitUntil(3) { mac.center.hold == nil }
        await settle(mac)

        // Claude Code isn't found yet as Wingsuit opens: nothing to tell anybody about.
        mac.told = []
        mac.lacks = .notSetUp
        await snooze(0.4)
        check("something that is missing for a moment is not talked about", mac.told.isEmpty && mac.center.hold == .notSetUp, otherwise: "\(mac.said)")
        mac.lacks = nil
        _ = await waitUntil(2) { mac.center.hold == nil }

        // The quick model isn't offered: the chosen one takes over at once.
        mac.questions = []
        mac.answers = [.failed(.model), .no]
        mac.show(5, in: 11)
        happened = await waitUntil(3) { mac.questions.count >= 2 }
        check("if the quick model can't be used, Claude is asked again with the user's own", happened && mac.center.hold == nil && mac.told.isEmpty, otherwise: "\(mac.said)")
        // Claude won't look at this picture: the next one may do.
        _ = await waitUntil(3) { !mac.isAnswering && mac.answers.isEmpty }
        mac.answers = [.failed(.refused)]
        mac.show(0, in: 11)
        _ = await waitUntil(4) { mac.answers.isEmpty }
        await snooze(0.1)
        check("a picture Claude won't look at holds nothing up", mac.center.hold == nil && mac.told.isEmpty && mac.center.waits.count == 2, otherwise: "\(mac.said)")
    }

    private func testSeveralAtOnce() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        for number in 1...5 { _ = await mac.watch("Thing \(number)", then: nil) }
        var refusal = ""
        do {
            _ = try mac.center.watch(mac.order("One more", minutes: 5), at: .window(mac.watched), first: nil)
        } catch {
            refusal = "\(error)"
        }
        check("five things are watched for at once, and no more", mac.center.waits.count == 5 && refusal.contains("already watches for 5"), otherwise: refusal)
        mac.answers = Array(repeating: .yes, count: 10)
        mac.answerTakes = 0.05
        mac.show(3, in: 11)
        let done = await waitUntil(8) { mac.told.count == 5 }
        check("all of them can happen at the same time", done && Set(mac.said) == Set((1...5).map { "happened w\($0)" }) && mac.center.waits.isEmpty, otherwise: "\(mac.said)")
        check("and Claude is asked one question at a time", mac.mostAtOnce == 1 && mac.questions.count == 10, otherwise: "\(mac.mostAtOnce) at once, \(mac.questions.count) in all")
    }

    // MARK: Timers

    private func testTimersRing() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        let center = mac.center
        let started = Date()
        _ = try? center.setTimer(mac.timer(0.5, "Short"))
        _ = try? center.setTimer(mac.timer(1800, "Long"))
        check("a timer within the hour keeps the Mac awake", center.awake == .mac, otherwise: "\(center.awake)")
        var rang = await waitUntil(2) { !mac.told.isEmpty }
        let took = Date().timeIntervalSince(started)
        check("a timer rings on time", rang && mac.said == ["happened w1"] && took >= 0.5 && took < 1.2, otherwise: String(format: "%.2f s, \(mac.said)", took))
        check("by itself: Claude isn't asked anything", mac.questions.isEmpty)

        // The Mac's clock is put an hour forward: half an hour is still half an hour.
        let due = center.waits.first?.countdown?.due ?? .distantPast
        mac.clockIsOffBy = 3600
        await snooze(1.4)
        let moved = center.waits.first?.countdown?.due.timeIntervalSince(due) ?? 0
        check("a change of the Mac's clock doesn't make it ring, only its time is another", mac.told.count == 1 && abs(moved - 3600) < 3, otherwise: "moved by \(moved)")
        _ = center.stop("w2")
        // One at a time of day goes by the clock.
        _ = try? center.setTimer(mac.timer(at: center.now().addingTimeInterval(1800), "At a time"))
        mac.clockIsOffBy = 5401
        rang = await waitUntil(2) { mac.told.count == 2 }
        check("one at a time of day rings when the clock says so", rang && mac.said.last == "happened w3", otherwise: "\(mac.said)")

        // The Mac was asleep.
        mac.told = []
        _ = try? center.setTimer(mac.timer(600, "Oven"))
        mac.pass(3000)
        rang = await waitUntil(2) { !mac.told.isEmpty }
        check("one that came due while the Mac was asleep rings once it wakes, and says so", rang && mac.said == ["happened w4, late: asleep"], otherwise: "\(mac.said)")

        // For its own upkeep, macOS has a sleeping Mac up now and then, for some seconds and in the dark.
        mac.told = []
        mac.isAway = true
        mac.isAsleep = true
        _ = try? center.setTimer(mac.timer(600, "Dentist", then: "call them"))
        mac.pass(700)
        await snooze(2.2)
        check("while the Mac sleeps, one that is due doesn't ring for nobody to hear", mac.told.isEmpty && center.waits.count == 1 && center.awake == .wingsuit,
              otherwise: "\(mac.said), \(center.awake)")
        mac.pass(3000)
        mac.isAsleep = false
        rang = await waitUntil(2) { !mac.told.isEmpty }
        check("it rings once the Mac is awake, locked or not, and what was to come next is left to the user", rang && mac.said == ["happened w5, late: asleep"] && center.waits.isEmpty,
              otherwise: "\(mac.said)")
        mac.isAway = false

        // Locked: a timer rings all the same.
        mac.told = []
        mac.isAway = true
        _ = try? center.setTimer(mac.timer(0.2, "Locked"))
        rang = await waitUntil(2) { !mac.told.isEmpty }
        check("a timer rings while the Mac is locked too", rang)
        mac.isAway = false

        // Far away, it only keeps Wingsuit on time.
        _ = try? center.setTimer(mac.timer(20_000, "Later"))
        check("a timer hours away doesn't keep the Mac awake", center.awake == .wingsuit, otherwise: "\(center.awake)")
        mac.pass(17_000)
        rang = await waitUntil(3) { center.awake == .mac }
        check("until its hour comes", rang, otherwise: "\(center.awake)")
        check("Wingsuit doesn't close for an update just before a timer rings, but does otherwise", center.canCloseForAMoment, otherwise: "\(center.waits)")
        _ = try? center.setTimer(mac.timer(100, "Soon"))
        check("not with one a minute or two away", !center.canCloseForAMoment)
        _ = center.stopAll()
        check("given up, nothing is left to ring", center.waits.isEmpty && center.awake == .nothing && center.canCloseForAMoment)
        for number in 0..<5 { _ = try? center.setTimer(mac.timer(500, "\(number)")) }
        check("five timers run at once, and no more", (try? center.setTimer(mac.timer(500, "One more"))) == nil && center.waits.count == 5, otherwise: "\(center.waits.count)")
    }

    // MARK: Going on

    private func testGoingOnAfterwards() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        let center = mac.center
        center.timings.patience = 20
        mac.isBusy = true
        _ = try? center.setTimer(mac.timer(0.1, "First", then: "open one"))
        _ = try? center.setTimer(mac.timer(0.3, "Second", then: "open two"))
        _ = await waitUntil(2) { mac.told.count == 2 }
        await snooze(0.2)
        check("while Claude is busy, what comes next waits its turn", mac.wentOn.isEmpty && center.waits.map(\.name) == ["First", "Second"]
              && center.waits.allSatisfy { $0.happenedAt != nil } && !center.canCloseForAMoment, otherwise: "\(mac.wentOn)")
        mac.hands.sinceKey = 3
        mac.isBusy = false
        await snooze(0.8)
        check("and until the user's hands rest, which a pause for thought isn't", mac.wentOn.isEmpty)
        mac.hands = .away
        var went = await waitUntil(2) { mac.wentOn.count == 2 }
        check("then they start, one after the other, in order", went && mac.wentOn == ["open one", "open two"] && center.waits.isEmpty && mac.told.count == 2, otherwise: "\(mac.wentOn), \(mac.said)")

        // Someone who never stops typing.
        center.timings.patience = 0.6
        mac.wentOn = []
        mac.told = []
        mac.hands.sinceKey = 0
        _ = try? center.setTimer(mac.timer(0.1, "Third", then: "open three"))
        went = await waitUntil(3) { mac.told.count == 2 }
        mac.hands = .away
        await snooze(0.3)
        check("to someone who goes on typing, it is left after a while", went && mac.said == ["happened w3, goes on", "left w3 handsBusy"] && mac.wentOn.isEmpty && center.waits.isEmpty,
              otherwise: "\(mac.said), \(mac.wentOn)")

        mac.told = []
        _ = try? center.setTimer(mac.timer(0.1, "Fourth", then: "open four"))
        _ = await waitUntil(2) { !mac.told.isEmpty }
        let toldAt = ProcessInfo.processInfo.systemUptime
        went = await waitUntil(3) { !mac.wentOn.isEmpty }
        let between = ProcessInfo.processInfo.systemUptime - toldAt
        check("the user hears of it a moment before Claude starts", went && between >= center.timings.notice - 0.05, otherwise: String(format: "%.2f s", between))

        // Locked for a while.
        mac.wentOn = []
        mac.told = []
        mac.isAway = true
        _ = try? center.setTimer(mac.timer(0.1, "Fifth", then: "open five"))
        _ = await waitUntil(2) { !mac.told.isEmpty }
        await snooze(0.3)
        check("nothing starts while the Mac is locked", mac.wentOn.isEmpty && center.waits.count == 1)
        check("and the Mac may go to sleep meanwhile", center.awake == .wingsuit, otherwise: "\(center.awake)")
        mac.pass(120)
        mac.isAway = false
        went = await waitUntil(2) { !mac.wentOn.isEmpty }
        check("two minutes later, it still does, once the user has heard of it again", went && mac.said == ["happened w5, goes on", "goes on now w5"], otherwise: "\(mac.said)")
        mac.wentOn = []
        mac.told = []
        mac.isAway = true
        for name in ["Sixth", "Seventh"] { _ = try? center.setTimer(mac.timer(0.1, name, then: "open \(name)")) }
        _ = await waitUntil(2) { mac.told.count == 2 }
        mac.pass(center.timings.tooLate + 5)
        mac.isAway = false
        went = await waitUntil(2) { mac.told.count == 4 }
        await snooze(0.3)
        check("after a long absence, none of it starts by itself any more: the user is asked to say so again", went && mac.wentOn.isEmpty && center.waits.isEmpty
              && mac.said.suffix(2) == ["left w6 tooLate", "left w7 tooLate"], otherwise: "\(mac.said), \(mac.wentOn)")

        // Given up while it waits for its turn.
        mac.mayGoOn = false
        _ = try? center.setTimer(mac.timer(0.1, "Eighth", then: "open eight"))
        _ = await waitUntil(2) { center.waits.first?.happenedAt != nil }
        _ = center.stop("w8")
        mac.mayGoOn = true
        await snooze(0.3)
        check("given up before its turn, it doesn't start", mac.wentOn.isEmpty && center.waits.isEmpty)

        // Overdue by hours: rung late, and not gone on with.
        mac.told = []
        _ = try? center.setTimer(mac.timer(600, "Ninth", then: "open nine"))
        mac.pass(8000)
        _ = await waitUntil(2) { !mac.told.isEmpty }
        await snooze(0.2)
        check("one that rings hours late doesn't go on by itself", mac.said == ["happened w9, late: asleep"] && mac.wentOn.isEmpty && center.waits.isEmpty, otherwise: "\(mac.said)")
    }

    /// Something other than the user's absence keeps Claude from going on.
    private func testWhatIsInTheWay() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        let center = mac.center
        // A step on the screen, say, for a few minutes.
        mac.mayGoOn = false
        _ = try? center.setTimer(mac.timer(0.1, "First", then: "open one"))
        _ = await waitUntil(2) { mac.told.count == 1 }
        mac.pass(180)
        await snooze(0.2)
        mac.mayGoOn = true
        let freeAt = ProcessInfo.processInfo.systemUptime
        var went = await waitUntil(3) { !mac.wentOn.isEmpty }
        let between = ProcessInfo.processInfo.systemUptime - freeAt
        check("what the user heard minutes ago, they hear again just before Claude starts", went && mac.said == ["happened w1, goes on", "goes on now w1"]
              && between >= center.timings.notice - 0.05, otherwise: String(format: "%.2f s, \(mac.said)", between))

        // For longer, with the user there all along.
        mac.wentOn = []
        mac.told = []
        mac.mayGoOn = false
        _ = try? center.setTimer(mac.timer(0.1, "Second", then: "open two"))
        _ = await waitUntil(2) { mac.told.count == 1 }
        for _ in 0..<12 {
            mac.pass(60)
            await snooze(0.06)
        }
        went = await waitUntil(2) { mac.told.count == 2 }
        mac.mayGoOn = true
        await snooze(0.5)
        check("after ten minutes it is left to them, although they never went away", went && mac.said.last == "left w2 tooLate" && mac.wentOn.isEmpty, otherwise: "\(mac.said), \(mac.wentOn)")

        // A request of their own that takes as long.
        mac.told = []
        mac.isBusy = true
        _ = try? center.setTimer(mac.timer(0.1, "Third", then: "open three"))
        _ = await waitUntil(2) { mac.told.count == 1 }
        for _ in 0..<12 {
            mac.pass(60)
            await snooze(0.06)
        }
        let waited = mac.told.count == 1 && center.waits.count == 1
        mac.isBusy = false
        went = await waitUntil(3) { mac.wentOn == ["open three"] }
        check("a request of their own may take as long as it likes: it goes on afterwards", waited && went && mac.said.last == "goes on now w3", otherwise: "\(mac.said), \(mac.wentOn)")
    }

    // MARK: The chips

    private func testChipsGoOn() {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let window = WatchedWindow(windowID: 1, processID: 1, bundleID: "com.example", appName: "Safari", title: "")
        let waits = [Wait(id: "w1", name: "a", say: "", since: now.addingTimeInterval(-90),
                          kind: .watch(Watch(condition: "x", place: .window(window), until: now.addingTimeInterval(3600), minutes: 60))),
                     Wait(id: "w2", name: "b", say: "", since: now, kind: .timer(Countdown(due: now.addingTimeInterval(7200), seconds: 7200)))]
        func times(isInSight: Bool, _ waits: [Wait]) -> [Double] {
            ChipsSchedule(waits: waits, isInSight: isInSight).entries(from: now, mode: .normal).prefix(4).map { $0.timeIntervalSince(now).rounded() }
        }
        check("with the chat closed, the chips aren't drawn again and again", times(isInSight: false, waits) == [0], otherwise: "\(times(isInSight: false, waits))")
        check("open, they are when one of them says something else", times(isInSight: true, waits) == [0, 1, 30, 61], otherwise: "\(times(isInSight: true, waits))")
        check("and every second for a timer in its last hour", times(isInSight: true, [Wait(id: "w3", name: "c", say: "", since: now, kind: .timer(Countdown(due: now.addingTimeInterval(600), seconds: 600)))]) == [0, 1, 2, 3])
    }

    // MARK: Keeping it

    private func testWaitingIsKept() async {
        guard let mac = madeUpMac() else { return }
        defer { mac.goAway() }
        _ = await mac.watch("Download", then: "open it", minutes: 30)
        _ = try? mac.center.setTimer(mac.timer(300, "Oven"))
        _ = try? mac.center.setTimer(mac.timer(0.6, "Tea"))
        _ = try? mac.center.setTimer(mac.timer(0.6, "Soon", then: "open soon"))
        let permissions = (try? FileManager.default.attributesOfItem(atPath: mac.file.path))?[.posixPermissions] as? Int
        let text = (try? String(contentsOf: mac.file, encoding: .utf8)) ?? ""
        check("what is waited for is kept in a file only the user can read, without pictures", permissions == 0o600 && text.contains("Download") && text.count < 4000,
              otherwise: "\(permissions ?? 0), \(text.count) characters")
        let timers = mac.center.shutDown(handsOver: true)
        check("as Wingsuit quits, macOS gets the timers to ring", timers.map(\.name) == ["Oven", "Tea", "Soon"], otherwise: "\(timers.map(\.name))")
        check("and nothing is asked any more", mac.stoppedAsking == 1 && mac.center.shutDown(handsOver: true).isEmpty)
        let looks = mac.pictureCount
        await snooze(1)
        check("closed, nothing goes on", mac.told.isEmpty && mac.pictureCount == looks, otherwise: "\(mac.said)")

        // Opened again a moment later, as after an update.
        var center = mac.anotherCenter()
        var stillToRing = center.resume()
        check("opened again, Wingsuit takes back the timers that are still to ring", stillToRing.map(\.name) == ["Oven"], otherwise: "\(stillToRing.map(\.name))")
        check("what macOS rang in the meantime is only noted in the chat", mac.said == ["happened w3, quietly", "happened w4, goes on, quietly"], otherwise: "\(mac.said)")
        var went = await waitUntil(2) { mac.wentOn == ["open soon"] }
        check("and what was to come next starts, as it is hardly late, once the user has been told", went && mac.said.last == "goes on now w4", otherwise: "\(mac.wentOn), \(mac.said)")
        check("the rest is waited for as before", center.waits.map(\.name) == ["Download", "Oven"], otherwise: "\(center.waits.map(\.name))")
        mac.answers = [.no]
        went = await waitUntil(3) { !mac.questions.isEmpty }
        check("without the picture from before, Claude has a look with the one there is", went && mac.questions.first?.pictures == 1, otherwise: "\(mac.questions.count)")
        mac.answers = [.yes, .yes]
        mac.show(4, in: 11)
        went = await waitUntil(4) { mac.wentOn.count == 2 }
        check("and once it happens, it goes on as was asked", went && mac.wentOn.last == "open it", otherwise: "\(mac.said), \(mac.wentOn)")

        // Not handed over, as without permission for notifications; and closed for a long time.
        mac.told = []
        mac.wentOn = []
        _ = try? center.setTimer(mac.timer(400, "Call", then: "open Messages"))
        _ = await mac.watch("Page", then: nil, minutes: 5, with: center)
        check("without notifications, macOS gets nothing to ring", center.shutDown(handsOver: false).isEmpty)
        mac.pass(4000)
        center = mac.anotherCenter()
        stillToRing = center.resume()
        check("closed for an hour, what came due is told late, and doesn't go on by itself",
              stillToRing.isEmpty && Set(mac.said) == ["happened w2, late: closed", "happened w5, late: closed", "ended w6 wingsuitClosed"]
                  && center.waits.isEmpty, otherwise: "\(mac.said)")
        check("with nothing left to wait for, no file is left", !FileManager.default.fileExists(atPath: mac.file.path))

        // A file that can't be read.
        try? Data("nonsense".utf8).write(to: mac.file)
        center = mac.anotherCenter()
        check("a file that can't be read is let go of", center.resume().isEmpty && center.waits.isEmpty && !FileManager.default.fileExists(atPath: mac.file.path))
    }
}

/// A Mac that is made up: two windows of Safari, clocks that can be put forward, and a second Claude that answers as
/// it is told. It writes down what the user would have been told, and what would have gone on.
@MainActor
private final class MadeUpMac {
    let pictures: [CGImage]
    /// The same, taken closely.
    let closePictures: [CGImage]
    let file: URL
    let capturer = ScreenCapturer()
    let looker: PlaceLooker
    private(set) var center: WaitingCenter
    private var centers: [WaitingCenter] = []

    // The windows.
    var windows: [AppWindow]
    var order: [UInt32] = [11, 12]
    private var shows: [UInt32: Int] = [:]
    var minimized: Set<UInt32> = []
    /// The windows that Accessibility says are sheets.
    var sheets: Set<UInt32> = []
    var isHidden = false
    var isRunning = true
    var isAllowed = true
    var givesPictures = true
    var offLimits: [String] = []
    /// Called once, between macOS noting which windows are on the screen and Wingsuit hearing of it.
    var whileListing: (() -> Void)?
    /// Happens once, while the next picture is taken.
    var whileLooking: (() -> Void)?
    /// What macOS lists the next time, and only then.
    var nextListing: [AppWindow]?
    private(set) var pictureCount = 0
    /// The windows drawn with the one watched in the last picture, and which one is to be seen in it then: the front one.
    private(set) var lastParts: [UInt32] = []
    private(set) var lastSeen: UInt32 = 0

    // The user, and the clocks.
    var isAway = false
    var isAsleep = false
    var hands = Hands.away
    var isBusy = false
    var mayGoOn = true
    var lacks: WaitHold?
    /// Claude has turned the sign-in away, and hasn't answered since.
    var isRejected = false
    /// How often Wingsuit has looked at its setup again, and told it that the sign-in is turned away.
    private(set) var timesRefreshed = 0
    private(set) var timesRejected = 0
    /// Seconds the clocks have been put forward, as if the Mac had slept.
    private var passed = 0.0
    /// How much the Mac's own clock is off, as after it was changed.
    var clockIsOffBy = 0.0

    // The second Claude.
    var answers: [WatchVerdict] = []
    var answerTakes = 0.02
    /// It gives no answer until this is over.
    var thinksOn = false
    var questions: [(text: String, pictures: Int, at: Double)] = []
    private(set) var isAnswering = false
    private(set) var mostAtOnce = 0
    private var atOnce = 0
    private(set) var stoppedAsking = 0

    // What came of it.
    var told: [(news: WaitNews, quietly: Bool)] = []
    var wentOn: [String] = []
    private(set) var awake: [WaitingCenter.Awake] = []

    static func window(_ id: UInt32, _ title: String, pid: Int32 = 400, bundleID: String = "com.example.safari",
                       frame: CGRect = CGRect(x: 100, y: 100, width: 720, height: 450)) -> AppWindow {
        AppWindow(facts: WindowFacts(windowID: id, bundleID: bundleID, appName: bundleID.hasSuffix("notes") ? "Notes" : "Safari", processID: pid,
                                     frame: frame, layer: 0, isOnScreen: true), title: title)
    }

    init(pictures: [CGImage], close: [CGImage], file: URL) {
        self.pictures = pictures
        closePictures = close
        self.file = file
        windows = [Self.window(11, "Downloads"), Self.window(12, "News")]
        looker = PlaceLooker(capturer: capturer)
        center = WaitingCenter(file: { file })
        capturer.pictureForTesting = pictures[0]
        capturer.offLimitsApps = { [weak self] in self?.offLimits ?? [] }
        looker.source = WindowSource(
            windows: { [self] in
                guard isAllowed else { throw CaptureError.notPermitted }
                let now = nextListing ?? windows
                nextListing = nil
                if let whileListing {
                    self.whileListing = nil
                    whileListing()
                }
                return now
            },
            order: { [self] in order },
            isRunning: { [self] _ in isRunning },
            isHidden: { [self] _ in isHidden },
            isMinimized: { [self] in minimized.contains($0.id) },
            isSheet: { [self] window, _ in sheets.contains(window.id) },
            picture: { [self] window, parts, closely in
                pictureCount += 1
                lastParts = parts.map(\.id)
                if let whileLooking {
                    self.whileLooking = nil
                    whileLooking()
                }
                guard givesPictures else { throw CaptureError.failed("no picture") }
                // As macOS draws them: what is in front hides what is behind it.
                lastSeen = order.first { id in id == window.id || parts.contains { $0.id == id } } ?? window.id
                return (closely ? closePictures : self.pictures)[shows[lastSeen] ?? 0]
            })
        looker.steady = { [self] in steady }
        looker.untilSure = 0.15
        wire(center)
        _ = center.resume()
    }

    /// Wingsuit opened again: another centre, with the same file and the same Mac.
    func anotherCenter() -> WaitingCenter {
        center = WaitingCenter(file: { [file] in file })
        wire(center)
        return center
    }

    private func wire(_ center: WaitingCenter) {
        centers.append(center)
        center.timings = Self.quick
        center.looker = looker
        center.isAway = { [self] in isAway }
        center.isAsleep = { [self] in isAsleep }
        center.lacks = { [self] in lacks ?? (isRejected ? .signedOut : nil) }
        center.refreshSetup = { [self] in timesRefreshed += 1 }
        center.signInRejected = { [self] _ in
            timesRejected += 1
            isRejected = true
        }
        center.signInWorks = { [self] in isRejected = false }
        center.isBusy = { [self] in isBusy }
        center.mayGoOn = { [self] in mayGoOn && !isBusy }
        center.hands = { [self] in hands }
        center.now = { [self] in Date().addingTimeInterval(passed + clockIsOffBy) }
        center.steady = { [self] in steady }
        center.stayAwake = { [self] in awake.append($0) }
        center.goOn = { [self] in wentOn.append($0.then ?? "") }
        center.tell = { [self] in told.append(($0, $1)) }
        center.stopAsking = { [self] in stoppedAsking += 1 }
        center.ask = { [weak self] text, pictures in await self?.answer(text, pictures) ?? .failed(.other) }
    }

    /// Everything a few dozen times as quick as in the app.
    private static var quick: WaitingCenter.Timings {
        var timings = WaitingCenter.Timings()
        timings.pace = WatchPace.Timings(look: 0.06, lookLater: 0.06, settle: 0.03, shortest: 0.12, rest: 0.3, calm: 0.2, unrest: 0.3, busy: 0.5, quiet: 900)
        timings.sight = WatchSight.Timings(untilSaid: 0.2, untilSaidElsewhere: 0.5)
        timings.confirm = 0.15
        // Not to be taken for sleep on a busy Mac: `passSlowly` puts five seconds in a tenth of one.
        timings.asleep = 40
        timings.untilNotSetUp = 5
        timings.setupRefresh = 0.3
        timings.retries = [0.1, 0.3, 0.6, 1]
        timings.notice = 0.3
        timings.patience = 0.6
        timings.poll = 0.04
        return timings
    }

    private var steady: Double { ProcessInfo.processInfo.systemUptime + passed }

    /// Time goes by, all at once, as while the Mac sleeps.
    func pass(_ seconds: Double) {
        passed += seconds
    }

    /// Time goes by as usual, only quicker: in steps that nobody takes for sleep.
    func passSlowly(_ seconds: Double) async {
        for _ in 0..<Int((seconds / 5).rounded(.up)) {
            passed += 5
            await snooze(0.1)
        }
    }

    func show(_ picture: Int, in window: UInt32) {
        shows[window] = picture
    }

    func change(_ id: UInt32, _ change: (inout AppWindow) -> Void) {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return }
        change(&windows[index])
    }

    var watched: WatchedWindow { WatchedWindow(windowID: 12, processID: 400, bundleID: "com.example.safari", appName: "Safari", title: "News") }
    var front: WatchedWindow { WatchedWindow(windowID: 11, processID: 400, bundleID: "com.example.safari", appName: "Safari", title: "Downloads") }

    func order(_ name: String, then: String? = nil, minutes: Int = 60) -> WatchOrder {
        var arguments: [String: JSONValue] = ["condition": .string("\(name) is done"), "name": .string(name), "say": .string("\(name): done."), "minutes": .int(minutes)]
        if let then { arguments["then"] = .string(then) }
        return try! WatchOrder(ToolArguments(.object(arguments)))
    }

    /// Watches Safari's front window, as Claude's tool does. Until it changes, it shows what it does now.
    func watch(_ name: String, then: String?, minutes: Int = 60, with other: WaitingCenter? = nil) async -> Wait? {
        guard case .success(let chosen) = await looker.choose(app: "Safari", titled: nil) else { return nil }
        return try? (other ?? center).watch(order(name, then: then, minutes: minutes), at: .window(chosen.window), first: chosen.picture)
    }

    func timer(_ seconds: Double, _ name: String, then: String? = nil) -> TimerOrder {
        var arguments: [String: JSONValue] = ["seconds": 1, "name": .string(name), "say": .string("\(name).")]
        if let then { arguments["then"] = .string(then) }
        var order = try! TimerOrder(ToolArguments(.object(arguments)), now: Date(), calendar: .current)
        // Shorter than Claude may ask for.
        order.seconds = seconds
        order.due = center.now().addingTimeInterval(seconds)
        return order
    }

    func timer(at date: Date, _ name: String) -> TimerOrder {
        var order = timer(1, name)
        order.seconds = nil
        order.due = date
        return order
    }

    private func answer(_ text: String, _ pictures: [Data]) async -> WatchVerdict {
        questions.append((text, pictures.count, ProcessInfo.processInfo.systemUptime))
        let answer = answers.isEmpty ? WatchVerdict.no : answers.removeFirst()
        atOnce += 1
        mostAtOnce = max(mostAtOnce, atOnce)
        isAnswering = true
        await snooze(answerTakes)
        while thinksOn { await snooze(0.02) }
        atOnce -= 1
        isAnswering = false
        return answer
    }

    /// What the user was told, in short.
    var said: [String] {
        told.map { news, quietly in
            let what: String
            switch news {
            case .happened(let wait, let late, let goesOn):
                what = "happened \(wait.id)" + (late.map { ", late: \($0 == .macAsleep ? "asleep" : "closed")" } ?? "") + (goesOn ? ", goes on" : "")
            case .needsUser(let wait): what = "needs user \(wait.id)"
            case .cannotSee(let wait, let trouble): what = "can't see \(wait.id) \(trouble)"
            case .ended(let wait, let end): what = "ended \(wait.id) \(end)"
            case .onHold(let hold, let names): what = "on hold \(hold): \(names.joined(separator: ", "))"
            case .goesOnNow(let wait): what = "goes on now \(wait.id)"
            case .didNotGoOn(let wait, let why): what = "left \(wait.id) \(why)"
            }
            return quietly ? what + ", quietly" : what
        }
    }

    /// Ends whatever still goes on.
    /// Its closures keep it: a look that is still under way as it goes finds it there.
    func goAway() {
        for center in centers { _ = center.shutDown(handsOver: false) }
        try? FileManager.default.removeItem(at: file)
    }
}

// MARK: - In the whole app

extension SelfTest {
    /// A word no log may hold: it stands for what the user waits for.
    private static let waitingSecret = "Quibblewick-7"

    fileprivate func testWaitingInTheApp() async {
        guard let harness = await sharedHarness(), let mac = madeUpMac() else { return }
        let state = harness.state
        let waiting = state.waiting
        let poster = RecordingPoster()
        var alerts: [AlertSound] = []
        // Everything this group changes is put back for any group that comes after it.
        let before = (poster: state.notifier.poster, visibility: state.notifier.chatVisibility, alert: state.playAlertSound, ask: waiting.ask,
                      timings: waiting.timings, source: waiting.looker?.source, isOn: state.notifier.isOn)
        state.notifier.poster = poster
        state.notifier.chatVisibility = { harness.panel.isVisible ? .seen : .closed }
        state.playAlertSound = { alerts.append($0) }
        waiting.timings = mac.center.timings
        waiting.looker?.source = mac.looker.source
        waiting.ask = { [mac] text, pictures in await mac.center.ask(text, pictures) }
        // They asked to be told: the switch for done notifications has no say in it.
        state.setNotifiesWhenDone(false)
        state.mode = .act
        state.draft = ""
        defer {
            _ = waiting.stopAll()
            waiting.ask = before.ask
            waiting.timings = before.timings
            if let source = before.source { waiting.looker?.source = source }
            state.playAlertSound = before.alert
            state.notifier.chatVisibility = before.visibility
            state.notifier.poster = before.poster
            state.setNotifiesWhenDone(before.isOn)
            state.mode = .act
            state.draft = ""
            state.showPanel(focus: false)
            mac.goAway()
        }

        await testTimerFromClaude(harness, poster)
        await testAskingAboutNotifications(harness, poster) { alerts }
        await testWatchFromClaude(harness, mac, poster)
        await testClaudeKnowsWhatWaits(harness)
        await testNothingLaterAfterNo(harness)
        await testGoingOnInTurn(harness, mac)
        await testWhatTheAppTells(harness, poster)
        await testWaitingInTheMenu(harness)
        await testInstantTimers(harness)
        await testTimersWhileClosed()
        await testQuickChecker(harness)
        testNothingWaitedForInTheLog()
    }

    /// The last thing a tool answered.
    private func answer(_ harness: TestHarness) -> (text: String, isError: Bool) {
        harness.toolResults.last.map { ($0.text, $0.isError) } ?? ("", true)
    }

    private func toldLine(_ kind: TranscriptItem.Kind?) -> String? {
        if case .told(let line, _, _, _)? = kind { return line }
        return nil
    }

    // MARK: A timer

    private func testTimerFromClaude(_ harness: TestHarness, _ poster: RecordingPoster) async {
        let state = harness.state
        state.hidePanel()
        let timer: JSONValue = ["tool": "set_timer", "args": ["seconds": 4, "name": .string("Oven \(Self.waitingSecret)"), "say": "check the oven"]]
        let sent = state.sendWithChatClosed(TestHarness.request("Remind me in four seconds to check the oven", [timer, ["say": "I will."]]), mode: .act)
        var done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "I will." }
        let said = answer(harness)
        check("Claude sets a timer, and is done", sent && done && !said.isError && said.text.contains("in 4 seconds") && said.text.hasSuffix("end your turn."),
              otherwise: "\(said.text); \(harness.summary())")
        check("which Wingsuit waits for by itself", state.waiting.waits.map(\.name) == ["Oven \(Self.waitingSecret)"], otherwise: "\(state.waiting.waits)")
        check("the chat shows what Claude did", harness.kinds.contains(.action(title: "Setting a timer for 4 seconds", symbol: "timer", state: .done)), otherwise: harness.summary())
        check("and so does the history", state.history.entries.first?.actions.map(\.text) == ["Set a timer for 4 seconds"], otherwise: "\(state.history.entries.first?.actions ?? [])")
        done = await waitUntil(3) { !poster.posted.isEmpty }
        let notice = poster.posted.first?.notice
        check("when it rings, a notification says so with a sound, although done notifications are off",
              done && notice?.title == "Time’s up" && notice?.body == "Check the oven." && notice?.playsSound == true && !state.notifier.isOn,
              otherwise: "\(String(describing: notice))")
        check("the chat stays closed, and has a line about it", !harness.panel.isVisible && toldLine(harness.kinds.last) == "Check the oven.", otherwise: harness.summary())
        check("which the menu bar icon tells of until it is opened", state.waiting.hasNews && state.waiting.waits.isEmpty)
        state.showPanel(focus: false)
        check("then no longer", !state.waiting.hasNews)

        // What can't be.
        await turn(harness, "Badly put", [["tool": "set_timer", "args": ["at": "sometime", "name": "x", "say": "y"]], ["say": "Hm."]])
        check("a time that can't be read is refused, and Claude hears how to give it", answer(harness).isError && answer(harness).text.contains("HH:MM"), otherwise: answer(harness).text)
        // Lists of actions are only taken where clicks and keys can go.
        state.router.input.recorder = { _ in }
        await turn(harness, "In a list", [["tool": "do_actions", "args": ["actions": [["action": "set_timer", "seconds": 5]]]], ["say": "Hm."]])
        state.router.input.recorder = nil
        check("a timer is not one of a list of actions", answer(harness).isError && answer(harness).text.contains("cannot be part of a list") && state.waiting.waits.isEmpty,
              otherwise: "\(answer(harness).text), \(state.waiting.waits.count) waiting")
    }

    private func testAskingAboutNotifications(_ harness: TestHarness, _ poster: RecordingPoster, _ alerts: () -> [AlertSound]) async {
        let state = harness.state
        poster.permissionNow = .notAsked
        poster.answerWhenAsked = .denied
        poster.holdsQuestion = true
        let posted = poster.posted.count
        let timer: JSONValue = ["tool": "set_timer", "args": ["seconds": 4, "name": "Tea", "say": "Your tea is ready."]]
        var done = await turn(harness, "Tell me when my tea is ready", [timer, ["say": "I will."]])
        // Claude isn't kept waiting for macOS to put the question, which can take a moment on a busy Mac.
        _ = await waitUntil(2) { poster.isAsking }
        check("for the first one, macOS asks whether Wingsuit may send notifications, and Claude tells the user why",
              done && poster.timesAsked == 1 && poster.isAsking && answer(harness).text.contains("tell them to allow it"),
              otherwise: "done \(done), asked \(poster.timesAsked) times, asking \(poster.isAsking); \(answer(harness).text)")
        poster.answerQuestion()
        state.hidePanel()
        let sounds = alerts().count
        done = await waitUntil(5) { harness.panel.isVisible }
        check("without notifications, the chat opens instead, with a sound", done && alerts().count == sounds + 1 && alerts().last == .waited
              && poster.posted.count == posted && toldLine(harness.kinds.last) == "Your tea is ready.", otherwise: "\(alerts()); \(harness.summary())")
        check("and without taking the keyboard", !harness.panel.isKey)
        await turn(harness, "Another one", [["tool": "set_timer", "args": ["seconds": 900, "name": "Later", "say": "It’s time."]], ["say": "Fine."]])
        check("Claude knows that notifications are off from then on, and macOS isn't asked again",
              answer(harness).text.contains("turned off for Wingsuit") && poster.timesAsked == 1, otherwise: answer(harness).text)
        _ = state.waiting.stopAll()
        poster.permissionNow = .allowed
    }

    // MARK: Something on the screen

    private func testWatchFromClaude(_ harness: TestHarness, _ mac: MadeUpMac, _ poster: RecordingPoster) async {
        let state = harness.state
        let waiting = state.waiting
        func watch(_ extra: [String: JSONValue] = [:]) -> JSONValue {
            let arguments: [String: JSONValue] = ["condition": "The download has finished", "app": "Safari", "name": .string("Download \(Self.waitingSecret)"),
                                                  "say": "your download has finished"]
            return ["tool": "watch_for", "args": .object(arguments.merging(extra) { _, new in new })]
        }
        // It goes on with a request of its own, which the stand-in for Claude Code carries out.
        let next = "Open the download FAKE:[{\"say\":\"Opened it.\"}]"
        await turn(harness, "Tell me when the download finishes, then open it", [watch(["then": .string(next)]), ["say": "I will."]])
        var said = answer(harness)
        check("Claude has Wingsuit watch a window", !said.isError && said.text.contains("watching a window of Safari titled \"Downloads\"") && said.text.contains("1 more window")
              && waiting.waits.count == 1, otherwise: said.text)
        let images = state.router.imagesReturned
        check("and gets a picture of it, which counts as one", images >= 1)
        // The user picks another mode in the meantime, and closes the chat.
        state.mode = .answer
        state.hidePanel()
        let posted = poster.posted.count
        mac.answers = [.yes, .yes]
        mac.show(3, in: 11)
        var done = await waitUntil(6) { harness.lastAssistantText == "Opened it." && state.phase == .idle }
        let notice = poster.posted.dropFirst(posted).first?.notice
        check("once it has happened, a notification says so, and that Claude goes on", done && notice?.title == "What you were waiting for"
              && notice?.body.hasPrefix("Your download has finished. Claude goes on with “Open the download") == true, otherwise: "\(String(describing: notice))")
        let message = harness.received.last ?? ""
        check("Claude goes on in “Do it for me”, whatever mode is chosen now", message.hasPrefix("[mode: do] [ask: ") && state.mode == .answer, otherwise: message)
        check("and is told what this is about, which the user doesn't see", message.contains("[waited: at ") && message.contains("\"The download has finished\"")
              && message.hasSuffix(next) && harness.kinds.contains(.user(next)), otherwise: message)
        let entry = state.history.entries.first
        check("the history keeps it as a request of the user's, to be done again as it is", entry?.text == next && entry?.mode == "act" && entry?.redoPlan(selectionShortcut: nil) == .send,
              otherwise: "\(String(describing: entry))")
        check("the chat stays closed all the while", !harness.panel.isVisible)
        state.showPanel(focus: false)

        // In the other modes nothing is done on the Mac, not later either.
        await turn(harness, "Tell me when it finishes, then open it", [watch(["then": "Open it"]), ["say": "I can’t."]], mode: .answer)
        said = answer(harness)
        check("in Just answer, nothing can come next", said.isError && said.text.contains("\"Just answer\"") && waiting.waits.isEmpty, otherwise: said.text)
        await turn(harness, "Tell me when it finishes", [watch(), ["say": "I will."]], mode: .answer)
        check("but something can be watched for", !answer(harness).isError && waiting.waits.count == 1, otherwise: answer(harness).text)
        _ = waiting.stopAll()
        state.mode = .act

        await turn(harness, "Watch Mail", [watch(["app": "Mail"]), ["say": "It isn’t open."]])
        check("an app that isn't open can't be watched, and Claude hears so", answer(harness).isError && answer(harness).text.contains("No app named “Mail” is open"), otherwise: answer(harness).text)
        let safari = AppIdentity(bundleID: "com.example.safari", name: "Safari")
        state.offLimits.add(safari)
        let pictures = mac.pictureCount
        await turn(harness, "Watch Safari", [watch(), ["say": "I can’t."]])
        check("nor can one that is off limits, of which no picture is taken", answer(harness).isError && answer(harness).text == OffLimits.refusal("Safari")
              && mac.pictureCount == pictures && waiting.waits.isEmpty, otherwise: answer(harness).text)
        state.offLimits.remove(safari.bundleID)

        // Stop comes while it is being set up.
        state.router.capturer.delayForTesting = 0.6
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = mac.pictures[0]
        _ = state.send(TestHarness.request("Watch everything", [["tool": "watch_for", "args": ["condition": "x", "name": "Everything", "say": "y"]], ["say": "Late"]]), mode: .act)
        _ = await waitUntil(5) { harness.kinds.contains(.action(title: "Watching for “Everything”", symbol: "eye", state: .running)) }
        state.stop()
        done = await waitUntil(5) { state.phase == .idle }
        await snooze(0.8)
        check("Stop while it is being set up leaves nothing waited for", done && waiting.waits.isEmpty, otherwise: harness.summary())
        state.router.capturer.delayForTesting = 0
        await turn(harness, "Watch everything", [["tool": "watch_for", "args": ["condition": "x", "name": "Everything", "say": "y", "minutes": 5]], ["say": "I will."]])
        check("the whole screen can be watched too", !answer(harness).isError && answer(harness).text.contains("watching the whole screen for 5 minutes")
              && waiting.waits.first?.watch?.place == .screen(state.router.displayID), otherwise: answer(harness).text)
        _ = waiting.stopAll()
        state.router.capturer.pictureForTesting = formerPicture
    }

    // MARK: What Claude knows of it

    private func testClaudeKnowsWhatWaits(_ harness: TestHarness) async {
        let state = harness.state
        await turn(harness, "Set two", [["tool": "set_timer", "args": ["seconds": 900, "name": "Oven", "say": "x"]],
                                        ["tool": "set_timer", "args": ["seconds": 1800, "name": "Washing", "say": "x"]], ["say": "Set."]])
        let ids = state.waiting.waits.map(\.id)
        guard check("two timers run", ids.count == 2) else { return }
        await turn(harness, "What is running?", [["say": "Two."]])
        var message = harness.received.last ?? ""
        check("with the next message, Claude hears what is waited for", message.contains("\n[waiting: \(ids[0]) \"Oven\" at ") && message.contains("; \(ids[1]) \"Washing\" at "), otherwise: message)
        await turn(harness, "And now?", [["say": "The same."]])
        check("but not again while nothing has changed", !(harness.received.last ?? "").contains("[waiting:"), otherwise: harness.received.last ?? "")
        await turn(harness, "Stop the washing", [["tool": "stop_waiting", "args": ["id": .string(ids[1])]], ["say": "Stopped."]])
        check("Claude can stop one", !answer(harness).isError && answer(harness).text.hasPrefix("No longer waiting for \"Washing\". Still [waiting: ") && state.waiting.waits.map(\.name) == ["Oven"],
              otherwise: answer(harness).text)
        await turn(harness, "Stop another", [["tool": "stop_waiting", "args": ["id": "w999"]], ["say": "Hm."]])
        check("but not one there isn't", answer(harness).isError && answer(harness).text.contains("There is no w999"), otherwise: answer(harness).text)
        await turn(harness, "Stop it all", [["tool": "stop_waiting", "args": ["id": "all"]], ["say": "Done."]])
        await turn(harness, "What is left?", [["say": "Nothing."]])
        message = harness.received.last ?? ""
        check("or all of them, and hears that nothing is left", state.waiting.waits.isEmpty && message.contains("\n[waiting: nothing]\n"), otherwise: message)
    }

    // MARK: After a no

    /// The user says no to something. Claude can't have it done later instead.
    private func testNothingLaterAfterNo(_ harness: TestHarness) async {
        let state = harness.state
        let results = harness.toolResults.count
        let later: JSONValue = ["tool": "set_timer", "args": ["seconds": 900, "name": "Email", "say": "Now.", "then": "Send the email"]]
        let told: JSONValue = ["tool": "set_timer", "args": ["seconds": 900, "name": "Only told", "say": "The email.", "then": " "]]
        let sent = state.send(TestHarness.request("Send the email", [["tool": "request_approval", "args": ["action": "Send the email"]], later, told, ["say": "All right."]]), mode: .act)
        let asked = await waitUntil(8) { state.approval != nil }
        state.answerApproval(false, event: nil)
        let done = await waitUntil(8) { state.phase == .idle && harness.toolResults.count >= results + 3 }
        let answers = harness.toolResults.suffix(2)
        check("after the user's no, nothing can be set up to be done later either", sent && asked && done && answers.first?.isError == true
              && answers.first?.text == ToolRouter.refusedMessage, otherwise: "\(answers.map(\.text)); \(harness.summary())")
        check("which the chat shows as not done, rather than as gone wrong", harness.kinds.contains(.action(title: "Setting a timer for 15 minutes", symbol: "timer", state: .stopped)),
              otherwise: harness.summary())
        check("only to be told is still possible", answers.last?.isError == false && state.waiting.waits.map(\.name) == ["Only told"], otherwise: "\(state.waiting.waits)")
        _ = state.waiting.stopAll()
    }

    // MARK: What the app tells it

    /// What only the app knows, such as whether the Mac sleeps, whether the chat is open, and whether the sign-in works.
    private func testWhatTheAppTells(_ harness: TestHarness, _ poster: RecordingPoster) async {
        let state = harness.state
        let waiting = state.waiting
        state.showPanel(focus: false)
        let open = waiting.chatIsOpen
        state.hidePanel()
        check("the chips' times go on only while the chat is open", open && !waiting.chatIsOpen)
        state.showPanel(focus: false)

        // As a Mac that is locked when it goes to sleep: it is both.
        let presence = state.presence
        presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        presence.center.post(name: NSWorkspace.willSleepNotification, object: nil)
        let asleep = await waitUntil(2) { waiting.isAsleep() }
        presence.center.post(name: NSWorkspace.didWakeNotification, object: nil)
        let awake = await waitUntil(2) { !waiting.isAsleep() }
        check("a locked Mac that sleeps is known to sleep, and once awake, no longer", asleep && awake && waiting.isAway())
        presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        _ = await waitUntil(2) { !waiting.isAway() }

        // A sign-in that is turned away, and works again without anybody telling Wingsuit.
        waiting.signInRejected(false)
        let isHeld = waiting.lacks() == .signedOut
        waiting.signInWorks()
        check("an answer about something waited for shows that the sign-in works again", isHeld && waiting.lacks() == nil && state.setup.isReady)
        _ = await waitUntil(10) { state.session.isAlive }
        check("the user's hands count as resting in the self-test, whoever is at the Mac", waiting.hands().rest)

        // Just before Claude goes on, a while after the user first heard that it would.
        let rows = harness.kinds.count
        let posted = poster.posted.count
        waiting.tell(.goesOnNow(Wait(id: "w0", name: "Answer", say: "He has answered.", then: "Open the chat", since: Date(),
                                     kind: .timer(Countdown(due: Date(), seconds: 1)))), false)
        let told = await waitUntil(3) { poster.posted.count == posted + 1 }
        check("a notification alone says that Claude goes on now: in the chat, the request follows at once", told && harness.kinds.count == rows
              && poster.posted.last?.notice.body == "He has answered. Claude goes on with “Open the chat” now.", otherwise: "\(String(describing: poster.posted.last)); \(harness.summary())")
    }

    // MARK: Going on in turn

    private func testGoingOnInTurn(_ harness: TestHarness, _ mac: MadeUpMac) async {
        let state = harness.state
        state.showPanel(focus: false)
        // The stand-in gets the script for this one ahead of time: the tag that says what is waited for quotes it.
        let next = "Then this"
        await turn(harness, "In a moment", [["tool": "set_timer", "args": ["seconds": 3, "name": "Then", "say": "Now.", "then": .string(next)]],
                                            ["then": [[["say": "That too."]]]], ["say": "All right."]])
        // The user has asked for something else by then.
        let sent = state.send(TestHarness.request("Something long", [["sleep": 6], ["say": "Done with that."]]), mode: .act)
        let rang = await waitUntil(4) { state.waiting.waits.first?.happenedAt != nil }
        check("what comes next waits while Claude is busy", sent && rang && state.phase == .working && !harness.received.contains { $0.hasSuffix(next) }, otherwise: harness.summary())
        let done = await waitUntil(8) { harness.lastAssistantText == "That too." && state.phase == .idle }
        check("and starts once Claude is done", done && harness.kinds.contains(.assistant("Done with that.")) && harness.received.last?.hasSuffix(next) == true, otherwise: harness.summary())
        let toldAt = harness.kinds.lastIndex { toldLine($0) == "Now." }
        let askedAt = harness.kinds.lastIndex(of: .user(next))
        check("the chat says why, then what", toldAt != nil && askedAt != nil && toldAt! < askedAt!, otherwise: harness.summary())

        // With something typed in the chat, which stays there.
        state.draft = "Half a thought"
        await waitThenGoOn(harness, "Typed", "Once more FAKE:[{\"say\":\"Once more.\"}]")
        check("what the user has typed in the chat stays there", harness.lastAssistantText == "Once more." && state.draft == "Half a thought", otherwise: state.draft)
        state.draft = ""

        // Overdue, as after the Mac was asleep: it is left to the user, with a button.
        let asleep = "Late FAKE:[{\"say\":\"Better late.\"}]"
        let requests = harness.received.count
        state.tellInChat(WaitWording.telling(.didNotGoOn(Wait(id: "w0", name: "Late", say: "Now.", then: asleep, since: Date(),
                                                              kind: .timer(Countdown(due: Date(), seconds: 1))), .tooLate), now: Date()))
        check("what is overdue comes with a button, and doesn't touch the text field", harness.summary().hasSuffix(", with a button)")
              && harness.received.count == requests && state.draft.isEmpty, otherwise: harness.summary())
        let began = state.doNow(asleep)
        let answered = await waitUntil(8) { harness.lastAssistantText == "Better late." && state.phase == .idle }
        check("the button has Claude do it, as a request like any other", began && answered && harness.received.last?.hasPrefix("[mode: do] ") == true
              && harness.received.last?.contains("[waited: ") == false, otherwise: harness.summary())

        // While a step of “Show me how” waits for the user.
        let circle: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Name", "click": false]]]]
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height), displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        state.mode = .guide
        await turn(harness, "Show me", [circle, ["say": "Type your name."]], mode: .guide)
        let count = harness.received.count
        _ = try? state.waiting.setTimer(mac.timer(0.1, "During a step", then: "Not now FAKE:[{\"say\":\"Now.\"}]"))
        await snooze(1)
        check("a step that waits for the user isn't taken from them", state.offersNextStep && harness.received.count == count && state.waiting.waits.count == 1, otherwise: harness.summary())
        state.dismissHighlights()
        let went = await waitUntil(5) { harness.lastAssistantText == "Now." && state.phase == .idle }
        check("once it is over, Claude goes on", went, otherwise: harness.summary())
        state.router.mappingForTesting = nil
        state.mode = .act
    }

    private func waitThenGoOn(_ harness: TestHarness, _ name: String, _ then: String) async {
        var arguments: [String: JSONValue] = ["seconds": 1, "name": .string(name), "say": "Now."]
        arguments["then"] = .string(then)
        guard let order = try? TimerOrder(ToolArguments(.object(arguments)), now: Date(), calendar: .current) else { return }
        let count = harness.received.count
        _ = try? harness.state.waiting.setTimer(order)
        _ = await waitUntil(6) { harness.received.count > count && harness.state.phase == .idle }
    }

    // MARK: The menu

    private func testWaitingInTheMenu(_ harness: TestHarness) async {
        let state = harness.state
        let menus = MenuController(app: state)
        func items() -> [NSMenuItem] {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            return menu.items
        }
        func click(_ item: NSMenuItem?) {
            if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        }
        check("with nothing waited for, the menu doesn't speak of it", !items().contains { $0.title == "Waiting For" })
        for (seconds, label) in [(272.0, "check the oven"), (900, "call Sam")] { _ = state.startInstantTimer(seconds: seconds, label: label) }
        let found = items()
        let oven = found.first { $0.title.hasPrefix("check the oven  —  4:3") }
        check("the menu lists what is waited for, with how long is left", found.contains { $0.title == "Waiting For" } && oven != nil
              && found.contains { $0.title.hasPrefix("call Sam  —  ") }, otherwise: found.map(\.title).joined(separator: " | "))
        let details = oven?.submenu?.items.map(\.title) ?? []
        check("each with what it is about", details.count == 4 && details[0].hasPrefix("Rings ") && details[1] == "Then Wingsuit tells you: “Check the oven.”" && details[3] == "Stop Waiting",
              otherwise: details.joined(separator: " | "))
        click(oven?.submenu?.items.last)
        check("and Stop Waiting, which stops that one", state.waiting.waits.map(\.name) == ["call Sam"], otherwise: "\(state.waiting.waits.map(\.name))")
        check("with a single one left, there is no need to stop everything", !items().contains { $0.title == "Stop Waiting for Everything" })
        _ = state.startInstantTimer(seconds: 60, label: nil)
        click(items().first { $0.title == "Stop Waiting for Everything" })
        check("Stop Waiting for Everything stops all of them", state.waiting.waits.isEmpty)
        for activity in MenuController.Activity.allCases {
            check("the menu bar icon has a picture and words for \(activity)", MenuController.statusImage(activity).isTemplate && activity.description.contains("Wingsuit"))
        }
    }

    // MARK: Instant commands

    private func testInstantTimers(_ harness: TestHarness) async {
        let state = harness.state
        let started = state.startInstantTimer(seconds: 300, label: "check the oven")
        check("an instant command can set a timer, without Claude", started && state.waiting.waits.first?.say == "Check the oven.",
              otherwise: "\(state.waiting.waits)")
        check("one that is minutes away doesn't hold an update up", state.isIdleForUpdate(automatic: false))
        check("an instant command can stop it too", state.stopInstantTimer() == 1 && state.waiting.waits.isEmpty)
        check("with none running, it says so", state.stopInstantTimer() == 0)
        _ = state.startInstantTimer(seconds: 60, label: nil)
        check("but one that rings within three minutes does", !state.isIdleForUpdate(automatic: false) && state.waiting.waits.first?.name == "1-minute timer")
        _ = state.startInstantTimer(seconds: 120, label: nil)
        check("with two running, only Claude can ask which is meant", state.stopInstantTimer() == nil && state.waiting.waits.count == 2)
        let long = "check whether the washing in the basement is dry, and fold it if it is"
        _ = state.waiting.stopAll()
        _ = state.startInstantTimer(seconds: 600, label: long)
        check("what the user is told is all they said, however short its name", state.waiting.waits.first?.say == "Check whether the washing in the basement is dry, and fold it if it is."
              && (state.waiting.waits.first?.name.count ?? 99) <= WaitOrder.longestName, otherwise: "\(state.waiting.waits)")
        check("a timer of nothing is refused", !state.startInstantTimer(seconds: 0, label: nil))
        _ = state.waiting.stopAll()
        check("nothing waited for, an update can go ahead", state.waiting.canCloseForAMoment)
    }

    // MARK: Closed

    /// Another Wingsuit, never shown, that quits with a timer running.
    private func testTimersWhileClosed() async {
        guard let defaults = UserDefaults(suiteName: defaultsSuite + "-closed") else { return }
        defer {
            defaults.removePersistentDomain(forName: defaultsSuite + "-closed")
            try? FileManager.default.removeItem(at: AppPaths.waitingFile)
        }
        let poster = RecordingPoster()
        let closing = AppState(defaults: defaults)
        closing.notifier.poster = poster
        _ = await waitUntil(2) { closing.notifier.permission == .allowed }
        closing.startWaiting()
        _ = closing.startInstantTimer(seconds: 600, label: "check the oven")
        let id = closing.waiting.waits.first?.id ?? ""
        closing.shutDownWaiting()
        let scheduled = poster.scheduled.first
        check("as Wingsuit quits, macOS gets the timer to ring in its place", poster.scheduled.count == 1 && scheduled?.notice.body == "Check the oven."
              && scheduled?.notice.playsSound == true && abs((scheduled?.date.timeIntervalSinceNow ?? 0) - 600) < 5 && scheduled?.id == "wingsuit-timer-\(id)",
              otherwise: "\(poster.scheduled)")
        let opened = AppState(defaults: defaults)
        opened.notifier.poster = poster
        opened.startWaiting()
        check("opened again, Wingsuit takes it back and rings it itself", poster.withdrawn == ["wingsuit-timer-\(id)"] && opened.waiting.waits.map(\.id) == [id], otherwise: "\(poster.withdrawn)")
        _ = opened.waiting.stopAll()

        // Without permission for notifications, macOS has nothing to ring.
        let mute = RecordingPoster()
        mute.permissionNow = .denied
        opened.notifier.poster = mute
        _ = await waitUntil(2) { opened.notifier.permission == .denied }
        _ = opened.startInstantTimer(seconds: 600, label: nil)
        opened.shutDownWaiting()
        check("but not if it may not notify the user", mute.scheduled.isEmpty)
    }

    // MARK: The second Claude

    /// The checker that looks whether something has happened, with the stand-in for Claude Code in its place.
    private func testQuickChecker(_ harness: TestHarness) async {
        let checker = QuickChecker(systemPrompt: WaitPrompts.checkSystem, what: "wait")
        checker.cliPath = { harness.cliPath }
        checker.chosenModel = { "claude-sonnet-5-5" }
        defer { checker.stop() }
        let picture = Data([0xFF, 0xD8, 0xFF, 0xD9])
        func ask(_ steps: JSONValue) async -> QuickChecker.Reply {
            await checker.ask("Is it true now?\nFAKE:\(steps.serializedString())", jpegImages: [picture, picture])
        }
        let launches = harness.launches.count
        let yes = await ask([["say": "YES"]])
        check("the second Claude answers in a word", yes == .answer("YES") && WaitPrompts.verdict("YES") == .yes, otherwise: "\(yes)")
        // The Claude Code of the conversation may have been started anew meanwhile.
        let arguments = (launches..<max(harness.launches.count, launches)).map(harness.launchArguments).first { $0.contains(WaitPrompts.checkSystem) } ?? []
        check("it is told what to look for, and has no tools and no servers", arguments.contains(WaitPrompts.checkSystem) && !arguments.contains("--mcp-config")
              && arguments.firstIndex(of: "--tools").map { arguments[$0 + 1] } == "" && arguments.contains("haiku"), otherwise: arguments.filter { $0.count < 40 }.joined(separator: " "))
        let blocks = harness.receivedBlocks.last ?? []
        check("it gets the pictures first, then the question", blocks.map { $0["type"]?.stringValue } == ["image", "image", "text"], otherwise: "\(blocks.count) blocks")
        let limit = await ask([["error": "You've hit your 5-hour limit · resets 11:11pm"]])
        if case .failed(_, let kind) = limit { check("a plan that is used up is told apart", kind == .usageLimit) } else { check("a plan that is used up is told apart", false, "\(limit)") }
        harness.setRefusedModel("claude-haiku-5-5")
        let refused = await ask([["say": "YES"]])
        if case .failed(_, let kind) = refused { check("a model that can't be used too", kind == .model) } else { check("a model that can't be used too", false, "\(refused)") }
        let instead = await ask([["say": "NO"]])
        check("and from then on the user's own takes its place", instead == .answer("NO") && checker.model == "claude-sonnet-5-5", otherwise: "\(instead), \(checker.model)")
        harness.setRefusedModel(nil)
        let soFar = harness.launches.count
        checker.prepare()
        let isReady = await waitUntil(5) { harness.launches.count > soFar }
        check("the next one can be started ahead of time", isReady, otherwise: "\(harness.launches.count - soFar) started")
        let asking = Task { await ask([["sleep": 20], ["say": "YES"]]) }
        await snooze(0.5)
        checker.stop()
        let stopped = await asking.value
        check("one that is stopped half way ends at once", stopped == .failed("Stopped.", .other), otherwise: "\(stopped)")
    }

    private func testNothingWaitedForInTheLog() {
        guard !Log.isDebug else {
            info("the log holds nothing of what is waited for", "not looked at: debug logging is on")
            return
        }
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let words = [Self.waitingSecret, "check the oven", "Check the oven", "download has finished", "Open the download", "call Sam"]
        // Which window it is says what somebody is doing, too.
        let lines = log.split(separator: "\n").filter { $0.contains("Waiting: ") }
        let windows = ["Safari", "Downloads", "News", "com.example"]
        let found = words.filter { log.contains($0) } + windows.filter { name in lines.contains { $0.contains(name) } }
        check("the log holds nothing of what is waited for, nor which window is watched", !lines.isEmpty && found.isEmpty, otherwise: "found \(found.count) of them")
    }
}
