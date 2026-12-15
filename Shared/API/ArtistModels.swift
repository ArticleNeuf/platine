import Foundation

// MARK: Artistes

/// De quoi ouvrir la page d'un artiste.
nonisolated struct ArtistRef: Hashable, Sendable {
    let id: String
    let name: String
}

nonisolated struct Artist: Decodable, Sendable {
    let name: String
    let musicbrainzId: String
    let disambiguation: String?
    /// Group, Person, Orchestra…
    let type: String?
    /// Code pays : GB, FR…
    let country: String?
    let lifeSpan: LifeSpan?
    let image: String?
    let fanartUrl: String?
    let fanartUrl2: String?
    let fanartUrl3: String?
    let fanartUrl4: String?
    let wideThumbUrl: String?
    let thumbUrl: String?
    let tags: [String]?
    let aliases: [String]?
    let externalLinks: [ExternalLink]?
    let followed: Bool?
    let albums: [Release]?
    let singles: [Release]?
    let eps: [Release]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        name = c.value("name") ?? ""
        musicbrainzId = c.value("musicbrainz_id") ?? ""
        disambiguation = c.value("disambiguation")
        type = c.value("type")
        country = c.value("country")
        lifeSpan = c.value("life_span")
        let images: ArtistImages? = c.value("images")
        image = images?.thumbUrl
        fanartUrl = images?.fanartUrl
        fanartUrl2 = images?.fanartUrl2
        fanartUrl3 = images?.fanartUrl3
        fanartUrl4 = images?.fanartUrl4
        wideThumbUrl = images?.wideThumbUrl
        thumbUrl = images?.thumbUrl
        tags = c.value("tags")
        aliases = c.value("aliases")
        externalLinks = c.lossyList(AnyKey("external_links"))
        followed = c.value("followed")
        albums = c.lossyList(AnyKey("albums"))
        singles = c.lossyList(AnyKey("singles"))
        eps = c.lossyList(AnyKey("eps"))
    }

    private struct ArtistImages: Decodable {
        let fanartUrl: String?
        let fanartUrl2: String?
        let fanartUrl3: String?
        let fanartUrl4: String?
        let wideThumbUrl: String?
        let thumbUrl: String?
    }
}

nonisolated struct Release: Decodable, Sendable, Identifiable {
    let id: String?
    let title: String?
    let type: String?
    let year: Int?
    let inLibrary: Bool?

    func album(by artist: ArtistRef) -> LocalAlbum {
        LocalAlbum(musicbrainzId: id ?? "", name: title ?? "", artistName: artist.name, artistMbid: artist.id,
                   year: year, trackCount: nil, primaryFormat: nil, coverUrl: nil, releaseGroupMbid: id)
    }
}

nonisolated struct LifeSpan: Decodable, Sendable {
    /// AAAA ou AAAA-MM-JJ.
    let begin: String?
    let end: String?
}

nonisolated struct ExternalLink: Decodable, Sendable {
    let type: String?
    let url: String
    let label: String?
}

/// La biographie, à part de la fiche de l'artiste.
nonisolated struct ArtistExtended: Decodable, Sendable {
    let description: String?
}

nonisolated struct TopAlbums: Decodable, Sendable {
    let albums: [TopAlbum]

    init(from decoder: Decoder) throws {
        albums = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("albums"))
    }
}

nonisolated struct TopAlbum: Decodable, Sendable {
    let title: String
    let listenCount: Int?
}

nonisolated struct ArtistReleases: Decodable, Sendable {
    let albums: [Release]
    let eps: [Release]
    let singles: [Release]

    init(albums: [Release], eps: [Release], singles: [Release]) {
        self.albums = albums
        self.eps = eps
        self.singles = singles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        albums = c.lossyList(AnyKey("albums"))
        eps = c.lossyList(AnyKey("eps"))
        singles = c.lossyList(AnyKey("singles"))
    }
}

/// L'en-tête d'un album du catalogue.
nonisolated struct AlbumBasic: Decodable, Sendable {
    let releaseDate: String?
    let type: String?
    let artistId: String?
    let albumThumbUrl: String?
}

nonisolated struct AlbumInfo: Sendable {
    let releaseDate: String?
    let type: String?
    let label: String?
    let country: String?
    /// En millisecondes.
    let totalLength: Int?
    let albumBackUrl: String?
    let albumCdartUrl: String?
    let catalog: CatalogTracks

    init(basic: AlbumBasic, tracks: CatalogTracks) {
        releaseDate = basic.releaseDate
        type = basic.type
        label = tracks.label
        country = tracks.country
        totalLength = tracks.totalLength
        // La v3 ne donne plus le verso ni la galette.
        albumBackUrl = nil
        albumCdartUrl = nil
        catalog = tracks
    }
}

nonisolated struct CatalogTracks: Decodable, Sendable {
    let tracks: [CatalogTrack]
    let selectedReleaseMbid: String?
    var label: String? = nil
    var country: String? = nil
    /// En millisecondes.
    var totalLength: Int? = nil
}

/// Une plage d'un album du catalogue : pas de fichier, mais de quoi la demander.
nonisolated struct CatalogTrack: Decodable, Sendable, Identifiable {
    let position: Int
    let title: String
    let discNumber: Int?
    /// En millisecondes.
    let length: Int?
    let recordingId: String?

    var id: String { "\(discNumber ?? 1)-\(position)-\(title)" }
}

nonisolated struct TrackRequest: Encodable, Sendable {
    let artistName: String
    let trackTitle: String
    let albumTitle: String?
    let durationSeconds: Int?
    let releaseGroupMbid: String?
    let artistMbid: String?
    let releaseMbid: String?
    /// Rempli par `requestTrack`.
    var recordingMbid: String = ""

    init(artistName: String, trackTitle: String, albumTitle: String?, durationSeconds: Int?, releaseGroupMbid: String?,
         artistMbid: String?, releaseId: String?) {
        self.artistName = artistName
        self.trackTitle = trackTitle
        self.albumTitle = albumTitle
        self.durationSeconds = durationSeconds
        self.releaseGroupMbid = releaseGroupMbid
        self.artistMbid = artistMbid
        releaseMbid = releaseId
    }
}

nonisolated struct TrackRequestStatus: Decodable, Sendable {
    /// awaiting_approval, queued…
    let status: String
}

nonisolated struct TopSongs: Decodable, Sendable {
    let songs: [TopSong]

    init(songs: [TopSong]) { self.songs = songs }

    init(from decoder: Decoder) throws {
        songs = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("songs"))
    }
}

nonisolated struct TopSong: Decodable, Sendable {
    let title: String
    let artistName: String
    let recordingMbid: String?
    let releaseGroupMbid: String?
    let originalReleaseMbid: String?
    let releaseName: String?
    /// Toutes écoutes confondues sur ListenBrainz ou Last.fm, pas les tiennes.
    let listenCount: Int?
}

nonisolated struct SimilarArtists: Decodable, Sendable {
    let similarArtists: [SimilarArtist]

    init(from decoder: Decoder) throws {
        similarArtists = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("similar_artists"))
    }
}

nonisolated struct SimilarArtist: Decodable, Sendable, Identifiable {
    let musicbrainzId: String
    let name: String
    let imageUrl: String?

    var id: String { musicbrainzId }
}

nonisolated struct FollowStatus: Decodable, Sendable {
    let followed: Bool
}

// MARK: Concerts

nonisolated struct Concerts: Decodable, Sendable {
    /// Faux quand l'admin n'a branché aucune source (Ticketmaster, Skiddle).
    let configured: Bool
    let items: [Concert]

    init(configured: Bool, items: [Concert]) {
        self.configured = configured
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        configured = c.value("configured") ?? false
        items = c.lossyList(AnyKey("items"))
    }
}

nonisolated struct Concert: Decodable, Sendable, Identifiable {
    let artistMbid: String
    let artistName: String
    let eventName: String
    /// AAAA-MM-JJ, à l'heure de la salle.
    let localDate: String
    /// scheduled, cancelled ou rescheduled.
    let status: String
    let sourceEventId: String
    let venueName: String?
    let city: String?
    let startsAt: String?
    let ticketUrl: String?

    var id: String { sourceEventId }
}
