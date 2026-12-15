import SwiftUI

// MARK: Tout voir

/// Un classement complet sur la période choisie : populaire, tendances ou tes tops.
struct ChartView: View {
    let chart: Chart
    let title: String

    @Environment(\.client) private var client
    @State private var range = "this_month"
    @State private var items: [HomeItem] = []
    @State private var hasMore = true
    @State private var loading = false
    @State private var loadError: String?
    @State private var offset = 0
    @State private var request = UUID()

    private static let ranges = [("this_week", "Semaine"), ("this_month", "Mois"), ("this_year", "Année"), ("all_time", "Toujours")]

    var body: some View {
        ScrollView {
            FilterChips(options: Self.ranges.map { ($0.0, $0.1) }, selection: $range)
                .padding(.horizontal)

            if chart == .trending {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 16)], spacing: 20) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        if let artist = item.artist {
                            NavigationLink(value: artist) {
                                ArtistBubble(name: item.name, image: item.imageUrl ?? DroppedNeedle.artistImage(artist.id), size: 100)
                            }
                            .cardButton()
                            .onAppear { if index == items.count - 1 { Task { await loadMore() } } }
                        }
                    }
                }
                .padding()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        NavigationLink(value: item.album) {
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumCard(album: item.album, playable: item.inLibrary == true)
                                if item.inLibrary == true { Pill(text: "Dans les bacs") }
                                else if item.requested == true { Pill(text: "Demandé", color: .sky) }
                            }
                        }
                        .cardButton()
                        .onAppear { if index == items.count - 1 { Task { await loadMore() } } }
                    }
                }
                .padding()
            }
            if let loadError { LoadStatusRow(loadError, retry: loadMore).padding() }
        }
        .overlay {
            if loading, items.isEmpty, loadError == nil { SkeletonList() }
            else if !loading, items.isEmpty, loadError == nil { ContentUnavailableView("Rien sur cette période", systemImage: "chart.bar") }
        }
        .pageBackground()
        .navigationTitle(title)
        .inlineTitle()
        .task(id: range) {
            items = []
            offset = 0
            loadError = nil
            loading = false
            hasMore = true
            await loadMore()
        }
    }

    private func loadMore() async {
        guard hasMore, !loading else { return }
        let current = UUID()
        request = current
        loading = true
        defer { if current == request { loading = false } }
        do {
            let page = try await client.chart(chart, range: range, offset: offset)
            guard !Task.isCancelled, current == request else { return }
            let valid = page.items.filter { $0.mbid != nil }
            if valid.isEmpty, page.hasMore { throw URLError(.cannotParseResponse) }
            offset += page.items.count
            items += valid
            hasMore = page.hasMore
            loadError = nil
        } catch {
            if current == request, !Task.isCancelled { loadError = error.localizedDescription }
        }
    }
}

// MARK: Import Spotify

/// Ramener ses playlists Spotify dans DroppedNeedle ; les plages manquantes
/// pourront ensuite être demandées.
struct SpotifyImportView: View {
    @Environment(\.client) private var client
    @State private var playlists: [SpotifyPlaylist]?
    @State private var importing: String?
    @State private var error: String?

    var body: some View {
        List {
            ForEach(playlists ?? []) { playlist in
                HStack(spacing: 12) {
                    Cover(path: playlist.coverUrl, size: 56 * TV.scale, radius: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name).oneLine()
                        Text("^[\(playlist.trackCount) plage](inflect: true) · \(playlist.owner)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if playlist.importedPlaylistId != nil {
                        Pill(text: "Importée")
                    } else if importing == playlist.id {
                        ProgressView()
                    } else {
                        Button("Importer") { run(playlist) }.buttonStyle(.bordered).controlSize(.small).pointer()
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .overlay {
            if let error {
                ContentUnavailableView("Spotify indisponible", systemImage: "music.note.list", description: Text(error))
            } else if playlists == nil {
                SkeletonList()
            } else if playlists?.isEmpty == true {
                ContentUnavailableView("Aucune playlist Spotify", systemImage: "music.note.list")
            }
        }
        .pageBackground()
        .navigationTitle("Depuis Spotify")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            playlists = try await client.spotifyPlaylists().playlists
            error = nil
        } catch {
            self.error = "Le serveur n'a pas pu lire tes playlists Spotify. Si le problème persiste, délie puis relie Spotify dans Compte › Services connectés.\n\n\(error.localizedDescription)"
        }
    }

    private func run(_ playlist: SpotifyPlaylist) {
        importing = playlist.id
        Task {
            defer { importing = nil }
            do {
                _ = try await client.importSpotifyPlaylist(playlist.id, name: playlist.name)
                NavigationSummary.shared.playlistsChanged()
                await load()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: Suivis

/// Les artistes qu'on suit : leurs nouvelles sorties, leurs concerts, et eux.
struct FollowingView: View {
    @Environment(\.client) private var client
    @State private var releases: [NewRelease] = []
    @State private var artists: [FollowedArtist]?
    @State private var showsConcerts = false
    @State private var showsCities = false
    @State private var loadError: String?
    @State private var loadedReleases = false

    var body: some View {
        Group { if Screen.isWide { wide } else { list.navigationTitle("Suivis") } }
            .pageBackground()
            .navigationDestination(isPresented: $showsConcerts) { ConcertsView() }
            .navigationDestination(isPresented: $showsCities) { CitiesView() }
            .task { await load() }
    }

    private var subtitle: String {
        let count = artists?.count ?? 0
        return count > 1 ? "\(count) artistes" : "1 artiste"
    }

    /// Deux vrais boutons restent indépendants même dans une seule ligne de List.
    @ViewBuilder private var actions: some View {
        Button { showsConcerts = true } label: { GlassPill("Concerts", systemImage: "ticket") }
            .pillButton()
        Button { showsCities = true } label: { GlassPill("Mes villes", systemImage: "mappin.and.ellipse") }
            .pillButton()
    }

    private func bubbles(size: CGFloat) -> some View {
        ForEach(artists ?? []) { artist in
            NavigationLink(value: ArtistRef(id: artist.mbid, name: artist.name)) {
                ArtistBubble(name: artist.name, image: artist.imageUrl ?? DroppedNeedle.artistImage(artist.mbid), size: size)
            }
            .cardButton()
        }
    }

    @ViewBuilder private var status: some View {
        if loadError != nil || !loadedReleases {
            LoadStatusRow(loadError, retry: load)
        } else if releases.isEmpty {
            Text("Rien de neuf pour l'instant.").foregroundStyle(.secondary)
        }
    }

    private var wide: some View {
        FollowingPage(hasItems: artists?.isEmpty == false, subtitle: subtitle) {
            actions
        } items: {
            bubbles(size: 120)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nouvelles sorties").font(.display(20, relativeTo: .title3))
                status
                MediaGrid(layout: .init(minimum: 150, spacing: 16, rowSpacing: 20, margin: 0)) {
                    ForEach(releases) { release in
                        NavigationLink(value: release.album) {
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumCard(album: release.album, playable: release.inLibrary == true)
                                if release.inLibrary == true { Pill(text: "Dans les bacs") }
                            }
                        }
                        .cardButton()
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private var list: some View {
        List {
            FollowingHeader(hasItems: artists?.isEmpty == false, subtitle: subtitle, showsTitle: false, margin: 0) {
                actions
            } items: {
                bubbles(size: 84)
            }
            .bareRow()

            Section {
                ForEach(releases) { release in
                    NavigationLink(value: release.album) {
                        MediaRow(title: release.title, subtitle: release.artistName, titleFont: .body) {
                            Cover(path: release.album.cover, size: 56 * TV.scale, radius: 6)
                        } detail: {
                            Text([Self.type(release.primaryType), release.firstReleaseDate].compactMap(\.self).joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        } accessory: {
                            if release.inLibrary == true { Pill(text: "Dans les bacs") }
                        }
                    }
                }
                status
            } header: {
                Text("Nouvelles sorties").font(.display(20, relativeTo: .title3)).foregroundStyle(.primary)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
    }

    /// La v3 fournit toutes les sorties en une seule réponse. La lecture n’est
    /// signalée au serveur qu’une fois les nouveautés effectivement chargées.
    private func load() async {
        let summary = NavigationSummary.shared
        async let followed = client.followedArtists()
        async let recent = client.newReleases()
        var failure: String?
        do {
            let value = try await followed
            guard !Task.isCancelled else { return }
            artists = value
        } catch {
            failure = error.localizedDescription
        }
        do {
            let page = try await recent
            guard !Task.isCancelled, client.revision == Session.shared.revision else { return }
            releases = page.items
            loadedReleases = true
            await summary.markSeen(client)
        } catch {
            failure = error.localizedDescription
        }
        if !Task.isCancelled { loadError = failure }
    }

    private static func type(_ type: String?) -> String? {
        switch type?.lowercased() {
        case "album": "Album"
        case "single": "Single"
        case "ep": "EP"
        case let other?: other.capitalized
        case nil: nil
        }
    }
}

/// Les villes autour desquelles chercher des concerts, dans l'ordre, avec leur rayon.
struct CitiesView: View {
    @Environment(\.client) private var client
    @State private var cities: [ConcertCity] = []
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(Array(cities.enumerated()), id: \.offset) { index, city in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(city.cityName)
                            Spacer()
                            Text("\(Int(city.radiusKm)) km").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(get: { city.radiusKm }, set: { cities[index].radiusKm = $0.rounded() }),
                               in: 5 ... 200) { editing in if !editing { save() } }
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { cities.remove(atOffsets: $0); save() }
                .onMove { cities.move(fromOffsets: $0, toOffset: $1); save() }
                if cities.isEmpty {
                    Text("Aucune ville pour l'instant.").foregroundStyle(.secondary)
                }
                Button("Ajouter une ville", systemImage: "plus") { adding = true }.pointer()
            } footer: {
                Text("Le rayon fixe jusqu'où chercher les concerts autour de chaque ville.")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Villes de concerts")
        #if !os(tvOS)
        .toolbar { EditButton() }
        #endif
        .sheet(isPresented: $adding) {
            CitySearchSheet { city in
                cities.append(city)
                save()
            }
        }
        .alert("Villes", isPresented: .constant(error != nil)) { Button("OK") { error = nil } } message: { Text(error ?? "") }
        .task { cities = (try? await client.concertCities().items) ?? [] }
    }

    private func save() {
        let list = cities
        Task {
            do { cities = try await client.setConcertCities(list).items } catch {
                self.error = error.localizedDescription
                cities = (try? await client.concertCities().items) ?? cities
            }
        }
    }
}

/// Chercher une ville par son nom et la choisir.
private struct CitySearchSheet: View {
    let pick: (ConcertCity) -> Void

    @Environment(\.client) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CityResult] = []
    @State private var searching = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                TextField("Nom de la ville", text: $query)
                    .focused($focused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .padding(12)
                    .background(Color.base200, in: .rect(cornerRadius: 12))
                    .listRowBackground(Color.clear)
                    .noRowSeparator()
                ForEach(results, id: \.self) { city in
                    Button {
                        pick(ConcertCity(cityName: city.name, latitude: city.latitude, longitude: city.longitude,
                                         radiusKm: 30, countryCode: city.countryCode))
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(city.name).foregroundStyle(.primary)
                            Text([city.region, city.country].compactMap(\.self).joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .pointer()
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .overlay {
                if let error {
                    ContentUnavailableView("Recherche impossible", systemImage: "mappin.slash", description: Text(error))
                } else if searching {
                    ProgressView()
                } else if query.count >= 2, results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .pageBackground()
            .navigationTitle("Ajouter une ville")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .task(id: query) {
                error = nil
                guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                searching = true
                defer { searching = false }
                do { results = try await client.searchCities(query).items } catch is CancellationError {
                } catch {
                    self.error = error.localizedDescription
                }
            }
            .onAppear { focused = true }
        }
    }
}
