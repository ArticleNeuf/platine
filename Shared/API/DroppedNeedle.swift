import Coulisse
import Foundation

/// Client de l'API REST de DroppedNeedle.
///
/// Seule la v3 de DroppedNeedle est gérée : la v2 (`/api/v1`) n'existe plus côté serveur.
nonisolated struct DroppedNeedle: Sendable {
    static let prefix = LibraryPath.prefix

    let server: URL
    var token: String?
    var cache = ProfileCache()
    var revision: UUID { cache.revision }

    enum Failure: LocalizedError {
        case status(Int, String)

        var errorDescription: String? {
            switch self {
            case let .status(code, message): "Erreur \(code) : \(message)"
            }
        }
    }

    // MARK: Routes

    func login(username: String, password: String) async throws -> AuthResponse {
        // « bearer » : le jeton dans la réponse, sans cookie de navigateur.
        try await send("POST", "/auth/login", body: ["username": username, "password": password, "transport": "bearer"])
    }

    func discoverQueue() async throws -> DiscoverQueue {
        try await send("GET", "/discover/queue")
    }

    /// Artistes, albums et plages, de la discothèque comme du catalogue.
    func search(_ text: String) async throws -> SearchResponse {
        try await send("GET", "/search", query: [URLQueryItem(name: "q", value: text),
                                                 URLQueryItem(name: "limit_artists", value: "10"),
                                                 URLQueryItem(name: "limit_albums", value: "25")])
    }

    func request(_ album: AlbumRequest) async throws -> RequestAccepted {
        try await send("POST", "/requests/albums", body: album)
    }

    /// Toute une discographie d'un coup, comme « Download discography » du site (500 albums au plus).
    func requestDiscography(_ items: [BatchItem]) async throws -> BatchIntakeResponse {
        try await send("POST", "/requests/batches", body: BatchIntake(items: Array(items.prefix(500))))
    }

    func activeRequests() async throws -> ActiveRequests {
        try await send("GET", "/requests/active")
    }

    func requestHistory(pageSize: Int = 20) async throws -> RequestHistory {
        try await send("GET", "/requests/history", query: [URLQueryItem(name: "page_size", value: String(pageSize))])
    }

    func wanted() async throws -> WantedList {
        try await send("GET", "/requests/wanted")
    }

    // MARK: Bibliothèque locale

    func recentAlbums() async throws -> [LocalAlbum] {
        let page: LocalAlbumPage = try await send("GET", "/library/recently-added", query: [URLQueryItem(name: "limit", value: "24")])
        return page.items
    }

    /// Une page d'albums par ordre alphabétique ; `after` vient de la page précédente.
    func albums(after cursor: String? = nil) async throws -> LocalAlbumPage {
        var query = [URLQueryItem(name: "limit", value: "200"), URLQueryItem(name: "sort", value: "name")]
        if let cursor { query.append(URLQueryItem(name: "after", value: cursor)) }
        return try await send("GET", "/library/albums", query: query)
    }

    /// Les plages qu'on a d'un album, par son identifiant local ou MusicBrainz ; aucune s'il n'y est pas.
    func tracks(of album: String) async throws -> [LocalTrack] {
        var tracks: [LocalTrack] = []
        while true {
            let page: LocalTrackPage = try await send("GET", "/library/albums/match/\(album)", query: [
                URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "offset", value: String(tracks.count)),
            ])
            tracks += page.items
            if page.items.isEmpty || tracks.count >= page.total { return tracks }
        }
    }

    /// L'album MusicBrainz d'un album de la discothèque, pour son catalogue et ses demandes.
    func releaseGroup(ofLibraryAlbum id: String) async -> String? {
        (try? await send("GET", "/library/albums/\(id)") as LocalAlbum)?.releaseGroupMbid
    }

    /// « In the Crate » : des pistes de la bibliothèque, avec la raison de chacune.
    /// Le serveur remplit surtout le bac de disques fraîchement téléchargés : on lui en demande
    /// deux fois plus (40, son maximum) et on garde 20 plages en alternant les raisons (récent, à redécouvrir, même époque, surprise).
    func crate() async throws -> Crate {
        var crate: Crate = try await send("GET", "/library/suggestions", query: [URLQueryItem(name: "limit", value: "40")])
        // Deux plages par album au plus : les « Récent » viennent souvent toutes du même disque.
        let varied = crate.items.interleaved(cap: 2) { $0.albumId ?? $0.albumName }
        crate.items = Array(varied.interleaved { $0.reason ?? "" }.prefix(20))
        return crate
    }

    func searchLibrary(_ text: String) async throws -> LibrarySearch {
        try await send("GET", "/search", query: [URLQueryItem(name: "q", value: text), URLQueryItem(name: "scope", value: "library"),
                                                 URLQueryItem(name: "buckets", value: "albums,tracks"),
                                                 URLQueryItem(name: "limit_albums", value: "20"),
                                                 URLQueryItem(name: "limit_tracks", value: "50")])
    }

    /// Le flux d'une piste, qui accepte les requêtes Range pour avancer dans le morceau.
    func streamURL(_ trackFileID: String) -> URL {
        if Demo.isDemo(server) { return Demo.stream(trackFileID) }
        return LibraryPath.apiRoot(server).appending(path: "stream/local").appending(component: trackFileID)
    }

    // MARK: Compte

    func me() async throws -> User {
        try await send("GET", "/me")
    }

    // MARK: Accueil

    func home() async throws -> Home {
        try await send("GET", "/home")
    }

    /// Les recommandations de la page Discover du web. Pendant que le serveur les recalcule, il les
    /// renvoie vides : on garde alors les dernières reçues, rangées sur l'appareil.
    @concurrent
    func discover() async throws -> Discover {
        let request = URLRequest(url: try LibraryPath.url(server: server, path: "/discover"))
        let payload = try await response(request)
        let latest = try payload.decode { try Self.decoder.decode(Discover.self, from: $0) }
        if latest.generatedAt != nil {
            if !Self.fromDisk { try? cache.store(payload.data, for: "discover.generated") }
            return latest
        }
        guard let saved = try? cache.read("discover.generated"),
              var cached = try? Self.decoder.decode(Discover.self, from: saved) else { return latest }
        cached.fromCache = true
        return cached
    }

    func refreshDiscover() async throws {
        let _: Empty = try await send("POST", "/discover/refresh")
    }

    /// Les 100 albums les plus écoutés de tous les temps, selon ListenBrainz ou Last.fm.
    func yourTopAlbums() async throws -> TopAlbumRange {
        try await send("GET", "/home/your-top/albums", query: [URLQueryItem(name: "range", value: "all_time"),
                                                               URLQueryItem(name: "limit", value: "100")])
    }

    func libraryStats() async throws -> LibraryStats {
        try await send("GET", "/library/stats")
    }

    func localAlbums(matching text: String) async throws -> LocalAlbumPage {
        try await send("GET", "/library/albums", query: [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "limit", value: "50"),
        ])
    }

    /// Les décennies, chacune avec une douzaine de ses albums tirés au hasard.
    func decades() async throws -> Decades {
        let shelves: DecadeShelves = try await send("GET", "/library/decades")
        let client = self
        let albums = await withTaskGroup(of: (Int, [LocalAlbum]).self) { group in
            for shelf in shelves.items {
                group.addTask {
                    let page: LocalAlbumPage? = try? await client.send("GET", "/library/albums", query: [
                        URLQueryItem(name: "decade", value: String(shelf.decade)), URLQueryItem(name: "sort", value: "random"),
                        URLQueryItem(name: "limit", value: "12"),
                    ])
                    return (shelf.decade, page?.items ?? [])
                }
            }
            var found: [Int: [LocalAlbum]] = [:]
            for await (decade, items) in group { found[decade] = items }
            return found
        }
        // Les plus récentes d'abord, comme avant.
        return Decades(items: shelves.items.reversed().map { Decade(decade: $0.decade, label: $0.label, albums: albums[$0.decade] ?? []) })
    }

    /// « Pas pour moi » : le disque ne sera plus proposé. Le serveur recalcule ses recommandations.
    func ignore(_ release: IgnoredRelease) async throws {
        let _: Empty = try await send("POST", "/discover/queue/ignore", body: release)
    }

    /// Des disques à découvrir à partir d'une playlist.
    func suggestions(for playlist: String) async throws -> PlaylistSuggestions {
        try await send("POST", "/discover/playlist-suggestions", body: ["playlist_id": playlist])
    }

    func genre(_ name: String) async throws -> Genre {
        try await send("GET", "/home/genre/\(name)")
    }

    // MARK: Réglages du compte

    func profile() async throws -> Profile {
        try await send("GET", "/me")
    }

    func rename(to displayName: String) async throws -> User {
        try await send("PATCH", "/me", body: ["display_name": displayName])
    }

    func connections() async throws -> Connections {
        try await send("GET", "/me/connections")
    }

    func listeningPreferences() async throws -> ListeningPreferences {
        try await send("GET", "/me/scrobble-preferences")
    }

    func update(_ preferences: ListeningPreferences) async throws -> ListeningPreferences {
        try await send("PUT", "/me/scrobble-preferences", body: preferences)
    }

    func version() async throws -> Version {
        try await send("GET", "/version")
    }

    /// Un onglet des réglages du web, pour ceux qui ne sont pas encore natifs.
    func webSettings(_ tab: String) -> URL {
        var components = URLComponents(url: server.appending(path: "/settings"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "tab", value: tab)]
        return components?.url ?? server
    }

    // MARK: Discothèque complète

    @concurrent
    func lyrics(_ trackFileID: String) async throws -> Lyrics? {
        guard !Demo.isDemo(server) else { return nil }
        let url = try LibraryPath.url(server: server, path: "/library/tracks/\(trackFileID)/lyrics")
        do {
            let payload = try await response(URLRequest(url: url))
            guard !payload.data.isEmpty else { return nil }
            return try payload.decode { try Self.decoder.decode(Lyrics?.self, from: $0) }
        } catch Failure.status(404, _) {
            return nil
        }
    }

    /// Une page de plages par titre ; `after` vient de la page précédente.
    func libraryTracks(after cursor: String? = nil, search: String? = nil) async throws -> LibraryTracks {
        var query = [URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "sort", value: "title")]
        if let cursor { query.append(URLQueryItem(name: "after", value: cursor)) }
        if let search, !search.isEmpty { query.append(URLQueryItem(name: "q", value: search)) }
        return try await send("GET", "/library/tracks", query: query)
    }

    /// `album_artists` : ceux qui ont un album. `contributors` : ceux qui sont seulement invités sur une plage.
    func libraryArtists(after cursor: String? = nil, scope: String = "album_artists") async throws -> LibraryArtists {
        var query = [URLQueryItem(name: "limit", value: "200"), URLQueryItem(name: "scope", value: scope),
                     URLQueryItem(name: "sort", value: "name")]
        if let cursor { query.append(URLQueryItem(name: "after", value: cursor)) }
        return try await send("GET", "/library/artists", query: query)
    }

    // MARK: Playlists

    func playlists() async throws -> Playlists {
        try await send("GET", "/playlists")
    }

    func playlist(_ id: String) async throws -> PlaylistDetail {
        try await send("GET", "/playlists/\(id)")
    }

    func createPlaylist(_ name: String) async throws -> PlaylistDetail {
        try await send("POST", "/playlists", body: ["name": name])
    }

    func renamePlaylist(_ id: String, to name: String) async throws -> PlaylistDetail {
        try await send("PUT", "/playlists/\(id)", body: ["name": name])
    }

    func deletePlaylist(_ id: String) async throws {
        let _: Empty = try await send("DELETE", "/playlists/\(id)")
    }

    func add(_ tracks: [Track], to playlist: String) async throws {
        let _: Empty = try await send("POST", "/playlists/\(playlist)/tracks",
                                      body: PlaylistAddition(tracks: tracks.map(PlaylistTrackInput.init)))
    }

    func removeTrack(_ trackID: String, from playlist: String) async throws {
        let _: Empty = try await send("DELETE", "/playlists/\(playlist)/tracks/\(trackID)")
    }

    func moveTrack(_ trackID: String, in playlist: String, to position: Int) async throws {
        let _: Empty = try await send("PATCH", "/playlists/\(playlist)/tracks/reorder",
                                      body: PlaylistMove(trackId: trackID, newPosition: position))
    }

    // MARK: Classements

    /// Populaire, tendances ou tes tops, sur une période : this_week, this_month, this_year, all_time.
    func chart(_ kind: Chart, range: String, offset: Int) async throws -> ChartPage {
        try await send("GET", "/home/\(kind.rawValue)", query: [
            URLQueryItem(name: "range", value: range),
            URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "offset", value: String(offset)),
        ])
    }

    // MARK: Spotify

    func spotifyPlaylists() async throws -> SpotifyPlaylists {
        try await send("GET", "/acquire/spotify/playlists")
    }

    func importSpotifyPlaylist(_ id: String, name: String) async throws -> SpotifyImport {
        try await send("POST", "/acquire/spotify/playlists/\(id)/import", body: ["name": name])
    }

    // MARK: Suivis

    func followedArtists() async throws -> [FollowedArtist] {
        let list: FollowedArtists = try await send("GET", "/following/artists")
        return list.artists
    }

    /// Les sorties récentes des artistes suivis : le serveur les donne d'un bloc, sans pages.
    func newReleases() async throws -> NewReleases {
        try await send("GET", "/following/new-releases/recent", query: [URLQueryItem(name: "limit", value: "200")])
    }

    func unseenReleases() async throws -> Unseen {
        try await send("GET", "/following/new-releases/unseen-count")
    }

    func markReleasesSeen() async throws -> Unseen {
        try await send("POST", "/following/new-releases/seen")
    }

    func concertCities() async throws -> ConcertCities {
        try await send("GET", "/following/concerts/cities")
    }

    func setConcertCities(_ cities: [ConcertCity]) async throws -> ConcertCities {
        try await send("PUT", "/following/concerts/cities", body: ConcertCities(items: cities))
    }

    func searchCities(_ text: String) async throws -> CitySearch {
        try await send("GET", "/following/concerts/city-search", query: [URLQueryItem(name: "q", value: text)])
    }

    // MARK: Artistes

    func artist(_ id: String) async throws -> Artist {
        try await send("GET", "/artists/\(id)")
    }

    /// Ses titres les plus écoutés : 50, le maximum du serveur, pour remplir « This Is ».
    func topSongs(of id: String) async throws -> TopSongs {
        try await send("GET", "/artists/\(id)/top-songs", query: [URLQueryItem(name: "count", value: "50")])
    }

    func extended(_ id: String) async throws -> ArtistExtended {
        try await send("GET", "/artists/\(id)/extended")
    }

    func topAlbums(of id: String) async throws -> TopAlbums {
        try await send("GET", "/artists/\(id)/top-albums")
    }

    /// Les sorties d'un artiste : la fiche de l'artiste les renvoie vides, celles-ci sont remplies.
    func releases(of id: String) async throws -> ArtistReleases {
        try await send("GET", "/artists/\(id)/releases", query: [URLQueryItem(name: "limit", value: "200")])
    }

    /// Un album du catalogue : son en-tête (date, type) et la plage de l'édition affichée (label, pays…).
    func albumInfo(_ album: String) async throws -> AlbumInfo {
        async let basic: AlbumBasic = send("GET", "/albums/\(album)/basic")
        async let tracks: CatalogTracks = send("GET", "/albums/\(album)/tracks")
        return try await AlbumInfo(basic: basic, tracks: tracks)
    }

    func catalogTracks(of album: String) async throws -> CatalogTracks {
        try await send("GET", "/albums/\(album)/tracks")
    }

    /// Demande une seule plage au disquaire.
    func requestTrack(_ recording: String, _ request: TrackRequest) async throws -> TrackRequestStatus {
        var request = request
        request.recordingMbid = recording
        return try await send("POST", "/requests/tracks", body: request)
    }

    func similarArtists(to id: String) async throws -> SimilarArtists {
        try await send("GET", "/artists/\(id)/similar")
    }

    func follow(_ id: String, _ followed: Bool) async throws -> FollowStatus {
        try await send("PUT", "/artists/\(id)/follow", body: ["followed": followed])
    }

    // MARK: Concerts

    func concerts() async throws -> Concerts {
        try await send("GET", "/following/concerts")
    }

    // MARK: Présence et scrobbling

    /// Ce qu'on écoute, pour que le web l'affiche parmi les sessions en cours.
    func reportNowPlaying(_ report: NowPlayingReport) async throws {
        let _: Empty = try await send("POST", "/now-playing", body: report)
    }

    func clearNowPlaying() async throws {
        let _: Empty = try await send("DELETE", "/now-playing")
    }

    /// L'ancien profil est déjà invalidé quand la tâche s'exécute. Cette
    /// dernière notification n'écrit aucun cache et ne déconnecte personne.
    func endPlaybackSession() async {
        guard let request = try? PlaybackPresence.endRequest(server: server, headers: authHeaders) else { return }
        _ = try? await URLSession.shared.data(for: request)
    }

    func scrobbleNowPlaying(_ listen: Listen) async throws {
        let _: Empty = try await send("POST", "/scrobble/now-playing", body: listen)
    }

    func scrobble(_ listen: Listen) async throws {
        var listen = listen
        // La v3 exige l'heure de l'écoute.
        if listen.timestamp == nil { listen.timestamp = Int(Date.now.timeIntervalSince1970) }
        let _: Empty = try await send("POST", "/scrobble/submit", body: listen)
    }

    static func artistImage(_ mbid: String) -> String {
        prefix + "/covers/artist/\(mbid)?size=500"
    }

    static func cover(_ url: String?, album mbid: String?) -> String? {
        LibraryPath.cover(url, album: mbid)
    }

    static func artwork(album id: String, version: Int? = nil) -> String {
        LibraryPath.artwork(album: id, version: version)
    }

    var authHeaders: [String: String] {
        token.map { ["Authorization": "Bearer \($0)"] } ?? [:]
    }

    /// Une pochette : elles passent par l'API authentifiée, que `AsyncImage`
    /// ne sait pas interroger avec un jeton.
    @concurrent
    func image(_ path: String) async throws -> Data {
        if Demo.isDemo(server), !path.hasPrefix("http") {
            guard let url = Demo.image(path) else { throw URLError(.fileDoesNotExist) }
            if url.isFileURL { return try Data(contentsOf: url) }
            return try await response(URLRequest(url: url)).data
        }
        let url = try LibraryPath.imageURL(server: server, path: path)
        return try await response(URLRequest(url: url)).data
    }

    // MARK: Transport

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    private static let plainDecoder = JSONDecoder()
    private static let plainEncoder = JSONEncoder()

    @concurrent
    fileprivate func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil
    ) async throws -> Response {
        let url = try LibraryPath.url(server: server, path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(body)
        }
        let payload = try await response(request)
        return try payload.decode { data in
            // Les routes qui ne renvoient rien (204) se décodent en `Empty`.
            let empty = data.isEmpty && Response.self == Empty.self
            return try Self.decoder.decode(Response.self, from: empty ? Data("{}".utf8) : data)
        }
    }

    /// Une route lue et écrite telle quelle, pour les réglages : les clés restent
    /// en snake_case, comme le serveur les attend en retour.
    @concurrent
    func json(_ method: String, _ path: String, query: [URLQueryItem] = [], body: JSON? = nil) async throws -> JSON {
        let url = try LibraryPath.url(server: server, path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.plainEncoder.encode(body)
        }
        let payload = try await response(request)
        if payload.data.isEmpty { return .null }
        return try payload.decode { try Self.plainDecoder.decode(JSON.self, from: $0) }
    }

    /// Un fichier envoyé en multipart, comme la photo de profil.
    func upload(_ path: String, field: String, file: Data, filename: String, mimeType: String) async throws -> JSON {
        let url = try LibraryPath.url(server: server, path: path)
        let boundary = "platine-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let payload = try await response(request)
        if payload.data.isEmpty { return .null }
        return try payload.decode { try Self.plainDecoder.decode(JSON.self, from: $0) }
    }

    static var fromDisk: Bool { CachedLoad.fromDisk }

    @concurrent
    private func response(_ request: URLRequest) async throws -> CachedResponse {
        try await cache.response(for: request, service: "DroppedNeedle", fromDisk: Self.fromDisk) { request in
            var request = request
            // Le jeton ne part que vers notre serveur, jamais vers les images externes.
            if request.url?.host() == server.host() {
                for (field, value) in authHeaders { request.setValue(value, forHTTPHeaderField: field) }
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, token != nil, request.url?.host() == server.host() {
                await Session.shared.logout(ifCurrent: revision)
            }
            guard (200 ..< 300).contains(status) else {
                throw Failure.status(status, Self.message(in: data))
            }
            return data
        }
    }

    /// Le message d'une erreur de l'API : `{"error": {"message"}}` ou `{"detail"}`.
    private static func message(in data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let error = json?["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return json?["detail"] as? String ?? String(decoding: data.prefix(200), as: UTF8.self)
    }
}

nonisolated private struct PlaylistAddition: Encodable, Sendable {
    let tracks: [PlaylistTrackInput]
}

nonisolated private struct PlaylistTrackInput: Encodable, Sendable {
    let trackName: String
    let artistName: String
    let albumName: String
    let albumId: String?
    let artistId: String?
    let trackSourceId: String
    let coverUrl: String?
    var sourceType = "local"
    let format: String?
    let duration: Double?

    init(_ track: Track) {
        trackName = track.title
        artistName = track.artist
        albumName = track.album
        albumId = track.albumID
        artistId = track.artistID
        trackSourceId = track.id
        coverUrl = track.cover
        format = track.format
        duration = track.duration
    }
}

nonisolated private struct PlaylistMove: Encodable, Sendable {
    let trackId: String
    let newPosition: Int
}
