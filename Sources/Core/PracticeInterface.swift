import CoreGraphics
import Foundation

/// An app that doesn't exist, for the unit tests and the self-test: windows with controls in them that answer the
/// way a real app's do through Accessibility, and note what was done to them. Nothing of it is ever on the screen.
final class PracticeInterface: @unchecked Sendable {
    /// Something in a window. Once the app is in use, it is only changed as that has it (`change`).
    final class Node: NSObject, @unchecked Sendable {
        let role: String
        let subrole: String
        var title: String
        var label = ""
        var frame: CGRect
        var isEnabled = true
        fileprivate(set) var children: [Node] = []
        fileprivate(set) weak var parent: Node?
        var actions: [ElementAction] = []
        /// What a text field holds, and where its caret is.
        var text: String?
        var selection = NSRange(location: 0, length: 0)
        /// How a checkbox or a slider is set.
        var number: Double?
        var isSelected: Bool?
        var more: [ElementAttribute: ElementValue] = [:]
        /// What it says yes to and then doesn't do, or says no to.
        var ignores: Set<ElementAttribute> = []
        var refuses: Set<ElementAttribute> = []
        var isGone = false
        /// It alone gives no answer, whatever it is asked.
        var isSilent = false
        /// What a press brings about, besides being noted; and what comes of its text being changed, or of it being picked.
        var onPress: ((Node) -> Void)?
        var onChange: ((Node) -> Void)?

        init(_ role: String, _ subrole: String = "", _ title: String = "", _ frame: CGRect = CGRect(x: 0, y: 0, width: 10, height: 10), _ children: [Node] = []) {
            self.role = role
            self.subrole = subrole
            self.title = title
            self.frame = frame
            super.init()
            add(children)
        }

        func add(_ nodes: [Node]) {
            nodes.forEach { $0.parent = self }
            children += nodes
        }

        func remove(_ node: Node) {
            children.removeAll { $0 === node }
            node.isGone = true
        }

        /// Closes a window the way some apps do: it is still there, but not among their windows.
        func putAway(_ node: Node) { children.removeAll { $0 === node } }

        func set(_ change: (Node) -> Void) -> Node {
            change(self)
            return self
        }

        var all: [Node] { [self] + children.flatMap(\.all) }
        /// The first one called this, by its title or label.
        func find(_ name: String) -> Node? { all.first { $0.title == name || $0.label == name } }
        fileprivate var isTable: Bool { ["AXTable", "AXOutline"].contains(role) }
        fileprivate var isText: Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) }
    }

    private let lock = NSRecursiveLock()
    let app = Node("AXApplication", "", "Practice")
    /// What has the keyboard in each window, by the window; and where it was put last.
    private var focus: [ObjectIdentifier: Node] = [:]
    private var lastFocus: Node?
    private var noted: [String] = []
    private var isSilent = false
    private var pause = 0.0
    private var mainThreadQuestions = 0
    private var passwordQuestions = 0

    init(_ windows: [Node] = []) {
        app.add(windows)
    }

    private func locked<Value>(_ body: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: For the tests

    var windows: [Node] { locked { app.children } }
    /// What was done to it, in order.
    var log: [String] { locked { noted } }
    /// How often it was asked something on the main thread, where an app that hangs would hold up all of Wingsuit.
    var askedOnMain: Int { locked { mainThreadQuestions } }
    /// How often it was asked what is in a password field.
    var askedForPassword: Int { locked { passwordQuestions } }
    var focused: Node? { locked { lastFocus } }
    /// The user, or the app itself, puts the keyboard somewhere.
    func focus(_ node: Node) { locked { putFocus(on: node) } }

    func change(_ body: (Node) -> Void) { locked { body(app) } }
    func find(_ name: String) -> Node? { locked { app.find(name) } }
    func forget() { locked { noted = []; mainThreadQuestions = 0; passwordQuestions = 0 } }
    func note(_ what: String) { locked { noted.append(what) } }
    /// It stops answering, or takes its time to.
    func set(silent: Bool = false, pause: Double = 0) { locked { isSilent = silent; self.pause = pause } }

    // MARK: Answering

    private func node(_ element: AppElement) -> Node? { element.reference as? Node }

    private func answering<Value>(_ element: AppElement, _ body: (Node) -> Value) -> Result<Value, ElementTrouble> {
        let wait = locked { () -> Double in
            if Thread.isMainThread { mainThreadQuestions += 1 }
            return pause
        }
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        return locked {
            guard let node = node(element), !node.isGone else { return .failure(.gone) }
            return isSilent || node.isSilent ? .failure(.noAnswer) : .success(body(node))
        }
    }

    /// The window in use, as far as the app says which.
    private var inUse: Node? { (app.more[.mainWindow]?.element?.reference as? Node).flatMap { $0.isGone ? nil : $0 } }

    private func value(_ node: Node, _ attribute: ElementAttribute) -> ElementValue? {
        if node === app, attribute == .mainWindow { return inUse.map { .element(AppElement($0)) } }
        if let value = node.more[attribute] { return value }
        switch attribute {
        case .role: return .text(node.role)
        case .subrole: return node.subrole.isEmpty ? nil : .text(node.subrole)
        case .title: return node.title.isEmpty || node.role == "AXStaticText" ? nil : .text(node.title)
        case .label: return node.label.isEmpty ? nil : .text(node.label)
        case .isEnabled: return .flag(node.isEnabled)
        case .position: return .point(node.frame.origin)
        case .size: return .size(node.frame.size)
        case .parent: return node.parent.map { .element(AppElement($0)) }
        case .children: return .elements(node.children.map { AppElement($0) })
        case .isSelected: return node.isSelected.map { .flag($0) }
        case .value:
            if node.subrole == "AXSecureTextField" { passwordQuestions += 1 }
            if node.role == "AXStaticText" { return .text(node.title) }
            return node.text.map { .text($0) } ?? node.number.map { .number($0) }
        case .characterCount: return node.text.map { .number(Double($0.utf16.count)) }
        case .selectedRange: return node.isText && hasFocus(node) ? .range(node.selection) : nil
        case .isFocused: return .flag(hasFocus(node) && isInUse(node))
        case .rows, .visibleRows: return node.isTable ? .elements(node.children.filter { $0.role == "AXRow" }.map { AppElement($0) }) : nil
        case .selectedRows: return node.isTable ? .elements(node.children.filter { $0.isSelected == true }.map { AppElement($0) }) : nil
        case .windows: return node === app ? .elements(node.children.map { AppElement($0) }) : nil
        case .focusedWindow: return node === app ? inUse.map { .element(AppElement($0)) } : nil
        // Of the window in use alone, as a Mac's apps have it.
        case .focusedElement:
            guard node === app else { return nil }
            return (inUse.map { focus[ObjectIdentifier($0)] } ?? lastFocus).flatMap { $0.isGone ? nil : .element(AppElement($0)) }
        default: return nil
        }
    }

    private func window(of node: Node) -> Node? {
        var next: Node? = node
        while let current = next, current.role != "AXWindow" { next = current.parent }
        return next
    }
    /// Whether something is in the window its app has in use, as far as that says which.
    private func isInUse(_ node: Node) -> Bool { inUse.map { window(of: node) === $0 } ?? true }
    /// Each window remembers what had the keyboard in it.
    private func hasFocus(_ node: Node) -> Bool { window(of: node).map { focus[ObjectIdentifier($0)] === node } ?? (lastFocus === node) }
    private func putFocus(on node: Node) {
        if let window = window(of: node) { focus[ObjectIdentifier(window)] = node }
        lastFocus = node
    }

    private func isSettable(_ node: Node, _ attribute: ElementAttribute) -> Bool {
        guard !node.refuses.contains(attribute) else { return false }
        switch attribute {
        case .isMain: return node.role == "AXWindow"
        case .isFocused: return node.isText || node.isTable || node.role == "AXDateTimeArea"
        case .selectedText, .selectedRange: return node.isText && hasFocus(node) && node.subrole != "AXSecureTextField"
        case .value: return node.isText || ["AXSlider", "AXScrollBar"].contains(node.role)
        case .textOperation: return node.isText && node.more[.textOperation] != nil
        case .isSelected: return node.isSelected != nil
        case .selectedRows: return node.isTable
        case .manualAccessibility, .enhancedInterface: return node.more[attribute] != nil
        case .position, .size: return node.role == "AXWindow"
        case .isMinimized, .isFullScreen: return node.role == "AXWindow" && node.more[attribute] != nil
        default: return false
        }
    }

    private func set(_ node: Node, _ attribute: ElementAttribute, _ value: ElementValue) -> ElementTrouble? {
        guard isSettable(node, attribute) else { return .notPossible }
        guard !node.ignores.contains(attribute) else { return nil }
        switch (attribute, value) {
        case (.isFocused, .flag(true)):
            guard !hasFocus(node) else { return nil }
            putFocus(on: node)
            // As a Mac's text fields do.
            node.selection = NSRange(location: 0, length: node.role == "AXTextArea" ? 0 : (node.text ?? "").utf16.count)
        case (.selectedRange, .range(let range)):
            guard NSMaxRange(range) <= (node.text ?? "").utf16.count else { return .notPossible }
            node.selection = range
        case (.selectedText, .text(let text)):
            node.text = TextPlace.replacing(node.selection, in: node.text ?? "", with: text)
            node.selection = NSRange(location: node.selection.location + text.utf16.count, length: 0)
            noted.append("typed “\(text)” into \(name(node))")
            node.onChange?(node)
        case (.textOperation, .text(let text)):
            // Where the caret of the page is, whichever of its fields was asked.
            let node = window(of: node).flatMap { focus[ObjectIdentifier($0)] } ?? node
            node.text = TextPlace.replacing(node.selection, in: node.text ?? "", with: text)
            node.selection = NSRange(location: node.selection.location + text.utf16.count, length: 0)
            noted.append("typed “\(text)” into \(name(node)) on the page")
            node.onChange?(node)
        case (.value, .text(let text)):
            node.text = text
            node.selection = NSRange(location: text.utf16.count, length: 0)
            noted.append("filled \(name(node)) with “\(text)”")
            node.onChange?(node)
        case (.value, .number(let number)):
            node.number = number
            noted.append("set \(name(node)) to \(String(format: "%.3f", number))")
        case (.isSelected, .flag(let on)):
            if on { node.parent?.children.forEach { if $0.isSelected != nil { $0.isSelected = false } } }
            node.isSelected = on
            noted.append("selected \(name(node))")
            if on { node.onChange?(node) }
        case (.selectedRows, .elements(let rows)):
            let chosen = rows.compactMap(self.node)
            for row in node.children where row.isSelected != nil { row.isSelected = chosen.contains { $0 === row } }
            chosen.forEach { $0.onChange?($0) }
            noted.append("selected " + chosen.map(name).joined(separator: " and "))
        case (.isMain, .flag(true)):
            app.more[.mainWindow] = .element(AppElement(node))
            noted.append("made \(name(node)) the window in use")
        case (.manualAccessibility, .flag), (.enhancedInterface, .flag):
            node.more[attribute] = value
            noted.append("\(attribute.rawValue) \(value.flag == true ? "on" : "off")")
        case (.isMinimized, .flag), (.isFullScreen, .flag): node.more[attribute] = value
        case (.position, .point(let point)): node.frame.origin = point
        case (.size, .size(let size)): node.frame.size = size
        default: return .notPossible
        }
        return nil
    }

    private func name(_ node: Node) -> String {
        node.title.isEmpty ? node.label.isEmpty ? node.role : node.label : node.title
    }

    private func perform(_ node: Node, _ action: ElementAction) -> ElementTrouble? {
        guard node.actions.contains(action) else { return .notPossible }
        noted.append("\(action.rawValue) \(name(node))")
        if action == .press {
            switch node.role {
            case "AXCheckBox": node.number = node.number == 1 ? 0 : 1
            case "AXRadioButton":
                node.parent?.children.forEach { if $0.role == node.role { $0.number = 0 } }
                node.number = 1
            default: break
            }
            node.onPress?(node)
        }
        // An open menu closes.
        if action == .cancel, node.role == "AXMenu" { node.parent?.remove(node) }
        if action == .increment { node.number = (node.number ?? 0) + 1 }
        if action == .decrement { node.number = (node.number ?? 0) - 1 }
        return nil
    }

    /// The last one furthest in, of the window in front. An open menu lies over everything, wherever it belongs.
    private func hit(_ point: CGPoint) -> Node? {
        func menu(_ node: Node) -> Node? {
            node.role == "AXWebArea" ? nil : node.role == "AXMenu" ? node.frame.contains(point) ? node : nil : node.children.lazy.compactMap(menu).first
        }
        if let menu = menu(app) { return menu.children.first { $0.frame.contains(point) } ?? menu }
        func search(_ node: Node) -> Node? {
            guard node.frame.contains(point) else { return nil }
            return node.children.reversed().lazy.compactMap(search).first ?? node
        }
        return app.children.lazy.compactMap(search).first
    }

    /// It, as Wingsuit works with it.
    var interface: AppInterface {
        AppInterface(
            app: AppElement(app),
            values: { element, attributes in
                self.answering(element) { node in
                    Dictionary(attributes.compactMap { name in self.value(node, name).map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
                }
            },
            isSettable: { element, attribute in (try? self.answering(element) { self.isSettable($0, attribute) }.get()) ?? false },
            set: { element, attribute, value in
                switch self.answering(element, { self.set($0, attribute, value) }) {
                case .success(let trouble): return trouble
                case .failure(let trouble): return trouble
                }
            },
            actions: { element in (try? self.answering(element) { $0.actions }.get()) ?? [] },
            perform: { element, action in
                switch self.answering(element, { self.perform($0, action) }) {
                case .success(let trouble): return trouble
                case .failure(let trouble): return trouble
                }
            },
            ask: { element, attribute, value in
                (try? self.answering(element) { node -> ElementValue? in
                    guard let text = node.text else { return nil }
                    // Every character is 10 points wide, all on one line.
                    switch (attribute, value) {
                    case (.rangeAtPoint, .point(let point)):
                        return .range(NSRange(location: min(max(Int((point.x - node.frame.minX) / 10), 0), text.utf16.count), length: 0))
                    case (.boundsOfRange, .range(let range)):
                        return .rect(CGRect(x: node.frame.minX + CGFloat(range.location) * 10, y: node.frame.minY, width: CGFloat(range.length) * 10, height: node.frame.height))
                    case (.textOfRange, .range(let range)):
                        return NSMaxRange(range) <= text.utf16.count ? .text((text as NSString).substring(with: range)) : nil
                    default: return nil
                    }
                }.get()) ?? nil
            },
            element: { point in self.locked { self.isSilent ? nil : self.hit(point).map { AppElement($0) } } }
        )
    }
}
