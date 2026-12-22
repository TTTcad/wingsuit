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
        /// It had said something before it ended. One that ends before that failed to start.
        var hadAnswered = false
    }

    struct LaunchError: Error, CustomStringConvertible {
        let description: String
    }

    var onEvent: ((ClaudeEvent) -> Void)?
    var onExit: ((Exit) -> Void)?
    /// The answer to a control request that came after `control(_:timeout:)` had stopped
    /// waiting for it, with the request it answers.
    var onLateControlAnswer: ((JSONValue, ControlAnswer) -> Void)?
    /// The answer to `interrupt()`, which says which messages it withdrew.
    var onInterruptAnswered: ((ControlAnswer) -> Void)?
    /// Whether it was sent something that Claude has not read, as far as the app can tell. Asked when it doesn't say itself.
    var hasMessagesClaudeHasNotRead: () -> Bool = { false }

    private var process: Process?
    private var inputHandle: FileHandle?
    private var errorTail = Locked(Data())
    private var launchedAt = Date()

    /// Increases with every launch. Callbacks from an earlier process are ignored.
    private var generation = 0
    private var exitStatus: Int32?
    private var outputEnded = false
    /// What it wrote as errors has been read to the end, too: that says why it ended.
    private var errorsEnded = false
    private var exitWasRequested = false
    private var interruptPending = false
    /// Goes up with every interrupt, so the timer of an earlier one does not act for a later one.
    private var interruptSerial = 0
    /// The interrupt whose answer has not come yet.
    private var interruptID: String?
    /// Lines are written here, one after another and away from the main thread,
    /// so a Claude Code that has stopped reading can never freeze the app.
    private let writer = DispatchQueue(label: "wingsuit.claude.input")
    /// The process has said something since it was started: it has started up,
    /// and reads what it is sent.
    private(set) var hasAnswered = false
    /// Control requests that are waiting for their answers.
    private var controlWaits: [ControlWait] = []
    private var controlSerial = 0
    /// Control requests to the running process that were not answered in time, by id.
    /// An answer that comes after all is passed on with `onLateControlAnswer`.
    private var lateControls: [String: JSONValue] = [:]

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

    /// Starts a process that only answers questions about pictures: `arguments` say what it may do, and
    /// `systemPrompt` what it is to look for.
    func startChecker(executable: String, model: String, systemPrompt: String, workingDirectory: URL) throws {
        try launch(executable: executable, arguments: ClaudeLaunch.checkerArguments(model: model, systemPrompt: systemPrompt),
                   workingDirectory: workingDirectory)
        options = nil
    }

    /// Starts a process that writes up a task the user has shown Wingsuit (TeachWriter.swift): `arguments` say what it may do.
    func startWriter(executable: String, arguments: [String], workingDirectory: URL) throws {
        try launch(executable: executable, arguments: arguments, workingDirectory: workingDirectory)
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
            var answers: [ControlAnswer] = []
            for line in completed where !line.isEmpty {
                // How much of the plan is used is never written down, whatever the log is for.
                Log.debug(ClaudeStream.isAboutPlanUsage(line) ? "claude → (about the plan’s limits)"
                          : "claude → \(String(decoding: line.prefix(600), as: UTF8.self))")
                events += ClaudeStream.events(fromLine: line)
                if let answer = ClaudeStream.controlAnswer(fromLine: line) { answers.append(answer) }
            }
            guard !events.isEmpty || !answers.isEmpty else { return }
            // The main queue is first-in, first-out, so events keep their order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.deliver(events, answers: answers, generation: generation) }
            }
        }

        let errorTail = Locked(Data())
        self.errorTail = errorTail
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.errorsDidEnd(generation: generation) }
                }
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
        errorsEnded = false
        exitWasRequested = false
        interruptPending = false
        interruptID = nil
        hasAnswered = false
        lateControls = [:]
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

    /// Sends control requests, such as `ClaudeStream.modelRequest(_:)`, one after
    /// another, and waits for their answers: in the same order, nil for each that
    /// was not answered within `timeout` seconds or could not be sent. Answers stop
    /// counting once the process has been told to end, or has ended. One that comes
    /// later than `timeout` is passed on with `onLateControlAnswer`.
    func control(_ requests: [JSONValue], timeout: TimeInterval) async -> [ControlAnswer?] {
        var sent: [(id: String, request: JSONValue)] = []
        for request in requests {
            controlSerial += 1
            let id = "wingsuit-\(controlSerial)"
            guard !exitWasRequested, (try? send(ClaudeStream.controlRequestLine(requestID: id, request: request))) != nil else { break }
            sent.append((id, request))
        }
        guard !sent.isEmpty else { return requests.map { _ in nil } }

        let wait = ControlWait(generation: generation,
                               requests: Dictionary(sent.map { ($0.id, $0.request) }, uniquingKeysWith: { first, _ in first }))
        controlWaits.append(wait)
        Task { [weak self] in
            await snooze(timeout)
            self?.endControlWait(wait, timedOut: true)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if wait.isOver { continuation.resume() } else { wait.continuation = continuation }
        }
        return requests.indices.map { index in index < sent.count ? wait.answers[sent[index].id] : nil }
    }

    private final class ControlWait {
        let generation: Int
        /// What each request asked, by id.
        let requests: [String: JSONValue]
        var waitingFor: Set<String>
        var answers: [String: ControlAnswer] = [:]
        var continuation: CheckedContinuation<Void, Never>?
        var isOver = false

        init(generation: Int, requests: [String: JSONValue]) {
            self.generation = generation
            self.requests = requests
            waitingFor = Set(requests.keys)
        }
    }

    /// `timedOut`: the wait ended because the answers took too long, and those still
    /// missing may come later. Otherwise they will not come, or no longer count.
    private func endControlWait(_ wait: ControlWait, timedOut: Bool = false) {
        guard !wait.isOver else { return }
        wait.isOver = true
        controlWaits.removeAll { $0 === wait }
        if timedOut, wait.generation == generation, !exitWasRequested, process != nil {
            for id in wait.waitingFor { lateControls[id] = wait.requests[id] }
        }
        let continuation = wait.continuation
        wait.continuation = nil
        continuation?.resume()
    }

    /// Whatever is still waiting gets no more answers.
    private func endControlWaits() {
        for wait in controlWaits { endControlWait(wait) }
    }

    /// Asks Claude Code to abandon the request in progress, and what it was sent since and has not
    /// given Claude yet. If it has not wound the request up within a few seconds, the process is
    /// stopped outright.
    func interrupt() {
        guard let process, process.isRunning else { return }
        interruptPending = true
        interruptSerial += 1
        let serial = interruptSerial
        let id = UUID().uuidString
        interruptID = id
        try? send(ClaudeStream.interruptLine(requestID: id))
        let generation = self.generation
        Task { [weak self] in
            await snooze(3)
            guard let self, self.generation == generation, self.interruptPending,
                  self.interruptSerial == serial else { return }
            Log.write("Claude Code did not stop when asked; ending the process")
            await self.stop()
        }
    }

    /// Nothing was going on that an interrupt could end, so nothing will say that it has.
    func nothingToInterrupt() {
        interruptPending = false
    }

    /// An older Claude Code goes on, after an interrupt, with what it was sent meanwhile. That would be a turn
    /// nobody asked for any more, so it is ended instead. One from before 2.1.205 doesn't even say that it will.
    private func interruptAnswered(_ answer: ControlAnswer) {
        if answer.stillQueued.map({ !$0.isEmpty }) ?? hasMessagesClaudeHasNotRead() {
            Log.write("Claude Code would go on with what it was sent before the stop; ending the process")
            Task { await self.stop() }
            return
        }
        onInterruptAnswered?(answer)
    }

    /// Ends the process and waits until it has gone.
    func stop() async {
        guard let process else { return }
        // Everything below concerns this launch only. If a new process has been
        // started by the time a wait returns, it must be left alone.
        let generation = self.generation
        exitWasRequested = true
        interruptPending = false
        endControlWaits()    // its answers no longer count
        finishExitIfReady()    // it had ended by itself: why no longer matters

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
            errorsEnded = true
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
        endControlWaits()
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

    private func deliver(_ events: [ClaudeEvent], answers: [ControlAnswer], generation: Int) {
        // Once it has been told to end, nothing it says matters any more: its
        // last words must not end up in the request after this one.
        guard generation == self.generation, !exitWasRequested else { return }
        hasAnswered = true
        for answer in answers {
            if answer.requestID == interruptID {
                interruptID = nil
                interruptAnswered(answer)
                continue
            }
            if let request = lateControls.removeValue(forKey: answer.requestID) {
                onLateControlAnswer?(request, answer)
                continue
            }
            for wait in controlWaits where wait.generation == generation && wait.waitingFor.contains(answer.requestID) {
                wait.answers[answer.requestID] = answer
                wait.waitingFor.remove(answer.requestID)
                if wait.waitingFor.isEmpty { endControlWait(wait) }
            }
        }
        for event in events {
            switch event {
            case .permissionRequest(let requestID, let toolName, let input):
                // Answered here and now: Claude Code waits for the reply.
                try? send(ClaudeStream.permissionResponseLine(requestID: requestID, toolName: toolName, input: input,
                                                              webLookups: options?.webLookups == true))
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

    private func errorsDidEnd(generation: Int) {
        guard generation == self.generation else { return }
        errorsEnded = true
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
            self.errorsEnded = true
            self.finishExitIfReady()
        }
    }

    /// Reports the exit once the process has ended and all of its output has been read, with what it wrote as errors,
    /// which says why. When it was told to end, nobody waits for that.
    private func finishExitIfReady() {
        guard process != nil, let status = exitStatus, outputEnded, errorsEnded || exitWasRequested else { return }
        let exit = Exit(
            status: status,
            errorOutput: String(decoding: errorTail.withValue { $0 }, as: UTF8.self).trimmed,
            wasRequested: exitWasRequested,
            uptime: Date().timeIntervalSince(launchedAt),
            hadAnswered: hasAnswered
        )
        process = nil
        endControlWaits()
        lateControls = [:]
        closeInput()
        exitStatus = nil
        outputEnded = false
        errorsEnded = false
        interruptPending = false
        Log.write("Claude Code ended (status \(status)\(exit.wasRequested ? ", as requested" : ""))")
        if !exit.wasRequested && !exit.errorOutput.isEmpty {
            Log.write("Claude Code error output: \(exit.errorOutput.suffix(1500))")
        }
        onExit?(exit)
    }
}
