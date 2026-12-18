#if targetEnvironment(macCatalyst)
import SwiftUI

/// La hauteur des capsules posées à côté des feux. Le titre de la fenêtre, lui, reste toujours
/// masqué (`macWindowChrome` sur la racine) : les images des en-têtes montent jusqu'en haut.
enum MacTitlebar {
    static let capsuleHeight: CGFloat = 36
}

/// Le mini-lecteur : une petite fenêtre à part, la platine et l'essentiel.
struct MiniPlayerWindow: View {
    static let id = "mini-player"

    @Environment(Player.self) private var player

    var body: some View {
        let session = Session.shared
        if session.client != nil, !session.isChild {
            controls.id(session.revision)
        } else {
            ContentUnavailableView("Ouvre Platine", systemImage: "lock")
        }
    }

    private var controls: some View {
        let track = player.current
        return VStack(spacing: 14) {
            Turntable(cover: track?.cover, isPlaying: player.isPlaying)
                .frame(width: 226, height: 226)
            VStack(spacing: 2) {
                Text(track?.title ?? "Platine à l'arrêt").font(.headline).oneLine()
                Text(track?.artist ?? " ").font(.subheadline).foregroundStyle(.secondary).oneLine()
            }
            HStack(spacing: 34) {
                Button { player.previous() } label: { Image(systemName: "backward.fill") }.pointer()
                    .accessibilityLabel("Précédent").disabled(player.current == nil)
                PlayPauseButton(diameter: 44)
                    .font(.largeTitle)
                Button { player.next() } label: { Image(systemName: "forward.fill") }.pointer()
                    .accessibilityLabel("Suivant").disabled(!player.canSkipForward)
            }
            .font(.title2)
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background { PlayerBackdrop(cover: track?.cover) }
        .background(SceneConfigurator { scene in
            scene.titlebar?.titleVisibility = .hidden
            scene.sizeRestrictions?.minimumSize = CGSize(width: 300, height: 400)
            scene.sizeRestrictions?.maximumSize = CGSize(width: 300, height: 400)
        })
    }
}

/// Règle la scène de la fenêtre qui contient la vue, et seulement elle.
private struct SceneConfigurator: UIViewRepresentable {
    let configure: (UIWindowScene) -> Void

    func makeUIView(context: Context) -> Probe { Probe(configure: configure) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        let configure: (UIWindowScene) -> Void

        init(configure: @escaping (UIWindowScene) -> Void) {
            self.configure = configure
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { configure(scene) }
        }
    }
}
#endif
