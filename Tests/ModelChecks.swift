import Foundation

/// Vérifie les modèles de l'app sans serveur, trousseau ni interface.
@main
enum ModelChecks {
    static func main() throws {
        try accounts()
        library()
        discography()
        decoding()
        print("Platine — comptes, discographie et modèles v3 vérifiés")
    }

    private static func accounts() throws {
        let original = Account(server: "https://music.invalid", userID: "a", name: "Ann")
        let updated = Account(server: original.server, userID: "a", name: "Anne")
        let user = Account(server: original.server, userID: "b", name: "Simon")
        let server = Account(server: "https://other.invalid", userID: "a", name: "Ann")
        let saved = [original, user, updated, server]
        precondition(Set(saved).count == 3)
        let data = try JSONEncoder().encode(saved)
        let restored = try JSONDecoder().decode([Account].self, from: data)
        let accounts = Account.deduplicated(restored)
        precondition(accounts.map(\.name) == ["Anne", "Simon", "Ann"])
        precondition(accounts.map(\.id) == [original.id, user.id, server.id])
        let removed = Account(server: original.server, userID: "c", name: "Zoé")
        let selection = [original, user, updated, user, server, removed]
        precondition(updated.companions(selection, among: accounts) == [user])
        precondition(user.companions(selection, among: accounts).map(\.name) == ["Anne"])
        precondition(server.companions(selection, among: accounts).isEmpty)
        precondition(updated.companions([], among: accounts).isEmpty)
    }

    private static func discography() {
        precondition(Discography.titleKey("Discovery (Beta Version)") == "discovery")
        precondition(Discography.titleKey("Discovery - 2011 Remaster") == "discovery")
        precondition(Discography.titleKey("Abbey Road (Super Deluxe Edition)") == "abbey road")
        precondition(Discography.titleKey("One More Time (Radio Edit)") == "one more time")
        precondition(Discography.titleKey("Harder, Better, Faster, Stronger") == "harder better faster stronger")
        precondition(Discography.titleKey("Revolution 909 (Live)") == "revolution 909 live")
        let releases = ArtistReleases(
            albums: [Release(id: "a", title: "Discovery (Beta Version)", type: "Album", year: 2001, inLibrary: false),
                     Release(id: "b", title: "Discovery", type: "Album", year: 2001, inLibrary: true),
                     Release(id: "c", title: "Alive 2007", type: "Album", year: 2007, inLibrary: false)],
            eps: [], singles: [])
        let sorted = Discography(releases)
        precondition(sorted.albums.map(\.id) == ["c", "b"])
    }

    /// Exemples synthétiques conformes aux formes de l'OpenAPI v3, avec clés snake_case.
    private static func decoding() {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
            do { return try decoder.decode(T.self, from: Data(json.utf8)) }
            catch { fatalError("Décodage de \(T.self) impossible. \(error)") }
        }
        let user = decode(User.self, #"{"id":"a","display_name":"Anne","role":"user","avatar_url":"/avatars/a.jpg"}"#)
        precondition(user?.avatarUrl == "/avatars/a.jpg")
        let withoutPhoto = decode(User.self, #"{"id":"b","display_name":"Simon","role":"user"}"#)
        precondition(withoutPhoto?.avatarUrl == nil)
        let album = decode(LocalAlbumPage.self, """
        {"items":[{"id":"loc-1","title":"Vol. 1","artist_name":"The Plot in You","artist_id":"a","artist_mbid":"m-1",
        "release_group_mbid":"rg-1","track_count":1,"format":"flac","cover_available":true,"total_size_bytes":10,
        "date_added":1793709775.9,"art_missing":false,"favorite":false,"identity_state":"x","is_compilation":false,
        "total_duration_seconds":208}],"next":"c2","total":201}
        """)
        precondition(album?.items.first?.name == "Vol. 1" && album?.items.first?.releaseGroupMbid == "rg-1" && album?.next == "c2")
        precondition(album?.items.first?.cover == "/api/v3/library/albums/loc-1/artwork?size=500")
        let home = decode(Home.self, """
        {"sections":[{"key":"popular_albums","zone":"whats_hot","content":{"shape":"shelf","shelf":{"title":"Populaire",
        "type":"albums","items":[{"kind":"album","title":"Discovery","musicbrainz_id":"rg-2","artist_name":"Daft Punk",
        "in_library":true,"requested":false,"local_id":"loc-2"}]}}},
        {"key":"weekly_exploration","zone":"for_you","content":{"shape":"weekly","weekly":{"title":"W","playlist_date":"2026-11-16",
        "source_url":"u","tracks":[{"title":"T","artist_name":"A","album_name":"B"}]}}}],
        "genre_artwork":{},"genre_artwork_schema_version":"1","refreshing":false,"service_prompts":[]}
        """)
        precondition(home?.popularAlbums?.items.first?.name == "Discovery" && home?.popularAlbums?.items.first?.localId == "loc-2")
        precondition(home?.weeklyExploration?.playlistDate == "2026-11-16")
        let discover = decode(Discover.self, """
        {"sections":[{"key":"daily_mixes","zone":"made_for_you","content":{"shape":"shelves","shelves":[{"title":"Daily Mix 1 - Rock",
        "type":"albums","items":[]}]}},{"key":"top_picks","zone":"for_you","content":{"shape":"picks","picks":{"title":"P",
        "personalizing":false,"items":[{"album":{"title":"X","in_library":false,"requested":false},"match_pct":51,"reasons":[]}]}}}],
        "discover_queue_enabled":true,"genre_artwork":{},"genre_artwork_schema_version":"1","refreshing":false,
        "service_prompts":[],"generated_at":1794000000}
        """)
        precondition(discover?.dailyMixes?.first?.title == "Daily Mix 1 - Rock" && discover?.topPicks?.items.first?.matchPct == 51)
        precondition(discover?.isPending == false)
        let artist = decode(Artist.self, """
        {"name":"Muse","musicbrainz_id":"m","albums":[{"id":"r1","in_library":true,"requested":false}],"eps":[],"singles":[],
        "aliases":[],"tags":["rock"],"external_links":[],"followed":true,"images":{"fanart_url":"f","fanart_url_2":"f2","thumb_url":"t"},
        "appears_in_library":true,"auto_download":false,"auto_download_state":"off","in_library":true,"release_group_count":1,
        "service_status":null,"source":"musicbrainz"}
        """)
        precondition(artist?.fanartUrl2 == "f2" && artist?.thumbUrl == "t" && artist?.albums?.first?.inLibrary == true)
        let tracks = decode(LibraryTracks.self, """
        {"items":[{"id":"t1","title":"Divide","album_id":"loc-1","album_title":"Vol. 1","artist_name":"A","album_artist_name":"A",
        "release_group_mbid":"2cb5da39-27ed-44ea-8f02-f0d4af3bec9e","artist_mbid":"m-1","duration_seconds":208.8,"format":"flac","cover_available":false,
        "art_missing":true,"disc_number":1,"track_number":1,"favorite":false,"file_size_bytes":1,"row_revision":1}],"total":1}
        """)
        precondition(tracks?.items.first?.track.albumID == "loc-1" && tracks?.items.first?.track.cover?.contains("release-group/2cb5da39-27ed-44ea-8f02-f0d4af3bec9e") == true)
        let prefs = decode(ListeningPreferences.self, #"{"scrobble_to_lastfm":true}"#)
        precondition(prefs?.scrobbleToLastfm == true && prefs?.nowPlayingVisibility == "full")
        let search = decode(SearchResponse.self, """
        {"albums":[{"title":"Homework","musicbrainz_id":"rg-3","artist":"Daft Punk","in_library":false,"requested":false,
        "art_missing":false,"kind":"album","score":1},{"title":"Sans id","in_library":false,"requested":false,"art_missing":true,
        "kind":"album","score":1}],"artists":[],"tracks":[],"album_status":"ok","artist_status":"ok","track_status":"ok"}
        """)
        precondition(search?.albums.map(\.musicbrainzId) == ["rg-3"])
    }
}
