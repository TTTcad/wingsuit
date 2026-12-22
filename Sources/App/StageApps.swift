#if DEBUG
import AppKit

// The apps of the made-up Mac (StageMac.swift). They go by the names of apps everybody has, so that Claude knows what to
// expect of them, and do what those would do with a click or a key, as far as the scenes need it. All that is in them is
// made up.

extension StageApp {
    /// A window with its three buttons and a bar on top.
    func drawWindow(_ canvas: StageCanvas, isInFront: Bool, bar: CGFloat = 52, title: String? = nil) {
        canvas.shadowed(isInFront ? 20 : 11, isInFront ? 0.36 : 0.22) { canvas.fill(frame, .white, radius: 11) }
        canvas.clipped(to: frame, radius: 11) { canvas.fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: bar), .stageBar) }
        canvas.fill(CGRect(x: frame.minX, y: frame.minY + bar, width: frame.width, height: 1), .stageLine)
        canvas.outline(frame, NSColor(white: 0, alpha: 0.18), radius: 11)
        let lights: [(String, NSColor)] = [("close", NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1)), ("minimize", NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1)),
                                           ("zoom", NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1))]
        for (index, light) in lights.enumerated() {
            let place = CGRect(x: frame.minX + 14 + CGFloat(index) * 20, y: frame.minY + min(bar, 52) / 2 - 6, width: 12, height: 12)
            canvas.fill(place, isInFront ? light.1 : NSColor(white: 0.82, alpha: 1), radius: 6)
            canvas.place(light.0, place.insetBy(dx: -2, dy: -4))
        }
        if let title { canvas.text(title, frame.minX, frame.minY + min(bar, 52) / 2 - 9, size: 14, weight: .semibold, width: frame.width, align: .center) }
    }

    static let editMenu = StageMenuItem(title: "Edit", items: [
        StageMenuItem(title: "Undo", keys: "⌘Z", isEnabled: false), StageMenuItem(title: "Redo", keys: "⇧⌘Z", isEnabled: false), .line,
        StageMenuItem(title: "Cut", keys: "⌘X"), StageMenuItem(title: "Copy", keys: "⌘C"), StageMenuItem(title: "Paste", keys: "⌘V"), StageMenuItem(title: "Select All", keys: "⌘A"),
    ])
    static let windowMenu = StageMenuItem(title: "Window", items: [StageMenuItem(title: "Minimize", keys: "⌘M"), StageMenuItem(title: "Zoom"), StageMenuItem(title: "Fill"),
                                                                   StageMenuItem(title: "Center"), .line, StageMenuItem(title: "Bring All to Front")])
    static let helpMenu = StageMenuItem(title: "Help", items: [StageMenuItem(title: "Search")])

    /// An app that isn't on the made-up Mac: it opens with an empty window.
    static func unknown(_ name: String, _ processID: pid_t) -> StageApp {
        StageOther(name, "com.example.\(name.lowercased().filter(\.isLetter))", processID, icon: ("app", .stageSoft), frame: CGRect(x: 260, y: 110, width: 860, height: 560))
    }
}

/// An app with nothing in it.
private final class StageOther: StageApp {
    override var title: String { name }
    override var menus: [StageMenuItem] { [StageMenuItem(title: "File", items: [StageMenuItem(title: "New", keys: "⌘N"), StageMenuItem(title: "Close", keys: "⌘W")]), Self.editMenu, Self.windowMenu, Self.helpMenu] }
    override func draw(_ canvas: StageCanvas, isInFront: Bool) { drawWindow(canvas, isInFront: isInFront, title: name) }
    override func pressed(_ keys: String) { if keys == "cmd+w" { isOpen = false } }
    override func chose(_ path: [String]) { if path.last == "Close" { isOpen = false } }
}

// MARK: - Safari

final class StageBrowser: StageApp {
    enum Page {
        /// A download is running, and its list is open. How much of it there is.
        case download(Double)
        case form
        case signedUp
        case text(String, [String])
    }

    struct Tab {
        var title: String
        var host: String
        var page: Page
    }

    var tabs: [Tab]
    var current = 0
    let isFrench: Bool
    /// What any address shows that is opened.
    var whatOpens: Tab?
    private(set) var fields = ["First name": StageField(), "Last name": StageField(), "Email": StageField(), "Team": StageField()]
    private(set) var size: String?
    private(set) var wantsLunch = false
    private var address = StageField()
    private var keyboard: String?
    private var choosesSize = false
    private static let order = ["First name", "Last name", "Email", "Team"]
    private static let sizes = ["S", "M", "L", "XL"]

    init(_ tabs: [Tab], isFrench: Bool = false, frame: CGRect = CGRect(x: 96, y: 48, width: 1090, height: 756)) {
        self.tabs = tabs
        self.isFrench = isFrench
        super.init("Safari", "com.apple.Safari", 401, icon: ("safari", .stageBlue), frame: frame)
    }

    /// Everything the form holds, in a line.
    var filledIn: String { (Self.order.map { "\($0): \(fields[$0]?.text ?? "")" } + ["size: \(size ?? "")", "lunch: \(wantsLunch)"]).joined(separator: ", ") }
    private var tab: Tab? { tabs.indices.contains(current) ? tabs[current] : nil }
    override var title: String { tab?.title ?? "" }

    override var menus: [StageMenuItem] {
        [StageMenuItem(title: "File", items: [StageMenuItem(title: "New Window", keys: "⌘N"), StageMenuItem(title: "New Tab", keys: "⌘T"), StageMenuItem(title: "Open Location…", keys: "⌘L"),
                                              StageMenuItem(title: "Close Window", keys: "⇧⌘W"), StageMenuItem(title: "Close Tab", keys: "⌘W"), .line, StageMenuItem(title: "Save As…", keys: "⌘S"),
                                              StageMenuItem(title: "Print…", keys: "⌘P")]),
         Self.editMenu,
         StageMenuItem(title: "View", items: [StageMenuItem(title: "Show Downloads", keys: "⌥⌘L"), StageMenuItem(title: "Reload Page", keys: "⌘R"), StageMenuItem(title: "Zoom In", keys: "⌘+")]),
         StageMenuItem(title: "History", items: [StageMenuItem(title: "Reopen Last Closed Tab", keys: "⇧⌘T", isEnabled: false)]), StageMenuItem(title: "Bookmarks"), Self.windowMenu, Self.helpMenu]
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront)
        let y = frame.minY + 26
        for (index, name) in ["sidebar.left", "chevron.left", "chevron.right"].enumerated() { canvas.symbol(name, frame.minX + 104 + CGFloat(index) * 34, y, size: 15, weight: .medium) }
        let bar = CGRect(x: frame.midX - 230, y: y - 15, width: 460, height: 30)
        canvas.fill(bar, .white, radius: 8)
        canvas.outline(bar, keyboard == "address" ? .stageBlue : .stageLine, radius: 8, width: keyboard == "address" ? 2.5 : 1)
        canvas.text(keyboard == "address" ? address.text : tab?.host ?? "", bar.minX, y - 8, width: bar.width, align: .center)
        canvas.place("address", bar)
        for (index, name) in ["square.and.arrow.up", "plus", "square.on.square"].enumerated() { canvas.symbol(name, frame.maxX - 96 + CGFloat(index) * 34, y, size: 15) }
        var top = frame.minY + 53
        if tabs.count > 1 {
            let width = frame.width / CGFloat(tabs.count)
            for (index, tab) in tabs.enumerated() {
                let place = CGRect(x: frame.minX + CGFloat(index) * width, y: top, width: width, height: 28)
                canvas.fill(place, index == current ? .white : .stageBar)
                canvas.text(tab.title, place.minX + 26, top + 6, size: 12, color: index == current ? .stageInk : .stageSoft, width: width - 52, lines: 1, align: .center)
                canvas.place("tab \(index + 1)", place)
                canvas.symbol("xmark", place.minX + 14, top + 14, size: 9)
                canvas.place("close tab \(index + 1)", CGRect(x: place.minX + 5, y: top + 5, width: 18, height: 18))
            }
            canvas.fill(CGRect(x: frame.minX, y: top + 28, width: frame.width, height: 1), .stageLine)
            top += 29
        }
        guard let tab else { return }
        switch tab.page {
        case .download(let share): drawDownload(canvas, share, top)
        case .form: drawForm(canvas, top)
        case .signedUp:
            canvas.symbol("checkmark.circle.fill", frame.midX, top + 170, size: 54, color: .stageGreen)
            canvas.text("You’re signed up!", frame.minX, top + 215, size: 26, weight: .bold, width: frame.width, align: .center)
        case .text(let heading, let lines):
            canvas.text(heading, frame.minX + 150, top + 52, size: 27, weight: .bold, width: frame.width - 300)
            var y = top + 118
            for line in lines { y += canvas.text(line, frame.minX + 150, y, size: 15, width: frame.width - 300).height + 15 }
        }
    }

    private func drawDownload(_ canvas: StageCanvas, _ share: Double, _ top: CGFloat) {
        canvas.fill(CGRect(x: frame.minX + 60, y: top + 60, width: 88, height: 88), .stageBlue, radius: 20)
        canvas.symbol("map.fill", frame.minX + 104, top + 104, size: 40, color: .white)
        canvas.text(isFrench ? "Merci d’avoir choisi Atlas Cartes" : "Thanks for choosing Atlas Maps", frame.minX + 60, top + 172, size: 30, weight: .bold)
        canvas.text(isFrench ? "Votre téléchargement a commencé. Une fois qu’il est terminé, ouvrez le fichier et suivez les étapes."
                        : "Your download has started. Once it has finished, open the file and follow the steps.", frame.minX + 60, top + 226, size: 16, color: .stageSoft, width: 560)
        for (index, step) in (isFrench ? ["Ouvrir le fichier téléchargé", "Glisser Atlas Cartes dans Applications", "Choisir votre région"]
                                  : ["Open the downloaded file", "Drag Atlas Maps to Applications", "Pick your region"]).enumerated() {
            let y = top + 300 + CGFloat(index) * 46
            canvas.fill(CGRect(x: frame.minX + 60, y: y, width: 28, height: 28), .stageBar, radius: 14)
            canvas.text("\(index + 1)", frame.minX + 60, y + 5, size: 14, weight: .semibold, width: 28, align: .center)
            canvas.text(step, frame.minX + 102, y + 4, size: 15)
        }
        // The list of downloads, as it opens when one begins.
        let list = CGRect(x: frame.maxX - 372, y: frame.minY + 46, width: 340, height: 118)
        canvas.shadowed(14, 0.3) { canvas.fill(list, .white, radius: 10) }
        canvas.outline(list, .stageLine, radius: 10)
        canvas.text(isFrench ? "Téléchargements" : "Downloads", list.minX + 16, list.minY + 12, weight: .semibold)
        canvas.text(isFrench ? "Effacer" : "Clear", list.maxX - 76, list.minY + 12, color: .stageBlue, width: 60, align: .right)
        canvas.symbol("externaldrive.fill", list.minX + 34, list.minY + 71, size: 26)
        canvas.text(isFrench ? "atlas-cartes-2026.dmg" : "atlas-maps-2026.dmg", list.minX + 64, list.minY + 42, weight: .medium)
        if share < 1 {
            let bar = CGRect(x: list.minX + 64, y: list.minY + 66, width: 232, height: 6)
            canvas.fill(bar, .stageLine, radius: 3)
            canvas.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width * share, height: 6), .stageBlue, radius: 3)
            canvas.symbol("xmark.circle", list.maxX - 24, list.minY + 69, size: 14)
            canvas.place("stop the download", CGRect(x: list.maxX - 34, y: list.minY + 59, width: 20, height: 20))
            canvas.text(isFrench ? "\(Int(share * 1030)) Mo sur 1,03 Go, encore 6 minutes" : "\(Int(share * 1030)) MB of 1.03 GB, 6 minutes left", list.minX + 64, list.minY + 80, size: 11, color: .stageSoft)
        } else {
            canvas.text(isFrench ? "1,03 Go" : "1.03 GB", list.minX + 64, list.minY + 64, size: 11, color: .stageSoft)
            canvas.symbol("magnifyingglass", list.maxX - 24, list.minY + 60, size: 13)
        }
    }

    private func drawForm(_ canvas: StageCanvas, _ top: CGFloat) {
        let x = frame.minX + 235, wide: CGFloat = 620
        canvas.text("Harbour Fun Run", x, top + 34, size: 28, weight: .bold)
        canvas.text("Sign up by Friday. We’ll have your shirt ready at the start.", x, top + 76, size: 14, color: .stageSoft)
        func label(_ words: String, _ y: CGFloat, _ x: CGFloat) { canvas.text(words, x, y, weight: .medium) }
        func box(_ name: String, _ hint: String, _ frame: CGRect) {
            canvas.field(fields[name] ?? StageField(), frame, name, hasKeyboard: keyboard == name, hint: hint, size: 14)
        }
        label("First name", top + 118, x)
        box("First name", "", CGRect(x: x, y: top + 140, width: 300, height: 36))
        label("Last name", top + 118, x + 320)
        box("Last name", "", CGRect(x: x + 320, y: top + 140, width: 300, height: 36))
        label("Email", top + 196, x)
        box("Email", "name@example.com", CGRect(x: x, y: top + 218, width: wide, height: 36))
        label("T-shirt size", top + 274, x)
        let choice = CGRect(x: x, y: top + 296, width: 300, height: 36)
        canvas.fill(choice, .white, radius: 6)
        canvas.outline(choice, .stageLine, radius: 6)
        canvas.text(size ?? "Choose…", choice.minX + 10, choice.midY - 9, size: 14, color: size == nil ? .stageFaint : .stageInk)
        canvas.symbol("chevron.up.chevron.down", choice.maxX - 16, choice.midY, size: 11)
        canvas.place("T-shirt size", choice)
        label("Team (optional)", top + 274, x + 320)
        box("Team", "", CGRect(x: x + 320, y: top + 296, width: 300, height: 36))
        let tick = CGRect(x: x, y: top + 356, width: 18, height: 18)
        canvas.fill(tick, wantsLunch ? .stageBlue : .white, radius: 4)
        canvas.outline(tick, wantsLunch ? .stageBlue : .stageFaint, radius: 4)
        if wantsLunch { canvas.symbol("checkmark", tick.midX, tick.midY, size: 11, weight: .bold, color: .white) }
        canvas.text("Vegetarian lunch, please", x + 28, top + 356, size: 14)
        canvas.place("lunch", CGRect(x: x, y: top + 350, width: 220, height: 30))
        canvas.button("Sign Up", CGRect(x: x, y: top + 408, width: 130, height: 38), "Sign Up", .main, size: 14)
        canvas.button("Clear Form", CGRect(x: x + 146, y: top + 408, width: 120, height: 38), "Clear Form", size: 14)
        guard choosesSize else { return }
        let list = CGRect(x: choice.minX, y: choice.maxY + 4, width: choice.width, height: CGFloat(Self.sizes.count) * 32 + 8)
        canvas.shadowed(12, 0.28) { canvas.fill(list, .white, radius: 8) }
        canvas.place("list", list)
        for (index, size) in Self.sizes.enumerated() {
            let row = CGRect(x: list.minX, y: list.minY + 4 + CGFloat(index) * 32, width: list.width, height: 32)
            canvas.text(size, row.minX + 12, row.midY - 9, size: 14)
            canvas.place("size \(size)", row)
        }
    }

    override var controls: [StageControl] {
        guard let tab else { return [] }
        switch tab.page {
        case .form:
            return Self.order.map { StageControl(place: $0, role: "AXTextField", title: $0 == "Team" ? "Team (optional)" : $0, field: fields[$0], hasKeyboard: keyboard == $0) }
                + [StageControl(place: "T-shirt size", role: "AXPopUpButton", title: "T-shirt size: \(size ?? "Choose…")"), StageControl(place: "lunch", role: "AXCheckBox", title: "Vegetarian lunch, please", isOn: wantsLunch),
                   StageControl(place: "Sign Up", role: "AXButton", title: "Sign Up"), StageControl(place: "Clear Form", role: "AXButton", title: "Clear Form")]
        case .text(let heading, let lines): return [StageControl(place: "page", role: "AXStaticText", title: ([heading] + lines).joined(separator: "\n"))]
        case .signedUp: return [StageControl(place: "page", role: "AXStaticText", title: "You’re signed up!")]
        case .download: return []
        }
    }

    override func filled(_ place: String, with text: String) { if fields[place] != nil { fields[place] = StageField(text: text) } }

    override func clicked(_ place: String, _ press: StagePress) {
        let wasChoosing = choosesSize
        choosesSize = false
        if place.hasPrefix("size ") {
            size = String(place.dropFirst(5))
        } else if place == "T-shirt size" {
            choosesSize = !wasChoosing
        } else if fields[place] != nil {
            keyboard = place
            fields[place]?.isSelected = press.count > 1
        } else if place == "address" {
            keyboard = "address"
            address = StageField(text: tab?.host ?? "", isSelected: true)
        } else if place == "lunch" {
            wantsLunch.toggle()
        } else if place == "Sign Up" {
            tabs[current].page = .signedUp
        } else if place == "Clear Form" {
            for name in Self.order { fields[name] = StageField() }
        } else if place.hasPrefix("close tab "), let number = Int(place.dropFirst(10)) {
            close(number - 1)
        } else if place.hasPrefix("tab "), let number = Int(place.dropFirst(4)) {
            current = number - 1
        } else {
            keyboard = nil
        }
    }

    private func close(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty { isOpen = false }
        current = min(current, max(tabs.count - 1, 0))
    }

    override func typed(_ text: String) {
        guard let keyboard else { return }
        if keyboard == "address" { address.type(text) } else { fields[keyboard]?.type(text) }
    }

    override func pressed(_ keys: String) {
        switch keys {
        case "tab", "shift+tab":
            guard let keyboard, let index = Self.order.firstIndex(of: keyboard) else { return }
            let next = index + (keys == "tab" ? 1 : -1)
            self.keyboard = Self.order.indices.contains(next) ? Self.order[next] : nil
            guard let name = self.keyboard, let hasText = fields[name].map({ !$0.text.isEmpty }) else { return }
            fields[name]?.isSelected = hasText
        case "backspace":
            if keyboard == "address" { address.erase() } else if let keyboard { fields[keyboard]?.erase() }
        case "cmd+a":
            if keyboard == "address" { address.isSelected = true } else if let keyboard { fields[keyboard]?.isSelected = true }
        case "return":
            if keyboard == "address", !address.text.isEmpty { opened(URL(string: "https://" + address.text.replacingOccurrences(of: " ", with: "+")) ?? URL(fileURLWithPath: "/")) }
            else if keyboard != nil { tabs[current].page = .signedUp }
        case "cmd+l":
            clicked("address", StagePress())
        case "cmd+w":
            close(current)
        case "cmd+shift+w":
            isOpen = false
        case "cmd+t":
            tabs.append(Tab(title: "Start Page", host: "", page: .text("Favourites", [])))
            current = tabs.count - 1
        case "escape":
            choosesSize = false
        default:
            break
        }
    }

    override func chose(_ path: [String]) {
        switch path.last {
        case "Close Tab": close(current)
        case "Close Window": isOpen = false
        case "New Tab": pressed("cmd+t")
        case "Open Location…": pressed("cmd+l")
        case "Select All": pressed("cmd+a")
        default: break
        }
    }

    override func opened(_ address: URL) {
        keyboard = nil
        let host = address.host ?? "example.com"
        let page = whatOpens.map { Tab(title: $0.title, host: host, page: $0.page) } ?? Tab(title: host, host: host, page: .text(host, ["This page has nothing on it."]))
        tabs.append(page)
        current = tabs.count - 1
    }
}

// MARK: - Mail

final class StageMail: StageApp {
    struct Message {
        var from: String
        var address: String
        var subject: String
        var time: String
        var body: String
        var color = NSColor.stageBlue
    }

    private(set) var messages: [Message]
    private(set) var picked: Set<Int> = [0]
    private(set) var archived: [String] = []
    private(set) var trashed: [String] = []
    /// What was sent, with whom to.
    private(set) var sent: [(to: String, text: String)] = []
    /// The answer being written, if one is.
    var reply: StageField?
    private var hasKeyboard = false

    init(_ messages: [Message], reply: String? = nil, frame: CGRect = CGRect(x: 112, y: 46, width: 1160, height: 764)) {
        self.messages = messages
        self.reply = reply.map { StageField(text: $0) }
        hasKeyboard = reply != nil
        super.init("Mail", "com.apple.mail", 402, icon: ("envelope.fill", .stageBlue), frame: frame)
    }

    override var title: String { "Inbox (\(messages.count) messages)" }
    private var shown: Message? { picked.count == 1 ? picked.first.flatMap { messages.indices.contains($0) ? messages[$0] : nil } : nil }

    override var menus: [StageMenuItem] {
        let has = !picked.isEmpty
        return [StageMenuItem(title: "File", items: [StageMenuItem(title: "New Message", keys: "⌘N"), StageMenuItem(title: "Close", keys: "⌘W"), StageMenuItem(title: "Print…", keys: "⌘P")]), Self.editMenu,
                StageMenuItem(title: "View", items: [StageMenuItem(title: "Sort By", items: [StageMenuItem(title: "Date", isChecked: true), StageMenuItem(title: "From")])]),
                StageMenuItem(title: "Mailbox", items: [StageMenuItem(title: "Get All New Mail", keys: "⇧⌘N")]),
                StageMenuItem(title: "Message", items: [StageMenuItem(title: "Send", keys: "⇧⌘D", isEnabled: reply != nil), .line, StageMenuItem(title: "Reply", keys: "⌘R", isEnabled: has),
                                                        StageMenuItem(title: "Reply All", keys: "⇧⌘R", isEnabled: has), StageMenuItem(title: "Forward", keys: "⇧⌘F", isEnabled: has), .line,
                                                        StageMenuItem(title: "Archive", keys: "⌃⌘A", isEnabled: has), StageMenuItem(title: "Move to Trash", keys: "⌫", isEnabled: has)]),
                Self.windowMenu, Self.helpMenu]
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront)
        let listWidth: CGFloat = 336, top = frame.minY + 53
        canvas.text("Inbox", frame.minX + 92, frame.minY + 9, size: 14, weight: .bold)
        canvas.text("\(messages.count) messages", frame.minX + 92, frame.minY + 28, size: 11, color: .stageSoft)
        let tools = [("Archive", "archivebox"), ("Move to Trash", "trash"), ("Reply", "arrowshape.turn.up.left"), ("Forward", "arrowshape.turn.up.right"), ("New Message", "square.and.pencil")]
        for (index, tool) in tools.enumerated() {
            let place = CGRect(x: frame.minX + listWidth + 24 + CGFloat(index) * 48, y: frame.minY + 10, width: 36, height: 32)
            canvas.symbol(tool.1, place.midX, place.midY, size: 16)
            canvas.place(tool.0, place)
        }
        for (index, message) in messages.enumerated() {
            let row = CGRect(x: frame.minX + 8, y: top + 8 + CGFloat(index) * 72, width: listWidth - 16, height: 68)
            if picked.contains(index) { canvas.fill(row, .stagePicked, radius: 8) }
            canvas.text(message.from, row.minX + 14, row.minY + 7, weight: .semibold, width: 210, lines: 1)
            canvas.text(message.time, row.maxX - 80, row.minY + 8, size: 11, color: .stageSoft, width: 70, align: .right)
            canvas.text(message.subject, row.minX + 14, row.minY + 26, size: 12, width: row.width - 28, lines: 1)
            canvas.text(message.body.replacingOccurrences(of: "\n", with: " "), row.minX + 14, row.minY + 45, size: 12, color: .stageSoft, width: row.width - 28, lines: 1)
            canvas.place("message \(index + 1)", row)
        }
        canvas.fill(CGRect(x: frame.minX + listWidth, y: top, width: 1, height: frame.height - 53), .stageLine)
        let x = frame.minX + listWidth + 28, wide = frame.width - listWidth - 56
        guard let message = shown else {
            canvas.text(picked.isEmpty ? "No Message Selected" : "\(picked.count) messages selected", x, frame.midY, size: 20, color: .stageFaint, width: wide, align: .center)
            return
        }
        canvas.fill(CGRect(x: x, y: top + 20, width: 38, height: 38), message.color, radius: 19)
        canvas.text(String(message.from.prefix(1)), x, top + 29, size: 17, weight: .semibold, color: .white, width: 38, align: .center)
        canvas.text(message.from, x + 50, top + 20, size: 14, weight: .semibold)
        canvas.text(message.address, x + 50, top + 40, size: 12, color: .stageSoft)
        canvas.text(message.time, x + wide - 90, top + 22, size: 12, color: .stageSoft, width: 90, align: .right)
        canvas.text(message.subject, x, top + 78, size: 18, weight: .bold, width: wide)
        let body = canvas.text(message.body, x, top + 114, size: 14, width: wide)
        canvas.place("the message", CGRect(x: x, y: top + 114, width: wide, height: max(body.height, 20)))
        if let reply {
            let box = CGRect(x: x, y: frame.maxY - 268, width: wide, height: 200)
            canvas.text("Reply to \(message.from)", x, box.minY - 24, size: 12, weight: .medium, color: .stageSoft)
            canvas.field(reply, box, "the reply", hasKeyboard: hasKeyboard, hint: "Write your reply", size: 14, isTall: true)
            canvas.button("Send", CGRect(x: box.maxX - 90, y: box.maxY + 12, width: 90, height: 32), "Send", reply.text.isEmpty ? .off : .main)
            canvas.button("Discard", CGRect(x: box.maxX - 190, y: box.maxY + 12, width: 90, height: 32), "Discard")
        } else if let last = sent.last, last.to == message.from {
            canvas.text("You replied just now:", x, frame.maxY - 150, size: 12, color: .stageSoft)
            canvas.text(last.text, x, frame.maxY - 128, size: 13, color: .stageSoft, width: wide, lines: 4)
        }
    }

    override var controls: [StageControl] {
        var found = ["Archive", "Move to Trash", "Reply", "Forward", "New Message"].map { StageControl(place: $0, role: "AXButton", title: $0, isEnabled: $0 == "New Message" || !picked.isEmpty) }
        found += messages.enumerated().map { index, message in
            StageControl(id: "row \(message.subject)", place: "message \(index + 1)", role: "AXRow", title: "\(message.from), \(message.subject)", isPicked: picked.contains(index))
        }
        guard let message = shown else { return found }
        found.append(StageControl(place: "the message", role: "AXStaticText", title: "\(message.from) <\(message.address)>: \(message.subject)\n\(message.body)"))
        if let reply {
            found += [StageControl(place: "the reply", role: "AXTextArea", title: "Reply to \(message.from)", field: reply, hasKeyboard: hasKeyboard), StageControl(place: "Send", role: "AXButton", title: "Send", isEnabled: !reply.text.isEmpty),
                      StageControl(place: "Discard", role: "AXButton", title: "Discard")]
        } else if let last = sent.last, last.to == message.from {
            found.append(StageControl(id: "sent", place: "the message", role: "AXStaticText", title: "You replied just now: \(last.text)"))
        }
        return found
    }

    override func filled(_ place: String, with text: String) {
        if place == "the reply" { reply = StageField(text: text) }
    }

    private func send() {
        guard let text = reply?.text, !text.isEmpty, let message = shown else { return }
        sent.append((message.from, text))
        reply = nil
    }

    private func takeAway(_ into: inout [String]) {
        into += picked.sorted().filter(messages.indices.contains).map { messages[$0].subject }
        for index in picked.sorted().reversed() where messages.indices.contains(index) { messages.remove(at: index) }
        // As Mail does, the next one is picked then.
        picked = messages.isEmpty ? [] : [min(picked.min() ?? 0, messages.count - 1)]
        reply = nil
    }

    override func clicked(_ place: String, _ press: StagePress) {
        hasKeyboard = place == "the reply"
        if place.hasPrefix("message "), let number = Int(place.dropFirst(8)) {
            if press.modifiers.contains("cmd") {
                if picked.remove(number - 1) == nil { picked.insert(number - 1) }
            } else if press.modifiers.contains("shift"), let first = picked.min() {
                picked = Set(min(first, number - 1)...max(first, number - 1))
            } else {
                if picked != [number - 1] { reply = nil }
                picked = [number - 1]
            }
            return
        }
        switch place {
        case "Send": send()
        case "Discard": reply = nil
        case "Reply": if reply == nil, shown != nil { (reply, hasKeyboard) = (StageField(), true) }
        case "Archive": takeAway(&archived)
        case "Move to Trash": takeAway(&trashed)
        case "the reply": if press.count > 2 { reply?.isSelected = true }
        default: break
        }
    }

    override func typed(_ text: String) { if hasKeyboard { reply?.type(text) } }

    override func pressed(_ keys: String) {
        switch keys {
        case "backspace", "cmd+backspace": if hasKeyboard, reply != nil { reply?.erase() } else { takeAway(&trashed) }
        case "cmd+a": if hasKeyboard { reply?.isSelected = true }
        case "return", "shift+return": if hasKeyboard { reply?.type("\n") }
        case "cmd+r": clicked("Reply", StagePress())
        case "cmd+shift+d": send()
        case "cmd+ctrl+a": takeAway(&archived)
        case "down", "up":
            guard !hasKeyboard, let now = picked.first else { return }
            picked = [min(max(now + (keys == "down" ? 1 : -1), 0), max(messages.count - 1, 0))]
        default: break
        }
    }

    override func chose(_ path: [String]) {
        switch path.last {
        case "Send": send()
        case "Reply": clicked("Reply", StagePress())
        case "Archive": takeAway(&archived)
        case "Move to Trash": takeAway(&trashed)
        case "Select All": pressed("cmd+a")
        default: break
        }
    }
}

/// A message in a window of its own, beside the list: the user is in Mail themselves.
final class StageMailMessage: StageApp {
    private let message: StageMail.Message

    init(_ message: StageMail.Message, frame: CGRect = CGRect(x: 470, y: 300, width: 640, height: 430)) {
        self.message = message
        super.init("Mail", "com.apple.mail", 402, icon: ("envelope.fill", .stageBlue), frame: frame)
        window = 1
    }

    override var title: String { message.subject }
    override var menus: [StageMenuItem] { StageMail([message]).menus }
    override var controls: [StageControl] { [StageControl(place: "the message", role: "AXStaticText", title: message.body)] }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront, title: title)
        canvas.text(message.from, frame.minX + 36, frame.minY + 80, size: 14, weight: .semibold)
        canvas.text(message.body, frame.minX + 36, frame.minY + 116, size: 14, width: frame.width - 72)
        canvas.place("the message", CGRect(x: frame.minX + 36, y: frame.minY + 116, width: frame.width - 72, height: 200))
    }
}

// MARK: - Reminders

final class StageReminders: StageApp {
    private(set) var reminders = ["Water the plants", "Return the library books"]
    /// The one being written.
    private var draft: StageField?

    init(isOpen: Bool = false, frame: CGRect = CGRect(x: 300, y: 150, width: 700, height: 460)) {
        super.init("Reminders", "com.apple.reminders", 409, icon: ("checklist", .stageSoft), frame: frame)
        self.isOpen = isOpen
    }

    /// Everything on the list, what is being written included.
    var all: [String] { reminders + (draft.map { $0.text.isEmpty ? [] : [$0.text] } ?? []) }
    override var title: String { "Reminders" }
    override var menus: [StageMenuItem] {
        [StageMenuItem(title: "File", items: [StageMenuItem(title: "New Reminder", keys: "⌘N"), StageMenuItem(title: "New List", keys: "⇧⌘N"), StageMenuItem(title: "Close", keys: "⌘W")]), Self.editMenu, Self.windowMenu, Self.helpMenu]
    }

    private func finish() {
        if let text = draft?.text.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { reminders.append(text) }
        draft = nil
    }

    private func begin() {
        finish()
        draft = StageField()
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront, title: title)
        let plus = CGRect(x: frame.maxX - 50, y: frame.minY + 10, width: 32, height: 32)
        canvas.symbol("plus", plus.midX, plus.midY, size: 16)
        canvas.place("New Reminder", plus)
        for (index, name) in reminders.enumerated() {
            let y = frame.minY + 76 + CGFloat(index) * 38
            canvas.outline(CGRect(x: frame.minX + 36, y: y, width: 18, height: 18), .stageFaint, radius: 9)
            canvas.text(name, frame.minX + 68, y, size: 14)
            canvas.place("reminder \(index + 1)", CGRect(x: frame.minX + 30, y: y - 8, width: frame.width - 60, height: 34))
        }
        guard let draft else { return }
        canvas.field(draft, CGRect(x: frame.minX + 60, y: frame.minY + 68 + CGFloat(reminders.count) * 38, width: frame.width - 100, height: 32), "the new reminder", hasKeyboard: true, hint: "New reminder", size: 14)
    }

    override var controls: [StageControl] {
        [StageControl(place: "New Reminder", role: "AXButton", title: "New Reminder")]
            + reminders.enumerated().map { StageControl(id: "row \($1)", place: "reminder \($0 + 1)", role: "AXRow", title: $1, isPicked: false) }
            + (draft.map { [StageControl(place: "the new reminder", role: "AXTextField", title: "Title of the new reminder", field: $0, hasKeyboard: true)] } ?? [])
    }

    override func filled(_ place: String, with text: String) { if draft != nil { draft = StageField(text: text) } }
    override func clicked(_ place: String, _ press: StagePress) { if place == "New Reminder" { begin() } else if place != "the new reminder" { finish() } }
    override func typed(_ text: String) { draft?.type(text) }
    override func chose(_ path: [String]) { if path.last == "New Reminder" { begin() } else if path.last == "Close" { isOpen = false } }
    override func pressed(_ keys: String) {
        switch keys {
        case "cmd+n": begin()
        case "return", "escape": finish()
        case "backspace": draft?.erase()
        case "cmd+a": draft?.isSelected = true
        case "cmd+w": isOpen = false
        default: break
        }
    }
}

// MARK: - Messages

final class StageMessages: StageApp {
    /// Sam has answered.
    var hasAnswer = false
    private(set) var open: Int?
    private var draft = StageField()
    private let others = [("Maya", "See you on Sunday!", "Yesterday", NSColor.stageOrange), ("Book club", "Theo: I’m only on chapter 3", "Sunday", NSColor.stageGreen)]

    init(open: Int? = nil, frame: CGRect = CGRect(x: 742, y: 78, width: 600, height: 520)) {
        self.open = open
        super.init("Messages", "com.apple.MobileSMS", 403, icon: ("message.fill", .stageGreen), frame: frame)
    }

    override var title: String { open == 0 ? "Sam" : open.map { others[$0 - 1].0 } ?? "Messages" }
    override var menus: [StageMenuItem] {
        [StageMenuItem(title: "File", items: [StageMenuItem(title: "New Message", keys: "⌘N"), StageMenuItem(title: "Close", keys: "⌘W")]), Self.editMenu,
         StageMenuItem(title: "Conversation", items: [StageMenuItem(title: "Mark as Unread", keys: "⇧⌘U"), StageMenuItem(title: "Delete Conversation…", isEnabled: open != nil)]), Self.windowMenu, Self.helpMenu]
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront)
        let side: CGFloat = 230, top = frame.minY + 53
        let rows = [("Sam", hasAnswer ? "Yes! See you at seven" : "You: Are we still on for Friday?", hasAnswer ? "now" : "9:12 AM", NSColor.stageBlue)] + others
        for (index, row) in rows.enumerated() {
            let place = CGRect(x: frame.minX + 8, y: top + 8 + CGFloat(index) * 62, width: side - 16, height: 58)
            if open == index { canvas.fill(place, .stagePicked, radius: 8) }
            if index == 0, hasAnswer, open != 0 { canvas.fill(CGRect(x: place.minX + 3, y: place.midY - 4, width: 8, height: 8), .stageBlue, radius: 4) }
            canvas.fill(CGRect(x: place.minX + 14, y: place.minY + 11, width: 36, height: 36), row.3, radius: 18)
            canvas.text(String(row.0.prefix(1)), place.minX + 14, place.minY + 19, size: 16, weight: .semibold, color: .white, width: 36, align: .center)
            canvas.text(row.0, place.minX + 58, place.minY + 9, weight: .semibold)
            canvas.text(row.2, place.maxX - 72, place.minY + 10, size: 10.5, color: .stageSoft, width: 66, align: .right)
            canvas.text(row.1, place.minX + 58, place.minY + 30, size: 12, color: .stageSoft, width: place.width - 68, lines: 1)
            canvas.place(row.0, place)
        }
        canvas.fill(CGRect(x: frame.minX + side, y: top, width: 1, height: frame.height - 53), .stageLine)
        let x = frame.minX + side + 18, wide = frame.width - side - 36
        guard let open else { return _ = canvas.text("No Conversation Selected", x, frame.midY, size: 16, color: .stageFaint, width: wide, align: .center) }
        canvas.text(rows[open].0, x, frame.minY + 17, size: 14, weight: .semibold, width: wide, align: .center)
        func bubble(_ words: String, _ y: CGFloat, isMine: Bool) {
            let width = StageCanvas.width(words, size: 13) + 26
            let place = CGRect(x: isMine ? x + wide - width : x, y: y, width: width, height: 32)
            canvas.fill(place, isMine ? .stageBlue : NSColor(white: 0.91, alpha: 1), radius: 16)
            canvas.text(words, place.minX + 13, y + 8, color: isMine ? .white : .stageInk)
        }
        if open == 0 {
            bubble("Dinner at ours this week?", top + 24, isMine: false)
            bubble("I’d love that. Friday?", top + 66, isMine: true)
            bubble("Are we still on for Friday?", top + 122, isMine: true)
            if hasAnswer { bubble("Yes! See you at seven", top + 178, isMine: false) }
        } else {
            bubble(open == 1 ? "See you on Sunday!" : "I’m only on chapter 3", top + 24, isMine: false)
        }
        canvas.field(draft, CGRect(x: x, y: frame.maxY - 48, width: wide, height: 34), "the text field", hasKeyboard: isInFront, hint: "Message")
    }

    override func clicked(_ place: String, _ press: StagePress) {
        if place == "Sam" { open = 0 } else if let index = others.firstIndex(where: { $0.0 == place }) { open = index + 1 }
    }

    override func typed(_ text: String) { draft.type(text) }
    override func pressed(_ keys: String) {
        switch keys {
        case "backspace": draft.erase()
        case "return": draft = StageField()
        case "cmd+w": isOpen = false
        default: break
        }
    }
}

// MARK: - Finder

final class StageFinder: StageApp {
    struct Item: Equatable {
        enum Kind: String { case folder = "Folder", pdf = "PDF Document", picture = "JPEG image", text = "Plain Text", sheet = "Spreadsheet" }
        var name: String
        var kind: Kind
        var size: String
        var date: String
        /// The tag it has, if any.
        var tag: NSColor?
    }

    let place: String
    /// What is in the folder on show, and in those in it.
    private(set) var items: [Item]
    private(set) var inside: [String: [Item]] = [:]
    /// The folder in it that is on show instead.
    private(set) var opened: String?
    private(set) var picked: Set<String> = []
    private(set) var trashed: [String] = []
    /// The item whose name is being changed, and what it will be.
    private var renamed: (old: String, new: StageField)?
    private var before: [(items: [Item], inside: [String: [Item]], what: String)] = []
    private var cut: Set<String> = []

    init(_ place: String, _ items: [Item], frame: CGRect = CGRect(x: 150, y: 70, width: 960, height: 600)) {
        self.place = place
        self.items = items
        super.init("Finder", "com.apple.finder", 404, icon: ("folder.fill", NSColor(srgbRed: 0.20, green: 0.62, blue: 0.95, alpha: 1)), frame: frame)
        sort()
    }

    override var title: String { opened ?? place }
    private var rows: [Item] { opened.map { inside[$0] ?? [] } ?? items }
    /// The names in the folder on show at first, and in those in it, such as “Invoices: march.pdf, april.pdf”.
    var contents: String {
        ([items.map(\.name).joined(separator: ", ")] + inside.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.map(\.name).sorted().joined(separator: ", "))" }).joined(separator: "; ")
    }

    override var menus: [StageMenuItem] {
        let has = !picked.isEmpty
        return [StageMenuItem(title: "File", items: [StageMenuItem(title: "New Finder Window", keys: "⌘N"), StageMenuItem(title: "New Folder", keys: "⇧⌘N"), StageMenuItem(title: "Open", keys: "⌘O", isEnabled: has),
                                                     StageMenuItem(title: "Close Window", keys: "⌘W"), .line, StageMenuItem(title: "Get Info", keys: "⌘I", isEnabled: has),
                                                     StageMenuItem(title: "Rename", isEnabled: picked.count == 1), .line, StageMenuItem(title: "Move to Trash", keys: "⌘⌫", isEnabled: has)]),
                StageMenuItem(title: "Edit", items: [StageMenuItem(title: before.last.map { "Undo \($0.what)" } ?? "Undo", keys: "⌘Z", isEnabled: !before.isEmpty), StageMenuItem(title: "Redo", keys: "⇧⌘Z", isEnabled: false), .line,
                                                     StageMenuItem(title: "Cut", keys: "⌘X", isEnabled: false), StageMenuItem(title: "Copy", keys: "⌘C", isEnabled: has), StageMenuItem(title: "Paste", keys: "⌘V", isEnabled: !cut.isEmpty),
                                                     StageMenuItem(title: "Select All", keys: "⌘A")]),
                StageMenuItem(title: "View", items: [StageMenuItem(title: "as Icons", keys: "⌘1"), StageMenuItem(title: "as List", keys: "⌘2", isChecked: true), .line, StageMenuItem(title: "Clean Up", isEnabled: false)]),
                StageMenuItem(title: "Go", items: [StageMenuItem(title: "Back", keys: "⌘[", isEnabled: opened != nil), StageMenuItem(title: "Enclosing Folder", keys: "⌘↑"), .line, StageMenuItem(title: "Documents", keys: "⇧⌘O"),
                                                   StageMenuItem(title: "Downloads", keys: "⌥⌘L")]),
                Self.windowMenu, Self.helpMenu]
    }

    private func sort() {
        items.sort { ($0.kind == .folder ? 0 : 1, $0.name.lowercased()) < ($1.kind == .folder ? 0 : 1, $1.name.lowercased()) }
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront)
        let side: CGFloat = 180, top = frame.minY + 53
        canvas.fill(CGRect(x: frame.minX + 1, y: top, width: side, height: frame.height - 65), NSColor(srgbRed: 0.94, green: 0.945, blue: 0.96, alpha: 1))
        canvas.text("Favorites", frame.minX + 16, top + 14, size: 11, weight: .semibold, color: .stageSoft)
        for (index, entry) in [("Desktop", "menubar.dock.rectangle"), ("Documents", "doc"), ("Downloads", "arrow.down.circle"), ("Pictures", "photo")].enumerated() {
            canvas.symbol(entry.1, frame.minX + 27, top + 47 + CGFloat(index) * 28, size: 13, color: .stageBlue)
            canvas.text(entry.0, frame.minX + 44, top + 38 + CGFloat(index) * 28)
            canvas.place("sidebar \(entry.0)", CGRect(x: frame.minX + 8, y: top + 34 + CGFloat(index) * 28, width: side - 16, height: 26))
        }
        canvas.symbol("chevron.left", frame.minX + side + 24, frame.minY + 26, size: 15, weight: .medium, color: opened == nil ? .stageFaint : .stageInk)
        canvas.place("Back", CGRect(x: frame.minX + side + 10, y: frame.minY + 11, width: 28, height: 30))
        canvas.symbol("chevron.right", frame.minX + side + 54, frame.minY + 26, size: 15, weight: .medium, color: .stageFaint)
        canvas.text(title, frame.minX + side + 80, frame.minY + 17, size: 14, weight: .bold)
        canvas.symbol("magnifyingglass", frame.maxX - 30, frame.minY + 26, size: 15)
        let x = frame.minX + side + 12, wide = frame.width - side - 24
        for (words, at) in [("Name", 34.0), ("Date Modified", 360), ("Size", 530), ("Kind", 620)] { canvas.text(words, x + at, top + 7, size: 11, weight: .semibold, color: .stageSoft) }
        canvas.fill(CGRect(x: x, y: top + 26, width: wide, height: 1), .stageLine)
        for (index, item) in rows.enumerated() {
            let row = CGRect(x: x, y: top + 30 + CGFloat(index) * 28, width: wide, height: 27)
            let isPicked = picked.contains(item.name)
            if isPicked { canvas.fill(row, .stageBlue, radius: 6) } else if index % 2 == 1 { canvas.fill(row, NSColor(white: 0.975, alpha: 1), radius: 6) }
            let ink: NSColor = isPicked ? .white : .stageInk, soft: NSColor = isPicked ? .white : .stageSoft
            let symbol = ["folder.fill", "doc.richtext", "photo", "doc.text", "tablecells"][[.folder, .pdf, .picture, .text, .sheet].firstIndex(of: item.kind) ?? 0]
            canvas.symbol(symbol, row.minX + 18, row.midY, size: 14, color: isPicked ? .white : item.kind == .folder ? NSColor(srgbRed: 0.30, green: 0.66, blue: 0.96, alpha: 1) : .stageSoft)
            if let renamed, renamed.old == item.name {
                let field = CGRect(x: row.minX + 30, y: row.minY + 2, width: 240, height: 23)
                canvas.fill(field, .white, radius: 3)
                canvas.outline(field, .stageBlue, radius: 3, width: 2)
                if renamed.new.isSelected { canvas.fill(CGRect(x: field.minX + 4, y: field.minY + 3, width: StageCanvas.width(renamed.new.text, size: 13), height: 17), .stagePicked) }
                canvas.text(renamed.new.text, field.minX + 4, field.minY + 3)
            } else {
                let used = canvas.text(item.name, row.minX + 34, row.minY + 5, color: ink, width: 300, lines: 1)
                if let tag = item.tag { canvas.fill(CGRect(x: row.minX + 42 + used.width, y: row.midY - 5, width: 10, height: 10), tag, radius: 5) }
            }
            canvas.text(item.date, row.minX + 360, row.minY + 6, size: 12, color: soft)
            canvas.text(item.size, row.minX + 530, row.minY + 6, size: 12, color: soft)
            canvas.text(item.kind.rawValue, row.minX + 620, row.minY + 6, size: 12, color: soft)
            canvas.place("“\(item.name)”", row)
        }
        canvas.fill(CGRect(x: frame.minX + side, y: frame.maxY - 28, width: frame.width - side, height: 1), .stageLine)
        canvas.text(picked.isEmpty ? "\(rows.count) items" : "\(picked.count) of \(rows.count) selected", x, frame.maxY - 22, size: 11, color: .stageSoft, width: wide, align: .center)
    }

    override var controls: [StageControl] {
        ["Desktop", "Documents", "Downloads", "Pictures"].map { StageControl(place: "sidebar \($0)", role: "AXButton", title: $0) }
            + rows.map { StageControl(place: "“\($0.name)”", role: "AXRow", title: "\($0.name), \($0.kind.rawValue)", isPicked: picked.contains($0.name)) }
    }

    private func name(_ place: String) -> String? {
        place.hasPrefix("“") ? String(place.dropFirst().dropLast()) : nil
    }

    private func remember(_ what: String) { before.append((items, inside, what)) }

    /// Puts what is picked into a folder that shows, or back up from one.
    private func move(_ names: Set<String>, to folder: String?) {
        guard !names.isEmpty else { return }
        remember("Move")
        var moved: [Item] = items.filter { names.contains($0.name) && $0.name != folder }
        items.removeAll { item in moved.contains(item) }
        for (key, list) in inside {
            let out = list.filter { names.contains($0.name) }
            moved += out
            inside[key] = list.filter { !names.contains($0.name) }
        }
        if let folder { inside[folder, default: []] += moved } else { items += moved }
        sort()
        picked = []
    }

    private func undo() {
        guard let last = before.popLast() else { return }
        (items, inside) = (last.items, last.inside)
        picked = []
    }

    private func finishRenaming() {
        guard let renamed else { return }
        self.renamed = nil
        guard !renamed.new.text.isEmpty, renamed.new.text != renamed.old else { return }
        remember("Rename")
        for index in items.indices where items[index].name == renamed.old { items[index].name = renamed.new.text }
        for (key, list) in inside { inside[key] = list.map { item in
            var item = item
            if item.name == renamed.old { item.name = renamed.new.text }
            return item
        } }
        if let list = inside.removeValue(forKey: renamed.old) { inside[renamed.new.text] = list }
        picked = [renamed.new.text]
        sort()
    }

    override func clicked(_ place: String, _ press: StagePress) {
        finishRenaming()
        guard let name = name(place) else {
            if place == "Back" { (opened, picked) = (nil, []) } else if place == "window" { picked = [] }
            return
        }
        if press.count > 1 { return open(name) }
        if press.modifiers.contains("cmd") {
            if picked.remove(name) == nil { picked.insert(name) }
        } else if press.modifiers.contains("shift"), let last = rows.firstIndex(where: { $0.name == name }), let first = rows.firstIndex(where: { picked.contains($0.name) }) {
            picked = Set(rows[min(first, last)...max(first, last)].map(\.name))
        } else {
            picked = [name]
        }
    }

    private func open(_ name: String) {
        guard rows.first(where: { $0.name == name })?.kind == .folder else { return }
        (opened, picked) = (name, [])
    }

    override func dragged(from place: String, to other: String?, by distance: CGSize) {
        guard let name = name(place) else {
            if place == "window" { frame = frame.offsetBy(dx: distance.width, dy: distance.height) }
            return
        }
        let names = picked.contains(name) ? picked : [name]
        guard let other = other.flatMap({ self.name($0) }), !names.contains(other), rows.first(where: { $0.name == other })?.kind == .folder else { return }
        move(names, to: other)
    }

    override func typed(_ text: String) { renamed?.new.type(text) }

    override func pressed(_ keys: String) {
        switch keys {
        case "return": if renamed != nil { finishRenaming() } else if picked.count == 1, let name = picked.first { rename(name) }
        case "escape": renamed = nil
        case "backspace": renamed?.new.erase()
        case "cmd+a": if renamed != nil { renamed?.new.isSelected = true } else { picked = Set(rows.map(\.name)) }
        case "cmd+z": undo()
        case "cmd+shift+n": newFolder()
        case "cmd+c": cut = picked
        case "alt+cmd+v": move(cut, to: opened)
        case "cmd+backspace": trash()
        case "cmd+down", "cmd+o": if let name = picked.first { open(name) }
        case "cmd+up", "cmd+[": (opened, picked) = (nil, [])
        case "cmd+w": isOpen = false
        default: break
        }
    }

    private func rename(_ name: String) { renamed = (name, StageField(text: name, isSelected: true)) }

    private func newFolder() {
        remember("New Folder")
        items.append(Item(name: "untitled folder", kind: .folder, size: "--", date: "Today"))
        sort()
        picked = ["untitled folder"]
        rename("untitled folder")
    }

    private func trash() {
        remember("Move")
        trashed += picked
        items.removeAll { picked.contains($0.name) }
        for (key, list) in inside { inside[key] = list.filter { !picked.contains($0.name) } }
        picked = []
    }

    override func chose(_ path: [String]) {
        guard let last = path.last else { return }
        switch last {
        case "New Folder": newFolder()
        case "Rename": if let name = picked.first { rename(name) }
        case "Move to Trash": trash()
        case "Open": if let name = picked.first { open(name) }
        case "Copy": cut = picked
        case "Back", "Enclosing Folder": (opened, picked) = (nil, [])
        case "Select All": pressed("cmd+a")
        case "Close Window": isOpen = false
        default: if last.hasPrefix("Undo") { undo() }
        }
    }
}

// MARK: - TextEdit

final class StageEditor: StageApp {
    private let documentName: String
    private let heading: String
    private let lines: [String]
    private(set) var isPlain: Bool
    /// It asks whether to make the text plain.
    private(set) var isAsking = false
    private let fillsScreen: Bool

    init(_ documentName: String, _ heading: String, _ lines: [String], isPlain: Bool = false, fillsScreen: Bool = false,
         frame: CGRect = CGRect(x: 58, y: 56, width: 664, height: 640)) {
        self.documentName = documentName
        self.heading = heading
        self.lines = lines
        self.isPlain = isPlain
        self.fillsScreen = fillsScreen
        super.init("TextEdit", "com.apple.TextEdit", 405, icon: ("doc.plaintext", .stageSoft), frame: fillsScreen ? CGRect(origin: .zero, size: StageCanvas.size) : frame)
    }

    override var isFullScreen: Bool { fillsScreen }
    override var title: String { documentName + (isPlain ? ".txt" : ".rtf") }

    override var menus: [StageMenuItem] {
        [StageMenuItem(title: "File", items: [StageMenuItem(title: "New", keys: "⌘N"), StageMenuItem(title: "Open…", keys: "⌘O"), StageMenuItem(title: "Close", keys: "⌘W"), StageMenuItem(title: "Save", keys: "⌘S"),
                                              StageMenuItem(title: "Duplicate", keys: "⇧⌘S"), StageMenuItem(title: "Rename…"), StageMenuItem(title: "Revert To", isEnabled: false, items: [StageMenuItem(title: "Last Saved")]), .line,
                                              StageMenuItem(title: "Export as PDF…"), StageMenuItem(title: "Print…", keys: "⌘P")]),
         Self.editMenu,
         StageMenuItem(title: "Format", items: [StageMenuItem(title: "Font", items: [StageMenuItem(title: "Show Fonts", keys: "⌘T"), StageMenuItem(title: "Bold", keys: "⌘B", isEnabled: !isPlain), StageMenuItem(title: "Italic", keys: "⌘I", isEnabled: !isPlain)]),
                                                StageMenuItem(title: "Text", items: [StageMenuItem(title: "Align Left", keys: "⌘{"), StageMenuItem(title: "Center", keys: "⌘|"), StageMenuItem(title: "Show Ruler", keys: "⌘R")]), .line,
                                                StageMenuItem(title: isPlain ? "Make Rich Text" : "Make Plain Text", keys: "⇧⌘T"), StageMenuItem(title: "Prevent Editing"), StageMenuItem(title: "Wrap to Page", keys: "⇧⌘W")]),
         StageMenuItem(title: "View", items: [StageMenuItem(title: "Actual Size", keys: "⌘0"), StageMenuItem(title: "Zoom In", keys: "⇧⌘."), StageMenuItem(title: fillsScreen ? "Exit Full Screen" : "Enter Full Screen", keys: "⌃⌘F")]),
         Self.windowMenu, Self.helpMenu]
    }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        if fillsScreen { canvas.fill(frame, NSColor(white: 0.93, alpha: 1)) } else { drawWindow(canvas, isInFront: isInFront, bar: isPlain ? 40 : 76, title: title) }
        let page = fillsScreen ? CGRect(x: 330, y: 40, width: 780, height: 860) : CGRect(x: frame.minX, y: frame.minY + (isPlain ? 41 : 77), width: frame.width, height: frame.height - (isPlain ? 41 : 88))
        if fillsScreen { canvas.fill(page, .white) }
        if !isPlain {
            let y = fillsScreen ? 20 : frame.minY + 60
            canvas.text("Helvetica", page.minX + 22, y - 8, size: 12, color: .stageSoft)
            canvas.text("Regular", page.minX + 122, y - 8, size: 12, color: .stageSoft)
            canvas.text("14", page.minX + 200, y - 8, size: 12, color: .stageSoft)
            for (index, name) in ["bold", "italic", "underline", "text.alignleft", "text.aligncenter", "text.alignright", "list.bullet"].enumerated() {
                canvas.symbol(name, page.minX + 262 + CGFloat(index) * 32, y, size: 13)
                canvas.place(name, CGRect(x: page.minX + 248 + CGFloat(index) * 32, y: y - 13, width: 28, height: 26))
            }
        }
        canvas.place("the text", page)
        let typewriter = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        var y = page.minY + 30
        y += canvas.text(heading, page.minX + 40, y, size: 26, weight: .bold, color: isPlain ? .stageInk : .stageRed, width: page.width - 80, font: isPlain ? typewriter : nil).height + (isPlain ? 4 : 16)
        for (index, line) in lines.enumerated() {
            y += canvas.text(line, page.minX + 40, y, size: 15, weight: index == 0 ? .semibold : .regular, color: index == 0 && !isPlain ? .stageBlue : .stageInk, width: page.width - 80,
                             font: isPlain ? typewriter : nil).height + (isPlain ? 4 : 10)
        }
        guard isAsking else { return }
        let box = CGRect(x: frame.midX - 150, y: frame.minY + 120, width: 300, height: 226)
        canvas.shadowed(22, 0.4) { canvas.fill(box, NSColor(white: 0.97, alpha: 1), radius: 14) }
        canvas.place("question", box)
        canvas.symbol("doc.plaintext", box.midX, box.minY + 36, size: 34)
        canvas.text("Convert this document to plain text?", box.minX + 20, box.minY + 66, weight: .bold, width: box.width - 40, align: .center)
        canvas.text("If you convert this document, you’ll lose all text styles, such as fonts and colors.", box.minX + 20, box.minY + 104, size: 11.5, width: box.width - 40, align: .center)
        canvas.button("Cancel", CGRect(x: box.minX + 16, y: box.maxY - 48, width: 128, height: 32), "Cancel")
        canvas.button("OK", CGRect(x: box.maxX - 144, y: box.maxY - 48, width: 128, height: 32), "OK", .main)
    }

    override var controls: [StageControl] {
        [StageControl(place: "the text", role: "AXTextArea", title: title, field: StageField(text: ([heading] + lines).joined(separator: "\n")))]
            + (isAsking ? ["OK", "Cancel"].map { StageControl(place: $0, role: "AXButton", title: $0) } : [])
    }

    override func clicked(_ place: String, _ press: StagePress) {
        guard isAsking, place == "OK" || place == "Cancel" else { return }
        isAsking = false
        if place == "OK" { isPlain = true }
    }

    override func pressed(_ keys: String) {
        switch keys {
        case "cmd+shift+t": if isPlain { isPlain = false } else { isAsking = true }
        case "return": clicked("OK", StagePress())
        case "escape": clicked("Cancel", StagePress())
        case "cmd+w": isOpen = false
        default: break
        }
    }

    override func chose(_ path: [String]) {
        switch path.last {
        case "Make Plain Text": isAsking = true
        case "Make Rich Text": isPlain = false
        case "Close": isOpen = false
        default: break
        }
    }
}

// MARK: - System Settings

final class StageSettings: StageApp {
    private(set) var look: String
    private var pane = "General"
    private static let panes = [("Wi-Fi", "wifi"), ("Bluetooth", "wave.3.right"), ("General", "gear"), ("Appearance", "circle.lefthalf.filled"), ("Displays", "sun.max"), ("Sound", "speaker.wave.2"), ("Privacy & Security", "hand.raised")]

    init(look: String = "Light", pane: String = "General", isOpen: Bool = true) {
        self.look = look
        self.pane = pane
        super.init("System Settings", "com.apple.systempreferences", 406, icon: ("gearshape.fill", .stageSoft), frame: CGRect(x: 330, y: 96, width: 760, height: 610))
        self.isOpen = isOpen
    }

    override var title: String { pane }
    override var menus: [StageMenuItem] { [StageMenuItem(title: "File", items: [StageMenuItem(title: "Close", keys: "⌘W")]), Self.editMenu, StageMenuItem(title: "View", items: Self.panes.map { StageMenuItem(title: $0.0) }), Self.windowMenu, Self.helpMenu] }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront)
        let side: CGFloat = 220, top = frame.minY + 53
        canvas.fill(CGRect(x: frame.minX + 1, y: top, width: side, height: frame.height - 65), .stageBar)
        for (index, entry) in Self.panes.enumerated() {
            let row = CGRect(x: frame.minX + 10, y: top + 14 + CGFloat(index) * 34, width: side - 20, height: 30)
            if entry.0 == pane { canvas.fill(row, .stageBlue, radius: 7) }
            canvas.symbol(entry.1, row.minX + 18, row.midY, size: 14, color: entry.0 == pane ? .white : .stageBlue)
            canvas.text(entry.0, row.minX + 36, row.minY + 6, color: entry.0 == pane ? .white : .stageInk)
            canvas.place(entry.0, row)
        }
        let x = frame.minX + side + 24
        canvas.text(pane, frame.minX + side + 24, frame.minY + 16, size: 15, weight: .bold)
        guard pane == "Appearance" else {
            for (index, words) in ["About", "Software Update", "Storage"].enumerated() where pane == "General" {
                let row = CGRect(x: x, y: top + 24 + CGFloat(index) * 48, width: frame.width - side - 48, height: 40)
                canvas.fill(row, .stageBar, radius: 8)
                canvas.text(words, row.minX + 14, row.minY + 11)
                canvas.symbol("chevron.right", row.maxX - 16, row.midY, size: 11)
                canvas.place(words, row)
            }
            return
        }
        canvas.text("Appearance", x, top + 40, weight: .medium)
        for (index, words) in ["Light", "Dark", "Auto"].enumerated() {
            let box = CGRect(x: x + 170 + CGFloat(index) * 92, y: top + 22, width: 76, height: 50)
            canvas.fill(box, words == "Dark" ? NSColor(white: 0.18, alpha: 1) : words == "Light" ? .white : NSColor(white: 0.55, alpha: 1), radius: 7)
            canvas.outline(box, look == words ? .stageBlue : .stageLine, radius: 7, width: look == words ? 3 : 1)
            canvas.text(words, box.minX, box.maxY + 6, size: 12, weight: look == words ? .bold : .regular, width: box.width, align: .center)
            canvas.place(words, box.insetBy(dx: 0, dy: -10).offsetBy(dx: 0, dy: 10))
        }
        canvas.text("Accent color", x, top + 128, weight: .medium)
        for (index, color) in [NSColor.stageBlue, .systemPurple, .systemPink, .stageRed, .stageOrange, .stageGreen].enumerated() {
            canvas.fill(CGRect(x: x + 170 + CGFloat(index) * 28, y: top + 127, width: 18, height: 18), color, radius: 9)
        }
    }

    override func clicked(_ place: String, _ press: StagePress) {
        if Self.panes.contains(where: { $0.0 == place }) { pane = place }
        if ["Light", "Dark", "Auto"].contains(place) {
            look = place
            mac?.isDark = place == "Dark"
        }
    }

    override func pressed(_ keys: String) { if keys == "cmd+w" { isOpen = false } }
    override func chose(_ path: [String]) {
        if path.last == "Close" { isOpen = false } else if let last = path.last, Self.panes.contains(where: { $0.0 == last }) { pane = last }
    }
}

// MARK: - Games

/// A tunnel to walk through, seen through one's own eyes. It has taken over the mouse.
final class StageGame: StageApp {
    /// It takes no notice of anything Wingsuit sends, as games do that read the keyboard and the mouse themselves.
    private let isDeaf: Bool
    /// How far the door is, in metres, and which way the player looks, in degrees: the door is at 0.
    private(set) var distance = 9.0
    private(set) var angle = 0.0
    private(set) var isDoorOpen = false

    init(isDeaf: Bool = false) {
        self.isDeaf = isDeaf
        super.init("Deep Tunnels", "com.example.deeptunnels", 407, icon: ("flame.fill", .stageOrange), frame: CGRect(origin: .zero, size: StageCanvas.size))
    }

    override var title: String { "Deep Tunnels" }
    override var isFullScreen: Bool { true }
    override var hidesPointer: Bool { true }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        let size = StageCanvas.size
        canvas.fill(frame, NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 1))
        // The end of the tunnel is as large as it is near, and beside the middle when the player looks past it.
        let away = max(distance, 1)
        let half = CGSize(width: min(900 / away, 700), height: min(560 / away, 430))
        let behind = abs(angle) > 90
        let middle = CGPoint(x: size.width / 2 - (behind ? (angle > 0 ? angle - 180 : angle + 180) : angle) * 14, y: size.height / 2 + 10)
        let end = CGRect(x: middle.x - half.width, y: middle.y - half.height, width: half.width * 2, height: half.height * 2)
        let corners = [CGPoint(x: end.minX, y: end.minY), CGPoint(x: end.maxX, y: end.minY), CGPoint(x: end.maxX, y: end.maxY), CGPoint(x: end.minX, y: end.maxY)]
        let far = [CGPoint(x: end.minX - 900, y: -300), CGPoint(x: end.maxX + 900, y: -300), CGPoint(x: end.maxX + 900, y: size.height + 300), CGPoint(x: end.minX - 900, y: size.height + 300)]
        for (index, color) in [NSColor(srgbRed: 0.16, green: 0.15, blue: 0.17, alpha: 1), NSColor(srgbRed: 0.27, green: 0.22, blue: 0.19, alpha: 1), NSColor(srgbRed: 0.33, green: 0.28, blue: 0.22, alpha: 1),
                               NSColor(srgbRed: 0.24, green: 0.20, blue: 0.18, alpha: 1)].enumerated() {
            canvas.shape([corners[index], corners[(index + 1) % 4], far[(index + 1) % 4], far[index]], color)
        }
        canvas.fill(end, NSColor(srgbRed: 0.20, green: 0.17, blue: 0.16, alpha: 1))
        if behind {
            canvas.text("the way back", end.minX, end.midY - 14, size: 20, color: NSColor(white: 0.6, alpha: 1), width: end.width, align: .center)
        } else {
            let door = CGRect(x: end.midX - half.width * 0.42, y: end.maxY - half.height * 1.45, width: half.width * 0.84, height: half.height * 1.45)
            canvas.fill(door, isDoorOpen ? NSColor(srgbRed: 0.98, green: 0.88, blue: 0.62, alpha: 1) : NSColor(srgbRed: 0.50, green: 0.30, blue: 0.14, alpha: 1), radius: 5)
            if !isDoorOpen {
                canvas.fill(CGRect(x: door.maxX - door.width * 0.22, y: door.midY, width: max(door.width * 0.09, 5), height: max(door.width * 0.09, 5)), NSColor(srgbRed: 0.93, green: 0.78, blue: 0.35, alpha: 1), radius: 40)
            }
            canvas.text(isDoorOpen ? "Open" : String(format: "Door, %.0f m", distance), door.midX - 100, door.minY - 32, size: 16, weight: .semibold, color: .white, width: 200, align: .center)
            if !isDoorOpen, distance <= 2.5, abs(angle) < 25 { canvas.text("Click to open", frame.midX - 100, frame.midY + 60, size: 18, weight: .bold, color: .white, width: 200, align: .center) }
        }
        // What games show over the view.
        canvas.fill(CGRect(x: frame.midX - 9, y: frame.midY - 1, width: 18, height: 2), NSColor(white: 1, alpha: 0.8))
        canvas.fill(CGRect(x: frame.midX - 1, y: frame.midY - 9, width: 2, height: 18), NSColor(white: 1, alpha: 0.8))
        canvas.fill(CGRect(x: 40, y: 840, width: 220, height: 14), NSColor(white: 1, alpha: 0.2), radius: 7)
        canvas.fill(CGRect(x: 40, y: 840, width: 176, height: 14), .stageRed, radius: 7)
        canvas.text("Health 80", 40, 816, size: 13, weight: .semibold, color: .white)
        canvas.text("W A S D  walk     Shift  run     Mouse  look     Click  use", 880, 838, size: 14, color: NSColor(white: 1, alpha: 0.75))
        let compass = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int(((angle + 382.5).truncatingRemainder(dividingBy: 360)) / 45) % 8]
        canvas.text(compass, frame.midX - 40, 26, size: 22, weight: .bold, color: .white, width: 80, align: .center)
    }

    override func held(_ key: String, with others: [String], for seconds: Double) {
        guard !isDeaf else { return }
        let step = 2 * seconds * (others.contains("shift") ? 2 : 1) * (abs(angle) > 90 ? -1 : 1)
        if ["w", "up"].contains(key) { distance = min(max(distance - step, 1.2), 20) }
        if ["s", "down"].contains(key) { distance = min(max(distance + step, 1.2), 20) }
        if key == "e" { use() }
    }

    override func turned(right: Double, down: Double) {
        guard !isDeaf else { return }
        angle += right * 0.15
        while angle > 180 { angle -= 360 }
        while angle <= -180 { angle += 360 }
    }

    override func clicked(_ place: String, _ press: StagePress) { if !isDeaf { use() } }

    private func use() { if distance <= 2.5, abs(angle) < 25 { isDoorOpen = true } }
}

/// A simple board game, in full screen or in a window, which leaves the mouse alone.
final class StageBoard: StageApp {
    private(set) var marks = [String](repeating: "", count: 9)
    private let fillsScreen: Bool

    init(fillsScreen: Bool = true) {
        self.fillsScreen = fillsScreen
        super.init("Noughts", "com.example.noughts", 408, icon: ("number", .systemPurple),
                   frame: fillsScreen ? CGRect(origin: .zero, size: StageCanvas.size) : CGRect(x: 820, y: 110, width: 560, height: 620))
        marks[0] = "O"
    }

    override var title: String { "Noughts" }
    override var isFullScreen: Bool { fillsScreen }
    override var menus: [StageMenuItem] { [StageMenuItem(title: "Game", items: [StageMenuItem(title: "New Game", keys: "⌘N"), StageMenuItem(title: "Take Back Move", isEnabled: false)]), Self.windowMenu, Self.helpMenu] }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        let table = NSColor(srgbRed: 0.93, green: 0.90, blue: 0.84, alpha: 1)
        if fillsScreen { canvas.fill(frame, table) } else {
            drawWindow(canvas, isInFront: isInFront, title: title)
            canvas.fill(CGRect(x: frame.minX + 1, y: frame.minY + 53, width: frame.width - 2, height: frame.height - 65), table)
        }
        canvas.text(marks.filter { $0 == "X" }.isEmpty ? "Your turn: X" : "Your turn: X, again", frame.minX, frame.minY + 70, size: 26, weight: .semibold, width: frame.width, align: .center)
        for index in 0..<9 {
            let square = CGRect(x: frame.midX - 225 + CGFloat(index % 3) * 154, y: frame.minY + (fillsScreen ? 190 : 125) + CGFloat(index / 3) * 154, width: 142, height: 142)
            canvas.fill(square, .white, radius: 14)
            canvas.text(marks[index], square.minX, square.minY + 22, size: 74, weight: .bold, color: marks[index] == "X" ? .stageBlue : .stageRed, width: square.width, align: .center)
            canvas.place("square \(index + 1)", square)
        }
    }

    private func startOver() { marks = ["O"] + [String](repeating: "", count: 8) }
    override func pressed(_ keys: String) { if keys == "cmd+n" { startOver() } }
    override func chose(_ path: [String]) { if path.last == "New Game" { startOver() } }

    override func clicked(_ place: String, _ press: StagePress) {
        guard place.hasPrefix("square "), let number = Int(place.dropFirst(7)), marks[number - 1].isEmpty else { return }
        marks[number - 1] = "X"
        if let free = [2, 6, 8, 1, 3, 5, 7, 4].first(where: { marks[$0].isEmpty }) { marks[free] = "O" }
    }
}
#endif
