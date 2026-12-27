import AppKit
import SwiftUI

// Pictures of what the user sees of helpers: the lines in the chat, the menu, the pill, the cursors and the switch in Settings.

extension Snapshots {
    static func renderHelpers(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        state.setAccent(.standard)
        ready(state)
        renderChatWithHelpers(state, into: folder, defaults: defaults)
        renderMenuWithHelpers(state, into: folder)
        for (name, words) in [("89-helpers-pill", HelperWording.pill(["Calendar", "Contacts"])), ("89a-helpers-pill-long-names", HelperWording.pill(["Visual Studio Code", "Microsoft PowerPoint"])),
                              ("89b-helpers-pill-three-apps", HelperWording.pill(["Notes", "Calendar", "Contacts"]))] {
            renderPill(words, inMenuBarsOf: 1280, [(false, 0, false), (true, 0, false), (true, 32, false)], name: name, into: folder)
        }
        renderHelperCursors(into: folder)
        renderHelperSetting(state, into: folder)
    }

    private static let sampleHelpers = [
        HelperOnShow(id: 1, number: 1, seat: 0, app: "Calendar", label: "Adding the birthdays", step: "Typing “Sam’s birthday”"),
        HelperOnShow(id: 2, number: 2, seat: 1, app: "Contacts", label: "Adding the guests"),
    ]

    private static func renderChatWithHelpers(_ state: AppState, into folder: URL, defaults: UserDefaults) {
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)
        defer { panel.hide() }

        let conversation: [TranscriptItem.Kind] = [
            .user("Put the ten birthdays on this list into Calendar, add the guests to Contacts, and make a shopping list in Notes"),
            .action(title: "Working in Notes", symbol: "macwindow.on.rectangle", state: .done),
            .action(title: "Making a new note", symbol: "cursorarrow.click", state: .running),
        ]
        // Long enough to scroll, with one that has ended.
        let long = conversation.dropLast() + (1...9).map { .action(title: "Typing “Candles, \($0) of 9”", symbol: "keyboard", state: .done) }
            + [.action(title: HelperWording.row(app: "Contacts", label: "Adding the guests"), symbol: "person.2", state: .done)]
        let question = "Empty the list “Party” in Notes"
        let files = FilePreview(summary: "Pictures for the invitation", groups: [.init(symbol: "arrow.right", title: "Into “Invitation”", lines: ["Garden.jpg", "Cake.jpg", "Balloons.jpg"])])
        let wordy = [HelperOnShow(id: 3, number: 1, seat: 0, app: "Microsoft PowerPoint", label: "Slides",
                                  step: "Writing the title of the slide about everything that has happened in the garden since the spring"), sampleHelpers[1]]
        func shoot(_ name: String, _ size: ChatSize, _ items: [TranscriptItem.Kind], _ helpers: [HelperOnShow], approval: String? = nil, files: FilePreview? = nil) {
            state.setChatSize(size)
            state.setStateForPreview(items: items, phase: .working, statusLine: approval == nil ? "Clicking…" : "Waiting for your OK…", approval: approval, files: files)
            state.setBackgroundForPreview("Notes")
            state.showHelpers(helpers)
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar), to: folder.appendingPathComponent("\(name).png"))
        }
        for (letter, size) in [("", ChatSize.standard), ("-small", .small), ("-large", .large)] {
            shoot("87-helpers-one\(letter)", size, conversation, [sampleHelpers[0]])
            shoot("87a-helpers-two\(letter)", size, conversation, sampleHelpers)
            shoot("87b-helpers-with-a-question\(letter)", size, conversation, sampleHelpers, approval: question)
            shoot("87c-helpers-with-a-question-about-files\(letter)", size, Array(long), sampleHelpers, approval: "Move 3 files into “Invitation”", files: files)
            shoot("87d-helpers-long-conversation\(letter)", size, Array(long), wordy)
        }
        // The colours keep out of the way of the accent.
        for accent in [AccentColor.orange, .green, .purple, .custom(0xFF9500)] {
            state.setAccent(accent)
            shoot("87e-helpers-accent-\(accent.rawValue)", .standard, conversation, sampleHelpers)
        }
        state.setAccent(.standard)
        state.setChatSize(.standard)
    }

    private static func renderMenuWithHelpers(_ state: AppState, into folder: URL) {
        state.showHelpers([sampleHelpers[0]])
        let one = MenuPicture.rows(of: state)
        state.showHelpers(sampleHelpers)
        let two = MenuPicture.rows(of: state)
        renderMenus([one, two], names: (light: "88-helpers-menu", dark: "88a-helpers-menu-dark"), into: folder)
        state.showHelpers([])
        state.setBackgroundForPreview(nil, isOn: false)
        state.setStateForPreview()
    }

    /// Claude's own and those of two helpers, with what they say, for each accent colour, on light and on dark.
    private static func renderHelperCursors(into folder: URL) {
        let accents = AccentColor.allCases + [.custom(0xFFD60A), .custom(0x2BB673)]
        let row: CGFloat = 70, column: CGFloat = 230
        let size = NSSize(width: column * 6, height: row * CGFloat(accents.count))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        window.contentView = content
        window.orderFrontRegardless()
        var cursors: [ClaudeCursor] = []
        for (index, accent) in accents.enumerated() {
            for half in 0..<2 {
                let looks = [(accent, "Making a new note"), (accent.helper(seat: 0), "Adding the birthdays"), (accent.helper(seat: 1), "Adding the guests")]
                for (place, look) in looks.enumerated() {
                    let cursor = ClaudeCursor()
                    cursor.view.frame = content.bounds
                    content.addSubview(cursor.view)
                    cursor.accent = look.0
                    cursor.reducesMotion = true
                    cursor.go(to: CGPoint(x: CGFloat(half * 3 + place) * column + 24, y: CGFloat(index) * row + 16), saying: look.1)
                    cursors.append(cursor)
                }
            }
        }
        settle(0.4)
        write(compose(view: content, cornerRadius: 0, margin: 0, backdrop: .desktop), to: folder.appendingPathComponent("89c-helpers-cursors.png"))
        cursors.forEach { $0.leaveAtOnce() }
        window.orderOut(nil)
    }

    /// The switch, on, and what it says with an ask level that leaves no room for helpers.
    private static func renderHelperSetting(_ state: AppState, into folder: URL) {
        let window = settingsWindow(state, recorder: ShortcutRecorder(app: state))
        defer { window.orderOut(nil) }
        state.settingsTabs.show(.claude)
        let (level, wasOn) = (state.askLevel, state.usesHelpers)
        state.setUsesHelpers(true)
        shootSettings(window, "88b-helpers-setting", .aqua, into: folder)
        shootSettings(window, "88c-helpers-setting-dark", .darkAqua, into: folder)
        state.setAskLevel(.changes)
        shootSettings(window, "88d-helpers-setting-asks-often", .aqua, into: folder)
        shootSettings(window, "88e-helpers-setting-asks-often-dark", .darkAqua, into: folder)
        state.setAskLevel(level)
        state.setUsesHelpers(wasOn)
    }
}
