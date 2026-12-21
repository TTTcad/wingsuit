import AppKit

/// A step Claude showed in "Show me how" mode, the way the checker is told about it.
struct WatchedStep: Equatable {
    /// What Claude said about the step.
    var instructions: String
    /// The labels of the circles, if there are any.
    var labels: [String]
    /// Where the circles are, in points from the top-left corner of the display.
    var spots: [CGPoint]
    /// The display the step is on.
    var displayID: CGDirectDisplayID
}

/// What the second Claude made of a step.
enum StepCheckAnswer: Equatable {
    case done
    case waiting
    case failed(String)
}

/// While a "Show me how" step is showing, notices when the user does something
/// that changes the screen. Once they have paused, it asks a second Claude
/// whether the step is done, so the next one can follow without Next Step.
///
/// It reacts to keys, clicks, drags and scrolling of any kind, in any app. A
/// screen that changes by itself, such as a video, is no reason to look, and
/// nothing is asked when what the user did left the screen as it was. What they
/// did may take a moment to show, such as an app that opens or a page that loads,
/// so the screen is looked at again a little later as well. Those later looks ask
/// only once something has appeared, such as a window, a dialog or a page, and not
/// for a blinking caret, a clock or a spinner. Nor do they count among the checks
/// a step gets, which something that keeps changing, such as a video, would use up.
@MainActor
final class StepWatcher {
    /// How long the user must have paused before the screen is looked at, in seconds.
    var settleSeconds = 1.0
    /// The least time from the end of one check to the start of the next.
    var secondsBetweenChecks = 2.0
    /// For one step. After that, Next Step is the way on.
    var maximumChecks = 12
    /// Checks in a row that may fail, or pictures in a row that cannot be taken, before watching stops.
    var maximumFailures = 2
    var pollInterval = 0.25
    /// When the screen is looked at again after the user's last input, in seconds.
    var laterLooks = [3.0, 8.0]

    /// Seconds since the user last pressed a key or a mouse button, dragged or scrolled.
    var secondsSinceInput: () -> Double = StepWatcher.secondsSinceUserInput
    var capture: (CGDirectDisplayID) async throws -> Screenshot = { _ in throw CaptureError.noDisplay }
    /// `before` is the screen when the step was shown, if a picture of it could be taken.
    var check: (_ step: WatchedStep, _ before: Screenshot?, _ now: Screenshot) async -> StepCheckAnswer = { _, _, _ in
        .failed("Nothing checks steps.")
    }
    /// True while checking has to wait: Claude is busy, the user is talking, the Mac is locked.
    var mustWait: () -> Bool = { false }
    var onDone: () -> Void = {}
    var onGaveUp: (GiveUp) -> Void = { _ in }
    /// Called whenever `isWatching` or `isChecking` changes.
    var onStateChanged: () -> Void = {}

    enum GiveUp: Equatable {
        case tooManyChecks
        case checksFail
    }

    private(set) var step: WatchedStep?
    private(set) var isChecking = false
    /// For the step being watched.
    private(set) var checksMade = 0
    /// How many pictures of the screen were taken to look at it. For the self-test.
    private(set) var timesLooked = 0
    var isWatching: Bool { step != nil }

    private var before: Screenshot?
    private var lastSeen: ScreenSignature?
    private var lastLookAt = Date.distantPast
    private var lastCheckEndedAt = Date.distantPast
    private var failures = 0
    /// Pictures of the screen in a row that could not be taken.
    private(set) var pictureFailures = 0
    /// A look is owed without new input: a check failed, or had to wait.
    private var lookAgain = false
    private var laterLookTimes: [Date] = []
    private var loop: Task<Void, Never>?
    /// Goes up whenever watching starts or stops, so an earlier loop knows it is over.
    private var serial = 0

    /// `shownAt` is when the step appeared, and `asShown` a picture of the screen then, if
    /// there is one. What the user did from then on counts, also before Claude had finished its turn.
    func watch(_ step: WatchedStep, shownAt: Date = Date(), asShown: Screenshot? = nil) {
        stop()
        serial += 1
        self.step = step
        lastLookAt = min(shownAt, Date())
        lastCheckEndedAt = .distantPast
        if let asShown {
            before = asShown
            lastSeen = ScreenSignature(asShown.image)
        }
        let current = serial
        loop = Task { [weak self] in await self?.run(serial: current) }
        Log.write("Watching for the step to be done")
        onStateChanged()
    }

    func stop() {
        serial += 1
        loop?.cancel()
        loop = nil
        let wasActive = step != nil || isChecking
        step = nil
        before = nil
        lastSeen = nil
        isChecking = false
        checksMade = 0
        failures = 0
        pictureFailures = 0
        lookAgain = false
        laterLookTimes = []
        if wasActive { onStateChanged() }
    }

    /// When the user last pressed a key or a mouse button, dragged or scrolled.
    private func lastInputAt() -> Date {
        Date().addingTimeInterval(-min(max(secondsSinceInput(), 0), 1e9))
    }

    private func isCurrent(_ current: Int) -> Bool {
        serial == current && !Task.isCancelled
    }

    private func run(serial current: Int) async {
        guard let step else { return }
        // The screen as the step was shown, unless there is a picture of it already. If the user
        // has done something since, a picture now could show the step done, and say nothing of
        // how it was before: then there is none, and the first look asks either way.
        if before == nil, lastInputAt() <= lastLookAt, let first = try? await capture(step.displayID), isCurrent(current),
           lastInputAt() <= lastLookAt {
            before = first
            lastSeen = ScreenSignature(first.image)
        }
        while isCurrent(current) {
            await snooze(pollInterval)
            guard isCurrent(current) else { return }
            let sinceInput = min(max(secondsSinceInput(), 0), 1e9)
            let inputAt = Date().addingTimeInterval(-sinceInput)
            let newInput = inputAt > lastLookAt    // the user has done something since the last look
            let laterLookDue = laterLookTimes.first.map { Date() >= $0 } ?? false
            guard newInput || lookAgain || laterLookDue,
                  sinceInput >= settleSeconds,    // and has paused
                  Date().timeIntervalSince(lastCheckEndedAt) >= secondsBetweenChecks,
                  NSEvent.pressedMouseButtons == 0,    // not in the middle of a drag
                  !mustWait() else { continue }
            // A later look and nothing else: the user has done nothing new since the last look.
            let laterLookOnly = !newInput && !lookAgain
            let lookedAt = Date()
            lastLookAt = lookedAt
            lookAgain = false
            if newInput {
                laterLookTimes = laterLooks.map { inputAt.addingTimeInterval($0) }.filter { $0 > lookedAt }.sorted()
            } else {
                laterLookTimes.removeAll { $0 <= lookedAt }
            }
            let now: Screenshot
            do {
                now = try await capture(step.displayID)
            } catch {
                guard isCurrent(current) else { return }
                // Like a check that failed: tried again a little later, and not for ever.
                Log.write("Step watch: no picture of the screen: \(String(describing: error))")
                pictureFailures += 1
                if pictureFailures >= maximumFailures {
                    stop()
                    onGaveUp(.checksFail)
                    return
                }
                lookAgain = true
                lastCheckEndedAt = Date()
                continue
            }
            guard isCurrent(current) else { return }
            pictureFailures = 0
            // Counted once the picture is there, along with what is made of it.
            timesLooked += 1
            let signature = ScreenSignature(now.image)
            if let lastSeen {
                // Nothing visible has happened since the screen was last asked about.
                if !signature.differs(from: lastSeen) { continue }
                // With nothing new done, only something that has appeared is a reason to ask.
                if laterLookOnly, !signature.differs(from: lastSeen, byAtLeast: ScreenSignature.appearedPixelsNeeded) {
                    continue
                }
            }
            // The user may have done more while the picture was taken: look again once they are done.
            guard !mustWait() else {
                lookAgain = true
                continue
            }

            isChecking = true
            if !laterLookOnly { checksMade += 1 }
            onStateChanged()
            let answer = await check(step, before, now)
            guard isCurrent(current) else { return }
            isChecking = false
            lastCheckEndedAt = Date()

            // Acted on before anyone hears of the check's end, so that nothing gets
            // ready for another check that will never come.
            switch answer {
            case .done:
                Log.write("Step check: done")
                stop()
                onDone()
                return
            case .waiting:
                Log.write("Step check: not done yet")
                lastSeen = signature
                failures = 0
            case .failed(let reason):
                Log.write("Step check failed: \(reason.prefix(300))")
                failures += 1
                if failures >= maximumFailures {
                    stop()
                    onGaveUp(.checksFail)
                    return
                }
                lookAgain = true    // the same screen is asked about again
            }
            if checksMade >= maximumChecks {
                Log.write("Stopped watching this step after \(checksMade) checks")
                stop()
                onGaveUp(.tooManyChecks)
                return
            }
            onStateChanged()
        }
    }

    /// Input of every kind that does something, wherever it went. Moving the
    /// pointer alone is left out: hovering changes the look of many things
    /// without the user doing anything.
    nonisolated static func secondsSinceUserInput() -> Double {
        let kinds: [CGEventType] = [
            .keyDown, .flagsChanged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 1e9
    }
}

extension ScreenSignature {
    init(_ image: CGImage) {
        let width = Self.width
        let height = Self.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        self.init(pixels: pixels)
    }
}

enum StepPictures {
    /// The screenshot with red rings where the circles were, the way the user saw it.
    static func withRings(_ shot: Screenshot, spots: [CGPoint], displayOrigin: CGPoint) -> Screenshot {
        guard !spots.isEmpty else { return shot }
        let image = shot.image
        let width = image.width
        let height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return shot
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = Double(width) / max(shot.mapping.displayWidth, 1)
        let radius = Double(HighlightGeometry.radius) * scale
        context.setStrokeColor(CGColor(srgbRed: 1, green: 0.16, blue: 0.16, alpha: 0.95))
        context.setLineWidth(CGFloat(max(3, 3 * scale)))
        for spot in spots {
            let point = shot.mapping.imagePoint(screenX: Double(spot.x + displayOrigin.x), screenY: Double(spot.y + displayOrigin.y))
            // Core Graphics counts from the bottom.
            let rect = CGRect(x: point.x - radius, y: Double(height) - point.y - radius, width: radius * 2, height: radius * 2)
            context.strokeEllipse(in: rect)
        }
        guard let drawn = context.makeImage() else { return shot }
        return Screenshot(image: drawn, mapping: shot.mapping, displayID: shot.displayID)
    }
}

/// A second Claude Code that answers one question at a time: has the step been
/// done? A fresh one answers each time, so nothing piles up in it, and the next
/// one is started ahead of time, so the answer comes quickly.
@MainActor
final class StepChecker {
    static let timeLimit = 45.0

    /// Where Claude Code is, or nil if it is not installed.
    var cliPath: () -> String? = { nil }
    /// The model the user chose, used should the quick one not be offered.
    var chosenModel: () -> String = { AutoModels.fallback.full }

    private(set) var model = ClaudeLaunch.checkerModel
    private var spare: ClaudeSession?
    private var spareModel = ""
    private var active: ClaudeSession?
    private var answer: CheckedContinuation<StepCheckAnswer, Never>?
    private var reply = ""
    private var serial = 0

    /// Starts the next checker, so it is ready when it is needed.
    func prepare() {
        if spare != nil, spareModel != model { dropSpare() }
        guard spare == nil else { return }
        spare = launch()
        spareModel = model
    }

    private func launch() -> ClaudeSession? {
        guard let path = cliPath() else { return nil }
        let session = ClaudeSession()
        do {
            try session.startChecker(executable: path, model: model, workingDirectory: AppPaths.sessionDirectory)
        } catch {
            Log.write("The step checker could not start: \(error)")
            return nil
        }
        session.onExit = { [weak self, weak session] _ in
            // It ended while it was waiting to be used.
            guard let self, let session, self.spare === session else { return }
            self.spare = nil
        }
        return session
    }

    private func dropSpare() {
        guard let spare else { return }
        self.spare = nil
        spare.onExit = nil
        Task { await spare.stop() }
    }

    func check(_ step: WatchedStep, before: Screenshot?, now: Screenshot) async -> StepCheckAnswer {
        finish(.failed("A newer check took its place."))
        if spare != nil, spareModel != model { dropSpare() }
        guard let session = spare ?? launch() else { return .failed("Claude Code isn't available.") }
        spare = nil
        active = session
        serial += 1
        let current = serial
        reply = ""
        session.onEvent = { [weak self] event in self?.handle(event, serial: current) }
        session.onExit = { [weak self] exit in
            guard let self, current == self.serial else { return }
            self.useChosenModelIfRefused(exit.errorOutput)
            let reason = exit.errorOutput.isEmpty ? "The checker ended before it answered." : exit.errorOutput
            self.finish(.failed(reason), serial: current)
        }

        var images: [Data] = []
        if let before {
            let origin = Displays.bounds(step.displayID).origin
            if let data = StepPictures.withRings(before, spots: step.spots, displayOrigin: origin).jpegData() {
                images.append(data)
            }
        }
        guard let picture = now.jpegData() else {
            finish(.failed("The screenshot could not be prepared."), serial: current)
            return .failed("The screenshot could not be prepared.")
        }
        images.append(picture)
        let text = Prompts.stepCheckMessage(instructions: step.instructions, labels: step.labels, hasBefore: images.count == 2)
        do {
            try session.send(ClaudeStream.userMessageLine(text, jpegImages: images))
        } catch {
            finish(.failed("The checker could not be asked."), serial: current)
            return .failed("The checker could not be asked.")
        }
        Task { [weak self] in
            await snooze(Self.timeLimit)
            self?.finish(.failed("The check took too long."), serial: current)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if self.serial == current, self.active === session {
                    self.answer = continuation
                } else {
                    continuation.resume(returning: .failed("Stopped."))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failed("Stopped."), serial: current) }
        }
    }

    private func handle(_ event: ClaudeEvent, serial current: Int) {
        guard current == serial else { return }
        switch event {
        case .assistantText(let text):
            reply += text
        case .turnFinished(let result):
            if result.isError {
                useChosenModelIfRefused(result.text, terminalReason: result.terminalReason)
                finish(.failed(result.text), serial: current)
                return
            }
            let text = result.text.isEmpty ? reply : result.text
            switch Prompts.stepCheckVerdict(text) {
            case true?: finish(.done, serial: current)
            case false?: finish(.waiting, serial: current)
            case nil: finish(.failed("An answer that is neither DONE nor WAITING: \(text.prefix(80))"), serial: current)
            }
        default:
            break
        }
    }

    /// The quick model may not be offered to everyone: then the one the user chose is used from now on.
    private func useChosenModelIfRefused(_ error: String, terminalReason: String? = nil) {
        let fallback = chosenModel()
        guard model != fallback, !error.isEmpty,
              ClaudeFailure.classify(error, terminalReason: terminalReason).kind == .model else { return }
        Log.write("Step checks with \(model) failed; using \(fallback) from now on")
        model = fallback
    }

    /// `serial` nil: whatever check is going on.
    private func finish(_ result: StepCheckAnswer, serial current: Int? = nil) {
        if let current, current != serial { return }
        let continuation = answer
        answer = nil
        if let session = active {
            active = nil
            session.onEvent = nil
            session.onExit = nil
            Task { await session.stop() }
        }
        continuation?.resume(returning: result)
    }

    /// Ends the check going on, if any, and the one waiting to be used.
    func stop() {
        serial += 1
        finish(.failed("Stopped."))
        dropSpare()
    }

    /// When the app quits: nothing is waited for.
    func stopNow() {
        serial += 1
        let continuation = answer
        answer = nil
        continuation?.resume(returning: .failed("Wingsuit quit."))
        active?.stopNow()
        spare?.stopNow()
        active = nil
        spare = nil
    }
}
