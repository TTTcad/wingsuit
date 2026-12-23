import AVFoundation

// “Focus on the closest voice”: what `FocusedRelay` needs to know of a real microphone's sound. Which voice that is, and what recognition gets
// to hear, is decided in Sources/Core: NearVoice, Rehearing and FocusedRelay.

typealias FocusedMicrophone = FocusedRelay<AVAudioPCMBuffer>

extension SoundCutting where Piece == AVAudioPCMBuffer {
    /// Pieces as a tap delivers them: any sample rate, any number of channels.
    static let microphone = SoundCutting(
        count: { Int($0.frameLength) },
        rate: { $0.format.sampleRate },
        hear: { piece, near in
            guard let channels = piece.floatChannelData, piece.frameLength > 0 else { return }
            let count = Int(piece.frameLength), channelCount = Int(piece.format.channelCount)
            guard channelCount > 1 else { return near.take(channels[0], count: count, stride: piece.stride) }
            // All of them together, as one of them may carry nothing.
            var together = [Float](repeating: 0, count: count)
            for channel in 0..<channelCount {
                for index in 0..<count { together[index] += channels[channel][index * piece.stride] / Float(channelCount) }
            }
            near.take(together)
        },
        part: { piece, range, gain in
            guard let part = AVAudioPCMBuffer(pcmFormat: piece.format, frameCapacity: AVAudioFrameCount(range.count)) else { return nil }
            part.frameLength = AVAudioFrameCount(range.count)
            for (from, to) in zip(bytes(piece), bytes(part)) {
                guard let source = from.mData, let target = to.mData else { continue }
                let frame = Int(from.mDataByteSize) / max(Int(piece.frameLength), 1)
                memcpy(target, source + range.lowerBound * frame, min(range.count * frame, Int(to.mDataByteSize)))
            }
            if gain != SoundGain() { apply(gain, to: part) }
            return part
        },
        silence: { piece, range in
            guard let silence = AVAudioPCMBuffer(pcmFormat: piece.format, frameCapacity: AVAudioFrameCount(range.count)) else { return nil }
            silence.frameLength = AVAudioFrameCount(range.count)
            for one in bytes(silence) { if let data = one.mData { memset(data, 0, Int(one.mDataByteSize)) } }
            return silence
        },
        // A minute and a half of two channels takes 35 MB. Of a sound card with twenty, less is kept.
        most: { piece in
            let second = piece.format.sampleRate * Double(piece.format.streamDescription.pointee.mBitsPerChannel / 8) * Double(piece.format.channelCount)
            return 64_000_000 / max(second, 1)
        })

    private static func bytes(_ piece: AVAudioPCMBuffer) -> UnsafeMutableAudioBufferListPointer { UnsafeMutableAudioBufferListPointer(piece.mutableAudioBufferList) }

    /// Louder or fading, but no louder than full scale.
    private static func apply(_ gain: SoundGain, to piece: AVAudioPCMBuffer) {
        guard piece.format.commonFormat == .pcmFormatFloat32 else { return }
        let louder = pow(10, gain.decibels / 20), from = Float(louder * gain.from), change = Float(louder * (gain.to - gain.from))
        for one in bytes(piece) {
            guard let samples = one.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = Int(one.mDataByteSize) / MemoryLayout<Float>.size, together = max(1, count / max(Int(piece.frameLength), 1))
            for index in 0..<count {
                let factor = from + change * Float(index / together) * Float(together) / Float(count)
                samples[index] = min(max(samples[index] * factor, -1), 1)
            }
        }
    }
}
