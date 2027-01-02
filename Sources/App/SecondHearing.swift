import AVFoundation
import Speech

/// Another recognition that hears the same sound: see `HeardTwice`.
protocol SecondHearing: AnyObject {
    /// The next piece of sound; from any thread, in order.
    func take(_ piece: AVAudioPCMBuffer)
    /// There is no more: it says what it has made out of all of it.
    func end()
    /// Nobody wants to know any more.
    func cancel()
}

/// The newer recognition that macOS has since 26, where its model is there already: nothing is ever downloaded for it. All of it happens on this Mac.
@MainActor
enum NewerRecognition {
    /// By the language asked for: the one to use, if its model is there, once that is known.
    private static var ready: [String: Locale] = [:]
    private static var lookedUp: [String: Double] = [:]
    /// A model can come later, with Dictation or an update of macOS.
    private static let looksAgainAfter = 600.0

    /// Looks whether it is there for `locale`, so that the next request can be heard with it.
    static func prepare(_ locale: Locale) {
        guard !SafeMode.isOn, #available(macOS 26.0, *), SpeechTranscriber.isAvailable else { return }
        let name = locale.identifier, now = SpeechController.clock()
        guard ready[name] == nil, lookedUp[name].map({ now - $0 > looksAgainAfter }) ?? true else { return }
        lookedUp[name] = now
        Task {
            guard let found = await installed(for: locale) else {
                return Log.write("macOS has no newer speech recognition for \(name) yet")
            }
            do {
                // The model stays while an app has asked for it, and each may only ask for a few.
                for other in await AssetInventory.reservedLocales where other.identifier != found.identifier { await AssetInventory.release(reservedLocale: other) }
                try await AssetInventory.reserve(locale: found)
                ready = [name: found]
                lookedUp = [:]
                Log.write("Newer speech recognition is ready for \(found.identifier)")
            } catch {
                Log.write("Newer speech recognition can’t be used for \(name): \(error.localizedDescription)")
            }
        }
    }

    @available(macOS 26.0, *)
    private static func installed(for locale: Locale) async -> Locale? {
        let there = await SpeechTranscriber.installedLocales, language = locale.language.languageCode
        if let same = await SpeechTranscriber.supportedLocale(equivalentTo: locale), same.language.languageCode == language,
           there.contains(where: { $0.identifier(.bcp47) == same.identifier(.bcp47) }) { return same }
        return there.first { $0.language.languageCode == language }
    }

    /// Begins to hear. `report` gets all it has made out once that is final, or nil if it broke down; once, and from any thread. Nil: it isn't there.
    static func start(_ locale: Locale, report: @escaping @Sendable (String?) -> Void) -> SecondHearing? {
        guard !SafeMode.isOn, #available(macOS 26.0, *) else { return nil }
        guard let found = ready[locale.identifier] else {
            prepare(locale)
            return nil
        }
        return NewerHearing(found, report: report)
    }
}

@available(macOS 26.0, *)
final class NewerHearing: SecondHearing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.wingsuit.newer-hearing", qos: .userInitiated)
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private var work: Task<Void, Never>?
    // The rest only on `queue`. Sound that comes before the format is known waits.
    private var format: AVAudioFormat?
    private var waiting: [AVAudioPCMBuffer] = []
    private var converter: AVAudioConverter?
    private var lastPiece: AVAudioFormat?
    private var isOver = false

    init(_ locale: Locale, report: @escaping @Sendable (String?) -> Void) {
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        self.feed = feed
        // It keeps itself until the end, or until it is cancelled: whoever asked may have let go of it by then.
        work = Task.detached(priority: .userInitiated) { [self] in
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
            let text = await withTaskCancellationHandler {
                await Self.hear(input, with: analyzer, transcriber) { begin(in: $0) }
            } onCancel: {
                feed.finish()
                Task { await analyzer.cancelAndFinishNow() }
            }
            if !Task.isCancelled { report(text) }
        }
    }

    /// Everything that was said in `input`, once that is over. Nil: it broke down.
    private static func hear(_ input: AsyncStream<AnalyzerInput>, with analyzer: SpeechAnalyzer, _ transcriber: SpeechTranscriber,
                             begin: (AVAudioFormat) -> Void) async -> String? {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        begin(format)
        let words = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal { text += String(result.text.characters) }
            return text
        }
        do {
            guard let end = try await analyzer.analyzeSequence(input) else {
                // There was no sound, and so there is no end to its results.
                words.cancel()
                await analyzer.cancelAndFinishNow()
                return ""
            }
            try await analyzer.finalizeAndFinish(through: end)
            return try await words.value
        } catch {
            words.cancel()
            if !Task.isCancelled { Log.write("Newer speech recognition broke down: \(error.localizedDescription)") }
            await analyzer.cancelAndFinishNow()
            return nil
        }
    }

    func take(_ piece: AVAudioPCMBuffer) {
        queue.async { [self] in
            guard !isOver else { return }
            guard format != nil else { return waiting.append(piece) }
            hand(piece)
        }
    }

    func end() {
        queue.async { [self] in
            guard !isOver else { return }
            isOver = true
            if format != nil { finish() }
        }
    }

    func cancel() {
        work?.cancel()
        queue.async { [self] in
            isOver = true
            waiting = []
            feed.finish()
        }
    }

    private func begin(in format: AVAudioFormat) {
        queue.async { [self] in
            self.format = format
            waiting.forEach(hand)
            waiting = []
            if isOver { finish() }
        }
    }

    /// As with the other recognition, a moment of quiet after the last word makes sure of it: see `RecognitionSound`.
    private func finish() {
        if let lastPiece, let silence = RecognitionSound.silence(in: lastPiece) { hand(silence) }
        feed.finish()
    }

    private func hand(_ piece: AVAudioPCMBuffer) {
        guard let format, piece.frameLength > 0 else { return }
        if lastPiece != piece.format {
            converter = piece.format == format ? nil : AVAudioConverter(from: piece.format, to: format)
            converter?.primeMethod = .none
            lastPiece = piece.format
        }
        guard let converter else {
            if piece.format == format { feed.yield(AnalyzerInput(buffer: piece)) }
            return
        }
        let room = AVAudioFrameCount(Double(piece.frameLength) * format.sampleRate / piece.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var isGiven = false
        var problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            guard !isGiven else {
                status.pointee = .noDataNow
                return nil
            }
            isGiven = true
            status.pointee = .haveData
            return piece
        }
        if problem == nil, out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
    }
}
