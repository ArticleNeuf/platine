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
        case .search: SearchView()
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

    var body: some View {
        let track = player.current
        HStack(spacing: 18) {
            HStack(spacing: 16) {
                Button { player.shuffleUpcoming() } label: { Image(systemName: "shuffle") }
                    .help("Mélanger la pile").pointer()
                Button { player.previous() } label: { Image(systemName: "backward.fill") }.pointer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 24)
                        .contentTransition(.symbolEffect(.replace))
                }
                .pointer()
                Button { player.next() } label: { Image(systemName: "forward.fill") }.pointer()
                Button { cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                        .foregroundStyle(player.repeatMode == .off ? Color.primary : Color.echoButton)
                }
                .help("Répéter").pointer()
            }

            Button { showsPlayer = true } label: {
                HStack(spacing: 10) {
                    if let cover = track?.cover {
                        Cover(path: cover, size: 38, radius: 5)
                    } else {
                        Image("Record").resizable().scaledToFit().frame(width: 38, height: 38).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "Platine à l'arrêt").font(.callout.weight(.semibold)).oneLine()
                        Text(track.map { "\($0.artist) — \($0.album)" } ?? " ")
                            .font(.caption).foregroundStyle(.secondary).oneLine()
                        // La progression, fine comme celle de Musique.
                        GeometryReader { geometry in
                            Capsule().fill(.white.opacity(0.15))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.echoGradient)
                                        .frame(width: geometry.size.width * progress)
                                }
                        }
                        .frame(height: 3)
                    }
                    .frame(width: 260, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .help("Ouvrir le lecteur")
            .pointer()

            HStack(spacing: 16) {
                toggle(.lyrics, "quote.bubble", help: "Paroles")
                toggle(.queue, "list.bullet", help: "À suivre")
                RoutePicker().frame(width: 24, height: 24).pointer()
                Button { showsVolume.toggle() } label: { Image(systemName: "speaker.wave.2.fill") }
                    .pointer()
                    .popover(isPresented: $showsVolume) {
                        VolumeBar().frame(width: 220).padding().foregroundStyle(.secondary)
                    }
            }
        }
        .buttonStyle(.plain)
        .font(.body)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }

    private var progress: CGFloat {
        player.duration > 0 ? CGFloat(min(player.elapsed / player.duration, 1)) : 0
    }

    private func cycleRepeat() {
        player.repeatMode = switch player.repeatMode { case .off: .all; case .all: .one; case .one: .off }
    }

    private func toggle(_ kind: MacRoot.Inspector, _ symbol: String, help: String) -> some View {
        Button { inspector = inspector == kind ? nil : kind } label: {
            Image(systemName: symbol).foregroundStyle(inspector == kind ? Color.echoButton : Color.primary)
        }
        .help(help)
        .pointer()
    }
}
#endif
