import AppKit
import SwiftUI

// Pictures of what the user sees while Claude works in the background: the pill at the top of the screen, and the chat.

extension Snapshots {
    static func renderBackground(into folder: URL, defaults: UserDefaults) {
        renderPill(into: folder)
        renderPillInMenuBar(into: folder)
        renderChatInBackground(into: folder, defaults: defaults)
    }

    /// The pill as a picture, at a scale.
    private static func pill(_ words: String, _ accent: AccentColor, scale: CGFloat, isInTheWay: Bool = false) -> NSBitmapImageRep? {
        let model = BackgroundPillModel()
        model.accent = accent
        model.isInTheWay = isInTheWay
        let hosting = NSHostingView(rootView: BackgroundPillView(words: words, model: model, scale: scale))
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        model.isOn = true
        settle(0.35)
        hosting.layoutSubtreeIfNeeded()
        guard let picture = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: picture)
        return picture
    }

    /// In several accent colours and sizes, on a light, a dark and a colourful menu bar.
    private static func renderPill(into folder: URL) {
        func working(_ app: String?) -> String { BackgroundWording.working(in: app) }
        let looks: [(words: String, accent: AccentColor, size: ChatSize)] = [
            (working(nil), .blue, .standard), (working("Notes"), .blue, .standard), (BackgroundWording.needsScreen, .blue, .standard),
            (working("Visual Studio Code"), .purple, .standard), (working("Aperçu"), .orange, .standard), (working("メモ"), .green, .standard),
            (working("Notes"), .graphite, .small), (working("Notes"), .pink, .large), (working("An App With a Name That Goes On and On"), .custom(0xFFD60A), .standard),
        ]
        let pictures = looks.compactMap { pill($0.words, $0.accent, scale: BackgroundPillPlacement.scale(chosen: $0.size.scale, menuBarHeight: 24, notchHeight: 0)) }
        let cell = CGSize(width: 260, height: 24)
        let backdrops: [[NSColor]] = [
            [NSColor(calibratedWhite: 0.94, alpha: 1)], [NSColor(calibratedWhite: 0.14, alpha: 1)],
            [NSColor(srgbRed: 0.98, green: 0.62, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.86, green: 0.36, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.30, green: 0.52, blue: 0.95, alpha: 1)],
        ]
        let gap: CGFloat = 8
        let size = CGSize(width: cell.width * CGFloat(backdrops.count), height: (cell.height + gap) * CGFloat(pictures.count))
        guard let canvas = makeCanvas(size: size, scale: 3) else { return }
        draw(into: canvas) {
            NSColor.gray.setFill()
            NSRect(origin: .zero, size: size).fill()
            for (row, picture) in pictures.enumerated() {
                for (column, colors) in backdrops.enumerated() {
                    let bar = NSRect(x: CGFloat(column) * cell.width, y: size.height - CGFloat(row + 1) * (cell.height + gap) + gap / 2, width: cell.width, height: cell.height)
                    if colors.count == 1 { colors[0].setFill(); bar.fill() } else { NSGradient(colors: colors)?.draw(in: bar, angle: 0) }
                    picture.draw(in: NSRect(x: (bar.midX - picture.size.width / 2).rounded(), y: (bar.midY - picture.size.height / 2).rounded(),
                                            width: picture.size.width, height: picture.size.height),
                                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        write(canvas, to: folder.appendingPathComponent("80-background-pill.png"))
    }

    /// Where it is on the screen: in the middle of the menu bar, below a notch, and as the pointer comes near.
    private static func renderPillInMenuBar(into folder: URL) {
        renderPill(BackgroundWording.working(in: "Notes"), inMenuBarsOf: 1440, [(false, 0, false), (true, 0, false), (true, 37, false), (false, 0, true)],
                   name: "81-background-pill-in-the-menu-bar", into: folder)
    }

    /// At the top of screens of a width, one below the other: light or dark, with a notch of a height or none, and with the pointer near or not.
    static func renderPill(_ words: String, inMenuBarsOf width: CGFloat, _ scenes: [(dark: Bool, notch: CGFloat, near: Bool)], name: String, into folder: URL) {
        let size = CGSize(width: width, height: 120)
        guard let canvas = makeCanvas(size: CGSize(width: size.width, height: (size.height + 10) * CGFloat(scenes.count)), scale: 2) else { return }
        draw(into: canvas) {
            for (index, scene) in scenes.enumerated() {
                let area = NSRect(x: 0, y: (size.height + 10) * CGFloat(scenes.count - 1 - index), width: size.width, height: size.height)
                NSColor(srgbRed: 0.36, green: 0.56, blue: 0.86, alpha: 1).setFill()
                area.fill()
                let barHeight: CGFloat = scene.notch > 0 ? 37 : 24
                let bar = NSRect(x: 0, y: area.maxY - barHeight, width: area.width, height: barHeight)
                NSColor(calibratedWhite: scene.dark ? 0.12 : 0.96, alpha: 0.9).setFill()
                bar.fill()
                let ink: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 13), .foregroundColor: scene.dark ? NSColor.white : .black]
                ("  Pages   File   Edit   Insert   Format   Arrange   View   Window   Help" as NSString)
                    .draw(at: NSPoint(x: 20, y: bar.midY - 8), withAttributes: ink)
                ("Mon Dec 21  9:41 AM" as NSString).draw(at: NSPoint(x: area.maxX - 150, y: bar.midY - 8), withAttributes: ink)
                if scene.notch > 0 {
                    NSColor.black.setFill()
                    NSBezierPath(roundedRect: NSRect(x: area.midX - 95, y: area.maxY - scene.notch, width: 190, height: scene.notch + 12), xRadius: 10, yRadius: 10).fill()
                }
                let scale = BackgroundPillPlacement.scale(chosen: 1, menuBarHeight: barHeight, notchHeight: scene.notch)
                guard let picture = pill(words, .blue, scale: scale, isInTheWay: scene.near) else { continue }
                let frame = BackgroundPillPlacement.frame(size: picture.size, screen: area, menuBarHeight: barHeight, notchHeight: scene.notch)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
                picture.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        write(canvas, to: folder.appendingPathComponent("\(name).png"))
    }

    /// The chat while Claude works in another app, and as it asks for the screen.
    private static func renderChatInBackground(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)
        defer { panel.hide() }
        ready(state)

        let conversation: [TranscriptItem.Kind] = [
            .user("In the background, add milk and eggs to my shopping list in Notes"),
            .action(title: "Working in Notes", symbol: "macwindow.on.rectangle", state: .done),
            .action(title: "Opening the shopping list", symbol: "cursorarrow.click", state: .done),
            .action(title: "Typing “Milk”", symbol: "keyboard", state: .running),
        ]
        let question = BackgroundWording.takeOver("Photos", why: "the photo has to be dragged into the album")
        // With the keyboard, as after the shortcut, Esc stops Claude from the chat, and it says so.
        for (name, size, approval, app, needsScreen, hasKeyboard) in [
            ("82-chat-in-the-background", ChatSize.standard, nil, "Notes", false, false), ("82a-chat-in-the-background-large", .large, nil, "Notes", false, false),
            ("82b-chat-as-it-begins", .standard, nil, nil, false, false), ("82c-chat-in-the-background-with-the-keyboard", .standard, nil, "Notes", false, true),
            ("83-chat-asks-for-the-screen", .standard, question, "Notes", false, false), ("83a-chat-asks-with-the-keyboard", .standard, question, "Notes", false, true),
            ("84-chat-needs-the-screen", .standard, nil, "Notes", true, false),
        ] as [(String, ChatSize, String?, String?, Bool, Bool)] {
            state.setChatSize(size)
            state.setStateForPreview(items: app == nil ? [conversation[0]] : conversation, phase: .working, statusLine: app == nil ? "Thinking…" : "Typing…", approval: approval)
            state.setBackgroundForPreview(app, needsScreen: needsScreen, chatHasKeyboard: hasKeyboard)
            state.typesWhileWorking = hasKeyboard
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar), to: folder.appendingPathComponent("\(name).png"))
        }
        state.setChatSize(.standard)
        state.setBackgroundForPreview(nil, isOn: false)
    }
}
