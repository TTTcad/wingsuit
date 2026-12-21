import AppKit
import ScreenCaptureKit

/// One picture of a display, with the information needed to turn a pixel in
/// it back into a point on the screen.
struct Screenshot {
    let image: CGImage
    let mapping: ScreenMapping
    let displayID: CGDirectDisplayID

    /// A whole conversation has to fit into one request to Claude, pictures
    /// included, so a very busy screen is saved with a little less detail.
    static let comfortableSize = 260_000

    func jpegData() -> Data? {
        var smallest: Data?
        for quality in [0.72, 0.58, 0.44, 0.32] {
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
    /// Window numbers of this app's own floating bar and overlay. They are left
    /// out of every screenshot so Claude sees the screen the way the user's apps look.
    var excludedWindowNumbers: () -> [Int] = { [] }

    static var hasPermission: Bool { !SafeMode.isOn && CGPreflightScreenCaptureAccess() }

    /// How long macOS gets to deliver a picture. It normally takes a fraction of
    /// a second. Should it ever not answer, the next request must not wait for it.
    var timeLimit = 10.0

    /// Used instead of the screen in the self-test's safe mode, and nowhere else.
    var pictureForTesting: CGImage?
    /// How long that picture takes, in seconds.
    var delayForTesting = 0.0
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
            guard let picture = pictureForTesting else { throw CaptureError.notPermitted }
            return Self.screenshot(picture, of: wanted)
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !Self.hasPermission { throw CaptureError.notPermitted }
            throw CaptureError.failed(error.localizedDescription)
        }

        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == wanted })
            ?? content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }

        // A window that has never been on screen can have a number that is not one.
        let excludedIDs = Set(excludedWindowNumbers().compactMap { CGWindowID(exactly: $0) })
        let excluded = content.windows.filter { excludedIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)

        let bounds = Displays.bounds(display.displayID)
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let pixelWidth = max(Int((bounds.width * scale).rounded()), 1)
        let pixelHeight = max(Int((bounds.height * scale).rounded()), 1)
        let target = ImageSizing.modelSize(width: pixelWidth, height: pixelHeight)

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

        return Self.screenshot(image, of: display.displayID)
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
