import Foundation
import os

enum RelayState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
}

/// One socket for one connection generation. Its callbacks may arrive after cancellation.
protocol RelayTransport: Sendable {
    func start()
    func cancel()
    func send(_ message: String) async throws
    func receive() async throws -> Data
    func ping(completion: @escaping @Sendable (Bool) -> Void)
}

typealias RelayTransportFactory = @Sendable (
    URL, @escaping @Sendable () -> Void, @escaping @Sendable () -> Void
) -> any RelayTransport

actor RelayConnection {
    enum PublishResult: Equatable, Sendable {
        case accepted(String)
        case rejected(String)
        case unreachable
    }

    private struct Availability {
        var state: RelayState = .disconnected
        var retired = false
    }

    private struct Waiter {
        let continuation: CheckedContinuation<PublishResult, Never>
        let deadline: ContinuousClock.Instant
        let timeout: Task<Void, Never>
    }

    private struct PendingPublish {
        let message: String
        var waiters: [UUID: Waiter] = [:]
        var sendTask: Task<Void, Never>?
    }

    let url: URL
    private let makeTransport: RelayTransportFactory
    private let onStateChange: @Sendable () -> Void
    private let probeTimeout: Duration
    private let availability = OSAllocatedUnfairLock(initialState: Availability())
    private let log = Logger(subsystem: AppConstants.loggingSubsystem, category: "relay")

    private var transport: (any RelayTransport)?
    private var generation: UUID?
    private var receiveTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var probeID: UUID?
    private var openingTimeout: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    /// A resting connection stays closed until something needs it.
    private var resting = false
    private var lastHeard = ContinuousClock.now
    private var pending: [String: PendingPublish] = [:]

    nonisolated var state: RelayState { availability.withLock { $0.state } }
    nonisolated private var isRetired: Bool { availability.withLock { $0.retired } }

    init(
        url: URL,
        makeTransport: @escaping RelayTransportFactory = RelayWebSocket.make,
        probeTimeout: Duration = .seconds(3),
        onStateChange: @escaping @Sendable () -> Void = {}
    ) {
        self.url = url
        self.makeTransport = makeTransport
        self.probeTimeout = probeTimeout
        self.onStateChange = onStateChange
    }

    func connect() {
        guard !isRetired, state == .disconnected else { return }
        reconnectTask?.cancel()
        reconnectTask = nil

        let generation = UUID()
        self.generation = generation
        let socket = makeTransport(
            url,
            { [weak self] in Task { await self?.handleOpen(generation) } },
            { [weak self] in Task { await self?.handleClose(generation) } }
        )
        transport = socket
        setState(.connecting)
        openingTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            await self?.handleOpeningTimeout(generation)
        }
        socket.start()
    }

    /// Synchronously retires a connection when it leaves the configured pool.
    nonisolated func retire() {
        availability.withLock { $0.retired = true }
    }

    func shutdown() {
        retire()
        reconnectTask?.cancel()
        reconnectTask = nil
        teardown()
    }

    /// Closes the socket once no note is waiting for an answer, and leaves it closed.
    func rest() {
        resting = true
        reconnectTask?.cancel()
        reconnectTask = nil
        closeIfDone()
    }

    /// Opens the socket, or checks one that is still open. Leaves an opening in progress alone.
    func wake() {
        guard !isRetired else { return }
        resting = false
        reconnectAttempt = 0
        switch state {
        case .disconnected: connect()
        case .connected: if lastHeard.duration(to: .now) > .seconds(15) { startProbe() }
        case .connecting: break
        }
    }

    private func closeIfDone() {
        if resting, pending.isEmpty { teardown() }
    }

    /// Probe an apparently healthy socket after wake or a network path change.
    func reconnectNow() {
        guard !isRetired else { return }
        if state == .connected {
            startProbe()
            return
        }

        reconnectAttempt = 0
        if state == .connecting { teardown() }
        connect()
    }

    deinit {
        openingTimeout?.cancel()
        receiveTask?.cancel()
        keepaliveTask?.cancel()
        probeTask?.cancel()
        reconnectTask?.cancel()
        transport?.cancel()
    }

    /// Covers opening, sending and the response with one deadline per caller.
    func publish(id eventID: String, messageJSON: String, deadline: Duration = .seconds(3)) async -> PublishResult {
        let expiresAt = ContinuousClock.now.advanced(by: deadline)
        let eventID = eventID.lowercased()
        let waiterID = UUID()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !isRetired, .now < expiresAt else {
                    continuation.resume(returning: .unreachable)
                    return
                }

                let timeout = Task { [weak self] in
                    try? await ContinuousClock().sleep(until: expiresAt)
                    guard !Task.isCancelled else { return }
                    await self?.finishWaiter(waiterID, for: eventID)
                }
                let waiter = Waiter(continuation: continuation, deadline: expiresAt, timeout: timeout)
                pending[eventID, default: PendingPublish(message: messageJSON)].waiters[waiterID] = waiter

                if state == .disconnected { connect() }
                startSending(eventID)
            }
        } onCancel: {
            Task { await self.finishWaiter(waiterID, for: eventID) }
        }
    }

    private func startSending(_ eventID: String) {
        guard state == .connected, let transport, let generation,
              let publish = pending[eventID], publish.sendTask == nil else { return }

        let message = publish.message
        pending[eventID]?.sendTask = Task { [weak self] in
            guard await self?.canSend(eventID, generation: generation) == true,
                  !Task.isCancelled else { return }
            do {
                try await transport.send(message)
            } catch {
                guard !Task.isCancelled else { return }
                await self?.handleClose(generation)
            }
        }
    }

    private func canSend(_ eventID: String, generation: UUID) -> Bool {
        guard self.generation == generation, !isRetired else { return false }
        let now = ContinuousClock.now
        return pending[eventID]?.waiters.values.contains { now < $0.deadline } == true
    }

    private func finishWaiter(_ waiterID: UUID, for eventID: String) {
        guard let waiter = pending[eventID]?.waiters.removeValue(forKey: waiterID) else { return }
        if pending[eventID]?.waiters.isEmpty == true {
            pending.removeValue(forKey: eventID)?.sendTask?.cancel()
        }
        waiter.timeout.cancel()
        waiter.continuation.resume(returning: .unreachable)
        closeIfDone()
    }

    private func finish(_ eventID: String, _ result: PublishResult) {
        guard let publish = pending.removeValue(forKey: eventID) else { return }
        publish.sendTask?.cancel()
        let now = ContinuousClock.now
        for waiter in publish.waiters.values {
            waiter.timeout.cancel()
            waiter.continuation.resume(returning: now < waiter.deadline ? result : .unreachable)
        }
    }

    private func setState(_ state: RelayState) {
        let changed = availability.withLock { availability in
            guard availability.state != state else { return false }
            availability.state = state
            return true
        }
        if changed { onStateChange() }
    }

    private func handleOpen(_ generation: UUID) {
        guard self.generation == generation, state == .connecting, let transport, !isRetired else { return }
        openingTimeout?.cancel()
        openingTimeout = nil
        reconnectAttempt = 0
        lastHeard = .now
        setState(.connected)
        startReceiving(from: transport, generation: generation)
        startKeepalive()
        for eventID in pending.keys { startSending(eventID) }
    }

    private func handleOpeningTimeout(_ generation: UUID) {
        guard state == .connecting else { return }
        handleClose(generation)
    }

    private func handleClose(_ generation: UUID, retryImmediately: Bool = false) {
        guard self.generation == generation else { return }
        // A relay that never opened has not seen the waiting notes, so they can
        // still use the next attempt. After sending, only the person may retry.
        let neverOpened = state == .connecting && !pending.isEmpty
        teardown(keepingPending: neverOpened)
        guard !isRetired else { return }

        if retryImmediately {
            connect()
            return
        }
        guard !resting || neverOpened else { return }

        let attempt = min(reconnectAttempt, 6)
        reconnectAttempt = min(reconnectAttempt + 1, 6)
        let delay: Duration = neverOpened ? .milliseconds(min(400 << attempt, 4000)) : .seconds(min(1 << attempt, 60))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.connectAfterBackoff()
        }
    }

    private func connectAfterBackoff() {
        guard !Task.isCancelled else { return }
        connect()
    }

    private func teardown(keepingPending: Bool = false) {
        generation = nil
        openingTimeout?.cancel()
        openingTimeout = nil
        receiveTask?.cancel()
        receiveTask = nil
        keepaliveTask?.cancel()
        keepaliveTask = nil
        probeTask?.cancel()
        probeTask = nil
        probeID = nil
        transport?.cancel()
        transport = nil
        if !keepingPending {
            for eventID in pending.keys { finish(eventID, .unreachable) }
        }
        setState(.disconnected)
    }

    private func startReceiving(from transport: any RelayTransport, generation: UUID) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let data = try await transport.receive()
                    guard await self?.handleMessage(data, generation: generation) == true else { return }
                } catch {
                    guard !Task.isCancelled else { return }
                    await self?.handleClose(generation)
                    return
                }
            }
        }
    }

    private func handleMessage(_ data: Data, generation: UUID) -> Bool {
        guard self.generation == generation, !isRetired else { return false }
        lastHeard = .now
        switch RelayMessage.parse(data) {
        case .ok(let eventID, let accepted, let message):
            finish(eventID, accepted ? .accepted(message) : .rejected(message))
            closeIfDone()
        case .notice:
            log.debug("Received relay NOTICE")
        default:
            break
        }
        return true
    }

    private func startKeepalive() {
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                await self?.startProbe()
            }
        }
    }

    private func startProbe() {
        guard let transport, let generation, probeID == nil else { return }
        let id = UUID()
        probeID = id
        probeTask = Task { [weak self, probeTimeout] in
            try? await Task.sleep(for: probeTimeout)
            guard !Task.isCancelled else { return }
            await self?.finishProbe(id, generation: generation, responded: false)
        }
        transport.ping { [weak self] responded in
            Task { await self?.finishProbe(id, generation: generation, responded: responded) }
        }
    }

    private func finishProbe(_ id: UUID, generation: UUID, responded: Bool) {
        guard self.generation == generation, probeID == id else { return }
        probeTask?.cancel()
        probeTask = nil
        probeID = nil
        if responded { lastHeard = .now } else { handleClose(generation, retryImmediately: true) }
    }
}

final class RelayWebSocket: RelayTransport, Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    static func make(
        _ url: URL, _ onOpen: @escaping @Sendable () -> Void, _ onClose: @escaping @Sendable () -> Void
    ) -> any RelayTransport {
        RelayWebSocket(url: url, delegate: Delegate(onOpen: onOpen, onClose: onClose))
    }

    private init(url: URL, delegate: Delegate) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        task = session.webSocketTask(with: url)
    }

    func start() { task.resume() }

    func cancel() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    func send(_ message: String) async throws { try await task.send(.string(message)) }

    func receive() async throws -> Data {
        switch try await task.receive() {
        case .string(let text): return Data(text.utf8)
        case .data(let data): return data
        @unknown default: return Data()
        }
    }

    func ping(completion: @escaping @Sendable (Bool) -> Void) {
        task.sendPing { completion($0 == nil) }
    }
}

private final class Delegate: NSObject, URLSessionWebSocketDelegate, Sendable {
    private let onOpen: @Sendable () -> Void
    private let onClose: @Sendable () -> Void

    init(onOpen: @escaping @Sendable () -> Void, onClose: @escaping @Sendable () -> Void) {
        self.onOpen = onOpen
        self.onClose = onClose
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        onOpen()
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didCloseWith _: URLSessionWebSocketTask.CloseCode, reason _: Data?) {
        onClose()
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError _: Error?) {
        onClose()
    }

    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
