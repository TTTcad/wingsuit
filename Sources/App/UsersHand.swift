import AppKit

/// The user's own hand on the mouse while Claude works: how far it moves it, with Claude's own movements left
/// out. macOS passes each one on the moment it happens. That needs no permission, and nothing of it is kept.
@MainActor
final class UsersHand {
    private(set) var moves = HandMoves()
    private var monitors: [Any] = []

    /// For as long as a request goes on that lets Claude act. Never in the self-test's safe mode.
    func start() {
        stop()
        guard !SafeMode.isOn else { return }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        // One for what goes to other apps, and one for Wingsuit's own windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }

    private func saw(_ event: NSEvent) {
        guard !InputController.isClaudes(event) else { return }
        moves.moved(by: CGVector(dx: event.deltaX, dy: event.deltaY))
    }
}
