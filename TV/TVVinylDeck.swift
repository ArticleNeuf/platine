import SwiftUI

/// À l'écoute en mode platine, comme chez soi : la platine à gauche, et à droite l'étagère où l'on
/// cherche le prochain disque. Les pochettes y sont rangées serrées, tournées vers la platine ;
/// celle qu'on regarde vient de face, et son disque sort un peu par la gauche une fois qu'on s'y
/// arrête. Les morceaux déjà passés sont rangés avant les suivants : on y remonte vers la gauche.
///
/// Un seul objet prend le focus et gère gauche / droite lui-même (`browsing`, tenu par la page) :
/// rien n'est mis en page ni ne change de taille, chaque pochette a une pose calculée. C'est ce qui
/// rend le parcours net : pas de disque sauté, pas de rangée qui se décale sous le focus.
struct VinylDeck: View {
    let queue: [Track]
    let current: Int
    /// Le disque qu'on regarde sur l'étagère ; nil : la platine.
    let browsing: Int?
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
    /// La file à l'écran. Éteinte, l'étagère sort par la droite ; la platine ne bouge pas.
    var shelf = true

    /// La pochette du morceau en cours, posée sur la platine à l'arrivée puis descendue.
    @State private var sleeved = true
    /// La platine est à sa place, à gauche, l'étagère sortie. Faux à l'arrivée et au départ : la
    /// pochette est au centre, là où le carrousel la montre, pour passer de l'un à l'autre sans saut.
    @State private var docked = false
    /// Le disque qu'on vient de choisir : sa pochette part de l'étagère vers la platine.
    @State private var flying = false
    @State private var lastLooked: Int?
    /// La pochette monte et descend (changement de mode) au lieu de s'effacer sur place.
    @State private var drops = true
    /// On s'est arrêté sur un disque : il sort de sa pochette.
    @State private var settled = false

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

    private var looking: Int? { active ? browsing : nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            platterView
            // L'étagère sort de la droite avec la platine, et y repart.
            Group {
                ForEach(shown, id: \.self) { index in sleeve(index) }
                disc
            }
            .offset(x: docked && shelf ? 0 : 260)
            .opacity(docked && shelf ? 1 : 0)
            // L'étagère s'efface avant que la platine ne passe au centre, et ne revient qu'une fois
            // la platine repartie à gauche : elles ne se croisent pas.
            .animation(shelf ? .easeOut(duration: 0.35).delay(0.3) : .easeIn(duration: 0.18), value: shelf)
            captions
        }
        .frame(width: 1920, height: 630, alignment: .topLeading)
        .animation(Self.motion, value: looking)
        .animation(Self.motion, value: current)
        .animation(.easeInOut(duration: 0.45), value: shelf)
        .task(id: looking) {
            settled = false
            try? await Task.sleep(for: .seconds(0.32))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { settled = true } }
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
        .onChange(of: browsing) { _, new in if let new { lastLooked = new } }
        // Un disque choisi : sa pochette va de l'étagère à la platine, puis descend et le découvre.
        // Un morceau qui passe tout seul : la pochette se pose sur la platine et descend.
        .onChange(of: current) { _, new in
            guard docked, !closing else { return }
            // Un morceau qui passe tout seul : le disque change, sans pochette qui vient se poser.
            guard lastLooked == new else { return }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                drops = false
                sleeved = true
                flying = true
            }
            lastLooked = nil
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
            Turntable(cover: cover, isPlaying: playing && !sleeved, showsArm: true, glass: false)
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

    /// Seulement ce qui peut se voir : une douzaine de pochettes autour de ce qu'on regarde.
    private var shown: [Int] {
        // Assez pour que le rang file hors de l'écran, à droite : une étagère sans fin.
        let center = looking.map(rank) ?? 10
        return queue.indices.filter { $0 > current && abs(rank($0) - center) <= 14 }
    }

    private struct Pose {
        var x: CGFloat
        var angle = 0.0
        var scale: CGFloat = 1
        var z = 0.0
        var dim = 0.0
        var opacity = 1.0
    }

    /// La largeur à l'écran d'une pochette rangée, tournée de `angle`.
    private static func width(_ angle: Double) -> CGFloat { side * 0.88 * cos(angle * .pi / 180) }

    /// Où est une pochette : de face si on la regarde ; sinon rangée à gauche ou à droite de celle
    /// qu'on regarde ; sans regard, toutes rangées à droite de la platine. `near` est son bord proche,
    /// à droite : la pochette regarde la platine, son côté gauche s'éloigne.
    private func pose(_ index: Int) -> Pose {
        func shelved(near: CGFloat, angle: Double, z: Double, dim: Double, opacity: Double = 1) -> Pose {
            Pose(x: near - Self.width(angle) / 2, angle: -angle, scale: 0.88, z: z, dim: min(dim, 0.7), opacity: opacity)
        }
        guard let looking else {
            // Rien de regardé : les suivants rangés, les passés glissés derrière le premier.
            let ahead = rank(index)
            return shelved(near: 1010 + CGFloat(ahead) * 46, angle: 62, z: 100 - Double(ahead), dim: 0.08 + 0.03 * Double(ahead))
        }
        let step = rank(index) - rank(looking)
        if step == 0 { return Pose(x: Self.openX, z: 500) }
        if step < 0 {
            // À gauche de celle qu'on regarde : trois tranches serrées contre la platine.
            let n = -step
            // Au-delà de la troisième, elles s'effacent sur place : aucune ne glisse derrière la platine.
            return shelved(near: 845 - CGFloat(min(n, 3) - 1) * 30, angle: 74, z: 0,
                           dim: 0.3 + 0.12 * Double(n - 1), opacity: n <= 3 ? 1 : 0)
        }
        let near = Self.openX + Self.side / 2 + 30 + Self.width(68) + CGFloat(step - 1) * 46
        return shelved(near: near, angle: 68, z: 100 - Double(step), dim: 0.2 + 0.06 * Double(step - 1))
    }

    private func sleeve(_ index: Int) -> some View {
        let pose = pose(index)
        return Cover(path: queue[index].cover, size: Self.side, radius: 10)
            // Un voile, pas un filtre : rien à recalculer pendant le mouvement.
            .overlay { Color.black.opacity(pose.dim).clipShape(.rect(cornerRadius: 10)) }
            .animation(Self.turn) { content in
                content
                    .scaleEffect(pose.scale)
                    .rotation3DEffect(.degrees(pose.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
            }
            .opacity(pose.opacity)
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

    /// Le disque de la pochette qu'on regarde : caché derrière elle, il sort par la gauche quand on s'arrête.
    @ViewBuilder private var disc: some View {
        if let looking, queue.indices.contains(looking) {
            Disc(cover: queue[looking].cover)
                .frame(width: Self.side * 0.92, height: Self.side * 0.92)
                .position(x: Self.openX - (settled ? 150 : 0), y: Self.side / 2)
                .opacity(settled ? 1 : 0)
                // Juste derrière sa pochette.
                .zIndex(-Double(rank(looking)) - 0.5)
                .id(looking)
                .transition(.identity)
        }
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
            if let looking, queue.indices.contains(looking) {
                albumLabel(queue[looking])
                    .position(x: Self.openX, y: -34)
                    .id("album\(looking)")
                    .transition(.identity)
                    .animation(nil, value: looking)
            }
            if queue.indices.contains(current) {
                caption(queue[current], playing: true)
                    .position(docked ? CGPoint(x: platterHome.x, y: platterHome.y + Self.platter / 2 + 54)
                              : CGPoint(x: Self.carouselCenter.x, y: Self.side + 57))
            }
            if let looking, queue.indices.contains(looking) {
                // Le titre change d'un coup : en fondu, deux titres se lisaient l'un sur l'autre.
                caption(queue[looking], playing: false)
                    .position(x: Self.openX, y: Self.side + 54)
                    .id(looking)
                    .transition(.identity)
                    .animation(nil, value: looking)
            }
        }
        .opacity(quiet ? 0 : 1)
    }

    private func caption(_ track: Track, playing current: Bool) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if current { Equalizer(playing: playing).frame(width: 26, height: 22) }
                Text(track.title).oneLine()
            }
            .font(.system(size: 26, weight: .medium))
            Text(current && idle ? "\(track.artist) — \(track.album)" : track.artist)
                .font(.system(size: 26)).foregroundStyle(.secondary).oneLine()
        }
        .frame(width: Self.side)
    }
}

/// Un disque simple, sans verre ni bras : celui qu'on aperçoit hors de sa pochette.
struct Disc: View {
    let cover: String?

    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size.width
            ZStack {
                Circle().fill(LinearGradient(colors: [.base300, .base100], startPoint: .topLeading, endPoint: .bottomTrailing))
                ForEach([0.1, 0.2, 0.3], id: \.self) { inset in
                    Circle().strokeBorder(Color.echoSecondary.opacity(0.14), lineWidth: 1).padding(side * inset)
                }
                if let cover {
                    Cover(path: cover, size: side * 0.33, radius: side * 0.165)
                } else {
                    Circle().fill(Color.echoGradient).frame(width: side * 0.33)
                        .overlay(Circle().fill(Color.brandContent).frame(width: side * 0.03))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Un bouton sans habillage : son contenu dessine lui-même le focus.
struct BareStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
