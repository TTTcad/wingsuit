import Foundation

/// One long-lived Claude Code process.
///
/// It is started once and kept running: each request is written to its
/// standard input as a line of JSON, and its answers are read, line by line,
/// from its standard output. Keeping it alive avoids paying the start-up time
/// on every request and keeps the conversation going.
@MainActor
final class ClaudeSession {
    struct Exit {
        var status: Int32
        /// The last things the process wrote to its error output.
        var errorOutput: String
        /// True when the app itself asked the process to stop.
        var wasRequested: Bool
        var uptime: TimeInterval
    }

    struct LaunchError: Error, CustomStringConvertible {
        let description: String
    }

    var onEvent: ((ClaudeEvent) -> Void)?
    var onExit: ((Exit) -> Void)?

    private var process: Process?
    private var inputHandle: FileHandle?
    private var errorTail = Locked(Data())
    private var launchedAt = Date()

    /// Increases with every launch. Callbacks from an earlier process are ignored.
    private var generation = 0
    private var exitStatus: Int32?
    private var outputEnded = false
    private var exitWasRequested = false
    private var interruptPending = false
    /// Goes up with every interrupt, so the timer of an earlier one does not act for a later one.
    private var interruptSerial = 0
    /// Lines are written here, one after another and away from the main thread,
    /// so a Claude Code that has stopped reading can never freeze the app.
    private let writer = DispatchQueue(label: "wingsuit.claude.input")

    private(set) var options: ClaudeLaunchOptions?

    /// True from launch until the process has fully finished and been reported.
    var isAlive: Bool { process != nil }

    // MARK: Starting

    func start(executable: String, options: ClaudeLaunchOptions, workingDirectory: URL) throws {
        try launch(executable: executable, arguments: ClaudeLaunch.arguments(options), workingDirectory: workingDirectory)
        self.options = options
        Log.write("Claude Code started (model \(options.model), effort \(options.effort.rawValue))")

        // Costs nothing and is answered at once: which models are there?
        try? send(ClaudeStream.introductionRequestLine(requestID: "introduction"))
    }

    /// Starts a process that only checks a step: `arguments` say what it may do.
    func startChecker(executable: String, model: String, workingDirectory: URL) throws {
        try launch(executable: executable, arguments: ClaudeLaunch.checkerArguments(model: model),
                   workingDirectory: workingDirectory)
        options = nil
    }

    private func launch(executable: String, arguments: [String], workingDirectory: URL) throws {
        guard process == nil else {
            throw LaunchError(description: "Claude Code is already running.")
        }

        generation += 1
        let generation = self.generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = Self.childEnvironment()

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // Only ever touched from the output handler, which runs serially.
        let lines = Locked(LineBuffer())
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.outputDidEnd(generation: generation) }
                }
                return
            }
            let completed = lines.withValue { $0.append(data) }
            var events: [ClaudeEvent] = []
            for line in completed where !line.isEmpty {
                Log.debug("claude → \(String(decoding: line.prefix(600), as: UTF8.self))")
                events += ClaudeStream.events(fromLine: line)
            }
            guard !events.isEmpty else { return }
            // The main queue is first-in, first-out, so events keep their order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.deliver(events, generation: generation) }
            }
        }

        let errorTail = Locked(Data())
        self.errorTail = errorTail
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            errorTail.withValue { tail in
                tail.append(data)
                if tail.count > 8192 { tail = Data(tail.suffix(4096)) }
            }
        }

        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.processDidEnd(generation: generation, status: status) }
            }
        }

        do {
            try process.run()
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            throw LaunchError(description: "Claude Code could not be started: \(error.localizedDescription)")
        }

        self.process = process
        self.inputHandle = inputPipe.fileHandleForWriting
        launchedAt = Date()
        exitStatus = nil
        outputEnded = false
        exitWasRequested = false
        interruptPending = false
    }

    /// The environment Claude Code runs in. `ClaudeLaunch` says what is left out and what is set.
    static func childEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in Array(environment.keys) where ClaudeLaunch.removesFromEnvironment(key) {
            environment.removeValue(forKey: key)
        }
        let home = NSHomeDirectory()
        let wanted = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for entry in wanted where !path.contains(entry) { path.append(entry) }
        environment["PATH"] = path.joined(separator: ":")
        environment.merge(ClaudeLaunch.environment) { _, ours in ours }
        return environment
    }

    // MARK: Talking to it

    /// Throws if Claude Code is not running. Should it end before the line has
    /// been written, `onExit` reports that.
    func send(_ line: Data) throws {
        guard let inputHandle, let process, process.isRunning else {
            throw LaunchError(description: "Claude Code stopped unexpectedly. Try again.")
        }
        writer.async {
            do {
                try inputHandle.write(contentsOf: line)
            } catch {
                Log.write("A message could not be handed to Claude Code: \(error.localizedDescription)")
            }
        }
    }

    /// Closes the process's input once everything sent so far has been written.
    private func closeInput() {
        guard let handle = inputHandle else { return }
        inputHandle = nil
        writer.async { try? handle.close() }
    }

    /// Asks Claude Code to abandon the request in progress. If it has not
    /// wound the request up within a few seconds, the process is stopped outright.
    func interrupt() {
        guard let process, process.isRunning else { return }
        interruptPending = true
        interruptSerial += 1
        let serial = interruptSerial
        try? send(ClaudeStream.interruptLine(requestID: UUID().uuidString))
        let generation = self.generation
        Task { [weak self] in
            await snooze(3)
            guard let self, self.generation == generation, self.interruptPending,
                  self.interruptSerial == serial else { return }
            Log.write("Claude Code did not stop when asked; ending the process")
            await self.stop()
        }
    }

    /// Ends the process and waits until it has gone.
    func stop() async {
        guard let process else { return }
        // Everything below concerns this launch only. If a new process has been
        // started by the time a wait returns, it must be left alone.
        let generation = self.generation
        exitWasRequested = true
        interruptPending = false

        if process.isRunning {
            closeInput()    // an idle Claude Code exits when its input ends
            if await waitForExit(of: generation, seconds: 0.8) == false {
                if process.isRunning { process.terminate() }
                if await waitForExit(of: generation, seconds: 2) == false {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    _ = await waitForExit(of: generation, seconds: 2)
                }
            }
        } else {
            _ = await waitForExit(of: generation, seconds: 1)
        }

        // Whatever happened, do not leave a half-finished exit behind.
        if self.generation == generation, self.process != nil {
            outputEnded = true
            if exitStatus == nil { exitStatus = -1 }
            finishExitIfReady()
        }
    }

    /// Waits for a process that has been told to end. A request sent to it now would be lost.
    func waitUntilGone() async {
        if process != nil, exitWasRequested { await stop() }
    }

    /// Ends the process immediately without waiting. Used when the app quits.
    func stopNow() {
        exitWasRequested = true
        if let process, process.isRunning { process.terminate() }
    }

    /// True once the process of the given launch has gone.
    private func waitForExit(of generation: Int, seconds: Double) async -> Bool {
        func hasGone() -> Bool { process == nil || self.generation != generation }
        let deadline = Date().addingTimeInterval(seconds)
        while !hasGone() && Date() < deadline {
            await snooze(0.04)
        }
        return hasGone()
    }

    // MARK: Callbacks, on the main thread

    private func deliver(_ events: [ClaudeEvent], generation: Int) {
        // Once it has been told to end, nothing it says matters any more: its
        // last words must not end up in the request after this one.
        guard generation == self.generation, !exitWasRequested else { return }
        for event in events {
            switch event {
            case .permissionRequest(let requestID, let toolName, let input):
                // Answered here and now: Claude Code waits for the reply.
                try? send(ClaudeStream.permissionResponseLine(requestID: requestID, toolName: toolName, input: input))
            case .unsupportedRequest(let requestID):
                try? send(ClaudeStream.unsupportedResponseLine(requestID: requestID))
            case .turnFinished:
                interruptPending = false
                onEvent?(event)
            default:
                onEvent?(event)
            }
        }
    }

    private func outputDidEnd(generation: Int) {
        guard generation == self.generation else { return }
        outputEnded = true
        finishExitIfReady()
    }

    private func processDidEnd(generation: Int, status: Int32) {
        guard generation == self.generation else { return }
        exitStatus = status
        finishExitIfReady()

        // Normally the output ends at the same moment. If something still holds
        // the pipe open, do not wait for it forever.
        Task { [weak self] in
            await snooze(1.5)
            guard let self, self.generation == generation, self.process != nil, self.exitStatus != nil else { return }
            self.outputEnded = true
            self.finishExitIfReady()
        }
    }

    /// Reports the exit once the process has ended and all of its output has been read.
    private func finishExitIfReady() {
        guard process != nil, let status = exitStatus, outputEnded else { return }
        let exit = Exit(
            status: status,
            errorOutput: String(decoding: errorTail.withValue { $0 }, as: UTF8.self).trimmed,
            wasRequested: exitWasRequested,
            uptime: Date().timeIntervalSince(launchedAt)
        )
        process = nil
        closeInput()
        exitStatus = nil
        outputEnded = false
        interruptPending = false
        Log.write("Claude Code ended (status \(status)\(exit.wasRequested ? ", as requested" : ""))")
        if !exit.wasRequested && !exit.errorOutput.isEmpty {
            Log.write("Claude Code error output: \(exit.errorOutput.suffix(1500))")
        }
        onExit?(exit)
    }
}
