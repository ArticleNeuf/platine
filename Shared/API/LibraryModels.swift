import Foundation

/// Un album à ouvrir ou à lire. `musicbrainzId` est l'identifiant qui sert aux routes : celui de la
/// discothèque pour un album qu'on a, celui de MusicBrainz pour un album du catalogue.
nonisolated struct LocalAlbum: Decodable, Sendable, Identifiable, Hashable {
    let musicbrainzId: String
    let name: String
    let artistName: String
    var artistMbid: String?
    let year: Int?
    let trackCount: Int?
    let primaryFormat: String?
    let coverUrl: String?
    /// Seulement depuis la discothèque.
    var totalSizeBytes: Int? = nil
    var dateAdded: String? = nil
    /// L'album sur MusicBrainz, quand on le sait : son catalogue, ses demandes, sa pochette.
    var releaseGroupMbid: String? = nil

    var id: String { musicbrainzId }
    var cover: String? { LibraryPath.cover(coverUrl, album: releaseGroupMbid ?? musicbrainzId) }

    init(musicbrainzId: String, name: String, artistName: String, artistMbid: String?, year: Int?, trackCount: Int?,
         primaryFormat: String?, coverUrl: String?, totalSizeBytes: Int? = nil, dateAdded: String? = nil,
         releaseGroupMbid: String? = nil) {
        self.musicbrainzId = musicbrainzId
        self.name = name
        self.artistName = artistName
        self.artistMbid = artistMbid
        self.year = year
        self.trackCount = trackCount
        self.primaryFormat = primaryFormat
        self.coverUrl = coverUrl
        self.totalSizeBytes = totalSizeBytes
        self.dateAdded = dateAdded
        self.releaseGroupMbid = releaseGroupMbid
    }

    /// Un album de la discothèque, tel que la v3 le décrit.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let id = try c.decode(String.self, forKey: AnyKey("id"))
        musicbrainzId = id
        name = c.value("title") ?? ""
        artistName = c.value("artist_name") ?? ""
        artistMbid = c.value("artist_mbid")
        year = c.value("year")
        trackCount = c.value("track_count")
        primaryFormat = c.value("format")
        releaseGroupMbid = c.value("release_group_mbid")
        let ownArt: Bool = c.value("cover_available") ?? false
        coverUrl = ownArt ? LibraryPath.artwork(album: id) : nil
        totalSizeBytes = c.value("total_size_bytes")
        dateAdded = (c.value("date_added") as Double?).map { String($0) }
    }
}

nonisolated struct LocalAlbumPage: Decodable, Sendable {
    let items: [LocalAlbum]
    let total: Int
    /// Le curseur de la page suivante, nil à la dernière.
    let next: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = try c.requiredList(AnyKey("items"))
        total = c.value("total") ?? items.count
        next = c.value("next")
    }
}

nonisolated struct LocalTrackPage: Decodable, Sendable {
    let items: [LocalTrack]
    let total: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = try c.requiredList(AnyKey("items"))
        total = c.value("total") ?? items.count
    }
}

nonisolated struct LocalTrack: Decodable, Sendable {
    let trackFileId: String
    let title: String
    let trackNumber: Int
    let discNumber: Int?
    let durationSeconds: Double?
    let format: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        trackFileId = try c.decode(String.self, forKey: AnyKey("id"))
        title = c.value("title") ?? ""
        trackNumber = c.value("track_number") ?? 0
        discNumber = c.value("disc_number")
        durationSeconds = c.value("duration_seconds")
        format = c.value("format")
    }

    func track(in album: LocalAlbum) -> Track {
        Track(id: trackFileId, title: title, artist: album.artistName, album: album.name,
              cover: album.cover, duration: durationSeconds, albumID: album.musicbrainzId,
              artistID: album.artistMbid, format: format)
    }
}

nonisolated struct Crate: Decodable, Sendable {
    var items: [CrateTrack]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).requiredList(AnyKey("items"))
    }
}

/// Une plage de la discothèque, avec la raison de la proposer quand il y en a une.
nonisolated struct CrateTrack: Decodable, Sendable, Identifiable {
    let trackFileId: String
    let title: String
    let albumName: String
    let artistName: String
    /// L'album dans la discothèque.
    let albumId: String?
    let coverUrl: String?
    let durationSeconds: Double?
    let format: String?
    /// recent, rediscover, surprise ou same_era.
    let reason: String?

    var id: String { trackFileId }

    var track: Track {
        Track(id: trackFileId, title: title, artist: artistName, album: albumName, cover: coverUrl,
              duration: durationSeconds, albumID: albumId, format: format)
    }

    /// Une suggestion du bac (`/library/suggestions`).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        trackFileId = try c.decode(String.self, forKey: AnyKey("track_id"))
        title = c.value("title") ?? ""
        albumName = c.value("album_title") ?? ""
        artistName = c.value("artist_name") ?? ""
        let album: String? = c.value("album_id")
        albumId = album
        coverUrl = (c.value("cover_available") ?? false) ? album.map { LibraryPath.artwork(album: $0) } : nil
        durationSeconds = c.value("duration_seconds")
        format = c.value("format")
        reason = c.value("reason")
    }

    init(trackFileId: String, title: String, albumName: String, artistName: String, albumId: String?, coverUrl: String?,
         durationSeconds: Double?, format: String?, reason: String? = nil) {
        self.trackFileId = trackFileId
        self.title = title
        self.albumName = albumName
        self.artistName = artistName
        self.albumId = albumId
        self.coverUrl = coverUrl
        self.durationSeconds = durationSeconds
        self.format = format
        self.reason = reason
    }
}

/// La recherche dans la discothèque : `/search` limité à la bibliothèque.
nonisolated struct LibrarySearch: Decodable, Sendable {
    let albums: [LocalAlbum]
    let tracks: [CrateTrack]

    init(albums: [LocalAlbum], tracks: [CrateTrack]) {
        self.albums = albums
        self.tracks = tracks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let albumHits: [LibraryHit] = c.lossyList(AnyKey("albums"))
        let trackHits: [LibraryHit] = c.lossyList(AnyKey("tracks"))
        albums = albumHits.compactMap { hit in
            guard let id = hit.id else { return nil }
            return LocalAlbum(musicbrainzId: id, name: hit.title, artistName: hit.artist ?? "", artistMbid: nil, year: hit.year,
                              trackCount: nil, primaryFormat: nil, coverUrl: hit.artMissing ? nil : LibraryPath.artwork(album: id),
                              releaseGroupMbid: hit.musicbrainzId)
        }
        tracks = trackHits.compactMap { hit in
            guard let id = hit.id, let detail = hit.track else { return nil }
            return CrateTrack(trackFileId: id, title: hit.title, albumName: detail.albumTitle, artistName: hit.artist ?? "",
                              albumId: detail.albumId,
                              coverUrl: detail.coverAvailable ? LibraryPath.artwork(album: detail.albumId)
                                  : LibraryPath.cover(nil, album: detail.releaseGroupMbid),
                              durationSeconds: detail.durationSeconds, format: detail.format)
        }
    }

    private struct LibraryHit: Decodable {
        let id: String?
        let title: String
        let artist: String?
        let year: Int?
        let musicbrainzId: String?
        let artMissing: Bool
        let track: Detail?

        struct Detail: Decodable {
            let albumId: String
            let albumTitle: String
            let coverAvailable: Bool
            let durationSeconds: Double?
            let format: String
            let releaseGroupMbid: String?
        }
    }
}

/// Une piste prête à lire, quelle que soit la route qui l'a fournie.
/// Codable pour garder les dernières écoutes d'un lancement à l'autre.
nonisolated struct Track: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let cover: String?
    let duration: Double?
    /// L'album à ouvrir : son identifiant dans la discothèque, ou sur MusicBrainz.
    let albumID: String?
    /// L'artiste sur MusicBrainz, pour « Aller à l'artiste ».
    var artistID: String?
    /// FLAC, MP3… affiché sous la barre de lecture.
    let format: String?
}

/// Les titres identiques sont associés dans l’ordre des fichiers de l’album.
nonisolated enum AlbumTrackEntry: Identifiable {
    case owned(Track, number: Int)
    case missing(CatalogTrack)

    var id: String {
        switch self {
        case let .owned(track, _): "owned-\(track.id)"
        case let .missing(track): "missing-\(track.id)"
        }
    }

    /// Le tri des m plages du catalogue coûte O(m log m). Chaque rapprochement
    /// consomme ensuite le dernier index du groupe en temps constant amorti.
    static func ordered(_ tracks: [Track], catalog: [CatalogTrack]?) -> [AlbumTrackEntry] {
        guard let catalog, catalog.count > tracks.count else {
            return tracks.enumerated().map { .owned($1, number: $0 + 1) }
        }
        var indices: [String: [Int]] = [:]
        indices.reserveCapacity(tracks.count)
        for index in tracks.indices.reversed() {
            indices[Discography.titleKey(tracks[index].title), default: []].append(index)
        }
        var consumed = Array(repeating: false, count: tracks.count)
        var rows = catalog.sorted { ($0.discNumber ?? 1, $0.position) < ($1.discNumber ?? 1, $1.position) }
            .map { item -> AlbumTrackEntry in
                guard let index = indices[Discography.titleKey(item.title)]?.popLast() else { return .missing(item) }
                consumed[index] = true
                return .owned(tracks[index], number: item.position)
            }
        for index in tracks.indices where !consumed[index] {
            rows.append(.owned(tracks[index], number: index + 1))
        }
        return rows
    }
}

nonisolated struct Empty: Decodable, Sendable {}
