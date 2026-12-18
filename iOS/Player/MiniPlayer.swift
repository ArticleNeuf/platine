import SwiftUI

/// La barre au-dessus des onglets, comme dans Musique : un tap ouvre le lecteur.
struct MiniPlayer: View {
    @Environment(Player.self) private var player

    var body: some View {
        let track = player.current
        MiniPlayerBar(title: track?.title ?? "Écouter le bac", subtitle: track?.artist, error: player.error,
                      playing: player.isPlaying, playPauseColor: .white, toggle: { player.toggle() }) {
            Group {
                if let cover = track?.cover {
                    Cover(path: cover, size: 30, radius: 15).padding(2)
                } else {
                    Image("Record").resizable().scaledToFit().frame(width: 34, height: 34)
                }
            }
            .overlay {
                if track != nil {
                    let progress = PlaybackProgress.fraction(at: player.elapsed, duration: player.duration)
                    Circle().stroke(.white.opacity(0.18), lineWidth: 2)
                    Circle().trim(from: 0, to: progress)
                        .stroke(Color.echoGradient, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .accessibilityHidden(true)
        } trailing: {
            if track != nil {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Suivant")
                .pointer()
                .clickDisabled(!player.canSkipForward)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
