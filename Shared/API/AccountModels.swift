import Foundation

// MARK: Présence et scrobbling

nonisolated struct NowPlayingReport: Encodable, Sendable {
    let trackName: String
    let artistName: String
    let albumName: String?
    let coverUrl: String
    var source = "local"
    var device = "Platine (iPhone)"
    let isPaused: Bool
    let progressMs: Int
    let durationMs: Int
}

/// Une écoute pour ListenBrainz ou Last.fm, telle que le serveur la relaie.
nonisolated struct Listen: Encodable, Sendable {
    let trackName: String
    let artistName: String
    let albumName: String
    let durationMs: Int
    var timestamp: Int?
    var source = "local"
    let releaseGroupMbid: String?
}

// MARK: Réglages du compte

nonisolated struct Profile: Decodable, Sendable {
    let displayName: String
    let avatarUrl: String?
    let username: String?
    let email: String?
}

nonisolated struct Connections: Decodable, Sendable {
    let connections: [Connection]

    init(from decoder: Decoder) throws {
        connections = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("connections"))
    }
}

nonisolated struct Connection: Decodable, Sendable, Identifiable {
    let service: String
    let enabled: Bool
    let username: String?

    var id: String { service }
}

/// Le scrobbling et ce que les autres voient de ce qu'on écoute.
nonisolated struct ListeningPreferences: Codable, Sendable, Equatable {
    var scrobbleToLastfm: Bool
    var scrobbleToListenbrainz: Bool
    /// listenbrainz ou lastfm.
    var primaryMusicSource: String
    /// full, track_hidden ou offline.
    var nowPlayingVisibility: String

    enum CodingKeys: String, CodingKey {
        case scrobbleToLastfm, scrobbleToListenbrainz, primaryMusicSource, nowPlayingVisibility
    }

    /// La v3 peut omettre un champ : sa valeur par défaut, alors.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scrobbleToLastfm = (try? c.decodeIfPresent(Bool.self, forKey: .scrobbleToLastfm)) ?? false
        scrobbleToListenbrainz = (try? c.decodeIfPresent(Bool.self, forKey: .scrobbleToListenbrainz)) ?? false
        primaryMusicSource = (try? c.decodeIfPresent(String.self, forKey: .primaryMusicSource)) ?? "listenbrainz"
        nowPlayingVisibility = (try? c.decodeIfPresent(String.self, forKey: .nowPlayingVisibility)) ?? "full"
    }
}

nonisolated struct Version: Decodable, Sendable {
    let version: String
}
