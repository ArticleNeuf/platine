import SwiftUI

/// La barre au-dessus des onglets, comme dans Musique : un tap ouvre le lecteur.
struct MiniPlayer: View {
    @Environment(Player.self) private var player

    var body: some View {
        let track = player.current
        MiniPlayerBar(title: track?.title ?? "Platine à l'arrêt", subtitle: track?.artist, error: player.error,
                      playing: player.isPlaying, toggle: { player.toggle() }) {
            Cover(path: track?.cover, size: 30, radius: 15)
        } trailing: {
            Button { player.next() } label: {
                Image(systemName: "forward.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Suivant")
            .pointer()
            .clickDisabled(track == nil)
        }
    }
}
