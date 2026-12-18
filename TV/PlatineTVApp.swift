import SwiftUI

/// Platine sur Apple TV : les mêmes disques, le même lecteur, une interface à
/// la télécommande — des rayons de pochettes et la platine en grand.
@main
struct PlatineTVApp: App {
    init() {
        Palette.current = .platine
        URLProtocol.registerClass(DemoServer.self)
        URLCache.shared = URLCache(memoryCapacity: 100_000_000, diskCapacity: 1_000_000_000)
        if let client = Session.shared.client { Player.shared.connect(client) }
        // Les pages de l'iPhone à l'échelle de la télé.
        Font.displayScale = TV.scale
        #if DEBUG
        // `-platineVinyl YES` : démarre en mode platine, pour les essais. Écrit le réglage une fois
        // (passé lui-même en argument, il resterait figé et le bouton ne le changerait plus).
        if UserDefaults.standard.bool(forKey: "platineVinyl") { UserDefaults.standard.set(true, forKey: "turntable") }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            TVRoot()
                .echoLaunch(.platine)
        }
    }
}

/// Le contenu de la fenêtre, à part : voir `RootView` dans l'app iPhone.
private struct TVRoot: View {
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var tab = TVTab.debugStart ?? .home
    private var summary: NavigationSummary { NavigationSummary.shared }
    private var unseen: Int { summary.unseen }

    var body: some View {
        Group {
            if session.restoring {
                ProgressView("Connexion…")
            } else if session.choosing {
                ListeningStart()
            } else if let client = session.client, let account = session.current, session.isChild {
                ChildListening(account: account, client: client)
            } else if let client = session.client, !TVTab.debugLogin {
                // Rangé comme Projecteur : le compte en tête, les pages, la discothèque, puis le pied
                // de la barre latérale de l'iPad et du Mac. Les pages sont celles de l'iPhone.
                TabView(selection: $tab) {
                    if session.accounts.count > 1 {
                        Tab(value: TVTab.account) {
                            ListeningProfiles(done: { tab = .home }).debugFold()
                        } label: {
                            summary.avatar.tabLabel(summary.accountName, together: !session.companions.isEmpty)
                        }
                    }
                    Tab(value: TVTab.search, role: .search) { SearchView().debugFold() }
                    Tab("Accueil", systemImage: "house", value: .home) { home.debugFold() }
                    Tab("Découvrir", systemImage: "sparkles", value: .discover) { HomeView(page: .discover).debugFold() }
                    // Seulement quand un disque tourne : rien à montrer sinon.
                    if player.current != nil {
                        Tab("À l'écoute", systemImage: "opticaldisc", value: .nowPlaying) { TVNowPlaying().debugFold() }
                    }
                    // Sans Morceaux : la barre tient sans défiler (les plages sont dans les albums et la recherche).
                    TabSection("Discothèque") {
                        Tab("Artistes", systemImage: "music.microphone", value: TVTab.artists) { stacked { ArtistsView() } }
                        Tab("Albums", systemImage: "square.stack", value: TVTab.albums) { stacked { AlbumsView() } }
                        Tab("Playlists", systemImage: "music.note.list", value: TVTab.playlists) { stacked { PlaylistsView() } }
                    }
                    // Le pied, détaché par une section sans titre (tvOS ne dessine pas de trait).
                    TabSection("") {
                        Tab(unseen > 0 ? "Suivis · \(unseen)" : "Suivis", systemImage: "heart", value: TVTab.following) { stacked { FollowingView() } }
                        Tab("Demandes", systemImage: "tray.and.arrow.down", value: TVTab.requests) { stacked { RequestsView() } }
                        // Le serveur et les comptes, comme dans Projecteur ; le nom en tête change d'utilisateur.
                        Tab("Réglages", systemImage: "gearshape", value: TVTab.settings) { TVSettings().debugFold() }
                    }
                }
                .tabViewStyle(.sidebarAdaptable)
                .environment(\.client, client)
                // Une nouvelle lecture peut commencer sur une autre plage du même album.
                .onChange(of: player.queueGeneration) { _, _ in
                    if player.current != nil { tab = .nowPlaying }
                }
                // La pile vidée, l'onglet disparaît : retour à l'accueil.
                .onChange(of: player.current == nil) { _, stopped in if stopped, tab == .nowPlaying { tab = .home } }
                #if DEBUG
                // `-platinePlay YES` : le bac en lecture au lancement, pour les captures d'À l'écoute.
                .task {
                    guard UserDefaults.standard.bool(forKey: "platinePlay"), player.current == nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if let crate = try? await client.crate() { player.play(crate.items.map(\.track), using: client) }
                }
                #endif
                .task(id: summary.avatarPath) { await summary.loadAvatar(client) }
                .id(session.revision)
                .task(id: session.revision) { await summary.loadUnseen(client) }
                .task(id: session.revision) {
                    player.connect(client)
                    await session.refreshUser()
                    guard !Task.isCancelled, !session.isChild, client.revision == session.revision else { return }
                    // Comme l'iPhone : sans l'annuaire, « Voir l'artiste » ne mène nulle part.
                    await ArtistDirectory.shared.load(client)
                }
            } else {
                TVLoginView()
            }
        }
        .onChange(of: session.revision) { _, _ in tab = .home }
        .environment(session)
        .environment(player)
        #if DEBUG
        // `-platineDemo YES` : connecté au mode démo intégré, pour les captures.
        .task {
            guard session.client == nil, !session.restoring, !session.choosing, session.accounts.isEmpty,
                  UserDefaults.standard.bool(forKey: "platineDemo") else { return }
            session.server = "demo"
            try? await session.login(username: "demo", password: "demo")
        }
        #endif
        .onPlayPauseCommand { player.toggle() }
        // Pas de teinte globale : elle colorerait le texte des lignes, illisible sur le blanc du focus.
        .preferredColorScheme(.dark)
    }

    /// `-platineScreen album-local` : un écran de l'iPhone à la place de l'accueil, pour les captures.
    @ViewBuilder private var home: some View {
        #if DEBUG
        if let screen = DebugScreen.name { DebugScreen.view(screen) } else { HomeView() }
        #else
        HomeView()
        #endif
    }

    private func stacked(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack { content().platineDestinations() }.debugFold()
    }
}

extension View {
    func debugFold() -> some View {
        #if DEBUG
        modifier(DebugFold())
        #else
        self
        #endif
    }
}

enum TVTab: String, Hashable { case account, search, home, discover, nowPlaying, artists, albums, tracks, playlists, following, requests, settings }

extension TVTab {
    /// `-platineTab library` : l'onglet de départ, pour les captures. Absent des builds Release.
    /// `-platineLogin YES` : l'écran de connexion même connecté, pour les captures.
    static var debugLogin: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "platineLogin")
        #else
        false
        #endif
    }

    static var debugStart: TVTab? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "platineTab").flatMap(TVTab.init(rawValue:))
        #else
        nil
        #endif
    }
}

/// Les réglages de l'Apple TV, comme ceux de Projecteur : le serveur, puis les comptes. Le reste
/// (écoute, scrobbling, administration) se règle sur l'iPhone ou le web.
private struct TVSettings: View {
    @Environment(Session.self) private var session
    @State private var chosen: Account?
    @State private var gate = ProfileGate()

    var body: some View {
        @Bindable var session = session
        SettingsPage {
            if let account = session.current {
                ProfileControls(access: session.access, id: account.id, name: account.name,
                                multiple: session.accounts.count > 1, lock: { session.lock() },
                                changed: { session.accessChanged() })
            }
            VStack(alignment: .leading, spacing: 14) {
                FilterTitle("Serveur")
                ServerField("DroppedNeedle", prompt: "https://", text: $session.server)
                Text("Celui des comptes que tu ajoutes ; chaque compte garde le sien.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                FilterTitle("Comptes")
                ProfileStrip { side in
                    ForEach(session.accounts) { account in
                        Button { chosen = account } label: {
                            ProfileBubble(name: account.name, caption: account.host, current: account == session.current, side: side) {
                                AccountFace(account: account, side: side)
                            }
                        }
                        .buttonStyle(.bubble)
                    }
                    Button {
                        gate.authorize(session.access, parent: true) { session.addAccount() }
                    } label: { ProfileBubble(name: "Ajouter", symbol: "plus", side: side) }
                        .buttonStyle(.bubble)
                        .accessibilityLabel("Ajouter un compte")
                }
            }
            DemoCredits()
            EchoWordmark(.platine, size: 32)
                .frame(maxWidth: .infinity)
        }
        .profilePrompts(gate)
        .confirmationDialog(chosen?.name ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                            titleVisibility: .visible, presenting: chosen) { account in
            if account != session.current { Button("Utiliser ce compte") { session.select(account, gate: gate) } }
            Button("Se déconnecter", role: .destructive) { session.remove(account, gate: gate) }
        }
    }
}

extension Account {
    /// Le serveur sans « https:// », sous le médaillon.
    var host: String { URL(string: server)?.host() ?? server }
}

#if DEBUG
/// `-platineFold YES` : le focus passe dans la page et la barre latérale se replie, pour les
/// captures (le simulateur sans télécommande garde sinon le focus dans la barre).
private struct DebugFold: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if UserDefaults.standard.bool(forKey: "platineFold") {
                Color.clear.frame(width: 1, height: 1)
                    .focusable()
                    .focused($focused)
                    .task {
                        try? await Task.sleep(for: .seconds(2))
                        focused = true
                    }
            }
        }
    }
}
#endif
