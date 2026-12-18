#if !os(tvOS)
import PhotosUI
#endif
import SwiftUI

/// Le compte et les réglages, derrière l'avatar comme dans Musique, rangés
/// comme l'app Réglages : un en-tête, puis des cartes à pastilles colorées.
/// Tous les onglets des réglages du web y sont, en natif.
struct SettingsView: View {
    @Environment(\.client) private var client
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    @State private var profile: Profile?
    @State private var connections: [Connection] = []
    @State private var preferences: ListeningPreferences?
    @State private var version: String?
    #if !os(tvOS)
    @State private var photo: PhotosPickerItem?
    #endif
    /// Change après un envoi, pour ne pas montrer l'ancienne photo en cache.
    @State private var avatarVersion = 0
    @State private var uploading = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var error: String?
    /// Le compte dont on ouvre les options (Apple TV, sans menu).
    @State private var chosen: Account?

    var body: some View {
        NavigationStack {
            SettingsPage {
                header
                SettingsCard("Qui écoute ?", footer: "Un compte, sa discothèque et ses écoutes.") { profiles }
                SettingsCard("Comptes") { accountRows }
                SettingsCard("Serveur", footer: "Celui des comptes que tu ajoutes ; chaque compte garde le sien.") { serverRow }
                // ponytail: « Écouter ensemble » (comme « Regarder ensemble » de Projecteur) reste à décider.

                myAccount
                connectionsCard
                if preferences != nil { listening }
                tabCards
                signOut
                DemoCredits()
            }
            .toolbar {
                // Sur Mac et iPad, le compte est une page de la fenêtre : rien à fermer.
                if isPresented {
                    ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
                }
            }
            .alert("Nom affiché", isPresented: $renaming) {
                TextField("Nom affiché", text: $newName)
                Button("Annuler", role: .cancel) {}
                Button("Enregistrer") { rename() }
            }
            .alert("Réglage non enregistré", isPresented: .constant(error != nil)) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
            .confirmationDialog(chosen?.name ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                                titleVisibility: .visible, presenting: chosen) { account in
                if account != session.current { Button("Utiliser ce compte") { use(account) } }
                Button("Se déconnecter", role: .destructive) { remove(account) }
            }
            // Recharger au retour d'un service relié ou d'un nom changé.
            .onAppear { Task { await load() } }
            // Et après un changement de compte : tout ce qui est affiché est à l'autre.
            .onChange(of: session.current?.id) { _, id in if id != nil { Task { await load() } } }
            .refreshable { await load() }
        }
    }

    // MARK: Cartes

    private var myAccount: some View {
        SettingsCard("Mon compte") {
            Button { newName = profile?.displayName ?? ""; renaming = true } label: {
                cardRow { row("Nom affiché", symbol: "person.text.rectangle", color: .sky.mix(with: .blue, by: 0.4)) {
                    Text(profile?.displayName ?? "…").foregroundStyle(.secondary)
                } }
            }
            .buttonStyle(.plain).pointer()
            if let email = profile?.email {
                rowDivider
                cardRow { row("E-mail", symbol: "envelope.fill", color: .blue) {
                    Text(email).foregroundStyle(.secondary).oneLine().truncationMode(.middle)
                } }
            }
            rowDivider
            cardLink { AccountSecurityView() } label: {
                row("Mot de passe et sessions", symbol: "key.fill", color: .gray) { EmptyView() }
            }
        }
    }

    @ViewBuilder private var connectionsCard: some View {
        if !connections.isEmpty {
            SettingsCard("Services connectés") {
                ForEach(Array(connections.enumerated()), id: \.element.id) { index, connection in
                    if index > 0 { rowDivider }
                    cardLink { ConnectionView(service: connection.service) } label: {
                        row(Service.name(connection.service), symbol: Service.symbol(connection.service),
                            color: Service.color(connection.service), brand: connection.service) {
                            if connection.enabled {
                                HStack(spacing: 6) {
                                    Text(connection.username ?? "").foregroundStyle(.secondary)
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sage)
                                }
                            } else {
                                Text("Connecter").sageText()
                            }
                        }
                    }
                }
            }
        }
    }

    private var tabCards: some View {
        ForEach(SettingsTab.Tier.allCases, id: \.self) { tier in
            let tabs = SettingsTab.all.filter { $0.tier == tier && (session.isAdmin || !$0.adminOnly) }
            SettingsCard(tier.title) {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    if index > 0 { rowDivider }
                    cardLink { tab.destination } label: {
                        row(tab.title, symbol: tab.symbol, color: tab.color, brand: tab.brand) {
                            if tab.adminOnly { Text("Admin").font(.caption).foregroundStyle(Color.sky) }
                        }
                    }
                }
            }
        }
    }

    private var signOut: some View {
        VStack(spacing: 12) {
            Button(role: .destructive) { logout() } label: {
                Text("Se déconnecter").foregroundStyle(.red)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Color.white.opacity(0.06), in: .rect(cornerRadius: 16))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).pointer()
            EchoWordmark(.platine, size: 20)
                .padding(.top, 12)
            Text("Version \(Bundle.main.marketingVersion) · pressée pour DroppedNeedle \(version ?? "…")\n\(session.server)")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Comptes

    /// Le serveur sans « https:// », sous le nom.
    private func host(_ account: Account) -> String { URL(string: account.server)?.host() ?? account.server }

    /// Les comptes en médaillons, comme sur Apple TV : un clic passe sur ce compte.
    private var profiles: some View {
        ProfileStrip { side in
            ForEach(session.accounts) { account in
                Button { if account != session.current { use(account) } } label: {
                    ProfileBubble(name: account.name, caption: host(account), current: account == session.current,
                                  side: side)
                }
                // Pas de verre ici : la molette du Mac plante sur du verre interactif dans un défilé horizontal.
                .buttonStyle(.plain).pointer()
            }
            Button { add() } label: {
                ProfileBubble(name: "Ajouter", symbol: "plus", side: side)
            }
            .buttonStyle(.plain).pointer()
            .accessibilityLabel("Ajouter un compte")
        }
    }

    /// Une ligne par compte, et son menu « ••• ».
    private var accountRows: some View {
        ForEach(Array(session.accounts.enumerated()), id: \.element.id) { index, account in
            AccountRow(account.name, subtitle: host(account), current: account == session.current ? "Compte en cours" : nil,
                       showsDivider: index < session.accounts.count - 1) { side in
                ProfileInitials(name: account.name, side: side)
            } actions: {
                #if os(tvOS)
                Button { chosen = account } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Options de \(account.name)")
                #else
                if account != session.current { Button("Utiliser ce compte", systemImage: "person.crop.circle") { use(account) } }
                Button("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { remove(account) }
                #endif
            }
        }
    }

    private var serverRow: some View {
        @Bindable var session = session
        return ServerField("DroppedNeedle", prompt: "https://", text: $session.server)
    }

    private func use(_ account: Account) {
        session.use(account)
    }

    private func add() {
        session.addAccount()
        dismiss()
    }

    private func remove(_ account: Account) {
        if account == session.current { logout() } else { session.remove(account) }
    }

    private func logout() {
        session.logout()
        dismiss()
    }

    // MARK: En-tête

    /// Comme la feuille Compte de Musique : l'avatar, le nom, le rôle.
    private var header: some View {
        VStack(spacing: 10) {
            // Le contenu du sélecteur est construit hors de l'acteur principal : on lui passe
            // une vue déjà remplie plutôt que l'état de cette page.
            let badge = AvatarBadge(initials: initials,
                                    avatar: profile?.avatarUrl.flatMap { $0.isEmpty ? nil : $0 },
                                    version: avatarVersion, uploading: uploading)
            #if os(tvOS)
            // Pas de photothèque sur l'Apple TV : la photo se change sur l'iPhone.
            badge
            #else
            PhotosPicker(selection: $photo, matching: .images) { badge }
            .buttonStyle(.plain).pointer()
            .accessibilityLabel("Changer la photo de profil")
            .onChange(of: photo) { _, item in if let item { upload(item) } }
            #endif

            Text(profile?.displayName ?? session.user?.displayName ?? " ")
                .font(.display(26, relativeTo: .title))
            HStack(spacing: 8) {
                if let username = profile?.username { Text("@\(username)").foregroundStyle(.secondary) }
                if let role = session.user?.role {
                    Pill(text: Self.role(role), color: role == "admin" ? .sky : .sage)
                }
            }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var initials: String {
        let name = profile?.displayName ?? session.user?.displayName ?? "?"
        return String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }

    private static func role(_ role: String) -> String {
        switch role {
        case "admin": "Admin"
        case "trusted": "De confiance"
        default: "Auditeur"
        }
    }

    // MARK: Écoute

    private var listening: some View {
        SettingsCard("Écoute", footer: "Ce que tu poses sur la platine s'affiche aussi sur le web, parmi les sessions en cours.") {
            cardRow { row("Scrobbler vers ListenBrainz", symbol: "waveform", color: .orange, brand: "listenbrainz") {
                toggle("Scrobbler vers ListenBrainz", binding(\.scrobbleToListenbrainz))
            } }
            rowDivider
            cardRow { row("Scrobbler vers Last.fm", symbol: "dot.radiowaves.left.and.right", color: .red, brand: "lastfm") {
                toggle("Scrobbler vers Last.fm", binding(\.scrobbleToLastfm))
            } }
            rowDivider
            cardRow { row("Recommandations", symbol: "sparkles", color: .purple) {
                menuPicker("Recommandations", binding(\.primaryMusicSource)) {
                    Text("ListenBrainz").tag("listenbrainz")
                    Text("Last.fm").tag("lastfm")
                }
            } }
            rowDivider
            cardRow { row("Ce que les autres voient", symbol: "eye.fill", color: .teal) {
                menuPicker("Ce que les autres voient", binding(\.nowPlayingVisibility)) {
                    Text("Tout").tag("full")
                    Text("L'album seul").tag("track_hidden")
                    Text("Rien").tag("offline")
                }
            } }
        }
        .onChange(of: preferences) { old, new in
            guard let old, let new, old != new else { return }
            Task {
                do { preferences = try await client.update(new) } catch {
                    preferences = old
                    self.error = error.localizedDescription
                }
            }
        }
    }

    /// Un interrupteur au bord droit, aussi sur Mac (Catalyst en ferait une case à cocher à gauche).
    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .labelsHidden()
            #if !os(tvOS)
            .toggleStyle(.switch)
            #endif
            .pointer()
    }

    /// Un choix en menu, à droite, à sa taille : sur Mac, sinon, une barre grise sur toute la largeur.
    private func menuPicker(_ title: String, _ selection: Binding<String>, @ViewBuilder options: () -> some View) -> some View {
        Picker(title, selection: selection, content: options)
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .pointer()
    }

    private func binding<Value>(_ key: WritableKeyPath<ListeningPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences![keyPath: key] }, set: { preferences?[keyPath: key] = $0 })
    }

    // MARK: Ligne

    /// Une ligne à pastille ; `brand` met le vrai logo du service quand on l'a.
    private func row(_ title: String, symbol: String, color: Color, brand: String? = nil,
                     @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            if let brand, let logo = Service.logo(brand) {
                IconTile(logo, color: Service.color(brand))
            } else {
                IconTile(symbol: symbol, color: color)
            }
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            trailing()
        }
    }

    /// Les marges d'une ligne de carte.
    private func cardRow(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.horizontal, 16).padding(.vertical, 10).contentShape(.rect)
    }

    /// Une ligne qui ouvre une page, son chevron au bout.
    private func cardLink(@ViewBuilder _ destination: () -> some View,
                          @ViewBuilder label: () -> some View) -> some View {
        NavigationLink {
            destination()
        } label: {
            cardRow {
                HStack(spacing: 8) {
                    label()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain).pointer()
    }

    /// Le trait entre deux lignes, après la pastille.
    private var rowDivider: some View { Divider().padding(.leading, 58) }

    // MARK: Chargement

    #if !os(tvOS)
    /// La photo est réduite à 512 px en JPEG : le serveur refuse au-delà de 5 Mo.
    private func upload(_ item: PhotosPickerItem) {
        let summary = NavigationSummary.shared
        uploading = true
        Task {
            defer { uploading = false; photo = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                let side: CGFloat = 512
                let scale = side / max(image.size.width, image.size.height, side)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let jpeg = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.85) { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                // v3 attend l'image en base64 dans un corps JSON, plus en multipart.
                _ = try await client.json("POST", "/me/avatar", body: .object([
                    "content_type": .string("image/jpeg"), "image_base64": .string(jpeg.base64EncodedString()),
                ]))
                profile = try? await client.profile()
                summary.profileChanged(profile, avatar: true)
                avatarVersion += 1
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    #endif

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != profile?.displayName else { return }
        let summary = NavigationSummary.shared
        Task {
            do {
                _ = try await client.rename(to: name)
                profile = try? await client.profile()
                guard summary === NavigationSummary.shared else { return }
                summary.profileChanged(profile)
                await session.refreshUser()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func load() async {
        async let profile = try? client.profile()
        async let connections = try? client.connections()
        async let preferences = try? client.listeningPreferences()
        async let version = try? client.version()
        self.profile = await profile
        self.connections = await connections?.connections ?? []
        self.preferences = await preferences
        self.version = await version?.version
    }
}

/// Les services qu'on relie à son compte, avec leurs couleurs.
enum Service {
    static func name(_ id: String) -> String {
        switch id {
        case "lastfm": "Last.fm"
        case "listenbrainz": "ListenBrainz"
        case "youtube": "YouTube"
        default: id.capitalized
        }
    }

    static func symbol(_ id: String) -> String {
        switch id {
        case "lastfm": "dot.radiowaves.left.and.right"
        case "listenbrainz": "waveform"
        case "spotify": "music.note.list"
        case "plex": "play.fill"
        default: "server.rack"
        }
    }

    /// Le vrai logo du service, s'il est dans le catalogue d'images.
    static func logo(_ id: String) -> IconTile.Glyph? {
        switch id {
        case "jellyfin", "navidrome", "plex", "spotify", "youtube", "listenbrainz", "lidarr", "prowlarr", "sabnzbd", "slskd":
            .logo("logo-\(id)")
        case "lastfm", "musicbrainz":
            .mark("logo-\(id)")
        default:
            nil
        }
    }

    static func color(_ id: String) -> Color {
        switch id {
        case "lastfm": Color(hex: 0xD51007)
        case "musicbrainz": Color(hex: 0xBA478F)
        case "listenbrainz": .orange
        case "spotify": .green
        case "plex": .yellow.mix(with: .orange, by: 0.4)
        case "jellyfin": .purple
        case "navidrome": .blue
        default: .gray
        }
    }
}

/// Les onglets des réglages du web (`frontend/src/routes/settings/+page.svelte`),
/// avec ceux que seuls les admins voient (`settingsTabs.ts`).
struct SettingsTab: Identifiable {
    enum Tier: CaseIterable {
        case setup, personalize, system

        var title: String {
            switch self {
            case .setup: "Configuration"
            case .personalize: "Personnalisation"
            case .system: "Système"
            }
        }
    }

    let id: String
    let title: String
    let symbol: String
    let color: Color
    let tier: Tier
    var adminOnly = false

    /// Le service dont l'onglet porte le logo, s'il y en a un.
    var brand: String? {
        switch id {
        case "jellyfin", "navidrome", "plex", "youtube", "lastfm", "spotify", "musicbrainz": id
        case "lidarr-import": "lidarr"
        case "indexers": "prowlarr"
        default: nil
        }
    }

    static let all: [SettingsTab] = [
        SettingsTab(id: "library", title: "Discothèque", symbol: "music.note.house.fill", color: .brand, tier: .setup),
        SettingsTab(id: "download-client", title: "Client de téléchargement", symbol: "arrow.down.circle.fill", color: .blue, tier: .setup, adminOnly: true),
        SettingsTab(id: "indexers", title: "Indexeurs / Prowlarr", symbol: "magnifyingglass", color: .indigo, tier: .setup, adminOnly: true),
        SettingsTab(id: "lidarr-import", title: "Import Lidarr", symbol: "icloud.and.arrow.down.fill", color: .green, tier: .setup, adminOnly: true),
        SettingsTab(id: "connect-apps", title: "Applis connectées", symbol: "point.3.connected.trianglepath.dotted", color: .mint, tier: .setup),
        SettingsTab(id: "jellyfin", title: "Jellyfin", symbol: "server.rack", color: .purple, tier: .setup),
        SettingsTab(id: "navidrome", title: "Navidrome", symbol: "server.rack", color: .blue, tier: .setup),
        SettingsTab(id: "plex", title: "Plex", symbol: "play.fill", color: .yellow.mix(with: .orange, by: 0.4), tier: .setup),
        SettingsTab(id: "youtube", title: "YouTube", symbol: "play.rectangle.fill", color: .red, tier: .setup),
        SettingsTab(id: "lastfm", title: "Last.fm", symbol: "dot.radiowaves.left.and.right", color: .red, tier: .setup, adminOnly: true),
        SettingsTab(id: "spotify", title: "Spotify", symbol: "music.note.list", color: .green, tier: .setup, adminOnly: true),
        SettingsTab(id: "events", title: "Concerts", symbol: "ticket.fill", color: .pink, tier: .setup, adminOnly: true),
        SettingsTab(id: "get-it", title: "Acheter", symbol: "bag.fill", color: .orange, tier: .setup, adminOnly: true),
        SettingsTab(id: "settings", title: "Types de sorties", symbol: "slider.horizontal.3", color: .gray, tier: .personalize),
        SettingsTab(id: "home", title: "Accueil", symbol: "house.fill", color: .sky.mix(with: .blue, by: 0.4), tier: .personalize),
        SettingsTab(id: "discover", title: "Découvrir", symbol: "safari.fill", color: .blue, tier: .personalize),
        SettingsTab(id: "music-source", title: "Source musicale", symbol: "chart.bar.fill", color: .purple, tier: .personalize),
        SettingsTab(id: "cache", title: "Cache", symbol: "internaldrive.fill", color: .gray, tier: .system),
        SettingsTab(id: "musicbrainz", title: "MusicBrainz", symbol: "globe", color: .brown, tier: .system, adminOnly: true),
        SettingsTab(id: "users", title: "Utilisateurs", symbol: "person.2.fill", color: .blue, tier: .system, adminOnly: true),
        SettingsTab(id: "security", title: "Sécurité", symbol: "checkmark.shield.fill", color: .green, tier: .system, adminOnly: true),
        SettingsTab(id: "plugins", title: "Plugins", symbol: "puzzlepiece.extension.fill", color: .orange, tier: .system, adminOnly: true),
        SettingsTab(id: "wrapped", title: "API Wrapped", symbol: "gift.fill", color: .pink, tier: .system, adminOnly: true),
        SettingsTab(id: "diagnostics", title: "Diagnostics", symbol: "waveform.path.ecg", color: .red, tier: .system, adminOnly: true),
        SettingsTab(id: "advanced", title: "Avancé", symbol: "gearshape.2.fill", color: .gray, tier: .system),
    ]
}

private extension Bundle {
    var marketingVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
}

/// L’avatar de la page Compte reprend les couleurs du vinyle en l’absence de photo.
private nonisolated struct AvatarBadge: View {
    let initials: String
    let avatar: String?
    let version: Int
    let uploading: Bool

    var body: some View {
        ZStack {
            Circle().fill(Color.echoGradient)
            Text(initials).font(.display(34, relativeTo: .largeTitle)).foregroundStyle(Color.brandContent)
            if let avatar {
                Cover(path: version == 0 ? avatar : "\(avatar)?v=\(version)", size: 96 * TV.scale, radius: 48 * TV.scale)
            }
            if uploading { ProgressView().tint(.white) }
        }
        .frame(width: 96 * TV.scale, height: 96 * TV.scale)
        .overlay(Circle().strokeBorder(Color.echoGradient, lineWidth: 2).padding(-4))
        #if !os(tvOS)
        // Sur Apple TV, la photo ne se change pas : pas d'appareil photo.
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.caption)
                .padding(7)
                .background(Color.base300, in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.15)))
                .foregroundStyle(Color.sage)
        }
        #endif
    }
}

/// Les crédits restent lisibles hors ligne avec le catalogue de démo.
struct DemoCredits: View {
    @Environment(\.client) private var client

    var body: some View {
        if Demo.isDemo(client.server) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Musique de la démo").font(.headline)
                Text("Elephants Dream · Jan Morgenstern et Blender Foundation (2006) · CC BY 2.5")
                Text("Comédies et Suspense · Kevin MacLeod (incompetech.com) · CC BY 4.0")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(tvOS)
            .focusable()
            #endif
        }
    }
}
