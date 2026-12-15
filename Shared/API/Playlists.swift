import Foundation

// MARK: Playlists

nonisolated struct Playlists: Decodable, Sendable {
    let playlists: [PlaylistSummary]

    /// Les playlists privées des autres arrivent masquées, sans nom : on ne les garde pas.
    init(from decoder: Decoder) throws {
        playlists = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("playlists"))
    }
}

nonisolated struct PlaylistSummary: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let trackCount: Int?
    let coverUrls: [String]?
    let customCoverUrl: String?
    let isOwner: Bool?
    let ownerName: String?

    var covers: [String?] { customCoverUrl.map { [$0] } ?? (coverUrls ?? []).map { $0 } }
}

nonisolated struct PlaylistDetail: Decodable, Sendable {
    let id: String
    let name: String
    let tracks: [PlaylistEntry]
    let isOwner: Bool?
    var ownerName: String? = nil
    /// En secondes.
    var totalDuration: Double? = nil
    /// En secondes depuis 1970.
    var createdAt: Double? = nil
    var updatedAt: Double? = nil
    var isPublic: Bool? = nil
}

nonisolated struct PlaylistEntry: Decodable, Sendable, Identifiable {
    let id: String
    let trackName: String
    let artistName: String
    let albumName: String
    let albumId: String?
    let artistId: String?
    let trackSourceId: String?
    let coverUrl: String?
    let sourceType: String?
    let duration: Double?
    let format: String?
    let libraryFileId: String?

    /// Jouable quand le morceau est dans la discothèque locale.
    var track: Track? {
        let file = libraryFileId ?? (sourceType == "local" ? trackSourceId : nil)
        return file.map {
            Track(id: $0, title: trackName, artist: artistName, album: albumName,
                  cover: LibraryPath.cover(coverUrl, album: albumId), duration: duration,
                  albumID: albumId, artistID: artistId, format: format)
        }
    }
}

// MARK: Classements

nonisolated enum Chart: String, Sendable {
    case popular = "popular/albums"
    case trending = "trending/artists"
    case yourTop = "your-top/albums"
}

nonisolated struct ChartPage: Decodable, Sendable {
    let label: String
    let items: [HomeItem]
    let hasMore: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        label = c.value("label") ?? ""
        items = c.lossyList(AnyKey("items"))
        hasMore = c.value("has_more") ?? false
    }
}

// MARK: Spotify

nonisolated struct SpotifyPlaylists: Decodable, Sendable {
    let playlists: [SpotifyPlaylist]
}

nonisolated struct SpotifyPlaylist: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let trackCount: Int
    let coverUrl: String?
    let owner: String
    let importedPlaylistId: String?
}

nonisolated struct SpotifyImport: Decodable, Sendable {
    let playlistId: String
}
