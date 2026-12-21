import Foundation

// Unit tests for names and labels the user sees in more than one place. Called from main.swift.

func runUXTests() {
    testSharedNames()
    testMemoryRowWording()
}

private func testSharedNames() {
    section("Names said the same way everywhere")
    expectEqual(Wording.askAboutArea, "Ask About an Area", "asking about an area has one name, in title case as menus write it")
    expectEqual(Wording.openSystemSettings, "Open System Settings",
                "a button that leaves for System Settings says so, never just “Open Settings”")
    expectEqual(Wording.changeShortcut, "Change Shortcut…", "the button for a shortcut another app uses says what it is for")
}

private func testMemoryRowWording() {
    section("The buttons beside a memory")
    expectEqual(MemoryRowWording.editLabel("I like short, friendly replies"), "Edit “I like short, friendly replies”",
                "Edit says which memory it is for")
    expectEqual(MemoryRowWording.deleteLabel("Their dog is called Biscuit"), "Delete “Their dog is called Biscuit”",
                "and so does Delete")
    expect(MemoryRowWording.deleteLabel("Uses Safari") != MemoryRowWording.deleteLabel("Uses Chrome"),
           "two memories' buttons are told apart")
    expectEqual(MemoryRowWording.editHelp, "Edit this memory")
    expectEqual(MemoryRowWording.deleteHelp, "Delete this memory")

    // Long ones are cut after a whole word.
    let long = "Keeps work documents in the Projects folder in iCloud Drive, sorted by year and client"
    expectEqual(MemoryRowWording.deleteLabel(long), "Delete “Keeps work documents in the Projects folder in iCloud Drive…”",
                "a long memory is cut after a whole word, with “…”")
    expectEqual(MemoryRowWording.shortened("Keeps work documents in the Projects folder", limit: 36),
                "Keeps work documents in the Projects…", "cut just before a space, the last word stays")
    expectEqual(MemoryRowWording.shortened("Calls the blue folder Taxes, always", limit: 28),
                "Calls the blue folder Taxes…", "no comma is left before the “…”")
    expectEqual(MemoryRowWording.shortened("Pneumonoultramicroscopicsilicovolcanoconiosis is long", limit: 10),
                "Pneumonoul…", "a single word longer than the limit is cut where it must be")
    expectEqual(MemoryRowWording.shortened("- Prefers metric units, always - even for recipes", limit: 31),
                "- Prefers metric units, always…", "only the end is tidied: what the memory starts with stays")
    expectEqual(MemoryRowWording.shortened("Two\nlines", limit: 40), "Two lines", "on one line")
    expectEqual(MemoryRowWording.shortened("Exactly ten", limit: 11), "Exactly ten", "what fits is left whole")
    expect(MemoryRowWording.deleteLabel(String(repeating: "word ", count: 80)).count <= "Delete “”…".count + MemoryRowWording.labelLength,
           "a button's name stays short, however long the memory")

    // The question before deleting one.
    expectEqual(MemoryRowWording.deleteQuestion, "Delete this memory?")
    expectEqual(MemoryRowWording.deleteDetail("Their dog is called Biscuit"),
                "This deletes “Their dog is called Biscuit” from what Claude remembers about you. It can’t be undone.",
                "the question says which memory, and that it is for good")
    let detail = MemoryRowWording.deleteDetail(String(repeating: "Something long to remember ", count: 12))
    expect(detail.contains("…”") && detail.count < 220, "a long memory is cut short in the question too: \(detail.count) characters")
}
