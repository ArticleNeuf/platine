import Foundation

nonisolated struct LyricsRequest: Hashable {
    let profile: UUID
    let trackID: String

    func isCurrent(profile: UUID, valid: Bool, trackID: String?) -> Bool {
        !Task.isCancelled && valid && self.profile == profile && self.trackID == trackID
    }
}

/// Une boucle par profil. Une réponse lente n'empêche pas les autres profils de
/// signaler leur position. Une reconnexion attend le retrait de l'ancienne présence.
@MainActor
final class PlaybackPresence {
    private var active: [UUID: Task<Void, Never>] = [:]
    private var ending: Task<Void, Never>?

    func start(_ profile: UUID, update: @escaping @MainActor (Bool) async -> Bool,
               end: @escaping @MainActor () async -> Void) {
        guard active[profile] == nil else { return }
        active[profile] = Task { [ending] in
            await ending?.value
            var reported = false
            while !Task.isCancelled {
                reported = await update(reported)
                try? await Task.sleep(for: .seconds(5))
            }
            // La requête de retrait doit partir depuis une tâche non annulée.
            if reported { await Task { await end() }.value }
        }
    }

    @discardableResult
    func retain(_ profiles: Set<UUID>) -> Task<Void, Never>? {
        let removed = active.keys.filter { !profiles.contains($0) }
        guard !removed.isEmpty else { return ending }
        let tasks = removed.compactMap { active.removeValue(forKey: $0) }
        for task in tasks { task.cancel() }
        ending = Task { [ending] in
            await ending?.value
            for task in tasks { await task.value }
        }
        return ending
    }

    nonisolated static func endRequest(server: URL, headers: [String: String]) throws -> URLRequest {
        let url = try LibraryPath.url(server: server, path: "/now-playing")
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = "DELETE"
        request.httpShouldHandleCookies = false
        request.allHTTPHeaderFields = headers
        return request
    }
}

/// Deux commandes vers la même position restent deux déplacements distincts.
/// Une fin de seek tardive ne peut acquitter que la commande qui l'a déclenchée.
nonisolated struct PlaybackSeek {
    struct Target: Equatable, Sendable {
        let id = UUID()
        let seconds: Double
    }

    private var target: Target?
    private var sent = false

    var position: Double? { target?.seconds }

    mutating func request(_ seconds: Double) {
        target = Target(seconds: seconds)
        sent = false
    }

    mutating func begin() -> Target? {
        guard let target, !sent else { return nil }
        sent = true
        return target
    }

    mutating func finish(_ completed: Target) {
        if completed == target { target = nil }
    }
}

/// Une tentative vide, en erreur ou ne contenant que des doublons vaut pour
/// une position de la pile. « Vider la pile » désactive aussi le réessai.
nonisolated enum RefillPolicy: Equatable {
    case automatic
    case waiting(after: Int)
    case disabled

    func allows(at index: Int, manual: Bool) -> Bool {
        switch self {
        case .automatic: true
        case let .waiting(previous): manual || index != previous
        case .disabled: false
        }
    }

    mutating func additions<Item: Identifiable>(_ candidates: [Item]?, to queue: [Item], at index: Int) -> [Item] {
        guard let candidates, !candidates.isEmpty else {
            self = .waiting(after: index)
            return []
        }
        var known = Set(queue.lazy.map(\.id))
        let new = candidates.filter { known.insert($0.id).inserted }
        self = new.isEmpty ? .waiting(after: index) : .automatic
        return new
    }
}
