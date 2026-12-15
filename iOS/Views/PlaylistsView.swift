import SwiftUI

// MARK: Playlists

/// Les playlists : les siennes et celles qu'on partage avec soi.
struct PlaylistsView: View {
    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var playlists: [PlaylistSummary]?
    @State private var importing = false
    @State private var naming = false
    @State private var name = ""
    @State private var error: String?
    #if os(tvOS)
    @State private var opened: PlaylistSummary?
    /// nil : toutes ; vrai : les miennes ; faux : partagées avec moi.
    @State private var mine: Bool?
    #endif

    var body: some View {
        #if os(tvOS)
        // Les filtres à gauche et la grille de Coulisse, comme les albums ; créer ou importer se fait sur l'iPhone.
        TVFilterPage {
            TVFilter("Toutes", "music.note.list", on: mine == nil) { mine = nil }
            TVFilter("Les miennes", "person", on: mine == true) { mine = true }
            TVFilter("Partagées avec moi", "person.2", on: mine == false) { mine = false }
        } content: {
            if let playlists {
                let shown = playlists.filter { mine == nil || ($0.isOwner != false) == mine }
                TVGrid(sections: [(nil, shown)], itemSize: TVGridCell<EmptyView>.size,
                       presentation: { AnyHashable($0) }, select: { opened = $0 }) { playlist, focused in
                    TVGridCell(title: playlist.name, subtitle: playlist.isOwner == false ? "De \(playlist.ownerName ?? "quelqu'un")"
                               : "\(playlist.trackCount ?? 0) plages", focused: focused) {
                        PlaylistArtwork(covers: playlist.covers)
                    }
                    .environment(\.client, client)
                    .id(playlist.id)
                }
                .padding(.top, -TVGridStrip.height)
            } else {
                TVGridSkeleton()
            }
        }
        .overlay {
            if playlists?.isEmpty == true {
                ContentUnavailableView("Aucune playlist", systemImage: "music.note.list",
                                       description: Text("Crée-en une sur l'iPhone ou le web : elle apparaîtra ici."))
                    .focusable()
            }
        }
        .pageBackground()
        .navigationDestination(item: $opened) { PlaylistView(summary: $0) }
        .task { await load() }
        #else
        ScrollView {
            MediaGrid(layout: LibraryGrid.layout) {
                if playlists == nil { SkeletonGrid(count: 7) }
                ForEach(playlists ?? []) { playlist in
                    NavigationLink(value: Route("playlist-\(playlist.id)") { PlaylistView(summary: playlist) }) {
                        VStack(alignment: .leading, spacing: 6) {
                            PlaylistArtwork(covers: playlist.covers)
                                .hoverPlay("Lire \(playlist.name)", active: playlist.source.same(as: player.currentSource)) {
                                    let source = playlist.source
                                    let tracks = await source.tracks(using: client)
                                    if !tracks.isEmpty { player.play(tracks, source: source, using: client) }
                                }
                            Text(playlist.name).font(.subheadline.weight(.medium)).oneLine()
                            Text(playlist.isOwner == false ? "De \(playlist.ownerName ?? "quelqu'un")"
                                 : "^[\(playlist.trackCount ?? 0) plage](inflect: true)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .cardButton()
                }
            }
            .padding(.vertical)
        }
        .scrollIndicators(.never)
        .pageBackground()
        .navigationTitle("Playlists")
        .toolbar {
            // Un symbole système : la barre d'outils du Mac affiche les images à leur taille d'origine.
            // Un vrai libellé : un bouton à icône seule est rempli de sauge par la barre d’outils du Mac.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { name = ""; naming = true } label: {
                    Label("Nouvelle", systemImage: "plus").labelStyle(.titleAndIcon)
                }
                .pointer()
                .help("Nouvelle playlist")
                Button { importing = true } label: {
                    Label("Spotify", systemImage: "square.and.arrow.down").labelStyle(.titleAndIcon)
                }
                .pointer()
                .help("Importer depuis Spotify")
            }
        }
        .navigationDestination(isPresented: $importing) { SpotifyImportView() }
        .alert("Nouvelle playlist", isPresented: $naming) {
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("Créer") { create() }
        }
        .alert("Playlists", isPresented: .constant(error != nil)) { Button("OK") { error = nil } } message: { Text(error ?? "") }
        .onAppear { Task { await load() } }
        .refreshable { await load() }
        #endif
    }

    private func load() async {
        do { playlists = try await client.playlists().playlists } catch { self.error = error.localizedDescription }
    }

    private func create() {
        guard !name.isEmpty else { return }
        Task {
            do {
                _ = try await client.createPlaylist(name)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
                await load()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// La pochette d'une playlist : sa propre image, ou quatre pochettes en mosaïque.
struct PlaylistArtwork: View {
    let covers: [String?]

    var body: some View {
        Color.base300
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if covers.count >= 4 {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow { tile(0); tile(1) }
                        GridRow { tile(2); tile(3) }
                    }
                } else if let first = covers.first {
                    Cover(path: first, size: nil, radius: 0)
                } else {
                    Image(systemName: "music.note.list").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
    }

    private func tile(_ index: Int) -> some View { Cover(path: covers[index], size: nil, radius: 0) }
}

/// Une playlist : la lire, la renommer, réordonner, retirer des plages, la supprimer.
struct PlaylistView: View {
    let summary: PlaylistSummary

    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var detail: PlaylistDetail?
    @State private var loaded = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var deleting = false
    @State private var error: String?

    private var playable: [Track] { detail?.tracks.compactMap(\.track) ?? [] }
    private var owned: Bool { (detail?.isOwner ?? summary.isOwner) != false }
    private var source: PlaySource { summary.source }

    var body: some View {
        #if os(tvOS)
        // Comme une playlist dans Musique sur Apple TV : la pochette à gauche, les plages à droite.
        TVCollectionPage(
            title: detail?.name ?? summary.name,
            subtitle: summary.isOwner == false ? summary.ownerName.map { "De \($0)" } : nil,
            meta: detail.map { detail in
                Dates.summary(tracks: detail.tracks.count, seconds: detail.totalDuration ?? detail.tracks.compactMap(\.duration).reduce(0, +))
            },
            canPlay: !playable.isEmpty,
            play: { player.play(playable, source: source, using: client) },
            shuffle: { player.play(playable.shuffled(), source: source, using: client) },
            loading: !loaded
        ) {
            PlaylistArtwork(covers: summary.covers)
        } actions: {
            Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(playable, using: client) }
        } rows: {
            ForEach(detail?.tracks ?? []) { entry in
                // Pas encore dans les bacs : visible, estompée.
                TVTrackRow(cover: entry.coverUrl, title: entry.trackName, subtitle: entry.artistName,
                           playing: entry.track.map { player.current?.id == $0.id } ?? false, missing: entry.track == nil) {
                    if let track = entry.track, let index = playable.firstIndex(of: track) {
                        player.play(playable, from: index, source: source, using: client)
                    }
                }
            }
        }
        .task { await load() }
        #else
        List {
            header
            if !loaded { SkeletonRows(count: min(summary.trackCount ?? 8, 15)) }
            entries
            if let detail, !detail.tracks.isEmpty { notes(detail) }
        }
        .listStyle(.plain)
        .pageBackground()
        .inlineTitle()
        .heroBar(title: detail?.name ?? summary.name)
        .toolbar {
            if owned {
                Menu {
                    Button("Renommer", systemImage: "pencil") { newName = detail?.name ?? summary.name; renaming = true }
                    EditButton()
                    Button("Supprimer la playlist", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Image(systemName: "ellipsis") }
                .pointer()
            }
        }
        .alert("Renommer", isPresented: $renaming) {
            TextField("Nom", text: $newName)
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") { rename() }
        }
        .confirmationDialog("Supprimer cette playlist ?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { delete() }
        }
        .alert("Playlist", isPresented: .constant(error != nil)) { Button("OK") { error = nil } } message: { Text(error ?? "") }
        .task { await load() }
        #endif
    }

    private var header: some View {
        VStack(spacing: 10) {
            PlaylistArtwork(covers: summary.covers).frame(width: 220)
            Text(detail?.name ?? summary.name).font(.display(24, relativeTo: .title2))
            if summary.isOwner == false, let owner = summary.ownerName {
                Text("De \(owner)").foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Button { player.play(playable.shuffled(), source: source, using: client) } label: {
                    Image(systemName: "shuffle").frame(width: 30 * TV.scale, height: 30 * TV.scale)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle).pointer()
                Button { player.play(playable, source: source, using: client) } label: {
                    Label("Lecture", systemImage: "play.fill").font(.headline).frame(width: 140 * TV.scale, height: 30 * TV.scale)
                }
                .buttonStyle(.glassProminent).tint(.white).foregroundStyle(.black).pointer()
                Button { player.playNext(playable, using: client) } label: {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward").frame(width: 30 * TV.scale, height: 30 * TV.scale)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle).pointer()
            }
            .clickDisabled(playable.isEmpty)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .noRowSeparator()
    }

    private var entries: some View {
        ForEach(detail?.tracks ?? []) { entry in
            if let track = entry.track {
                TrackRow(track: track) {
                    if let index = playable.firstIndex(of: track) { player.play(playable, from: index, source: source, using: client) }
                }
            } else {
                // Pas encore dans les bacs : visible, mais pas jouable.
                AlbumRow(cover: entry.coverUrl, title: entry.trackName, subtitle: entry.artistName,
                         detail: "Pas dans la discothèque") { EmptyView() }
                    .opacity(0.5)
            }
        }
        .onDelete { remove($0) }
        .onMove { move($0, $1) }
        .deleteDisabled(!owned)
        .moveDisabled(!owned)
    }

    @ViewBuilder
    private func notes(_ detail: PlaylistDetail) -> some View {
        let seconds = detail.totalDuration ?? detail.tracks.compactMap(\.duration).reduce(0, +)
        PageFooter(lines: [Dates.summary(tracks: detail.tracks.count, seconds: seconds),
                           Dates.day(seconds: detail.updatedAt).map { "Modifiée le \($0)" }].compactMap(\.self))
        let formats = Set(detail.tracks.compactMap { $0.format?.uppercased() }).sorted().joined(separator: ", ")
        let facts = FactsTable.known([
            ("Créée le", Dates.day(seconds: detail.createdAt)),
            ("Propriétaire", detail.isOwner == false ? detail.ownerName ?? summary.ownerName : "Toi"),
            ("Visibilité", detail.isPublic.map { $0 ? "Publique" : "Privée" }),
            ("Durée", seconds > 0 ? Dates.length(seconds: seconds) : nil),
            ("Dans tes bacs", playable.count == detail.tracks.count ? nil : "\(playable.count) sur \(detail.tracks.count) plages"),
            ("Artistes", Credits.artists(detail.tracks.map(\.artistName))),
            ("Albums", Set(detail.tracks.map(\.albumName)).count.formatted()),
            ("Formats", formats),
        ])
        VStack(alignment: .leading, spacing: 12) {
            Text("Notes de pochette").font(.display(20, relativeTo: .title3))
            FactsTable(facts: facts)
        }
        .padding(.vertical, 20)
        .listRowBackground(Color.clear)
        .noRowSeparator()
    }

    private func load() async {
        do { detail = try await client.playlist(summary.id) } catch { self.error = error.localizedDescription }
        loaded = true
    }

    private func remove(_ offsets: IndexSet) {
        let ids = offsets.compactMap { detail?.tracks[$0].id }
        Task {
            do {
                for id in ids {
                    try await client.removeTrack(id, from: summary.id)
                    if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
                }
            } catch { self.error = error.localizedDescription }
            await load()
        }
    }

    private func move(_ offsets: IndexSet, _ destination: Int) {
        guard let from = offsets.first, let entry = detail?.tracks[from] else { return }
        let position = destination > from ? destination - 1 : destination
        Task {
            do {
                try await client.moveTrack(entry.id, in: summary.id, to: position)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
            } catch { self.error = error.localizedDescription }
            await load()
        }
    }

    private func rename() {
        Task {
            do {
                detail = try await client.renamePlaylist(summary.id, to: newName)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func delete() {
        Task {
            do {
                try await client.deletePlaylist(summary.id)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Choisir la playlist où ranger des plages, ou en créer une.
struct PlaylistPicker: View {
    let tracks: [Track]

    @Environment(\.client) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistSummary]?
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Nouvelle playlist", text: $name)
                        Button("Créer") { create() }.pointer().clickDisabled(name.isEmpty)
                    }
                }
                .listRowBackground(Color.base200)
                Section {
                    ForEach((playlists ?? []).filter { $0.isOwner != false }) { playlist in
                        Button { add(to: playlist.id) } label: {
                            HStack(spacing: 12) {
                                PlaylistArtwork(covers: playlist.covers).frame(width: 44)
                                Text(playlist.name).foregroundStyle(.primary)
                            }
                        }
                        .pointer()
                    }
                }
                .listRowBackground(Color.base200)
            }
            .clearScrollBackground()
            .background(Color.base100)
            .navigationTitle("Ajouter à une playlist")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() }.pointer() } }
            .overlay { if playlists == nil { ProgressView() } }
            .alert("Playlist", isPresented: .constant(error != nil)) { Button("OK") { error = nil } } message: { Text(error ?? "") }
            .task { playlists = (try? await client.playlists().playlists) ?? [] }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(to playlist: String) {
        Task {
            do {
                try await client.add(tracks, to: playlist)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func create() {
        Task {
            do {
                let created = try await client.createPlaylist(name)
                if client.cache.isValid { NavigationSummary.shared.playlistsChanged() }
                add(to: created.id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
