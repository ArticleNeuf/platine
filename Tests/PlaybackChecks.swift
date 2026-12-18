import Foundation

/// Contrôles hors ligne. Aucun accès à UserDefaults, au trousseau ou au réseau.
@main @MainActor
enum PlaybackChecks {
    static func main() async throws {
        await preferences()
        try routes()
        try presence()
        await sharedPresence()
        await lyrics()
        seek()
        refill()
        print("Platine — sauvegardes tardives, oubli, routes, présence, paroles, reprise et remplissage vérifiés")
    }

    private final class Memory: ProfileDefaults {
        var values: [String: Data] = [:]
        var active = true
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
        func removeObject(forKey key: String) { values[key] = nil }
    }

    /// Retenir l'encodage A, publier B ou oublier le compte, puis terminer A.
    private struct Delayed<Value: Encodable & Sendable>: Encodable {
        let value: Value
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)

        func encode(to encoder: Encoder) throws {
            started.signal()
            precondition(resume.wait(timeout: .now() + 5) == .success)
            try value.encode(to: encoder)
        }
    }

    private static func preferences() async {
        let disk = Memory()
        let store = ProfilePreferences(defaults: disk)
        let history = "listens.A"
        let counts = "listenCounts.A"
        let first = Delayed(value: ["A"])
        let old = store.save(first, forKey: history) { true }
        precondition(first.started.wait(timeout: .now() + 5) == .success)
        let latest = store.save(["B", "A"], forKey: history) { true }
        precondition(store.value(forKey: history) as [String]? == ["B", "A"])
        await latest?.value
        first.resume.signal()
        await old?.value
        let reopened = ProfilePreferences(defaults: disk)
        precondition(reopened.value(forKey: history) as [String]? == ["B", "A"])

        let delayed = Delayed(value: ["A": 1])
        let removed = store.save(delayed, forKey: counts) { true }
        precondition(delayed.started.wait(timeout: .now() + 5) == .success)
        store.remove(forKey: counts)
        delayed.resume.signal()
        await removed?.value
        precondition(disk.values[counts] == nil)
        precondition(store.value(forKey: counts) as [String: Int]? == nil)

        let stale = Delayed(value: ["A": 2])
        let lost = store.save(stale, forKey: counts) { true }
        precondition(stale.started.wait(timeout: .now() + 5) == .success)
        store.remove(forKey: counts)
        await store.save(["B": 4], forKey: counts) { true }?.value
        stale.resume.signal()
        await lost?.value
        precondition(reopened.value(forKey: counts) as [String: Int]? == ["B": 4])

        let closing = Delayed(value: ["C", "B", "A"])
        let late = store.save(closing, forKey: history) { disk.active }
        precondition(closing.started.wait(timeout: .now() + 5) == .success)
        disk.active = false
        closing.resume.signal()
        await late?.value
        precondition(reopened.value(forKey: history) as [String]? == ["B", "A"])
        store.remove(forKey: history)
        precondition(reopened.value(forKey: history) as [String]? == nil)
    }

    private static func routes() throws {
        for suffix in ["", "/", "/music", "/music/", "/albums%20et%20plages/"] {
            let server = LibraryPath.server("https://music.invalid:8443" + suffix)!
            let root = String(server.absoluteString.dropLast(suffix.hasSuffix("/") ? 1 : 0))
            let me = try LibraryPath.url(server: server, path: "/me")
            precondition(me.absoluteString == root + "/api/v3/me")
            let cover = try LibraryPath.imageURL(server: server, path: "/api/v3/covers/id?size=500")
            precondition(cover.absoluteString == root + "/api/v3/covers/id?size=500")
            let url = try LibraryPath.url(server: server, path: "/library?cursor=A%2FB%26C",
                                          query: [URLQueryItem(name: "q", value: "A & B+100%")])
            precondition(url.query() == "cursor=A%2FB%26C&q=A%20%26%20B%2B100%25")
            let external = try LibraryPath.imageURL(server: server, path: "https://images.invalid/a%2Fb")
            precondition(external.absoluteString == "https://images.invalid/a%2Fb")
        }
        let base = LibraryPath.server("http://music.invalid/music")!
        let prefixed = try LibraryPath.imageURL(server: base, path: "/music/api/v3/covers/id")
        precondition(prefixed.path() == "/music/api/v3/covers/id")
        for invalid in ["file:///tmp", "music.invalid", "https://", "https://music.invalid/path?query", "https://music.invalid/#x"] {
            precondition(LibraryPath.server(invalid) == nil)
        }
    }

    private static func presence() throws {
        let a = LibraryPath.server("https://a.invalid/music")!
        let request = try PlaybackPresence.endRequest(server: a, headers: ["Authorization": "Bearer A"])
        precondition(request.httpMethod == "DELETE")
        precondition(request.url?.absoluteString == "https://a.invalid/music/api/v3/now-playing")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer A")
        precondition(!request.httpShouldHandleCookies && request.timeoutInterval <= 5)
    }

    private static func sharedPresence() async {
        let presence = PlaybackPresence()
        let lead = UUID(), guest = UUID()
        var ended: [UUID] = []
        let (updates, events) = AsyncStream<UUID>.makeStream()
        var iterator = updates.makeAsyncIterator()
        for profile in [lead, guest] {
            presence.start(profile) { reported in
                precondition(!reported)
                events.yield(profile)
                return true
            } end: {
                precondition(!Task.isCancelled)
                ended.append(profile)
            }
        }
        // Un changement de morceau ne doit pas créer une seconde boucle.
        presence.start(lead) { _ in fatalError("Présence en double") } end: { fatalError() }
        let first = await iterator.next()
        let second = await iterator.next()
        precondition(Set([first, second]) == [lead, guest])

        // Un retour immédiat du profil doit attendre la fin de son ancienne présence.
        presence.retain([lead])
        presence.start(guest) { _ in
            precondition(ended == [guest])
            events.yield(guest)
            return false
        } end: { fatalError("Aucune présence annoncée") }
        let returned = await iterator.next()
        precondition(returned == guest)
        await presence.retain([])?.value
        precondition(ended == [guest, lead])
        events.finish()
    }

    private static func lyrics() async {
        let a = LyricsRequest(profile: UUID(), trackID: "A")
        precondition(a.isCurrent(profile: a.profile, valid: true, trackID: "A"))
        precondition(!a.isCurrent(profile: a.profile, valid: true, trackID: "B"))
        precondition(!a.isCurrent(profile: a.profile, valid: false, trackID: "A"))
        precondition(!a.isCurrent(profile: UUID(), valid: true, trackID: "A"))
        let cancelled = Task { @MainActor in
            a.isCurrent(profile: a.profile, valid: true, trackID: "A")
        }
        cancelled.cancel()
        let accepted = await cancelled.value
        precondition(!accepted)
    }

    private static func seek() {
        var seek = PlaybackSeek()
        seek.request(45)
        seek.request(100)
        let command = seek.begin()!
        precondition(command.seconds == 100 && seek.begin() == nil)
        seek.request(0)
        let zero = seek.begin()!
        precondition(zero.seconds == 0)
        seek.request(100)
        let latest = seek.begin()!
        seek.finish(command)
        seek.finish(zero)
        precondition(seek.position == 100)
        seek.finish(latest)
        precondition(seek.position == nil)
    }

    private static func refill() {
        struct Item: Identifiable { let id: String }
        let a = Item(id: "A"), b = Item(id: "B")
        for candidates: [Item]? in [nil, [], [a, a]] {
            var policy = RefillPolicy.automatic
            var calls = 0
            for _ in 0..<100 where policy.allows(at: 0, manual: false) {
                calls += 1
                precondition(policy.additions(candidates, to: [a], at: 0).isEmpty)
            }
            precondition(calls == 1 && policy.allows(at: 1, manual: false))
            precondition(policy.allows(at: 0, manual: true))
            precondition(policy.additions([a, b, b], to: [a], at: 0).map(\.id) == ["B"])
            precondition(policy == .automatic)
        }
        precondition(!RefillPolicy.disabled.allows(at: 0, manual: true))
    }
}
