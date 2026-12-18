import SwiftUI

/// À l'écoute en mode platine, comme chez soi : la platine à gauche, et à droite l'étagère où l'on
/// cherche le prochain disque. Les pochettes y sont rangées serrées, tournées vers la platine ;
/// celle qu'on regarde vient de face, et son disque sort un peu par la gauche une fois qu'on s'y
/// arrête. Seuls les morceaux à venir sont sur l'étagère.
///
/// Un seul objet prend le focus et gère gauche / droite lui-même (`browsing`, tenu par la page) :
/// rien n'est mis en page ni ne change de taille, chaque pochette a une pose calculée. C'est ce qui
/// rend le parcours net : pas de disque sauté, pas de rangée qui se décale sous le focus.
struct VinylDeck: View {
    let queue: [Track]
    let current: Int
    /// Le disque qu'on regarde sur l'étagère ; nil : la platine.
    let browsing: Int?
    /// Validé à la télécommande, indépendamment du dernier disque regardé.
    let picked: Int?
    /// Le focus est sur la platine ou l'étagère.
    let active: Bool
    let playing: Bool
    /// On repasse aux pochettes : la pochette remonte sur le disque.
    let closing: Bool
    /// Sans légendes (pendant « Infos »).
    let quiet: Bool
    let idle: Bool
    /// On arrive du carrousel par le bouton de mode : la pochette glisse jusqu'à la platine. Sinon
    /// (on ouvre la page), la platine est déjà en place, sans mise en scène.
    var entrance = true
    /// Quand la file est masquée, l'étagère sort par la droite et la platine se recentre.
    var shelf = true

    /// La pochette du morceau en cours, posée sur la platine à l'arrivée puis descendue.
    @State private var sleeved = true
    /// La platine est à sa place, à gauche, l'étagère sortie. Faux à l'arrivée et au départ : la
    /// pochette est au centre, là où le carrousel la montre, pour passer de l'un à l'autre sans saut.
    @State private var docked = false
    /// Le disque qu'on vient de choisir : sa pochette part de l'étagère vers la platine.
    @State private var flying = false
    /// La pochette monte et descend (changement de mode) au lieu de s'effacer sur place.
    @State private var drops = true
    @State private var captioned: Int?
    @State private var revealed: Int?

    static let side: CGFloat = 520
    private static let platter: CGFloat = 560
    private static let platterCenter = CGPoint(x: 356, y: 292)
    /// La pochette en cours dans le carrousel : au milieu, en haut du cadre.
    private static let carouselCenter = CGPoint(x: 960, y: 260)
    /// Le centre de la pochette qu'on regarde.
    private static let openX: CGFloat = 1290
    private static let motion = Animation.spring(response: 0.32, dampingFraction: 0.9)
    /// La pochette pivote plus vite qu'elle ne glisse : celle qu'on quitte se remet de côté tout de
    /// suite, et en feuilletant vite il n'y a jamais deux pochettes de face l'une sur l'autre.
    private static let turn = Animation.spring(response: 0.2, dampingFraction: 0.95)

    private var looking: Int? {
        guard active, shelf, !closing, let browsing, browsing > current, queue.indices.contains(browsing) else { return nil }
        return browsing
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            platterView
            // L'étagère sort de la droite avec la platine, et y repart.
            ForEach(shown, id: \.self) { index in sleeve(index) }
                .offset(x: docked && shelf ? 0 : 260)
                .opacity(docked && shelf ? 1 : 0)
                // L'étagère s'efface avant que la platine ne passe au centre, et ne revient
                // qu'une fois la platine repartie à gauche.
                .animation(shelf ? .easeOut(duration: 0.35).delay(0.3) : .easeIn(duration: 0.18), value: shelf)
            captions
        }
        .frame(width: 1920, height: 630, alignment: .topLeading)
        .animation(Self.motion, value: looking)
        .animation(Self.motion, value: current)
        .animation(.easeInOut(duration: 0.45), value: shelf)
        .task(id: looking) {
            // La pochette qu'on quitte emporte son disque. Une nouvelle direction
            // annule immédiatement l'attente de la légende et de la sortie du disque.
            withAnimation(.easeOut(duration: 0.12)) { revealed = nil }
            captioned = nil
            guard let looking else { return }
            do {
                try await Task.sleep(for: .milliseconds(140))
                captioned = looking
                try await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeOut(duration: 0.3)) { revealed = looking }
            } catch { return }
        }
        // Des pochettes au vinyle : la pochette glisse du centre à la platine, puis descend et
        // découvre le disque. Au retour, l'inverse : elle remonte sur le disque, puis revient au centre.
        .onAppear {
            guard entrance else {
                docked = true
                sleeved = false
                return
            }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { docked = true }
            withAnimation(.easeInOut(duration: 0.4).delay(0.3)) { sleeved = false }
        }
        // Seule la validation d'un disque fait voler sa pochette jusqu'à la platine.
        .onChange(of: current) { _, new in
            guard docked, !closing, picked == new else { return }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                drops = false
                sleeved = true
                flying = true
            }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { flying = false }
            withAnimation(.easeInOut(duration: 0.35).delay(0.4)) { sleeved = false }
        }
        .onChange(of: closing) { _, closing in
            guard closing else { return }
            // Invisible à cet instant : on la place en bas, d'où elle remonte.
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { drops = true }
            withAnimation(.easeInOut(duration: 0.4)) { sleeved = true }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.9).delay(0.3)) { docked = false }
        }
    }

    // MARK: Platine

    /// Où est la platine : à gauche avec son étagère ; au milieu de l'écran sans elle (la file
    /// éteinte) ; et à la place de la pochette du carrousel le temps de changer de mode.
    private var platterHome: CGPoint {
        guard docked else { return Self.carouselCenter }
        return shelf ? Self.platterCenter : CGPoint(x: 960, y: Self.platterCenter.y)
    }

    @ViewBuilder private var platterView: some View {
        let cover = queue.indices.contains(current) ? queue[current].cover : nil
        let home = platterHome
        ZStack {
            Turntable(cover: cover, isPlaying: playing && !sleeved)
                .frame(width: Self.platter, height: Self.platter)
                // Sous sa pochette, le disque se fait plus petit qu'elle : rien ne dépasse.
                .scaleEffect(sleeved ? 0.88 : 1)
            // Le focus sur la platine : un liseré, pas d'ombre (elle se recalculerait à chaque tour).
            Circle().strokeBorder(.white.opacity(active && looking == nil && !sleeved ? 0.55 : 0), lineWidth: 4)
                .frame(width: Self.platter + 18, height: Self.platter + 18)
                .animation(.easeOut(duration: 0.15), value: active && looking == nil)
        }
        .position(home)
        Cover(path: cover, size: Self.side, radius: 12)
            // En changeant de mode, elle descend pour découvrir le disque et remonte du bas pour le
            // reprendre. Pour un disque choisi sur l'étagère, elle s'efface sur place.
            .offset(y: sleeved || !drops ? 0 : 200)
            .opacity(sleeved ? 1 : 0)
            .position(flying ? CGPoint(x: Self.openX, y: Self.side / 2) : home)
            .zIndex(600)
    }

    // MARK: Étagère

    /// L'étagère ne tient que les morceaux à venir : la platine est à gauche du premier, on y
    /// revient d'un trait sans repasser par ce qui a déjà été joué.
    private func rank(_ index: Int) -> Int { index - current - 1 }

    /// Garder les mêmes pochettes à l'aller et au retour. Les 25 premières couvrent
    /// la rangée au repos jusqu'au-delà du bord droit, même pendant le premier pas.
    private var shown: [Int] {
        let first = queue.indices.dropFirst(current + 1).prefix(25)
        guard let browsing else { return Array(first) }
        // Plus loin dans la file, ajouter seulement les voisines de la pochette ouverte.
        let start = max(first.endIndex, browsing - 6)
        let end = min(queue.endIndex, browsing + 9)
        guard start < end else { return Array(first) }
        return Array(first) + Array(start ..< end)
    }

    private struct Pose {
        var x: CGFloat
        var angle = 0.0
        var scale: CGFloat = 1
        var dim = 0.0
    }

    /// La largeur à l'écran d'une pochette rangée, tournée de `angle`.
    private static func width(_ angle: Double) -> CGFloat { side * 0.88 * cos(angle * .pi / 180) }

    /// Où est une pochette : de face si on la regarde ; sinon rangée à gauche ou à droite de celle
    /// qu'on regarde ; sans regard, toutes rangées à droite de la platine. `near` est son bord proche,
    /// à droite : la pochette regarde la platine, son côté gauche s'éloigne.
    private func pose(_ index: Int) -> Pose {
        func shelved(near: CGFloat, angle: Double, dim: Double) -> Pose {
            Pose(x: near - Self.width(angle) / 2, angle: -angle, scale: 0.88, dim: min(dim, 0.7))
        }
        guard let looking else {
            let ahead = rank(index)
            return shelved(near: 1010 + CGFloat(ahead) * 46, angle: 62, dim: 0.08 + 0.03 * Double(ahead))
        }
        let step = rank(index) - rank(looking)
        if step == 0 { return Pose(x: Self.openX) }
        if step < 0 {
            // À gauche de celle qu'on regarde : trois tranches serrées contre la platine.
            let n = -step
            // La quatrième pivote jusqu'à être vue par la tranche, au bord gauche
            // de la pile. Ni transparence entre deux visuels ni passage sous le bras.
            if n > 3 { return shelved(near: 665, angle: 90, dim: 0.7) }
            return shelved(near: 845 - CGFloat(n - 1) * 30, angle: 74, dim: 0.3 + 0.12 * Double(n - 1))
        }
        let near = Self.openX + Self.side / 2 + 30 + Self.width(68) + CGFloat(step - 1) * 46
        return shelved(near: near, angle: 68, dim: 0.2 + 0.06 * Double(step - 1))
    }

    private func sleeve(_ index: Int) -> some View {
        let pose = pose(index)
        return Cover(path: queue[index].cover, size: Self.side, radius: 10)
            // Un voile, pas un filtre : rien à recalculer pendant le mouvement.
            .overlay {
                let edge = RoundedRectangle(cornerRadius: 10)
                edge.fill(.black.opacity(pose.dim))
                // Une tranche éclairée sépare aussi deux pochettes du même album.
                edge.strokeBorder(.white.opacity(0.25), lineWidth: 2)
            }
            .background {
                // Même rotation et même profondeur que sa pochette, même à la sortie.
                // L'étiquette reste entièrement cachée dans la pochette.
                if revealed == index {
                    VinylSurface()
                        .frame(width: Self.side * 0.92, height: Self.side * 0.92)
                        .offset(x: -150)
                        .transition(.offset(x: 150))
                }
            }
            .animation(Self.turn) { content in
                content
                    .scaleEffect(pose.scale)
                    .rotation3DEffect(.degrees(pose.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
            }
            .position(x: pose.x, y: Self.side / 2)
            // La profondeur vient du rang, pas de la pose : sur toute l'étagère, une pochette est
            // devant celles qui la suivent (elles regardent la platine, la plus à gauche est la plus
            // proche de nous). Comme les pochettes ne se doublent jamais, cet ordre ne change jamais :
            // aucune ne passe « à travers » une autre pendant un mouvement. Avant, la profondeur
            // changeait d'un coup avec la pose, pendant que les pochettes se chevauchaient encore.
            .zIndex(-Double(rank(index)))
            // Une pochette qui quitte l'étagère (elle part sur la platine) disparaît d'un coup.
            .transition(.identity)
    }

    // MARK: Légendes

    /// Le nom de l'album, au-dessus de ce qui a le focus : la platine, ou la pochette qu'on regarde.
    private func albumLabel(_ track: Track) -> some View {
        Text(track.album).font(.system(size: 26)).foregroundStyle(.secondary).oneLine()
            .frame(width: Self.side + 80)
    }

    private var captions: some View {
        ZStack(alignment: .topLeading) {
            if queue.indices.contains(current) {
                albumLabel(queue[current])
                    .position(docked ? CGPoint(x: platterHome.x, y: platterHome.y - Self.platter / 2 - 50)
                              : CGPoint(x: Self.carouselCenter.x, y: -48))
                    .opacity(looking == nil ? 1 : 0)
            }
            if let looking, captioned == looking {
                albumLabel(queue[looking])
                    .position(x: Self.openX, y: -34)
                    .id("album\(looking)")
                    .transition(.identity)
                    .animation(nil, value: looking)
            }
            if queue.indices.contains(current) {
                PlaybackCaption(track: queue[current], current: true, playing: playing, idle: idle)
                    .frame(width: Self.side)
                    .position(docked ? CGPoint(x: platterHome.x, y: platterHome.y + Self.platter / 2 + 54)
                              : CGPoint(x: Self.carouselCenter.x, y: Self.side + 57))
            }
            if let looking, captioned == looking {
                // Le titre change d'un coup : en fondu, deux titres se lisaient l'un sur l'autre.
                PlaybackCaption(track: queue[looking], current: false, playing: playing, idle: idle)
                    .frame(width: Self.side)
                    .position(x: Self.openX, y: Self.side + 54)
                    .id(looking)
                    .transition(.identity)
                    .animation(nil, value: looking)
            }
        }
        .opacity(quiet ? 0 : 1)
    }
}

/// Un bouton sans habillage : son contenu dessine lui-même le focus.
struct BareStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
