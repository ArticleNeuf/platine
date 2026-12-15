import Foundation

// MARK: Paroles

nonisolated struct Lyrics: Decodable, Sendable {
    let text: String
    let isSynced: Bool
    let lines: [Line]

    struct Line: Decodable, Sendable {
        let text: String
        let startSeconds: Double?
    }
}

// MARK: Discothèque complète

nonisolated struct TopAlbumRange: Decodable, Sendable {
    let items: [HomeItem]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).requiredList(AnyKey("items"))
    }
}

nonisolated struct LibraryTracks: Decodable, Sendable {
    let items: [LibraryTrack]
    let total: Int
    let next: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = try c.requiredList(AnyKey("items"))
        total = c.value("total") ?? items.count
        next = c.value("next")
    }
}

nonisolated struct LibraryTrack: Decodable, Sendable, Identifiable {
    let id: String
    let title: String
    let albumId: String
    let albumTitle: String
    let artistName: String
    let releaseGroupMbid: String?
    let artistMbid: String?
    let durationSeconds: Double?
    let format: String?
    let coverAvailable: Bool?

    var track: Track {
        let cover = coverAvailable == true ? LibraryPath.artwork(album: albumId) : LibraryPath.cover(nil, album: releaseGroupMbid)
        return Track(id: id, title: title, artist: artistName, album: albumTitle, cover: cover,
                     duration: durationSeconds, albumID: albumId, artistID: artistMbid, format: format)
    }
}

nonisolated struct LibraryArtists: Decodable, Sendable {
    let items: [LibraryArtist]
    let total: Int
    let next: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = try c.requiredList(AnyKey("items"))
        total = c.value("total") ?? items.count
        next = c.value("next")
    }
}

nonisolated struct LibraryArtist: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let musicbrainzArtistId: String?
    let albumCount: Int?
    let trackCount: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("id"))
        name = c.value("name") ?? ""
        musicbrainzArtistId = c.value("artist_mbid")
        albumCount = c.value("album_count")
        trackCount = c.value("track_count")
    }
}
