import AVFoundation
import CoreMedia
import Speech
import CloudyCore

/// Always-on voice using Apple's long-form on-device transcriber (SpeechAnalyzer).
/// It keeps listening through pauses; Cloudy acts when your *voice* goes quiet, not when the text pauses.
@MainActor
final class Voice {
    var onPartial: ((String) -> Void)?
    var onUtterance: ((String) -> Void)?
    /// A short pause mid-speech: you may be done. Lets the AI start thinking early.
    var onPause: ((String) -> Void)?
    private var pausedText = ""
    var onLevel: ((Double) -> Void)?
    var onError: ((String) -> Void)?
    private(set) var running = false
    /// Counts starts, so a slow start that was paused can tell it is out of date.
    private var session = 0

    static var authorized: Bool { LegacyVoice.authorized }
    static func requestAccess(_ done: @escaping @Sendable (Bool) -> Void) { LegacyVoice.requestAccess(done) }

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var timer: Timer?
    private var legacy: LegacyVoice?
    /// One watcher only; a second one would restart listening twice and lose words.
    private var configObserver: NSObjectProtocol?

    // Transcript state
    private var finalized = ""
    private var volatile = ""
    private var changedAt = Date()
    private var utteranceStart: Date?
    private var committedThrough = CMTime.zero
    private var finalizedThrough = CMTime.zero

    // Voice activity (from the mic itself)
    private var lastVoice = Date.distantPast
    nonisolated(unsafe) private var noiseFloor: Float = 0.01
    nonisolated(unsafe) private var samplesFed: Int64 = 0
    nonisolated(unsafe) private var feedRate: Double = 16000

    private var full: String {
        [finalized, volatile].filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    func start() {
        guard !running else { return }
        guard Self.authorized else { onError?("Allow Microphone and Speech Recognition"); return }
        guard SpeechTranscriber.isAvailable else { startLegacy(); return }
        running = true
        session += 1
        let mine = session
        Task { await startAnalyzer(mine) }
    }

    func stop() {
        running = false
        timer?.invalidate(); timer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish(); input = nil
        resultsTask?.cancel(); resultsTask = nil
        if let a = analyzer { Task { await a.cancelAndFinishNow() } }
        analyzer = nil
        legacy?.stop(); legacy = nil
        finalized = ""; volatile = ""; utteranceStart = nil; pausedText = ""
        // The next session's audio clock starts at zero again. Keeping these would make it ignore
        // everything you say until it has listened longer than the last session did.
        committedThrough = .zero; finalizedThrough = .zero
        onLevel?(0)
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.start() }
    }

    private func startLegacy() {
        let l = LegacyVoice()
        l.onPartial = onPartial; l.onUtterance = onUtterance; l.onPause = onPause; l.onLevel = onLevel; l.onError = onError
        legacy = l
        running = true
        l.start()
    }

    // MARK: - Analyzer

    private func startAnalyzer(_ mine: Int) async {
        do {
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) ?? Locale(identifier: "en-US")
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
                onError?("Getting voice ready…")
                try await req.downloadAndInstall()
            }
            guard running, mine == session else { return }
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t])
            let context = AnalysisContext()
            context.contextualStrings[.general] = ["Cloudy", "hey Cloudy", "new tab", "scroll up", "scroll down",
                                                   "tab four", "YouTube", "Instagram", "Spotify", "WhatsApp", "Discord", "Downloads"]
            let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
            let a = SpeechAnalyzer(modules: [t])
            try? await a.setContext(context)
            try await a.prepareToAnalyze(in: format)
            try await a.start(inputSequence: stream)
            // Paused (and maybe resumed) while this was getting ready: leave it to the newer session.
            guard running, mine == session else { await a.cancelAndFinishNow(); return }
            analyzer = a; transcriber = t; input = cont
            try startMic(target: format)
            resultsTask = Task { [weak self] in await self?.readResults(t, mine) }
            timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            if let o = configObserver { NotificationCenter.default.removeObserver(o) }
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.restart() }
            }
            onError?("")
            Log.write("voice: SpeechAnalyzer ready (\(locale.identifier))")
        } catch {
            guard mine == session else { return }
            Log.write("voice: analyzer failed (\(error)); using legacy recognizer")
            running = false
            startLegacy()
        }
    }

    private func startMic(target: AVAudioFormat?) throws {
        let node = engine.inputNode
        let inFormat = node.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw RPCError(message: "No microphone") }
        let outFormat = target ?? inFormat
        let converter = outFormat == inFormat ? nil : AVAudioConverter(from: inFormat, to: outFormat)
        feedRate = outFormat.sampleRate
        samplesFed = 0
        let cont = input
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            // Level + voice activity
            var level: Float = 0
            if let ch = buffer.floatChannelData?[0] {
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                for i in stride(from: 0, to: n, by: 2) { sum += ch[i] * ch[i] }
                level = sqrt(sum / Float(max(1, n / 2)))
            }
            let floor = self.noiseFloor
            self.noiseFloor = level < floor ? floor * 0.9 + level * 0.1 : floor + (level - floor) * 0.002
            let speaking = level > max(0.012, self.noiseFloor * 2.6)
            // Feed the transcriber
            var out = buffer
            if let converter {
                let cap = AVAudioFrameCount(Double(buffer.frameLength) * outFormat.sampleRate / inFormat.sampleRate) + 32
                guard let converted = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
                var fed = false
                var err: NSError?
                converter.convert(to: converted, error: &err) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true; status.pointee = .haveData; return buffer
                }
                out = converted
            }
            let start = CMTime(value: self.samplesFed, timescale: CMTimeScale(self.feedRate))
            self.samplesFed += Int64(out.frameLength)
            cont?.yield(AnalyzerInput(buffer: out, bufferStartTime: start))
            let shown = min(1, level * 14)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if speaking { self.lastVoice = Date() }
                self.onLevel?(Double(shown))
            }
        }
        engine.prepare()
        try engine.start()
    }

    private func readResults(_ t: SpeechTranscriber, _ mine: Int) async {
        do {
            for try await r in t.results {
                guard mine == session, running else { return }
                let text = Self.newWords(r.text, in: r.range, after: committedThrough)
                if text.isEmpty, committedThrough > .zero, r.range.start < committedThrough { continue }
                if r.isFinal {
                    // A final can re-cover audio we already finalized; keep only new audio.
                    guard r.range.end > finalizedThrough else { continue }
                    if !text.isEmpty { finalized = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ") }
                    finalizedThrough = r.range.end
                    volatile = ""
                } else {
                    // Drafts for audio that is already final are stale; ignore them.
                    if r.range.start < finalizedThrough { continue }
                    volatile = text
                }
                if utteranceStart == nil && !full.isEmpty { utteranceStart = Date() }
                changedAt = Date()
                if !full.isEmpty { onPartial?(full) }
            }
        } catch {
            Log.write("voice results ended: \(error)")
            if running, mine == session { restart() }
        }
    }

    /// Leaves out words we already acted on. One result can hold those and what you said next,
    /// so this goes by the time of each word rather than dropping the whole result.
    private static func newWords(_ text: AttributedString, in range: CMTimeRange, after done: CMTime) -> String {
        var out = ""
        if done > .zero, range.start < done {
            for run in text.runs {
                guard let t = run.audioTimeRange, CMTimeAdd(t.start, CMTimeMultiplyByFloat64(t.duration, multiplier: 0.5)) > done else { continue }
                out += String(text[run.range].characters)
            }
        } else { out = String(text.characters) }
        // A stray full stop heard in silence isn't speech.
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " .,\n"))
    }

    /// Acts when you've stopped talking: quick for commands, a little longer for sentences.
    private func tick() {
        let said = full
        guard running, !said.isEmpty else { return }
        let now = Date()
        let cleaned = Wake.split(said).rest
        let instant = IntentParser.settleDelay(for: cleaned)
        let settle = instant ?? (IntentParser.soundsFinished(cleaned) ? 0.75 : IntentParser.soundsUnfinished(cleaned) ? 1.7 : 1.0)
        let voiceQuiet = now.timeIntervalSince(lastVoice)
        let textQuiet = now.timeIntervalSince(changedAt)
        let tooLong = now.timeIntervalSince(utteranceStart ?? now) > 25
        if (voiceQuiet >= settle && textQuiet >= min(settle, 0.25)) || tooLong {
            commit(said)
        } else if voiceQuiet >= 0.3, textQuiet >= 0.2, said != pausedText {
            pausedText = said
            onPause?(said)
        }
    }

    private func commit(_ said: String) {
        committedThrough = CMTime(value: samplesFed, timescale: CMTimeScale(feedRate))
        finalized = ""; volatile = ""; utteranceStart = nil; pausedText = ""
        // Room talk isn't written down.
        let ours = Wake.split(said).woke || IntentParser.parse(said) != nil || IntentParser.looksLikeRequest(said) || IntentParser.isScreenCommand(said)
        Log.write(ours ? "heard: \(said)" : "heard: (room talk, \(said.split(separator: " ").count) words)")
        onUtterance?(said)
    }
}
