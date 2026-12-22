import Accelerate
import AVFoundation
import Foundation
@preconcurrency import Speech

/// On-device streaming dictation via Apple's Speech framework.
@MainActor
final class DictationController {
    enum Event: Sendable {
        case partial(String)
        case final(String)
        case interrupted(String)
        /// How loud the voice is right now, from 0 to 1.
        case level(Float)
    }

    struct Backend {
        let requestSpeech: @MainActor () async -> Bool
        let requestMicrophone: @MainActor () async -> Bool
        let capture: @MainActor (@escaping @MainActor (Event) -> Void) throws -> (() -> Void)
    }

    private let backend: Backend
    private var session: UUID?
    private var endCapture: (() -> Void)?
    private(set) var transcript = ""
    var isListening: Bool { endCapture != nil }
    /// True while macOS asks for the microphone or speech recognition.
    var isAsking: Bool { session != nil && endCapture == nil }

    var onUpdate: ((String) -> Void)?
    var onUnavailable: ((String) -> Void)?
    var onFinished: (() -> Void)?
    var onLevel: ((Float) -> Void)?

    init(backend: Backend? = nil) {
        self.backend = backend ?? Backend(
            requestSpeech: Self.requestSpeechPermission,
            requestMicrophone: Self.requestMicrophonePermission,
            capture: Self.captureAudio
        )
    }

    /// Reserves the session before requesting permission so a second start cannot overlap it.
    func start() async {
        guard session == nil, !Task.isCancelled else { return }
        let id = UUID()
        session = id
        transcript = ""

        let speechGranted = await backend.requestSpeech()
        guard canContinue(id) else { return }
        guard speechGranted else {
            fail("Allow speech recognition in System Settings to dictate.", session: id)
            return
        }

        let microphoneGranted = await backend.requestMicrophone()
        guard canContinue(id) else { return }
        guard microphoneGranted else {
            fail("Allow microphone access in System Settings to dictate.", session: id)
            return
        }

        do {
            let endCapture = try backend.capture { [weak self] event in
                self?.receive(event, session: id)
            }
            // A backend can report a terminal event while creating the capture.
            if session == id {
                self.endCapture = endCapture
            } else {
                endCapture()
            }
        } catch {
            fail(error.localizedDescription, session: id)
        }
    }

    /// Invalidates pending permission and recognition callbacks before releasing the microphone.
    @discardableResult
    func stop() -> String {
        session = nil
        let endCapture = endCapture
        self.endCapture = nil
        endCapture?()
        return transcript
    }

    private func canContinue(_ id: UUID) -> Bool {
        guard session == id else { return false }
        guard !Task.isCancelled else {
            stop()
            return false
        }
        return true
    }

    private func receive(_ event: Event, session id: UUID) {
        guard session == id else { return }
        switch event {
        case .partial(let text):
            updateTranscript(text)
        case .final(let text):
            updateTranscript(text)
            guard session == id else { return }
            stop()
            onFinished?()
        case .interrupted(let message):
            fail(message, session: id)
        case .level(let level):
            onLevel?(level)
        }
    }

    private func updateTranscript(_ text: String) {
        guard !text.isEmpty, text != transcript else { return }
        transcript = text
        onUpdate?(text)
    }

    private func fail(_ message: String, session id: UUID) {
        guard session == id else { return }
        stop()
        onUnavailable?(message)
    }

    // MARK: - Apple Speech

    private enum CaptureError: LocalizedError {
        case unsupportedLanguage
        case recognizerUnavailable
        case microphoneUnavailable
        case invalidInputFormat

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage: "On-device dictation isn't available for this language."
            case .recognizerUnavailable: "Speech recognition is currently unavailable."
            case .microphoneUnavailable: "Couldn't access the microphone."
            case .invalidInputFormat: "No microphone input available."
            }
        }
    }

    private static func captureAudio(
        receive: @escaping @MainActor (Event) -> Void
    ) throws -> (() -> Void) {
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            throw CaptureError.unsupportedLanguage
        }
        guard recognizer.isAvailable else { throw CaptureError.recognizerUnavailable }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true

        let engine = AVAudioEngine()
        let input = engine.inputNode
        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw CaptureError.microphoneUnavailable
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            engine.stop()
            throw CaptureError.invalidInputFormat
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable buffer, _ in
            request.append(buffer)
            let level = loudness(of: buffer)
            DispatchQueue.main.async { receive(.level(level)) }
        }

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { @Sendable _ in
            DispatchQueue.main.async {
                receive(.interrupted("Dictation stopped because the audio input changed."))
            }
        }
        let task = recognizer.recognitionTask(with: request) { @Sendable result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failed = error != nil
            DispatchQueue.main.async {
                if isFinal {
                    receive(.final(text ?? ""))
                    return
                }
                if let text { receive(.partial(text)) }
                if failed { receive(.interrupted("Dictation was interrupted.")) }
            }
        }

        return {
            NotificationCenter.default.removeObserver(observer)
            input.removeTap(onBus: 0)
            engine.stop()
            request.endAudio()
            task.cancel()
        }
    }

    /// Maps the usual range of speech, about -50 to -12 dB, onto 0 to 1.
    private nonisolated static func loudness(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var mean: Float = 0
        vDSP_rmsqv(samples, buffer.stride, &mean, vDSP_Length(buffer.frameLength))
        return min(max((20 * log10(max(mean, 1e-6)) + 50) / 38, 0), 1)
    }

    private static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
