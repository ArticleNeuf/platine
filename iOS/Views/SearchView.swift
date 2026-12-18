import SwiftUI

/// Recherche dans la bibliothèque pour écouter, et dans MusicBrainz pour demander.
struct SearchView: View {
    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    // Les onglets de l’iPad et le navigateur Mac peuvent disparaître pendant une recherche.
    // Les autres présentations, notamment sur Apple TV, gardent leur propre état.
    var text: Binding<String>?
    var path: Binding<NavigationPath>?
    @State private var ownText = Self.initialQuery
    @State private var ownPath = NavigationPath()
    static let initialQuery = {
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
    @State private var libraryError: String?
    @State private var allAlbums = false
    @State private var allTracks = false
    @State private var recent: [LocalAlbum] = []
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

    private var query: String { (text ?? $ownText).wrappedValue.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack(path: path ?? $ownPath) {
            SearchPage(text: text ?? $ownText, prompt: "Album, artiste ou morceau", history: history,
                       loading: loadingLibrary || loadingCatalogue, isEmpty: isEmpty, error: libraryError ?? error) {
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
                if genres.isEmpty, history.items.isEmpty, !recent.isEmpty {
                    heading("Écoutés récemment")
                    ForEach(recent) { album in albumLink(album) }
                }
            } results: {
                if !isEmpty, let message = libraryError ?? error {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                if loadingCatalogue, artists.isEmpty, isEmpty { skeletonArtists }
                if artists.count == 1, let artist = artists.first {
                    NavigationLink(value: ArtistRef(id: artist.musicbrainzId, name: artist.title)) {
                        HStack(spacing: 12) {
                            Cover(path: artist.thumbUrl ?? DroppedNeedle.artistImage(artist.musicbrainzId),
                                  size: 54 * TV.scale, radius: 27 * TV.scale)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(artist.title).font(.headline)
                                Text("Artiste").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .pointer()
                    .listRowBackground(Color.clear)
                } else if !artists.isEmpty {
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
                if !library.albums.isEmpty {
                    heading("Dans ta discothèque")
                    ForEach(library.albums.prefix(allAlbums ? library.albums.count : 3)) { album in albumLink(album) }
                    if !allAlbums, library.albums.count > 3 {
                        Button("Voir les \(library.albums.count) albums") { allAlbums = true }
                            .pointer().listRowBackground(Color.clear)
                    }
                }
                if !library.tracks.isEmpty {
                    trackHeading
                    let tracks = library.tracks.prefix(allTracks ? library.tracks.count : 5)
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                        TrackRow(track: item.track) {
                            player.play(library.tracks.map(\.track), from: index, using: client)
                        }
                    }
                }
                if loadingCatalogue, catalogue.isEmpty { skeletonRows("Chez le disquaire") }
                if !catalogue.isEmpty {
                    heading("Chez le disquaire")
                    ForEach(catalogue) { album in
                        HStack {
                            let destination = LocalAlbum(musicbrainzId: album.musicbrainzId, name: album.title,
                                                         artistName: album.artist ?? "", artistMbid: nil, year: album.year,
                                                         trackCount: nil, primaryFormat: nil, coverUrl: album.coverUrl,
                                                         releaseGroupMbid: album.musicbrainzId)
                            NavigationLink(value: destination) {
                                AlbumRow(cover: album.coverUrl, title: album.title,
                                         subtitle: [album.artist, album.year.map(String.init)].compactMap(\.self).joined(separator: " · ")) {
                                    EmptyView()
                                }
                            }
                            .buttonStyle(.plain).pointer()
                            RequestButton(album: AlbumRequest(musicbrainzId: album.musicbrainzId, artist: album.artist,
                                                              album: album.title, year: album.year),
                                          alreadyThere: album.requested)
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .task { await loadSuggestions() }
            #if !os(tvOS)
            .navigationDestination(item: $openedGenre) { GenreView(name: $0) }
            #endif
            .platineDestinations(ownHeader: true)
            .task(id: query) { await search(query) }
        }
    }

    @ViewBuilder private var trackHeading: some View {
        let count = library.tracks.count
        if !allTracks, count > 5 {
            HStack {
                heading("Morceaux")
                Spacer(minLength: 12)
                Button("Voir les \(count)") { allTracks = true }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityLabel("Voir les \(count) morceaux")
                    .pointer()
            }
            .listRowBackground(Color.clear)
            .noRowSeparator()
        } else {
            heading("Morceaux")
        }
    }

    private func albumLink(_ album: LocalAlbum) -> some View {
        NavigationLink(value: album) {
            AlbumRow(cover: album.cover, title: album.name, subtitle: album.artistName) { EmptyView() }
        }
        .pointer()
        .listRowBackground(Color.clear)
    }

    private func loadSuggestions() async {
        guard genres.isEmpty, recent.isEmpty, let home = try? await client.home(), !Task.isCancelled else { return }
        #if !os(tvOS)
        genres = home.topGenres?.items ?? []
        #endif
        recent = (home.recentlyPlayed?.items ?? []).filter { $0.mbid != nil || $0.localId != nil }
            .prefix(6).map(\.album)
    }

    private func heading(_ title: String) -> some View { ListHeading(title: title) }

    private var isEmpty: Bool {
        library.tracks.isEmpty && library.albums.isEmpty && catalogue.isEmpty && artists.isEmpty
    }

    private func search(_ query: String) async {
        library = LibrarySearch(albums: [], tracks: [])
        catalogue = []
        artists = []
        error = nil
        libraryError = nil
        allAlbums = false
        allTracks = false
        loadingLibrary = !query.isEmpty
        loadingCatalogue = !query.isEmpty
        guard !query.isEmpty else { return }
        await history.search(query, after: .milliseconds(400)) {
            #if DEBUG
            if DebugScreen.slow { try? await Task.sleep(for: .seconds(30)) }
            guard !Task.isCancelled else { return false }
            #endif
            async let local: Void = searchLibrary(query)
            async let remote: Void = searchCatalogue(query)
            _ = await (local, remote)
            return !isEmpty
        }
    }

    /// La bibliothèque peut manquer (pas de dossier local) sans bloquer le catalogue.
    private func searchLibrary(_ query: String) async {
        do {
            let found = try await client.searchLibrary(query)
            guard !Task.isCancelled else { return }
            library = found
        } catch {
            guard !Task.isCancelled else { return }
            libraryError = "Discothèque indisponible. " + error.localizedDescription
        }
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
            self.error = "Catalogue indisponible. " + error.localizedDescription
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
