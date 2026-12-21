import Foundation

/// Reassembles newline-delimited messages from arbitrarily sized chunks.
struct LineBuffer {
    /// Lines longer than this are dropped rather than held in memory forever.
    static let maximumLineLength = 64 * 1024 * 1024

    private let limit: Int
    private var buffer = Data()
    /// Number of leading bytes already known to contain no newline, so a long
    /// line arriving in many chunks is not rescanned from the start each time.
    private var searched = 0
    /// True while skipping the rest of a line that was too long. Without this,
    /// the tail of that line would come out looking like a line of its own.
    private var isDiscarding = false

    init(limit: Int = LineBuffer.maximumLineLength) {
        self.limit = limit
    }

    /// Adds a chunk and returns every complete line it finished, without the
    /// trailing newline (and without a trailing carriage return).
    mutating func append(_ chunk: Data) -> [Data] {
        guard !chunk.isEmpty else { return [] }

        if isDiscarding {
            guard let newline = chunk.firstIndex(of: 0x0A) else { return [] }
            isDiscarding = false
            let rest = Data(chunk[chunk.index(after: newline)...])
            return append(rest)
        }

        buffer.append(chunk)

        var lines: [Data] = []
        var lineStart = buffer.startIndex
        var scanFrom = buffer.startIndex + searched

        while scanFrom < buffer.endIndex,
              let newline = buffer[scanFrom...].firstIndex(of: 0x0A) {
            var line = buffer[lineStart..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            if line.count <= limit { lines.append(Data(line)) }
            lineStart = buffer.index(after: newline)
            scanFrom = lineStart
        }

        if lineStart > buffer.startIndex {
            buffer = Data(buffer[lineStart...])
        }
        searched = buffer.count

        if buffer.count > limit {
            buffer = Data()
            searched = 0
            isDiscarding = true
        }
        return lines
    }

    /// Whatever is left without a terminating newline.
    var remainder: Data { buffer }
}
