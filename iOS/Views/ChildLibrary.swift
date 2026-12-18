import SwiftUI

/// La discothèque que le serveur renvoie au profil actif. Aucune destination du
/// navigateur adulte, y compris depuis les pochettes ou le morceau en cours.
struct ChildLibrary: View {
    let switchProfile: () -> Void
    let manage: () -> Void

    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var showTracks = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18 * TV.scale) {
                    heading
                    Picker("Afficher", selection: $showTracks) {
                        Text("Albums").tag(false)
                        Text("Morceaux").tag(true)
                    }
                    .pickerStyle(.segmented)
                    #if os(tvOS)
                    TextField(showTracks ? "Morceau ou artiste" : "Album ou artiste", text: $query)
                    #else
                    SearchField(text: $query, prompt: showTracks ? "Morceau ou artiste" : "Album ou artiste")
                    #endif
                    ChildItems(kind: showTracks ? .tracks : .albums, query: query)
                        .id(showTracks)
                }
                .padding()
            }
            .pageBackground()
            .navigationDestination(for: LocalAlbum.self) { album in
                ScrollView {
                    VStack(spacing: 16 * TV.scale) {
                        Cover(path: album.coverUrl, size: 164 * TV.scale, radius: 12)
                        Text(album.name).font(.display(26, relativeTo: .title2))
                        Text(album.artistName).foregroundStyle(.secondary)
                        ChildItems(kind: .album(album), query: "")
                    }
                    .padding()
                }
                .pageBackground()
                .inlineTitle()
            }
        }
        .safeAreaInset(edge: .bottom) { ChildPlaybackBar() }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            EchoMark(.platine).frame(width: 38 * TV.scale)
            Text("Ma musique").font(.display(28, relativeTo: .title))
                .lineLimit(1).minimumScaleFactor(0.82).layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                actions
                actions.labelStyle(.iconOnly)
            }
        }
    }

    private var actions: some View {
        HStack {
            let multiple = session.accounts.count > 1
            let title = multiple ? "Changer de profil" : "Ajouter un compte"
            Button(title, systemImage: multiple ? "person.2" : "person.badge.plus", action: switchProfile)
                .help(title)
            Button("Espace parents", systemImage: "lock", action: manage)
                .help("Espace parents")
        }
        .buttonStyle(.glass)
    }
}

/// Les recherches filtrent uniquement les données reçues de /library, sans
/// interroger le catalogue ni réutiliser l’historique de recherche des adultes.
private struct ChildItems: View {
    enum Kind { case albums, tracks, album(LocalAlbum) }
    let kind: Kind
    let query: String
    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var data: Contents?
    @State private var failed = false
    @State private var attempt = 0

    nonisolated private enum Contents: Sendable {
        case albums([LocalAlbum])
        case tracks([Track])
    }

    var body: some View {
        Group {
            if let data {
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                switch data {
                case let .albums(albums):
                    albumGrid(term.isEmpty ? albums : albums.filter {
                        $0.name.localizedStandardContains(term) || $0.artistName.localizedStandardContains(term)
                    })
                case let .tracks(tracks):
                    trackList(term.isEmpty ? tracks : tracks.filter {
                        $0.title.localizedStandardContains(term) || $0.artist.localizedStandardContains(term)
                    })
                }
            } else if failed {
                ContentUnavailableView {
                    Label("Musique indisponible", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Réessayer") { attempt += 1 }
                }
            } else {
                ProgressView("Chargement…")
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: attempt) { await load() }
    }

    @ViewBuilder private var empty: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView("Aucune musique disponible", systemImage: "music.note")
        } else {
            ContentUnavailableView.search(text: query)
        }
    }

    @ViewBuilder private func albumGrid(_ albums: [LocalAlbum]) -> some View {
        if albums.isEmpty {
            empty
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 146 * TV.scale), spacing: 16 * TV.scale)],
                      alignment: .leading, spacing: 20 * TV.scale) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 6) {
                            Cover(path: album.coverUrl, size: nil, radius: 12)
                            Text(album.name).font(.headline).lineLimit(2, reservesSpace: true)
                            Text(album.artistName).font(.subheadline).foregroundStyle(.secondary).oneLine()
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .cardButton()
                }
            }
        }
    }

    @ViewBuilder private func trackList(_ tracks: [Track]) -> some View {
        if tracks.isEmpty {
            empty
        } else {
            LazyVStack(spacing: 10 * TV.scale) {
                Button("Tout écouter", systemImage: "play.fill") {
                    player.playChildLibrary(tracks, from: 0, using: client)
                }
                .echoPrimaryButton()
                .controlSize(.large)
                .padding(.vertical, 8)
                ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                    let current = player.current?.id == track.id
                    Button {
                        if current { player.toggle() }
                        else { player.playChildLibrary(tracks, from: index, using: client) }
                    } label: {
                        MediaRow(title: track.title, subtitle: track.artist, titleLines: 2) {
                            Cover(path: track.cover, size: 54 * TV.scale, radius: 8)
                        } accessory: {
                            Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill")
                                .foregroundStyle(current ? Color.echoButton : Color.secondary)
                        }
                    }
                    .rowButton()
                    .accessibilityLabel("\(track.title), \(track.artist)")
                    .accessibilityValue(current && player.isPlaying ? "En lecture" : "")
                    .accessibilityHint(current && player.isPlaying ? "Mettre en pause" : "Écouter")
                }
            }
        }
    }

    private var active: Bool {
        client.cache.isValid && Session.shared.client?.revision == client.revision && Session.shared.isChild
    }

    private func load() async {
        guard active else { return }
        failed = false
        do {
            let result: Contents
            switch kind {
            case .albums:
                let albums = try await CursorLoader<LocalAlbum>().load { cursor in
                    let page = try await client.albums(after: cursor)
                    return (page.items, page.next)
                }
                result = .albums(albums)
            case .tracks:
                let tracks = try await CursorLoader<Track>().load { cursor in
                    let page = try await client.libraryTracks(after: cursor)
                    return (page.items.map { $0.track.libraryMetadata }, page.next)
                }
                result = .tracks(tracks)
            case let .album(album):
                let items = try await client.tracks(of: album.id)
                result = .tracks(items.sorted {
                    ($0.discNumber ?? 1, $0.trackNumber) < ($1.discNumber ?? 1, $1.trackNumber)
                }.map { $0.track(in: album).libraryMetadata })
            }
            guard !Task.isCancelled, active else { return }
            data = result
        } catch {
            guard !Task.isCancelled, active else { return }
            data = nil
            failed = true
        }
    }
}

private extension Track {
    /// Ne pas chercher la pochette dans le catalogue si l’album n’en a pas.
    var libraryMetadata: Track {
        guard let cover, !cover.hasPrefix(LibraryPath.prefix + "/library/") else { return self }
        return Track(id: id, title: title, artist: artist, album: album, cover: nil, duration: duration,
                     albumID: albumID, artistID: artistID, format: format)
    }
}

private struct ChildPlaybackBar: View {
    @Environment(Player.self) private var player

    var body: some View {
        if let track = player.current {
            VStack(spacing: 8) {
                ProgressView(value: PlaybackProgress.fraction(at: player.elapsed, duration: player.duration))
                    .accessibilityLabel("Progression")
                HStack(spacing: 12) {
                    VStack(alignment: .leading) {
                        Text(track.title).font(.headline).oneLine()
                        if player.error != nil {
                            Text("Lecture impossible").foregroundStyle(.yellow).font(.caption)
                        } else {
                            Text(track.artist).font(.subheadline).foregroundStyle(.secondary).oneLine()
                        }
                    }
                    Spacer(minLength: 0)
                    Button("Précédent", systemImage: "backward.fill") { player.previous() }
                    Button(player.isPlaying ? "Pause" : player.error != nil ? "Réessayer" : "Lecture",
                           systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                        .echoPrimaryButton()
                    Button("Suivant", systemImage: "forward.fill") { player.next() }
                        .disabled(!player.canSkipForward)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
            }
            .padding()
            .background(.regularMaterial)
        }
    }
}
