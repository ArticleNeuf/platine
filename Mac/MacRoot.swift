#if targetEnvironment(macCatalyst)
import SwiftUI

/// Platine sur Mac, rangé comme Musique : la recherche, l'accueil et la
/// discothèque dans la barre latérale, les suivis et le compte en bas, et la
/// barre de lecture qui flotte au pied de la page.
struct MacRoot: View {
    @Binding var showsPlayer: Bool

    @Environment(\.client) private var client
    @Environment(Session.self) private var session
    @Environment(Player.self) private var player
    @State private var page: Page? = .home
    // Le lecteur remplace le navigateur. La recherche doit lui survivre.
    @State private var searchText = SearchView.initialQuery
    @State private var searchPath = NavigationPath()
    private var summary: NavigationSummary { NavigationSummary.shared }
    @State private var inspector: Inspector?
    @State private var columns = NavigationSplitViewVisibility.all

    enum Page: Hashable {
        case search, home, discover, recent, artists, albums, tracks, playlists, controls
        case playlist(String)
        case following, requests, downloads, account
    }

    enum Inspector { case lyrics, queue }

    var body: some View {
        library
            // Le lecteur prend toute la fenêtre : la barre latérale se replie, et ses boutons
            // se rangent dans la barre d'outils juste après les feux, comme dans Musique.
            .onChange(of: PlayerNavigation.shared.target) { _, target in
                if target != nil { page = .home }
            }
            .onChange(of: showsPlayer, initial: true) { _, shows in
                withAnimation(.easeInOut(duration: 0.25)) { columns = shows ? .detailOnly : .all }
            }
    }

    private var library: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $page) {
                row("Rechercher", "magnifyingglass", .search)
                row("Accueil", "house", .home)
                row("Découvrir", "sparkles", .discover)
                Section("Discothèque") {
                    row("Récemment ajoutés", "clock", .recent)
                    row("Artistes", "music.microphone", .artists)
                    row("Albums", "square.stack", .albums)
                    row("Morceaux", "music.note", .tracks)
                    row("Playlists", "music.note.list", .playlists)
                }
                if !summary.playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(summary.playlists) { playlist in
                            Label {
                                Text(playlist.name).oneLine().foregroundStyle(Color.primary)
                            } icon: {
                                Cover(path: playlist.covers.first ?? nil, size: 18, radius: 3)
                            }
                            .tag(Page.playlist(playlist.id))
                        }
                    }
                }
            }
            // La barre de Coulisse, celle de Projecteur : mêmes lignes, même sélection, même pied.
            .sidebarList()
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        } detail: {
            if showsPlayer {
                MacPlayerView { showsPlayer = false }
            } else {
                browser
            }
        }
        .tint(.echoButton)
        .loadsSidebar(summary, client: client)
        .onChange(of: summary.playlists) { _, lists in
            if case let .playlist(id) = page, !lists.contains(where: { $0.id == id }) { page = .playlists }
        }
    }

    /// La page choisie, la barre de lecture au pied et les paroles ou la pile à droite.
    private var browser: some View {
        detail
            .id(page)
            // Même pendant un chargement, la barre de lecture reste au pied de la fenêtre.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                MacPlayerBar(showsPlayer: $showsPlayer, inspector: $inspector)
                    .padding(.bottom, 12)
            }
            .inspector(isPresented: Binding(get: { inspector != nil }, set: { if !$0 { inspector = nil } })) {
                Group {
                    if inspector == .lyrics {
                        LyricsView(track: player.current)
                    } else {
                        ScrollView { QueueSection().padding() }
                    }
                }
                .inspectorColumnWidth(min: 280, ideal: 340)
                .background(Color.base100)
            }
    }

    private func row(_ title: String, _ symbol: String, _ page: Page) -> some View {
        SidebarRow(title, systemImage: symbol).tag(page)
    }

    /// Suivis, demandes, téléchargements et admin, puis le compte, comme le profil de Musique.
    private var footer: some View {
        SidebarFooter(following: Page.following, requests: .requests, downloads: .downloads,
                      admin: session.isAdmin ? .controls : nil, unseen: summary.unseen,
                      account: summary.profile?.displayName ?? session.user?.displayName ?? "Compte", accountID: .account,
                      selected: page, select: { page = $0 }) {
            SidebarAvatar(summary: summary, size: 26)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch page ?? .home {
        // L'accueil et la recherche ont déjà leur pile de navigation.
        #if DEBUG
        // `-platineScreen <nom>` : l'écran voulu à la place de l'accueil, pour les captures.
        case .home where DebugScreen.name != nil && !(DebugScreen.name ?? "").hasPrefix("player"):
            DebugScreen.view(DebugScreen.name ?? "")
        #endif
        case .home: HomeView()
        case .discover: HomeView(page: .discover)
        case .search: SearchView(text: $searchText, path: $searchPath)
        case .recent: stacked { RecentAlbumsView().keepsTitlebar() }
        case .artists: stacked { ArtistsView() }
        case .albums: stacked { AlbumsView() }
        case .tracks: stacked { TracksView() }
        case .playlists: stacked { PlaylistsView().keepsTitlebar() }
        case .controls: stacked { LibraryControlsView().keepsTitlebar() }
        case .playlist(let id):
            if let playlist = summary.playlists.first(where: { $0.id == id }) {
                stacked { PlaylistView(summary: playlist) }
            } else {
                stacked { PlaylistsView().keepsTitlebar() }
            }
        case .following: stacked { FollowingView() }
        case .requests: stacked { RequestsView() }
        case .downloads: stacked { DownloadsView() }
        // Les réglages ont déjà leur pile de navigation.
        case .account: SettingsView()
        }
    }

    private func stacked(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack { content().platineDestinations() }
    }
}

/// La barre de lecture de Musique sur Mac : une capsule de verre au pied de la
/// page, les commandes à gauche, le morceau au centre, le reste à droite.
private struct MacPlayerBar: View {
    @Binding var showsPlayer: Bool
    @Binding var inspector: MacRoot.Inspector?

    @Environment(Player.self) private var player
    @State private var showsVolume = false
    @State private var showsOptions = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                HStack(spacing: 16) {
                    shuffle
                    transport
                    repeatButton
                }
                currentTrack(compact: false)
                HStack(spacing: 16) {
                    outputs
                    Button("Volume", systemImage: "speaker.wave.2.fill") { showsVolume.toggle() }
                        .help("Volume").pointer()
                        .popover(isPresented: $showsVolume) { volume }
                }
            }
            .padding(.horizontal, 20)

            // Avec l’inspecteur ouvert, garder le morceau et les commandes de lecture à portée.
            HStack(spacing: 12) {
                currentTrack(compact: true)
                transport
                Button("Options de lecture", systemImage: "ellipsis.circle") { showsOptions.toggle() }
                    .help("Options de lecture").pointer()
                    .popover(isPresented: $showsOptions) {
                        VStack(spacing: 16) {
                            HStack(spacing: 20) {
                                shuffle
                                repeatButton
                                outputs
                            }
                            .buttonStyle(.plain)
                            .labelStyle(.iconOnly)
                            volume
                        }
                        .padding(.top)
                    }
            }
            .padding(.horizontal, 14)
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.body)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }

    private var volume: some View {
        VolumeBar().frame(width: 220).padding().foregroundStyle(.secondary)
    }

    private var shuffle: some View {
        Button("Mélanger la pile", systemImage: "shuffle") { player.shuffleUpcoming() }
            .disabled(player.upcoming.count < 2)
            .help("Mélanger la pile").pointer()
    }

    private var repeatButton: some View {
        let mode = switch player.repeatMode {
        case .off: "Désactivé"
        case .all: "Toute la pile"
        case .one: "Ce morceau"
        }
        return Button("Répéter", systemImage: player.repeatMode == .one ? "repeat.1" : "repeat") { cycleRepeat() }
            .foregroundStyle(player.repeatMode == .off ? Color.primary : Color.echoButton)
            .accessibilityValue(mode)
            .help("Répéter · \(mode)").pointer()
    }

    @ViewBuilder private var transport: some View {
        let play = player.isPlaying ? "Pause" : player.error != nil ? "Réessayer" : "Lecture"
        Button("Précédent", systemImage: "backward.fill") { player.previous() }
            .disabled(player.current == nil)
            .help("Précédent").pointer()
        Button(play, systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            .font(.title2)
            .foregroundStyle(.white)
            .frame(width: 24)
            .contentTransition(.symbolEffect(.replace))
            .help(play).pointer()
        Button("Suivant", systemImage: "forward.fill") { player.next() }
            .disabled(!player.canSkipForward)
            .help("Suivant").pointer()
    }

    @ViewBuilder private var outputs: some View {
        toggle(.lyrics, "quote.bubble", help: "Paroles")
        toggle(.queue, "list.bullet", help: "À suivre")
        RoutePicker().frame(width: 24, height: 24).pointer().help("AirPlay")
    }

    private func currentTrack(compact: Bool) -> some View {
        let track = player.current
        return Button { showsPlayer = true } label: {
            HStack(spacing: 10) {
                if !compact {
                    if let cover = track?.cover {
                        Cover(path: cover, size: 38, radius: 5)
                    } else {
                        Image("Record").resizable().scaledToFit().frame(width: 38, height: 38).accessibilityHidden(true)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(track?.title ?? "Platine à l'arrêt").font(.callout.weight(.semibold)).oneLine()
                    if let error = player.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.yellow).oneLine()
                    } else {
                        Text(track.map { "\($0.artist) — \($0.album)" } ?? " ")
                            .font(.caption).foregroundStyle(.secondary).oneLine()
                    }
                    GeometryReader { geometry in
                        Capsule().fill(.white.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.echoGradient)
                                    .frame(width: geometry.size.width * progress)
                            }
                    }
                    .frame(height: 3)
                }
                .frame(minWidth: compact ? 0 : 260, maxWidth: 260, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .help(player.error ?? "Ouvrir le lecteur")
        .accessibilityHint("Ouvrir le lecteur")
        .pointer()
    }

    private var progress: CGFloat {
        CGFloat(PlaybackProgress.fraction(at: player.elapsed, duration: player.duration))
    }

    private func cycleRepeat() {
        player.repeatMode = switch player.repeatMode { case .off: .all; case .all: .one; case .one: .off }
    }

    private func toggle(_ kind: MacRoot.Inspector, _ symbol: String, help: String) -> some View {
        Button(help, systemImage: symbol) {
            showsOptions = false
            inspector = inspector == kind ? nil : kind
        }
        .foregroundStyle(inspector == kind ? Color.echoButton : Color.primary)
        .accessibilityAddTraits(inspector == kind ? .isSelected : [])
        .help(help)
        .pointer()
    }
}
#endif
