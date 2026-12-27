import AppKit

// A Mac that is made up, for the self-tests of working in the background: its apps, their windows and menus, what is in front,
// and what the user does. Nothing of the user's own Mac is ever looked at or touched.

/// What a tool call gave back, in short. Also for the trial between two processes (BackgroundTrial.swift).
struct BackgroundReply {
    var text: String
    var isError: Bool
    var hasPicture: Bool

    init(_ result: MCPToolResult) {
        text = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        isError = result.isError
        hasPicture = result.content.contains { if case .image = $0 { return true } else { return false } }
    }

    /// The numbers of the list, by what they stand for: “button “Save”” gives 3.
    func number(_ control: String) -> Int {
        for line in text.split(separator: "\n") where line.contains(control) {
            if let number = Int(line.prefix { $0.isNumber }) { return number }
        }
        return -1
    }
}

/// Menus that answer from other threads, as an app's do.
final class RigMenus: @unchecked Sendable {
    struct Item {
        var entry: MenuEntry
        var items: [Item] = []
        init(_ title: String, _ key: String? = nil, _ modifiers: Int = 0, dimmed: Bool = false, action: String? = nil, _ items: [Item] = []) {
            entry = MenuEntry(title: title, isEnabled: !dimmed, hasSubmenu: !items.isEmpty, key: key, modifiers: modifiers, action: action)
            self.items = items
        }
        /// A menu.
        init(_ title: String, _ items: [Item]) { self.init(title, nil, 0, items) }
    }

    private let lock = NSLock()
    /// The items handed out so far, by number, with how many there are in the menu each is in.
    private var known: [Int: (item: Item, count: Int)] = [:]
    private let bar: [Item]
    private var picked: [String] = []
    /// What choosing an item brings about.
    var onChoose: (String) -> Void = { _ in }

    init(_ bar: [Item]) { self.bar = bar }

    var chosen: [String] { lock.lock(); defer { lock.unlock() }; return picked }
    func forget() { lock.lock(); picked = []; lock.unlock() }

    private func level(_ items: [Item]) -> MenuLevel {
        lock.lock()
        defer { lock.unlock() }
        var level = MenuLevel(count: items.count)
        for item in items {
            let id = known.count + 1
            known[id] = (item, items.count)
            level.nodes.append(MenuNode(id: id))
            level.entries.append(item.entry)
        }
        return level
    }
    private func place(_ node: MenuNode) -> (item: Item, count: Int)? { lock.lock(); defer { lock.unlock() }; return known[node.id] }

    var source: MenuSource {
        MenuSource(bar: { _ in self.level(self.bar) },
                   under: { node, _ in self.place(node).flatMap { $0.item.items.isEmpty ? nil : self.level($0.item.items) } },
                   now: { node in self.place(node).map { MenuPlace(title: $0.item.entry.title, isEnabled: $0.item.entry.isEnabled, count: $0.count) } },
                   press: { node in
                       guard let item = self.place(node)?.item else { return false }
                       self.lock.lock()
                       self.picked.append(item.entry.title)
                       self.lock.unlock()
                       self.onChoose(item.entry.title)
                       return true
                   })
    }
}

/// A Mac that doesn't exist, with a few apps, and a router that works in them.
@MainActor
final class BackgroundRig {
    typealias Node = PracticeInterface.Node
    typealias Reply = BackgroundReply

    static let notes = MenuApp(processID: 990_001, name: "Notes", bundleID: "test.wingsuit.notes")
    static let pages = MenuApp(processID: 990_002, name: "Pages", bundleID: "test.wingsuit.pages")
    static let browser = MenuApp(processID: 990_003, name: "Big Browser", bundleID: "com.google.chrome.practice")
    static let vault = MenuApp(processID: 990_004, name: "Vault", bundleID: "test.wingsuit.vault")
    static let mail = MenuApp(processID: 990_005, name: "Post", bundleID: "test.wingsuit.post")

    /// The menus that are open in the apps, wherever in them they are, but for those a web page draws itself.
    final class OpenMenus: @unchecked Sendable {
        private let lock = NSLock()
        private var apps: [pid_t: PracticeInterface] = [:]
        private var others: [CGRect] = []
        func follow(_ interfaces: [pid_t: PracticeInterface]) { lock.lock(); apps = interfaces; lock.unlock() }
        /// Something that lies as high as menus do and is none, such as a list of suggestions under a field.
        func add(_ frame: CGRect?) { lock.lock(); others = frame.map { [$0] } ?? []; lock.unlock() }
        var places: @Sendable (pid_t) -> [CGRect] {
            { app in
                self.lock.lock()
                let interface = self.apps[app], others = self.others
                self.lock.unlock()
                func menus(_ node: Node) -> [Node] {
                    node.role == "AXWebArea" || node.isGone ? [] : node.role == "AXMenu" ? [node] : node.children.flatMap(menus)
                }
                var frames: [CGRect] = []
                interface?.change { frames = menus($0).map(\.frame) }
                return frames + others
            }
        }
        /// As on a Mac: the app's windows lie as it lists them, the frontmost first, and what it calls floating lies over all others.
        var belonging: @Sendable ([BackgroundWindow], BackgroundWindow, pid_t, WindowNeighbours) -> [BackgroundWindow] {
            { small, window, app, besides in
                self.lock.lock()
                let windows = self.apps[app]?.windows ?? []
                self.lock.unlock()
                func number(_ element: AppElement) -> UInt32? { windows.firstIndex { AppElement($0) == element }.map { UInt32($0) + 1 } }
                let all = windows.enumerated().map { ScreenWindow(number: UInt32($0) + 1, layer: $1.subrole == "AXFloatingWindow" ? 3 : 0, frame: $1.frame) }
                guard let place = number(window.element).map({ Int($0) - 1 }) else { return [] }
                let own = all[place].belongings(Array(all[..<place]) + all[(place + 1)...].filter { $0.layer > 0 }, others: Set(besides.others.compactMap { number($0.element) }), floating: besides.floating)
                return small.filter { one in own.contains { $0.number == number(one.element) } }
            }
        }
    }
    let openMenus = OpenMenus()

    let input = InputController()
    let capturer = ScreenCapturer()
    let overlay = OverlayController()
    let router: ToolRouter
    let screen: CGImage

    // The Mac around it.
    var running: [MenuApp] = []
    /// Apps that open once they are asked to, after so many seconds.
    var installed: [(name: String, app: MenuApp, after: Double)] = []
    var front: MenuApp = BackgroundRig.pages
    var interfaces: [pid_t: PracticeInterface] = [:] { didSet { openMenus.follow(interfaces) } }
    var menus = RigMenus([])
    var opened: [String] = []
    var pagesOpened: [URL] = []
    /// The app that web pages open in, or nil if macOS doesn't say.
    var pagesOpenIn: MenuApp? = BackgroundRig.browser
    var givenFront: [pid_t] = []
    /// macOS turns Wingsuit down when it puts an app in front: at first, or whatever it does.
    var refusesGently = false
    var refusesFront = false
    var insisted = 0
    /// How long ago an app was opened, in seconds.
    var launched: [pid_t: Double] = [:]
    /// Apps that belong to macOS, such as the one that asks for a password.
    var ofMacOS: Set<pid_t> = []
    var ownWindowIsOpen = false
    /// Whose window lies at a place on the screen.
    var appAtPlace: (CGPoint) -> MenuApp? = { _ in nil }
    var posted: [(event: CGEvent, app: pid_t)] = []
    var onPosted: (CGEvent) -> Void = { _ in }
    /// Whether nothing of any window can be seen.
    let outOfSight = Locked(false)
    /// Events for the whole Mac: in the background there must never be any.
    var events = 0
    var picturesFail = false
    var pictures = 0
    /// What was said of the app's other windows for the latest one.
    var neighbours = WindowNeighbours()
    var hidden: Set<pid_t> = []
    /// Apps the user has put off limits that were hidden again.
    var hiddenAgain: [String] = []
    private var frontChanged: ((MenuApp) -> Void)?

    // What came of it.
    var questions: [String] = []
    var answer: (String) async -> ApprovalAnswer = { _ in .allowed }
    var workedIn: [String] = []
    var tookScreen = 0
    /// The user was told that Claude is about to take the screen, and is no longer.
    var notices: [Bool] = []
    var said: [String] = []
    var offLimits: [String] = []
    var isLocked = false
    var sinceSwipe = Double.infinity

    init(_ screen: CGImage) {
        self.screen = screen
        router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
        capturer.pictureForTesting = screen
        input.recorder = { [unowned self] _ in self.events += 1 }
        router.absence = { [unowned self] in self.isLocked ? .locked : nil }
        router.offLimitsApps = { [unowned self] in self.offLimits }
        router.requestApproval = { [unowned self] question in
            self.questions.append(question)
            return await self.answer(question)
        }
        router.onActing = { [unowned self] in self.said.append($0) }
        router.onBackgroundChanged = { [unowned self] in self.workedIn.append($0?.name ?? "-") }
        router.onTakingScreen = { [unowned self] takes in if takes { self.tookScreen += 1 } }
        router.onNeedingScreen = { [unowned self] in self.notices.append($0) }
        router.hideApp = { [unowned self] app in
            self.hiddenAgain.append(app.name)
            // The app before comes forward then.
            if self.front.bundleID == app.bundleID { self.comesForward(Self.pages) }
            return true
        }
        router.menuHooks = MenuHooks(
            appInFront: { [unowned self] in self.front },
            app: { [unowned self] name in self.running.first { OffLimits.namesMatch(name, $0.name) } },
            bringForward: { [unowned self] app in self.comesForward(app) },
            menus: { [unowned self] _ in self.menus.source })
        router.backgroundHooks = BackgroundHooks(
            open: { [unowned self] name in
                self.opened.append(name)
                if let app = self.running.first(where: { OffLimits.namesMatch(name, $0.name) }) {
                    // An app that is open makes a window.
                    if self.interfaces[app.processID]?.windows.isEmpty == true { self.interfaces[app.processID]?.change { $0.add([Self.window("Untitled", [])]) } }
                    return true
                }
                guard let installed = self.installed.first(where: { OffLimits.namesMatch(name, $0.name) }) else { return false }
                Task {
                    await snooze(installed.after)
                    self.running.append(installed.app)
                }
                return true
            },
            openPage: { [unowned self] url in
                self.pagesOpened.append(url)
                return Self.browser
            },
            runningApps: { [unowned self] in self.running },
            isRunning: { [unowned self] app in self.running.contains(app) },
            isHidden: { [unowned self] app in self.hidden.contains(app.processID) },
            engine: { AppEngine.of(bundleID: $0.bundleID, frameworks: []) },
            interface: { [unowned self] app in (self.interfaces[app.processID] ?? PracticeInterface()).interface },
            picture: { [unowned self] app, window, besides, _ in
                self.neighbours = besides
                return try self.draw(app, window)
            },
            belonging: openMenus.belonging,
            post: { [unowned self] event, app in
                if let copy = event.copy() { self.posted.append((copy, app)) }
                self.onPosted(event)
            },
            isOutOfSight: { [outOfSight] _, _ in outOfSight.withValue { $0 } },
            frontApp: { [unowned self] in self.front },
            giveFront: { [unowned self] app, insists in
                self.givenFront.append(app)
                if insists { self.insisted += 1 }
                if !self.refusesFront, insists || !self.refusesGently, let back = self.running.first(where: { $0.processID == app }) { self.comesForward(back) }
            },
            followFront: { [unowned self] changed in
                self.frontChanged = changed
                return NSObject()
            },
            sinceSwipe: { [unowned self] in self.sinceSwipe },
            launchedAgo: { [unowned self] in self.launched[$0.processID] },
            isOrdinary: { [unowned self] in !self.ofMacOS.contains($0.processID) },
            ownWindowIsOpen: { [unowned self] in self.ownWindowIsOpen },
            openMenus: openMenus.places,
            isInstalled: { [unowned self] name in self.installed.contains { OffLimits.namesMatch(name, $0.name) } },
            installedID: { [unowned self] name in self.installed.first { OffLimits.namesMatch(name, $0.name) }?.app.bundleID })
        AppLookup.override = AppLookup(
            appAtPoint: { [unowned self] in self.appAtPlace($0).map { AppIdentity(bundleID: $0.bundleID ?? "", name: $0.name) } },
            frontmostApp: { [unowned self] in AppIdentity(bundleID: self.front.bundleID ?? "", name: self.front.name) },
            keyboardApp: { [unowned self] in AppIdentity(bundleID: self.front.bundleID ?? "", name: self.front.name) },
            namesOf: { [unowned self] id in self.running.filter { $0.bundleID == id }.map(\.name) },
            appForURL: { [unowned self] _ in self.pagesOpenIn.map { AppIdentity(bundleID: $0.bundleID ?? "", name: $0.name) } }, isInstalled: { _ in false },
            name: { [unowned self] id in self.running.first { $0.bundleID == id }?.name },
            icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in false }, chooseApp: { done in done(nil) })
    }

    // MARK: Its apps

    static func window(_ title: String, _ children: [Node], at origin: CGPoint = CGPoint(x: 100, y: 80), size: CGSize = CGSize(width: 800, height: 600)) -> Node {
        Node("AXWindow", "AXStandardWindow", title, CGRect(origin: origin, size: size), children)
    }
    static func button(_ title: String, _ x: CGFloat, _ y: CGFloat, _ press: ((Node) -> Void)? = nil) -> Node {
        Node("AXButton", "", title, CGRect(x: x, y: y, width: 90, height: 24)).set { $0.actions = [.press]; $0.onPress = press }
    }

    var app: PracticeInterface { interfaces[Self.notes.processID]! }
    var keeper: FrontKeeper { router.background.front }
    var moves: UsersMoves { router.background.front.moves }
    /// Another app comes to the front.
    func brings(_ app: MenuApp) -> (Node) -> Void {
        { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.comesForward(app) } } }
    }
    func node(_ name: String) -> Node { app.find(name) ?? Node("AXUnknown") }

    /// Notes, with a window that has one of everything, and another one behind it.
    private func makeNotes() -> PracticeInterface {
        func row(_ name: String, _ y: CGFloat) -> Node {
            Node("AXRow", "AXTableRow", "", CGRect(x: 110, y: y, width: 180, height: 24),
                 [Node("AXCell", "", "", CGRect(x: 110, y: y, width: 180, height: 24), [Node("AXStaticText", "", name, CGRect(x: 114, y: y + 4, width: 120, height: 16))])]).set { $0.isSelected = false }
        }
        let folder = Node("AXPopUpButton", "", "", CGRect(x: 520, y: 100, width: 120, height: 24)).set { node in
            node.label = "Folder"
            node.text = "All"
            node.actions = [.press]
            node.onPress = { button in
                let items = ["All", "Work", "Trash"].map { title in
                    Node("AXMenuItem", "", title, CGRect(x: 520, y: 124, width: 120, height: 20)).set { item in
                        item.actions = [.press]
                        item.isEnabled = title != "Trash"
                        item.onPress = { _ in
                            button.text = title
                            button.children.forEach { $0.isGone = true; button.remove($0) }
                        }
                    }
                }
                button.add([Node("AXMenu", "", "", CGRect(x: 520, y: 124, width: 120, height: 60), items).set { menu in
                    menu.actions = [.cancel]
                }])
            }
        }
        let bar = Node("AXScrollBar", "", "", CGRect(x: 880, y: 140, width: 12, height: 400)).set { $0.number = 0 }
        let note = Node("AXTextArea", "", "Note", CGRect(x: 310, y: 140, width: 570, height: 1400)).set { $0.text = "Milk\nEggs" }
        let shopping = Self.window("Shopping", [
            Node("AXButton", "AXCloseButton", "", CGRect(x: 108, y: 88, width: 14, height: 14)).set { $0.actions = [.press] },
            Self.button("New Note", 200, 100), Self.button("Dimmed", 300, 100).set { $0.isEnabled = false },
            Node("AXCheckBox", "", "Pinned", CGRect(x: 400, y: 100, width: 80, height: 20)).set { $0.number = 0; $0.actions = [.press] }, folder,
            Node("AXTextField", "AXSearchField", "Search", CGRect(x: 660, y: 100, width: 200, height: 24)).set { $0.text = ""; $0.actions = [.confirm] },
            Node("AXTable", "", "", CGRect(x: 110, y: 140, width: 180, height: 200), [row("Shopping", 140), row("Ideas", 164), row("Trip", 188)]),
            Node("AXScrollArea", "", "", CGRect(x: 310, y: 140, width: 582, height: 400), [note, bar]).set { $0.more = [.verticalBar: .element(AppElement(bar))] },
            Node("AXTextField", "AXSecureTextField", "Password", CGRect(x: 110, y: 360, width: 180, height: 24)).set { $0.text = "sesame" },
            Node("AXTextField", "", "Title", CGRect(x: 110, y: 400, width: 180, height: 24)).set { $0.text = "List"; $0.actions = [.confirm] },
            Node("AXSlider", "", "Size", CGRect(x: 110, y: 440, width: 180, height: 20)).set { $0.number = 5; $0.more = [.minimum: .number(0), .maximum: .number(10)] },
            Self.button("Loud", 110, 480) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.comesForward(Self.notes) } } },
            Self.button("Quits", 210, 480) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.running.removeAll { $0 == Self.notes } } } },
        ])
        let app = PracticeInterface([shopping, Self.window("Ideas", [Self.button("Other Window", 300, 200)], at: CGPoint(x: 140, y: 120))])
        app.change { $0.more[.mainWindow] = .element(AppElement(shopping)) }
        shopping.add([Self.button("Share", 110, 520) { [weak app] _ in
            // A dialog over the window.
            let ok = Self.button("Send Now", 420, 300), cancel = Self.button("Cancel", 320, 300)
            let sheet = Node("AXSheet", "", "", CGRect(x: 300, y: 80, width: 400, height: 260), [ok, cancel])
            sheet.more = [.defaultButton: .element(AppElement(ok)), .cancelButton: .element(AppElement(cancel))]
            for button in [ok, cancel] { button.onPress = { _ in shopping.remove(sheet) } }
            shopping.add([sheet])
            _ = app
        }, Self.button("Close Me", 210, 520) { [weak app] window in
            app?.change { $0.remove(shopping); $0.more[.mainWindow] = nil }
        }])
        return app
    }

    private func makeMenus() -> RigMenus {
        let menus = RigMenus([
            .init("Apple", [.init("System Settings…"), .init("Sleep", action: "_sleepRequested:")]),
            .init("Notes", [.init("Hide Notes", "H", action: "hide:"), .init("Hide Others", "H", 2, action: "hideOtherApplications:"), .init("Quit Notes", "Q", action: "terminate:")]),
            .init("File", [.init("New Note", "N"), .init("Close", "W", action: "performClose:"), .init("Save", "S", dimmed: true), .init("Export", [.init("PDF…", "E", 1)])]),
            .init("Edit", [.init("Copy", "C", action: "copy:"), .init("Paste", "V", action: "paste:"), .init("Select All", "A", dimmed: true, action: "selectAll:")]),
            .init("View", [.init("Bigger", "+"), .init("Enter Full Screen", "F", 4, action: "toggleFullScreen:")]),
            .init("Window", [.init("Minimize", "M", action: "performMiniaturize:")]),
        ])
        menus.onChoose = { [weak self] title in
            guard title == "New Note" else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.app.change { $0.add([Self.window("Untitled", [Node("AXTextArea", "", "Body", CGRect(x: 160, y: 200, width: 400, height: 200)).set { $0.text = "" }], at: CGPoint(x: 150, y: 130))]) }
                }
            }
        }
        return menus
    }

    /// Another app comes to the front.
    func comesForward(_ app: MenuApp) {
        front = app
        frontChanged?(app)
    }

    /// The window drawn from what is in it, so that whatever changes there shows.
    private func draw(_ app: MenuApp, _ window: BackgroundWindow) throws -> WindowPicture {
        pictures += 1
        if picturesFail { throw CaptureError.failed("made up") }
        guard let node = window.element.reference as? Node else { throw CaptureError.failed("no such window") }
        let frame = interfaces[app.processID].map { _ in node.frame } ?? .zero
        let size = ImageSizing.screenshotSize(width: Int(frame.width) * 2, height: Int(frame.height) * 2)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CaptureError.failed("no room") }
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        let scale = CGFloat(size.width) / frame.width
        for part in node.all.dropFirst() {
            var hash = 5381
            for byte in "\(part.title)\(part.text ?? "")\(part.number ?? 0)\(part.isSelected ?? false)".utf8 { hash = (hash &* 33 &+ Int(byte)) & 0xFFFF }
            context.setFillColor(CGColor(gray: 0.1 + CGFloat(hash % 80) / 100, alpha: 1))
            context.fill(CGRect(x: (part.frame.minX - frame.minX) * scale, y: CGFloat(size.height) - (part.frame.maxY - frame.minY) * scale,
                                width: part.frame.width * scale, height: part.frame.height * scale))
        }
        guard let image = context.makeImage() else { throw CaptureError.failed("no picture") }
        return WindowPicture(image: image, area: frame, window: frame)
    }

    // MARK: Requests

    /// A new request, with everything as it was at first.
    func fresh(mode: AssistMode = .act, ask: AskLevel = .standard) {
        router.endTurn()
        running = [Self.notes, Self.pages, Self.mail]
        installed = []
        pagesOpenIn = Self.browser
        front = Self.pages
        interfaces = [Self.notes.processID: makeNotes(), Self.pages.processID: PracticeInterface([Self.window("Letter", [Self.button("Print", 300, 200)])])]
        menus = makeMenus()
        (opened, pagesOpened, givenFront, posted) = ([], [], [], [])
        (refusesGently, refusesFront, picturesFail, isLocked) = (false, false, false, false)
        (insisted, launched, ofMacOS, ownWindowIsOpen, hiddenAgain) = (0, [:], [], false, [])
        openMenus.add(nil)
        sinceSwipe = .infinity
        hidden = []
        appAtPlace = { _ in nil }
        offLimits = []
        onPosted = { _ in }
        outOfSight.withValue { $0 = false }
        answer = { _ in .allowed }
        router.spaces = SpaceHooks()
        // As in a conversation that has only just begun.
        router.resetImageCount()
        router.beginTurn(mode: mode, ask: ask)
        moves.forget()
        (questions, workedIn, said, tookScreen, events, pictures, notices) = ([], [], [], 0, 0, 0, [])
    }

    /// The next request of the same conversation.
    func goesOn(_ wish: BackgroundWish = .none) {
        router.endTurn()
        router.beginTurn(mode: .act)
        router.background.wish = wish
        moves.forget()
        (questions, workedIn, said, tookScreen, events, notices) = ([], [], [], 0, 0, [])
    }

    func call(_ name: String, _ arguments: JSONValue = [:], useID: String? = nil) async -> Reply {
        Reply(await router.call(name: name, arguments: arguments, useID: useID))
    }

    /// Works in Notes, and gives the list of its controls.
    func enter(mode: AssistMode = .act, ask: AskLevel = .standard) async -> Reply {
        fresh(mode: mode, ask: ask)
        return await call("use_app", ["app": "Notes"])
    }

    func click(_ list: Reply, _ control: String, _ more: [String: JSONValue] = [:]) async -> Reply {
        await call("click", .object(more.merging(["control": .int(list.number(control))]) { $1 }))
    }

    /// A place of the window's in its latest picture.
    func spot(_ x: CGFloat, _ y: CGFloat, _ names: (String, String) = ("x", "y"), for helper: ToolRouter? = nil) -> [String: JSONValue] {
        guard let mapping = (helper ?? router).background.place?.mapping else { return [:] }
        let place = mapping.imagePoint(screenX: Double(x), screenY: Double(y))
        return [names.0: .double(place.x), names.1: .double(place.y)]
    }

    /// The keys sent to an app alone, such as "+36 -36", or the text they typed.
    func sentKeys() -> String {
        posted.compactMap { event, _ in
            guard event.type == .keyDown || event.type == .keyUp else { return nil }
            return (event.type == .keyDown ? "+" : "-") + String(event.getIntegerValueField(.keyboardEventKeycode))
        }.joined(separator: " ")
    }
    func sentText() -> String {
        posted.compactMap { event, _ -> String? in
            guard event.type == .keyDown else { return nil }
            var length = 0
            var units = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
            return String(utf16CodeUnits: units, count: length)
        }.joined()
    }

    /// Nothing of the user's was touched: no event for the whole Mac, nothing brought forward, their app in front.
    var leftUserAlone: Bool { events == 0 && front == Self.pages && input.pointerForTesting == nil && !input.lending.isOut && !overlay.cursor.isOnScreen }
}
