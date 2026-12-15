import SwiftUI

/// Recherche dans la bibliothèque pour écouter, et dans MusicBrainz pour demander.
struct SearchView: View {
    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var text = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "platineQuery") ?? ""
        #else
        ""
        #endif
    }()
    @State private var library = LibrarySearch(albums: [], tracks: [])
    @State private var catalogue: [SearchResult] = []
    @State private var artists: [SearchResult] = []
    @State private var error: String?
    // Deux sources de vitesses différentes : la discothèque répond vite, MusicBrainz moins.
    @State private var loadingLibrary = false
    @State private var loadingCatalogue = false
    @State private var history: SearchHistory = {
        let session = Session.shared
        let key = session.searchHistoryKey
        let revision = session.revision
        return SearchHistory(UserDefaults.standard.stringArray(forKey: key) ?? []) { items in
            guard session.revision == revision else { return }
            UserDefaults.standard.set(items, forKey: key)
        }
    }()
    /// Ses styles les plus écoutés, pour « Explorer » quand on n'a encore rien tapé.
    @State private var genres: [HomeItem] = []
    /// Le style ouvert depuis « Explorer ».
    @State private var openedGenre: String?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            SearchPage(text: $text, prompt: "Un disque, un artiste, une plage…", history: history,
                       loading: loadingLibrary || loadingCatalogue, isEmpty: isEmpty, error: error) {
                #if !os(tvOS)
                if !genres.isEmpty {
                    let width: CGFloat = Screen.isWide ? 150 : 100
                    ExploreGrid(minimum: width) {
                        ForEach(genres) { genre in
                            Button { openedGenre = genre.name } label: {
                                MixCard(title: genre.name.capitalized, subtitle: "", covers: [], width: width, genre: genre.name)
                            }
                            .pointer()
                        }
                    }
                }
                #endif
            } results: {
                if loadingCatalogue, artists.isEmpty { skeletonArtists }
                if !artists.isEmpty {
                    heading("Artistes")
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 14) {
                            ForEach(artists.prefix(10)) { artist in
                                NavigationLink(value: ArtistRef(id: artist.musicbrainzId, name: artist.title)) {
                                    ArtistBubble(name: artist.title,
                                                 image: artist.thumbUrl ?? DroppedNeedle.artistImage(artist.musicbrainzId),
                                                 size: 90)
                                }
                                .cardButton()
                            }
                        }
                    }
                    .railScroll()
                    .listRowBackground(Color.clear)
                    .noRowSeparator()
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                if loadingLibrary, library.tracks.isEmpty, library.albums.isEmpty { skeletonRows("Morceaux") }
                if !library.tracks.isEmpty {
                    heading("Morceaux")
                    ForEach(Array(library.tracks.enumerated()), id: \.element.id) { index, item in
                        TrackRow(track: item.track) {
                            player.play(library.tracks.map(\.track), from: index, using: client)
                        }
                    }
                }
                if !library.albums.isEmpty {
                    heading("Dans ta discothèque")
                    ForEach(library.albums) { album in
                        NavigationLink(value: album) {
                            AlbumRow(cover: album.cover, title: album.name, subtitle: album.artistName) {
                                EmptyView()
                            }
                        }
                        .pointer()
                        .listRowBackground(Color.clear)
                    }
                }
                if loadingCatalogue, catalogue.isEmpty { skeletonRows("Chez le disquaire") }
                if !catalogue.isEmpty {
                    heading("Chez le disquaire")
                    ForEach(catalogue) { album in
                        AlbumRow(
                            cover: album.coverUrl,
                            title: album.title,
                            subtitle: [album.artist, album.year.map(String.init)]
                                .compactMap(\.self).joined(separator: " · ")
                        ) {
                            RequestButton(
                                album: AlbumRequest(
                                    musicbrainzId: album.musicbrainzId,
                                    artist: album.artist,
                                    album: album.title,
                                    year: album.year
                                ),
                                alreadyThere: album.inLibrary || album.requested
                            )
                        }
                    }
                }
            }
            #if !os(tvOS)
            .task { await loadGenres() }
            .navigationDestination(item: $openedGenre) { GenreView(name: $0) }
            #endif
            .platineDestinations(ownHeader: true)
            .task(id: query) { await search(query) }
        }
    }

    #if !os(tvOS)
    // ponytail: les styles de l'accueil (`genre_list`), sans image ; ceux de /discover ont des
    // pochettes (`genre_artwork`) mais la page entière est lourde à charger pour ça.
    private func loadGenres() async {
        guard genres.isEmpty else { return }
        genres = (try? await client.home())?.topGenres?.items ?? []
    }
    #endif

    private func heading(_ title: String) -> some View { ListHeading(title: title) }

    private var isEmpty: Bool {
        library.tracks.isEmpty && library.albums.isEmpty && catalogue.isEmpty && artists.isEmpty
    }

    private func search(_ query: String) async {
        guard !query.isEmpty else {
            library = LibrarySearch(albums: [], tracks: [])
            catalogue = []
            artists = []
            error = nil
            loadingLibrary = false
            loadingCatalogue = false
            return
        }
        // Le squelette dès la première lettre, sans attendre la fin de la frappe.
        loadingLibrary = true
        loadingCatalogue = true
        await history.search(query, after: .milliseconds(400)) {
            #if DEBUG
            if DebugScreen.slow { try? await Task.sleep(for: .seconds(30)) }
            guard !Task.isCancelled else { return false }
            #endif
            library = LibrarySearch(albums: [], tracks: [])
            catalogue = []
            artists = []
            error = nil
            async let local: Void = searchLibrary(query)
            async let remote: Void = searchCatalogue(query)
            _ = await (local, remote)
            return !isEmpty
        }
    }

    /// La bibliothèque peut manquer (pas de dossier local) sans bloquer le catalogue.
    private func searchLibrary(_ query: String) async {
        let found = try? await client.searchLibrary(query)
        guard !Task.isCancelled else { return }
        library = found ?? LibrarySearch(albums: [], tracks: [])
        loadingLibrary = false
    }

    private func searchCatalogue(_ query: String) async {
        do {
            let found = try await client.search(query)
            guard !Task.isCancelled else { return }
            catalogue = found.albums.filter { !$0.inLibrary }
            artists = found.artists ?? []
        } catch {
            // Une requête annulée parce qu'on continue à taper n'est pas une erreur.
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loadingCatalogue = false
    }

    // MARK: Squelettes

    @ViewBuilder
    private var skeletonArtists: some View {
        heading("Artistes")
        HStack(spacing: 14) {
            ForEach(0 ..< 5, id: \.self) { _ in
                VStack(spacing: 8) {
                    Circle().fill(Color.base300).frame(width: 90, height: 90).skeletonPulse()
                    SkeletonLine(width: 60)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .listRowBackground(Color.clear)
        .noRowSeparator()
        .accessibilityLabel("Artistes, chargement")
    }

    @ViewBuilder
    private func skeletonRows(_ title: String) -> some View {
        heading(title)
        SkeletonRows(count: 3)
    }
}

#if DEBUG
extension SearchHistory {
    /// Vérification lancée avec `-platineSelfTest YES`.
    static func check() {
        var saved: [String] = []
        let history = SearchHistory(["Daft Punk", "Muse", "cafe"]) { saved = $0 }
        history.remember("muse")
        assert(saved == ["muse", "Daft Punk", "cafe"])
        history.remember("Café")
        assert(saved == ["Café", "muse", "Daft Punk"])
        for index in 1 ... 20 { history.remember(String(index)) }
        assert(history.items == (6 ... 20).reversed().map(String.init))
        history.remove("20")
        assert(saved.first == "19")
        history.clear()
        assert(saved.isEmpty)
    }
}
#endif
