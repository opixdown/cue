import AVFoundation
import Speech

/// Streams the microphone into Apple's speech recognizer (on-device when available)
/// and reports recognized words plus a 0...1 input level. Callbacks arrive on the main thread.
final class SpeechTracker {
    var onWords: (([String]) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onFailure: ((String) -> Void)?
    var contextualStrings: [String] = []

    private(set) var isRunning = false
    private(set) var onDevice = false

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var taskStarted = Date()
    private var quickEnds = 0
    private var rolloverTimer: Timer?
    private var configObserver: NSObjectProtocol?

    static func requestPermissions(speech: Bool, _ done: @escaping (String?) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { micOK in
            guard micOK else {
                DispatchQueue.main.async {
                    done("Mic access is off. Turn it on in System Settings > Privacy & Security > Microphone.")
                }
                return
            }
            guard speech else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    done(status == .authorized ? nil :
                        "Speech Recognition is off. Turn it on in System Settings > Privacy & Security > Speech Recognition.")
                }
            }
        }
    }

    /// With `recognize` off, only the mic level is reported (used to pause when you go quiet).
    func start(recognize: Bool) throws {
        guard !isRunning else { return }
        recognizer = nil
        if recognize {
            let r = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            guard let r, r.isAvailable else { throw TrackerError("Speech recognition isn't available right now.") }
            recognizer = r
            onDevice = r.supportsOnDeviceRecognition
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw TrackerError("No microphone found.") }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: makeTap())
        engine.prepare()
        try engine.start()

        isRunning = true
        quickEnds = 0
        beginTask()

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // Mic changed (AirPods connected, etc.): rebuild the audio graph.
            guard let self, self.isRunning else { return }
            let recognize = self.recognizer != nil
            self.stop()
            try? self.start(recognize: recognize)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        rolloverTimer?.invalidate()
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        request?.endAudio()
        request = nil
        lock.unlock()
        task?.cancel()
        task = nil
    }

    private func makeTap() -> AVAudioNodeTapBlock {
        return { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let req = self.request
            self.lock.unlock()
            req?.append(buffer)
            let level = SpeechTracker.level(of: buffer)
            DispatchQueue.main.async { self.onLevel?(level) }
        }
    }

    private func beginTask() {
        guard isRunning, let recognizer else { return }
        task?.cancel()
        generation += 1
        let gen = generation

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.addsPunctuation = false
        req.contextualStrings = Array(contextualStrings.prefix(100))
        if onDevice { req.requiresOnDeviceRecognition = true }

        lock.lock()
        let old = request
        request = req
        lock.unlock()
        old?.endAudio()

        taskStarted = Date()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let words = result?.bestTranscription.segments.map(\.substring) ?? []
            let finished = error != nil || (result?.isFinal ?? false)
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.isRunning else { return }
                if !words.isEmpty { self.onWords?(words) }
                if finished { self.taskEnded(error: error, gen: gen) }
            }
        }

        // Server recognition caps a request at about a minute, so roll over early.
        rolloverTimer?.invalidate()
        rolloverTimer = Timer.scheduledTimer(withTimeInterval: onDevice ? 240 : 50, repeats: false) { [weak self] _ in
            guard let self, gen == self.generation else { return }
            self.beginTask()
        }
    }

    private func taskEnded(error: Error?, gen: Int) {
        let quick = Date().timeIntervalSince(taskStarted) < 1.5
        quickEnds = quick ? quickEnds + 1 : 0
        if quickEnds >= 5 {
            let reason = error?.localizedDescription ?? "unknown error"
            stop()
            onFailure?("Speech recognition keeps stopping (\(reason)).")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (quick ? 0.5 : 0.05)) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.beginTask()
        }
    }

    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let db = 20 * log10(max(sqrt(sum / Float(n)), 1e-7))
        return max(0, min(1, (db + 60) / 60))
    }
}

struct TrackerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
