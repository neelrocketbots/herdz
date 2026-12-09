import Foundation
import AVFoundation
import Speech
import UIKit

/// How a touch on the mic turns into dictation. Hold to talk and let go to keep the text; while holding, slide
/// left to cancel or up to lock (hands free; a tap then ends it). A quick tap starts it the same way as a lock, so
/// one tap starts and the next tap ends (also what VoiceOver's double-tap does). Nothing here sends (see `DictationSend`).
struct DictationGesture: Equatable {
    enum Phase: Equatable {
        case idle
        /// The finger is down and the mic records.
        case holding
        /// Slid up, or started by a quick tap: records until the next tap.
        case locked
    }
    enum Effect: Equatable { case none, start, stop, cancel, lock }

    /// Leftward travel that cancels, upward travel that locks (points).
    static let cancelDistance: Double = 90
    static let lockDistance: Double = 70
    /// A press shorter than this is a tap: it starts dictation and leaves it running.
    static let tapDuration: TimeInterval = 0.3

    private(set) var phase: Phase = .idle
    /// The phase the current press began in: a press that began while locked is the tap that ends it.
    private var pressBeganIn: Phase?

    /// How far the current hold has slid toward cancel, 0 to 1 (the hint fades with it).
    private(set) var cancelProgress: Double = 0

    mutating func touchDown() -> Effect {
        guard pressBeganIn == nil else { return .none }
        pressBeganIn = phase
        if phase == .idle { phase = .holding; cancelProgress = 0; return .start }
        return .none
    }

    mutating func drag(dx: Double, dy: Double) -> Effect {
        guard pressBeganIn == .idle, phase == .holding else { return .none }
        cancelProgress = min(1, max(0, -dx / Self.cancelDistance))
        if dx <= -Self.cancelDistance { phase = .idle; cancelProgress = 0; return .cancel }
        if dy <= -Self.lockDistance { phase = .locked; cancelProgress = 0; return .lock }
        return .none
    }

    mutating func touchUp(heldFor: TimeInterval) -> Effect {
        guard let began = pressBeganIn else { return .none }
        pressBeganIn = nil
        switch (began, phase) {
        case (.idle, .holding):
            if heldFor < Self.tapDuration { phase = .locked; return .none }
            phase = .idle
            return .stop
        case (.locked, .locked):
            phase = .idle
            return .stop
        default:
            return .none        // locked or cancelled during this press
        }
    }

    /// The Cancel button while locked, or the recogniser gave up.
    mutating func cancel() -> Effect {
        pressBeganIn = nil
        cancelProgress = 0
        guard phase != .idle else { return .none }
        phase = .idle
        return .cancel
    }

    /// VoiceOver's activate: start, or end a running dictation.
    mutating func toggle() -> Effect {
        pressBeganIn = nil
        switch phase {
        case .idle: phase = .locked; return .start
        case .holding, .locked: phase = .idle; return .stop
        }
    }
}

/// Settings › Chat › Send after dictation: a dictation that ended with `.stop` (let go, or the tap that ends a locked
/// one) sends the draft through the usual send. Never a cancel, nothing heard, offline, or while a prompt blocks
/// (the text stays in the draft); while Claude works the send queues like any other.
enum DictationSend {
    static func shouldSend(enabled: Bool, effect: DictationGesture.Effect, spoken: String, isOnline: Bool, isBlocked: Bool) -> Bool {
        guard enabled, effect == .stop, isOnline, !isBlocked else { return false }
        return !spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Dictated text goes into the draft after what was typed, and can be taken back while the draft is as it left it.
struct DictationUndo: Equatable {
    /// The draft before the dictation.
    let before: String
    /// The draft with the dictation in it.
    let after: String
    /// How long the dictation ran, for "Dictated 0:09".
    let duration: TimeInterval

    /// `draft` with `spoken` appended: after a space unless the draft is empty or already ends in whitespace.
    static func merge(_ draft: String, _ spoken: String) -> String {
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return draft }
        guard let last = draft.last else { return spoken }
        return draft + (last.isWhitespace ? "" : " ") + spoken
    }

    /// Undo is offered only while the draft still is what the dictation left: after an edit it would drop typing.
    func canUndo(current: String) -> Bool { current == after && before != after }

    /// "0:09".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// On-device speech to text for the composer (`SFSpeechRecognizer` with `requiresOnDeviceRecognition`, so audio
/// never leaves the phone). Records only between `start` and `finish`/`cancel`; the caller puts the text in the draft.
@MainActor @Observable
final class Dictation {
    enum Problem: Equatable {
        /// Microphone or speech recognition turned off for Herdz in Settings.
        case denied
        /// No on-device recogniser for this language on this iPhone.
        case unavailable
    }

    private(set) var isRecording = false
    /// What has been heard so far; the last words may still change.
    private(set) var transcript = ""
    /// Recent input levels, 0 to 1, oldest first (the waveform).
    private(set) var levels: [Float] = []
    private(set) var startedAt: Date?
    /// Why the mic can't be used, shown as a notice in the composer until dismissed.
    var problem: Problem?

    static let levelCount = 32

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var finalTranscript: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var heardFinal = false

    #if DEBUG
    /// Screenshot state (`-herdzPreviewDictation recording`).
    func previewRecording(transcript: String, levels: [Float], since: Date) {
        isRecording = true; self.transcript = transcript; self.levels = levels; startedAt = since
    }
    #endif

    /// Asks for the microphone and speech permissions if not yet decided. True when both are granted and an
    /// on-device recogniser exists; otherwise sets `problem`. The first ask shows the system alerts, so a hold
    /// that triggered them does not start recording.
    func prepare() async -> (ready: Bool, asked: Bool) {
        var asked = false
        switch AVAudioApplication.shared.recordPermission {
        case .denied: problem = .denied; return (false, false)
        case .undetermined:
            asked = true
            guard await AVAudioApplication.requestRecordPermission() else { problem = .denied; return (false, true) }
        default: break
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: problem = .denied; return (false, asked)
        case .notDetermined:
            asked = true
            let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            guard status == .authorized else { problem = .denied; return (false, true) }
        default: break
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            problem = .unavailable; return (false, asked)
        }
        _ = recognizer
        problem = nil
        return (true, asked)
    }

    func start() throws {
        guard !isRecording else { return }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            problem = .unavailable; return
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        generation += 1
        let gen = generation
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: Self.tap(request: request) { [weak self] level in
            Task { @MainActor in self?.push(level: level, generation: gen) }
        })
        engine.prepare()
        try engine.start()

        task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] text, isFinal in
            Task { @MainActor in self?.heard(text, isFinal: isFinal, generation: gen) }
        })
        self.engine = engine
        self.request = request
        transcript = ""
        heardFinal = false
        levels = []
        startedAt = .now
        isRecording = true
    }

    /// Stops listening and returns everything heard, waiting up to a second for the recogniser's last words.
    func finish() async -> String {
        guard isRecording else { return "" }
        stopAudio()
        request?.endAudio()
        if !heardFinal {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                finalTranscript = c
                Task { try? await Task.sleep(for: .seconds(1)); self.resumeFinal() }
            }
        }
        let text = transcript
        tearDown()
        return text
    }

    /// Stops listening and drops what was heard.
    func cancel() {
        guard isRecording else { return }
        stopAudio()
        task?.cancel()
        resumeFinal()
        tearDown()
    }

    private func push(level: Float, generation gen: Int) {
        guard gen == generation, isRecording else { return }
        levels.append(level)
        if levels.count > Self.levelCount { levels.removeFirst(levels.count - Self.levelCount) }
    }

    private func heard(_ text: String?, isFinal: Bool, generation gen: Int) {
        guard gen == generation else { return }
        if let text { transcript = text }
        if isFinal || text == nil { heardFinal = true; resumeFinal() }
    }

    private func resumeFinal() {
        finalTranscript?.resume()
        finalTranscript = nil
    }

    private func stopAudio() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func tearDown() {
        generation += 1
        task = nil
        request = nil
        isRecording = false
        startedAt = nil
        levels = []
        transcript = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Built outside the main actor: the audio thread calls it.
    nonisolated private static func tap(request: SFSpeechAudioBufferRecognitionRequest,
                                        level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        nonisolated(unsafe) let request = request
        return { buffer, _ in
            request.append(buffer)
            level(Self.level(buffer))
        }
    }

    /// Built outside the main actor: the recogniser calls it on its own queue. Nil text: it ended with nothing.
    nonisolated private static func results(_ deliver: @escaping @Sendable (String?, Bool) -> Void)
        -> (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            if let result { deliver(result.bestTranscription.formattedString, result.isFinal) }
            else if error != nil { deliver(nil, true) }
        }
    }

    /// Loudness of a buffer, 0 to 1 (RMS in dB, -50 dB to 0).
    nonisolated static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return normalized(rms: (sum / Float(n)).squareRoot())
    }

    nonisolated static func normalized(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db + 50) / 50))
    }
}
