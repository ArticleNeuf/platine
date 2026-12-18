import Foundation
import Synchronization

// MARK: Modèles

/// Lit chaque élément d'une liste à part : un élément d'une forme inattendue est sauté
/// plutôt que de faire échouer toute la liste.
nonisolated struct Lossy<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) throws { value = try? Element(from: decoder) }
}

nonisolated extension KeyedDecodingContainer {
    /// Une page de discothèque doit contenir son tableau, même vide. Un objet d’erreur
    /// n’est pas une page et ne doit pas remplacer une réponse valide du cache.
    func requiredList<T: Decodable>(_ key: Key) throws -> [T] {
        try decode([Lossy<T>].self, forKey: key).compactMap(\.value)
    }

    func lossyList<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent([Lossy<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

/// Les clés de la v3 telles quelles, quand un modèle de l'app ne leur ressemble pas.
nonisolated struct AnyKey: CodingKey, Sendable {
    let stringValue: String
    var intValue: Int? { nil }

    private static let cache = Mutex<[String: String]>([:])

    /// Écrite comme la v3 (`musicbrainz_id`) : le décodeur, réglé sur `convertFromSnakeCase`,
    /// compare des clés déjà passées en camelCase (`musicbrainzId`).
    init(_ snake: String) {
        guard snake.utf8.contains(95) else {
            stringValue = snake
            return
        }
        stringValue = Self.cache.withLock { table in
            if let hit = table[snake] { return hit }
            let parts = snake.split(separator: "_")
            let converted = String(parts.first ?? "") + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            if table.count < 512 { table[snake] = converted }
            return converted
        }
    }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

nonisolated extension KeyedDecodingContainer where Key == AnyKey {
    func value<T: Decodable>(_ key: String) -> T? { (try? decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil }
}

nonisolated struct AuthResponse: Decodable, Sendable {
    /// Seulement en mode « bearer », celui que demande l'app.
    let token: String?
    let user: User
}

nonisolated struct User: Decodable, Sendable {
    let id: String
    let displayName: String
    let avatarUrl: String?
    /// user, trusted ou admin.
    let role: String
}

nonisolated struct DiscoverQueue: Decodable, Sendable {
    let items: [DiscoverItem]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("items"))
    }
}

nonisolated struct DiscoverItem: Decodable, Sendable, Identifiable {
    let releaseGroupMbid: String
    let albumName: String
    let artistName: String
    let artistMbid: String
    let recommendationReason: String
    let coverUrl: String?
    let inLibrary: Bool

    var id: String { releaseGroupMbid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        releaseGroupMbid = try c.decode(String.self, forKey: AnyKey("musicbrainz_id"))
        albumName = c.value("title") ?? ""
        artistName = c.value("artist_name") ?? ""
        artistMbid = c.value("artist_id") ?? ""
        recommendationReason = c.value("recommendation_reason") ?? ""
        coverUrl = c.value("cover_url")
        inLibrary = c.value("in_library") ?? false
    }
}

nonisolated struct SearchResponse: Decodable, Sendable {
    let artists: [SearchResult]?
    let albums: [SearchResult]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        // Sans identifiant MusicBrainz, ni page d'artiste ni demande possible.
        artists = (c.lossyList(AnyKey("artists")) as [SearchResult]).filter { !$0.musicbrainzId.isEmpty }
        albums = (c.lossyList(AnyKey("albums")) as [SearchResult]).filter { !$0.musicbrainzId.isEmpty }
    }
}

nonisolated struct SearchResult: Decodable, Sendable, Identifiable {
    let title: String
    let musicbrainzId: String
    let artist: String?
    let year: Int?
    let inLibrary: Bool
    let requested: Bool
    let coverUrl: String?
    let thumbUrl: String?

    var id: String { musicbrainzId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        title = try c.decode(String.self, forKey: AnyKey("title"))
        musicbrainzId = c.value("musicbrainz_id") ?? ""
        artist = c.value("artist")
        year = c.value("year")
        inLibrary = c.value("in_library") ?? false
        requested = c.value("requested") ?? false
        coverUrl = nil
        thumbUrl = nil
    }
}

nonisolated struct AlbumRequest: Encodable, Sendable {
    let musicbrainzId: String
    let artist: String?
    let album: String?
    let year: Int?
}

nonisolated struct BatchIntake: Encodable, Sendable {
    let items: [BatchItem]
    var monitorArtist = false
    var autoDownloadArtist = false
}

nonisolated struct BatchItem: Encodable, Sendable {
    let musicbrainzId: String
    let albumTitle: String?
    let artistMbid: String?
    let artistName: String?
    let year: Int?
}

nonisolated struct BatchIntakeResponse: Decodable, Sendable {
    let success: Bool
    let message: String
    let requested: Int?
    let skipped: Int?
}

nonisolated struct RequestAccepted: Decodable, Sendable {
    let success: Bool
    let message: String
}

nonisolated struct ActiveRequests: Decodable, Sendable {
    let items: [ActiveRequest]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("items"))
    }
}

nonisolated struct ActiveRequest: Decodable, Sendable, Identifiable {
    /// L'album, ou l'enregistrement pour une plage demandée seule.
    let musicbrainzId: String
    /// album ou track.
    let requestKind: String?
    /// Le titre, pour une plage demandée seule.
    let trackTitle: String?
    let artistName: String
    let albumTitle: String
    let status: String
    let coverUrl: String?
    /// De 0 à 100, quand le client de téléchargement le dit.
    let progress: Double?
    /// Fin estimée, en secondes depuis 1970.
    let eta: Double?
    let errorMessage: String?

    var id: String { musicbrainzId }
}

nonisolated struct RequestHistory: Decodable, Sendable {
    let items: [PastRequest]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("items"))
    }
}

nonisolated struct PastRequest: Decodable, Sendable, Identifiable {
    let musicbrainzId: String
    /// album ou track.
    let requestKind: String?
    /// Le titre, pour une plage demandée seule.
    let trackTitle: String?
    let artistName: String
    let albumTitle: String
    let status: String
    let coverUrl: String?
    let inLibrary: Bool?

    var id: String { musicbrainzId }

    /// L'historique n'en donne pas toujours : celle de l'album, si c'est un album.
    var cover: String? { coverUrl ?? (requestKind == "track" ? nil : LibraryPath.cover(nil, album: musicbrainzId)) }
}

nonisolated struct WantedList: Decodable, Sendable {
    let items: [WantedItem]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("items"))
    }
}

nonisolated struct WantedItem: Decodable, Sendable, Identifiable {
    let releaseGroupMbid: String
    let artistName: String
    let albumTitle: String
    /// watching, stopped ou fulfilled.
    let state: String
    let checkCount: Int
    let coverUrl: String?
    let lastOutcome: String?

    var id: String { releaseGroupMbid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        releaseGroupMbid = try c.decode(String.self, forKey: AnyKey("musicbrainz_id"))
        artistName = c.value("artist_name") ?? ""
        albumTitle = c.value("album_title") ?? ""
        state = c.value("state") ?? ""
        checkCount = c.value("check_count") ?? 0
        coverUrl = c.value("cover_url")
        lastOutcome = c.value("last_outcome")
    }
}
