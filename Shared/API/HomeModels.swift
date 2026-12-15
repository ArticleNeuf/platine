import Foundation

// MARK: Accueil

/// Une section de l'accueil ou de Discover : la v3 les envoie en liste, chacune avec sa clé et sa forme.
nonisolated private struct PageSection: Decodable {
    let key: String
    let content: Content

    struct Content: Decodable {
        let shape: String
        let shelf: HomeSection?
        let shelves: [HomeSection]?
        let entries: [BecauseYouListen]?
        let picks: TopPicks?
        let weekly: WeeklyExploration?
    }
}

/// Les sections d'une page, rangées par clé.
nonisolated private struct Sections {
    private var byKey: [String: PageSection.Content] = [:]

    init(_ container: KeyedDecodingContainer<AnyKey>) {
        let list: [PageSection] = container.lossyList(AnyKey("sections"))
        for section in list { byKey[section.key] = section.content }
    }

    func shelf(_ key: String) -> HomeSection? { byKey[key]?.shelf }
    func shelves(_ key: String) -> [HomeSection]? { byKey[key]?.shelves }
    func entries(_ key: String) -> [BecauseYouListen]? { byKey[key]?.entries }
    func picks(_ key: String) -> TopPicks? { byKey[key]?.picks }
    func weekly(_ key: String) -> WeeklyExploration? { byKey[key]?.weekly }
}

nonisolated struct Home: Decodable, Sendable {
    let recentlyPlayed: HomeSection?
    let popularAlbums: HomeSection?
    let trendingArtists: HomeSection?
    let yourTopAlbums: HomeSection?
    let recommendedArtists: HomeSection?
    let freshReleases: HomeSection?
    let favoriteArtists: HomeSection?
    let topGenres: HomeSection?
    let weeklyExploration: WeeklyExploration?

    init(from decoder: Decoder) throws {
        let sections = Sections(try decoder.container(keyedBy: AnyKey.self))
        recentlyPlayed = sections.shelf("recently_played")
        popularAlbums = sections.shelf("popular_albums")
        trendingArtists = sections.shelf("trending_artists")
        yourTopAlbums = sections.shelf("your_top_albums")
        recommendedArtists = sections.shelf("artists_you_might_like")
        freshReleases = sections.shelf("fresh_releases")
        favoriteArtists = sections.shelf("favorite_artists")
        topGenres = sections.shelf("genre_list")
        weeklyExploration = sections.weekly("weekly_exploration")
    }
}

/// La playlist hebdomadaire de ListenBrainz, faite pour chacun.
nonisolated struct WeeklyExploration: Decodable, Sendable {
    let title: String
    let playlistDate: String
    let tracks: [WeeklyTrack]
}

nonisolated struct WeeklyTrack: Decodable, Sendable {
    let title: String
    let artistName: String
    let albumName: String
    let artistMbid: String?
    let releaseGroupMbid: String?
    let coverUrl: String?
}

nonisolated struct Decades: Decodable, Sendable {
    let items: [Decade]
}

/// Les décennies telles que le serveur les donne : sans leurs albums.
nonisolated struct DecadeShelves: Decodable, Sendable {
    let items: [Shelf]

    struct Shelf: Decodable, Sendable {
        let decade: Int
        let label: String
    }
}

nonisolated struct Decade: Decodable, Sendable, Identifiable {
    let decade: Int
    let label: String
    let albums: [LocalAlbum]

    var id: Int { decade }
}

nonisolated struct Genre: Decodable, Sendable {
    let genre: String
    let library: GenreShelf?
    let popular: GenreShelf?
}

nonisolated struct GenreShelf: Decodable, Sendable {
    let artists: [HomeItem]
    let albums: [HomeItem]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        artists = c.lossyList(AnyKey("artists"))
        albums = c.lossyList(AnyKey("albums"))
    }
}

nonisolated struct HomeSection: Decodable, Sendable {
    let title: String
    /// artists, albums, tracks ou genres.
    let type: String
    let items: [HomeItem]
    /// La graine d'une station de radio.
    var radioSeedType: String? = nil
    var radioSeedId: String? = nil

    init(title: String, type: String, items: [HomeItem]) {
        self.title = title
        self.type = type
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        title = c.value("title") ?? ""
        type = c.value("type") ?? ""
        items = c.lossyList(AnyKey("items"))
        radioSeedType = c.value("radio_seed_type")
        radioSeedId = c.value("radio_seed_id")
    }
}

/// Un artiste, un album, un morceau ou un style de l'accueil : la v3 les distingue par `kind`,
/// on les lit tous avec des champs facultatifs.
nonisolated struct HomeItem: Decodable, Sendable, Identifiable {
    let name: String
    let mbid: String?
    let artistName: String?
    let artistMbid: String?
    let imageUrl: String?
    let inLibrary: Bool?
    let requested: Bool?
    let listenCount: Int?
    /// L'identifiant dans la discothèque, quand on l'a.
    var localId: String? = nil

    var id: String { mbid ?? localId ?? name }

    var album: LocalAlbum {
        LocalAlbum(musicbrainzId: mbid ?? localId ?? "", name: name, artistName: artistName ?? "",
                   artistMbid: artistMbid, year: nil, trackCount: nil, primaryFormat: nil, coverUrl: imageUrl,
                   releaseGroupMbid: mbid)
    }

    var artist: ArtistRef? { mbid.map { ArtistRef(id: $0, name: name) } }

    /// Une image pour une mosaïque : la sienne, sinon la pochette de l'album.
    var artwork: String? { LibraryPath.cover(imageUrl, album: mbid) }

    init(name: String, mbid: String?, artistName: String?, artistMbid: String?, imageUrl: String?, inLibrary: Bool?,
         requested: Bool?, listenCount: Int?, localId: String? = nil) {
        self.name = name
        self.mbid = mbid
        self.artistName = artistName
        self.artistMbid = artistMbid
        self.imageUrl = imageUrl
        self.inLibrary = inLibrary
        self.requested = requested
        self.listenCount = listenCount
        self.localId = localId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let name: String = c.value("title") ?? c.value("name") else {
            throw DecodingError.keyNotFound(AnyKey("name"), .init(codingPath: c.codingPath, debugDescription: "Ni titre ni nom"))
        }
        self.name = name
        mbid = c.value("musicbrainz_id")
        artistName = c.value("artist_name")
        artistMbid = c.value("artist_id") ?? c.value("artist_mbid")
        imageUrl = c.value("image_url") ?? c.value("cover_url")
        inLibrary = c.value("in_library")
        requested = c.value("requested")
        listenCount = c.value("listen_count")
        localId = c.value("local_id")
    }
}

nonisolated struct LibraryStats: Decodable, Sendable {
    let totalTracks: Int
    let totalAlbums: Int
    let totalArtists: Int
    let totalSizeBytes: Int
    let formatBreakdown: [String: Int]?

    var totalSizeHuman: String { Int64(totalSizeBytes).formatted(.byteCount(style: .file)) }

    var formats: String {
        (formatBreakdown ?? [:]).sorted { $0.value > $1.value }.map { $0.key.uppercased() }.joined(separator: " · ")
    }
}

// MARK: Discover

nonisolated struct Discover: Decodable, Sendable {
    let topPicks: TopPicks?
    let dailyMixes: [HomeSection]?
    let radioSections: [HomeSection]?
    let becauseYouListenTo: [BecauseYouListen]?
    let listenersLikeYou: HomeSection?
    let rediscover: HomeSection?
    let missingEssentials: HomeSection?
    let artistsYouMightLike: HomeSection?
    let popularInYourGenres: HomeSection?
    let newFromFollowed: HomeSection?
    let anniversaries: HomeSection?
    let unexploredGenres: HomeSection?
    let genreList: HomeSection?
    let genreArtwork: [String: GenreArtwork]?
    let globallyTrending: HomeSection?
    let refreshing: Bool?
    let generatedAt: Double?
    /// Les dernières recommandations gardées sur l'appareil, pendant que le serveur recalcule.
    var fromCache = false

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let sections = Sections(c)
        topPicks = sections.picks("top_picks")
        dailyMixes = sections.shelves("daily_mixes")
        radioSections = sections.shelves("radio_sections")
        becauseYouListenTo = sections.entries("because_you_listen_to")
        listenersLikeYou = sections.shelf("listeners_like_you")
        rediscover = sections.shelf("rediscover")
        missingEssentials = sections.shelf("missing_essentials")
        artistsYouMightLike = sections.shelf("artists_you_might_like")
        popularInYourGenres = sections.shelf("popular_in_your_genres")
        newFromFollowed = sections.shelf("new_from_followed")
        anniversaries = sections.shelf("anniversaries")
        unexploredGenres = sections.shelf("unexplored_genres")
        genreList = sections.shelf("genre_list")
        genreArtwork = c.value("genre_artwork")
        globallyTrending = sections.shelf("globally_trending")
        refreshing = c.value("refreshing")
        generatedAt = c.value("generated_at")
    }

    /// Sans date, le serveur n'a pas ces recommandations sous la main, même s'il ne dit pas
    /// `refreshing` : il renvoie alors tout vide, puis les retrouve une minute plus tard.
    var isPending: Bool { refreshing == true || generatedAt == nil }

    /// Vrai tant que le serveur n'a encore rien calculé pour soi.
    var isEmpty: Bool {
        (topPicks?.items.isEmpty ?? true) && (dailyMixes ?? []).isEmpty && (radioSections ?? []).isEmpty
            && (becauseYouListenTo ?? []).isEmpty
            && [listenersLikeYou, rediscover, missingEssentials, artistsYouMightLike, popularInYourGenres,
                newFromFollowed, anniversaries].allSatisfy { $0?.items.isEmpty ?? true }
    }
}

/// Les pochettes d'un genre, s'il en a dans la discothèque.
nonisolated struct GenreArtwork: Decodable, Sendable {
    struct Album: Decodable, Sendable {
        let albumId: String
        let coverVersion: Int?
    }

    let albums: [Album]?

    var covers: [String?] {
        (albums ?? []).map { LibraryPath.artwork(album: $0.albumId, version: $0.coverVersion) }
    }
}

nonisolated struct IgnoredRelease: Encodable, Sendable {
    let releaseGroupMbid: String
    let artistMbid: String
    let releaseName: String
    let artistName: String
}

nonisolated struct PlaylistSuggestions: Decodable, Sendable {
    let suggestions: HomeSection
}

nonisolated struct TopPicks: Decodable, Sendable {
    let items: [TopPick]

    init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("items"))
    }
}

nonisolated struct TopPick: Decodable, Sendable, Identifiable {
    let album: HomeItem
    let matchPct: Int?
    let reasons: [String]?
    let seedArtist: String?

    var id: String { album.id }
}

nonisolated struct BecauseYouListen: Decodable, Sendable, Identifiable {
    let seedArtist: String
    let seedArtistMbid: String
    let section: HomeSection

    var id: String { seedArtistMbid }
}

nonisolated extension Array {
    /// Alterne les groupes (un élément de chacun à tour de rôle), dans l'ordre où ils apparaissent,
    /// avec au plus `cap` éléments par groupe.
    func interleaved(cap: Int = .max, by group: (Element) -> String) -> [Element] {
        var order: [String] = []
        var groups: [String: [Element]] = [:]
        for item in self {
            let key = group(item)
            if groups[key] == nil { order.append(key) }
            if groups[key, default: []].count < cap { groups[key, default: []].append(item) }
        }
        var result: [Element] = []
        for round in 0 ..< (groups.values.map(\.count).max() ?? 0) {
            for key in order where round < groups[key]!.count { result.append(groups[key]![round]) }
        }
        return result
    }
}
