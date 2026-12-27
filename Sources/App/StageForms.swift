#if DEBUG
import AppKit

/// An app of the made-up Mac (StageMac.swift) with a list, and a form for each new thing on it, which has to be opened, filled in and
/// added. The next one comes further down each time, and has no shortcut, so that nobody gets the whole list done in one go: a part of a
/// request that is worth a helper.
final class StageForms: StageApp {
    /// What is on the list, each with its fields in order.
    private(set) var list: [[String]]
    /// What one of them is called, and its fields.
    private let one: String
    private let fields: [String]
    /// The one being written, and which of its fields has the keyboard.
    private var form: [StageField]?
    private var keyboard: Int?

    init(_ name: String, _ bundleID: String, _ processID: pid_t, icon: (String, NSColor), one: String, fields: [String], list: [[String]], isOpen: Bool = true,
         frame: CGRect = CGRect(x: 180, y: 60, width: 760, height: 640)) {
        (self.one, self.fields, self.list) = (one, fields, list)
        super.init(name, bundleID, processID, icon: icon, frame: frame)
        self.isOpen = isOpen
    }

    override var title: String { name }
    override var menus: [StageMenuItem] {
        [StageMenuItem(title: "File", items: [StageMenuItem(title: new), StageMenuItem(title: "Close", keys: "⌘W")]), Self.editMenu, Self.windowMenu, Self.helpMenu]
    }
    private var new: String { "New \(one)" }
    private var canAdd: Bool { form?.first?.text.isEmpty == false }

    private func begin() {
        guard form == nil else { return }
        (form, keyboard) = (fields.map { _ in StageField() }, 0)
    }

    private func add() {
        guard canAdd, let form else { return }
        list.append(form.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) })
        close()
    }

    private func close() { (form, keyboard) = (nil, nil) }

    override func draw(_ canvas: StageCanvas, isInFront: Bool) {
        drawWindow(canvas, isInFront: isInFront, title: title)
        let x = frame.minX + 36
        for (index, entry) in list.enumerated() {
            let y = frame.minY + 72 + CGFloat(index) * 30
            let used = canvas.text(entry[0], x, y, size: 14, weight: .medium)
            canvas.text(entry.dropFirst().filter { !$0.isEmpty }.joined(separator: " · "), x + used.width + 14, y, size: 14, color: .stageSoft)
            canvas.place("entry \(index + 1)", CGRect(x: x - 6, y: y - 5, width: frame.width - 60, height: 28))
        }
        let top = frame.minY + 84 + CGFloat(list.count) * 30
        guard let form else { return canvas.button(new, CGRect(x: x, y: top, width: 160, height: 34), new, .main) }
        for (index, name) in fields.enumerated() {
            let y = top + CGFloat(index) * 42
            canvas.text(name, x, y + 9, size: 14, weight: .medium)
            canvas.field(form[index], CGRect(x: x + 100, y: y, width: 420, height: 34), name, hasKeyboard: keyboard == index, size: 14)
        }
        let y = top + CGFloat(fields.count) * 42 + 4
        canvas.button("Add", CGRect(x: x + 100, y: y, width: 110, height: 34), "Add", canAdd ? .main : .off)
        canvas.button("Cancel", CGRect(x: x + 222, y: y, width: 110, height: 34), "Cancel")
    }

    override var controls: [StageControl] {
        let entries = list.enumerated().map { StageControl(id: "entry \($0 + 1)", place: "entry \($0 + 1)", role: "AXRow", title: $1.filter { !$0.isEmpty }.joined(separator: ", "), isPicked: false) }
        // Each form is another one than the last, as are the buttons that come with it.
        func id(_ name: String) -> String { "\(name) \(list.count + 1)" }
        guard let form else { return entries + [StageControl(id: id(new), place: new, role: "AXButton", title: new)] }
        return entries + fields.enumerated().map { StageControl(id: id($1), place: $1, role: "AXTextField", title: $1, field: form[$0], hasKeyboard: keyboard == $0) }
            + [StageControl(id: id("Add"), place: "Add", role: "AXButton", title: "Add", isEnabled: canAdd), StageControl(id: id("Cancel"), place: "Cancel", role: "AXButton", title: "Cancel")]
    }

    override func filled(_ place: String, with text: String) {
        guard form != nil, let index = fields.firstIndex(of: place) else { return }
        form?[index] = StageField(text: text)
    }

    override func clicked(_ place: String, _ press: StagePress) {
        switch place {
        case new: begin()
        case "Add": add()
        case "Cancel": close()
        default:
            guard form != nil else { return }
            keyboard = fields.firstIndex(of: place)
            if let keyboard { form?[keyboard].isSelected = press.count > 1 }
        }
    }

    override func typed(_ text: String) { if let keyboard { form?[keyboard].type(text) } }

    override func pressed(_ keys: String) {
        switch keys {
        case "cmd+w": isOpen = false
        case "tab", "shift+tab":
            guard let keyboard, let form else { return }
            let next = (keyboard + (keys == "tab" ? 1 : fields.count - 1)) % fields.count
            self.keyboard = next
            self.form?[next].isSelected = !form[next].text.isEmpty
        case "return": add()
        case "escape": close()
        case "backspace": if let keyboard { form?[keyboard].erase() }
        case "cmd+a": if let keyboard { form?[keyboard].isSelected = true }
        default: break
        }
    }

    override func chose(_ path: [String]) { if path.last == new { begin() } else if path.last == "Close" { isOpen = false } }

    // MARK: Rehearsals

    /// What adds these when Claude itself does it: the controls are named as its list has them (`RealClaudeStage.placed`).
    func stepsByName(adding entries: [[String]]) -> [JSONValue] {
        steps(adding: entries) { place, isField in ["control": .string("\(isField ? "text field" : "button") “\(place)”")] }
    }

    /// The same for a helper, whose steps go straight to the app: it says where things are in the window's picture. They are tried out here on
    /// the way, so this is for an app that isn't used otherwise.
    func stepsByPlace(adding entries: [[String]]) -> [JSONValue] {
        let size = ImageSizing.screenshotSize(width: Int(frame.width) * 2, height: Int(frame.height) * 2)
        return steps(adding: entries) { [self] place, _ in
            guard let there = StageCanvas.drawn({ draw($0, isInFront: false) })?.places.last(where: { $0.name == place })?.frame else { return [:] }
            clicked(place, StagePress())
            return ["x": .double(((there.midX - frame.minX) * CGFloat(size.width) / frame.width).rounded()), "y": .double(((there.midY - frame.minY) * CGFloat(size.height) / frame.height).rounded())]
        }
    }

    private func steps(adding entries: [[String]], _ at: (_ place: String, _ isField: Bool) -> [String: JSONValue]) -> [JSONValue] {
        func click(_ place: String, _ label: String, isField: Bool = false) -> JSONValue {
            ["tool": "click", "args": .object(at(place, isField).merging(["label": .string(label)]) { $1 })]
        }
        return entries.flatMap { entry -> [JSONValue] in
            var steps = [click(new, "Opening a form")]
            for (name, text) in zip(fields, entry) {
                steps += [click(name, "Filling it in", isField: true), ["tool": "type_text", "args": ["text": .string(text)]]]
                typed(text)
            }
            return steps + [click("Add", "Adding it")]
        }
    }
}
#endif
