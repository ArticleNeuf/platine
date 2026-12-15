import SwiftUI

/// Les paroles, comme dans Musique : la ligne chantée en blanc, les autres
/// estompées, le texte qui défile tout seul ; un tap sur une ligne y saute.
struct LyricsView: View {
    let track: Track?

    @Environment(\.client) private var client

    var body: some View {
        if let track {
            let request = LyricsRequest(profile: client.revision, trackID: track.id)
            LyricsPage(request: request, client: client)
                .id(request)
        }
    }
}

/// La page et sa tâche changent ensemble, même pour deux plages de même
/// identifiant sur des comptes différents.
private struct LyricsPage: View {
    let request: LyricsRequest
    let client: DroppedNeedle

    private enum Phase {
        case loading, available(Lyrics), missing, failed(String)
    }

    @Environment(Player.self) private var player
    @State private var state = Phase.loading
    @State private var attempt = 0
    /// Déjà calé sur la ligne en cours : la première fois on y saute, ensuite on défile.
    @State private var placed = false

    var body: some View {
        let current = currentLine
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if case let .available(lyrics) = state, lyrics.isSynced, !lyrics.lines.isEmpty {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.display(26, relativeTo: .title))
                                .foregroundStyle(.white.opacity(index == current ? 1 : 0.32))
                                .blur(radius: index == current ? 0 : 0.6)
                                .animation(.easeOut(duration: 0.3), value: current)
                                .onTapGesture { if let start = line.startSeconds { player.seek(to: start) } }
                                // Sur Mac, la main : une ligne datée se clique pour y sauter.
                                .pointer()
                                .id(index)
                        }
                    } else if case let .available(lyrics) = state {
                        Text(lyrics.text).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 60)
            }
            .scrollIndicators(.never)
            // À l'ouverture au milieu d'un morceau, on arrive directement sur la ligne chantée : pas de
            // défilement depuis le haut du texte. Ensuite, chaque ligne suivante défile.
            .onChange(of: current, initial: true) { _, line in
                guard let line else { return }
                if placed {
                    withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(line, anchor: .center) }
                } else {
                    proxy.scrollTo(line, anchor: .center)
                    placed = true
                }
            }
        }
        .overlay {
            switch state {
            case .available: EmptyView()
            case .loading: ProgressView()
            case .missing:
                ContentUnavailableView("Pas de paroles sur cette plage", systemImage: "quote.bubble")
            case let .failed(message):
                ContentUnavailableView {
                    Label("Paroles indisponibles", systemImage: "exclamationmark.bubble")
                } description: {
                    Text(message)
                } actions: {
                    Button("Réessayer") { attempt += 1 }
                }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                     .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .task(id: attempt) {
            guard isCurrent else { return }
            state = .loading
            placed = false
            let result: Phase
            do {
                if let lyrics = try await client.lyrics(request.trackID),
                   (lyrics.isSynced && !lyrics.lines.isEmpty) || !lyrics.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result = .available(lyrics)
                } else {
                    result = .missing
                }
            } catch is CancellationError {
                return
            } catch {
                result = .failed(error.localizedDescription)
            }
            guard isCurrent else { return }
            state = result
        }
    }

    private var isCurrent: Bool {
        request.isCurrent(profile: client.revision, valid: client.cache.isValid, trackID: player.current?.id)
    }

    /// Une seule recherche de la ligne chantée par rendu.
    private var currentLine: Int? {
        guard case let .available(lyrics) = state, lyrics.isSynced else { return nil }
        let time = player.elapsed + 0.2
        return lyrics.lines.lastIndex { ($0.startSeconds ?? .infinity) <= time }
    }
}
