import AppKit
import ApplicationServices

/// Moves, closes and minimizes the window in front, through Accessibility: exact, and without the pointer. The app it
/// belongs to answers in its own time, so this never runs on the main thread, and waits for no answer longer than
/// `patience`.
enum InstantWindows {
    private static let queue = DispatchQueue(label: "wingsuit.instant.windows", qos: .userInitiated)
    /// The longest an app gets for one answer, in seconds.
    private static let patience: Float = 1
    /// Going in or out of full screen takes macOS about this long at most, in seconds.
    private static let fullScreenTakes = 2.0

    /// A display: all of it, and the part windows can use. Both with y growing downward from the top of the main display.
    struct Screen: Equatable, Sendable {
        var frame: CGRect
        var usable: CGRect
    }

    /// The displays, from left to right.
    @MainActor
    static func screens() -> [Screen] {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        func fromTop(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height) }
        return NSScreen.screens.map { Screen(frame: fromTop($0.frame), usable: fromTop($0.visibleFrame)) }
            .sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    @MainActor
    static func carryOut(_ action: InstantWindowAction, processID: pid_t) async -> (InstantWindowOutcome, Change?) {
        let screens = screens()
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: carryOut(action, processID, screens)) }
        }
    }

    /// The window something was done to, how it was before and how it is now: nil where nothing can be put back.
    typealias Change = (window: AppElement, before: WindowState, after: WindowState)

    static func hasWindow(processID: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: window(of: application(processID)) != nil) }
        }
    }

    /// Whether the app shows a dialog, or a sheet on its window: it asks something.
    static func asks(processID: pid_t) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let app = application(processID)
                let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
                let asks = windows.contains { window in
                    let subrole: String? = attribute(window, kAXSubroleAttribute)
                    if subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole { return true }
                    let children: [AXUIElement] = attribute(window, kAXChildrenAttribute) ?? []
                    return children.contains { attribute($0, kAXRoleAttribute) == kAXSheetRole }
                }
                continuation.resume(returning: asks)
            }
        }
    }

    // MARK: On the queue

    private static func application(_ processID: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, patience)
        return app
    }

    private static func attribute<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }

    @discardableResult
    private static func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    private static func canSet(_ element: AXUIElement, _ name: String) -> Bool {
        var isSettable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &isSettable) == .success && isSettable.boolValue
    }

    /// The window the user is in: not one in the Dock, nor a panel beside it.
    private static func window(of app: AXUIElement) -> AXUIElement? {
        func isUsual(_ window: AXUIElement) -> Bool {
            let role: String? = attribute(window, kAXRoleAttribute), isInDock: Bool? = attribute(window, kAXMinimizedAttribute)
            return role == kAXWindowRole && isInDock != true
        }
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let value: CFTypeRef = attribute(app, name), CFGetTypeID(value) == AXUIElementGetTypeID() {
                let window = value as! AXUIElement    // checked just before
                if isUsual(window) { return window }
            }
        }
        let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
        return windows.first(where: isUsual)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(window, kAXPositionAttribute),
              let size: AXValue = attribute(window, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private static func move(_ window: AXUIElement, to frame: CGRect) {
        func setOrigin() {
            var origin = frame.origin
            if let value = AXValueCreate(.cgPoint, &origin) { set(window, kAXPositionAttribute, value) }
        }
        func setSize() {
            var size = frame.size
            if let value = AXValueCreate(.cgSize, &size) { set(window, kAXSizeAttribute, value) }
        }
        // A window can't be larger than the room from where it stands, nor go where it doesn't fit: so its size comes
        // first, then its place, then its size again, now that there is room.
        setSize()
        setOrigin()
        setSize()
    }

    private static let fullScreenAttribute = "AXFullScreen"

    /// Goes in or out of full screen, and waits until macOS is done with it. Nil if the window has no full screen.
    private static func setFullScreen(_ on: Bool, _ window: AXUIElement) -> Bool? {
        guard let isOn: Bool = attribute(window, fullScreenAttribute) else { return nil }
        guard isOn != on else { return true }
        guard canSet(window, fullScreenAttribute), set(window, fullScreenAttribute, on as CFBoolean) else { return nil }
        let deadline = Date().addingTimeInterval(fullScreenTakes)
        while Date() < deadline {
            usleep(50_000)
            if let now: Bool = attribute(window, fullScreenAttribute), now == on { return true }
        }
        return false
    }

    private static func press(_ button: String, of window: AXUIElement) -> Bool {
        guard let value: CFTypeRef = attribute(window, button), CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        return AXUIElementPerformAction(value as! AXUIElement, kAXPressAction as CFString) == .success    // checked just before
    }

    private static func carryOut(_ action: InstantWindowAction, _ processID: pid_t, _ screens: [Screen]) -> (InstantWindowOutcome, Change?) {
        let app = application(processID)
        guard let window = window(of: app) else { return (.noWindow, nil) }
        AXUIElementSetMessagingTimeout(window, patience)
        let ui = AppInterface.live(processID), element = AppElement(window), before = WindowState(of: element, ui)
        let outcome = carryOut(action, window, of: app, screens)
        guard outcome == .done, action != .close, let before, var after = WindowState(of: element, ui) else { return (outcome, nil) }
        // On its way into the Dock, it may not say so yet.
        if action == .minimize { after.isMinimized = true }
        return (outcome, (element, before, after))
    }

    private static func carryOut(_ action: InstantWindowAction, _ window: AXUIElement, of app: AXUIElement, _ screens: [Screen]) -> InstantWindowOutcome {
        switch action {
        case .minimize:
            // From full screen, a window can't go to the Dock.
            if attribute(window, fullScreenAttribute) == true { _ = setFullScreen(false, window) }
            if set(window, kAXMinimizedAttribute, kCFBooleanTrue) { return .done }
            return press(kAXMinimizeButtonAttribute, of: window) ? .done : .stays
        case .close:
            return press(kAXCloseButtonAttribute, of: window) ? .done : .stays
        case .fullScreen(let on):
            return setFullScreen(on, window) == true ? .done : .stays
        case .place(let place):
            return moving(window, of: app, screens) { frame, screen in place.frame(for: frame.size, in: screen.usable) }
        case .nextDisplay:
            guard screens.count > 1 else { return .oneDisplay }
            return moving(window, of: app, screens) { frame, screen in
                let next = screens[((screens.firstIndex(of: screen) ?? 0) + 1) % screens.count]
                return InstantPlace.moving(frame, from: screen.usable, to: next.usable)
            }
        }
    }

    private static func moving(_ window: AXUIElement, of app: AXUIElement, _ screens: [Screen],
                               to wanted: (CGRect, Screen) -> CGRect) -> InstantWindowOutcome {
        if attribute(window, fullScreenAttribute) == true {
            guard setFullScreen(false, window) == true else { return .stays }
            usleep(150_000)    // it is still on its way back to its place
        }
        guard let before = frame(of: window), canSet(window, kAXPositionAttribute) else { return .stays }
        // The display most of the window is on.
        func share(_ screen: Screen) -> CGFloat {
            let part = screen.frame.intersection(before)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let screen = screens.max(by: { share($0) < share($1) }) else { return .stays }
        let target = wanted(before, screen)
        // With this on, as for a screen reader, some apps move their windows slowly, and end up somewhere else.
        let enhanced = "AXEnhancedUserInterface"
        let wasEnhanced = attribute(app, enhanced) == true
        if wasEnhanced { set(app, enhanced, kCFBooleanFalse) }
        defer { if wasEnhanced { set(app, enhanced, kCFBooleanTrue) } }
        move(window, to: target)
        guard let after = frame(of: window) else { return .stays }
        // Close enough: many windows have a size of their own that they don't go below, or steps they grow in.
        let isThere = abs(after.minX - target.minX) < 40 && abs(after.minY - target.minY) < 40
        return isThere || after != before ? .done : .stays
    }
}
