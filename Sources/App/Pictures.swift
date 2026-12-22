#if DEBUG
import Accelerate
import AppKit
import SwiftUI

/// Draws the pictures of the README, which are in docs/images: Wingsuit's own interface, on a made-up screen, with
/// made-up things to do. Run it again when the interface has changed, and they are up to date:
///
///     ./Scripts/pictures.sh
///
/// which builds the app and runs it as `Wingsuit --pictures <folder> [--only hero,demo]`. Only debug builds can.
///
/// As with `--snapshot`, nothing appears on screen meanwhile: the windows involved can't be seen, and their contents go
/// straight into the pictures. It all happens in safe mode, away from the real app's settings and files. The same code
/// makes the same pictures each time, so that only what has really changed shows up as a change.
@MainActor
enum Pictures {
    /// The pictures, by the names of their files.
    private static let all: [(name: String, draw: @MainActor (Studio) -> Void)] = [
        ("icon", drawIcon), ("hero", drawHero), ("demo", drawDemo), ("voice", drawVoice), ("instant", drawInstant), ("beside", drawBeside),
        ("folders", drawFolders), ("talk", drawTalking), ("tell", drawTelling), ("cursor", drawCursor), ("asks", drawQuestion), ("teach", drawTeaching),
        ("steps", drawSteps), ("area", drawArea), ("fullscreen", drawFullScreen), ("memory", drawMemory), ("yours", drawLooks),
    ]

    /// The shortcut in them, whatever this Mac's own is: the first one Wingsuit tries. Most people get that one, as macOS
    /// uses it only where there are several keyboards to switch between. The README names it too, and the self-test
    /// checks that it does.
    static var shortcut: HotKeyChoice { .firstAvailable(systemShortcuts: []) }

    /// Returns false if any of them couldn't be drawn.
    static func render(into directory: String, only: Set<String>? = nil) -> Bool {
        SafeMode.isOn = true
        SafeMode.leavesKeyboardAlone = true
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("wingsuit-pictures-\(getpid())", isDirectory: true)
        AppPaths.testRoot = scratch
        let suite = scratch.appendingPathComponent("settings").path
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            Studio.say("Couldn’t make a folder: \(error.localizedDescription)")
            return false
        }
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: scratch)
        }
        defaults.set(shortcut.id, forKey: "hotKey")
        if (NSScreen.screens.map(\.backingScaleFactor).max() ?? 1) < 2 {
            Studio.say("This Mac has no Retina display, so words in the pictures won’t be sharp. Make them on one that has.")
        }

        let studio = Studio(folder: folder, defaults: defaults)
        for name in (only ?? []).subtracting(all.map(\.name)).sorted() {
            studio.failed(name, "there is no such picture; there are " + all.map(\.name).joined(separator: ", "))
        }
        for picture in all where only?.contains(picture.name) ?? true { picture.draw(studio) }
        return studio.failures == 0
    }

    /// The app's icon, for the top of the page.
    private static func drawIcon(_ studio: Studio) {
        guard let file = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: file) else {
            return studio.failed("icon", "the app has no icon; build it with Scripts/build.sh")
        }
        let stage = Stage(CGSize(width: 128, height: 128))
        var whole = NSRect(x: 0, y: 0, width: 256, height: 256)
        guard let image = icon.cgImage(forProposedRect: &whole, context: nil, hints: nil) else { return studio.failed("icon", "it can’t be read") }
        // Without most of the empty room around it that icons have, but with all of its shadow, which reaches further down.
        stage.draw(image, in: CGRect(x: -10, y: -12, width: 148, height: 148))
        studio.keep(stage, as: "icon")
    }
}

/// Where the pictures are made and kept.
@MainActor
final class Studio {
    let folder: URL
    let defaults: UserDefaults
    private(set) var failures = 0

    init(folder: URL, defaults: UserDefaults) {
        self.folder = folder
        self.defaults = defaults
    }

    static func say(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    func failed(_ name: String, _ why: String) {
        failures += 1
        Self.say("\(name): \(why)")
    }

    func keep(_ stage: Stage, as name: String) {
        guard let image = stage.image, !stage.lacksSomething else { return failed(name, "part of it couldn’t be drawn") }
        keep(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), as: "\(name).png", image.width, image.height)
    }

    /// How big the files may get, so that the page loads quickly.
    private static let most = ["png": 500, "gif": 4000]

    func keep(_ data: Data?, as file: String, _ width: Int, _ height: Int) {
        guard let data else { return failed(file, "it couldn’t be turned into a file") }
        if let most = Self.most[(file as NSString).pathExtension], data.count > most * 1024 {
            failed(file, "\(data.count / 1024) KB is more than the \(most) KB it may have")
        }
        do {
            try data.write(to: folder.appendingPathComponent(file))
            Self.say("\(file): \(width) × \(height), \((data.count + 512) / 1024) KB")
        } catch {
            failed(file, error.localizedDescription)
        }
    }

    // MARK: The app's own views, as pictures

    /// Lets SwiftUI lay out and draw.
    static func settle(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// What a view in a window looks like, two pixels a point.
    static func picture(of view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * 2).rounded()), pixelsHigh: Int((size.height * 2).rounded()),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB) else { return nil }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }

    /// One of the app's views, on its own, in a window nobody sees. `size` nil: as big as the view would like to be.
    func picture<Content: View>(_ content: Content, size: CGSize? = nil, at seconds: Double = 0, isDark: Bool = true, settling: Double = 0.4) -> CGImage? {
        let hosting = NSHostingView(rootView: content.environment(\.heldTime, Date(timeIntervalSinceReferenceDate: seconds)))
        let window = Self.hiddenWindow(size ?? hosting.fittingSize)
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        Self.settle(settling)
        return Self.picture(of: hosting)
    }

    /// A window nobody sees, far off the screen: views notice the Mac's pointer over them even where they can't be seen,
    /// and a button it happens to be on would look different.
    static func hiddenWindow(_ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: .borderless, backing: .buffered,
                              defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        return window
    }

    /// A view of the scenery, which is nothing but shapes and words: SwiftUI draws those by itself, into a bitmap of ours,
    /// so that they are the same each time.
    func scenery<Content: View>(_ content: Content, isDark: Bool) -> CGImage? {
        var picture: CGImage?
        ImageRenderer(content: content.environment(\.colorScheme, isDark ? .dark : .light)).render(rasterizationScale: 2) { size, draw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: Int((size.width * 2).rounded()), height: Int((size.height * 2).rounded()), bitsPerComponent: 8,
                                          bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.scaleBy(x: 2, y: 2)
            draw(context)
            picture = context.makeImage()
        }
        return picture
    }
}

/// The chat itself, in whatever state it is put.
@MainActor
final class PicturedChat {
    /// The clock its moving parts go by.
    private final class Clock: ObservableObject {
        @Published var time = Date(timeIntervalSinceReferenceDate: 0)
    }
    private struct Timed<Content: View>: View {
        @ObservedObject var clock: Clock
        let content: Content
        var body: some View { content.environment(\.heldTime, clock.time) }
    }

    let app: AppState
    private let clock = Clock()
    /// Not its usual panel, which has its place on the screen: one with room for the tallest chat there is, which it sits at
    /// the bottom of. What shows through the chat is drawn by the stage; macOS doesn't put it in pictures.
    private let window: NSWindow

    init(_ studio: Studio, size: ChatSize = .standard, accent: AccentColor = .standard) {
        app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.setAccent(accent)
        app.setChatSize(size)
        window = Studio.hiddenWindow(CGSize(width: app.chatWidth, height: 800))
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: Timed(clock: clock, content: PanelRootView(app: app, setup: app.setup, menus: MenuActions())))
        window.orderFrontRegardless()
    }

    /// `seconds`: the moment its moving parts are at. `settling`: how long SwiftUI gets to show what has changed.
    func picture(at seconds: Double = 0, settling: Double = 0.45) -> CGImage? {
        let time = Date(timeIntervalSinceReferenceDate: seconds)
        if clock.time != time { clock.time = time }
        Studio.settle(settling)
        return window.contentView.flatMap(Studio.picture)?.withoutEmptyRowsOnTop
    }

    func close() {
        window.orderOut(nil)
    }
}

private extension CGImage {
    /// From the first row with something in it, in whole points of two pixels.
    var withoutEmptyRowsOnTop: CGImage? {
        guard let data = dataProvider?.data, let bytes = CFDataGetBytePtr(data), bitsPerPixel == 32 else { return nil }
        let opacity = alphaInfo == .premultipliedFirst || alphaInfo == .first ? 0 : 3
        // Its middle column: the corners are round.
        guard let top = (0..<height).first(where: { bytes[$0 * bytesPerRow + width / 2 * 4 + opacity] > 0 }) else { return nil }
        return cropping(to: CGRect(x: 0, y: top / 2 * 2, width: width, height: height - top / 2 * 2))
    }
}

/// What the label beside Claude's cursor says in a picture, and how many times larger than on a screen.
struct CursorWords: Equatable {
    var text: String
    var size: Double

    /// Its top left corner, for a place of the cursor's tip: where the app puts it, but as many times as far away as the
    /// cursor is larger.
    @MainActor
    func corner(beside tip: CGPoint, cursor enlarged: Double, on screen: CGSize) -> CGPoint {
        let times = CGFloat(enlarged), own = LabelPicture.of(text, accent: .standard, scale: CGFloat(size), pixels: 2)?.size ?? .zero
        let place = LabelPlace.frame(tip: CGPoint(x: tip.x / times, y: tip.y / times), size: CGSize(width: own.width / times, height: own.height / times),
                                     display: CGSize(width: screen.width / times, height: screen.height / times))
        return CGPoint(x: place.minX * times, y: place.minY * times)
    }
}

/// A picture in the making: a made-up screen, measured in points from its top left.
@MainActor
final class Stage {
    let size: CGSize
    let scale: CGFloat
    /// Something that was to be drawn wasn't there.
    private(set) var lacksSomething = false
    private let context: CGContext

    init(_ size: CGSize, scale: CGFloat = 2) {
        self.size = size
        self.scale = scale
        // Sizes and formats are ours: this can't fail but for want of memory.
        context = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
    }

    /// Everything drawn so far.
    var image: CGImage? { context.makeImage() }

    /// The same, as bytes: red, green, blue and opacity for each pixel, row by row from the top.
    var pixels: [UInt32] {
        guard let data = context.data else { return [] }
        let width = context.width, rowBytes = context.bytesPerRow
        var pixels: [UInt32] = []
        pixels.reserveCapacity(width * context.height)
        for row in 0..<context.height {
            let start = (data + row * rowBytes).assumingMemoryBound(to: UInt32.self)
            pixels.append(contentsOf: UnsafeBufferPointer(start: start, count: width))
        }
        return pixels
    }

    /// A place on the stage, as Core Graphics counts: from the bottom.
    private func place(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// A picture made for two pixels a point, at its own size, with its top left at a place.
    func draw(_ image: CGImage?, at corner: CGPoint) {
        draw(image, in: frame(of: image, at: corner))
    }

    func draw(_ image: CGImage?, in frame: CGRect, opacity: Double = 1) {
        guard let image else { return lacksSomething = true }
        guard opacity > 0 else { return }
        context.saveGState()
        context.setAlpha(opacity)
        context.draw(image, in: place(frame))
        context.restoreGState()
    }

    /// Another stage of the same size, to the right of a line from `top` to `bottom`: how far along the upper and the lower edge.
    func draw(_ other: Stage, rightOf top: CGFloat, _ bottom: CGFloat) {
        guard let image = other.image, !other.lacksSomething else { return lacksSomething = true }
        context.saveGState()
        context.addLines(between: [CGPoint(x: size.width * bottom, y: 0), CGPoint(x: size.width * top, y: size.height),
                                   CGPoint(x: size.width, y: size.height), CGPoint(x: size.width, y: 0)])
        context.clip()
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }

    private func frame(of image: CGImage?, at corner: CGPoint) -> CGRect {
        CGRect(x: corner.x, y: corner.y, width: CGFloat(image?.width ?? 0) / 2, height: CGFloat(image?.height ?? 0) / 2)
    }

    // MARK: Windows

    /// A window, with the shadow windows have.
    func window(_ image: CGImage?, at corner: CGPoint) {
        let frame = frame(of: image, at: corner)
        shadow(under: frame, radius: ExampleWindowMetrics.radius, strength: 0.42)
        draw(image, in: frame)
    }

    /// The chat: a shadow, the scene behind it seen through frosted glass, and the chat's own picture on it.
    func chat(_ image: CGImage?, at corner: CGPoint) {
        let frame = frame(of: image, at: corner)
        // All of it has to be seen.
        guard let behind = self.image, let frosted = Self.frosted(behind), CGRect(origin: .zero, size: size).contains(frame) else {
            return lacksSomething = true
        }
        shadow(under: frame, radius: PanelMetrics.cornerRadius, strength: 0.5)
        context.saveGState()
        context.addPath(outline(of: frame, radius: PanelMetrics.cornerRadius))
        context.clip()
        context.draw(frosted, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
        draw(image, in: frame)
    }

    /// The outline of a window, or of the chat, on the stage. Their corners aren't plain quarters of a circle: macOS lets
    /// them begin sooner, and more gently.
    private func outline(of frame: CGRect, radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: place(frame)).cgPath
    }

    private func shadow(under frame: CGRect, radius: CGFloat, strength: Double) {
        // What casts it is far off the stage, and only the shadow falls on it. A black shape in the window's own place would
        // look out from under the window wherever the edge is soft, as dark specks around the corners.
        let away = size.width + frame.width
        context.saveGState()
        // A wide one below it, and a thin one all around.
        for (drop, blur, opacity) in [(13.0, 34.0, strength), (0, 3, strength * 0.55)] {
            context.setShadow(offset: CGSize(width: away * scale, height: -drop * scale), blur: blur * scale, color: CGColor(gray: 0, alpha: opacity))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(outline(of: frame.offsetBy(dx: -away, dy: 0), radius: radius))
            context.fillPath()
        }
        context.restoreGState()
    }

    /// What the material behind the chat makes of a scene: far out of focus, dark, and only a hint of its colours. As it
    /// was measured on a real screen, white behind it comes through as a third as light. The chat's own tint goes on top.
    private static func frosted(_ scene: CGImage) -> CGImage? {
        let shrink = 16
        let width = max(scene.width / shrink, 1), height = max(scene.height / shrink, 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let small = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = small.data else { return nil }
        small.interpolationQuality = .high
        small.draw(scene, in: CGRect(x: 0, y: 0, width: width, height: height))
        var from = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            var to = vImage_Buffer(data: buffer.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
            for _ in 0..<2 {
                vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, 7, 7, nil, vImage_Flags(kvImageEdgeExtend))
                memcpy(data, buffer.baseAddress!, width * height * 4)
            }
        }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        for index in 0..<(width * height) {
            let channels = (0..<3).map { Double(pixels[index * 4 + $0]) / 255 }
            let light = 0.30 * channels[0] + 0.59 * channels[1] + 0.11 * channels[2]
            for channel in 0..<3 {
                let vivid = min(max(light + (channels[channel] - light) * 1.7, 0), 1)
                pixels[index * 4 + channel] = UInt8((0.12 + 0.235 * vivid) * 255)
            }
        }
        return small.makeImage()
    }

    // MARK: What Wingsuit draws on the screen

    /// Claude's cursor with its tip at a place, as big as `press` says while it presses. Pictures are looked at smaller than
    /// a screen, so it is drawn larger there: that many times its real `size`. Beside it goes the label, if there is one.
    func cursor(at tip: CGPoint, press: Double = 1, opacity: Double = 1, size enlarged: Double, label: CursorWords? = nil) {
        // Under the cursor, as in the app.
        if let label { words(label, at: label.corner(beside: tip, cursor: enlarged, on: size), opacity: opacity) }
        guard let picture = CursorPicture.of(.standard, scale: 2 * CGFloat(enlarged)) else { return lacksSomething = true }
        pointer(picture.image, picture.size, picture.hotSpot, at: tip, times: press * enlarged, opacity: opacity)
    }

    /// The label beside Claude's cursor, with its top left at a place.
    func words(_ label: CursorWords, at corner: CGPoint, opacity: Double = 1) {
        guard let picture = LabelPicture.of(label.text, accent: .standard, scale: CGFloat(label.size), pixels: scale) else { return lacksSomething = true }
        // On whole pixels, one of the picture's for each of the stage's: so its words are as sharp as they can be.
        draw(picture.image, in: CGRect(x: (corner.x * scale).rounded() / scale, y: (corner.y * scale).rounded() / scale,
                                       width: CGFloat(picture.image.width) / scale, height: CGFloat(picture.image.height) / scale), opacity: opacity)
    }

    /// The user's own pointer.
    func arrow(at tip: CGPoint, size enlarged: Double = 1) {
        guard let picture = ArrowPicture.system(scale: 2 * CGFloat(enlarged)) else { return lacksSomething = true }
        pointer(picture.image, picture.size, picture.hotSpot, at: tip, times: enlarged, opacity: 1)
    }

    private func pointer(_ image: CGImage, _ size: CGSize, _ hotSpot: CGPoint, at tip: CGPoint, times: Double, opacity: Double) {
        let times = CGFloat(times)
        draw(image, in: CGRect(x: tip.x - hotSpot.x * times, y: tip.y - hotSpot.y * times, width: size.width * times, height: size.height * times),
             opacity: opacity)
    }

    /// Cuts the picture's corners off, softly.
    func roundCorners(_ radius: CGFloat) {
        let whole = CGRect(origin: .zero, size: size)
        context.saveGState()
        context.setBlendMode(.clear)
        context.addRect(whole.insetBy(dx: -1, dy: -1))
        context.addPath(CGPath(roundedRect: whole, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath(using: .evenOdd)
        context.restoreGState()
    }
}
#endif
