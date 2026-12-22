import AVFoundation
import Speech

/// The sound one recognition gets: pieces of the microphone's, and a moment of silence when that is over.
///
/// Recognition needs a little quiet after a word to be sure of it. Without any, as when the user lets go of the shortcut with the
/// last word, a short one at the very end can be lost, such as the “up” of “volume up”. Silence made up here does as well as
/// waiting for the real one, and takes no time.
final class RecognitionSound: @unchecked Sendable {
    /// How much of it, in seconds.
    static let silenceAtEnd = 0.5

    private let request: SFSpeechAudioBufferRecognitionRequest
    private let lock = NSLock()
    private var format: AVAudioFormat?
    private var isOver = false

    init(for request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    /// The next piece; from any thread.
    func take(_ piece: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !isOver else { return }
        format = piece.format
        request.append(piece)
    }

    /// There is no more: recognition says all it has made out.
    func end() {
        lock.lock()
        defer { lock.unlock() }
        guard !isOver else { return }
        isOver = true
        if let format, let silence = Self.silence(in: format) { request.append(silence) }
        request.endAudio()
    }

    static func silence(in format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(format.sampleRate * silenceAtEnd)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let bytes = part.mData { memset(bytes, 0, Int(part.mDataByteSize)) }
        }
        return buffer
    }
}
