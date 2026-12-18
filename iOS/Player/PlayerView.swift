import SwiftUI

/// Le lecteur plein écran, disposé comme celui de Musique : la platine (ou
/// la pochette) en haut, les commandes en bas, et la pile juste dessous —
/// on fait défiler le lecteur pour la voir, au doigt comme au trackpad.
struct PlayerView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("turntable") private var turntable = true
    /// Vrai quand on a fait défiler jusqu'à la pile.
    @State private var showsQueue = false
    @State private var showsLyrics = false
    @State private var position = ScrollPosition(edge: .top)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { screen in
            // Le contenu défile jusque sous la barre d'accueil : la page en couvre
            // aussi la hauteur, sinon le haut de la pile dépasse en bas de l'écran.
            let bottom = screen.safeAreaInsets.bottom
            let pageHeight = screen.size.height + bottom
            ScrollView {
                VStack(spacing: 0) {
                    if screen.size.width > screen.size.height, screen.size.width >= 680 {
                        // iPad à l'horizontale, comme sur Mac : la grande platine déborde à gauche,
                        // son bras reste dans sa moitié, les commandes tiennent à droite.
                        let left = screen.size.width * 0.55
                        HStack(spacing: 0) {
                            artwork { size in
                                let side = min(size.height * 0.95, left * 1.2)
                                return (side, CGPoint(x: left - side / 2 - 20, y: size.height / 2))
                            }
                            .frame(width: left)
                            controls
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 380)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 20)
                        }
                        .frame(minHeight: pageHeight, idealHeight: pageHeight)
                    } else {
                        let wide = screen.size.width > 560 && pageHeight > 960
                        VStack(spacing: 0) {
                            artwork { size in
                                // Conserver l’étiquette entière sous la poignée, même si les
                                // commandes prennent plus de place (petit écran, grand texte).
                                let side = min(size.width * 1.36, size.height * 1.30)
                                return (side, CGPoint(x: size.width / 2, y: size.height - side / 2))
                            }
                            .frame(minHeight: 200, maxHeight: .infinity)
                            .frame(height: wide ? pageHeight * 0.58 : nil)
                            .padding(.bottom, 28)
                            if wide { Spacer(minLength: 0) }
                            controls
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 520)
                                .padding(.horizontal, 28)
                                .padding(.bottom, 16 + bottom)
                            if wide { Spacer(minLength: 0) }
                        }
                        .frame(minHeight: pageHeight, idealHeight: pageHeight)
                    }

                    QueueSection()
                        .frame(maxWidth: 720)
                        .padding(.horizontal, 20)
                        .padding(.top, 24)
                        .padding(.bottom, 24 + bottom)
                        .id("queue")
                }
            }
            .scrollPosition($position)
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // Même une pile vide, haute de quelques lignes, doit permettre le retour aux commandes.
                let travel = geometry.contentSize.height - geometry.containerSize.height
                return geometry.contentOffset.y > min(geometry.containerSize.height / 3, max(24, travel / 2))
            } action: { _, past in
                showsQueue = past
            }
            .overlay(alignment: .top) {
                // Le bras chromé peut passer sous les icônes de la barre d'état.
                LinearGradient(colors: [.black.opacity(0.65), .black.opacity(0.45), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: screen.safeAreaInsets.top + 8)
                    .offset(y: -screen.safeAreaInsets.top)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            Button { dismiss() } label: {
                Capsule()
                    .fill(.white.opacity(0.65))
                    .frame(width: 40, height: 5)
                    .padding(.top, 8)
                    .frame(width: 120, height: 44, alignment: .top)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer le lecteur")
        }
        .foregroundStyle(.white)
        .background {
            PlayerBackdrop(cover: player.current?.cover, artworkOpacity: 0.45)
            LinearGradient(colors: [.clear, .base100.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    /// Referme le lecteur et ouvre la page derrière lui.
    private func open(_ route: Route?) {
        guard let route else { return }
        dismiss()
        PlayerNavigation.shared.target = route
    }

    private func scroll(toQueue: Bool) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5)) {
            if toQueue { position.scrollTo(id: "queue", anchor: .top) } else { position.scrollTo(edge: .top) }
        }
    }

    // MARK: Haut

    /// Platine, pochette et paroles se fondent l'une dans l'autre, au même endroit.
    /// `place` donne la taille du disque et son centre dans la zone de l'illustration.
    private func artwork(place: @escaping (CGSize) -> (side: CGFloat, center: CGPoint)) -> some View {
        ZStack {
            if showsLyrics {
                LyricsView(track: player.current)
                    .transition(.opacity)
            } else if turntable {
                GeometryReader { geometry in
                    let (side, center) = place(geometry.size)
                    Turntable(cover: player.current?.cover, isPlaying: player.isPlaying)
                        .frame(width: side, height: side)
                        .position(center)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            } else {
                PlayerCover(cover: player.current?.cover)
                    .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.9)
                    .animation(.spring(duration: 0.5, bounce: 0.3), value: player.isPlaying)
                    .padding(.horizontal, 28)
                    .padding(.top, 36)
                    .frame(maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: turntable)
        .animation(.easeInOut(duration: 0.35), value: showsLyrics)
    }

    // MARK: Bas

    private var controls: some View {
        let track = player.current
        return VStack(spacing: 20) {
            HStack(spacing: 12) {
                if let track, let cover = track.cover, turntable || showsLyrics, !typeSize.isAccessibilitySize {
                    Button { open(track.albumRoute) } label: {
                        Cover(path: cover, size: 54, radius: 8)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.2)))
                    }
                    .disabled(track.albumRoute == nil)
                    .accessibilityLabel("Album " + track.album)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Platine à l'arrêt")
                        .font(.display(24, relativeTo: .title2))
                        .foregroundStyle(.white)
                        .oneLine()
                    if let track {
                        Button { open(track.artistRoute) } label: {
                            Text(track.artist).oneLine()
                        }
                        .disabled(track.artistRoute == nil)
                    } else {
                        Text("Choisis un disque dans le bac").oneLine()
                    }
                }
                .foregroundStyle(.white.opacity(0.76))
                .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    PlaybackMenuActions(open: open)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular, in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .accessibilityLabel("Plus")
            }

            if let error = player.error {
                Label("Le disque saute : \(error) Touchez lecture pour reposer l'aiguille.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            PlaybackTimeline()

            HStack {
                Spacer()
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").frame(width: 52, height: 52)
                }
                .accessibilityLabel("Précédent")
                .disabled(track == nil)
                Spacer()
                PlayPauseButton(diameter: 70)
                    .font(.system(size: 52))
                Spacer()
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").frame(width: 52, height: 52)
                }
                .accessibilityLabel("Suivant")
                .disabled(!player.canSkipForward)
                Spacer()
            }
            .font(.system(size: 34))

            VolumeBar()
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            HStack {
                Button {
                    showsLyrics.toggle()
                    scroll(toQueue: false)
                } label: {
                    toggle(on: showsLyrics && !showsQueue) { Image(systemName: "quote.bubble").font(.title3) }
                }
                .accessibilityLabel("Paroles")
                .disabled(track == nil)
                Spacer()
                Button {
                    if showsLyrics { showsLyrics = false } else { turntable.toggle() }
                    scroll(toQueue: false)
                } label: {
                    toggle(on: turntable && !showsLyrics && !showsQueue) { VinylGlyph() }
                }
                .accessibilityLabel("Platine")
                .accessibilityValue(turntable && !showsLyrics ? "Activée" : "Désactivée")
                Spacer()
                RoutePicker().frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay")
                Spacer()
                Button { scroll(toQueue: !showsQueue) } label: {
                    toggle(on: showsQueue) { Image(systemName: "list.bullet").font(.title3) }
                }
                .accessibilityLabel(track == nil ? "Dans le bac" : "À suivre")
                .accessibilityHint(showsQueue ? "Revenir aux commandes" : "Afficher les morceaux")
            }
            .padding(.horizontal, 20)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
    }

    private func toggle(on: Bool, @ViewBuilder icon: () -> some View) -> some View {
        icon()
            .frame(width: 44, height: 44)
            .foregroundStyle(on ? Color.brandContent : .white.opacity(0.76))
            .background(on ? Color.echoButton : .clear, in: .circle)
            .contentShape(.circle)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}
