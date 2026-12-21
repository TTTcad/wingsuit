import AVFoundation

/// Finds steady voiced sound, such as a held “ummm”, in what the microphone delivers: see `VoicedSound`. One for each
/// microphone tap, which calls it on the audio thread with one buffer after another; the lock keeps that safe should
/// two calls ever overlap. It is cheap: about a millisecond for each second of sound.
final class VoicedSoundTap: @unchecked Sendable {
    private let lock = NSLock()
    private var finder = VoicedSound()

    /// For how long steady voiced sound had gone on at the most in this buffer, and for how long the steady voiced sound
    /// still going on at its end had, in seconds; 0 for none.
    func voicing(_ buffer: AVAudioPCMBuffer) -> (longest: Double, still: Double) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return (0, 0) }
        lock.lock()
        defer { lock.unlock() }
        let longest = finder.take(channels[0], count: Int(buffer.frameLength), stride: buffer.stride,
                                  sampleRate: buffer.format.sampleRate)
        return (longest, finder.length)
    }
}
