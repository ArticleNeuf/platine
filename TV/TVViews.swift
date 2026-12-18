import SwiftUI

// MARK: À l'écoute

/// À l'écoute, au point près comme Musique (mesuré sur sa capture, en points d'un écran 1920 × 1080) :
/// l'album en haut, la file en carrousel de pochettes (le morceau en cours au centre, les suivants à
/// droite), les ronds aléatoire, répétition, cœur et « ••• » à droite, la barre de lecture, puis en
/// bas « Infos », lecture/pause au centre et le choix paroles / pochettes / platine.
/// Sans toucher la télécommande, tout ce qui est sous le carrousel s'efface ; rien ne bouge.
struct TVNowPlaying: View {
    @Environment(Player.self) private var player
    @Environment(\.client) private var client
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("turntable") private var turntable = false
    @State private var lyrics = false
    /// Le carrousel de la file ; sans lui, le seul morceau en cours.
    @AppStorage("tvQueue") private var queue = true
    /// Le dernier bouton du lecteur au focus : au repos, il s'efface et perd le focus ; on le lui rend au réveil.
    @State private var lastControl: Focus?
    @State private var idle = false
    @State private var touched = Date.now
    @State private var settling = Date.distantPast
    @State private var info = false
    @State private var pushed: Route?
    @State private var hearts = Hearts()
    /// Le bras se lève avant que la pochette ne reprenne le disque.
    @State private var lifting = false
    /// Puis la pochette remonte sur la platine, avant de revenir au carrousel.
    @State private var closing = false
    /// Le mode platine vient d'être allumé par son bouton : l'étagère fait son entrée.
    @State private var vinylEntrance = false
    /// On vient de revenir à la platine en feuilletant vite : un appui de trop à gauche n'ouvre pas la barre latérale.
    @State private var swallowsLeft = false
    /// Sur l'étagère du mode platine : le disque qu'on regarde ; nil : la platine.
    @State private var browsing: Int?
    @State private var picked: Int?
    @FocusState private var focus: Focus?
    /// La pochette en cours glisse du carrousel à côté des paroles, et retour.
    @Namespace private var art

    private enum Focus: Hashable { case track(Int), control(String) }
    private static let idleAfter: Duration = .seconds(6)
    private static let side: CGFloat = 520
    private static let margin: CGFloat = 80

    var body: some View {
        NavigationStack {
            Group {
                if let track = player.current { page(track) } else { stopped }
            }
            .navigationDestination(item: $pushed) { $0.page }
        }
        .onChange(of: focus) { _, new in
            if case .control = new, new != .control("deckLeft") { lastControl = new }
            if Date.now > settling { wake() }
        }
        .onChange(of: idle) { _, idle in
            settling = .now.addingTimeInterval(1.5)
            // Au réveil, le focus revient au bouton qu'on avait, pas à la pochette.
            if !idle, let lastControl { focus = lastControl }
        }
        .onChange(of: player.queueGeneration) { _, _ in
            // Une lecture lancée depuis la fiche ouverte dans « Infos » ramène au lecteur.
            pushed = nil
            info = false
            browsing = nil
            picked = nil
            wake()
        }
        .onChange(of: player.isPlaying) { _, _ in wake() }
        .onChange(of: voiceOver) { _, _ in wake() }
        .onMoveCommand { _ in wake() }
        .task(id: touched) {
            guard !voiceOver else { return }
            try? await Task.sleep(for: Self.idleAfter)
            #if DEBUG
            // `-platineAwake YES` : jamais au repos, pour les captures.
            if UserDefaults.standard.bool(forKey: "platineAwake") { return }
            #endif
            if !Task.isCancelled, player.isPlaying { idle = true }
        }
        .task(id: client.revision) {
            hearts = Hearts()
            await hearts.load(client)
        }
        #if DEBUG
        // `-platineInfo YES` : le panneau « Infos » ouvert, pour les captures.
        .task { if UserDefaults.standard.bool(forKey: "platineInfo") { try? await Task.sleep(for: .seconds(8)); info = true } }
        #endif
    }

    /// Vers les pochettes : le bras se lève, la pochette remonte sur le disque et revient au centre,
    /// là où le carrousel la reprend. Sans l'étagère à l'écran (paroles, file éteinte), on bascule tout de suite.
    private func toggleVinyl() {
        guard turntable, shelving, !lifting else {
            if !lifting {
                vinylEntrance = !turntable
                turntable.toggle()
            }
            return
        }
        lifting = true
        browsing = nil
        Task {
            try? await Task.sleep(for: .seconds(0.45))
            closing = true
            try? await Task.sleep(for: .seconds(0.85))
            turntable = false
            lifting = false
            closing = false
        }
    }

    /// L'album de la pochette qui a le focus dans le carrousel.
    private var focusedAlbum: String? {
        guard case let .track(index) = focus, player.queue.indices.contains(index) else { return nil }
        return player.queue[index].album
    }

    /// L'étagère du mode platine remplace le carrousel (la file affichée, sans les paroles).
    private var shelving: Bool { turntable && !lyrics }

    /// Gauche / droite sur l'étagère, qui ne tient que les morceaux à venir : de la platine au
    /// premier disque, puis de disque en disque ; à gauche du premier, on revient à la platine.
    private func browse(_ direction: Int) {
        wake()
        let first = player.index + 1
        guard first < player.queue.count else { return }
        if direction > 0 {
            browsing = min((browsing ?? player.index) + 1, player.queue.count - 1)
        } else if let browsing {
            self.browsing = browsing > first ? browsing - 1 : nil
            if self.browsing == nil {
                swallowsLeft = true
                Task {
                    try? await Task.sleep(for: .seconds(0.6))
                    swallowsLeft = false
                }
            }
        }
    }

    private func wake() {
        idle = false
        touched = .now
    }

    private var stopped: some View {
        VStack(spacing: 40) {
            Text("Platine à l'arrêt").font(.display(46, relativeTo: .largeTitle))
            Button("Lire le bac", systemImage: "opticaldisc.fill") { Task { await player.playCrate() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Page

    private func page(_ track: Track) -> some View {
        VStack(spacing: 0) {
            // L'album de la pochette au focus (sinon celui du morceau en cours), tout près au-dessus
            // d'elle. En mode platine, l'étagère l'affiche elle-même, au-dessus de ce qu'on regarde.
            Text(focusedAlbum ?? track.album).font(.system(size: 26)).foregroundStyle(.secondary).oneLine()
                .frame(height: 36)
                .opacity(info || shelving ? 0 : 1)
                .animation(.easeInOut(duration: 0.3), value: shelving)
                .padding(.top, 102)
            Group {
                if lyrics {
                    // Comme Musique : la pochette à gauche, les paroles à droite.
                    HStack(alignment: .top, spacing: 90) {
                        cell(player.index, track)
                        LyricsView(track: track).frame(maxWidth: .infinity)
                            .transition(.opacity)
                    }
                    .padding(.horizontal, Self.margin)
                    .transition(.opacity)
                } else {
                    // Le carrousel reste en place sous l'étagère du mode platine et passe en fondu :
                    // la pochette en cours est au même endroit des deux côtés.
                    ZStack(alignment: .top) {
                        carousel
                            .opacity(shelving ? 0 : 1)
                            .disabled(shelving)
                            .animation(.easeInOut(duration: 0.4), value: shelving)
                        // L'étagère se pose d'un coup (sa pochette couvre celle du carrousel, au même
                        // endroit) et ne s'en va qu'une fois le carrousel revenu dessous : en fondu
                        // croisé, la pochette s'éclaircissait un instant à chaque changement de mode.
                        if shelving {
                            deck.transition(.asymmetric(insertion: .identity,
                                                        removal: .opacity.animation(.easeIn(duration: 0.15).delay(0.4))))
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: shelving)
            .animation(.easeInOut(duration: 0.3), value: lyrics)
            // En haut du cadre : allumer ou éteindre la file ne fait pas bouger la pochette en cours.
            .frame(height: 630, alignment: .top)
            // Pendant « Infos », le focus reste dans le panneau.
            .disabled(info)
            .padding(.top, 32)
            // Au repos, le bas effacé : le carrousel descend au milieu de l'écran.
            .offset(y: idle ? 70 : 0)
            // Sous le carrousel, tout s'efface au repos, sans que rien ne bouge.
            VStack(spacing: 0) {
                Group {
                    if let error = player.error { playbackFailure(error) } else { buttons }
                }
                .frame(height: 70)
                progress.padding(.top, 46)
                bottom.frame(height: 80).padding(.top, 14)
            }
            .padding(.horizontal, Self.margin)
            .opacity(idle || info ? 0 : 1)
            .disabled(idle || info)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            // Comme Musique : « Infos » monte un panneau en bas, à la place des commandes ; Menu le referme.
            if info {
                // La zone sûre de tvOS ajoute déjà ses marges : mesuré sur Séjour pour tomber sur Musique.
                TrackInfo(track: track) { route in info = false; pushed = route }
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onExitCommand { info = false }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: info)
        .background { PlayerBackdrop(cover: track.cover) }
        // Les passés à gauche : le focus part quand même du morceau en cours.
        .defaultFocus($focus, .track(player.index))
        .animation(.easeInOut(duration: 0.5), value: idle)
    }

    /// Le mode platine : la platine et l'étagère, un seul objet au focus. Appuyer lit ou met en pause
    /// sur la platine, et pose sur la platine le disque qu'on regarde.
    /// Vers la droite, l'étagère reçoit le geste (`onMoveCommand`). Vers la gauche, tvOS déplacerait
    /// aussi le focus vers la barre latérale : tant qu'on regarde un disque, un garde-fou invisible
    /// à gauche prend ce focus, et le rend à l'étagère en reculant d'un disque. Sur la platine, il
    /// s'efface : la gauche ouvre la barre latérale, comme partout.
    private var deck: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 2)
                .focusable(browsing != nil || swallowsLeft)
                .focused($focus, equals: .control("deckLeft"))
            Button {
                wake()
                if let browsing, browsing > player.index, player.queue.indices.contains(browsing) {
                    picked = browsing
                    player.jump(to: browsing)
                    self.browsing = nil
                } else {
                    player.toggle()
                }
            } label: {
                VinylDeck(queue: player.queue, current: player.index, browsing: browsing, picked: picked, active: deckFocused,
                          playing: player.isPlaying && !lifting, closing: closing, quiet: info, idle: idle,
                          entrance: vinylEntrance, shelf: queue)
            }
            .buttonStyle(BareStyle())
            .focused($focus, equals: .control("deck"))
            .onMoveCommand { if $0 == .right, queue { browse(1) } }
        }
        // Le focus vient à l'étagère en arrivant, sauf s'il est sur un bouton (celui qui a changé de mode).
        .onAppear { if !onControl { focus = .control("deck") } }
        .onDisappear { vinylEntrance = false }
        .onChange(of: focus) { _, new in
            if new == .control("deckLeft") {
                browse(-1)
                focus = .control("deck")
            }
        }
        .onChange(of: player.index) { browsing = nil; picked = nil }
        .onChange(of: queue) { browsing = nil }
    }

    /// Le focus est sur un bouton du bas, pas sur une pochette ni sur l'étagère.
    private var onControl: Bool {
        guard case let .control(name) = focus else { return false }
        return name != "deck" && name != "deckLeft"
    }

    /// Le focus est sur l'étagère (ou en transit par son garde-fou).
    private var deckFocused: Bool { focus == .control("deck") || focus == .control("deckLeft") }

    /// Le morceau en cours au centre, les passés à gauche, les suivants à droite, à la même taille.
    private var carousel: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                        // Sans la file, les autres s'effacent sur place : la pochette en cours ne bouge
                        // pas, et la position dans la file reste.
                        let hidden = !queue && index != player.index
                        cell(index, track).id(index)
                            .opacity(hidden ? 0 : 1)
                            .disabled(hidden)
                            // Ici, pas dans le bouton : `@AppStorage` ne suit pas `withAnimation`.
                            .animation(.easeInOut(duration: 0.6), value: queue)
                    }
                }
                .padding(.horizontal, (1920 - Self.side) / 2)
            }
            .scrollClipDisabled()
            .scrollIndicators(.never)
            .onAppear {
                proxy.scrollTo(player.index, anchor: .center)
                // La barre de lecture prendrait le focus : il part de la pochette en cours, comme Musique.
                // Sauf s'il est déjà sur un bouton (on vient de changer de mode avec lui).
                if !onControl { focus = .track(player.index) }
            }
            .onChange(of: player.index) { _, index in withAnimation { proxy.scrollTo(index, anchor: .center) } }
        }
    }

    private func cell(_ index: Int, _ track: Track) -> some View {
        Button { index == player.index ? player.toggle() : player.jump(to: index) } label: {
            card(track, current: index == player.index)
        }
        .buttonStyle(.bubble)
        .focused($focus, equals: .track(index))
        .matchedGeometryEffect(id: index == player.index ? "current" : "track\(index)", in: art)
    }

    private func card(_ track: Track, current: Bool) -> some View {
        // Une ombre sous un disque qui tourne se recalcule à chaque trame.
        // Le disque n'est montré ici qu'à côté des paroles. Sous l'étagère du mode platine, le carrousel
        // garde ses pochettes telles quelles : sinon, en revenant aux pochettes, celle du morceau en
        // cours rejouait sa montée par le bas juste après celle de l'étagère.
        let vinyl = turntable && lyrics
        return CarouselCard(side: Self.side, shadowed: !(vinyl && current)) {
            Sleeve(cover: track.cover, side: Self.side, current: current, vinyl: vinyl, playing: player.isPlaying && !lifting)
        } caption: {
            PlaybackCaption(track: track, current: current, playing: player.isPlaying, idle: idle)
                .opacity(info ? 0 : 1)
        }
    }

    // MARK: Commandes

    /// Après les tentatives automatiques, garder la file et le choix de passer la plage.
    private func playbackFailure(_ message: String) -> some View {
        HStack(spacing: 32) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 26, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            Button { player.resume() } label: { PanelLabel("Réessayer", "arrow.clockwise") }
                .buttonStyle(RoundStyle(shape: .capsule, selected: true))
            if player.canSkipForward {
                Button { player.next() } label: { PanelLabel("Suivant", "forward.fill") }
                    .buttonStyle(RoundStyle(shape: .capsule))
            }
        }
    }

    private var repeatValue: String {
        switch player.repeatMode {
        case .off: "Désactivée"
        case .one: "Morceau en cours"
        case .all: "Toute la file"
        }
    }

    /// Aléatoire, répétition, cœur et « ••• », à droite.
    private var buttons: some View {
        HStack(spacing: 24) {
            Spacer()
            // Aléatoire et répétition ne servent qu'avec la file à l'écran : ils s'effacent en fondu,
            // à leur place (cœur et « ••• » sont calés à droite, rien ne bouge).
            Group {
                round("shuffle", "shuffle") { player.shuffleUpcoming() }
                    .accessibilityLabel("Mélanger les morceaux à venir")
                    .disabled(player.upcoming.count < 2)
                round(player.repeatMode == .one ? "repeat.1" : "repeat", "repeat", selected: player.repeatMode != .off) {
                    player.cycleRepeat()
                }
                .accessibilityLabel("Répétition")
                .accessibilityValue(repeatValue)
            }
            .opacity(queue && !lyrics ? 1 : 0)
            .disabled(!queue || lyrics)
            .animation(.easeInOut(duration: 0.6), value: queue && !lyrics)
            if let track = player.current {
                let liked = hearts.contains(track)
                round(liked ? "heart.fill" : "heart", "heart", selected: liked) {
                    Task { await hearts.toggle(track, client) }
                }
                .accessibilityLabel(liked ? "Retirer des coups de cœur" : "Ajouter aux coups de cœur")
                Menu {
                    if let route = track.albumRoute { Button("Voir l'album", systemImage: "square.stack") { pushed = route } }
                    if let route = track.artistRoute { Button("Voir l'artiste", systemImage: "music.microphone") { pushed = route } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 26, weight: .semibold)).frame(width: 70, height: 70)
                }
                .buttonStyle(RoundStyle())
                .focused($focus, equals: .control("more"))
                .accessibilityLabel("Actions du morceau")
            }
        }
    }

    private func round(_ symbol: String, _ id: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 26, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 70, height: 70)
        }
        .buttonStyle(RoundStyle(selected: selected))
        .focused($focus, equals: .control(id))
    }

    /// La barre fine sur toute la largeur, comme Musique : un trait à la tête de lecture ; au focus, la
    /// barre s’épaissit et la partie lue devient blanche. ← → avancent ou reculent de 10 s. Le
    /// temps écoulé sous le trait, le restant à droite. Tout est relu à chaque image : le trait et son
    /// chiffre glissent ensemble, sans à-coups.
    private var progress: some View {
        let focused = focus == .control("progress")
        return TimelineView(.animation(paused: !player.isPlaying)) { _ in
            let position = player.isPlaying ? player.livePosition : player.elapsed
            let fraction = PlaybackProgress.fraction(at: position, duration: player.duration)
            GeometryReader { geometry in
                let width = geometry.size.width
                let x = width * fraction
                let height: CGFloat = focused ? 14 : 8
                // Le passé collé au trait, sans arrondi : seule la barre entière est arrondie.
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(focused ? 0.3 : 0.2))
                    Rectangle().fill(focused ? Color.white : Color.brand).frame(width: x)
                }
                .frame(height: height)
                .clipShape(Capsule())
                .frame(height: 14)
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(.white).frame(width: 3, height: 18).offset(x: x - 1.5, y: -2)
                }
                .overlay(alignment: .topLeading) {
                    Text(clock(position)).fixedSize()
                        .offset(x: min(max(x - 24, 0), width - 140), y: 24)
                }
                .overlay(alignment: .topTrailing) {
                    Text("-" + clock(max(player.duration - position, 0))).offset(y: 24)
                }
                .font(.system(size: 22).monospacedDigit())
                .foregroundStyle(.white.opacity(focused ? 1 : 0.75))
            }
            .frame(height: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position de lecture")
            .accessibilityValue("\(clock(position)) sur \(clock(player.duration))")
        }
        .animation(.easeOut(duration: 0.2), value: focused)
        .focusable()
        .focused($focus, equals: .control("progress"))
        .onMoveCommand { direction in
            switch direction {
            case .left: movePlayback(by: -10)
            case .right: movePlayback(by: 10)
            default: break
            }
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .decrement: movePlayback(by: -10)
            case .increment: movePlayback(by: 10)
            @unknown default: break
            }
        }
        .onTapGesture { player.toggle() }
    }

    private func movePlayback(by seconds: Double) {
        wake()
        guard player.duration.isFinite, player.duration > 0 else { return }
        player.seek(to: player.elapsed + seconds)
    }

    /// « Infos » à gauche, lecture/pause au centre, le choix de l'affichage à droite.
    private var bottom: some View {
        ZStack {
            HStack {
                Button { info = true } label: {
                    Text("Infos").font(.system(size: 26, weight: .semibold)).padding(.horizontal, 30).frame(height: 67)
                }
                .buttonStyle(RoundStyle(shape: .capsule))
                    .focused($focus, equals: .control("info"))
                Spacer()
                HStack(spacing: 24) {
                // Le nôtre, à part, juste avant ceux de Musique : la platine à la place de la pochette.
                Button { toggleVinyl() } label: {
                    // La hauteur de la capsule à côté, l'icône à la taille des siennes.
                    Image(systemName: "opticaldisc").font(.system(size: 22, weight: .semibold)).frame(width: 68, height: 68)
                }
                .buttonStyle(RoundStyle(selected: turntable))
                .focused($focus, equals: .control("turntable"))
                .accessibilityLabel("Platine")
                .accessibilityAddTraits(turntable ? .isSelected : [])
                // Le blanc est réservé au focus de la télécommande.
                // L'un ou l'autre, ou aucun : les paroles cachent le carrousel.
                HStack(spacing: 6) {
                    segment("quote.bubble", on: lyrics, "Paroles") { withAnimation(.smooth(duration: 0.6)) { lyrics.toggle(); if lyrics { queue = false } } }
                    segment("list.bullet", on: queue && !lyrics, "File d'attente") {
                        withAnimation(.smooth(duration: 0.6)) { queue = !(queue && !lyrics); if queue { lyrics = false } }
                    }
                }
                .padding(6)
                .background(Capsule().fill(.white.opacity(0.12)))
                .focusSection()
                }
            }
            // Plus grand que les autres ronds : c'est le geste principal.
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 34, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 88, height: 88)
            }
            .buttonStyle(RoundStyle())
            .focused($focus, equals: .control("toggle"))
            .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
        }
    }

    private func segment(_ symbol: String, on: Bool, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).frame(width: 56, height: 56)
        }
        .buttonStyle(RoundStyle(resting: false, selected: on))
        .focused($focus, equals: .control(label))
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Au focus, le blanc et le noir de tvOS passent devant la couleur de la commande.
struct RoundStyle: ButtonStyle {
    enum Shape { case circle, capsule }
    var shape = Shape.circle
    /// Le rond translucide au repos ; sans lui, rien qu'au focus (les choix d'un sélecteur).
    var resting = true
    /// Les options activées restent en vert pastel hors focus.
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = selected ? Color.echoButton : resting ? .white.opacity(0.18) : .clear
        return Body(label: configuration.label, pressed: configuration.isPressed, shape: shape,
                    ink: selected ? .brandContent : .white, background: fill)
    }

    private struct Body<Label: View>: View {
        let label: Label
        let pressed: Bool
        let shape: Shape
        let ink: Color
        let background: Color
        @Environment(\.isFocused) private var focused

        var body: some View {
            label
                .foregroundStyle(focused ? Color.black : ink)
                .background {
                    let fill = focused ? Color.white : background
                    if shape == .circle { Circle().fill(fill) } else { Capsule().fill(fill) }
                }
                .scaleEffect(pressed ? 0.95 : focused ? 1.1 : 1)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 16, y: 8)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Même hiérarchie sous la pochette du carrousel et sous la platine.
struct PlaybackCaption: View {
    let track: Track
    let current: Bool
    let playing: Bool
    let idle: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                if current {
                    Equalizer(playing: playing)
                        .frame(width: 26, height: 22)
                }
                Text(track.title).font(.system(size: 28, weight: .semibold)).oneLine()
            }
            Text(current && idle ? "\(track.artist) — \(track.album)" : track.artist)
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.74))
                .oneLine()
        }
    }
}

/// L'égaliseur de Musique devant le morceau en cours : des barres qui montent et descendent au
/// hasard pendant la lecture, au repos à l'arrêt.
private struct Equalizer: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.22, paused: !playing || reduceMotion)) { context in
            let tick = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate / 0.22)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0 ..< 4, id: \.self) { bar in
                    // Un pseudo-hasard stable par barre et par instant : pas de saut à chaque redessin.
                    let level = playing ? 0.25 + 0.75 * Double((tick &* 7919 &+ bar &* 104_729) % 97) / 96 : 0.25
                    Capsule().frame(width: 4).frame(height: 22 * level)
                }
            }
            .frame(height: 22, alignment: .bottom)
            .foregroundStyle(Color.echoGradient)
            .animation(.easeInOut(duration: 0.22), value: tick)
        }
    }
}

/// Avec les paroles, la pochette du morceau en cours peut laisser place au vinyle.
private struct Sleeve: View {
    let cover: String?
    let side: CGFloat
    let current: Bool
    /// Le mode platine.
    let vinyl: Bool
    let playing: Bool

    private var onPlatter: Bool { current && vinyl }

    var body: some View {
        ZStack {
            if onPlatter {
                Turntable(cover: cover, isPlaying: playing)
                    .frame(width: side * 0.96, height: side * 0.96)
            }
            Cover(path: cover, size: side, radius: 12)
                // En fondu sur place : elle ne monte ni ne descend.
                .opacity(onPlatter ? 0 : 1)
        }
        .frame(width: side, height: side)
        .animation(.easeInOut(duration: 0.5), value: vinyl)
    }
}

/// Une case du carrousel : son visuel, qui grandit au focus, et sa légende dessous.
private struct CarouselCard<Art: View, Caption: View>: View {
    let side: CGFloat
    /// La place prise dans la rangée (l'étagère du mode platine la resserre ou l'élargit).
    var width: CGFloat? = nil
    var shadowed = true
    @ViewBuilder let art: Art
    @ViewBuilder let caption: Caption
    @Environment(\.isFocused) private var focused

    var body: some View {
        // La pochette agrandie au focus (6 %) déborde de 3 % en bas : la légende s'écarte d'autant.
        VStack(spacing: focused ? 22 + side * 0.03 : 22) {
            art
                .frame(width: width ?? side, height: side)
                .shadow(color: .black.opacity(!shadowed ? 0 : focused ? 0.55 : 0.3), radius: focused ? 30 : 14, y: focused ? 20 : 8)
                .scaleEffect(focused ? 1.06 : 1)
            caption.frame(width: width ?? side)
        }
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

/// Le panneau « Infos » de Musique, en bas de l'écran : la pochette, le titre, « artiste – album »,
/// la durée, et à droite « Voir l'album » / « Voir l'artiste » (mesuré sur sa capture).
private struct TrackInfo: View {
    let track: Track
    let open: (Route) -> Void

    var body: some View {
        TVPanel(cover: track.cover, title: track.title, subtitle: "\(track.artist) – \(track.album)",
                detail: track.duration.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)) }) {
            if let route = track.albumRoute {
                Button { open(route) } label: { PanelLabel("Voir l'album", "music.note.square.stack") }.panelButton(first: true)
            }
            if let route = track.artistRoute {
                Button { open(route) } label: { PanelLabel("Voir l'artiste", "music.microphone") }.panelButton()
            }
        }
    }
}

/// Le panneau du bas de Musique (« Infos ») : une pochette, trois lignes, des actions à droite. Il
/// sert aussi à demander un morceau qu'on n'a pas.
struct TVPanel<Actions: View>: View {
    let cover: String?
    let title: String
    let subtitle: String
    let detail: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 40) {
            Cover(path: cover, size: 200, radius: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 31, weight: .semibold)).oneLine()
                Text(subtitle).font(.system(size: 27)).foregroundStyle(.secondary).oneLine()
                if let detail { Text(detail).font(.system(size: 25)).padding(.top, 10) }
            }
            Spacer(minLength: 40)
            VStack(spacing: 12) { actions }.focusSection()
        }
        .padding(22)
        .padding(.trailing, 24)
        .frame(height: 246)
        .background(RoundedRectangle(cornerRadius: 40).fill(Color.base200.opacity(0.94)))
    }
}

/// Une action du panneau : une capsule, l'icône et le texte.
struct PanelLabel: View {
    let title: String
    let symbol: String

    init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 16) { Image(systemName: symbol); Text(title) }
            .font(.system(size: 27, weight: .medium))
            .frame(width: 360, height: 72)
    }
}

extension View {
    /// Le style des actions du panneau ; `first` prend le focus à l'ouverture.
    func panelButton(first: Bool = false) -> some View { modifier(PanelButton(first: first)) }
}

private struct PanelButton: ViewModifier {
    let first: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .buttonStyle(RoundStyle(shape: .capsule))
            .focused($focused)
            .onAppear { if first { focused = true } }
    }
}

/// Le cœur d'À l'écoute : la playlist « Coups de cœur » de DroppedNeedle, créée au premier cœur.
@Observable
private final class Hearts {
    private static let name = "Coups de cœur"
    private var playlist: String?
    private var saving = false
    /// L'identifiant du morceau, et celui de sa ligne dans la playlist (pour l'en retirer).
    private var entries: [String: String] = [:]

    func contains(_ track: Track) -> Bool { entries[track.id] != nil }

    func load(_ client: DroppedNeedle) async {
        guard let found = try? await client.playlists().playlists.first(where: { $0.name == Self.name && $0.isOwner != false }),
              let detail = try? await client.playlist(found.id), client.cache.isValid, !Task.isCancelled else { return }
        playlist = found.id
        entries = Dictionary(detail.tracks.compactMap { entry in entry.trackSourceId.map { ($0, entry.id) } }, uniquingKeysWith: { first, _ in first })
    }

    func toggle(_ track: Track, _ client: DroppedNeedle) async {
        guard !saving, client.cache.isValid else { return }
        saving = true
        defer { saving = false }
        do {
            if let entry = entries[track.id], let playlist {
                try await client.removeTrack(entry, from: playlist)
                guard client.cache.isValid, !Task.isCancelled else { return }
                entries[track.id] = nil
                NavigationSummary.shared.playlistsChanged()
                return
            }
            if playlist == nil {
                let created = try await client.createPlaylist(Self.name)
                guard client.cache.isValid, !Task.isCancelled else { return }
                playlist = created.id
                NavigationSummary.shared.playlistsChanged()
            }
            guard let playlist else { return }
            try await client.add([track], to: playlist)
            guard client.cache.isValid, !Task.isCancelled else { return }
            NavigationSummary.shared.playlistsChanged()
            // L'identifiant de la ligne, pour pouvoir la retirer.
            await load(client)
        } catch {
            // Le serveur peut avoir appliqué le changement avant la panne.
            if client.cache.isValid, !Task.isCancelled { await load(client) }
        }
    }
}

// MARK: Grilles

/// Une case de `TVGrid` : la pochette, son titre et une ligne dessous. Elle grandit et prend une
/// ombre quand sa case a le focus, comme les vignettes de Coulisse (`FocusLiftStyle`).
struct TVGridCell<Artwork: View>: View {
    let title: String
    let subtitle: String?
    let focused: Bool
    @ViewBuilder let artwork: Artwork

    /// Cinq pochettes par ligne à côté de la liste des tris.
    static var side: CGFloat { 230 }
    /// La place du soulèvement au focus, autour de la pochette.
    static var lift: CGFloat { 18 }
    static var size: CGSize { CGSize(width: side, height: side + lift * 2 + 8 + 80) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            artwork
                .frame(width: Self.side, height: Self.side)
                .clipShape(.rect(cornerRadius: 12))
                .focusLift(focused: focused)
                .padding(.vertical, Self.lift)
            Text(title).font(.system(size: 24, weight: .medium)).lineLimit(1)
            if let subtitle { Text(subtitle).font(.system(size: 21)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: Self.side, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// La grille en cours de chargement : des pochettes vides à la place des vraies, pas un sablier.
struct TVGridSkeleton: View {
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: TVGridCell<EmptyView>.side), spacing: 40, alignment: .leading)],
                      alignment: .leading, spacing: 40) {
                ForEach(0 ..< 15, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 12) {
                        RoundedRectangle(cornerRadius: 12).fill(Color.base300)
                            .frame(width: TVGridCell<EmptyView>.side, height: TVGridCell<EmptyView>.side)
                        Capsule().fill(Color.base300).frame(width: 170, height: 20)
                        Capsule().fill(Color.base300).frame(width: 110, height: 16)
                    }
                    .skeletonPulse()
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, TVGridCell<EmptyView>.lift + 40)
        }
        .scrollDisabled(true)
        .allowsHitTesting(false)
    }
}
