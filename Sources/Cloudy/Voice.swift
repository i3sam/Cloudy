import AVFoundation
import Speech
import CloudyCore

/// Always-on, on-device speech. Commands fire the moment you stop talking.
@MainActor
final class LegacyVoice {
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var changedAt = Date()
    private var timer: Timer?
    private var generation = 0
    private(set) var running = false
    nonisolated(unsafe) private var feed: SFSpeechAudioBufferRecognitionRequest?
    nonisolated(unsafe) private var levelSink: ((Float) -> Void)?

    /// Live words while speaking.
    var onPartial: ((String) -> Void)?
    /// A finished utterance.
    var onUtterance: ((String) -> Void)?
    /// A short pause mid-speech: you may be done. Lets the AI start thinking early.
    var onPause: ((String) -> Void)?
    private var pausedText = ""
    var onLevel: ((Double) -> Void)?
    var onError: ((String) -> Void)?

    static var authorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestAccess(_ done: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { mic in
            SFSpeechRecognizer.requestAuthorization { s in done(mic && s == .authorized) }
        }
    }

    func start() {
        guard !running else { return }
        guard Self.authorized else { onError?("Allow Microphone and Speech Recognition"); return }
        guard let recognizer, recognizer.isAvailable else { onError?("Speech recognition unavailable"); return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { onError?("No microphone found"); return }
        levelSink = { [weak self] level in Task { @MainActor in self?.onLevel?(Double(level)) } }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.feed?.append(buffer)
            if let ch = buffer.floatChannelData?[0] {
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                for i in stride(from: 0, to: n, by: 4) { sum += ch[i] * ch[i] }
                let rms = sqrt(sum / Float(max(1, n / 4)))
                self.levelSink?(min(1, rms * 12))
            }
        }
        engine.prepare()
        do { try engine.start() } catch { onError?("Microphone busy"); return }
        running = true
        newRequest()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restart() }
        }
    }

    func stop() {
        running = false
        timer?.invalidate(); timer = nil
        task?.cancel(); task = nil
        request?.endAudio(); request = nil; feed = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        text = ""
        onLevel?(0)
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.start() }
    }

    private func newRequest() {
        task?.cancel()
        request?.endAudio()
        generation += 1
        let gen = generation
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        if recognizer?.supportsOnDeviceRecognition == true { r.requiresOnDeviceRecognition = true }
        r.taskHint = .dictation
        r.addsPunctuation = false
        r.contextualStrings = ["Cloudy", "Hey Cloudy", "tab four", "scroll up", "new tab", "scroll down", "scroll up", "dark mode", "YouTube", "Spotify"]
        request = r
        feed = r
        text = ""
        pausedText = ""
        task = recognizer?.recognitionTask(with: r) { [weak self] result, error in
            let said = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, self.generation == gen, self.running else { return }
                if let said, said != self.text {
                    self.text = said
                    self.changedAt = Date()
                    self.onPartial?(said)
                }
                if final { self.commit() }
                else if error != nil {
                    // Recognition sessions time out on silence; start a fresh one.
                    if !self.text.isEmpty { self.commit() } else { self.newRequest() }
                }
            }
        }
    }

    /// Decides when you've finished: fast for known commands, a bit longer for requests.
    private func tick() {
        guard running, !text.isEmpty else { return }
        let quiet = Date().timeIntervalSince(changedAt)
        let cleaned = Wake.split(text).rest
        let settle = IntentParser.settleDelay(for: cleaned)
        if quiet >= (settle ?? 1.0) { commit(); return }
        if settle == nil, quiet >= 0.4, pausedText != text { pausedText = text; onPause?(text) }
    }

    private func commit() {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        newRequest()
        if !said.isEmpty { onUtterance?(said) }
    }
}
