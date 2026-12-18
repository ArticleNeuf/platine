import SwiftUI

/// La barre latérale et les onglets TV lisent le même état pour cette session.
/// Chaque changement de compte, y compris un retour au premier, crée une nouvelle instance.
@Observable @MainActor
final class NavigationSummary {
    private static var current: NavigationSummary?
    static var shared: NavigationSummary {
        let revision = Session.shared.revision
        if let current, current.revision == revision { return current }
        let summary = NavigationSummary(revision: revision)
        current = summary
        return summary
    }

    private let revision: UUID
    private(set) var playlists: [PlaylistSummary] = []
    private var profile: Profile?
    private(set) var avatar = NavigationAvatar()
    private(set) var unseen = 0
    private(set) var playlistVersion = 0
    private var avatarVersion = 0
    private var seenVersion = 0

    private init(revision: UUID) { self.revision = revision }

    /// Une mutation relance uniquement la lecture des playlists des barres visibles.
    func playlistsChanged() { playlistVersion += 1 }

    func loadPlaylists(_ client: DroppedNeedle) async {
        let version = playlistVersion
        guard let rows = try? await client.playlists().playlists, !Task.isCancelled,
              version == playlistVersion, client.revision == revision, Session.shared.revision == revision else { return }
        playlists = rows
    }

    var accountName: String {
        let session = Session.shared
        let name = profile?.displayName ?? session.user?.displayName ?? session.current?.name ?? "Profils"
        return ([name] + session.companions.map(\.name)).joined(separator: " + ")
    }

    /// La réponse /me chargée à la connexion contient déjà la photo du profil.
    var avatarPath: String? {
        guard let path = profile?.avatarUrl ?? Session.shared.user?.avatarUrl, !path.isEmpty else { return nil }
        let separator = path.contains("?") ? "&" : "?"
        return avatarVersion == 0 ? path : "\(path)\(separator)v=\(avatarVersion)"
    }

    func loadAvatar(_ client: DroppedNeedle) async {
        guard Session.shared.client?.revision == revision, !Session.shared.isChild,
              let path = avatarPath else { avatar = NavigationAvatar(); return }
        guard let image = await Cover.load(path, client: client, pixels: 128),
              !Task.isCancelled, path == avatarPath, client.revision == revision,
              Session.shared.revision == revision else { return }
        avatar = NavigationAvatar(image)
    }

    func profileChanged(_ value: Profile?, avatar: Bool = false) {
        profile = value
        if avatar { avatarVersion += 1 }
    }

    func loadUnseen(_ client: DroppedNeedle) async {
        let version = seenVersion
        guard let count = try? await client.unseenReleases().count, !Task.isCancelled,
              version == seenVersion, client.revision == revision, Session.shared.revision == revision else { return }
        unseen = count
    }

    func markSeen(_ client: DroppedNeedle) async {
        guard client.revision == revision, !Task.isCancelled else { return }
        guard let count = try? await client.markReleasesSeen().count, !Task.isCancelled,
              client.revision == revision, Session.shared.revision == revision else { return }
        seenVersion += 1
        unseen = count
    }
}

#if !os(tvOS)
extension View {
    /// La barre latérale existe aussi sur l’iPad en portrait, sous les onglets.
    func loadsSidebar(_ summary: NavigationSummary, client: DroppedNeedle, enabled: Bool = true) -> some View {
        self
            .task(id: summary.playlistVersion) { if enabled { await summary.loadPlaylists(client) } }
            .task(id: summary.avatarPath) { await summary.loadAvatar(client) }
            .task { if enabled { await summary.loadUnseen(client) } }
    }
}
#endif

/// Les comptes enregistrés peuvent avoir des photos privées sur des serveurs différents.
struct AccountFace: View {
    let account: Account
    var side: CGFloat = 180
    @Environment(Session.self) private var session
    @State private var photo: UIImage?

    var body: some View {
        let current = account == session.current
        let visible = session.client != nil && !session.isChild && (current || !session.access.needsPIN(account.id))
        let path = current && visible ? NavigationSummary.shared.avatarPath : nil
        Group {
            if visible, let photo {
                Image(uiImage: photo).renderingMode(.original).resizable().scaledToFill()
            } else {
                ProfileInitials(name: account.name, side: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
        .task(id: visible ? (path ?? account.id) : nil) {
            guard visible, let client = session.client(for: account) else { photo = nil; return }
            var source = path
            if !current {
                // Relire le profil de sa dernière connexion avant de solliciter le serveur.
                var profile = await CachedLoad.$fromDisk.withValue(true) { try? await client.profile() }
                if profile == nil { profile = try? await client.profile() }
                source = profile?.avatarUrl
            }
            guard let source, !source.isEmpty else { photo = nil; return }
            guard let image = await Cover.load(source, client: client, pixels: 384),
                  !Task.isCancelled, client.cache.isValid else { return }
            photo = image
        }
    }
}
