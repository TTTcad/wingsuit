import AppKit
import ScreenCaptureKit

/// Takes pictures of a single window of the user's, whatever covers it and whichever Space it is in. No other app's
/// window is ever in one.
@MainActor
enum LiveWindowPicture {
    /// - Parameter neighbours: what else the app has. What belongs to this window, such as a dialog, a pop-over or an open menu, is in
    ///   its picture.
    static func take(of window: BackgroundWindow, in app: MenuApp, besides neighbours: WindowNeighbours, _ capturer: ScreenCapturer) async throws -> WindowPicture {
        // The app may be asked for it, and may take its time to answer: never on the main thread.
        let known = await Task.detached(priority: .userInitiated) { AppInterface.number(of: window, in: app.processID) }.value
        guard let number = known else { throw CaptureError.failed("macOS doesn't know that window.") }
        let content = try await capturer.shareableContent()
        guard let target = content.windows.first(where: { $0.windowID == number }) else { throw CaptureError.failed("The window isn't there any more.") }
        // The number is the app's own window's: anything else would be somebody else's business.
        guard target.owningApplication?.processID == app.processID, app.processID != getpid(),
              !OffLimits.contains(capturer.offLimitsApps(), target.owningApplication?.bundleIdentifier) else { throw CaptureError.failed("The window isn't that app's.") }

        let configuration = SCStreamConfiguration()
        var area = target.frame
        let filter: SCContentFilter
        // Right before the picture: the user may be moving their windows.
        let over = await Task.detached(priority: .userInitiated) { AppInterface.belongings(of: number, in: app.processID, besides: neighbours) }.value
        if target.isOnScreen, !over.isEmpty, let display = content.displays.first(where: { $0.frame.contains(area) }) {
            // With a dialog or a menu of its own over it: these windows as they are on the display, and nothing else.
            let shown = content.windows.filter { ($0.windowID == number || over.contains($0.windowID)) && $0.owningApplication?.processID == app.processID }
            area = shown.reduce(area) { $0.union($1.frame) }.intersection(display.frame)
            filter = SCContentFilter(display: display, including: shown)
            configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        } else {
            filter = SCContentFilter(desktopIndependentWindow: target)
            configuration.ignoreShadowsSingleWindow = true
            configuration.ignoreGlobalClipSingleWindow = true
        }
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let size = ImageSizing.screenshotSize(width: max(Int((area.width * scale).rounded()), 1), height: max(Int((area.height * scale).rounded()), 1))
        configuration.width = size.width
        configuration.height = size.height
        configuration.scalesToFit = true
        // The user's pointer has nothing to do with it.
        configuration.showsCursor = false
        // What is behind a see-through window is none of Claude's business.
        configuration.shouldBeOpaque = true
        configuration.colorSpaceName = CGColorSpace.sRGB
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return WindowPicture(image: image, area: area, window: target.frame)
        } catch {
            if !ScreenCapturer.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }
    }
}
