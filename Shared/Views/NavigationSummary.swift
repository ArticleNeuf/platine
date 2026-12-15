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
    private(set) var profile: Profile?
    private(set) var unseen = 0
    private(set) var playlistVersion = 0
    private(set) var avatarVersion = 0
    private var profileVersion = 0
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

    func loadProfile(_ client: DroppedNeedle) async {
        let version = profileVersion
        guard let value = try? await client.profile(), !Task.isCancelled,
              version == profileVersion, client.revision == revision, Session.shared.revision == revision else { return }
        profile = value
    }

    func profileChanged(_ value: Profile?, avatar: Bool = false) {
        profileVersion += 1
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
            .task { if enabled { await summary.loadProfile(client) } }
            .task { if enabled { await summary.loadUnseen(client) } }
    }
}

struct SidebarAvatar: View {
    let summary: NavigationSummary
    let size: CGFloat

    var body: some View {
        if let avatar = summary.profile?.avatarUrl, !avatar.isEmpty {
            let suffix = avatar.contains("?") ? "&" : "?"
            let version = summary.avatarVersion
            Cover(path: version == 0 ? avatar : "\(avatar)\(suffix)v=\(version)", size: size, radius: size / 2)
        } else {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.sage)
        }
    }
}
#endif
