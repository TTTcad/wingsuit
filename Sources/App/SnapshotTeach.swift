import AppKit
import SwiftUI

// Pictures of “Teach Wingsuit…”: the bar while it watches, the cards after it, the eye at the top of the screen, and
// a taught request in the History window.

extension Snapshots {
    static func renderTeaching(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        renderTeachingStages(state, into: folder)
        renderWatchingEye(into: folder)
        renderTaughtEntry(state, into: folder)
    }

    // MARK: Samples

    private static let mail = TaughtPlace(app: "Mail", bundleID: "com.apple.mail", window: "New Message")
    private static func field(_ name: String) -> TaughtControl { TaughtControl(kind: .textField, name: name) }

    private static func sampleNotes(_ count: Int) -> TeachNotes {
        var notes = TeachNotes()
        let events: [TaughtEvent] = [
            .appeared(mail, opened: true),
            .pressed(1, on: TaughtControl(kind: .button, name: "New Message"), button: .left, times: 1, held: [], in: mail),
            .typed("team@example.com", field: field("To"), in: mail),
            .typed("Weekly report", field: field("Subject"), in: mail),
            .typed("Hi everyone,\n\nHere is what we got done this week. The new site is live, the shop follows on Tuesday, and the photos are back from the printer.\n\nHave a good weekend!", field: field("Message body"), in: mail),
            .pressed(2, on: TaughtControl(kind: .menuBarItem, name: "File"), button: .left, times: 1, held: [], in: mail),
            .pressed(3, on: TaughtControl(kind: .menuItem, name: "Attach Files…", menus: ["File"]), button: .left, times: 1, held: [], in: mail),
            .typed(nil, field: nil, in: TaughtPlace(app: "Studio", bundleID: "com.example.studio")),
        ]
        events.prefix(count).forEach { notes.note($0) }
        return notes
    }

    static let taughtRequest = """
    Send the weekly report to the team by email.
    Before you do anything, ask me for the text of the message, and wait for my answer.
    1. Open Mail and click New Message.
    2. In To, type "team@example.com".
    3. In Subject, type "Weekly report".
    4. In the message body, type the text I gave you.
    5. Choose File › Attach Files… and attach the newest file in my Reports folder.
    """

    // MARK: The bar and the cards

    private static func renderTeachingStages(_ state: AppState, into folder: URL) {
        let teaching = state.teaching
        let panel = PanelController(defaults: state.defaults, homeKey: "teachingSnapshots")
        teaching.panel = panel
        panel.setContent(TeachRootView(app: state, teaching: teaching))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        teaching.setStateForPreview(.watching)
        panel.show(focus: false)

        var many = TeachNotes()
        for number in 1...6 { many.note(.typed("Text number \(number)", field: field("Field \(number)"), in: mail)) }
        many.setUse(.askEachTime, ofText: 2)
        var texts = sampleNotes(5)
        texts.setUse(.askEachTime, ofText: 3)
        let shots: [(String, () -> Void)] = [
            ("50-teach-watching-start", { teaching.setStateForPreview(.watching) }),
            ("50b-teach-watching", { teaching.setStateForPreview(.watching, notes: sampleNotes(2)) }),
            ("50c-teach-watching-long-names", {
                var notes = sampleNotes(7)
                notes.note(.pressed(9, on: TaughtControl(kind: .link, name: "Everything you ever wanted to know about bananas and how to bake"),
                                    button: .left, times: 1, held: [], in: TaughtPlace(app: "Safari")))
                teaching.setStateForPreview(.watching, notes: notes)
            }),
            ("50d-teach-password", { teaching.setStateForPreview(.watching, notes: sampleNotes(3), lookingAway: .password) }),
            ("50e-teach-off-limits", { teaching.setStateForPreview(.watching, notes: sampleNotes(3), lookingAway: .offLimits) }),
            ("50f-teach-esc-once", { teaching.setStateForPreview(.watching, notes: sampleNotes(5), escapeCancels: true) }),
            ("51-teach-texts", { teaching.setStateForPreview(.reviewing(why: nil), notes: texts) }),
            ("51b-teach-many-texts", { teaching.setStateForPreview(.reviewing(why: nil), notes: many) }),
            ("51c-teach-text-not-kept", {
                var notes = TeachNotes()
                notes.note(.typed(nil, field: nil, in: TaughtPlace(app: "Studio")))
                teaching.setStateForPreview(.reviewing(why: nil), notes: notes)
            }),
            ("51d-teach-stopped-by-itself", { teaching.setStateForPreview(.reviewing(why: TeachWording.timeIsUp), notes: sampleNotes(2)) }),
            ("51e-teach-stopped-with-texts", { teaching.setStateForPreview(.reviewing(why: Absence.locked.whyTeachingStopped), notes: sampleNotes(3)) }),
            ("51f-teach-text-left-out", {
                var notes = sampleNotes(5)
                notes.leaveOut(text: 2)
                notes.leaveOut(text: 3)
                teaching.setStateForPreview(.reviewing(why: nil), notes: notes)
            }),
            ("52-teach-writing", { teaching.setStateForPreview(.writing, notes: sampleNotes(5)) }),
            ("52a-teach-writing-offline", { teaching.setStateForPreview(.writing, notes: sampleNotes(5), retrying: TeachWording.retrying(.offline)) }),
            ("52b-teach-failed", {
                teaching.setStateForPreview(.failed(ClaudeFailure.classify("You've hit your session limit · resets 3:45pm").message), notes: sampleNotes(5))
            }),
            ("53-teach-request", { teaching.setStateForPreview(.written, notes: sampleNotes(5), name: "Weekly report", request: taughtRequest) }),
            ("52c-teach-no-request", {
                teaching.setStateForPreview(.failed(TeachWording.noRequest(in: "I can’t tell from these notes what the task is. Could you show me once more?")),
                                            notes: sampleNotes(5))
            }),
            ("53c-teach-request-too-long-esc", {
                teaching.setStateForPreview(.written, notes: sampleNotes(5), escapeCancels: true, name: "Weekly report",
                                            request: String(repeating: taughtRequest + "\n", count: 40))
            }),
            ("53b-teach-request-already-saved", {
                teaching.setStateForPreview(.written, notes: sampleNotes(5), name: "Weekly report", request: taughtRequest,
                                            problem: TeachWording.alreadySaved("Weekly report"))
            }),
            ("54-teach-saved", {
                teaching.setStateForPreview(.saved(SavedRequest(name: "Weekly report", text: taughtRequest, mode: "act")))
            }),
        ]
        func shoot(_ name: String) {
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 26, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        for (name, prepare) in shots {
            prepare()
            shoot(name)
        }
        // At the other chat sizes, in another colour.
        state.setAccent(.orange)
        for size in [ChatSize.small, .large] {
            state.setChatSize(size)
            teaching.setStateForPreview(.watching, notes: sampleNotes(7))
            shoot("55-teach-watching-\(size.rawValue)")
            teaching.setStateForPreview(.reviewing(why: nil), notes: texts)
            shoot("55b-teach-texts-\(size.rawValue)")
            teaching.setStateForPreview(.written, notes: sampleNotes(5), name: "Weekly report", request: taughtRequest)
            shoot("55c-teach-request-\(size.rawValue)")
        }
        state.setChatSize(.standard)
        state.setAccent(.standard)
        teaching.setStateForPreview(.off)
        panel.hide()
        teaching.panel = nil
    }

    // MARK: The eye

    /// On a light, a dark and a colourful menu bar, in a few colours.
    private static func renderWatchingEye(into folder: URL) {
        let size = ListeningDotController.windowSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let model = ListeningDotModel()
        let hosting = NSHostingView(rootView: WatchingEyeView(model: model))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        model.isOn = true
        var pictures: [NSBitmapImageRep] = []
        for accent in [AccentColor.blue, .orange, .graphite] {
            model.accent = accent
            settle(0.4)
            guard let picture = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: picture)
            pictures.append(picture)
        }
        window.orderOut(nil)
        let backdrops = [NSColor(calibratedWhite: 0.93, alpha: 1), NSColor(calibratedWhite: 0.13, alpha: 1),
                         NSColor(calibratedRed: 0.86, green: 0.36, blue: 0.62, alpha: 1)]
        let cell = CGSize(width: 64, height: 30)
        let canvasSize = NSSize(width: cell.width * CGFloat(pictures.count), height: cell.height * CGFloat(backdrops.count))
        guard let canvas = makeCanvas(size: canvasSize, scale: 4) else { return }
        draw(into: canvas) {
            for (row, backdrop) in backdrops.enumerated() {
                backdrop.setFill()
                NSRect(x: 0, y: CGFloat(row) * cell.height, width: canvasSize.width, height: cell.height).fill()
                for (column, picture) in pictures.enumerated() {
                    picture.draw(in: NSRect(x: CGFloat(column) * cell.width + (cell.width - size.width) / 2,
                                            y: CGFloat(row) * cell.height + (cell.height - size.height) / 2, width: size.width, height: size.height),
                                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        write(canvas, to: folder.appendingPathComponent("56-teach-eye.png"))
    }

    // MARK: History

    private static func renderTaughtEntry(_ state: AppState, into folder: URL) {
        let now = Date()
        let entry = HistoryEntry.taught("Weekly report", mode: "act", date: now.addingTimeInterval(-600))
        state.history.setEntriesForPreview([entry, HistoryEntry(date: now.addingTimeInterval(-4000), text: "Tidy my Downloads folder", mode: "act",
                                                                model: "Sonnet 5.6", reply: "Your Downloads folder is tidy.")])
        let selection = HistorySelection()
        selection.id = entry.id
        let window = HistoryWindow(contentRect: NSRect(origin: .zero, size: HistoryWindowController.size),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: HistoryView(app: state, history: state.history, selection: selection, now: now))
        window.setContentSize(HistoryWindowController.size)
        window.orderFrontRegardless()
        for (name, appearance) in [("57-history-taught", NSAppearance.Name.aqua), ("57b-history-taught-dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            settle(0.6)
            write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(appearance)),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        window.orderOut(nil)
        state.history.setEntriesForPreview([])
    }
}
