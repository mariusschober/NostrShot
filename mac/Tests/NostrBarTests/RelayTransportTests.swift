import Foundation
import Network
import os
import Testing

@testable import NostrBar

@Suite(.timeLimit(.minutes(1)))
struct RelayTransportTests {
    private let url = URL(string: "wss://relay.example")!
    private let event = NostrEvent(
        id: "test-id", pubkey: "test-pubkey", createdAt: 0, kind: 1, tags: [], content: "Test", signature: "test-sig"
    )

    @Test func registersBeforeSending() async {
        let sockets = SocketFixture(reply: Self.accepted, stallSend: true)
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let result = await connection.publish(id: event.id, messageJSON: "event")
        #expect(result == .accepted("saved"))
        await connection.shutdown()
    }

    @Test func duplicatePublishSharesSendWithIndependentDeadlines() async throws {
        let sockets = SocketFixture()
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let first = Task { await connection.publish(id: event.id, messageJSON: "event") }
        var creation = sockets.created.makeAsyncIterator()
        let socket = try #require(await creation.next())
        var sent = socket.sent.makeAsyncIterator()
        #expect(await sent.next() == "event")

        let expired = await connection.publish(id: event.id.uppercased(), messageJSON: "event", deadline: .milliseconds(30))
        #expect(expired == .unreachable)
        socket.deliver(Self.accepted)
        #expect(await first.value == .accepted("saved"))
        #expect(socket.sentCount == 1)
        await connection.shutdown()
    }

    @Test func deadlineIncludesStalledOpening() async {
        let sockets = SocketFixture(openOnStart: false)
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let clock = ContinuousClock()
        let start = clock.now
        let result = await connection.publish(id: event.id, messageJSON: "event", deadline: .milliseconds(30))
        #expect(result == .unreachable)
        #expect(start.duration(to: clock.now) < .seconds(1))
        #expect(connection.state == .connecting)
        await connection.shutdown()
    }

    @Test func deadlineIncludesStalledSend() async {
        let sockets = SocketFixture(stallSend: true)
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let clock = ContinuousClock()
        let start = clock.now
        let result = await connection.publish(id: event.id, messageJSON: "event", deadline: .milliseconds(30))
        #expect(result == .unreachable)
        #expect(start.duration(to: clock.now) < .seconds(1))
        await connection.shutdown()
    }

    @Test func disconnectResolvesPendingPublish() async throws {
        let sockets = SocketFixture()
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let result = Task { await connection.publish(id: event.id, messageJSON: "event", deadline: .seconds(30)) }
        var creation = sockets.created.makeAsyncIterator()
        let socket = try #require(await creation.next())
        var sent = socket.sent.makeAsyncIterator()
        #expect(await sent.next() == "event")
        let start = ContinuousClock.now
        socket.close()
        #expect(await result.value == .unreachable)
        #expect(start.duration(to: .now) < .seconds(1))
        await connection.shutdown()
    }

    @Test func wakeReplacesUnresponsiveSocket() async throws {
        let sockets = SocketFixture(reply: Self.accepted, pong: nil)
        let connection = RelayConnection(url: url, makeTransport: sockets.make, probeTimeout: .milliseconds(30))
        #expect(await connection.publish(id: event.id, messageJSON: "first") == .accepted("saved"))
        var creation = sockets.created.makeAsyncIterator()
        let first = try #require(await creation.next())
        await connection.reconnectNow()
        let second = try #require(await creation.next())
        #expect(first !== second)
        first.close()
        #expect(await connection.publish(id: event.id, messageJSON: "after wake") == .accepted("saved"))
        #expect(second.sentCount == 1)
        await connection.shutdown()
    }

    @Test func tracksTargetedDeliveryEvenWithRemovedAndDuplicateAddresses() async throws {
        let rejectedURL = try #require(URL(string: "wss://rejected.example"))
        let removedURL = try #require(URL(string: "wss://removed.example"))
        let extraURL = try #require(URL(string: "wss://extra.example"))
        let accepted = SocketFixture(reply: Self.accepted)
        let rejected = SocketFixture(reply: Self.rejected)
        let other = SocketFixture(reply: Self.accepted)
        let pool = RelayPool { url, onOpen, onClose in
            switch url {
            case self.url: return accepted.make(url, onOpen, onClose)
            case rejectedURL: return rejected.make(url, onOpen, onClose)
            default: return other.make(url, onOpen, onClose)
            }
        }
        await pool.setRelays([url, rejectedURL, removedURL, extraURL])
        await pool.setRelays([url, rejectedURL, extraURL])
        let updates = OSAllocatedUnfairLock(initialState: [DeliveryProgress]())
        let result = await pool.publish(event, to: [url, url, rejectedURL, removedURL]) { progress in
            updates.withLock { $0.append(progress) }
        }
        #expect(result == DeliveryProgress(accepted: 1, rejected: 1, unreachable: 1, total: 3))
        #expect(updates.withLock { $0.map { $0.accepted + $0.rejected + $0.unreachable } } == [0, 1, 2, 3])
        #expect(other.totalSent == 0)

        await pool.setRelays([])
        let empty = await pool.publish(event, to: []) { _ in }
        #expect(empty == DeliveryProgress(total: 0))
        #expect(await pool.statusSnapshot().isEmpty)
    }

    @Test func statusStreamIncludesConnectingConnectedAndRemoved() async throws {
        let sockets = SocketFixture(openOnStart: false)
        let pool = RelayPool(makeTransport: sockets.make)
        let statuses = await pool.statusUpdates()
        var iterator = statuses.makeAsyncIterator()
        #expect(await iterator.next() == [])

        await pool.setRelays([url])
        var snapshot = await iterator.next()
        while let status = snapshot?.first?.state, status != .connecting {
            snapshot = await iterator.next()
        }
        #expect(snapshot == [.init(url: url, state: .connecting)])

        var creation = sockets.created.makeAsyncIterator()
        let socket = try #require(await creation.next())
        socket.open()
        #expect(await iterator.next() == [.init(url: url, state: .connected)])
        await pool.setRelays([])
        #expect(await iterator.next() == [])
    }

    @Test func preservesRelayPathAndRejectsUnsupportedComponents() {
        #expect(RelayURLNormalizer.normalize(" WSS://RELAY.example/Events/Foo%2fBar ")?.absoluteString
            == "wss://relay.example/Events/Foo%2fBar")
        for invalid in ["wss://user:pass@relay.example", "wss://relay.example/?", "wss://relay.example/#",
                        "wss://relay.example:", "wss://relay.example:65536", "wss://relay.example/invalid path"] {
            #expect(RelayURLNormalizer.normalize(invalid) == nil)
        }
        #expect(RelayMessage.parse(Data(#"["OK","test-id",1,"saved"]"#.utf8)) == nil)
    }

    private static let accepted = Data(#"["OK","test-id",true,"saved"]"#.utf8)
    private static let rejected = Data(#"["OK","test-id",false,"blocked"]"#.utf8)
}

private final class SocketFixture: Sendable {
    let created: AsyncStream<FakeSocket>
    private let creation: AsyncStream<FakeSocket>.Continuation
    private let sockets = OSAllocatedUnfairLock(initialState: [FakeSocket]())
    private let reply: Data?
    private let stallSend: Bool
    private let openOnStart: Bool
    private let pong: Bool?

    init(reply: Data? = nil, stallSend: Bool = false, openOnStart: Bool = true, pong: Bool? = true) {
        (created, creation) = AsyncStream.makeStream()
        self.reply = reply
        self.stallSend = stallSend
        self.openOnStart = openOnStart
        self.pong = pong
    }

    var totalSent: Int { sockets.withLock { $0.reduce(0) { $0 + $1.sentCount } } }
    var count: Int { sockets.withLock { $0.count } }

    func make(_: URL, _ onOpen: @escaping @Sendable () -> Void,
              _ onClose: @escaping @Sendable () -> Void) -> any RelayTransport {
        let socket = FakeSocket(
            reply: reply, stallSend: stallSend, openOnStart: openOnStart, pong: pong, open: onOpen, close: onClose
        )
        sockets.withLock { $0.append(socket) }
        creation.yield(socket)
        return socket
    }
}

private final class FakeSocket: RelayTransport, Sendable {
    let sent: AsyncStream<String>
    let open: @Sendable () -> Void
    let close: @Sendable () -> Void

    private let sentEvents: AsyncStream<String>.Continuation
    private let received: AsyncStream<Data>
    private let incoming: AsyncStream<Data>.Continuation
    private let sendCompletion: AsyncStream<Void>
    private let finishSend: AsyncStream<Void>.Continuation
    private let count = OSAllocatedUnfairLock(initialState: 0)
    private let reply: Data?
    private let stallSend: Bool
    private let openOnStart: Bool
    private let pong: Bool?

    init(reply: Data?, stallSend: Bool, openOnStart: Bool, pong: Bool?,
         open: @escaping @Sendable () -> Void, close: @escaping @Sendable () -> Void) {
        (sent, sentEvents) = AsyncStream.makeStream()
        (received, incoming) = AsyncStream.makeStream()
        (sendCompletion, finishSend) = AsyncStream.makeStream()
        self.reply = reply
        self.stallSend = stallSend
        self.openOnStart = openOnStart
        self.pong = pong
        self.open = open
        self.close = close
    }

    var sentCount: Int { count.withLock { $0 } }

    func start() { if openOnStart { open() } }
    func cancel() {
        incoming.finish()
        sentEvents.finish()
        finishSend.finish()
    }

    func deliver(_ message: Data) { incoming.yield(message) }

    func send(_ message: String) async throws {
        count.withLock { $0 += 1 }
        sentEvents.yield(message)
        if let reply { deliver(reply) }
        if stallSend {
            var iterator = sendCompletion.makeAsyncIterator()
            _ = await iterator.next()
        }
    }

    func receive() async throws -> Data {
        var iterator = received.makeAsyncIterator()
        guard let message = await iterator.next() else { throw CancellationError() }
        return message
    }

    func ping(completion: @escaping @Sendable (Bool) -> Void) {
        if let pong { completion(pong) }
    }
}

/// Relays connect while someone writes or a note is on its way, and at no other time.
extension RelayTransportTests {
    private var signed: NostrEvent { event }

    private func settle(_ condition: @Sendable () async -> Bool) async throws {
        let until = ContinuousClock.now + .seconds(2)
        while await !condition(), ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await condition())
    }

    @Test func aRestingPoolOpensNothingUntilItIsNeeded() async throws {
        let sockets = SocketFixture(reply: Self.accepted)
        let pool = RelayPool(resting: true, makeTransport: sockets.make)
        await pool.setRelays([url])
        await pool.reconnectUnhealthy()
        try await Task.sleep(for: .milliseconds(60))
        #expect(sockets.count == 0)

        await pool.wake()
        try await settle { await pool.statusSnapshot().first?.state == .connected }
        #expect(sockets.count == 1)
        await pool.rest()
        try await settle { await pool.statusSnapshot().first?.state == .disconnected }

        // A publish may still open a relay that rests, and the relay closes again afterwards.
        let progress = await pool.publish(signed, to: [url]) { _ in }
        #expect(progress == DeliveryProgress(accepted: 1, total: 1))
        try await settle { await pool.statusSnapshot().first?.state == .disconnected }
        #expect(sockets.count == 2)
        await pool.shutdownAll()
    }

    /// The same with real sockets, counted by the relay and not by the app.
    @Test func restingClosesTheRealSocketAndLeavesItClosed() async throws {
        let relay = try await LocalRelay()
        let pool = RelayPool(resting: true) { _, open, close in RelayWebSocket.make(relay.url, open, close) }
        await pool.setRelays([url])
        await pool.wake()
        try await settle { await pool.statusSnapshot().first?.state == .connected && relay.connected == 1 }
        let progress = await pool.publish(signed, to: [url]) { _ in }
        #expect(progress == DeliveryProgress(accepted: 1, total: 1))
        #expect(relay.notes == [NostrEventFactory.relayMessage(signed)])

        await pool.rest()
        try await settle { relay.connected == 0 }
        // Longer than the first pause before a lost relay is tried again.
        try await Task.sleep(for: .seconds(2))
        #expect(relay.opened == 1)
        await pool.shutdownAll()
        relay.stop()
    }

    @Test func restingWaitsForTheAnswer() async throws {
        let sockets = SocketFixture()
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let result = Task { await connection.publish(id: event.id, messageJSON: "event", deadline: .seconds(30)) }
        var creation = sockets.created.makeAsyncIterator()
        let socket = try #require(await creation.next())
        var sent = socket.sent.makeAsyncIterator()
        #expect(await sent.next() == "event")
        await connection.rest()
        #expect(connection.state == .connected)
        socket.deliver(Self.accepted)
        #expect(await result.value == .accepted("saved"))
        try await settle { connection.state == .disconnected }
        await connection.shutdown()
    }

    @Test func aFailedOpeningTriesAgainWithinTheDeadline() async throws {
        let sockets = SocketFixture(reply: Self.accepted, openOnStart: false)
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        let result = Task { await connection.publish(id: event.id, messageJSON: "event", deadline: .seconds(5)) }
        var creation = sockets.created.makeAsyncIterator()
        try #require(await creation.next()).close()
        let second = try #require(await creation.next())
        second.open()
        #expect(await result.value == .accepted("saved"))
        #expect(second.sentCount == 1)
        await connection.shutdown()
    }

    @Test func wakingLeavesAnOpeningInProgressAlone() async throws {
        let sockets = SocketFixture(openOnStart: false)
        let connection = RelayConnection(url: url, makeTransport: sockets.make)
        await connection.wake()
        await connection.wake()
        #expect(sockets.count == 1)
        #expect(connection.state == .connecting)
        await connection.shutdown()
    }

    @Test func namesEachRelayThatAnswered() async throws {
        let sockets = SocketFixture(reply: Self.rejected)
        let pool = RelayPool(makeTransport: sockets.make)
        await pool.setRelays([url])
        let answers = OSAllocatedUnfairLock(initialState: [URL: RelayConnection.PublishResult]())
        _ = await pool.publish(signed, to: [url], onResult: { url, result in
            answers.withLock { $0[url] = result }
        }) { _ in }
        #expect(answers.withLock { $0 } == [url: .rejected("blocked")])
        await pool.shutdownAll()
    }
}

/// A relay inside the test that saves every note. Only this Mac can reach it.
private final class LocalRelay: Sendable {
    private struct Log {
        var opened = 0, connected = 0
        var notes: [String] = []
    }

    let url: URL
    private let listener: NWListener
    private let log = OSAllocatedUnfairLock(initialState: Log())

    var opened: Int { log.withLock { $0.opened } }
    var connected: Int { log.withLock { $0.connected } }
    var notes: [String] { log.withLock { $0.notes } }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "local-relay")
        let (states, state) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { state.yield($0) }
        listener.newConnectionHandler = { [log] connection in
            log.withLock { $0.opened += 1; $0.connected += 1 }
            connection.start(queue: queue)
            Self.answer(connection, log)
        }
        listener.start(queue: queue)
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        self.listener = listener
        url = URL(string: "ws://127.0.0.1:\(try #require(listener.port).rawValue)")!
    }

    func stop() { listener.cancel() }

    private static func answer(_ connection: NWConnection, _ log: OSAllocatedUnfairLock<Log>) {
        connection.receiveMessage { data, context, _, _ in
            let frame = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            guard let data, frame?.opcode == .text else {
                connection.cancel()
                log.withLock { $0.connected -= 1 }
                return
            }
            log.withLock { $0.notes.append(String(decoding: data, as: UTF8.self)) }
            let saved = NWConnection.ContentContext(identifier: "saved", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connection.send(content: Data(#"["OK","test-id",true,"saved"]"#.utf8), contentContext: saved, completion: .idempotent)
            answer(connection, log)
        }
    }
}
