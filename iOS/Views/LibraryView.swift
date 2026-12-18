import SwiftUI

/// La discothèque, rangée comme la Bibliothèque de Musique : les rayons en
/// haut, les disques fraîchement pressés en dessous.
struct LibraryView: View {
    @Environment(\.client) private var client
    @Environment(Session.self) private var session
    @State private var recent: [LocalAlbum]?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    #if os(tvOS)
                    PageTitle("Discothèque") {
                        if session.isAdmin {
                            NavigationLink { LibraryControlsView() } label: { HeaderIcon("shield") }
                                .cardButton()
                                .accessibilityLabel("Admin")
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, -12)
                    #endif
                    VStack(spacing: 0) {
                        category("Playlists", "music.note.list") { PlaylistsView() }
                        category("Artistes", "music.microphone") { ArtistsView() }
                        category("Albums", "square.stack") { AlbumsView() }
                        category("Morceaux", "music.note") { TracksView() }
                    }
                    .padding(.horizontal)

                    if recent?.isEmpty != true {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Fraîchement pressés").font(.display(20, relativeTo: .title3))
                            MediaGrid(layout: .init(minimum: 150, spacing: 16, rowSpacing: 20, margin: 0)) {
                                if recent == nil { SkeletonGrid(count: 6) }
                                ForEach(recent ?? []) { album in
                                    NavigationLink(value: album) { AlbumCard(album: album) }.cardButton()
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .pageBackground()
            #if targetEnvironment(macCatalyst)
            .navigationTitle("Discothèque")
            .toolbar {
                if session.isAdmin {
                    NavigationLink { LibraryControlsView() } label: { Label("Admin", systemImage: "shield") }.pointer()
                }
            }
            #elseif !os(tvOS)
            .rootPageHeader("Discothèque", showsAction: session.isAdmin) {
                NavigationLink { LibraryControlsView() } label: { Label("Admin", systemImage: "shield") }
            }
            #endif
            .platineDestinations(ownHeader: true)
            .task { recent = (try? await client.recentAlbums()) ?? [] }
            .refreshable { recent = (try? await client.recentAlbums()) ?? [] }
        }
    }

    private func category(_ title: String, _ symbol: String, @ViewBuilder destination: () -> some View) -> some View {
        NavigationLink(value: Route("library-\(title)", page: destination)) {
            LibraryCategory(title, symbol, separator: true)
        }
        .rowButton()
    }
}

// MARK: Albums

/// Ranger une liste de la discothèque : par ordre alphabétique, ou par écoutes.
enum LibrarySort: String {
    case name, listens
}

/// La grille de la discothèque, comme Films et Séries de Projecteur : une colonne de plus qu'avant
/// (trois sur iPhone), chaque pochette au bord gauche de sa case (centrée, elle laissait un vide à gauche).
enum LibraryGrid {
    @MainActor static var layout: MediaGridLayout {
        #if os(tvOS)
        let margin: CGFloat = 16
        #else
        let margin = Screen.listMargin
        #endif
        return MediaGridLayout(minimum: Screen.isWide ? 125 : 100, spacing: 16, rowSpacing: 20, margin: margin)
    }
}

/// Les écoutes connues, par album et par artiste. Le serveur n'a pas d'identifiant commun avec
/// la discothèque : on rapproche par titre et artiste.
nonisolated struct ListenCounts: Codable, Equatable, Sendable {
    private var albums: [String: Int] = [:]
    private var artists: [String: Int] = [:]

    @MainActor private static var memory: (revision: UUID, value: ListenCounts?)?

    @MainActor static func clearMemory() { memory = nil }

    init(_ top: [HomeItem] = []) {
        for item in top {
            guard let count = item.listenCount, let artist = item.artistName else { continue }
            albums[Self.key(item.name, artist)] = count
            artists[Discography.titleKey(artist), default: 0] += count
        }
    }

    /// Les dernières connues : gardées en mémoire pour éviter un décodage JSON à chaque rendu.
    @MainActor static var saved: ListenCounts? {
        let session = Session.shared
        if let memory, memory.revision == session.revision { return memory.value }
        let decoded: ListenCounts? = ProfilePreferences.shared.value(forKey: session.listenCountsKey)
        memory = (session.revision, decoded)
        return decoded
    }

    @MainActor static func fresh(using client: DroppedNeedle) async throws -> ListenCounts {
        let top = try await client.yourTopAlbums().items
        let counts = await Self.build(top)
        guard !Task.isCancelled, client.cache.isValid, client.revision == Session.shared.revision else {
            throw CancellationError()
        }
        let key = client.cache.preferenceKey("listenCounts")
        memory = (client.revision, counts)
        ProfilePreferences.shared.save(counts, forKey: key) { client.cache.isValid }
        return counts
    }

    @concurrent
    private static func build(_ top: [HomeItem]) async -> ListenCounts {
        ListenCounts(top)
    }

    private static func key(_ album: String, _ artist: String) -> String {
        Discography.titleKey(album) + "|" + Discography.titleKey(artist)
    }

    func count(album: String, artist: String) -> Int? { albums[Self.key(album, artist)] }
    func count(artist: String) -> Int? { artists[Discography.titleKey(artist)] }

    /// Les plus écoutés d'abord ; ceux qu'on ne connaît pas à la suite, par ordre alphabétique.
    static func ranked<Item>(_ items: [Item], name: (Item) -> String, count: (Item) -> Int?) -> [Item] {
        let keyed: [(item: Item, title: String, count: Int)] = items.map { ($0, name($0), count($0) ?? -1) }
        return keyed.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.map(\.item)
    }

    @concurrent
    static func rankedAsync<Item: Sendable>(_ items: [Item], name: @Sendable (Item) -> String,
                                            count: @Sendable (Item) -> Int?) async -> [Item] {
        ranked(items, name: name, count: count)
    }
}

/// D'où viennent les chiffres, et pourquoi tout n'en a pas.
private struct ListensNote: View {
    var unavailable = false

    var body: some View {
        Text(unavailable ? "Écoutes indisponibles pour l'instant : la liste reste par ordre alphabétique."
             : "Écoutes de ton historique ListenBrainz ou Last.fm, sur tes 100 albums les plus écoutés.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tous les albums de la discothèque.
struct AlbumsView: View {
    @State private var loader = CursorLoader<LocalAlbum>()
    @State private var refresh = RefreshCoordinator()
    @Environment(\.client) private var client
    @AppStorage("albumsSort") private var sort = LibrarySort.name
    @State private var catalog: LibraryCatalog<LocalAlbum>?
    @State private var listens = LibraryListens.saved
    @State private var display = LibraryDisplayStore<LibraryDisplay<LocalAlbum>>()
    @State private var error: String?
    /// Par titre : par artiste plutôt que par nom d'album.
    @AppStorage("albumsByArtist") private var byArtist = false
    /// Par titre ou par artiste : la grille d'un seul tenant, ou en sections.
    @AppStorage("albumsSectioned") private var sectioned = true
    /// Les genres de l'accueil (ceux de la discothèque), et les albums du genre choisi.
    @State private var genres: [String] = []
    @State private var genre: String?
    @State private var genreFailure: String?
    @State private var genreRequest: UUID?
    @State private var genreAlbums: LibraryCatalog<LocalAlbum>?

    private var source: LibraryCatalog<LocalAlbum>? { genre == nil ? catalog : genreAlbums }

    private var displayKey: LibraryDisplayKey? {
        guard let source else { return nil }
        #if os(tvOS)
        // Sur Apple TV les genres suivent l’ordre du serveur.
        let order: LibraryDisplayKey.Order = genre != nil ? .name : sort == .listens ? .listens : byArtist ? .artist : .name
        let ascending = order != .listens
        let query = ""
        let grouped = sectioned && genre == nil
        #else
        let order: LibraryDisplayKey.Order = sort == .listens ? .listens : byArtist ? .artist : .name
        let grouped = sectioned
        #endif
        guard order != .listens || listens != nil else { return nil }
        return LibraryDisplayKey(profile: client.revision, catalog: source.revision,
                                 listens: order == .listens ? listens?.revision : nil,
                                 order: order, ascending: ascending, sectioned: grouped,
                                 query: query, genre: genre)
    }

    #if os(tvOS)
    /// Sur Apple TV, comme les Films de Projecteur : les tris en liste à gauche, la grille de Coulisse,
    /// d'un seul tenant ou en sections (lettres, artistes).
    @State private var opened: LocalAlbum?

    private var tvBody: some View {
        TVFilterPage {
            Section {
                TVFilter("Titre", "textformat", on: genre == nil && sort == .name && !byArtist) { genre = nil; sort = .name; byArtist = false }
                TVFilter("Artiste", "music.microphone", on: genre == nil && sort == .name && byArtist) { genre = nil; sort = .name; byArtist = true }
                TVFilter("Écoutes", "chart.bar", on: genre == nil && sort == .listens) { genre = nil; sort = .listens }
            }
            // Comme les genres des Films de Projecteur.
            if !genres.isEmpty {
                Section {
                    ForEach(genres, id: \.self) { name in
                        TVFilter(name.capitalized, MusicGenre.symbol(name), on: genre == name) { choose(genre: name) }
                    }
                } header: {
                    FilterTitle("Genres")
                }
            }
        } content: {
            if let result = display.value, result.key.genre == genre, source != nil {
                TVGrid(sections: result.tvSections, itemSize: TVGridCell<EmptyView>.size,
                       toggle: sort == .listens || genre != nil ? nil : .init(title: sectioned ? "Sections" : "Grille",
                                                                            symbol: sectioned ? "rectangle.grid.1x2" : "square.grid.3x3") { sectioned.toggle() },
                       prefetch: { albums in
                           Cover.prefetch(albums.compactMap(\.cover), pixels: 512, client: client)
                       },
                       presentation: { AnyHashable($0) }, select: { opened = $0 }) { album, focused in
                    TVGridCell(title: album.name, subtitle: album.artistName, focused: focused) {
                        Cover(path: album.cover, size: TVGridCell<EmptyView>.side, radius: 0)
                    }
                    .environment(\.client, client)
                    // Une case réutilisée repart de zéro, sans la pochette de l'album d'avant.
                    .id(album.id)
                }
                .padding(.top, -TVGridStrip.height)
            } else {
                TVGridSkeleton()
            }
        }
        .navigationDestination(item: $opened) { AlbumView(album: $0) }
    }
    #else
    /// Rechoisir le tri en cours l'inverse, comme Films et Séries de Projecteur.
    @AppStorage("albumsAscending") private var ascending = true
    /// Le champ de l'en-tête : filtre les albums déjà chargés, sans requête.
    @State private var query = ""

    /// Titre, artiste ou écoutes : les deux réglages d'Apple TV (`sort`, `byArtist`) en un seul choix.
    private var order: Binding<String> {
        Binding(get: { sort == .listens ? "listens" : byArtist ? "artist" : "name" },
                set: { sort = $0 == "listens" ? .listens : .name; byArtist = $0 == "artist" })
    }

    @ViewBuilder private var grid: some View {
        let layout = LibraryGrid.layout
        if let result = display.value, result.key.genre == genre, source != nil {
            if result.isEmpty, catalog?.items.isEmpty != true, error == nil, !result.key.query.isEmpty || genre != nil {
                CollectionStatus.filtered { query = ""; genre = nil }
            } else if case let .letters(sections) = result.rows {
                LetterGrid(sections, layout: layout) { card($0) }
            } else {
                ScrollView {
                    if result.key.order == .listens {
                        ListensNote(unavailable: listens?.counts == nil).padding(.horizontal, layout.margin).padding(.top)
                    }
                    MediaGrid(layout: layout) {
                        if case let .groups(groups) = result.rows {
                            MediaSections(groups) { card($0) }
                        } else if case let .flat(items) = result.rows {
                            ForEach(items) { card($0) }
                        }
                    }
                    .padding(.vertical)
                }
                .defaultScrollAnchor(DebugScreen.anchor)
                .scrollIndicators(.never)
            }
        } else {
            ScrollView {
                MediaGrid(layout: layout) { SkeletonGrid(count: 24) }.padding(.vertical)
            }
            .scrollIndicators(.never)
        }
    }

    private func card(_ album: LocalAlbum) -> some View {
        NavigationLink(value: album) {
            VStack(alignment: .leading, spacing: 2) {
                AlbumCard(album: album)
                if let count = display.value?.counts[album.id] {
                    Text("\(count.formatted()) écoutes").font(.caption.weight(.medium)).foregroundStyle(Color.sage)
                }
            }
        }
        .cardButton()
    }

    /// « Titre ↑ », comme Films et Séries de Projecteur : le tri en cours en clair ; le rechoisir
    /// inverse l'ordre. Titre et artiste de A à Z d'abord, les écoutes de la plus écoutée.
    private var sortMenu: some View {
        SortMenu([SortOption("name", "Titre", symbol: "textformat", ascendingFirst: true),
                  SortOption("artist", "Artiste", symbol: "music.microphone", ascendingFirst: true),
                  SortOption("listens", "Écoutes", symbol: "chart.bar")],
                 selection: order, ascending: $ascending)
    }

    /// Les genres de la discothèque, « Tous » d'abord, la puce choisie pleine. Pas de puces écoutés /
    /// pas écoutés : le serveur ne dit pas quels albums ont été écoutés.
    @ViewBuilder private var genreChips: some View {
        if !genres.isEmpty {
            FilterBar {
                FilterChip("Tous", selected: genre == nil) { genre = nil }
                ForEach(genres, id: \.self) { name in
                    FilterChip(name.capitalized, selected: genre == name) { choose(genre: name) }
                }
            }
        }
    }
    #endif

    /// Les albums qu'on a dans un genre, demandés au serveur.
    private func choose(genre name: String) {
        guard genre != name else { return }
        genre = name
        genreAlbums = nil
    }

    private func loadGenre(_ name: String) async {
        // Le geste d'actualisation et la sélection peuvent interroger le même genre.
        guard !Task.isCancelled, genre == name else { return }
        let request = UUID()
        genreRequest = request
        do {
            let found = (try await client.genre(name)).library?.albums.map(\.album) ?? []
            guard !Task.isCancelled, genreRequest == request, genre == name else { return }
            let next = await LibraryCatalog.make(found, genre: true)
            guard !Task.isCancelled, client.cache.isValid, genre == name, genreRequest == request else { return }
            genreAlbums = next
            genreFailure = nil
        } catch {
            guard !Task.isCancelled, client.cache.isValid, genre == name, genreRequest == request else { return }
            genreFailure = error.localizedDescription
        }
    }

    var body: some View {
        Group {
            #if os(tvOS)
            tvBody
            #else
            grid
            #endif
        }
        .overlay {
            if catalog?.items.isEmpty == true, genre == nil, error == nil {
                ContentUnavailableView("Aucun disque dans les bacs", systemImage: "music.note.house")
            }
        }
        .pageBackground()
        #if os(tvOS)
        .navigationTitle("Albums")
        #else
        // Comme Films et Séries de Projecteur : le grand titre, le tri et la grille en verre à droite,
        // la recherche et les genres dessous ; l'en-tête se replie au défilement.
        .collectionHeader("Albums", query: $query, prompt: "Rechercher dans les albums") {
            sortMenu
            if sort == .name {
                CollectionModeButton(sectioned: $sectioned, base: .grid)
            }
        } below: {
            genreChips
        }
        #endif
        .task {
            guard catalog == nil else { await load(); return }
            // La liste gardée sur l'appareil d'abord, puis le serveur.
            await CachedLoad.run { await load() }
        }
        .task(id: displayKey) {
            guard let key = displayKey, let source, display.value?.key != key else { return }
            await display.update {
                await LibraryDisplay.build(key, catalog: source, listens: listens?.counts, previous: display.value)
            }
        }
        .task(id: genre) {
            genreFailure = nil
            if let genre { await loadGenre(genre) }
        }
        .collectionFailure(genreFailure ?? error, hasContent: genreFailure == nil && source?.items.isEmpty == false) {
            if let genre, genreFailure != nil { await loadGenre(genre) } else { await load() }
        }
        .task {
            let next = await LibraryListens.load(using: client, previous: listens)
            if !Task.isCancelled, client.cache.isValid { listens = next }
        }
        .task { genres = (try? await client.home())?.topGenres?.items.map(\.name) ?? [] }
        .refreshable {
            if let genre { await loadGenre(genre) } else { await load() }
        }
    }

    private func load() async {
        await refresh.run { await readPages() }
    }

    private func readPages() async {
        do {
            let items = try await loader.load(disk: CachedLoad.fromDisk) { cursor in
                let page = try await client.albums(after: cursor)
                return (page.items, page.next)
            }
            let next = await LibraryCatalog.make(items)
            guard !Task.isCancelled, client.cache.isValid else { return }
            catalog = next
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard !CachedLoad.fromDisk, !Task.isCancelled, client.cache.isValid else { return }
            self.error = error.localizedDescription
        }
    }
}

// MARK: Artistes

/// Les artistes de la discothèque, en médaillons ronds comme dans Musique.
struct ArtistsView: View {
    @State private var loader = CursorLoader<LibraryArtist>()
    @State private var error: String?
    @State private var refresh = RefreshCoordinator()
    @Environment(\.client) private var client
    @AppStorage("artistsSort") private var sort = LibrarySort.name
    @State private var catalog: LibraryCatalog<LibraryArtist>?
    @State private var listens = LibraryListens.saved
    @State private var display = LibraryDisplayStore<LibraryDisplay<LibraryArtist>>()
    /// Par nom : la liste par lettre (et sa réglette), ou d'un seul tenant.
    @AppStorage("artistsSectioned") private var sectioned = true

    private var displayKey: LibraryDisplayKey? {
        guard let catalog, sort == .name || listens != nil else { return nil }
        #if os(tvOS)
        let ascending = sort != .listens
        let query = ""
        #endif
        return LibraryDisplayKey(profile: client.revision, catalog: catalog.revision,
                                 listens: sort == .listens ? listens?.revision : nil,
                                 order: sort == .name ? .name : .listens, ascending: ascending,
                                 sectioned: sectioned, query: query, genre: nil)
    }

    #if os(tvOS)
    @State private var opened: ArtistRef?

    /// Comme les albums : les tris à gauche, les artistes en médaillons sur la grille de Coulisse.
    private var tvBody: some View {
        TVFilterPage {
            TVFilter("Nom", "textformat", on: sort == .name) { sort = .name }
            TVFilter("Écoutes", "chart.bar", on: sort == .listens) { sort = .listens }
        } content: {
            if let result = display.value {
                TVGrid(sections: result.tvSections, itemSize: TVGridCell<EmptyView>.size,
                       toggle: sort == .listens ? nil : .init(title: sectioned ? "Sections" : "Grille",
                                                             symbol: sectioned ? "rectangle.grid.1x2" : "square.grid.3x3") { sectioned.toggle() },
                       prefetch: { artists in
                           let paths = artists.compactMap { ArtistDirectory.shared.ref(id: $0.musicbrainzArtistId, named: $0.name).map { DroppedNeedle.artistImage($0.id) } }
                           Cover.prefetch(paths, pixels: 512, client: client)
                       },
                       presentation: { artist in
                           AnyHashable([artist.name, artist.musicbrainzArtistId ?? "", String(artist.albumCount ?? 0)])
                       },
                       select: { artist in opened = ArtistDirectory.shared.ref(id: artist.musicbrainzArtistId, named: artist.name) }) { artist, focused in
                    TVGridCell(title: artist.name, subtitle: "\(artist.albumCount ?? 0) album\((artist.albumCount ?? 0) > 1 ? "s" : "")", focused: focused) {
                        Cover(path: ArtistDirectory.shared.ref(id: artist.musicbrainzArtistId, named: artist.name).map { DroppedNeedle.artistImage($0.id) },
                              size: TVGridCell<EmptyView>.side, radius: TVGridCell<EmptyView>.side / 2)
                    }
                    .environment(\.client, client)
                    .id(artist.id)
                }
                .padding(.top, -TVGridStrip.height)
            } else {
                TVGridSkeleton()
            }
        }
        .navigationDestination(item: $opened) { artistPage($0) }
    }

    #else
    /// Rechoisir le tri en cours l'inverse, comme les albums.
    @AppStorage("artistsAscending") private var ascending = true
    /// Le champ de l'en-tête : filtre les artistes déjà chargés, sans requête.
    @State private var query = ""

    @ViewBuilder private var list: some View {
        if let result = display.value, result.isEmpty, error == nil, !result.key.query.isEmpty, catalog?.items.isEmpty != true {
            CollectionStatus.filtered { query = "" }
        } else if let result = display.value, case let .letters(sections) = result.rows {
            LetterList(sections) { row($0) }
        } else {
            List {
                if let result = display.value {
                    if result.key.order == .listens {
                        ListensNote(unavailable: listens?.counts == nil).listRowBackground(Color.clear).noRowSeparator()
                    }
                    if case let .groups(groups) = result.rows {
                        ForEach(groups, id: \.title) { section in
                            ListHeading(title: section.title ?? "")
                            ForEach(section.items) { row($0) }
                        }
                    } else if case let .flat(items) = result.rows {
                        ForEach(items) { row($0) }
                    }
                } else {
                    SkeletonRows(count: 12, side: 48, round: true)
                }
            }
            .listStyle(.plain)
            .defaultScrollAnchor(DebugScreen.anchor)
            .scrollIndicators(.never)
        }
    }

    /// Nom ou écoutes, comme les albums : « Nom ↑ » en verre ; rechoisir le tri en cours l'inverse.
    private var sortMenu: some View {
        SortMenu([SortOption(LibrarySort.name, "Nom", symbol: "textformat", ascendingFirst: true),
                  SortOption(LibrarySort.listens, "Écoutes", symbol: "chart.bar")],
                 selection: $sort, ascending: $ascending)
    }
    #endif

    var body: some View {
        Group {
            #if os(tvOS)
            tvBody
            #else
            list
            #endif
        }
        .pageBackground()
        #if os(tvOS)
        .navigationTitle("Artistes")
        #else
        // Comme les albums : le grand titre, le tri et les sections en verre à droite, la recherche dessous.
        .collectionHeader("Artistes", query: $query, prompt: "Rechercher dans les artistes") {
            sortMenu
            if sort == .name {
                CollectionModeButton(sectioned: $sectioned, base: .list)
            }
        } below: {
            EmptyView()
        }
        #endif
        .task {
            guard catalog == nil else { await load(); return }
            await CachedLoad.run { await load() }
        }
        .overlay {
            if catalog?.items.isEmpty == true, error == nil {
                ContentUnavailableView("Aucun artiste", systemImage: "music.mic")
            }
        }
        .task(id: displayKey) {
            guard let key = displayKey, let catalog, display.value?.key != key else { return }
            await display.update {
                await LibraryDisplay.build(key, catalog: catalog, listens: listens?.counts, previous: display.value)
            }
        }
        .collectionFailure(error, hasContent: catalog?.items.isEmpty == false) { await load() }
        .task {
            let next = await LibraryListens.load(using: client, previous: listens)
            if !Task.isCancelled, client.cache.isValid { listens = next }
        }
    }

    @ViewBuilder
    private func row(_ artist: LibraryArtist) -> some View {
        let ref = ArtistDirectory.shared.ref(id: artist.musicbrainzArtistId, named: artist.name)
        let content = HStack(spacing: 14) {
            Cover(path: ref.map { DroppedNeedle.artistImage($0.id) }, size: 48, radius: 24)
            Text(artist.name).oneLine()
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let count = display.value?.counts[artist.id] {
                    Text(count.formatted()).font(.subheadline.monospacedDigit().weight(.medium)).foregroundStyle(Color.sage)
                        .accessibilityLabel("\(count) écoutes")
                }
                Text("^[\(artist.albumCount ?? 0) album](inflect: true) · ^[\(artist.trackCount ?? 0) plage](inflect: true)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize()
        }
        Group {
            if let ref {
                NavigationLink(value: ref) { content }.navigationLinkIndicatorVisibility(.hidden).pointer()
            } else {
                content
            }
        }
        .macRowSpacing()
        .listRowBackground(Color.clear)
    }

    private func load() async {
        await refresh.run { await readPages() }
    }

    private func readPages() async {
        do {
            let items = try await loader.load(disk: CachedLoad.fromDisk) { cursor in
                let page = try await client.libraryArtists(after: cursor)
                return (page.items, page.next)
            }
            let next = await LibraryCatalog.make(items)
            guard !Task.isCancelled, client.cache.isValid else { return }
            catalog = next
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard !CachedLoad.fromDisk, !Task.isCancelled, client.cache.isValid else { return }
            self.error = error.localizedDescription
        }
    }
}

// MARK: Morceaux

/// Tous les morceaux, par titre, avec une recherche ; un tap lance la liste.
struct TracksView: View {
    @State private var loader = CursorLoader<Track>()
    @State private var error: String?
    @State private var displayedQuery: String?
    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var tracks: [Track] = []
    @State private var sections: [LetterSection<Track>] = []
    @State private var total: Int?
    @State private var search = ""

    var body: some View {
        // La liste par lettre de Coulisse ; pas de réglette pendant une recherche.
        LetterList(total == nil ? [] : sections, showsRail: search.isEmpty && total != nil) {
            if total == nil, error == nil { SkeletonRows(count: 12) }
            if total != nil, !tracks.isEmpty {
                Button { player.play(tracks.shuffled(), using: client) } label: {
                    Label("Lecture aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                }
                .echoPrimaryButton()
                .controlSize(.large)
                .pointer()
                .listRowBackground(Color.clear)
                .noRowSeparator()
            }
        } row: { track in
            TrackRow(track: track) {
                player.play(tracks, from: tracks.firstIndex(of: track) ?? 0, using: client)
            }
        }
        .overlay { if total == 0, error == nil { ContentUnavailableView.search(text: search) } }
        .pageBackground()
        #if os(tvOS)
        .navigationTitle("Morceaux")
        .searchable(text: $search, prompt: "Chercher une plage")
        #else
        // Comme les albums et les artistes : le grand titre, la recherche dessous, repliés au défilement.
        .collectionHeader("Morceaux", query: $search, prompt: "Chercher une plage") {
            EmptyView()
        } below: {
            EmptyView()
        }
        #endif
        .collectionFailure(error, hasContent: !sections.isEmpty) { await load(search) }
        .task(id: search) {
            let query = search
            if displayedQuery != query {
                sections = []
                tracks = []
                error = nil
                total = nil
            }
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                await load(query)
            } else {
                await CachedLoad.run { await load(query) }
            }
        }
    }

    private func load(_ query: String) async {
        do {
            let items = try await loader.load(query: query, disk: CachedLoad.fromDisk) { cursor in
                let page = try await client.libraryTracks(after: cursor, search: query)
                return (page.items.map(\.track), page.next)
            }
            let index = await Alphabet.index(items) { $0.title }
            guard !Task.isCancelled, client.cache.isValid, search == query else { return }
            sections = index
            total = items.count
            error = nil
            displayedQuery = query
            tracks = sections.flatMap(\.items)
        } catch is CancellationError {
            return
        } catch {
            guard !CachedLoad.fromDisk, !Task.isCancelled, client.cache.isValid, search == query else { return }
            self.error = error.localizedDescription
        }
    }
}

/// « Récemment ajoutés » : les derniers albums entrés dans la discothèque.
struct RecentAlbumsView: View {
    @Environment(\.client) private var client
    @State private var albums: [LocalAlbum]?

    var body: some View {
        ScrollView {
            MediaGrid(layout: LibraryGrid.layout) {
                if albums == nil { SkeletonGrid() }
                ForEach(albums ?? []) { album in
                    NavigationLink(value: album) { AlbumCard(album: album) }.cardButton()
                }
            }
            .padding(.vertical)
        }
        .scrollIndicators(.never)
        .pageBackground()
        .navigationTitle("Récemment ajoutés")
        .task { albums = (try? await client.recentAlbums()) ?? [] }
    }
}
