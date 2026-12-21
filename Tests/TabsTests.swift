import Foundation

// Unit tests for the tabs of the Settings window. Called from main.swift.

func runTabsTests() {
    testSettingsTabs()
}

private func testSettingsTabs() {
    section("Settings tabs")
    expectEqual(SettingsTab.allCases.map(\.title), ["General", "Voice", "Claude", "Memory", "Privacy", "Saved"],
                "the tabs, in the order the tab bar shows them")
    expectEqual(Set(SettingsTab.allCases.map(\.symbol)).count, SettingsTab.allCases.count, "each tab has a symbol of its own")
    expect(SettingsTab.allCases.allSatisfy { !$0.symbol.isEmpty && !$0.title.isEmpty }, "every tab has a title and a symbol")
    expectEqual(Set(SettingsTab.allCases.map(\.id)).count, SettingsTab.allCases.count, "and an id of its own")

    // The tab chosen last is kept by its name.
    for tab in SettingsTab.allCases {
        expectEqual(SettingsTab(saved: tab.rawValue), tab, "\(tab.title) is read back as it was kept")
    }
    expectEqual(SettingsTab(saved: nil), .general, "the first time, Settings opens at General")
    expectEqual(SettingsTab.first, .general, "General is the first tab")
    expectEqual(SettingsTab(saved: "shortcuts"), .general, "a tab that is no longer there opens General")
    expectEqual(SettingsTab(saved: ""), .general, "so does nothing at all")
    expectEqual(SettingsTab(saved: "Voice"), .general, "names are kept as they are written, in lower case")

    // ⌃Tab and ⌃⇧Tab go round.
    expectEqual(SettingsTab.general.moved(by: 1), .voice, "⌃Tab goes to the next tab")
    expectEqual(SettingsTab.saved.moved(by: 1), .general, "and from the last one back to the first")
    expectEqual(SettingsTab.general.moved(by: -1), .saved, "⌃⇧Tab goes back, from the first to the last")
    expectEqual(SettingsTab.memory.moved(by: -1), .claude, "and to the one before")
    expectEqual(SettingsTab.voice.moved(by: 0), .voice, "not moving stays put")
    expectEqual(SettingsTab.claude.moved(by: SettingsTab.allCases.count), .claude, "going all the way round comes back")
    expectEqual(SettingsTab.claude.moved(by: -13), .voice, "however far back it goes")
    expectEqual(SettingsTab.claude.moved(by: 13), .memory, "or forward")
    let visited = (0..<SettingsTab.allCases.count).map { SettingsTab.general.moved(by: $0) }
    expectEqual(visited, SettingsTab.allCases, "pressing ⌃Tab again and again visits every tab once, in order")
}
