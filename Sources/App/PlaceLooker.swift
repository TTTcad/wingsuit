import AppKit
import ScreenCaptureKit

/// A picture of something watched: a window, by itself, or a display.
struct PlacePicture {
    let image: CGImage
    /// How big what it shows is, in points.
    let size: CGSize
    /// The window's title. Empty for a display.
    let title: String
    /// What it is compared by. The close picture watching begins with has that of a small one, as those that follow are.
    var glimpse: Glimpse
    /// The apps that were off limits as it was taken.
    let offLimits: Set<String>

    init(image: CGImage, size: CGSize, title: String = "", offLimits: Set<String> = []) {
        self.image = image
        self.size = size
        self.title = title
        self.offLimits = offLimits
        glimpse = Glimpse(signature: ScreenSignature(image), title: title, size: size)
    }

    /// The same as Claude gets it. Only ever in memory: it is never written to disk.
    struct Encoded: Sendable {
        let jpeg: Data
        let offLimits: Set<String>
    }

    func jpegData() -> Data? { screenshot.jpegData() }

    /// Made on another thread: it takes some hundredths of a second, which a click must not wait for.
    func encoded() async -> Encoded? {
        let screenshot = screenshot
        let jpeg = await Task.detached(priority: .utility) { screenshot.jpegData() }.value
        return jpeg.map { Encoded(jpeg: $0, offLimits: offLimits) }
    }

    private var screenshot: Screenshot {
        let mapping = ScreenMapping(imageWidth: image.width, imageHeight: image.height, displayX: 0, displayY: 0,
                                    displayWidth: Double(size.width), displayHeight: Double(size.height))
        return Screenshot(image: image, mapping: mapping, displayID: 0)
    }
}

/// What a look at something watched came to.
enum PlaceLook {
    case seen(PlacePicture)
    /// Not for now: its window is minimized, say.
    case cannotSee(WatchTrouble)
    /// Its window has only just gone from the screen. The next looks tell where to.
    case unsure
    /// Not any more: its window was closed, say.
    case gone(WatchEnd)
    /// macOS gave no picture this time.
    case failed
    /// Wingsuit may not see the screen.
    case notAllowed
}

/// Where windows are looked up and pictured. The self-test puts in windows of its own, and without them there are
/// none in safe mode: it never looks at the user's.
@MainActor
struct WindowSource {
    /// Every window there is, on the screen or not.
    var windows: () async throws -> [AppWindow]
    /// Those on the screen, front to back, by number.
    var order: () -> [UInt32]
    /// Whether the app that a window belonged to is still open.
    var isRunning: (WatchedWindow) -> Bool
    /// Whether an app is hidden, as by ⌘H.
    var isHidden: (_ processID: Int32) -> Bool
    var isMinimized: (AppWindow) async -> Bool
    /// Whether a window is a sheet of another one that it lies over.
    var isSheet: (_ window: AppWindow, _ of: AppWindow) async -> Bool
    /// A picture of a window, also while other windows cover it, with those of its own app that are a part of it, such as
    /// its sheets. `closely`: in as much detail as Claude's screenshots have. Otherwise about a pixel for each point.
    var picture: (_ window: AppWindow, _ parts: [AppWindow], _ closely: Bool) async throws -> CGImage

    static let nothing = WindowSource(windows: { throw CaptureError.notPermitted }, order: { [] }, isRunning: { _ in false },
                                      isHidden: { _ in false }, isMinimized: { _ in false }, isSheet: { _, _ in false },
                                      picture: { _, _, _ in throw CaptureError.notPermitted })

    static func live(_ capturer: ScreenCapturer) -> WindowSource {
        let windows = LiveWindows(capturer: capturer)
        return WindowSource(windows: { try await windows.all() },
                            order: { AppLookup.current.windowsInFront().map(\.windowID) },
                            isRunning: { watched in
                                guard let app = NSRunningApplication(processIdentifier: watched.processID), !app.isTerminated else { return false }
                                // Its number may have gone to another app since.
                                return app.bundleIdentifier == watched.bundleID
                            },
                            isHidden: { NSRunningApplication(processIdentifier: $0)?.isHidden ?? false },
                            isMinimized: { await LiveWindows.isMinimized($0) },
                            isSheet: { await windows.isSheet($0, of: $1) },
                            picture: { try await windows.picture(of: $0, with: $1, closely: $2) })
    }
}

/// Finds the window to watch, and looks at what is watched. Off-limits apps and Wingsuit's own windows are never
/// in a picture, and no picture is ever kept.
@MainActor
final class PlaceLooker {
    var source: WindowSource
    private let capturer: ScreenCapturer
    /// How often the user has gone to another Space, so far.
    private(set) var space = 0
    private var spaceWatch: NSObjectProtocol?
    /// A clock that only goes forward, and how long a window has to be gone from the screen before that means anything.
    var steady: () -> Double = WaitingCenter.steadyNow
    var untilSure = WindowTrail.untilSure

    /// What is known of a watched window, from one look to the next, by its number.
    private struct Known {
        var trail = WindowTrail()
        /// While it isn't showing: how it looked in the first picture macOS gave of it since.
        var asLeft: Glimpse?
        /// macOS gave none. It isn't asked again until the window shows.
        var hasNoPicture = false
    }
    private var known: [UInt32: Known] = [:]

    init(capturer: ScreenCapturer) {
        self.capturer = capturer
        source = SafeMode.isOn || AppPaths.testRoot != nil ? .nothing : .live(capturer)
        guard !SafeMode.isOn, AppPaths.testRoot == nil else { return }
        spaceWatch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                       object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        }
    }

    /// The user went to another Space, or an app went in or out of full screen. Called by macOS, and by the self-test.
    func spaceChanged() {
        space += 1
    }

    // MARK: Off limits

    /// The apps that are in no picture taken now.
    private var offLimits: Set<String> { Set(capturer.offLimitsApps()) }

    /// Whether a picture may still go to Claude that was taken while `apps` were off limits: not one of a window whose app
    /// is by now, nor one of everything on a display, which may show an app that is by now.
    func maySend(_ place: WatchedPlace, takenWithout apps: Set<String>) -> Bool {
        switch place {
        case .window(let window): return !OffLimits.contains(capturer.offLimitsApps(), window.bundleID)
        case .screen: return offLimits.isSubset(of: apps)
        }
    }

    // MARK: Finding the window

    struct Chosen {
        var window: WatchedWindow
        /// How it looks now, closely. It is compared by how a small picture looked just before.
        var picture: PlacePicture
        /// How many other windows of the app are on the screen.
        var others: Int
    }

    enum Problem: Error, Equatable {
        case notOpen
        case offLimits(app: String)
        case noWindow(app: String)
        case cannotSee(app: String, WatchTrouble)
        case notAllowed
    }

    /// The window of an app that is to be watched: `titled`, or its front one.
    func choose(app requested: String, titled title: String?) async -> Result<Chosen, Problem> {
        let windows: [AppWindow]
        do {
            windows = try await source.windows()
        } catch {
            return .failure(Self.problem(error, app: requested))
        }
        let lookup = AppLookup.current
        let me = ProcessInfo.processInfo.processIdentifier
        let others = windows.filter { $0.facts.processID != me && $0.facts.bundleID != Bundle.main.bundleIdentifier }
        // By the names macOS shows first; only then by every name an app goes by, which takes a little longer to find out.
        var apps = lookup.runningApps().map { (bundleID: $0.bundleID, names: [$0.name]) }
        for window in others {
            guard let bundleID = window.facts.bundleID, !apps.contains(where: { $0.bundleID == bundleID }) else { continue }
            apps.append((bundleID, [window.facts.appName]))
        }
        guard let bundleID = WindowChoice.app(named: requested, among: apps)
            ?? WindowChoice.app(named: requested, among: apps.map { ($0.bundleID, $0.names + lookup.namesOf($0.bundleID)) }) else { return .failure(.notOpen) }
        let own = others.filter { $0.facts.bundleID == bundleID }
        let name = apps.first { $0.bundleID == bundleID }?.names.first { !$0.isEmpty } ?? requested
        guard !OffLimits.contains(capturer.offLimitsApps(), bundleID) else { return .failure(.offLimits(app: name)) }

        guard let window = WindowChoice.window(titled: title, in: own, order: source.order()) else { return .failure(.noWindow(app: name)) }
        if !window.isThere {
            if source.isHidden(window.facts.processID) { return .failure(.cannotSee(app: name, .appHidden)) }
            if await source.isMinimized(window) { return .failure(.cannotSee(app: name, .minimized)) }
        }
        let watched = WatchedWindow(windowID: window.id, processID: window.facts.processID, bundleID: bundleID, appName: name, title: window.title)
        // From now on, it is compared with pictures as small as this one: the very same window, made smaller in another way,
        // looks changed. It comes first, so that what changes between the two is noticed.
        let glance = await look(at: .window(watched), closely: false)
        guard case .seen(let small) = glance else { return .failure(Self.problem(glance, app: name)) }
        let look = await look(at: .window(watched), closely: true)
        guard case .seen(var picture) = look else { return .failure(Self.problem(look, app: name)) }
        picture.glimpse = small.glimpse
        return .success(Chosen(window: watched, picture: picture, others: WindowChoice.others(than: window, in: own)))
    }

    private static func problem(_ error: Error, app: String) -> Problem {
        if case CaptureError.notPermitted = error { return .notAllowed }
        return .cannotSee(app: app, .noPicture)
    }

    private static func problem(_ look: PlaceLook, app: String) -> Problem {
        switch look {
        case .cannotSee(let trouble): return .cannotSee(app: app, trouble)
        case .unsure: return .cannotSee(app: app, .notShowing)
        case .gone(.offLimits): return .offLimits(app: app)
        case .gone: return .noWindow(app: app)
        case .notAllowed: return .notAllowed
        case .failed, .seen: return .cannotSee(app: app, .noPicture)
        }
    }

    // MARK: Looking

    /// How a window or a display looks now, or why that can't be told. `closely`: in as much detail as Claude's screenshots have.
    func look(at place: WatchedPlace, closely: Bool) async -> PlaceLook {
        switch place {
        case .screen(let display): return await look(atDisplay: display)
        case .window(let window): return await look(atWindow: window, closely: closely)
        }
    }

    /// Everything on a display, the way Claude sees it: without Wingsuit's own windows and the off-limits apps.
    private func look(atDisplay display: CGDirectDisplayID) async -> PlaceLook {
        guard Displays.screen(display) != nil else { return .cannotSee(.displayGone) }
        // Before the picture is taken: one that is put off limits meanwhile may still be in it.
        let offLimits = offLimits
        do {
            let shot = try await capturer.capture(displayID: display, showsPointer: false)
            // It was unplugged just now, so this is of another one.
            guard shot.displayID == display else { return .cannotSee(.displayGone) }
            return .seen(PlacePicture(image: shot.image, size: Displays.bounds(display).size, offLimits: offLimits))
        } catch CaptureError.notPermitted {
            return .notAllowed
        } catch {
            return .failed
        }
    }

    private func look(atWindow watched: WatchedWindow, closely: Bool) async -> PlaceLook {
        // The user may have put it off limits since.
        guard !OffLimits.contains(capturer.offLimitsApps(), watched.bundleID) else { return .gone(.offLimits) }
        // Before the windows are listed, which takes a moment: the user may go to another Space meanwhile, and then nobody
        // knows on which of the two it was seen.
        let spaceBefore = space
        do {
            let windows = try await source.windows()
            // By all three: after the Mac was restarted, a number alone may stand for something else.
            guard let window = windows.first(where: { window in
                window.id == watched.windowID && window.facts.processID == watched.processID && window.facts.bundleID == watched.bundleID
            }) else {
                guard source.isRunning(watched) else { return .gone(.appQuit) }
                return missed(watched.windowID, isListed: false) == .closed ? .gone(.windowClosed) : .unsure
            }
            if window.isThere {
                known[window.id] = Known(trail: known[window.id]?.trail ?? WindowTrail())
                known[window.id]?.trail.seen(space: space == spaceBefore ? space : nil)
            } else if let look = await lookForMissing(window) {
                return look
            }
            let picture = PlacePicture(image: try await source.picture(window, await parts(of: window, in: windows), closely),
                                       size: window.facts.frame.size, title: window.title)
            // Nothing but one colour: macOS had nothing to show of it.
            return picture.glimpse.isBlank ? .failed : .seen(picture)
        } catch CaptureError.notPermitted {
            return .notAllowed
        } catch {
            return .failed
        }
    }

    /// Why a window isn't on the screen, if it can't be watched there; nil if it is on another Space, where it can.
    private func lookForMissing(_ window: AppWindow) async -> PlaceLook? {
        if source.isHidden(window.facts.processID) {
            known[window.id]?.trail.isExplained()
            return .cannotSee(.appHidden)
        }
        if await source.isMinimized(window) {
            known[window.id]?.trail.isExplained()
            return .cannotSee(.minimized)
        }
        switch missed(window.id, isListed: true) {
        case .elsewhere: return nil
        case .unsure: return .unsure
        case .closed: return .gone(.windowClosed)
        case .notShowing: return await goesOnChanging(window) ? nil : .cannotSee(.notShowing)
        }
    }

    private func missed(_ window: UInt32, isListed: Bool) -> WindowTrail.Whereabouts {
        known[window, default: Known()].trail.missed(isListed: isListed, space: space, at: steady(), untilSure: untilSure)
    }

    /// Whether a window that isn't showing is still drawn: then it is somewhere all the same, as on another Space that the
    /// user has put it on by hand. A closed one, or a tab behind another, stays as it was, if macOS has a picture of it at all.
    private func goesOnChanging(_ window: AppWindow) async -> Bool {
        guard known[window.id]?.hasNoPicture == false else { return false }
        guard let image = try? await source.picture(window, [], false) else {
            known[window.id]?.hasNoPicture = true
            return false
        }
        // Without its title, which changes for a tab behind another one too.
        let now = Glimpse(signature: ScreenSignature(image), size: window.facts.frame.size)
        guard !now.isBlank else {
            known[window.id]?.hasNoPicture = true
            return false
        }
        guard let before = known[window.id]?.asLeft else {
            known[window.id]?.asLeft = now
            return false
        }
        guard now.change(since: before) == .news else { return false }
        known[window.id]?.trail.isStillDrawn()
        known[window.id]?.asLeft = nil
        return true
    }

    /// The app's own windows that are a part of what the user sees in this one: its sheets, dialogs and panels.
    private func parts(of window: AppWindow, in windows: [AppWindow]) async -> [AppWindow] {
        var parts: [AppWindow] = []
        for other in WindowChoice.inFront(of: window, in: windows, order: source.order()) {
            var isPart = WindowChoice.isPart(other, of: window)
            if !isPart { isPart = await source.isSheet(other, window) }
            if isPart { parts.append(other) }
        }
        return parts
    }

    /// A window is no longer watched.
    func forget(_ window: WatchedWindow) {
        known[window.windowID] = nil
    }
}

// MARK: - The user's windows

/// The real windows and pictures of them.
@MainActor
private final class LiveWindows {
    private let capturer: ScreenCapturer
    /// As of the last look: what a picture is taken with.
    private var content: SCShareableContent?
    /// Whether windows in front of a watched one are sheets of it, by their number: that doesn't change.
    private var sheets: [UInt32: Bool] = [:]

    init(capturer: ScreenCapturer) {
        self.capturer = capturer
    }

    func all() async throws -> [AppWindow] {
        let content = try await inTime { try await self.capturer.shareableContent() }
        self.content = content
        return content.windows.map { window in
            AppWindow(facts: WindowFacts(windowID: window.windowID, bundleID: window.owningApplication?.bundleIdentifier,
                                         appName: window.owningApplication?.applicationName ?? "",
                                         processID: window.owningApplication?.processID ?? 0,
                                         frame: window.frame, layer: window.windowLayer, isOnScreen: window.isOnScreen),
                      title: window.title ?? "", isActive: window.isActive)
        }
    }

    /// The most a picture is that is only compared on the Mac: about a pixel for each point of a usual window.
    private static let smallPicture = CGSize(width: 960, height: 600)

    func picture(of window: AppWindow, with parts: [AppWindow], closely: Bool) async throws -> CGImage {
        guard let content, let target = content.windows.first(where: { $0.windowID == window.id }) else {
            throw CaptureError.failed("The window is gone.")
        }
        let configuration = SCStreamConfiguration()
        let frame = target.frame
        let filter: SCContentFilter
        if !parts.isEmpty, let display = content.displays.first(where: { $0.frame.contains(frame) }) {
            // With a sheet or a dialog of its own over it: these windows as they are on the display, and nothing else.
            let numbers = Set(parts.map(\.id) + [window.id])
            filter = SCContentFilter(display: display, including: content.windows.filter { numbers.contains($0.windowID) })
            configuration.sourceRect = frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            configuration.backgroundColor = .white
        } else {
            // The window by itself, wherever it is and whatever covers it.
            filter = SCContentFilter(desktopIndependentWindow: target)
            configuration.ignoreShadowsSingleWindow = true
            configuration.ignoreGlobalClipSingleWindow = true
        }
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let width = max(Int((frame.width * scale).rounded()), 1)
        let height = max(Int((frame.height * scale).rounded()), 1)
        if closely {
            let size = ImageSizing.screenshotSize(width: width, height: height)
            configuration.width = size.width
            configuration.height = size.height
        } else {
            let factor = min(Self.smallPicture.width / CGFloat(width), Self.smallPicture.height / CGFloat(height), 1)
            configuration.width = max(Int((CGFloat(width) * factor).rounded()), 1)
            configuration.height = max(Int((CGFloat(height) * factor).rounded()), 1)
        }
        configuration.scalesToFit = true
        configuration.showsCursor = false
        // What shines through a window would change with whatever is behind it.
        configuration.shouldBeOpaque = true
        configuration.colorSpaceName = CGColorSpace.sRGB
        do {
            return try await inTime { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) }
        } catch let error as CaptureError {
            throw error
        } catch {
            if !ScreenCapturer.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }
    }

    /// Does something macOS normally does in a fraction of a second, and stops waiting for it after a while.
    private func inTime<Value>(_ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        let answer = FirstAnswer<Value>()
        let limit = capturer.timeLimit
        return try await withCheckedThrowingContinuation { continuation in
            answer.continuation = continuation
            Task { @MainActor in
                do {
                    answer.give(.success(try await work()))
                } catch {
                    answer.give(.failure(error))
                }
            }
            Task { @MainActor in
                await snooze(limit)
                answer.give(.failure(CaptureError.failed("macOS did not deliver a picture in time.")))
            }
        }
    }

    @MainActor
    private final class FirstAnswer<Value> {
        var continuation: CheckedContinuation<Value, Error>?

        func give(_ result: Result<Value, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    // MARK: What only Accessibility knows
    //
    // It needs that permission, which Wingsuit has once it is set up; nothing here asks for it. Apps are asked on another
    // thread: one that doesn't answer must not hold Wingsuit up.

    /// Whether a window that isn't on the screen is minimized.
    static func isMinimized(_ window: AppWindow) async -> Bool {
        let processID = window.facts.processID
        return await onAnotherThread { minimizedWindows(of: processID) }
            .contains { WindowChoice.isSame(window, title: $0.title, size: $0.size) }
    }

    /// Whether a window is a sheet of another one that it lies over.
    func isSheet(_ window: AppWindow, of parent: AppWindow) async -> Bool {
        if let known = sheets[window.id] { return known }
        let frame = parent.facts.frame
        let processID = parent.facts.processID
        guard let found = await Self.onAnotherThread({ Self.sheets(ofWindowAt: frame, in: processID) }) else { return false }
        let isSheet = found.contains { Self.isNear($0, window.facts.frame) }
        sheets[window.id] = isSheet
        return isSheet
    }

    nonisolated private static func isNear(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) < 2 && abs(first.minY - second.minY) < 2 && abs(first.width - second.width) < 2
            && abs(first.height - second.height) < 2
    }

    nonisolated private static func onAnotherThread<Answer: Sendable>(_ question: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: question()) }
        }
    }

    nonisolated private static func minimizedWindows(of processID: pid_t) -> [(title: String, size: CGSize)] {
        var found: [(title: String, size: CGSize)] = []
        for window in windows(of: processID) ?? [] {
            var minimized: CFTypeRef?
            switch AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) {
            case .success: break
            case .cannotComplete: return found    // it doesn't answer: no use in asking about the others
            default: continue
            }
            guard (minimized as? Bool) == true else { continue }
            found.append((title(of: window), frame(of: window)?.size ?? .zero))
        }
        return found
    }

    /// Where the sheets of the window at a place are on the screen. Nil if that can't be told now.
    nonisolated private static func sheets(ofWindowAt place: CGRect, in processID: pid_t) -> [CGRect]? {
        for window in windows(of: processID) ?? [] {
            guard let frame = frame(of: window) else { return nil }
            guard isNear(frame, place) else { continue }
            guard let children = attribute(kAXChildrenAttribute, of: window) as? [AXUIElement] else { return nil }
            return sheets(among: children)
        }
        return nil
    }

    nonisolated private static func sheets(among children: [AXUIElement]) -> [CGRect]? {
        var found: [CGRect] = []
        for child in children.prefix(60) {
            AXUIElementSetMessagingTimeout(child, 0.5)
            var role: CFTypeRef?
            switch AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role) {
            case .cannotComplete: return nil    // it doesn't answer: no use in asking about the others
            case .success where role as? String == kAXSheetRole: if let frame = frame(of: child) { found.append(frame) }
            default: continue
            }
        }
        return found
    }

    /// An app's windows; nil if it doesn't answer, or Wingsuit may not ask.
    nonisolated private static func windows(of processID: pid_t) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let windows = attribute(kAXWindowsAttribute, of: app) as? [AXUIElement] else { return nil }
        return windows.prefix(40).map { window in
            AXUIElementSetMessagingTimeout(window, 0.5)
            return window
        }
    }

    nonisolated private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    nonisolated private static func title(of window: AXUIElement) -> String {
        attribute(kAXTitleAttribute, of: window) as? String ?? ""
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = attribute(kAXSizeAttribute, of: element), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin)
        AXValueGetValue(extent as! AXValue, .cgSize, &frame.size)
        return frame
    }
}
