import AppKit

/// When the user last did something by hand in another app, for a while after Wingsuit has changed or opened something itself:
/// “undo” is about their own text once they have typed, and “close it” about their own window once they have gone on in it. All that
/// is kept is when that was: not which key, nor where they clicked. What they do in Wingsuit's own windows, such as typing “undo that” in
/// the chat, isn't heard here, and neither is the shortcut that starts listening.
@MainActor
final class InstantUsersWatch {
    private(set) var work = UsersWork()
    private var monitors: [Any] = []
    private var serial = 0

    /// Watches from now on, for as long as “that” can be what is about to be done. Never in the self-test's safe mode.
    func start() {
        guard !SafeMode.isOn else { return }
        serial += 1
        let current = serial
        Task { [weak self] in
            // Opening an app can take a while, too.
            await snooze(InstantLastDone.secondsItIsMeant + 30)
            if let self, self.serial == current { self.stop() }
        }
        guard monitors.isEmpty else { return }
        // Clicks need no permission. For keys macOS wants one, and must not ask the user for it out of the blue.
        var kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if InputController.hasPermission { kinds.insert(.keyDown) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event) }
        }) { monitors.append(monitor) }
    }

    private func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }

    private func saw(_ event: NSEvent) {
        // Not Wingsuit's own keys, such as the ⌘T of “new tab”.
        guard !InputController.isSynthetic(event) else { return }
        work.workedAt = Date()
        guard event.type == .keyDown else { return }
        let key = KeyWhileListeningOn.of(characters: event.characters ?? "", ignoringModifiers: event.charactersIgnoringModifiers ?? "", keyCode: event.keyCode,
                                         command: event.modifierFlags.contains(.command), control: event.modifierFlags.contains(.control))
        if key != .leavesText { work.wroteAt = Date() }
    }
}
