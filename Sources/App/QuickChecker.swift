import Foundation

/// A second Claude Code that answers one question about pictures at a time, such as whether a step has been
/// done. It has no tools at all. A fresh one answers each time, so nothing piles up in it, and the next one can
/// be started ahead of time, so the answer comes quickly.
@MainActor
final class QuickChecker {
    static let timeLimit = 45.0

    enum Reply: Equatable {
        case answer(String)
        /// Why there is no answer, and what that comes down to.
        case failed(String, ClaudeFailureKind)
    }

    /// Where Claude Code is, or nil if it is not installed.
    var cliPath: () -> String? = { nil }
    /// The model the user chose, used should the quick one not be offered.
    var chosenModel: () -> String = { AutoModels.fallback.full }

    private(set) var model = ClaudeLaunch.checkerModel
    /// What it is to look for, and how to answer.
    private let systemPrompt: String
    /// For the log, such as “step”.
    private let what: String
    private var spare: ClaudeSession?
    private var spareModel = ""
    private var active: ClaudeSession?
    private var answer: CheckedContinuation<Reply, Never>?
    private var reply = ""
    private var serial = 0

    init(systemPrompt: String, what: String) {
        self.systemPrompt = systemPrompt
        self.what = what
    }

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
            try session.startChecker(executable: path, model: model, systemPrompt: systemPrompt, workingDirectory: AppPaths.sessionDirectory)
        } catch {
            Log.write("The \(what) checker could not start: \(error)")
            return nil
        }
        session.onExit = { [weak self, weak session] _ in
            // It ended while it was waiting to be used.
            guard let self, let session, self.spare === session else { return }
            self.spare = nil
        }
        return session
    }

    /// Ends the one waiting to be used, if there is one: it won't be needed for a while.
    func dropSpare() {
        guard let spare else { return }
        self.spare = nil
        spare.onExit = nil
        Task { await spare.stop() }
    }

    /// Asks about the pictures, which come before the words. One question at a time: a newer one takes the
    /// place of the one being answered.
    func ask(_ text: String, jpegImages images: [Data]) async -> Reply {
        finish(.failed("A newer check took its place.", .other))
        if spare != nil, spareModel != model { dropSpare() }
        guard let session = spare ?? launch() else { return .failed("Claude Code isn’t available.", .other) }
        spare = nil
        active = session
        serial += 1
        let current = serial
        reply = ""
        session.onEvent = { [weak self] event in self?.handle(event, serial: current) }
        session.onExit = { [weak self] exit in
            guard let self, current == self.serial else { return }
            let kind = self.useChosenModelIfRefused(exit.errorOutput)
            let reason = exit.errorOutput.isEmpty ? "The checker ended before it answered." : exit.errorOutput
            self.finish(.failed(reason, kind), serial: current)
        }
        do {
            try session.send(ClaudeStream.userMessageLine(text, jpegImages: images))
        } catch {
            finish(.failed("The checker could not be asked.", .other), serial: current)
            return .failed("The checker could not be asked.", .other)
        }
        Task { [weak self] in
            await snooze(Self.timeLimit)
            self?.finish(.failed("The check took too long.", .other), serial: current)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if self.serial == current, self.active === session {
                    self.answer = continuation
                } else {
                    continuation.resume(returning: .failed("Stopped.", .other))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failed("Stopped.", .other), serial: current) }
        }
    }

    private func handle(_ event: ClaudeEvent, serial current: Int) {
        guard current == serial else { return }
        switch event {
        case .assistantText(let text, _):
            reply += text
        case .turnFinished(let result):
            if result.isError {
                let kind = useChosenModelIfRefused(result.text, terminalReason: result.terminalReason)
                finish(.failed(result.text, kind), serial: current)
            } else {
                finish(.answer(result.text.isEmpty ? reply : result.text), serial: current)
            }
        default:
            break
        }
    }

    /// The quick model may not be offered to everyone: then the one the user chose is used from now on.
    /// Returns what the error comes down to.
    private func useChosenModelIfRefused(_ error: String, terminalReason: String? = nil) -> ClaudeFailureKind {
        guard !error.isEmpty else { return .other }
        let kind = ClaudeFailure.classify(error, terminalReason: terminalReason).kind
        let fallback = chosenModel()
        if kind == .model, model != fallback {
            Log.write("The \(what) checks with \(model) failed; using \(fallback) from now on")
            model = fallback
        }
        return kind
    }

    /// `serial` nil: whatever check is going on.
    private func finish(_ result: Reply, serial current: Int? = nil) {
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
        finish(.failed("Stopped.", .other))
        dropSpare()
    }

    /// When the app quits: nothing is waited for.
    func stopNow() {
        serial += 1
        let continuation = answer
        answer = nil
        continuation?.resume(returning: .failed("Wingsuit quit.", .other))
        active?.stopNow()
        spare?.stopNow()
        active = nil
        spare = nil
    }
}
