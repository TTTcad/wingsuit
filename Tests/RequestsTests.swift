import Foundation

// Doing requests again (Do Again, saved requests), the copies kept of damaged or newer files,
// and the wording fixed with them.

func runRequestsTests() {
    testWordsOrigin()
    testAttachedKinds()
    testRedoPlans()
    testRedoWording()
    testHistoryEntriesRemember()
    testKeptCopies()
    testStoredVersions()
    testRequestsWording()
}

private func testWordsOrigin() {
    section("Requests: where the words came from")
    for origin in [WordsOrigin.user, .attachmentsAlone] + QuickAction.allCases.map(WordsOrigin.quickAction) {
        expectEqual(WordsOrigin(stored: origin.storedValue), origin, "kept and read back: \(origin.storedValue)")
    }
    expectEqual(WordsOrigin(stored: "something-new"), .attachmentsAlone,
                "a kind a later version writes is never taken for the user's own words")

    expectEqual(WordsOrigin.inferred(text: "Rewrite the selected text in Notes.", attachments: 0), .quickAction(.rewrite),
                "Rewrite's words, with the app they were in")
    expectEqual(WordsOrigin.inferred(text: "Rewrite the selected text.", attachments: 1), .quickAction(.rewrite))
    for action in [QuickAction.explain, .summarize, .translate] {
        expectEqual(WordsOrigin.inferred(text: action.shownRequest(sourceApp: "Mail"), attachments: 1), .quickAction(action),
                    "\(action.title)'s words")
    }
    expectEqual(WordsOrigin.inferred(text: "Rewrite the selected text in .", attachments: 0), .user, "no app named: not Rewrite's")
    expectEqual(WordsOrigin.inferred(text: "Rewrite my essay", attachments: 0), .user)
    expectEqual(WordsOrigin.inferred(text: "Have a look at what I attached.", attachments: 2), .attachmentsAlone)
    expectEqual(WordsOrigin.inferred(text: "What is this?", attachments: 1), .attachmentsAlone, "the words for a marked area")
    expectEqual(WordsOrigin.inferred(text: "What is this?", attachments: 0), .user,
                "without attachments, the same words are the user's own, about the screen")
    expectEqual(WordsOrigin.inferred(text: "Tidy my Downloads", attachments: 3), .user)

    expectEqual(RequestWords("Tidy up").origin, .user)
    expectEqual(RequestWords.madeUp("Have a look at what I attached.").origin, .attachmentsAlone)
    expectEqual(RequestWords.madeUp("Rewrite it all", shown: "Rewrite the selected text.", quickAction: .rewrite).origin,
                .quickAction(.rewrite))
}

private func testAttachedKinds() {
    section("Requests: what kinds of things went with them")
    let kinds = AttachedKinds([.textFile, .pdf, .otherFile, .picture, .area, .selection, .selection])
    expectEqual(kinds, AttachedKinds(files: 3, pictures: 1, areas: 1, selections: 2))
    expectEqual(kinds.total, 7)
    expect(AttachedKinds().isEmpty && !kinds.isEmpty)
    expectEqual(AttachedKinds(files: -2).files, 0, "never fewer than none")

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let written = (try? encoder.encode(AttachedKinds(files: 2, areas: 1))).map { String(decoding: $0, as: UTF8.self) }
    expectEqual(written, #"{"areas":1,"files":2}"#, "only the kinds there are")
    let lenient = try? JSONDecoder().decode(AttachedKinds.self, from: Data(#"{"files": "two", "pictures": 1, "later": true}"#.utf8))
    expectEqual(lenient, AttachedKinds(pictures: 1), "what makes no sense counts as none")
}

private func testRedoPlans() {
    section("Requests: doing one again")
    let shortcut = "⌃⌥S"
    expectEqual(RedoPlan.forRequest(text: "Tidy my desk", origin: .user, attached: AttachedKinds(), attachments: 0,
                                    selectionShortcut: shortcut), .send, "words alone are sent again")

    let withFile = RedoPlan.forRequest(text: "Which lease is cheaper?", origin: .user, attached: AttachedKinds(files: 2),
                                       attachments: 2, selectionShortcut: shortcut)
    expectEqual(withFile, .attachAgain(words: "Which lease is cheaper?",
                                       hint: "Wingsuit doesn’t keep attachments. Attach the 2 files again, then press Return."),
                "the user's words with attachments wait in the chat for them")
    expect(!withFile.canBeSaved, "and can't be saved")

    let alone = RedoPlan.forRequest(text: "What is this?", origin: .attachmentsAlone, attached: AttachedKinds(areas: 1),
                                    attachments: 1, selectionShortcut: shortcut)
    expectEqual(alone, .attachAgain(words: nil, hint: "Wingsuit doesn’t keep attachments. Mark the part of the screen again, then press Return."),
                "Wingsuit's words for attachments sent alone aren't put in the text field: they come again by themselves")

    let rewrite = RedoPlan.forRequest(text: "Rewrite the selected text in Notes.", origin: .quickAction(.rewrite),
                                      attached: AttachedKinds(selections: 1), attachments: 1, selectionShortcut: shortcut)
    expectEqual(rewrite, .selectAgain(.rewrite, hint: "Wingsuit doesn’t keep selected text. Select it again and press ⌃⌥S, then click Rewrite."),
                "a button for selected text is used again only through the button, with its checks")
    expect(!rewrite.canBeSaved)
    expectEqual(RedoPlan.forRequest(text: "Explain the selected text.", origin: .quickAction(.explain), attached: nil, attachments: 0,
                                    selectionShortcut: nil),
                .selectAgain(.explain, hint: "Wingsuit doesn’t keep selected text. Select it again and press the shortcut for selected text "
                             + "(turn it on in Settings, under Voice), then click Explain."),
                "while the shortcut for selected text is off, it says where to turn it on")

    let older = RedoPlan.forRequest(text: "Summarize these", origin: .user, attached: nil, attachments: 3, selectionShortcut: shortcut)
    expectEqual(older, .attachAgain(words: "Summarize these", hint: "Wingsuit doesn’t keep attachments. Attach them again, then press Return."),
                "an older entry, which only knows how many there were")
    expectEqual(RedoPlan.forRequest(text: "Explain it", origin: .user, attached: AttachedKinds(pictures: 1), attachments: 0,
                                    selectionShortcut: nil),
                .attachAgain(words: "Explain it", hint: "Wingsuit doesn’t keep attachments. Attach the picture again, then press Return."),
                "the kinds count even if the number was left out")

    section("Requests: saved ones")
    expectEqual(RedoPlan.forSaved(text: "Tidy my Downloads", selectionShortcut: shortcut), .send)
    expectEqual(RedoPlan.forSaved(text: "What is this?", selectionShortcut: shortcut), .send,
                "a saved request has nothing attached: its words are the user's")
    if case .selectAgain(.rewrite, _) = RedoPlan.forSaved(text: "Rewrite the selected text in Mail.", selectionShortcut: shortcut) {
        expect(true)
    } else {
        expect(false, "Rewrite's words, saved before they couldn't be, are never sent on their own")
    }
}

private func testRedoWording() {
    section("Requests: what to attach or select again")
    func hint(_ kinds: AttachedKinds, shortcut: String? = "⌃⌥S") -> String {
        RedoWording.attachAgain(kinds, count: kinds.total, selectionShortcut: shortcut)
    }
    expectEqual(hint(AttachedKinds(files: 1)), "Wingsuit doesn’t keep attachments. Attach the file again, then press Return.")
    expectEqual(hint(AttachedKinds(pictures: 2)), "Wingsuit doesn’t keep attachments. Attach the 2 pictures again, then press Return.")
    expectEqual(hint(AttachedKinds(files: 2, pictures: 1)),
                "Wingsuit doesn’t keep attachments. Attach the 2 files and the picture again, then press Return.")
    expectEqual(hint(AttachedKinds(areas: 2)), "Wingsuit doesn’t keep attachments. Mark the 2 parts of the screen again, then press Return.")
    expectEqual(hint(AttachedKinds(selections: 1)),
                "Wingsuit doesn’t keep selected text. Select the text again and press ⌃⌥S, then press Return.")
    expectEqual(hint(AttachedKinds(files: 1, areas: 1, selections: 1)),
                "Wingsuit doesn’t keep attachments or selected text. Attach the file again, mark the part of the screen, "
                    + "select the text and press ⌃⌥S, then press Return.")
    expectEqual(hint(AttachedKinds(selections: 1), shortcut: nil),
                "Wingsuit doesn’t keep selected text. Select the text again and press the shortcut for selected text "
                    + "(turn it on in Settings, under Voice), then press Return.")
    expectEqual(RedoWording.attachAgain(nil, count: 1, selectionShortcut: nil),
                "Wingsuit doesn’t keep attachments. Attach it again, then press Return.")

    expectEqual(RedoWording.historyNote(.send), nil, "nothing to say for a request that is its words alone")
    expectEqual(RedoWording.historyNote(.attachAgain(words: "x", hint: "")),
                "Attachments and selected text aren’t kept, so this request can’t be saved. Do Again puts its words in the chat and says what to add again.")
    expectEqual(RedoWording.historyNote(.attachAgain(words: nil, hint: "")),
                "Attachments and selected text aren’t kept, so this request can’t be saved. Do Again opens the chat and says what to add again.")
    expectEqual(RedoWording.historyNote(.selectAgain(.rewrite, hint: "")),
                "The selected text isn’t kept, so this request can’t be saved. Do Again says how to use Rewrite again.")

    expectEqual(RedoWording.doAgainHelp(.send), "Ask Claude the same thing again, in the same mode")
    expect(RedoWording.doAgainHelp(.selectAgain(.translate, hint: "")).hasSuffix("click Translate"))
    expect(RedoWording.doAgainHelp(.attachAgain(words: "x", hint: "")) != RedoWording.doAgainHelp(.send))
}

private func testHistoryEntriesRemember() {
    section("Requests: the history keeps where the words came from")
    let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let draft = HistoryDraft(text: "Rewrite the selected text in Notes.", mode: "act", date: date,
                             origin: .quickAction(.rewrite), attached: AttachedKinds(selections: 1))
    expectEqual(draft.entry.attachments, 1, "the number of attachments follows from their kinds")
    expect(!draft.entry.canBeSaved, "Rewrite's words can't be saved")
    let plain = HistoryDraft(text: "Tidy my desk", mode: "act", date: date)
    expect(plain.entry.canBeSaved && plain.entry.redoPlan(selectionShortcut: nil) == .send && plain.entry.origin == .user)
    expectEqual(plain.entry.attached, AttachedKinds(), "nothing attached is known as nothing")

    let log = HistoryLog(entries: [draft.entry, plain.entry,
                                   HistoryEntry(date: date, text: "What is this?", mode: "answer", attachments: 1,
                                                origin: .attachmentsAlone, attached: AttachedKinds(areas: 1))])
    let written = String(decoding: log.encoded(), as: UTF8.self)
    expect(written.contains(#""origin":"rewrite""#) && written.contains(#""origin":"user""#) && written.contains(#""attached":{"areas":1}"#),
           "kept in the file: \(written)")
    expectEqual(HistoryLog.decoded(from: log.encoded()), log, "and read back as it was")

    // Kept before the history said where words came from.
    let older = """
    {"version": 1, "entries": [
      {"text": "Rewrite the selected text in Mail.", "date": 800000000, "mode": "act", "attachments": 1},
      {"text": "Have a look at what I attached.", "date": 800000000, "mode": "act", "attachments": 2},
      {"text": "Tidy my desk", "date": 800000000, "mode": "act"},
      {"text": "Which is cheaper?", "date": 800000000, "mode": "answer", "attachments": 2}
    ]}
    """
    let read = HistoryLog.decoded(from: Data(older.utf8))?.entries ?? []
    expectEqual(read.map(\.origin), [.quickAction(.rewrite), .attachmentsAlone, .user, .user],
                "an older entry's words are known by their wording")
    expectEqual(read.map(\.attached), [nil, nil, AttachedKinds(), nil], "what kinds went with it isn't known")
    expectEqual(read.map(\.canBeSaved), [false, false, true, false])
    expectEqual(read.last?.redoPlan(selectionShortcut: nil),
                .attachAgain(words: "Which is cheaper?", hint: "Wingsuit doesn’t keep attachments. Attach them again, then press Return."))
    let mixed = """
    {"version": 1, "entries": [{"text": "x", "date": 800000000, "attachments": 1, "attached": {"files": 3}, "origin": "user"}]}
    """
    expectEqual(HistoryLog.decoded(from: Data(mixed.utf8))?.entries.first?.attachments, 3, "never fewer than the kinds add up to")

    section("Requests: a history file only partly read")
    let partly = """
    {"version": 1, "entries": [{"text": "kept", "date": 800000000}, {"date": 1}, "nonsense", {"text": "kept", "date": 800000001,
      "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF"}, {"text": "twice", "date": 800000002, "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF"}]}
    """
    let reported = HistoryLog.decodedReporting(from: Data(partly.utf8))
    expectEqual(reported?.log.entries.count, 2)
    expectEqual(reported?.leftOut, 3, "what was left out is counted: damaged, and the same one twice")
    expectEqual(HistoryLog.decodedReporting(from: log.encoded())?.leftOut, 0, "a file read whole has nothing left out")
    expect(HistoryLog.decodedReporting(from: Data("[]".utf8)) == nil)
}

private func testKeptCopies() {
    section("Copies of damaged and newer files")
    let date = Date(timeIntervalSince1970: 1_766_331_720)    // 2025-12-21 15:42:00 UTC
    let utc = TimeZone(identifier: "UTC") ?? .current
    expectEqual(KeptCopies.stamp(date, timeZone: utc), "20251221-154200")
    let stamp = KeptCopies.stamp(date)
    var taken: Set<String> = []
    let first = KeptCopies.name(base: "memory", reason: .unreadable, date: date) { taken.contains($0) }
    expectEqual(first, "memory-unreadable-\(stamp).json")
    taken.insert(first)
    let second = KeptCopies.name(base: "memory", reason: .unreadable, date: date) { taken.contains($0) }
    expectEqual(second, "memory-unreadable-\(stamp)-2.json", "never in place of an earlier copy")
    taken.insert(second)
    expectEqual(KeptCopies.name(base: "memory", reason: .unreadable, date: date) { taken.contains($0) }, "memory-unreadable-\(stamp)-3.json")
    expectEqual(KeptCopies.name(base: "history", reason: .newerVersion, date: date) { _ in false }, "history-newer-version-\(stamp).json")

    for name in [first, second, "history (unreadable).json", "history-newer-version-20261221-154200-12.json"] {
        let base = name.hasPrefix("memory") ? "memory" : "history"
        expect(KeptCopies.isCopy(name, of: base), "\(name) is a copy")
    }
    expectEqual(KeptCopies.reason(ofCopy: "history-newer-version-20261221-154200.json", of: "history"), .newerVersion)
    expectEqual(KeptCopies.reason(ofCopy: "history (unreadable).json", of: "history"), .unreadable,
                "the name an earlier test version gave a damaged history")
    for name in ["memory.json", "history.json", "memory-unreadable-2026.json", "memory-unreadable-20261221-1542.json",
                 "memory-unreadable-20261221-154200-.json", "memory-unreadable-20261221-154200-x.json",
                 "memory-unreadable-20261221-154200.txt", "notes-unreadable-20261221-154200.json", "memory (unreadable).json"] {
        let base = name.hasPrefix("notes") ? "notes-other" : name == "memory (unreadable).json" ? "history" : "memory"
        expect(!KeptCopies.isCopy(name, of: base), "\(name) is not a copy of \(base).json")
    }
    expect(!KeptCopies.isCopy(first, of: "history"), "a copy of the memory is not one of the history")
}

private func testStoredVersions() {
    section("Files a later version wrote")
    expectEqual(StoredVersion.read(from: Data(#"{"version": 2, "items": []}"#.utf8)), 2)
    expectEqual(StoredVersion.read(from: Data(#"{"items": []}"#.utf8)), nil)
    expectEqual(StoredVersion.read(from: Data(#"{"version": "two"}"#.utf8)), nil)
    expectEqual(StoredVersion.read(from: Data("not json".utf8)), nil)
    expect(StoredVersion.isNewer(2, than: 1) && !StoredVersion.isNewer(1, than: 1) && !StoredVersion.isNewer(nil, than: 1))
    expectEqual(StoredVersion.read(from: HistoryLog().encoded()), HistoryLog.writtenVersion, "the history says which it is")
    expectEqual(StoredVersion.read(from: (try? MemoryBook().encoded()) ?? Data()), MemoryBook.writtenVersion, "and so does the memory")
    expect(!MemoryReplies.unavailable.isEmpty && MemoryReplies.unavailable != MemoryReplies.switchedOff,
           "Claude is told why memory can't be changed while its file can't be opened")
}

private func testRequestsWording() {
    section("Requests: notifications say what they are for")
    let approval = DoneNotice.forApproval(request: "Email Sam", chatIsSeen: false, isOn: true, approvalSoundPlays: false)
    expectEqual(approval?.title, "Claude needs your OK", "an approval is titled as the chat and the menu bar icon say it")
    let question = DoneNotice.afterRequest(.done, reply: "Which one should I open?", request: "Open it", chatIsSeen: false,
                                           isOn: true, doneSoundPlays: false)
    expectEqual(question?.title, "Claude needs your answer", "a question in a reply waits for an answer")
    expectEqual(DoneNotice.settingTitle, "Notify me when Claude is done or needs me",
                "the switch says it is about Claude needing the user too, not only tasks being done")
    expect(DoneNotice.settingHelp.contains("Claude needs you"))
}
