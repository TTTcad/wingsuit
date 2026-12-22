#if DEBUG
import AppKit
import CoreImage

// A small made-up Mac for the self-test group "real-claude": a screen with a few windows, drawn by StageCanvas, that
// changes with what is clicked, typed, dragged and chosen. Claude's actions reach it as the events that Wingsuit would
// send, so everything between the two is the app itself. The apps on it are in StageApps.swift.

/// An app with one window on the made-up Mac.
@MainActor
class StageApp {
    let name: String
    let bundleID: String
    let processID: pid_t
    /// Which of the app's windows it is, should there be several: each is a StageApp of its own, and 0 is its icon in the Dock.
    var window = 0
    /// Its icon in the Dock.
    let icon: (symbol: String, color: NSColor)
    var frame: CGRect
    var title: String { "" }
    var isOpen = true
    /// Its window fills the screen, and there is no menu bar and no Dock.
    var isFullScreen: Bool { false }
    /// It has taken over the mouse, as games do.
    var hidesPointer: Bool { false }
    /// Its own menus. The Apple menu and the one named after the app come by themselves.
    var menus: [StageMenuItem] { [] }
    /// What is in its window and not in the list of its controls, by its place, as with buttons an app draws itself.
    var unlisted: Set<String> = []
    /// Where a click in the background does nothing, and the menu items that are dimmed while it isn't in front.
    var ignoredBeside: Set<String> = []
    var dimmedBeside: Set<String> = []
    /// The Mac it is on.
    weak var mac: StageMac?

    init(_ name: String, _ bundleID: String, _ processID: pid_t, icon: (String, NSColor), frame: CGRect) {
        self.name = name
        self.bundleID = bundleID
        self.processID = processID
        self.icon = icon
        self.frame = frame
    }

    /// Its window, at `frame`. The names of the places it draws are its own: the Mac adds the app's name.
    func draw(_ canvas: StageCanvas, isInFront: Bool) {}
    func clicked(_ place: String, _ press: StagePress) {}
    func dragged(from place: String, to other: String?, by distance: CGSize) {}
    func typed(_ text: String) {}
    /// A key or a shortcut, such as “return”, “tab” or “cmd+a”.
    func pressed(_ keys: String) {}
    /// A key that was held for longer than a press takes.
    func held(_ key: String, with others: [String], for seconds: Double) {}
    func turned(right: Double, down: Double) {}
    func scrolled(down lines: Int) {}
    func chose(_ path: [String]) {}
    func opened(_ address: URL) {}
    /// What Accessibility tells of its window, besides that it is there (StageBackground.swift).
    var controls: [StageControl] { [] }
    /// A field of these has another text now.
    func filled(_ place: String, with text: String) {}
}

/// How something was clicked.
struct StagePress {
    var count = 1
    var isRight = false
    var modifiers: Set<String> = []
    var seconds = 0.0
}

/// A menu, or an item in one.
struct StageMenuItem {
    var title: String
    var keys = ""
    var isEnabled = true
    var isChecked = false
    var items: [StageMenuItem] = []

    static let line = StageMenuItem(title: "")
}

@MainActor
final class StageMac {
    /// Front to back.
    private(set) var apps: [StageApp]
    /// Where the user has their pointer.
    let pointer: CGPoint
    /// What the clock in the menu bar says.
    private let clock: String
    /// Everything that was done to it, in order, such as “click Mail|Send” or “menu Format › Make Plain Text”.
    private(set) var deeds: [String] = []
    /// Called with each of them, once it has been done.
    var onDeed: (String) -> Void = { _ in }
    /// The apps that have come to the front, one after the other.
    private(set) var cameForward: [String] = []
    var onFront: ((StageApp) -> Void)?
    /// Its windows as an app that works in the background gets at them, once one does.
    private(set) lazy var access = StageAccess(self)
    private var isWorkedInBeside = false
    private var isToRefresh = false

    private var canvas: StageCanvas?
    private var openMenu: String?
    /// Dark Mode is on.
    var isDark = false { didSet { changed() } }

    init(_ apps: [StageApp], pointer: CGPoint = CGPoint(x: 905, y: 655), now: Date = Date()) {
        self.apps = apps
        self.pointer = pointer
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d  h:mm a"
        clock = formatter.string(from: now)
        for app in apps { app.mac = self }
    }

    var front: StageApp? { apps.first { $0.isOpen } }
    private var isFullScreen: Bool { front?.isFullScreen == true }

    func app(_ name: String) -> StageApp? {
        apps.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Something has changed: the next picture shows it. Letters come one by one, and the windows are looked through once for many of them.
    func changed() {
        canvas = nil
        guard isWorkedInBeside, !isToRefresh else { return }
        isToRefresh = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.isToRefresh = false
            self?.access.refresh()
        }
    }

    func workBeside() { isWorkedInBeside = true }

    func did(_ deed: String) {
        // Letters come one by one.
        if let start = ["type ", StageAccess.beside + "type "].first(where: { deed.hasPrefix($0) && deeds.last?.hasPrefix($0) == true }) {
            deeds[deeds.count - 1] += deed.dropFirst(start.count)
        } else if deed != deeds.last || !deed.hasPrefix(StageAccess.beside + "fill ") {
            deeds.append(deed)
        }
        changed()
        onDeed(deed)
    }

    func bringForward(_ app: StageApp) {
        guard let index = apps.firstIndex(where: { $0 === app }) else { return }
        let isNew = front !== app
        apps.insert(apps.remove(at: index), at: 0)
        app.isOpen = true
        changed()
        guard isNew else { return }
        cameForward.append(app.name)
        onFront?(app)
    }

    /// Opens behind what is in front.
    func openBeside(_ name: String) -> StageApp {
        if let app = app(name), app.isOpen { return app }
        did(StageAccess.beside + "open \(name)")
        let app = app(name) ?? add(name)
        app.isOpen = true
        changed()
        return app
    }

    // MARK: Pictures

    private func drawn() -> StageCanvas? {
        if canvas == nil { canvas = StageCanvas.drawn(draw) }
        return canvas
    }

    /// The whole screen, in as many pixels as a screenshot of one this size has.
    func screenshot() -> CGImage? {
        let size = ImageSizing.screenshotSize(width: Int(StageCanvas.size.width) * 2, height: Int(StageCanvas.size.height) * 2)
        return drawn()?.image(width: size.width, height: size.height).flatMap(inItsMode)
    }

    /// In Dark Mode, everything is drawn light and then turned around: what is light becomes dark, and colours stay.
    private func inItsMode(_ picture: CGImage) -> CGImage? {
        guard isDark else { return picture }
        let turned = CIImage(cgImage: picture).applyingFilter("CIColorInvert").applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi])
        return CIContext().createCGImage(turned, from: turned.extent)
    }

    /// One window by itself, also while others cover it.
    func picture(of app: StageApp, closely: Bool) -> CGImage? {
        let frame = app.frame
        let size = closely ? ImageSizing.screenshotSize(width: Int(frame.width) * 2, height: Int(frame.height) * 2) : (width: Int(frame.width), height: Int(frame.height))
        return StageCanvas.drawn { canvas in
            canvas.fill(frame, .white)
            app.draw(canvas, isInFront: app === front)
        }?.image(width: size.width, height: size.height, area: frame).flatMap(inItsMode)
    }

    /// The middle of a place, by its name, such as “Mail|Send”.
    func middle(of place: String) -> CGPoint? {
        drawn()?.places.last { $0.name == place }.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
    }

    private func draw(_ canvas: StageCanvas) {
        let screen = CGRect(origin: .zero, size: StageCanvas.size)
        canvas.shaded(screen, from: NSColor(srgbRed: 0.36, green: 0.52, blue: 0.80, alpha: 1), to: NSColor(srgbRed: 0.86, green: 0.74, blue: 0.80, alpha: 1))
        for (index, app) in apps.enumerated().reversed() where app.isOpen {
            // Behind an app in full screen, nothing shows.
            if isFullScreen, app !== front { continue }
            let first = canvas.places.count
            canvas.place("window", app.frame)
            app.draw(canvas, isInFront: app === front && index >= 0)
            canvas.rename(from: first) { "\(app.name)|\($0)" }
        }
        guard !isFullScreen else { return }
        drawDock(canvas)
        drawMenuBar(canvas)
        if front?.hidesPointer != true { drawPointer(canvas) }
    }

    /// In the Dock, but not on this Mac otherwise: each opens with an empty window.
    private static let others: [(name: String, symbol: String, color: NSColor)] = [("Calendar", "calendar", .stageRed), ("Notes", "note.text", .stageOrange), ("Photos", "photo.on.rectangle", .systemPurple),
                                                                                   ("Music", "music.note", .systemPink), ("Reminders", "checklist", .stageSoft)]

    private func drawDock(_ canvas: StageCanvas) {
        let side: CGFloat = 48, gap: CGFloat = 8
        // The Finder is always the first, and an app that was opened since is the last.
        let known = apps.filter { app in app.window == 0 && !Self.others.contains { $0.name == app.name } }.sorted { ($0.name == "Finder" ? 0 : 1, $0.processID) < ($1.name == "Finder" ? 0 : 1, $1.processID) }
        let icons = known.map { ($0.name, $0.icon.symbol, $0.icon.color) } + Self.others
        let width = CGFloat(icons.count) * (side + gap) + gap
        let dock = CGRect(x: (StageCanvas.size.width - width) / 2, y: StageCanvas.size.height - side - 2 * gap - 5, width: width, height: side + 2 * gap)
        canvas.fill(dock, NSColor(white: 1, alpha: 0.45), radius: 18)
        canvas.outline(dock, NSColor(white: 1, alpha: 0.5), radius: 18)
        for (index, (name, symbol, color)) in icons.enumerated() {
            let icon = CGRect(x: dock.minX + gap + CGFloat(index) * (side + gap), y: dock.minY + gap - 2, width: side, height: side)
            canvas.fill(icon.insetBy(dx: 2, dy: 2), color, radius: 11)
            canvas.symbol(symbol, icon.midX, icon.midY, size: 21, weight: .medium, color: .white)
            if app(name)?.isOpen == true { canvas.fill(CGRect(x: icon.midX - 2, y: dock.maxY - 7, width: 4, height: 4), NSColor(white: 0.2, alpha: 0.8), radius: 2) }
            canvas.place("Dock|\(name)", icon)
        }
    }

    private func menuBar(of app: StageApp) -> [StageMenuItem] {
        [StageMenuItem(title: "Apple", items: [StageMenuItem(title: "About This Mac"), .line, StageMenuItem(title: "System Settings…"), .line,
                                               StageMenuItem(title: "Sleep"), StageMenuItem(title: "Restart…"), StageMenuItem(title: "Shut Down…")]),
         StageMenuItem(title: app.name, items: [StageMenuItem(title: "About \(app.name)"), .line, StageMenuItem(title: "Settings…", keys: "⌘,"), .line,
                                                StageMenuItem(title: "Hide \(app.name)", keys: "⌘H"), .line, StageMenuItem(title: "Quit \(app.name)", keys: "⌘Q")])]
            + (app === front ? app.menus : app.menus.map { Self.dimmed($0, app.dimmedBeside) })
    }

    private static func dimmed(_ item: StageMenuItem, _ titles: Set<String>) -> StageMenuItem {
        var item = item
        if titles.contains(item.title) { item.isEnabled = false }
        item.items = item.items.map { dimmed($0, titles) }
        return item
    }

    private func drawMenuBar(_ canvas: StageCanvas) {
        guard let app = front ?? apps.first else { return }
        let bar = CGRect(x: 0, y: 0, width: StageCanvas.size.width, height: 24)
        canvas.fill(bar, NSColor(white: 1, alpha: 0.72))
        canvas.place("menu bar", bar)
        var x: CGFloat = 12
        var opened: (item: StageMenuItem, x: CGFloat)?
        for (index, menu) in menuBar(of: app).enumerated() {
            let width = index == 0 ? 14 : StageCanvas.width(menu.title, size: 13, weight: index == 1 ? .bold : .regular)
            let title = CGRect(x: x - 9, y: 0, width: width + 18, height: 24)
            if openMenu == menu.title {
                canvas.fill(title, NSColor(white: 0, alpha: 0.12), radius: 4)
                opened = (menu, title.minX)
            }
            if index == 0 { canvas.symbol("apple.logo", x + 7, 12, size: 13, color: .stageInk) } else { canvas.text(menu.title, x, 4, weight: index == 1 ? .bold : .regular) }
            canvas.place("menu bar|\(menu.title)", title)
            x += width + 18
        }
        canvas.text(clock, 1300, 4)
        canvas.symbol("battery.75percent", 1246, 12, size: 14, color: .stageInk)
        canvas.symbol("wifi", 1278, 12, size: 12, color: .stageInk)
        guard let opened else { return }
        let rows = opened.item.items
        let height = rows.reduce(CGFloat(10)) { $0 + ($1.title.isEmpty ? 11 : 22) }
        let list = CGRect(x: opened.x, y: 25, width: 250, height: height)
        canvas.shadowed(14, 0.3) { canvas.fill(list, NSColor(white: 0.98, alpha: 1), radius: 7) }
        canvas.place("menu", list)
        var y = list.minY + 5
        for row in rows {
            if row.title.isEmpty {
                canvas.fill(CGRect(x: list.minX + 12, y: y + 5, width: list.width - 24, height: 1), .stageLine)
                y += 11
                continue
            }
            let color: NSColor = row.isEnabled ? .stageInk : .stageFaint
            if row.isChecked { canvas.symbol("checkmark", list.minX + 14, y + 11, size: 10, weight: .semibold, color: color) }
            canvas.text(row.title, list.minX + 25, y + 3, color: color)
            if row.items.isEmpty { canvas.text(row.keys, list.maxX - 72, y + 3, color: .stageFaint, width: 60, align: .right) } else { canvas.symbol("chevron.right", list.maxX - 15, y + 11, size: 9, color: color) }
            canvas.place("menu|\(opened.item.title)|\(row.title)", CGRect(x: list.minX, y: y, width: list.width, height: 22))
            y += 22
        }
    }

    private func drawPointer(_ canvas: StageCanvas) {
        let outline: [(CGFloat, CGFloat)] = [(0, 0), (0, 16.5), (3.9, 12.9), (6.6, 19), (9.2, 17.9), (6.6, 11.9), (11.8, 11.9)]
        for (grow, color) in [(1.12, NSColor.white), (1, NSColor.black)] {
            canvas.shape(outline.map { CGPoint(x: pointer.x + $0.0 * grow - (grow - 1) * 4, y: pointer.y + $0.1 * grow - (grow - 1) * 6) }, color)
        }
    }

    // MARK: What is done to it

    private func click(at point: CGPoint, _ press: StagePress) {
        guard let place = drawn()?.place(at: point)?.name else {
            openMenu = nil
            return did("click the desktop")
        }
        let how = (press.isRight ? "right-" : "") + (press.count > 1 ? "\(press.count)×" : "") + "click"
            + (press.modifiers.isEmpty ? "" : " with \(press.modifiers.sorted().joined(separator: "+"))") + (press.seconds > 0.3 ? String(format: " for %.1f s", press.seconds) : "")
        let parts = place.split(separator: "|", maxSplits: 1).map(String.init)
        did("\(how) \(place)")
        let wasOpen = openMenu
        openMenu = nil
        switch parts[0] {
        case "menu bar":
            if parts.count == 2, parts[1] != wasOpen { openMenu = parts[1] }
        case "menu":
            guard parts.count == 2 else { return openMenu = wasOpen }
            let path = parts[1].split(separator: "|").map(String.init)
            if let item = item(path), let front { if item.isEnabled, item.items.isEmpty { choose(path, in: front) } else { openMenu = wasOpen } }
        case "Dock":
            if parts.count == 2 { bringForward(app(parts[1]) ?? add(parts[1])) }
        default:
            // Closed by the click on a menu elsewhere, as on a real Mac.
            guard let app = app(parts[0]), parts.count == 2, wasOpen == nil else { return changed() }
            if app !== front { bringForward(app) }
            if parts[1] == "close" { app.isOpen = false } else { app.clicked(parts[1], press) }
        }
        changed()
    }

    private func drag(from start: CGPoint, to end: CGPoint) {
        guard let from = drawn()?.place(at: start)?.name else { return did("drag the desktop") }
        // What is under the end once what is dragged is out of the way.
        let to = drawn()?.place(at: end)?.name
        did("drag \(from) to \(to ?? "the desktop")")
        let parts = from.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let app = app(parts[0]) else { return }
        let other = to.flatMap { $0.hasPrefix(parts[0] + "|") ? String($0.dropFirst(parts[0].count + 1)) : nil }
        app.dragged(from: parts[1], to: other, by: CGSize(width: end.x - start.x, height: end.y - start.y))
        changed()
    }

    private func press(_ keys: String, in other: StageApp? = nil) {
        did((other == nil ? "" : StageAccess.beside) + "press \(keys)")
        let app = other ?? front
        if openMenu != nil, keys == "escape" {
            openMenu = nil
        } else if keys == "cmd+q", let app {
            app.isOpen = false
        } else {
            app?.pressed(keys)
        }
        changed()
    }

    // MARK: Menus

    /// An item by its titles in the menu bar of the app in front.
    private func item(_ path: [String]) -> StageMenuItem? {
        guard let app = front else { return nil }
        var items = menuBar(of: app)
        var found: StageMenuItem?
        for title in path {
            guard let next = items.first(where: { $0.title == title }) else { return nil }
            found = next
            items = next.items
        }
        return found
    }

    fileprivate func choose(_ path: [String], in owner: StageApp) {
        openMenu = nil
        did((owner === front ? "" : StageAccess.beside) + "menu \(path.joined(separator: " › "))")
        let app = owner
        if path.last == "Quit \(app.name)" { app.isOpen = false } else { app.chose(path) }
        changed()
    }

    // MARK: Opening

    /// open_app. An app that isn't on the made-up Mac opens with an empty window.
    func open(_ name: String) {
        did("open \(name)")
        bringForward(app(name) ?? add(name))
    }

    private func add(_ name: String) -> StageApp {
        let app = StageApp.unknown(name, 500 + pid_t(apps.count))
        app.mac = self
        apps.append(app)
        return app
    }

    /// open_url, in the browser.
    func open(_ address: URL) {
        did("open \(address.absoluteString)")
        if app("Safari") == nil { open("Safari") }
        guard let browser = app("Safari") else { return }
        bringForward(browser)
        browser.opened(address)
        changed()
    }

    // MARK: Events

    /// What an event is about comes with the ones before it: where the button went down, since when a key is.
    private var pressedAt: (point: CGPoint, time: Double)?
    private var wasDragged = false
    private var keysDown: [(key: String, since: Double)] = []
    private var turnedBy = (right: 0.0, down: 0.0)

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// This Mac's screen may have another size.
    private static func onStage(_ point: CGPoint) -> CGPoint {
        let bounds = Displays.bounds(CGMainDisplayID())
        return CGPoint(x: point.x * StageCanvas.size.width / max(bounds.width, 1), y: point.y * StageCanvas.size.height / max(bounds.height, 1))
    }

    static func onDisplay(_ point: CGPoint) -> CGPoint {
        let bounds = Displays.bounds(CGMainDisplayID())
        return CGPoint(x: point.x * bounds.width / StageCanvas.size.width, y: point.y * bounds.height / StageCanvas.size.height)
    }

    /// Takes an event that Wingsuit would have sent.
    func take(_ event: CGEvent) {
        let point = Self.onStage(event.location)
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            pressedAt = (point, Self.now())
            wasDragged = false
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            wasDragged = true
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard let began = pressedAt else { return }
            pressedAt = nil
            let distance = CGSize(width: point.x - began.point.x, height: point.y - began.point.y)
            if front?.hidesPointer == true, wasDragged {
                did("drag by \(Int(distance.width)), \(Int(distance.height))")
                front?.turned(right: distance.width, down: distance.height)
                changed()
            } else if wasDragged, abs(distance.width) + abs(distance.height) > 3 {
                drag(from: began.point, to: point)
            } else if !wasDragged {
                click(at: began.point, StagePress(count: Int(event.getIntegerValueField(.mouseEventClickState)), isRight: event.type == .rightMouseUp,
                                                  modifiers: Self.modifiers(event.flags), seconds: Self.now() - began.time))
            }
        case .mouseMoved:
            guard front?.hidesPointer == true else { return }
            turnedBy.right += Double(event.getIntegerValueField(.mouseEventDeltaX))
            turnedBy.down += Double(event.getIntegerValueField(.mouseEventDeltaY))
        case .scrollWheel:
            let lines = -Int(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            did("scroll \(lines > 0 ? "down" : "up")")
            // What the pointer is over scrolls, but there is rarely more than one thing to scroll.
            front?.scrolled(down: lines)
            changed()
        case .keyDown:
            keyDown(event)
        case .keyUp:
            keyUp(event)
        default:
            break
        }
    }

    /// The mouse has come to rest: a game turns its view by all of the movement.
    func mouseRests() {
        guard abs(turnedBy.right) + abs(turnedBy.down) >= 1 else { return }
        let by = turnedBy
        turnedBy = (0, 0)
        guard let front, front.hidesPointer else { return }
        did("turn by \(Int(by.right)), \(Int(by.down))")
        front.turned(right: by.right, down: by.down)
        changed()
    }

    private static func modifiers(_ flags: CGEventFlags) -> Set<String> {
        Set([(CGEventFlags.maskCommand, "cmd"), (.maskShift, "shift"), (.maskAlternate, "alt"), (.maskControl, "ctrl")].filter { flags.contains($0.0) }.map(\.1))
    }

    private static let named: [UInt16: String] = [36: "return", 48: "tab", 49: "space", 51: "backspace", 53: "escape", 117: "forward_delete", 123: "left", 124: "right",
                                                  125: "down", 126: "up", 115: "home", 119: "end", 116: "page_up", 121: "page_down"]
    private static let modifierKeys: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    /// The key of an event: its name, or the letter on it.
    private static func key(_ event: CGEvent) -> String? {
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        guard !modifierKeys.contains(code) else { return nil }
        return named[code] ?? KeyboardLayout.character(forKeyCode: code)?.lowercased()
    }

    /// A key for one app alone, whichever is in front.
    func take(_ event: CGEvent, for app: StageApp) {
        guard event.type == .keyDown, let key = Self.key(event) else { return }
        let modifiers = Self.modifiers(event.flags)
        if !modifiers.isDisjoint(with: ["cmd", "ctrl"]) || (Self.named.values.contains(key) && key != "space") {
            return press((modifiers.sorted() + [key]).joined(separator: "+"), in: app)
        }
        let text = Self.text(event)
        guard !text.isEmpty else { return }
        did(StageAccess.beside + "type \(text)")
        app.typed(text)
        changed()
    }

    private static func text(_ event: CGEvent) -> String {
        var length = 0
        var units = [UniChar](repeating: 0, count: 16)
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return String(utf16CodeUnits: units, count: length)
    }

    private func keyDown(_ event: CGEvent) {
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0, let key = Self.key(event) else { return }
        let modifiers = Self.modifiers(event.flags)
        if !modifiers.isDisjoint(with: ["cmd", "ctrl"]) || (Self.named.values.contains(key) && key != "space") {
            keysDown.append((key, Self.now()))
            if front?.hidesPointer != true { press((modifiers.sorted() + [key]).joined(separator: "+")) }
            return
        }
        // A key of a letter types that. Typed text comes without one, and says itself what it is.
        let text = Self.text(event)
        keysDown.append((key == "space" ? key : text.lowercased(), Self.now()))
        guard front?.hidesPointer != true, !text.isEmpty else { return }
        did("type \(text)")
        front?.typed(text)
        changed()
    }

    private func keyUp(_ event: CGEvent) {
        guard let key = Self.key(event) else { return }
        // Typed text has the key of another letter.
        guard let index = keysDown.lastIndex(where: { $0.key == key }) ?? (keysDown.isEmpty ? nil : keysDown.count - 1) else { return }
        let (name, since) = keysDown.remove(at: index)
        guard let front, front.hidesPointer else { return }
        let seconds = Self.now() - since
        let others = keysDown.map(\.key) + Self.modifiers(event.flags).sorted()
        did(String(format: "hold %@%@ for %.1f s", name, others.isEmpty ? "" : " with \(others.joined(separator: "+"))", seconds))
        front.held(name, with: others, for: seconds)
        changed()
    }
}

// MARK: - As the app sees it

extension StageMac {
    private static let menuBarWindow: UInt32 = 9
    private func windowID(_ app: StageApp) -> UInt32 { UInt32(app.processID) * 10 + UInt32(app.window) }

    private func facts(_ app: StageApp) -> WindowFacts {
        WindowFacts(windowID: windowID(app), bundleID: app.bundleID, appName: app.name, processID: app.processID,
                    frame: display(app.frame), layer: app.isFullScreen && app.hidesPointer ? 1000 : 0, isOnScreen: !isFullScreen || app === front)
    }

    func display(_ frame: CGRect) -> CGRect {
        let corner = Self.onDisplay(frame.origin), size = Self.onDisplay(CGPoint(x: frame.width, y: frame.height))
        return CGRect(x: corner.x, y: corner.y, width: size.x, height: size.y)
    }

    /// The windows on the screen, front to back, the menu bar's among them.
    private var windows: [WindowFacts] {
        let bar = WindowFacts(windowID: Self.menuBarWindow, bundleID: nil, appName: "", processID: 1,
                              frame: display(CGRect(x: 0, y: 0, width: StageCanvas.size.width, height: 24)), layer: FullScreen.menuBarLayer)
        return (isFullScreen ? [] : [bar]) + apps.filter { $0.isOpen && (!isFullScreen || $0 === front) }.map(facts)
    }

    private func identity(_ app: StageApp) -> AppIdentity { AppIdentity(bundleID: app.bundleID, name: app.name) }

    var lookup: AppLookup {
        AppLookup(appAtPoint: { [weak self] point in
                      guard let self, let window = self.windows.first(where: { $0.frame.contains(point) }) else { return nil }
                      return self.apps.first { $0.processID == window.processID }.map(self.identity)
                  },
                  frontmostApp: { [weak self] in self.flatMap { mac in mac.front.map(mac.identity) } }, namesOf: { _ in [] },
                  appForURL: { _ in AppIdentity(bundleID: "com.apple.Safari", name: "Safari") }, isInstalled: { _ in false }, name: { _ in nil }, icon: { _ in nil },
                  runningApps: { [weak self] in self.map { mac in mac.apps.filter(\.isOpen).map(mac.identity) } ?? [] }, anyRunning: { _ in false },
                  chooseApp: { $0(nil) }, windowsInFront: { [weak self] in self?.windows ?? [] })
    }

    /// Its windows, for what is watched.
    var source: WindowSource {
        WindowSource(windows: { [weak self] in
                         self.map { mac in mac.apps.filter(\.isOpen).map { AppWindow(facts: mac.facts($0), title: $0.title) } } ?? []
                     },
                     order: { [weak self] in self?.windows.map(\.windowID) ?? [] },
                     isRunning: { [weak self] window in self?.apps.contains { $0.processID == window.processID && $0.isOpen } ?? false },
                     isHidden: { _ in false }, isMinimized: { _ in false }, isSheet: { _, _ in false },
                     picture: { [weak self] window, _, closely in
                         guard let self, let app = self.apps.first(where: { self.windowID($0) == window.id }), let picture = self.picture(of: app, closely: closely) else {
                             throw CaptureError.failed("no picture")
                         }
                         return picture
                     })
    }

    var menuHooks: MenuHooks {
        func known(_ app: StageApp) -> MenuApp { MenuApp(processID: app.processID, name: app.name, bundleID: app.bundleID) }
        return MenuHooks(appInFront: { [weak self] in self?.front.map(known) },
                         app: { [weak self] name in self?.app(name).flatMap { $0.isOpen ? known($0) : nil } },
                         bringForward: { [weak self] app in self?.apps.first { $0.processID == app.processID }.map { self?.bringForward($0) } },
                         menus: { [weak self] app in
                             guard let self, let owner = self.apps.first(where: { $0.processID == app.processID }) else { return MenuHooks.none.menus(app) }
                             return StageMenus(self.menuBar(of: owner)) { [weak self, weak owner] path in owner.map { self?.choose(path, in: $0) } }.source
                         })
    }
}

/// The menus as they are at one moment, for the tool that chooses from them. It asks away from the main thread.
private final class StageMenus: Sendable {
    private struct Node: Sendable {
        var entry: MenuEntry
        var path: [String]
        var under: [Int]
        var siblings: Int
    }

    private let nodes: [Node]
    private let bar: [Int]
    private let choose: @MainActor @Sendable ([String]) -> Void

    init(_ menus: [StageMenuItem], choose: @escaping @MainActor @Sendable ([String]) -> Void) {
        var nodes: [Node] = []
        func add(_ items: [StageMenuItem], under path: [String]) -> [Int] {
            items.map { item in
                let index = nodes.count
                let entry = MenuEntry(title: item.title, isEnabled: item.isEnabled && !item.title.isEmpty, isChecked: item.isChecked, hasSubmenu: !item.items.isEmpty,
                                      key: item.keys.last.map(String.init))
                nodes.append(Node(entry: entry, path: path + [item.title], under: [], siblings: items.count))
                nodes[index].under = add(item.items, under: path + [item.title])
                return index
            }
        }
        bar = add(menus, under: [])
        self.nodes = nodes
        self.choose = choose
    }

    private func level(_ indices: [Int]) -> MenuLevel {
        MenuLevel(nodes: indices.map { MenuNode(id: $0) }, entries: indices.map { nodes[$0].entry }, count: indices.count)
    }

    var source: MenuSource {
        MenuSource(bar: { _ in self.level(self.bar) },
                   under: { node, _ in self.nodes[node.id].under.isEmpty ? nil : self.level(self.nodes[node.id].under) },
                   now: { node in
                       let found = self.nodes[node.id]
                       return MenuPlace(title: found.entry.title, isEnabled: found.entry.isEnabled, count: found.siblings)
                   },
                   press: { node in
                       let path = self.nodes[node.id].path
                       DispatchQueue.main.async { MainActor.assumeIsolated { self.choose(path) } }
                       return true
                   })
    }
}
#endif
