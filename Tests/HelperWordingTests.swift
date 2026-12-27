import Foundation

// What the user reads about helpers.

func runHelperWordingTests() {
    testHelperLines()
    testWhereHelpersWork()
    testHelperSetting()
    testHelpersInTheGuide()
}

private func helper(_ app: String, _ label: String, step: String? = nil) -> HelperOnShow {
    HelperOnShow(id: 7, number: 1, seat: 0, app: app, label: label, step: step)
}

private func testHelperLines() {
    section("Helpers: the lines in the chat, the menu and the history")
    expectEqual(HelperWording.line(helper("Notes", "Adding the list")), "Notes: Adding the list", "what it is to do, until it says more")
    expectEqual(HelperWording.line(helper("Notes", "Adding the list", step: "Adding milk")), "Notes: Adding milk", "then what it does right now")
    expectEqual(HelperWording.line(helper("メモ", "リストを追加")), "メモ: リストを追加")
    expectEqual(HelperWording.row(app: "Notes", label: "Adding the list"), "Helper in Notes: Adding the list")
    expectEqual(HelperWording.row(app: "Notes", label: ""), "Helper in Notes", "with nothing said, no colon hangs there")
    expectEqual(HelperWording.waiting(1), "Waiting for the helper…")
    expectEqual(HelperWording.waiting(2), "Waiting for the helpers…")
    let past = HelperWording.historyLine(app: "Notes")
    expectEqual(past, "A helper worked in Notes in the background", "what it was to do could say what it typed")
}

private func testWhereHelpersWork() {
    section("Helpers: where they work, in the pill and on the menu bar icon")
    expectEqual(HelperWording.pill([]), BackgroundWording.working(in: nil))
    expectEqual(HelperWording.tip([]), BackgroundWording.tip(nil))
    for app in ["Notes", "メモ", "Visual Studio Code", "An App With a Name That Goes On and On"] {
        expectEqual(HelperWording.pill([app]), BackgroundWording.working(in: app), "with one app, just as without helpers: \(app)")
        expectEqual(HelperWording.tip([app]), BackgroundWording.tip(app), app)
    }
    expectEqual(HelperWording.pill(["Notes", "Safari"]), "Working in Notes and Safari")
    expectEqual(HelperWording.pill(["Safari", "Notes"]), "Working in Safari and Notes", "in the order given")
    expectEqual(HelperWording.pill(["Fourteen Chars", "Fifteen of them"]), "Working in Fourteen Chars and Fifteen of the…", "two long names are cut")
    let long = HelperWording.pill(["An App With a Name That Goes On and On", "Another One With a Name Like That"])
    expect(long.count <= "Working in  and ".count + 2 * 15 && long.components(separatedBy: "…").count == 3, "so that both have room: \(long)")
    expectEqual(HelperWording.pill(["Notes", "Safari", "Mail"]), "Working in 3 apps")

    expectEqual(HelperWording.tip(["Notes", "Safari"]), "Wingsuit: Claude is working in Notes and Safari, in the background")
    expectEqual(HelperWording.tip(["Notes", "Safari", "Mail"]), "Wingsuit: Claude is working in Notes, Safari and Mail, in the background")
    let name = "An App With a Name That Goes On and On"
    expect(HelperWording.tip([name, "Notes"]).contains(name), "there is room for whole names there")
}

private func testHelperSetting() {
    section("Helpers: the switch in Settings")
    let plain = HelperWording.settingDetail(.standard)
    for level in AskLevel.allCases {
        let detail = HelperWording.settingDetail(level)
        expect(detail.hasPrefix(plain), "it says the same first: \(level.rawValue)")
        expectEqual(detail != plain, level == .changes || level == .everyAction, "and more where there are no helpers: \(level.rawValue)")
        expectEqual(detail == plain, level.allowsHelpers, level.rawValue)
        expect(detail.hasSuffix("."), level.rawValue)
    }
    expect(plain.contains("use more of your Claude plan") && plain.contains("Small requests Claude still does alone"), "what it costs, and when it changes nothing")

    // As everywhere: curly quotes, and no dash as punctuation.
    let shown = AskLevel.allCases.map(HelperWording.settingDetail) + [HelperWording.settingTitle, HelperWording.waiting(1), HelperWording.waiting(2), HelperWording.historyLine(app: "Notes"),
                 HelperWording.tip(["Notes", "Safari"]), HelperWording.pill(["Notes", "Safari"]), HelperWording.row(app: "Notes", label: "Adding milk")]
    for words in shown { expect(!words.contains { "'\"—–".contains($0) } && !words.contains("  "), words) }
}

private func testHelpersInTheGuide() {
    section("Helpers: what the guide says of them")
    guard let guide = try? String(contentsOfFile: "docs/guide.md", encoding: .utf8), let readme = try? String(contentsOfFile: "README.md", encoding: .utf8) else {
        return expect(false, "the guide and the README are there")
    }
    let lines = guide.components(separatedBy: "\n")
    expect(lines.contains { $0.hasPrefix("**It can get helpers.**") && $0.contains("**\(HelperWording.settingTitle)**") }, "how to turn them on, by the name the switch has")
    expect(lines.contains { $0.hasPrefix("| **Claude** |") && $0.contains("**\(HelperWording.settingTitle)**") }, "and that it is in Settings")
    expect(lines.contains { $0.hasPrefix("**What goes to Claude.**") && $0.contains("With helpers, each gets its part") }, "what a helper gets")
    expect(readme.contains("With helpers, each gets its part of your request, what’s in the window it works in"), "in the README, too")
    expect(guide.contains("one or two of them to helpers") && Helpers.atOnce == 2, "how many there can be")
    expect(guide.contains("mcp-helper-*.json"), "and the file each leaves on the Mac while it works")
}
