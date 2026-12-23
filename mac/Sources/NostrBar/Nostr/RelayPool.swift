import Foundation

struct DeliveryProgress: Equatable, Sendable {
    fileprivate(set) var accepted: Int
    fileprivate(set) var rejected: Int
    fileprivate(set) var unreachable: Int
    let total: Int

    init(accepted: Int = 0, rejected: Int = 0, unreachable: Int = 0, total: Int) {
        self.accepted = accepted
        self.rejected = rejected
        self.unreachable = unreachable
        self.total = total
    }
}

/// Coordinates a small pool of relay connections and concurrent publishing.
///
/// A resting pool holds no sockets: the app opens them while someone writes or
/// a note is on its way, and closes them afterwards.
actor RelayPool {
    struct StatusEntry: Equatable, Sendable {
        let url: URL
        let state: RelayState
    }

    private let makeTransport: RelayTransportFactory
    private var connections: [URL: RelayConnection] = [:]
    private var observers: [UUID: AsyncStream<[StatusEntry]>.Continuation] = [:]
    private var lastStatus: [StatusEntry] = []
    private var awake: Bool

    init(resting: Bool = false, makeTransport: @escaping RelayTransportFactory = RelayWebSocket.make) {
        awake = !resting
        self.makeTransport = makeTransport
    }

    /// Reconciles the configured relay set: adds new, shuts down removed.
    func setRelays(_ urls: [URL]) {
        let newURLs = Set(urls.compactMap { RelayURLNormalizer.normalize($0.absoluteString) })
        for removed in Set(connections.keys).subtracting(newURLs) {
            guard let connection = connections.removeValue(forKey: removed) else { continue }
            connection.retire()
            Task { await connection.shutdown() }
        }

        for added in newURLs.subtracting(connections.keys) {
            let connection = RelayConnection(url: added, makeTransport: makeTransport) { [weak self] in
                Task { await self?.emitStatus() }
            }
            connections[added] = connection
            if awake { Task { await connection.connect() } }
        }
        emitStatus()
    }

    /// Opens every relay ahead of a post.
    func wake() {
        awake = true
        for connection in connections.values { Task { await connection.wake() } }
    }

    /// Closes every relay as soon as its last answer is in.
    func rest() {
        awake = false
        for connection in connections.values { Task { await connection.rest() } }
    }

    /// Called when the network path changes or the Mac wakes.
    func reconnectUnhealthy() {
        guard awake else { return }
        for connection in connections.values {
            Task { await connection.reconnectNow() }
        }
    }

    func shutdownAll() {
        for connection in connections.values {
            connection.retire()
            Task { await connection.shutdown() }
        }
        connections.removeAll()
        emitStatus()
    }

    func statusSnapshot() -> [StatusEntry] {
        connections.map { StatusEntry(url: $0.key, state: $0.value.state) }
            .sorted { $0.url.absoluteString < $1.url.absoluteString }
    }

    /// Emits the current snapshot and subsequent changes until the subscriber cancels.
    func statusUpdates() -> AsyncStream<[StatusEntry]> {
        let (stream, continuation) = AsyncStream<[StatusEntry]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        continuation.yield(statusSnapshot())
        return stream
    }

    private func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    private func emitStatus() {
        let snapshot = statusSnapshot()
        guard snapshot != lastStatus else { return }
        lastStatus = snapshot
        for observer in observers.values { observer.yield(snapshot) }
    }

    /// Publishes to intended destinations that are still configured.
    /// Removed or invalid destinations count as unreachable.
    func publish(
        _ event: NostrEvent, to urls: [URL],
        onResult: @escaping @Sendable (URL, RelayConnection.PublishResult) -> Void = { _, _ in },
        onUpdate: @escaping @Sendable (DeliveryProgress) -> Void
    ) async -> DeliveryProgress {
        let targets = Set(urls.map { RelayURLNormalizer.normalize($0.absoluteString) ?? $0 })
        let message = NostrEventFactory.relayMessage(event)

        return await withTaskGroup(of: (URL, RelayConnection.PublishResult).self) { group in
            for url in targets {
                group.addTask { (url, await self.publish(id: event.id, message: message, to: url)) }
            }

            var progress = DeliveryProgress(total: targets.count)
            onUpdate(progress)
            for await (url, result) in group {
                onResult(url, result)
                switch result {
                case .accepted: progress.accepted += 1
                case .rejected: progress.rejected += 1
                case .unreachable: progress.unreachable += 1
                }
                onUpdate(progress)
            }
            return progress
        }
    }

    private func publish(id: String, message: String, to url: URL) async -> RelayConnection.PublishResult {
        guard let connection = connections[url] else { return .unreachable }
        // Long enough to open a cold connection as well.
        return await connection.publish(id: id, messageJSON: message, deadline: .seconds(8))
    }

    /// Compatibility entry point that returns on first acceptance. Other relays
    /// continue to their own deadlines.
    func publish(_ event: NostrEvent) async -> Bool {
        let urls = Array(connections.keys)
        let (stream, result) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        Task {
            _ = await publish(event, to: urls) { progress in
                if progress.accepted > 0 {
                    result.yield(true)
                    result.finish()
                }
            }
            result.finish()
        }

        var iterator = stream.makeAsyncIterator()
        return await iterator.next() ?? false
    }
}

enum RelayURLNormalizer {
    static func normalize(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed, encodingInvalidCharacters: false),
              components.scheme?.lowercased() == "wss",
              let host = components.host, !host.isEmpty,
              host.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }

        if let port = components.port {
            guard (1...65535).contains(port) else { return nil }
        } else if trimmed.dropFirst("wss://".count).prefix(while: { $0 != "/" }).hasSuffix(":") {
            return nil
        }

        components.scheme = "wss"
        components.host = host.lowercased()
        if components.percentEncodedPath == "/" { components.percentEncodedPath = "" }
        return components.url
    }
}
