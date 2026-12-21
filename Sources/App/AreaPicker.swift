import AppKit
import ScreenCaptureKit

/// A layer over one display that dims it. The user drags a box around the part of the screen
/// they want to ask about; Esc, a right-click or a click without dragging cancels.
@MainActor
final class AreaPicker {
    struct Pick: Equatable {
        /// In global points: from the top-left of the main display, y down.
        let rect: CGRect
        let displayID: CGDirectDisplayID
    }

    /// The picker goes away by itself after this long.
    static let timeLimit = 120.0

    private var window: AreaPickerWindow?
    private var continuation: CheckedContinuation<Pick?, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var serial = 0
    /// In the self-test the layer is made, but never shown: the test hands the view its events.
    private var isInvisible: Bool { SafeMode.isOn }

    var isShowing: Bool { window != nil }
    /// What VoiceOver was asked to say, for the self-test, which never makes it speak.
    private(set) var announcementsForTesting: [String] = []
    /// Left out of every screenshot, like the app's other windows. The last layer shown stays left
    /// out after it goes, in case macOS still lists it while the picture of the area is taken.
    var windowNumber: Int? { window?.windowNumber ?? lastWindowNumber }
    private var lastWindowNumber: Int?
    /// For the self-test, which hands it mouse and key events.
    var viewForTesting: AreaPickerView? { window?.contentView as? AreaPickerView }

    /// Shows the layer on a display and waits for the user. Nil if they cancelled.
    func pick(on screen: NSScreen, accent: AccentColor) async -> Pick? {
        cancel()
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            present(on: screen, accent: accent)
        }
    }

    func cancel() {
        finish(nil)
    }

    private func present(on screen: NSScreen, accent: AccentColor) {
        let displayID = screen.displayID
        let window = AreaPickerWindow(screen: screen, entersKeyboard: !isInvisible)
        let view = AreaPickerView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.accent = NSColor(accent.start)
        view.onFinish = { [weak self] local in
            // The view measures from the display's top-left corner, as global points do.
            let origin = Displays.bounds(displayID).origin
            let rect = CGRect(x: origin.x + local.minX, y: origin.y + local.minY, width: local.width, height: local.height)
            self?.finish(Pick(rect: rect, displayID: displayID))
        }
        view.onCancel = { [weak self] in self?.finish(nil) }
        window.contentView = view
        lastWindowNumber = window.windowNumber
        if isInvisible {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            announcementsForTesting.append(AreaPickerView.instructions)
        } else {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            NSCursor.crosshair.set()
            // Switching to another app ends the picking too.
            observe(NotificationCenter.default, NSWindow.didResignKeyNotification, of: window)
            // VoiceOver says what to do, and how to leave.
            NSAccessibility.post(element: view, notification: .announcementRequested,
                                 userInfo: [.announcement: AreaPickerView.instructions,
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        self.window = window

        // Whatever takes the screen away ends the picking.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification] {
            observe(workspace, name)
        }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)

        serial += 1
        let current = serial
        Task {
            await snooze(Self.timeLimit)
            if self.serial == current { self.cancel() }
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, of object: AnyObject? = nil) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        observers.append((center, token))
    }

    private func finish(_ pick: Pick?) {
        guard let continuation else { return }
        self.continuation = nil
        serial += 1
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        if let window {
            window.orderOut(nil)
            window.contentView = nil
        }
        window = nil
        if !isInvisible { NSCursor.arrow.set() }
        continuation.resume(returning: pick)
    }
}

final class AreaPickerWindow: NSPanel {
    private let entersKeyboard: Bool

    init(screen: NSScreen, entersKeyboard: Bool) {
        self.entersKeyboard = entersKeyboard
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above everything, the menu bar and the Dock included.
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        acceptsMouseMovedEvents = true
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { entersKeyboard && !SafeMode.leavesKeyboardAlone }
    override var canBecomeMain: Bool { false }
}

/// Dims the display and draws the box being dragged out, with its size.
final class AreaPickerView: NSView {
    var accent = NSColor.systemBlue
    var onFinish: (CGRect) -> Void = { _ in }
    var onCancel: () -> Void = {}
    private(set) var drag: AreaDrag?

    static let instructions = "Drag over the area you want to ask about. Esc cancels."

    override init(frame: NSRect) {
        super.init(frame: frame)
        // For VoiceOver: what this is, and what to do in it.
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Ask About an Area")
        setAccessibilityHelp(Self.instructions)
    }

    required init?(coder: NSCoder) { nil }

    /// VoiceOver's way out, as Esc is.
    override func accessibilityPerformCancel() -> Bool {
        onCancel()
        return true
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseDown(with event: NSEvent) {
        drag = AreaDrag(start: convert(event.locationInWindow, from: nil), bounds: bounds)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        drag?.move(to: convert(event.locationInWindow, from: nil))
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard var finished = drag else { return }
        finished.move(to: convert(event.locationInWindow, from: nil))
        drag = nil
        needsDisplay = true
        // A click without dragging cancels.
        if finished.isBigEnough { onFinish(finished.rect) } else { onCancel() }
    }

    override func rightMouseDown(with event: NSEvent) {
        drag = nil
        onCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel() } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }

    /// For snapshots: a box as if it were being dragged.
    func showForPreview(_ rect: CGRect) {
        var preview = AreaDrag(start: rect.origin, bounds: bounds)
        preview.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        drag = preview
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()

        guard let drag else {
            drawLabel(Self.instructions, centeredAt: CGPoint(x: bounds.midX, y: bounds.minY + 90), size: 14)
            return
        }
        let box = drag.rect
        // The box itself is the screen as it is.
        NSColor.clear.setFill()
        box.fill(using: .copy)
        guard box.width > 0 || box.height > 0 else { return }
        let border = NSBezierPath(rect: box.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        accent.setStroke()
        border.stroke()
        let outline = NSBezierPath(rect: box.insetBy(dx: -2.5, dy: -2.5))
        outline.lineWidth = 1
        NSColor.white.withAlphaComponent(0.55).setStroke()
        outline.stroke()

        // The size, under the box, or above it at the bottom of the screen.
        let text = AreaGeometry.sizeText(box.size)
        let below = box.maxY + 22 < bounds.maxY - 10
        let center = CGPoint(x: min(max(box.midX, bounds.minX + 50), bounds.maxX - 50),
                             y: below ? box.maxY + 18 : max(box.minY - 18, bounds.minY + 18))
        drawLabel(text, centeredAt: center, size: 12)
    }

    private func drawLabel(_ text: String, centeredAt center: CGPoint, size: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let textSize = string.size()
        let pill = CGRect(x: center.x - textSize.width / 2 - 10, y: center.y - textSize.height / 2 - 5,
                          width: textSize.width + 20, height: textSize.height + 10)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        string.draw(at: CGPoint(x: pill.minX + 10, y: pill.minY + 5))
    }
}

// MARK: - Taking the picture of an area

extension ScreenCapturer {
    /// How Claude's screenshots of a display are sized, and how their pixels match the screen:
    /// the same size as `capture` asks for (`ImageSizing.screenshotSize`).
    func screenshotMapping(of displayID: CGDirectDisplayID) -> ScreenMapping {
        let bounds = Displays.bounds(displayID)
        let size: (width: Int, height: Int)
        if SafeMode.isOn, let picture = pictureForTesting {
            size = (picture.width, picture.height)
        } else {
            let scale = max(Displays.screen(displayID)?.backingScaleFactor ?? 2, 1)
            size = ImageSizing.screenshotSize(width: max(Int((bounds.width * scale).rounded()), 1),
                                              height: max(Int((bounds.height * scale).rounded()), 1))
        }
        return ScreenMapping(imageWidth: size.width, imageHeight: size.height,
                             displayX: Double(bounds.minX), displayY: Double(bounds.minY),
                             displayWidth: Double(bounds.width), displayHeight: Double(bounds.height))
    }

    /// A picture of part of a display, and the off-limits apps it leaves out.
    struct AreaPicture {
        let image: CGImage
        /// Off-limits apps with windows in the area, by name. They are not in the picture.
        var hiddenApps: [String] = []
    }

    /// A picture of part of a display, `rect` in global points, in as much detail as Claude takes
    /// without shrinking it. Like every picture, it leaves out Wingsuit's own windows and the apps
    /// the user has put off limits, and paints over their icons in the menu bar.
    func captureArea(_ rect: CGRect, of displayID: CGDirectDisplayID) async throws -> AreaPicture {
        let answer = AreaAnswer()
        return try await withCheckedThrowingContinuation { continuation in
            answer.continuation = continuation
            Task { @MainActor in
                do {
                    answer.give(.success(try await self.takeAreaPicture(rect, of: displayID)))
                } catch {
                    answer.give(.failure(error))
                }
            }
            Task { @MainActor in
                await snooze(self.timeLimit)
                answer.give(.failure(CaptureError.failed("macOS did not deliver a picture in time.")))
            }
        }
    }

    @MainActor
    private final class AreaAnswer {
        var continuation: CheckedContinuation<AreaPicture, Error>?

        func give(_ result: Result<AreaPicture, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    private func takeAreaPicture(_ rect: CGRect, of displayID: CGDirectDisplayID) async throws -> AreaPicture {
        let bounds = Displays.bounds(displayID)
        // The area on the display, in global points.
        let area = rect.standardized.intersection(bounds)
        if SafeMode.isOn {
            guard let picture = pictureForTesting else { throw CaptureError.notPermitted }
            let pixels = AreaGeometry.pixelRect(for: rect, in: screenshotMapping(of: displayID))
            guard !area.isNull, pixels.width >= 1, pixels.height >= 1, let cropped = picture.cropping(to: pixels) else {
                throw CaptureError.failed("The area is not on the display.")
            }
            let plan = planForTesting(of: area)
            return AreaPicture(image: paintingOverIcons(in: cropped, display: area), hiddenApps: plan.hiddenAppNames)
        }

        let content = try await shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.noDisplay }
        let local = CGRect(x: rect.minX - bounds.minX, y: rect.minY - bounds.minY, width: rect.width, height: rect.height)
            .intersection(CGRect(origin: .zero, size: bounds.size))
        guard !local.isNull, local.width >= 1, local.height >= 1, !area.isNull else {
            throw CaptureError.failed("The area is not on the display.")
        }
        let (filter, plan) = leavingOut(of: display, in: content, area: area)
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let target = ImageSizing.modelSize(width: max(Int((local.width * scale).rounded()), 1),
                                           height: max(Int((local.height * scale).rounded()), 1))
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = local
        configuration.width = target.width
        configuration.height = target.height
        configuration.showsCursor = false
        configuration.colorSpaceName = CGColorSpace.sRGB
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            if !Self.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }
        return AreaPicture(image: paintingOverIcons(in: image, display: area), hiddenApps: plan.hiddenAppNames)
    }
}
