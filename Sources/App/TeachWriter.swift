import Foundation

extension ClaudeLaunch {
    /// Arguments for a short-lived Claude Code that writes up a task the user has shown. Like the one that checks
    /// steps, it has no tools at all and nothing of the user's own settings, and nothing of it is written to disk.
    static func teachArguments(model: String) -> [String] {
        [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--model", model,
            "--effort", EffortLevel.medium.rawValue,
            "--tools", "",
            "--strict-mcp-config",
            "--system-prompt", Prompts.teachSystem,
            "--no-session-persistence",
            "--setting-sources", "",
            "--disable-slash-commands",
        ]
    }
}

/// A second Claude Code that turns the notes of what the user did into a request. It is started for that alone, and
/// ends once it has answered.
@MainActor
final class TeachWriter {
    enum Answer: Equatable {
        case written(TeachReply)
        case failed(ClaudeFailure)
    }

    /// How long it may take, in seconds.
    var timeLimit = 120.0
    /// Where Claude Code is, or nil if it is not installed.
    var cliPath: () -> String? = { nil }
    /// The models to ask, one after the other: the next only if Claude turned the one before down.
    var models: () -> [String] = { [AutoModels.fallback.full] }
    /// Called when Claude Code couldn't get an answer and is trying again by itself, and with nil once it has one.
    var onRetry: (RetryReason?) -> Void = { _ in }

    private var session: ClaudeSession?
    private var sessionModel = ""
    private var answer: CheckedContinuation<Answer, Never>?
    private var reply = ""
    /// Why it was trying again last.
    private var retry: RetryReason?
    /// Goes up whenever something is asked, or no longer wanted.
    private var serial = 0

    /// Starts Claude Code ahead of time, while the user still looks at what they typed.
    func prepare() {
        guard session == nil, answer == nil, let model = models().first else { return }
        launch(model)
    }

    @discardableResult
    private func launch(_ model: String) -> ClaudeSession? {
        guard let path = cliPath() else { return nil }
        let started = ClaudeSession()
        do {
            try started.startWriter(executable: path, arguments: ClaudeLaunch.teachArguments(model: model), workingDirectory: AppPaths.sessionDirectory)
        } catch {
            Log.write("The Claude Code that writes up a taught task could not start: \(error)")
            return nil
        }
        started.onExit = { [weak self, weak started] _ in
            // It ended before it was asked anything.
            guard let self, let started, self.session === started else { return }
            self.session = nil
        }
        session = started
        sessionModel = model
        return started
    }

    func write(_ message: String, pictures: [Data]) async -> Answer {
        if answer != nil { stop() }    // one at a time
        serial += 1
        let current = serial
        var failure = ClaudeFailure(kind: .other, message: "Claude Code isn’t available. Try again in a moment.")
        for model in models() {
            let result = await ask(message, pictures: pictures, model: model)
            guard current == serial else { return result }
            guard case .failed(let problem) = result else { return result }
            failure = problem
            // Any other problem would be the same with another model.
            guard problem.kind == .model else { break }
            Log.write("\(model) can't write up a taught task; trying another model")
        }
        return .failed(failure)
    }

    private func ask(_ message: String, pictures: [Data], model: String) async -> Answer {
        if session != nil, sessionModel != model { endSession() }
        guard let session = session ?? launch(model) else {
            return .failed(ClaudeFailure(kind: .other, message: "Claude Code couldn’t be started. Try again in a moment."))
        }
        let current = serial
        reply = ""
        retry = nil
        session.onEvent = { [weak self, weak session] event in
            guard let self, let session, self.session === session else { return }
            self.handle(event)
        }
        session.onExit = { [weak self, weak session] exit in
            guard let self, let session, self.session === session else { return }
            self.session = nil
            self.finish(.failed(exit.errorOutput.isEmpty
                ? ClaudeFailure(kind: .other, message: "Claude Code stopped unexpectedly. Try again.") : ClaudeFailure.classify(exit.errorOutput)))
        }
        do {
            try session.send(ClaudeStream.userMessageLine(message, jpegImages: pictures))
        } catch {
            endSession()
            return .failed(ClaudeFailure(kind: .other, message: "Claude Code stopped unexpectedly. Try again."))
        }
        Task { [weak self, timeLimit] in
            await snooze(timeLimit)
            guard let self, self.serial == current, self.session === session else { return }
            self.finish(.failed(TeachWording.gaveUp(after: self.retry)))
        }
        return await withCheckedContinuation { continuation in answer = continuation }
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .assistantText(let text, _):
            reply += text
            guard retry != nil else { return }
            retry = nil
            onRetry(nil)
        case .retrying(let attempt, _, let reason):
            Log.write("The Claude Code that writes up a taught task is trying again (\(reason), attempt \(attempt))")
            retry = reason
            onRetry(reason)
        case .turnFinished(let result):
            if result.isError {
                finish(.failed(ClaudeFailure.classify(result.text, terminalReason: result.terminalReason)))
            } else if let written = TeachReply(result.text.isEmpty ? reply : result.text) ?? TeachReply(reply) {
                finish(.written(written))
            } else {
                finish(.failed(ClaudeFailure(kind: .other, message: TeachWording.noRequest(in: result.text.isEmpty ? reply : result.text))))
            }
        default:
            break
        }
    }

    private func finish(_ result: Answer) {
        endSession()
        reply = ""
        let waiting = answer
        answer = nil
        waiting?.resume(returning: result)
    }

    private func endSession() {
        guard let ending = session else { return }
        session = nil
        ending.onEvent = nil
        ending.onExit = nil
        Task { await ending.stop() }
    }

    /// Ends whatever it is doing: nobody waits for it any more.
    func stop() {
        serial += 1
        finish(.failed(ClaudeFailure(kind: .other, message: "Stopped.")))
    }

    /// When the app quits: nothing is waited for.
    func stopNow() {
        serial += 1
        session?.stopNow()
        session = nil
        let waiting = answer
        answer = nil
        waiting?.resume(returning: .failed(ClaudeFailure(kind: .other, message: "Wingsuit quit.")))
    }
}
