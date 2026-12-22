import AppKit
import SwiftUI

enum PanelMetrics {
    /// At the Standard chat size. Settings can make the chat smaller or larger.
    static let width: CGFloat = 580
    static let cornerRadius: CGFloat = 22
}

/// The floating bar's window.
///
/// It never activates the app, so the application the user is working in
/// stays in front, and it only takes the keyboard when the text field is used.
final class FloatingPanel: NSPanel {
    /// False while Claude is working, so its typing can never land in this bar. True then only from when the user goes to
    /// type in it until Claude's keys, which wait for them, have to go to the user's app (see AppState+Talking.swift).
    var allowsKeyStatus = true
    /// Called whenever the bar gets the keyboard, also when macOS hands it back
    /// after something else, such as Spotlight, has had it for a while.
    var onKeyboardReceived: () -> Void = {}
    /// Called when the bar has lost the keyboard.
    var onKeyboardLost: () -> Void = {}
    /// Called when the user clicks in the text field while the bar may not have the keyboard, or has it already.
    var onKeyboardWanted: () -> Void = {}

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: 160),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        // The app is never the active one, and its buttons should explain themselves anyway.
        allowsToolTipsWhenApplicationIsInactive = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { allowsKeyStatus && !SafeMode.leavesKeyboardAlone }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        onKeyboardReceived()
    }

    override func resignKey() {
        super.resignKey()
        onKeyboardLost()
    }

    /// The text field's editor, which turns pictures and files pasted or dropped into it into attachments.
    let composerEditor: ComposerFieldEditor = {
        let editor = ComposerFieldEditor()
        editor.isFieldEditor = true
        return editor
    }()

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if object is ComposerTextField { return composerEditor }
        return super.fieldEditor(createFlag, for: object)
    }
}

/// A hosting view whose buttons respond to the first click even though the
/// window is not the key window (it usually is not).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the floating bar: where it sits, how tall it is, and when it has the keyboard.
@MainActor
final class PanelController: NSObject {
    let window: FloatingPanel
    private let effectView = NSVisualEffectView()
    private var hostingView: NSView?

    /// The text field, registered by the view when it is created.
    weak var composerField: NSTextField?
    /// Takes the files and pictures dropped on the chat or pasted into it.
    weak var attachmentReceiver: AttachmentReceiving? {
        didSet {
            dropView.dropHandling.receiver = attachmentReceiver
            window.composerEditor.dropHandling.receiver = attachmentReceiver
        }
    }
    private let dropView: AttachmentDropView

    /// Where the user has put the bar. Nil until they move it for the first time.
    private var savedHome: BarHome?
    /// The display the bar opened on, for as long as it has no saved place.
    private var openedOn: CGDirectDisplayID?
    private var contentHeight: CGFloat = 160
    /// Follows the chat size chosen in Settings.
    private(set) var width = PanelMetrics.width
    /// Parts of the screen the bar should not cover, because circles are there.
    private var areasToAvoid: [CGRect] = []
    /// Where it has stepped aside to. Nil while it is at home.
    private var spot: BarSpot?
    /// Set while the user drags the bar: where its top-left corner should go.
    private var draggedTo: (corner: CGPoint, pointer: CGPoint)?
    /// The user moved the bar while circles were showing. It then stays where
    /// they put it until there are other circles.
    private var userPlacedIt = false
    private let defaults: UserDefaults
    static let homeKey = "barHome"
    /// Where its place is kept. The bar of “Teach Wingsuit…” has one of its own.
    private let homeKey: String

    var windowNumber: Int { window.windowNumber }
    var isVisible: Bool { window.isVisible }
    var isKey: Bool { window.isKeyWindow }
    /// True while the bar has stepped aside for circles on the screen.
    var isAside: Bool { spot != nil }

    /// The display the bar is on. That is the one the user is looking at, so
    /// it is the one Claude works on.
    var displayID: CGDirectDisplayID {
        let screen = window.isVisible ? window.screen : nil
        return (screen ?? NSScreen.main ?? NSScreen.screens.first)?.displayID ?? CGMainDisplayID()
    }

    init(defaults: UserDefaults = .standard, homeKey: String? = nil) {
        self.defaults = defaults
        self.homeKey = homeKey ?? Self.homeKey
        window = FloatingPanel()
        // Files and pictures dropped anywhere on the chat land here.
        dropView = AttachmentDropView(frame: NSRect(origin: .zero, size: window.frame.size))
        super.init()

        let container = dropView
        container.autoresizingMask = [.width, .height]

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.frame = container.bounds
        effectView.autoresizingMask = [.width, .height]
        effectView.maskImage = Self.roundedMask(radius: PanelMetrics.cornerRadius)
        container.addSubview(effectView)

        window.contentView = container
        // A panel forgets which of its views had the keyboard as soon as it loses it.
        window.onKeyboardReceived = { [weak self] in self?.focusComposer() }

        savedHome = defaults.string(forKey: self.homeKey).flatMap(BarHome.init(saved:))
    }

    /// Puts the SwiftUI interface into the window.
    func setContent<Content: View>(_ view: Content) {
        hostingView?.removeFromSuperview()
        guard let container = window.contentView else { return }
        let hosting = FirstClickHostingView(rootView: view)
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        hostingView = hosting
    }

    /// A stretchable rounded rectangle used to round the blurred background.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Showing and hiding

    /// Called whenever the bar has been shown or hidden.
    var onVisibilityChanged: (Bool) -> Void = { _ in }

    func show(focus: Bool) {
        if !window.isVisible {
            openedOn = NSScreen.main?.displayID
            spot = nil
            draggedTo = nil
            layout()
        }
        stayInSight()
        window.orderFrontRegardless()
        if focus, window.allowsKeyStatus {
            window.makeKey()
            focusComposer()
        }
        onVisibilityChanged(true)
    }

    func hide() {
        window.orderOut(nil)
        onVisibilityChanged(false)
    }

    /// Some games fill the screen with a window above the menu bar, where it would hide the chat too: then
    /// the chat goes just above that, and back once the game is no longer in front.
    func stayInSight() {
        let level = NSWindow.Level(rawValue: FrontApp.level(over: displayID, usual: NSWindow.Level.floating.rawValue))
        if window.level != level { window.level = level }
    }

    /// Gives the text field the keyboard, if the bar has it. The field may not
    /// exist yet when the bar has only just appeared, so this tries again a moment later.
    func focusComposer() {
        Task { [weak self] in
            for delay in [0.0, 0.05, 0.15] {
                await snooze(delay)
                guard let self, self.window.isKeyWindow, let field = self.composerField,
                      field.window === self.window, field.isEditable else { continue }
                let isNew = field.currentEditor() == nil || self.window.firstResponder !== field.currentEditor()
                if isNew { self.window.makeFirstResponder(field) }
                // Text fields select all they hold when they get the keyboard. Here that
                // could be a half-written request, which the next key would then replace.
                if isNew || delay == 0, !field.isComposing, let editor = field.currentEditor() {
                    let length = (field.stringValue as NSString).length
                    if editor.selectedRange == NSRange(location: 0, length: length) {
                        editor.selectedRange = NSRange(location: length, length: 0)
                    }
                }
            }
        }
    }

    /// What an input method is still putting together in the text field becomes text as it is, as when the Send button is
    /// clicked: in Korean, the last syllable always is.
    func finishComposing() {
        guard let field = composerField, field.isComposing, let editor = field.currentEditor() as? NSTextView else { return }
        editor.unmarkText()
        editor.inputContext?.discardMarkedText()
    }

    /// Hands the keyboard back to the user's application and keeps it there.
    func releaseKeyboard() {
        window.allowsKeyStatus = false
        guard window.isKeyWindow else { return }
        window.makeFirstResponder(nil)
        // A window that is taken off screen cannot keep the keyboard; bringing
        // it straight back does not take the keyboard again.
        let wasVisible = window.isVisible
        window.orderOut(nil)
        if wasVisible { window.orderFrontRegardless() }
    }

    func allowKeyboard() {
        window.allowsKeyStatus = true
    }

    /// Whether the bar covers a point on the screen, given in global points.
    func covers(_ point: CGPoint) -> Bool {
        window.isVisible && window.frame.contains(Displays.appKitRect(fromGlobal: CGRect(origin: point, size: .zero)).origin)
    }

    /// While on, clicks pass through the bar to whatever is underneath.
    func setClickThrough(_ on: Bool) {
        if window.ignoresMouseEvents != on { window.ignoresMouseEvents = on }
    }

    // MARK: Size and position

    /// The interface reports how tall it needs to be, and the window follows.
    func setContentHeight(_ height: CGFloat) {
        let newHeight = max(ceil(height), 60)
        guard abs(contentHeight - newHeight) > 0.5 || abs(window.frame.height - newHeight) > 0.5 else { return }
        contentHeight = newHeight
        layout()
    }

    /// The chat size has changed. With `keepingCentre`, a place the user chose for the bar
    /// keeps its middle where it was; without, the place is taken as one chosen at this width.
    func setWidth(_ newWidth: CGFloat, keepingCentre: Bool) {
        guard abs(newWidth - width) > 0.25 else { return }
        if keepingCentre, let home = savedHome {
            let moved = home.keepingCentre(from: width, to: newWidth)
            savedHome = moved
            defaults.set(moved.saved, forKey: homeKey)
        }
        width = newWidth
        layout()
    }

    /// The bar's place when nothing is in its way, and the usable area of the screen that place is on.
    private func currentHome(size: CGSize) -> (home: BarHome, visible: CGRect)? {
        let screens = NSScreen.screens
        if let savedHome, let index = BarPlacement.screenIndex(for: savedHome.frame(size: size), among: screens.map(\.frame)) {
            return (savedHome, screens[index].visibleFrame)
        }
        // Never moved, or the display it was on is not connected now.
        guard let screen = openedOn.flatMap(Displays.screen) ?? NSScreen.main ?? screens.first else { return nil }
        return (BarPlacement.defaultHome(width: size.width, visible: screen.visibleFrame), screen.visibleFrame)
    }

    /// Puts the window where it belongs right now. Everything that can move the
    /// bar or change its size comes through here.
    private func layout() {
        let size = CGSize(width: width, height: contentHeight)
        let frame: CGRect
        if let draggedTo {
            let screens = NSScreen.screens
            guard let screen = screens.first(where: { NSMouseInRect(draggedTo.pointer, $0.frame, false) })
                ?? window.screen ?? screens.first else { return }
            let wanted = CGRect(x: draggedTo.corner.x, y: draggedTo.corner.y - size.height, width: size.width, height: size.height)
            frame = BarPlacement.constrained(wanted, to: screen.visibleFrame)
        } else {
            guard let (home, visible) = currentHome(size: size) else { return }
            let placed = BarPlacement.place(home: home, size: size, visible: visible,
                                            avoiding: userPlacedIt ? [] : areasToAvoid, current: spot)
            spot = placed.spot
            frame = placed.frame
        }
        let resized = window.frame.size != frame.size
        if window.frame != frame { window.setFrame(frame, display: true) }
        if resized { window.invalidateShadow() }
    }

    /// Keeps the bar clear of these areas, given in AppKit's coordinates. With none, it goes back home.
    func avoid(_ areas: [CGRect]) {
        guard areas != areasToAvoid else { return }
        areasToAvoid = areas
        userPlacedIt = false
        layout()
    }

    /// A display was added, removed or changed.
    func displaysChanged() {
        draggedTo = nil
        layout()
    }

    /// Called while the user drags the bar. The bar's top-left corner goes to
    /// `corner`, as far as the display under the pointer allows.
    func userDragged(to corner: CGPoint, pointer: CGPoint = NSEvent.mouseLocation) {
        draggedTo = (corner, pointer)
        layout()
    }

    func userFinishedDragging() {
        guard draggedTo != nil else { return }
        draggedTo = nil
        let frame = window.frame
        let screens = NSScreen.screens
        guard let index = BarPlacement.screenIndex(for: frame, among: screens.map(\.frame)) else { return layout() }
        let home = BarPlacement.home(from: frame, visible: screens[index].visibleFrame)
        savedHome = home
        spot = nil
        userPlacedIt = !areasToAvoid.isEmpty
        defaults.set(home.saved, forKey: homeKey)
        layout()
    }
}

// MARK: - Pieces of AppKit used inside the SwiftUI interface

/// An invisible area that moves the bar when dragged.
struct DragHandle: NSViewRepresentable {
    let controller: () -> PanelController?

    func makeNSView(context: Context) -> DragHandleView {
        let view = DragHandleView()
        view.controller = controller
        return view
    }

    func updateNSView(_ view: DragHandleView, context: Context) {
        view.controller = controller
    }
}

final class DragHandleView: NSView {
    var controller: (() -> PanelController?)?
    private var startMouse = CGPoint.zero
    /// The bar's top-left corner when the button went down.
    private var startCorner = CGPoint.zero
    private var isDragging = false
    /// A click with a slightly unsteady hand is not a drag.
    private static let slack: CGFloat = 3

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startCorner = CGPoint(x: window?.frame.minX ?? 0, y: window?.frame.maxY ?? 0)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let moved = CGSize(width: now.x - startMouse.x, height: now.y - startMouse.y)
        if !isDragging, hypot(moved.width, moved.height) < Self.slack { return }
        isDragging = true
        controller?()?.userDragged(to: CGPoint(x: startCorner.x + moved.width, y: startCorner.y + moved.height), pointer: now)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging { controller?()?.userFinishedDragging() }
        isDragging = false
    }
}

/// The request field itself. A click on it starts typing straight away, even
/// when the bar did not have the keyboard (after Claude has worked, it does not).
final class ComposerTextField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let window, !window.isKeyWindow {
            if window.canBecomeKey {
                window.makeKey()
            } else if !InputController.isClaudes(event) {
                (window as? FloatingPanel)?.onKeyboardWanted()
            }
        }
        super.mouseDown(with: event)
    }
}

extension NSTextField {
    /// Something is being put together in it: an input method is in the middle of a character, a dead key such as ^ waits
    /// for its letter, or macOS shows how a word could go on. None of that is text yet, but merely reading `stringValue`
    /// would make it so.
    var isComposing: Bool { (currentEditor() as? NSTextView)?.hasMarkedText() == true }

    /// The text it holds, without that.
    var textWithoutComposing: String {
        guard let editor = currentEditor() as? NSTextView, editor.hasMarkedText() else { return stringValue }
        return (editor.string as NSString).replacingCharacters(in: editor.markedRange(), with: "")
    }
}

/// The text field where the user types a request.
struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isEnabled: Bool
    /// Follows the chat size chosen in Settings.
    var fontSize: CGFloat = Self.standardFontSize
    var onSubmit: () -> Void
    /// Called when it can be typed in again, after dictation has filled it.
    var onEnabled: () -> Void
    var register: (NSTextField) -> Void

    /// At the Standard chat size.
    static let standardFontSize: CGFloat = 15
    static let maximumLines = 4

    private var font: NSFont { NSFont.systemFont(ofSize: fontSize) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = ComposerTextField(wrappingLabelWithString: "")
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = .white
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.maximumNumberOfLines = Self.maximumLines
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        applyPlaceholder(to: field)
        field.stringValue = text
        register(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Only other text from the app ends what is being put together in the field, and not every update of the chat, of
        // which there are many while Claude works.
        if field.isComposing ? text != context.coordinator.textInField : field.stringValue != text {
            if field.isComposing { (field.currentEditor() as? NSTextView)?.inputContext?.discardMarkedText() }
            context.coordinator.takesTextFromApp = true
            field.stringValue = text
            context.coordinator.takesTextFromApp = false
            // Keep the insertion point at the end when text arrives from dictation.
            if let editor = field.currentEditor() {
                editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            }
        }
        context.coordinator.textInField = text
        // While dictation fills the field it cannot be typed in. It is made
        // read-only rather than disabled so the words keep their full brightness.
        if field.isEditable != isEnabled {
            if !isEnabled, field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
            field.isEditable = isEnabled
            field.isSelectable = isEnabled
            if isEnabled { onEnabled() }
        }
        if field.font?.pointSize != fontSize {
            field.font = font
            // Text being typed is in the field editor, which keeps the font it started with.
            if let editor = field.currentEditor() as? NSTextView {
                editor.font = font
                editor.typingAttributes[.font] = font
            }
            applyPlaceholder(to: field)
        } else if field.placeholderAttributedString?.string != placeholder {
            applyPlaceholder(to: field)
        }
    }

    private func applyPlaceholder(to field: NSTextField) {
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.38),
        ])
    }

    /// Heights of one line and of the most lines shown, as the field itself draws them, for each font size.
    @MainActor private static var measuredLineHeights: [CGFloat: (one: CGFloat, most: CGFloat)] = [:]

    @MainActor static func lineHeights(fontSize: CGFloat) -> (one: CGFloat, most: CGFloat) {
        if let known = measuredLineHeights[fontSize] { return known }
        let probe = NSTextField(wrappingLabelWithString: "X")
        probe.font = NSFont.systemFont(ofSize: fontSize)
        let wide = NSRect(x: 0, y: 0, width: 1000, height: 10_000)
        let one = ceil(probe.cell?.cellSize(forBounds: wide).height ?? fontSize * 1.27)
        probe.stringValue = Array(repeating: "X", count: maximumLines).joined(separator: "\n")
        let most = ceil(probe.cell?.cellSize(forBounds: wide).height ?? one * CGFloat(maximumLines))
        let heights = (one, max(most, one))
        measuredLineHeights[fontSize] = heights
        return heights
    }

    /// The height the text needs at the offered width, up to four lines. The
    /// field's own cell does the measuring, so what is measured is what is drawn.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 300, 60)
        let lines = Self.lineHeights(fontSize: fontSize)
        var height = lines.one
        // Reading what the field holds brings its cell up to date, too.
        if width.isFinite, !(field.isComposing ? text : field.stringValue).isEmpty, let cell = field.cell {
            let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height
            height = min(max(ceil(needed), lines.one), lines.most)
        }
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ComposerField
        /// What the field holds as far as the app knows: without a character that is being put together.
        var textInField: String
        /// The app is putting other text there. That what was being put together ends with it isn't typing.
        var takesTextFromApp = false

        init(_ parent: ComposerField) {
            self.parent = parent
            textInField = parent.text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard !takesTextFromApp, let field = notification.object as? NSTextField else { return }
            textInField = field.textWithoutComposing
            if parent.text != textInField { parent.text = textInField }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)    // a line break inside the request
                } else {
                    parent.onSubmit()
                }
                return true
            }
            return false
        }
    }
}
