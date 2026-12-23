import Combine
import Foundation

/// One post on its way, with a light for each relay it was sent to.
@MainActor
final class Flight: ObservableObject {
    enum Light: Equatable { case waiting, accepted, refused, silent }

    enum Stage: Equatable {
        case uploading(Int)
        case sending
        case posted
        case failed(String)
    }

    let relays: [URL]
    @Published private(set) var lights: [Light]
    @Published var stage: Stage
    private(set) var note: PendingNote?

    init(relays: [URL], uploading images: Int = 0) {
        self.relays = relays
        lights = Array(repeating: .waiting, count: relays.count)
        stage = images > 0 ? .uploading(images) : .sending
    }

    /// Brightness of each light in the receipt.
    var levels: [Float] {
        RelayLights.share(lights.map { $0 == .accepted ? 1 : 0 })
    }

    var accepted: Int { lights.count { $0 == .accepted } }
    /// Every relay has answered or run out of time.
    var isSettled: Bool { !lights.contains(.waiting) }

    func send(_ note: PendingNote) {
        self.note = note
        lights = Array(repeating: .waiting, count: relays.count)
        stage = .sending
    }

    func answer(from relay: URL, _ result: RelayConnection.PublishResult) {
        guard let index = relays.firstIndex(where: {
            $0 == relay || RelayURLNormalizer.normalize($0.absoluteString) == relay
        }) else { return }
        switch result {
        case .accepted: lights[index] = .accepted
        case .rejected: lights[index] = .refused
        case .unreachable: lights[index] = .silent
        }
    }
}

/// Which relays are connected right now. Kept apart from `AppServices` so that
/// a connecting relay redraws a few lights and never the text you are writing.
@MainActor
final class RelayLights: ObservableObject {
    @Published private(set) var states: [URL: RelayState] = [:]
    private var task: Task<Void, Never>?

    func follow(_ pool: RelayPool) {
        task?.cancel()
        task = Task { [weak self] in
            for await snapshot in await pool.statusUpdates() {
                guard let self else { return }
                let states = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.url, $0.state) })
                if states != self.states { self.states = states }
            }
        }
    }

    func isLit(_ relay: URL) -> Bool { states[relay] == .connected }

    /// Brightness of each light. Above twelve relays, neighbours share one.
    func levels(for relays: [URL]) -> [Float] {
        Self.share(relays.map { isLit($0) ? 1 : states[$0] == .connecting ? 0.3 : 0 })
    }

    nonisolated static func share(_ levels: [Float]) -> [Float] {
        let most = ShotMark.mostLights
        guard levels.count > most else { return levels }
        return (0..<most).map { light in
            let group = levels[(light * levels.count / most)..<((light + 1) * levels.count / most)]
            return group.reduce(0, +) / Float(group.count)
        }
    }

    deinit { task?.cancel() }
}
