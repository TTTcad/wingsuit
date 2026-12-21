import Darwin
import Foundation

/// What another process of this user was started with.
enum ProcessArguments {
    /// Its program and arguments; nil if there is no such process, or macOS doesn't say.
    static func of(_ pid: pid_t) -> [String]? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var block = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, UInt32(name.count), &block, &size, nil, 0) == 0 else { return nil }
        return parse(block.prefix(size))
    }

    /// macOS hands them over as one block: how many there are, the path of the program, zeros up to a whole number of
    /// words, then each argument with a zero after it, and then the environment, which is left alone.
    static func parse(_ block: some Collection<UInt8>) -> [String]? {
        let block = Array(block)
        let countSize = MemoryLayout<Int32>.size
        guard block.count > countSize else { return nil }
        let count = Int(block.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard count > 0 else { return nil }
        var rest = block[countSize...]
        guard let pathEnd = rest.firstIndex(of: 0) else { return nil }
        rest = rest[pathEnd...].drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < count {
            guard let end = rest.firstIndex(of: 0) else { return nil }
            arguments.append(String(decoding: rest[..<end], as: UTF8.self))
            rest = rest[(end + 1)...]
        }
        return arguments
    }
}
