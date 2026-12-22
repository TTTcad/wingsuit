import AppKit

// “Teach Wingsuit…”, and a password that isn't typed where the app says there is one: looked up a few letters at a time in another
// computer's window, begun before the page is ready for it, or in an app that still answers for the field before. Nothing of it may turn
// up in the notes. What each answer comes to is in Tests/TypingSafeTests.swift.

extension SelfTest {
    func testPasswordsTypedAhead(_ harness: TestHarness, _ mac: StandInMac) async {
        let teaching = harness.state.teaching
        let login = StandInMac.place(StandInMac.web, window: "Sign in", page: "https://example.com/login")
        let address = "sam@example.com"
        let last = "Clicked “Qx Next” in Qx Web"
        func lines() -> [String] { teaching.watcher.notes.steps.map(TeachWording.line) }
        /// Begins afresh, lets `body` do something, and gives what is noted once a click elsewhere has ended it.
        func noted(_ body: () async -> Void) async -> (steps: [String], texts: [String]) {
            teaching.cancel()
            harness.state.startTeaching()
            mac.front = StandInMac.web
            await body()
            mac.isSecure = false
            mac.field = .nothing
            mac.click(mac.put(.button, "Qx Next", in: login))
            _ = await waitUntil(3) { lines().last == last }
            return (lines().last == last ? lines().dropLast() : lines(), teaching.watcher.notes.texts.map { $0.text ?? "–" })
        }
        /// The address in its field, and Return, which leads on to the password.
        func typesAddress(_ id: Int) async {
            mac.focus("Email", id: id, in: login)
            await mac.type(address)
            await snooze(0.15)
            mac.press(.returnKey)
            await snooze(0.1)
        }
        func expect(_ found: (steps: [String], texts: [String]), _ steps: [String], texts: [String], _ name: String) {
            check(name, found.steps == steps && found.texts == texts, otherwise: "\(found.steps.joined(separator: " | ")); texts: \(found.texts)")
        }
        let signIn = ["Typed in “Email”", "Pressed Return in Qx Web"]

        // Another computer's window says only that it has the keyboard. The user looks the password up on their phone.
        var found = await noted {
            mac.focus(.unclear)
            for part in ["Tr0", "ub", "dor"] {
                await mac.type(part, shows: false)
                if part != "dor" { await snooze(1.35) }
            }
        }
        expect(found, ["Typed in Qx Mail"], texts: ["–"], "a password typed a few letters at a time, in another computer’s window, is one text to ask for, and none of its letters is noted")
        found = await noted {
            mac.focus(.keys)
            await mac.type("48", shows: false)
            await snooze(1.35)
            await mac.type("29", shows: false)
        }
        expect(found, ["Typed in Qx Mail"], texts: ["–"], "nor are the digits of a code, on a page that takes the keys itself")

        // The user is ahead of the page. While it still shows the address, or nothing yet, the first letters go there.
        found = await noted {
            await typesAddress(31)
            mac.focus(.keys)
            await mac.type("hu", shows: false)
            await snooze(0.2)
            mac.isSecure = true
            _ = await waitUntil(2) { teaching.lookingAway == .password }
        }
        expect(found, signIn, texts: [address], "a password begun before the next page is there leaves nothing, once macOS says that a password field is active")
        found = await noted {
            await typesAddress(32)
            await mac.type("hun")
            await snooze(0.2)
            mac.focus("Qx Password", id: 33, in: login, isSecure: true)
            await mac.type("ter2", shows: false)
            _ = await waitUntil(2) { teaching.lookingAway == .password }
        }
        expect(found, signIn, texts: [address], "nor does one whose first letters went to the field of the address, once the app says it")
        found = await noted {
            await typesAddress(34)
            await mac.type("hunter2")
            await snooze(0.2)
        }
        expect(found, signIn + ["Typed in “Email”"], texts: [address, "–"], "typed there to the end, it isn’t kept")

        // The app is behind, and answers for the field of the address all along.
        var looksAway = false
        found = await noted {
            mac.focus("Email", id: 35, in: login)
            await mac.type(address)
            await snooze(0.15)
            mac.click(mac.put(nil, in: login, isSecure: true))
            await mac.type("Welcome1", shows: false, pace: 0.06)
            looksAway = teaching.lookingAway == .password && !teaching.watcher.isTyping
        }
        expect(found, ["Typed in “Email”"], texts: [address], "a click in a password field is enough to know what is typed next")
        check("and the bar says that Wingsuit looks away", looksAway)
        found = await noted {
            await typesAddress(36)
            await mac.type("sam@1", shows: false, pace: 0.06)
        }
        check("typed after Tab or Return, a password that begins like the address isn’t taken for it", found.texts == [address, "–"], otherwise: "\(found.steps.joined(separator: " | ")); texts: \(found.texts)")

        // Nothing answers in time while the address is typed: which field it was is known only from then on.
        found = await noted {
            mac.fieldDelay = 0.3
            mac.focus("Email", id: 37, in: login)
            await mac.type(address, pace: 0.01)
            mac.press(.returnKey)
            mac.fieldDelay = 0.005
            await snooze(0.2)
            await mac.type("hunter2")
            await snooze(0.2)
        }
        check("nor is a password typed on in the field of the address, if the app hadn’t answered until then", found.texts.count == 2 && !found.texts.contains("hunter2"),
              otherwise: "\(found.steps.joined(separator: " | ")); texts: \(found.texts)")

        // What that must not cost: keys that do something, and what goes into the same field after Return.
        for (gap, key) in [(0.3, "/"), (1.4, "c")] {
            found = await noted {
                mac.focus(.keys)
                await mac.type(key, shows: false)
                await snooze(0.05)
                mac.focus("Search", id: key == "/" ? 40 : 41, in: login)
                await snooze(gap)
                await mac.type("cats")
                await snooze(0.15)
            }
            expect(found, ["Pressed \(key.uppercased()) in Qx Mail", "Typed in “Search”"], texts: ["cats"], "“\(key)” that puts the caret in a search is a step, and what is typed there \(gap) s later a text")
        }
        found = await noted {
            mac.focus(.unclear)
            for _ in 0..<4 {
                await mac.type("e", shows: false)
                await snooze(1.25)
            }
        }
        expect(found, ["Pressed E 4 times in Qx Mail"], texts: [], "“e” four times, each by itself, is told, as it archives four mails")
        found = await noted {
            mac.focus(.keys)
            await mac.type("5", shows: false)
            await snooze(0.1)
        }
        expect(found, ["Pressed 5 in Qx Mail"], texts: [], "and so is a “5” by itself, for five stars")
        found = await noted {
            mac.focus("To", id: 42, in: login)
            await mac.type("sam")
            await snooze(0.15)
            mac.press(.returnKey)
            mac.hold("Sam Lee, ")
            await snooze(0.3)
            await mac.type("anna")
            await snooze(0.15)
        }
        expect(found, ["Typed in “To”", "Pressed Return in Qx Web", "Typed in “To”"], texts: ["Sam Lee, ", "anna"], "a second name behind the first one, which Return has put there, is kept")
        found = await noted {
            mac.focus("Search", id: 43, in: login)
            await mac.type("cats")
            await snooze(0.15)
            mac.press(.returnKey)
            await snooze(2.2)
            await mac.type(" with hats")
            await snooze(0.15)
        }
        expect(found, ["Typed in “Search”", "Pressed Return in Qx Web", "Typed in “Search”"], texts: ["cats", " with hats"], "and so is what a search is gone on with later")

        found = await noted {
            await typesAddress(44)
            await snooze(2.2)
            await mac.type("/hunter2")
            await snooze(0.15)
            mac.press(.returnKey)
            await snooze(0.3)
            mac.focus("Qx Password", id: 45, in: login, isSecure: true)
            mac.isSecure = true
            _ = await waitUntil(2) { teaching.lookingAway == .password }
        }
        expect(found, signIn + ["Typed in “Email”", "Pressed Return in Qx Web"], texts: [address, "–"], "unless a password field turns up next: then it was meant for that")

        // A form can go on to the password by itself.
        found = await noted {
            mac.focus("Qx Number", id: 38, in: login)
            await mac.type("10482")
            mac.focus("Qx Password", id: 39, in: login, isSecure: true)
            _ = await waitUntil(2) { teaching.lookingAway == .password }
            await mac.type("29", shows: false)
        }
        expect(found, ["Typed in “Qx Number”"], texts: ["10482"], "the number a form asks for before it goes on to the password by itself is noted all the same")

        mac.front = StandInMac.mail
        mac.field = .nothing
        teaching.cancel()
    }
}
