import AVFoundation
import CoreAudio

/// A microphone that is on. What it hears goes to the tap it was opened with, piece by piece and never on the main thread, until `close`.
///
/// The one macOS uses is heard through AVAudioEngine, which follows macOS when it changes to another. Any other is asked for its sound
/// directly: an engine first sets itself up for the one macOS uses, and its sound can come at another rate than that of the one meant.
final class OpenMicrophone {
    struct Problem: Error { var message: String }

    private var engine: AVAudioEngine?
    private var engineWatcher: NSObjectProtocol?
    private var device: DeviceSound?

    /// `changed`: it was unplugged, say, and nothing it hears comes any more. From any thread.
    static func open(_ choice: MicrophoneChoice, tap: @escaping AVAudioNodeTapBlock, changed: @escaping @Sendable () -> Void) -> Result<OpenMicrophone, Problem> {
        let microphone = OpenMicrophone()
        let problem: String?
        switch choice {
        case .usual: problem = microphone.openUsual(tap: tap, changed: changed)
        case .instead(let id): problem = microphone.open(id, tap: tap, changed: changed)
        case .none: problem = "No microphone was found."
        }
        return problem.map { .failure(Problem(message: $0)) } ?? .success(microphone)
    }

    /// False once it has stopped by itself.
    var isRunning: Bool { engine?.isRunning ?? device?.isRunning ?? false }

    func close() {
        if let engineWatcher { NotificationCenter.default.removeObserver(engineWatcher) }
        engineWatcher = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        device?.stop()
        device = nil
    }

    deinit { close() }

    private func openUsual(tap: @escaping AVAudioNodeTapBlock, changed: @escaping @Sendable () -> Void) -> String? {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "No microphone was found." }
        // Without a format of its own, the tap takes whatever the microphone delivers.
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            return "The microphone couldn’t be started. \(error.localizedDescription)"
        }
        self.engine = engine
        engineWatcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in changed() }
        return nil
    }

    private func open(_ id: UInt32, tap: @escaping AVAudioNodeTapBlock, changed: @escaping @Sendable () -> Void) -> String? {
        switch DeviceSound.start(id, tap: tap, changed: changed) {
        case .success(let sound):
            device = sound
            return nil
        case .failure(let problem):
            return problem.message
        }
    }
}

/// The sound of one certain device, straight from macOS.
private final class DeviceSound: @unchecked Sendable {
    private let id: AudioDeviceID
    private var procedure: AudioDeviceIOProcID?
    private var watch: DeviceWatch?
    private let queue = DispatchQueue(label: "local.wingsuit.microphone", qos: .userInteractive)

    private init(_ id: AudioDeviceID) { self.id = id }

    static func start(_ id: AudioDeviceID, tap: @escaping AVAudioNodeTapBlock, changed: @escaping @Sendable () -> Void) -> Result<DeviceSound, OpenMicrophone.Problem> {
        func problem(_ status: OSStatus) -> Result<DeviceSound, OpenMicrophone.Problem> { .failure(.init(message: "The microphone couldn’t be started (\(status)).")) }
        guard let before = State(of: id), before.isAlive, SoundPieces(sampleRate: before.rate) != nil else { return .failure(.init(message: "No microphone was found.")) }

        let sound = DeviceSound(id), queue = sound.queue, begun = Begun()
        // It is gone, or delivers another kind of sound from now on. What changes only as it is turned on, as with some headsets, is how it is from the beginning.
        sound.watch = DeviceWatch(id) { queue.async { if let state = begun.state, State(of: id) != state { changed() } } }
        let started = AudioDeviceCreateIOProcIDWithBlock(&sound.procedure, id, nil) { _, input, _, output, _ in
            // macOS's own sound thread: nothing here may wait for anything. A headset that also plays gets silence from here, as it expects something.
            for part in UnsafeMutableAudioBufferListPointer(output) { part.mData.map { _ = memset($0, 0, Int(part.mDataByteSize)) } }
            guard let copy = SoundPieces.copied(input) else { return }
            queue.async { begun.pieces?.take(copy) { tap($0, AVAudioTime(hostTime: 0)) } }
        }
        guard started == noErr, let procedure = sound.procedure else { return problem(started) }
        let running = AudioDeviceStart(id, procedure)
        guard running == noErr else {
            sound.stop()
            return problem(running)
        }
        queue.async {
            guard let now = State(of: id), now.isAlive, let pieces = SoundPieces(sampleRate: now.rate) else { return changed() }
            (begun.state, begun.pieces) = (now, pieces)
        }
        return .success(sound)
    }

    /// How its sound was once it was on, and what takes it. Only on `queue`.
    private final class Begun: @unchecked Sendable {
        var state: State?
        var pieces: SoundPieces?
    }

    /// What its sound depends on.
    private struct State: Equatable {
        var isAlive: Bool, rate: Double, channels: [UInt32]

        init?(of id: AudioDeviceID) {
            var rate = 0.0, size = UInt32(MemoryLayout<Double>.size)
            var nominal = DeviceWatch.address(kAudioDevicePropertyNominalSampleRate)
            guard AudioObjectGetPropertyData(id, &nominal, 0, nil, &size, &rate) == noErr else { return nil }
            self.rate = rate
            var alive: UInt32 = 1
            size = UInt32(MemoryLayout<UInt32>.size)
            var life = DeviceWatch.address(kAudioDevicePropertyDeviceIsAlive)
            isAlive = AudioObjectGetPropertyData(id, &life, 0, nil, &size, &alive) != noErr || alive != 0
            var streams = DeviceWatch.address(kAudioDevicePropertyStreamConfiguration)
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return nil }
            let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { list.deallocate() }
            guard AudioObjectGetPropertyData(id, &streams, 0, nil, &size, list) == noErr else { return nil }
            channels = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self)).map(\.mNumberChannels)
        }
    }

    var isRunning: Bool {
        var address = DeviceWatch.address(kAudioDevicePropertyDeviceIsRunning)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return procedure != nil && AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    func stop() {
        watch?.stop()
        watch = nil
        guard let procedure else { return }
        AudioDeviceStop(id, procedure)
        AudioDeviceDestroyIOProcID(id, procedure)
        self.procedure = nil
    }

    deinit { stop() }
}

/// Tells when something about a device changes that its sound depends on. macOS only knows a number of it, never the object: it may still tell of a
/// change when that is gone. (A Swift closure can be added as a listener, too, but never taken away again, as macOS gets another copy of it every time.)
private final class DeviceWatch {
    private static let lock = NSLock()
    private static var told: [Int: @Sendable () -> Void] = [:]
    private static var last = 0
    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, number in
        let tell = DeviceWatch.lock.withLock { DeviceWatch.told[Int(bitPattern: number)] }
        tell?()
        return noErr
    }

    private let id: AudioDeviceID
    private let number: Int
    private var watched: [AudioObjectPropertyAddress] = []

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: selector == kAudioDevicePropertyStreamConfiguration ? kAudioDevicePropertyScopeInput : kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    init(_ id: AudioDeviceID, _ tell: @escaping @Sendable () -> Void) {
        self.id = id
        number = Self.lock.withLock {
            Self.last += 1
            Self.told[Self.last] = tell
            return Self.last
        }
        for selector in [kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyStreamConfiguration] {
            var address = Self.address(selector)
            if AudioObjectAddPropertyListener(id, &address, Self.listener, UnsafeMutableRawPointer(bitPattern: number)) == noErr { watched.append(address) }
        }
    }

    func stop() {
        Self.lock.withLock { Self.told[number] = nil }
        for address in watched {
            var address = address
            AudioObjectRemovePropertyListener(id, &address, Self.listener, UnsafeMutableRawPointer(bitPattern: number))
        }
        watched = []
    }

    deinit { stop() }
}

/// Makes one channel out of however many there are: a microphone may be plugged into any of an audio interface's inputs, and the others are silent, or
/// hiss a little.
struct OneChannel {
    /// The loudest each channel has been lately. Those far softer than the loudest one, by 20 decibels, aren't in use, and don't count when the sum is made
    /// softer again: that would only make the voice weaker. They are in it all the same, as another channel may just have been loud for a moment, such as
    /// when a cable is plugged in.
    private var loudest: [Float] = []
    private static let silence: Float = 0.000_01, inUse: Float = 0.1
    /// How much of its loudness a channel keeps from one frame to the next: a tenth is left after ten seconds or so.
    private static let kept: Float = 0.999_995

    mutating func mixed(_ channels: [[Float]]) -> [Float] {
        if loudest.count != channels.count { loudest = channels.map { _ in 0 } }
        for (index, channel) in channels.enumerated() { loudest[index] = channel.reduce(loudest[index] * pow(Self.kept, Float(channel.count))) { max($0, abs($1)) } }
        let enough = max((loudest.max() ?? 0) * Self.inUse, Self.silence), frames = channels.map(\.count).min() ?? 0
        let inUse = Float(max(loudest.filter { $0 >= enough }.count, 1))
        return (0..<frames).map { frame in min(max(channels.reduce(0) { $0 + $1[frame] } / inUse, -1), 1) }
    }

    /// The same for a piece of an engine's sound. Nil if that has one channel, or none that could be read.
    mutating func mixed(_ piece: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let count = Int(piece.format.channelCount), frames = Int(piece.frameLength)
        guard count > 1, let data = piece.floatChannelData, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: piece.format.sampleRate, channels: 1, interleaved: false),
              let one = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: piece.frameLength), let samples = one.floatChannelData?[0] else { return nil }
        let together = mixed((0..<count).map { channel in (0..<frames).map { data[channel][$0 * piece.stride] } })
        for (index, sample) in together.enumerated() { samples[index] = sample }
        one.frameLength = piece.frameLength
        return one
    }
}

/// One for a microphone's tap, which comes from a thread of its own.
final class OneChannelTap: @unchecked Sendable {
    private let lock = NSLock()
    private var channels = OneChannel()

    func mixed(_ piece: AVAudioPCMBuffer) -> AVAudioPCMBuffer? { lock.withLock { channels.mixed(piece) } }
}

/// Makes pieces of a tenth of a second, as an engine delivers them, out of the much shorter ones of a device, with one channel.
final class SoundPieces {
    /// What came at once: the samples of every channel, one channel after another.
    struct Copy: @unchecked Sendable { var channels: [[Float]] }

    private let format: AVAudioFormat
    private let size: Int
    private var waiting: [Float] = []
    private var channels = OneChannel()

    init?(sampleRate: Double) {
        guard sampleRate >= 8000, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else { return nil }
        self.format = format
        size = Int(sampleRate / 10)
        waiting.reserveCapacity(size * 2)
    }

    /// A device's sound is always made up of floating-point numbers here, each buffer with one or more channels side by side.
    static func copied(_ list: UnsafePointer<AudioBufferList>) -> Copy? {
        var channels: [[Float]] = []
        for part in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)) {
            let count = Int(part.mNumberChannels)
            guard count > 0, let data = part.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let frames = Int(part.mDataByteSize) / MemoryLayout<Float>.size / count
            guard frames > 0 else { continue }
            for channel in 0..<count { channels.append((0..<frames).map { data[$0 * count + channel] }) }
        }
        return channels.isEmpty ? nil : Copy(channels: channels)
    }

    /// Takes what came, and hands on every piece that is whole by then.
    func take(_ copy: Copy, handOn: (AVAudioPCMBuffer) -> Void) {
        waiting += channels.mixed(copy.channels)
        while waiting.count >= size {
            guard let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)), let samples = piece.floatChannelData?[0] else { return }
            for index in 0..<size { samples[index] = waiting[index] }
            piece.frameLength = AVAudioFrameCount(size)
            waiting.removeFirst(size)
            handOn(piece)
        }
    }
}
