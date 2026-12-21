import AppKit
import ScreenCaptureKit

/// One picture of a display, with the information needed to turn a pixel in
/// it back into a point on the screen.
struct Screenshot {
    let image: CGImage
    let mapping: ScreenMapping
    let displayID: CGDirectDisplayID
    /// Off-limits apps that had windows on this display. They are not in the picture.
    var hiddenApps: [String] = []

    /// A whole conversation has to fit into one request to Claude, pictures
    /// included, so a very busy screen is saved with a little less detail.
    static let comfortableSize = 260_000
    /// Tried in turn until the picture is small enough. The first is high, as
    /// screenshots are sent at a size where small text has few pixels to spare.
    static let qualities = [0.84, 0.72, 0.58, 0.44, 0.32]

    func jpegData() -> Data? {
        var smallest: Data?
        for quality in Self.qualities {
            guard let data = jpegData(quality: quality) else { continue }
            smallest = data
            if data.count <= Self.comfortableSize { break }
        }
        return smallest
    }

    private func jpegData(quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// The colour at a pixel, as 0–255 red, green and blue. Used by the self-test.
    func color(atImageX x: Int, imageY y: Int) -> (red: Int, green: Int, blue: Int)? {
        Self.color(of: image, atX: x, y: y)
    }

    /// The colour at a pixel of an image, from its top-left corner.
    static func color(of image: CGImage, atX x: Int, y: Int) -> (red: Int, green: Int, blue: Int)? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        // Draw the image shifted so the wanted pixel lands on the single-pixel canvas.
        // Core Graphics has its origin at the bottom-left, so y is flipped.
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y),
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }
}

enum CaptureError: Error, CustomStringConvertible {
    case notPermitted
    case noDisplay
    case failed(String)

    var description: String {
        switch self {
        case .notPermitted:
            return "Wingsuit is not allowed to see the screen yet. The user needs to turn on Screen Recording for Wingsuit in the setup checklist."
        case .noDisplay:
            return "No display was found."
        case .failed(let reason):
            return "The screenshot failed: \(reason)"
        }
    }
}

@MainActor
final class ScreenCapturer {
    /// Window numbers of this app's own windows: the floating bar, its overlay, Settings and
    /// the rest. Wingsuit is left out of every picture, every window of it, so Claude sees the
    /// screen the way the user's apps look; these are left out one by one should it not be listed.
    var excludedWindowNumbers: () -> [Int] = { [] }
    /// Bundle identifiers of the apps the user has put off limits. They are left out
    /// of every picture, whole: Claude never sees them.
    var offLimitsApps: () -> [String] = { [] }
    /// What the last picture left out, and how. For the self-test.
    private(set) var lastExclusions: CaptureExclusions?
    private(set) var lastFilter: CaptureExclusions.Filter?
    /// Stands in for the windows on screen in the self-test's safe mode.
    var windowsForTesting: [WindowFacts] = []

    static var hasPermission: Bool { !SafeMode.isOn && CGPreflightScreenCaptureAccess() }

    /// How long macOS gets to deliver a picture. It normally takes a fraction of
    /// a second. Should it ever not answer, the next request must not wait for it.
    var timeLimit = 10.0

    /// Used instead of the screen in the self-test's safe mode, and nowhere else.
    var pictureForTesting: CGImage?
    /// When set, gives each picture in turn instead, so a test can show the screen
    /// changing. Safe mode only, like the one above.
    var nextPictureForTesting: (() -> CGImage?)?
    /// How long that picture takes, in seconds.
    var delayForTesting = 0.0
    /// The display those pictures are said to be of, instead of the one asked for,
    /// as when that one has been unplugged. Safe mode only, like the ones above.
    var displayForTesting: CGDirectDisplayID?
    /// Whether the last picture asked for was to show the pointer. For the self-test.
    private(set) var lastAskedForPointer: Bool?

    /// Takes a picture of one display. If that display is no longer connected,
    /// the picture is of the main display instead. Once `shouldAbort` says so,
    /// the picture is no longer waited for. Claude sees the pointer; pictures that
    /// are only compared leave it out, as moving it changes nothing.
    func capture(displayID wanted: CGDirectDisplayID = CGMainDisplayID(), showsPointer: Bool = true,
                 shouldAbort: @escaping () -> Bool = { false }) async throws -> Screenshot {
        lastAskedForPointer = showsPointer
        let answer = Answer()
        return try await withCheckedThrowingContinuation { continuation in
            answer.continuation = continuation
            let picture = Task { @MainActor in
                do {
                    answer.give(.success(try await self.takePicture(of: wanted, showsPointer: showsPointer)))
                } catch {
                    answer.give(.failure(error))
                }
            }
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(self.timeLimit)
                while answer.isAwaited, !shouldAbort(), Date() < deadline { await snooze(0.05) }
                guard answer.isAwaited else { return }
                picture.cancel()
                answer.give(.failure(CaptureError.failed("macOS did not deliver a picture in time.")))
            }
        }
    }

    /// Whichever comes first is the answer: the picture, or the end of the time for it.
    @MainActor
    private final class Answer {
        var continuation: CheckedContinuation<Screenshot, Error>?
        var isAwaited: Bool { continuation != nil }

        func give(_ result: Result<Screenshot, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    private func takePicture(of wanted: CGDirectDisplayID, showsPointer: Bool) async throws -> Screenshot {
        if SafeMode.isOn {
            if delayForTesting > 0 { await snooze(delayForTesting) }
            guard let picture = nextPictureForTesting?() ?? pictureForTesting else { throw CaptureError.notPermitted }
            // The display the picture is said to be of: the one asked for, unless a test says otherwise.
            let shown = displayForTesting ?? wanted
            let bounds = Displays.bounds(shown)
            let plan = planForTesting(of: bounds)
            var shot = Self.screenshot(paintingOverIcons(in: picture, display: bounds), of: shown)
            shot.hiddenApps = plan.hiddenAppNames
            return shot
        }

        let content = try await shareableContent()
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == wanted })
            ?? content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }
        let (filter, plan) = leavingOut(of: display, in: content, area: Displays.bounds(display.displayID))

        let bounds = Displays.bounds(display.displayID)
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let pixelWidth = max(Int((bounds.width * scale).rounded()), 1)
        let pixelHeight = max(Int((bounds.height * scale).rounded()), 1)
        let target = ImageSizing.screenshotSize(width: pixelWidth, height: pixelHeight)

        let configuration = SCStreamConfiguration()
        configuration.width = target.width
        configuration.height = target.height
        configuration.showsCursor = showsPointer
        configuration.scalesToFit = true
        configuration.colorSpaceName = CGColorSpace.sRGB

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            if !Self.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }

        var shot = Self.screenshot(paintingOverIcons(in: image, display: bounds), of: display.displayID)
        shot.hiddenApps = plan.hiddenAppNames
        return shot
    }

    // MARK: What every picture leaves out

    /// What is on the screen, as the screen capture lists it. Windows that are not on screen
    /// too, so an off-limits app that is hidden or minimised is listed, and left out whole,
    /// should a window of it appear meanwhile.
    func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            if !Self.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }
    }

    /// The filter that leaves Wingsuit, every window of it, and the off-limits apps out of a picture
    /// of a display, and what it leaves out. `area`: the part of the screen the picture shows, in
    /// global points; off-limits apps with windows there are named, for Claude to be told.
    func leavingOut(of display: SCDisplay, in content: SCShareableContent, area: CGRect) -> (SCContentFilter, CaptureExclusions) {
        // A window that has never been on screen can have a number that is not one.
        let ownIDs = Set(excludedWindowNumbers().compactMap { CGWindowID(exactly: $0) })
        let windows = content.windows.map { window in
            WindowFacts(windowID: window.windowID, bundleID: window.owningApplication?.bundleIdentifier,
                        appName: window.owningApplication?.applicationName ?? "",
                        processID: window.owningApplication?.processID ?? 0,
                        frame: window.frame, layer: window.windowLayer, isOnScreen: window.isOnScreen)
        }
        let plan = CaptureExclusions.plan(windows: windows,
                                          runningApps: content.applications.map { ($0.bundleIdentifier, $0.applicationName) },
                                          offLimits: offLimitsApps(), ownWindows: Array(ownIDs), display: area)
        lastExclusions = plan
        let how = plan.filter(windows: windows, apps: content.applications.map { ($0.bundleIdentifier, $0.processID) },
                              me: ProcessInfo.processInfo.processIdentifier)
        lastFilter = how
        let filter: SCContentFilter
        if how.excludedApps.isEmpty {
            filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { how.excludedWindows.contains($0.windowID) })
        } else if how.excludedWindows.isEmpty {
            // Apps left out whole, so a window of theirs that opens meanwhile is too.
            filter = SCContentFilter(display: display,
                                     excludingApplications: content.applications.filter { how.excludedApps.contains($0.processID) },
                                     exceptingWindows: [])
        } else {
            // Wingsuit isn't among the apps listed: only the windows that are neither its own nor an off-limits app's.
            filter = SCContentFilter(display: display, including: content.windows.filter { window in
                !how.excludedWindows.contains(window.windowID) && !how.excludedApps.contains(window.owningApplication?.processID ?? -1)
            })
        }
        return (filter, plan)
    }

    /// In the self-test's safe mode: what a picture of `area` would leave out, from the windows
    /// the test says are on screen. Kept as `lastExclusions` and `lastFilter`, as for a real one.
    func planForTesting(of area: CGRect) -> CaptureExclusions {
        var running: [(bundleID: String, name: String, processID: Int32)] = []
        for window in windowsForTesting {
            if let bundleID = window.bundleID, !running.contains(where: { $0.bundleID == bundleID }) {
                running.append((bundleID, window.appName, window.processID))
            }
        }
        let plan = CaptureExclusions.plan(windows: windowsForTesting, runningApps: running.map { ($0.bundleID, $0.name) },
                                          offLimits: offLimitsApps(),
                                          ownWindows: excludedWindowNumbers().compactMap { UInt32(exactly: $0) }, display: area)
        lastExclusions = plan
        lastFilter = plan.filter(windows: windowsForTesting, apps: running.map { ($0.bundleID, $0.processID) },
                                 me: ProcessInfo.processInfo.processIdentifier)
        return plan
    }

    /// The picture with the icons of running off-limits apps in the menu bar painted over.
    /// They are not always windows of their own, so leaving out the app may not take them away.
    /// `display`: the part of the screen the picture shows, in global points.
    func paintingOverIcons(in image: CGImage, display: CGRect) -> CGImage {
        let list = offLimitsApps()
        let lookup = AppLookup.current
        guard !list.isEmpty, lookup.anyRunning(list) else { return image }
        return Self.paintingOver(lookup.menuBarIcons(list).map(\.frame), in: image, display: display)
    }

    /// Paints over places in a picture of a display, each in the colour just to its left,
    /// which in the menu bar is the bar's own. `frames` are in screen points.
    static func paintingOver(_ frames: [CGRect], in image: CGImage, display: CGRect) -> CGImage {
        let scaleX = CGFloat(image.width) / max(display.width, 1)
        let scaleY = CGFloat(image.height) / max(display.height, 1)
        let places = frames.compactMap { frame -> CGRect? in
            let part = frame.intersection(display)
            guard !part.isNull, part.width > 0, part.height > 0 else { return nil }
            return CGRect(x: (part.minX - display.minX) * scaleX, y: (part.minY - display.minY) * scaleY,
                          width: part.width * scaleX, height: part.height * scaleY).integral
        }
        guard !places.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        for place in places {
            let beside = Screenshot.color(of: image, atX: max(Int(place.minX) - 2, 0),
                                          y: min(max(Int(place.midY), 0), image.height - 1))
            context.setFillColor(beside.map { CGColor(srgbRed: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255,
                                                      blue: CGFloat($0.blue) / 255, alpha: 1) }
                                 ?? CGColor(gray: 0.5, alpha: 1))
            // Core Graphics counts from the bottom.
            context.fill(CGRect(x: place.minX, y: height - place.maxY, width: place.width, height: place.height))
        }
        return context.makeImage() ?? image
    }

    private static func screenshot(_ image: CGImage, of display: CGDirectDisplayID) -> Screenshot {
        // The mapping uses the size that actually came back, whatever was asked for.
        let bounds = Displays.bounds(display)
        let mapping = ScreenMapping(imageWidth: image.width, imageHeight: image.height,
                                    displayX: Double(bounds.origin.x), displayY: Double(bounds.origin.y),
                                    displayWidth: Double(bounds.width), displayHeight: Double(bounds.height))
        return Screenshot(image: image, mapping: mapping, displayID: display)
    }
}
