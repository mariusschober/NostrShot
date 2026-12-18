import Foundation
import Testing

@testable import NostrBar

@MainActor
struct DictationTests {
    @Test func dismissalDuringSpeechPermissionDoesNotRequestMicrophone() async {
        let speechPermission = PendingPermission()
        let capture = CaptureProbe()
        var microphoneRequests = 0
        var errors: [String] = []
        let controller = DictationController(backend: .init(
            requestSpeech: { await speechPermission.request() },
            requestMicrophone: {
                microphoneRequests += 1
                return true
            },
            capture: capture.start
        ))
        controller.onUnavailable = { errors.append($0) }

        let start = Task { await controller.start() }
        await speechPermission.waitForRequest()
        await controller.start()
        controller.stop()
        speechPermission.resolve(true)
        await start.value

        #expect(speechPermission.requestCount == 1)
        #expect(microphoneRequests == 0)
        #expect(capture.callbacks.isEmpty)
        #expect(errors.isEmpty)
        #expect(!controller.isListening)
    }

    @Test func oldMicrophonePermissionCannotStartOrStopReopenedSession() async {
        let firstMicrophoneRequest = PendingPermission()
        let capture = CaptureProbe()
        var microphoneRequests = 0
        let controller = DictationController(backend: .init(
            requestSpeech: { true },
            requestMicrophone: {
                microphoneRequests += 1
                if microphoneRequests == 1 { return await firstMicrophoneRequest.request() }
                return true
            },
            capture: capture.start
        ))

        let closing = Task { await controller.start() }
        await firstMicrophoneRequest.waitForRequest()
        controller.stop()
        await controller.start()
        firstMicrophoneRequest.resolve(true)
        await closing.value

        #expect(controller.isListening)
        #expect(capture.callbacks.count == 1)
        #expect(capture.stopCount == 0)
        controller.stop()
    }

    @Test func denialReportsFailureAndAllowsAnotherAttempt() async {
        let capture = CaptureProbe()
        let permission = PendingPermission()
        var errors: [String] = []
        let controller = DictationController(backend: .init(
            requestSpeech: { true },
            requestMicrophone: { await permission.request() },
            capture: capture.start
        ))
        controller.onUnavailable = { errors.append($0) }

        let denied = Task { await controller.start() }
        await permission.waitForRequest()
        permission.resolve(false)
        await denied.value
        #expect(!controller.isListening)
        #expect(capture.callbacks.isEmpty)
        #expect(errors.count == 1)

        await controller.start()
        #expect(controller.isListening)
        controller.stop()
    }

    @Test func finalResultEndsCaptureAndLateCallbacksCannotTouchTheNextSession() async throws {
        let capture = CaptureProbe()
        let controller = capture.makeController()
        var transcripts: [String] = []
        var errors: [String] = []
        var finishes = 0
        controller.onUpdate = { transcripts.append($0) }
        controller.onUnavailable = { errors.append($0) }
        controller.onFinished = {
            #expect(!controller.isListening)
            #expect(capture.stopCount == 1)
            finishes += 1
        }

        await controller.start()
        let first = try #require(capture.callbacks.first)
        first(.partial("first"))
        first(.final("first sentence"))
        #expect(!controller.isListening)
        #expect(finishes == 1)

        await controller.start()
        let second = try #require(capture.callbacks.last)
        first(.interrupted("late error"))
        first(.final("late transcript"))
        second(.partial("next"))
        #expect(controller.isListening)
        #expect(transcripts == ["first", "first sentence", "next"])
        #expect(errors.isEmpty)
        #expect(finishes == 1)
        #expect(controller.stop() == "next")
        second(.partial("late after manual stop"))
        #expect(controller.transcript == "next")
        #expect(capture.stopCount == 2)
    }

    @Test func interruptionEndsCaptureAndKeepsTheLastTranscript() async throws {
        let capture = CaptureProbe()
        let controller = capture.makeController()
        var errors: [String] = []
        controller.onUnavailable = {
            #expect(!controller.isListening)
            #expect(capture.stopCount == 1)
            errors.append($0)
        }

        await controller.start()
        let receive = try #require(capture.callbacks.first)
        receive(.partial("usable words"))
        receive(.interrupted("Input changed"))
        receive(.interrupted("Duplicate"))
        receive(.partial("stale"))

        #expect(controller.transcript == "usable words")
        #expect(errors == ["Input changed"])
    }

    @MainActor
    private final class PendingPermission {
        private var reply: CheckedContinuation<Bool, Never>?
        private var didRequest: CheckedContinuation<Void, Never>?
        private(set) var requestCount = 0

        func request() async -> Bool {
            requestCount += 1
            guard requestCount == 1 else { return true }
            return await withCheckedContinuation { continuation in
                reply = continuation
                didRequest?.resume()
                didRequest = nil
            }
        }

        func waitForRequest() async {
            guard reply == nil else { return }
            await withCheckedContinuation { didRequest = $0 }
        }

        func resolve(_ granted: Bool) {
            reply?.resume(returning: granted)
            reply = nil
        }
    }

    @MainActor
    private final class CaptureProbe {
        private(set) var callbacks: [@MainActor (DictationController.Event) -> Void] = []
        private(set) var stopCount = 0

        func start(_ receive: @escaping @MainActor (DictationController.Event) -> Void) -> (() -> Void) {
            callbacks.append(receive)
            return { self.stopCount += 1 }
        }

        func makeController() -> DictationController {
            DictationController(backend: .init(requestSpeech: { true }, requestMicrophone: { true }, capture: start))
        }
    }
}
