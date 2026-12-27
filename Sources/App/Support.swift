import Foundation

/// Where the app keeps its own files.
enum AppPaths {
    /// Set by the app's self-test before anything else runs, so that a test
    /// never reads or writes the files of the real app.
    static var testRoot: URL?

    static let supportDirectory: URL = {
        let directory: URL
        if let testRoot {
            directory = testRoot.appendingPathComponent("Support", isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            directory = base.appendingPathComponent("Wingsuit", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// The folder Claude Code runs in. Kept empty so no project files or settings are picked up.
    static let sessionDirectory: URL = {
        let directory = supportDirectory.appendingPathComponent("session", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    static var mcpConfigFile: URL { supportDirectory.appendingPathComponent("mcp.json") }

    /// The same for a helper, each of which has a file of its own. The self-test tells a helper's Claude Code by this name.
    static let helperConfigPrefix = "mcp-helper-"
    static func helperConfigFile(_ id: Int) -> URL { supportDirectory.appendingPathComponent("\(helperConfigPrefix)\(id).json") }

    /// What Claude remembers about the user.
    static var memoryFile: URL { supportDirectory.appendingPathComponent("memory.json") }

    static let logFile: URL = {
        let directory: URL
        if let testRoot {
            directory = testRoot.appendingPathComponent("Logs", isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
            directory = base.appendingPathComponent("Logs/Wingsuit", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("wingsuit.log")
    }()
}

/// Switched on by the app's self-test unless it was told it may use the
/// screen. While it is on, nothing is captured from the screen, no clicks or
/// keys are sent and no app or web page is opened, whatever else the test does.
@MainActor
enum SafeMode {
    static var isOn = false
    /// Parts of the self-test that run side by side must not take the keyboard from each other.
    static var leavesKeyboardAlone = false
}

/// A small diagnostic log in ~/Library/Logs/Wingsuit.
///
/// It records what the app did and what went wrong. It never records
/// screenshots, and records typed text or raw messages only in debug mode.
enum Log {
    private static let queue = DispatchQueue(label: "wingsuit.log")
    private static let maximumSize = 2 * 1024 * 1024

    static let isDebug: Bool = ProcessInfo.processInfo.environment["WINGSUIT_DEBUG"] == "1"
        || UserDefaults.standard.bool(forKey: "debugLogging")

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: @autoclosure () -> String) {
        let text = message()
        let date = Date()
        queue.async {
            let line = "\(formatter.string(from: date)) \(text)\n"
            let url = AppPaths.logFile
            let manager = FileManager.default
            if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maximumSize {
                let old = url.deletingPathExtension().appendingPathExtension("old.log")
                try? manager.removeItem(at: old)
                try? manager.moveItem(at: url, to: old)
            }
            if !manager.fileExists(atPath: url.path) {
                manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }

    static func debug(_ message: @autoclosure () -> String) {
        if isDebug { write("[debug] " + message()) }
    }

    /// Blocks until everything written so far is on disk. Used before exiting.
    static func flush() {
        queue.sync {}
    }
}

enum SocketIO {
    /// Writes every byte, retrying when interrupted. Returns false if the other side has gone away.
    static func writeAll(_ descriptor: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = raw.count
            while remaining > 0 {
                let written = write(descriptor, pointer, remaining)
                if written > 0 {
                    pointer += written
                    remaining -= written
                } else if written < 0 && errno == EINTR {
                    continue
                } else if written < 0 && errno == EAGAIN {
                    usleep(1000)
                } else {
                    return false
                }
            }
            return true
        }
    }
}

/// A lock-protected value, for the few things shared between threads.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Runs a short helper program and collects what it prints.
enum Subprocess {
    struct Output {
        var status: Int32
        var standardOutput: String
        var standardError: String
        /// It was still running when its time was up, and was stopped.
        var timedOut = false
        var combined: String { standardOutput + standardError }
    }

    /// Returns nil if the program could not be started. A program that
    /// outlives `timeout` is stopped and reported with whatever it printed.
    static func run(_ executable: String, _ arguments: [String],
                    environment: [String: String]? = nil, timeout: TimeInterval = 10) async -> Output? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Output?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let environment { process.environment = environment }
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                // Collected as it arrives, so a full pipe can never stall the program,
                // and so a lingering grandchild holding the pipe open cannot stall us.
                let output = Locked(Data())
                let errors = Locked(Data())
                outputPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty { handle.readabilityHandler = nil } else { output.withValue { $0.append(data) } }
                }
                errorPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty { handle.readabilityHandler = nil } else { errors.withValue { $0.append(data) } }
                }

                do {
                    try process.run()
                } catch {
                    outputPipe.fileHandleForReading.readabilityHandler = nil
                    errorPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: nil)
                    return
                }

                let timedOut = Locked(false)
                let watchdog = DispatchWorkItem {
                    guard process.isRunning else { return }
                    timedOut.withValue { $0 = true }
                    process.terminate()
                }
                // For a program that ignores being asked to stop.
                let lastResort = DispatchWorkItem {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 2, execute: lastResort)
                process.waitUntilExit()
                watchdog.cancel()
                lastResort.cancel()

                // Give the last bytes a moment to be delivered.
                usleep(120_000)
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                continuation.resume(returning: Output(
                    status: process.terminationStatus,
                    standardOutput: String(decoding: output.withValue { $0 }, as: UTF8.self),
                    standardError: String(decoding: errors.withValue { $0 }, as: UTF8.self),
                    timedOut: timedOut.withValue { $0 }
                ))
            }
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Suspends for a while. Returns early, without throwing, if the task is cancelled.
func snooze(_ seconds: Double) async {
    guard seconds > 0 else { return }
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}
