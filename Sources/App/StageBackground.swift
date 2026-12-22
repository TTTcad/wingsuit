#if DEBUG
import AppKit

// The made-up Mac (StageMac.swift) as Wingsuit works with it in the background: what is in an app's window, the way Accessibility
// tells it, keys for one app alone, and pictures of one window. What is used there does what a click would, and nothing comes to
// the front by itself.

/// Something in the window of a made-up app, as Accessibility has it.
struct StageControl {
    /// What stays the same while others come and go, such as the message a row is of. Its place, unless said otherwise.
    var id: String
    /// Where it is, by the name its place in the picture has.
    var place: String
    var role: String
    var title: String
    /// What a field holds, whether all of that is selected, and whether it has the keyboard.
    var field: StageField?
    var hasKeyboard = false
    /// Whether a row is picked, and a checkbox ticked.
    var isPicked: Bool?
    var isOn: Bool?
    var isEnabled = true

    init(id: String? = nil, place: String, role: String, title: String, field: StageField? = nil, hasKeyboard: Bool = false, isPicked: Bool? = nil, isOn: Bool? = nil, isEnabled: Bool = true) {
        self.id = id ?? place
        (self.place, self.role, self.title, self.field, self.hasKeyboard, self.isPicked, self.isOn, self.isEnabled) = (place, role, title, field, hasKeyboard, isPicked, isOn, isEnabled)
    }

    var isRow: Bool { role == "AXRow" }
}

@MainActor
final class StageAccess {
    /// How a deed begins that was done without the screen, the pointer or the keyboard (`StageMac.deeds`).
    nonisolated static let beside = "in the background: "

    private typealias Node = PracticeInterface.Node

    /// What was changed through Accessibility and is still to be done in the app, by the controls' ids. Until then, what the app has
    /// there is old. Only looked at while the interface is locked.
    private final class Behind: @unchecked Sendable {
        var ids: Set<String> = []
    }

    /// A window of an app that has been asked for its windows. `ui`: that app, with all of them.
    @MainActor
    private final class Known {
        let app: StageApp
        let ui: PracticeInterface
        let window: Node
        var nodes: [String: Node] = [:]
        /// The list its rows are in.
        var table: Node?
        /// The control the app itself had put the keyboard in last.
        var keyboardAt: String?
        let behind = Behind()

        init(_ app: StageApp, in ui: PracticeInterface) {
            self.app = app
            self.ui = ui
            let window = Node("AXWindow", "AXStandardWindow", app.title)
            self.window = window
            ui.change { $0.add([window]) }
        }
    }

    private unowned let mac: StageMac
    private var known: [ObjectIdentifier: Known] = [:]
    private var interfaces: [pid_t: PracticeInterface] = [:]

    init(_ mac: StageMac) { self.mac = mac }

    static func menuApp(_ app: StageApp) -> MenuApp { MenuApp(processID: app.processID, name: app.name, bundleID: app.bundleID) }

    /// The app's window in use: the first of them.
    private func app(_ processID: pid_t) -> StageApp? { mac.apps.first { $0.processID == processID && $0.isOpen } }

    // MARK: What is in the windows

    private func interface(_ app: MenuApp) -> AppInterface {
        guard self.app(app.processID) != nil else { return PracticeInterface().interface }
        mac.workBeside()
        let ui = interfaces[app.processID] ?? PracticeInterface()
        interfaces[app.processID] = ui
        // Front to back, as macOS lists them. Opened once more, it has another window.
        for stage in mac.apps where stage.processID == app.processID && stage.isOpen && known[ObjectIdentifier(stage)]?.window.isGone != false {
            known[ObjectIdentifier(stage)] = Known(stage, in: ui)
        }
        refresh()
        return ui.interface
    }

    /// Something has changed: the windows say so too, from now on.
    func refresh() {
        known.values.forEach(refresh)
        for (processID, ui) in interfaces {
            let window = app(processID).flatMap { known[ObjectIdentifier($0)]?.window }
            ui.change { $0.more[.mainWindow] = window.map { .element(AppElement($0)) } }
        }
    }

    private func refresh(_ known: Known) {
        let app = known.app
        guard app.isOpen else { return known.ui.change { $0.remove(known.window) } }
        let places = StageCanvas.drawn { app.draw($0, isInFront: app === mac.front) }?.places ?? []
        func frame(_ place: String) -> CGRect { mac.display(places.last { $0.name == place }?.frame ?? app.frame) }
        let controls = app.controls.filter { !app.unlisted.contains($0.place) }
        known.ui.change { _ in
            known.window.title = app.title
            known.window.frame = mac.display(app.frame)
            for (id, node) in known.nodes where !controls.contains(where: { $0.id == id }) {
                (known.table?.children.contains { $0 === node } == true ? known.table : known.window)?.remove(node)
                known.nodes[id] = nil
            }
            for control in controls {
                let node = known.nodes[control.id] ?? add(control, to: known)
                let isBehind = known.behind.ids.contains(control.id)
                node.frame = frame(control.place)
                node.isEnabled = control.isEnabled
                if let isOn = control.isOn { node.number = isOn ? 1 : 0 }
                if control.isRow {
                    if known.behind.ids.isEmpty { node.isSelected = control.isPicked }
                    if let cell = node.children.first, let words = cell.children.first { (cell.frame, words.frame, words.title) = (node.frame, node.frame, control.title) }
                } else {
                    node.title = control.title
                }
                if let field = control.field, !isBehind {
                    let end = field.text.utf16.count
                    if node.text != field.text { (node.text, node.selection) = (field.text, NSRange(location: end, length: 0)) }
                    if field.isSelected { node.selection = NSRange(location: 0, length: end) }
                }
            }
            known.table?.frame = known.table?.children.reduce(CGRect.null) { $0.union($1.frame) } ?? .zero
        }
        let keyboard = controls.first(where: \.hasKeyboard)?.id
        if keyboard != known.keyboardAt {
            known.keyboardAt = keyboard
            if let node = keyboard.flatMap({ known.nodes[$0] }) { known.ui.focus(node) }
        }
    }

    private func add(_ control: StageControl, to known: Known) -> Node {
        let node = control.isRow ? Node("AXRow", "AXTableRow", "", .zero, [Node("AXCell", "", "", .zero, [Node("AXStaticText", "", control.title)])]) : Node(control.role, "", control.title)
        let id = control.id, behind = known.behind
        if ["AXButton", "AXCheckBox"].contains(control.role) {
            node.actions = [.press]
            node.onPress = { [weak self, weak known] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let known { self.press(id, in: known) } } }
            }
        } else if control.isRow || control.field != nil {
            node.onChange = { [weak self, weak known] _ in
                behind.ids.insert(id)
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let known { self.catchUp(known) } } }
            }
        }
        if control.isRow {
            if known.table == nil {
                let table = Node("AXTable")
                known.window.add([table])
                known.table = table
            }
            known.table?.add([node])
        } else {
            known.window.add([node])
        }
        known.nodes[id] = node
        return node
    }

    /// Where a control is by now: others above it may have gone.
    private func place(_ id: String, of app: StageApp) -> String? { app.controls.first { $0.id == id }?.place }

    private func press(_ id: String, in known: Known) {
        catchUp(known)
        guard let place = place(id, of: known.app) else { return }
        // The app takes the click and does nothing with it, as some do behind others.
        if known.app !== mac.front, known.app.ignoredBeside.contains(place) { return }
        mac.did(Self.beside + "click \(known.app.name)|\(place)")
        known.app.clicked(place, StagePress())
        mac.changed()
    }

    /// Has the app do what was changed in its window: a field that was filled in, and rows that were picked.
    private func catchUp(_ known: Known) {
        let app = known.app
        var texts: [String: String] = [:], picked: Set<String>?
        known.ui.change { _ in
            let nodes = known.behind.ids.compactMap { id in known.nodes[id].map { (id, $0) } }
            for (id, node) in nodes { if let text = node.text { texts[id] = text } }
            if nodes.contains(where: { $0.1.role == "AXRow" }) { picked = Set(known.nodes.filter { $0.value.role == "AXRow" && $0.value.isSelected == true }.map(\.key)) }
            known.behind.ids = []
        }
        for (id, text) in texts {
            guard let place = place(id, of: app) else { continue }
            mac.did(Self.beside + "fill \(app.name)|\(place)")
            app.filled(place, with: text)
        }
        let rows = app.controls.filter(\.isRow)
        if let picked, picked != Set(rows.filter { $0.isPicked == true }.map(\.id)) {
            let places = rows.filter { picked.contains($0.id) }.map(\.place)
            if !places.isEmpty { mac.did(Self.beside + "pick \(app.name)|\(places.joined(separator: " and "))") }
            for (index, place) in places.enumerated() { app.clicked(place, StagePress(modifiers: index == 0 ? [] : ["cmd"])) }
        }
        mac.changed()
    }

    /// A key for one app alone. It goes to the field there that has the keyboard.
    private func post(_ event: CGEvent, _ processID: pid_t) {
        guard let app = app(processID) else { return }
        if event.type == .keyDown, let known = known[ObjectIdentifier(app)], let focused = known.ui.focused,
           let control = app.controls.first(where: { $0.field != nil && known.nodes[$0.id] === focused }), !control.hasKeyboard {
            known.keyboardAt = control.id
            app.clicked(control.place, StagePress())
        }
        mac.take(event, for: app)
    }

    // MARK: As the app sees it

    var hooks: BackgroundHooks {
        BackgroundHooks(
            open: { [weak self] name in
                _ = self?.mac.openBeside(name)
                return true
            },
            openPage: { [weak self] address in
                guard let self else { return nil }
                let browser = self.mac.openBeside("Safari")
                self.mac.did(Self.beside + "open \(address.absoluteString)")
                browser.opened(address)
                self.mac.changed()
                return Self.menuApp(browser)
            },
            runningApps: { [weak self] in self?.mac.apps.filter { $0.isOpen && $0.window == 0 }.map(Self.menuApp) ?? [] },
            isRunning: { [weak self] app in self?.app(app.processID) != nil },
            isHidden: { _ in false },
            engine: { AppEngine.of(bundleID: $0.bundleID, frameworks: []) },
            interface: { [weak self] app in self?.interface(app) ?? PracticeInterface().interface },
            picture: { [weak self] app, window, _, _ in
                guard let self, let stage = self.known.values.first(where: { AppElement($0.window) == window.element })?.app ?? self.app(app.processID), let picture = self.mac.picture(of: stage, closely: true) else { throw CaptureError.failed("no picture") }
                let area = self.mac.display(stage.frame)
                return WindowPicture(image: picture, area: area, window: area)
            },
            post: { [weak self] event, processID in self?.post(event, processID) },
            frontApp: { [weak self] in self?.mac.front.map(Self.menuApp) },
            giveFront: { [weak self] processID, _ in
                guard let self, let app = self.app(processID) else { return }
                self.mac.bringForward(app)
            },
            followFront: { [weak self] changed in
                self?.mac.onFront = { changed(Self.menuApp($0)) }
                return NSObject()
            })
    }
}
#endif
