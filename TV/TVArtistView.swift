import SwiftUI

/// Un artiste sur Apple TV, comme dans Musique (mesuré sur ses captures, en points d'un écran
/// 1920 × 1080) : sa photo en plein écran, la lecture et son nom en bas à gauche, le cœur pour le
/// suivre à droite ; dessous, la dernière sortie et le classement des morceaux, ses albums
/// indispensables, ses albums, ses singles et EP, sa playlist, « À propos » et les artistes
/// similaires. En descendant, la photo se floute derrière la page.
/// Un morceau qu'on a se lit ; un morceau qu'on n'a pas ouvre le panneau du bas pour le demander.
struct TVArtistView: View {
    let artist: ArtistRef

    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var details = ArtistDetails()
    private var info: Artist? { details.info }
    private var discography: Discography? { details.discography }
    private var topSongs: [TopSong]? { details.topSongs }
    private var followed: Bool { details.followed }
    private var topAlbums: [TopAlbum] { details.topAlbums }
    private var similar: [SimilarArtist] { details.similar ?? [] }
    private var bio: String? { details.bio ?? nil }
    private var owned: [Track]? { details.tracks }
    private var ownedKeys: Set<String> { details.ownedKeys }
    @State private var scrolled = false
    @State private var blurred: UIImage?
    @State private var asking: PanelRequest?
    @State private var readsBio = false
    @State private var confirmsDiscography = false
    /// La réponse du serveur à « Télécharger la discographie ».
    @State private var discographySent: String?

    private static let margin: CGFloat = 80
    private static let gap: CGFloat = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // La photo occupe l'écran : le nom arrive en bas, les cartes juste dessous.
                Color.clear.frame(height: 540)
                header
                VStack(alignment: .leading, spacing: 56) {
                    firstRow
                    if let discography {
                        essentials(discography)
                        releases("Albums", discography.albums)
                        releases("Singles et EP", discography.singles + discography.eps)
                    } else {
                        skeletonShelf("Albums indispensables", side: 560)
                        skeletonShelf("Albums", side: 320)
                    }
                    playlist
                    about
                    similarArtists
                }
                .padding(.bottom, 80)
            }
        }
        .scrollClipDisabled()
        .defaultScrollAnchor(DebugScreen.anchor)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 120 } action: { _, new in scrolled = new }
        .background { backdrop }
        .ignoresSafeArea()
        .requestPanel($asking)
        .confirmationDialog("Télécharger la discographie ?", isPresented: $confirmsDiscography, titleVisibility: .visible) {
            Button("Demander \(missingReleases.count) disque\(missingReleases.count > 1 ? "s" : "")") { requestDiscography() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les albums et EP de \(artist.name) qui ne sont pas encore dans tes bacs.")
        }
        .fullScreenCover(isPresented: $readsBio) { BioView(name: artist.name, text: bio ?? "") }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: artist.id) {
            #if DEBUG
            if DebugScreen.slow { try? await Task.sleep(for: .seconds(30)) }
            #endif
            guard !Task.isCancelled else { return }
            let model = ArtistDetails()
            details = model
            await model.load(artist, using: client, includeConcerts: false)
        }
    }

    // MARK: En-tête

    private var image: String? { info?.fanartUrl ?? info?.thumbUrl ?? info?.image ?? DroppedNeedle.artistImage(artist.id) }

    /// La photo fixe derrière toute la page ; floutée et assombrie dès qu'on descend.
    private var backdrop: some View {
        ZStack {
            Color.base100
            Cover(path: image, size: nil, radius: 0, fills: true)
            // Floutée une fois pour toutes, en petit, et passée en fondu : rien à recalculer en défilant.
            ZStack {
                if let blurred { Image(uiImage: blurred).resizable().scaledToFill() }
                Color.black.opacity(0.35)
            }
            .opacity(scrolled ? 1 : 0)
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.5), value: scrolled)
        .ignoresSafeArea()
        .task(id: image) {
            if let image { blurred = await Cover.blurred(image, client: client) }
        }
    }

    private var header: some View {
        HStack(spacing: 28) {
            Button { playAll() } label: {
                Image(systemName: "play.fill").font(.system(size: 30, weight: .semibold)).frame(width: 76, height: 76)
            }
            .buttonStyle(RoundStyle(selected: true))
            .disabled(owned?.isEmpty ?? true)
            .accessibilityLabel("Lecture")
            Text(artist.name).font(.system(size: 80, weight: .bold)).oneLine()
            Spacer()
            // « Download discography » du site : ce qui manque de ses albums et EP, en une fois.
            if !missingReleases.isEmpty || discographySent != nil {
                Button { confirmsDiscography = true } label: {
                    Label(discographySent ?? "Télécharger la discographie", systemImage: discographySent == nil ? "arrow.down" : "checkmark")
                        .font(.system(size: 26, weight: .semibold))
                        .padding(.horizontal, 30).frame(height: 70)
                }
                .buttonStyle(RoundStyle(shape: .capsule))
                .disabled(discographySent != nil)
            }
            // Le cœur suit l'artiste : pas de « ••• », pas de libellé.
            Button { toggleFollow() } label: {
                Image(systemName: followed ? "heart.fill" : "heart").font(.system(size: 26, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 70, height: 70)
            }
            .buttonStyle(RoundStyle())
            .accessibilityLabel(followed ? "Ne plus suivre" : "Suivre")
        }
        .padding(.horizontal, Self.margin)
        .padding(.bottom, 24)
        .focusSection()
    }

    // MARK: Rayons

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 34, weight: .semibold)).foregroundStyle(.secondary)
    }

    /// La dernière sortie, puis le classement des morceaux sur deux rangées. Les titres n'arrivent
    /// qu'en descendant, comme dans Musique.
    private var firstRow: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Self.gap) {
                // Sa place est tenue dès le départ : arrivée après les morceaux, elle décalerait la rangée.
                if discography == nil || latest != nil {
                    VStack(alignment: .leading, spacing: 18) {
                        // Leur place reste tenue : rien ne bouge en descendant.
                        title("Dernière sortie").opacity(scrolled ? 1 : 0).animation(.easeInOut(duration: 0.4), value: scrolled)
                        if let latest {
                            NavigationLink(value: latest.album(by: artist)) { LatestCard(release: latest, artist: artist) }
                                .buttonStyle(CardStyle())
                        } else {
                            RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)).frame(width: 560, height: 266)
                        }
                    }
                }
                if topSongs == nil {
                    // En attendant : deux rangées de cartes vides.
                    VStack(alignment: .leading, spacing: 18) {
                        title("Classement des morceaux").opacity(0)
                        LazyHGrid(rows: [GridItem(.fixed(114), spacing: 38), GridItem(.fixed(114))], spacing: Self.gap) {
                            ForEach(0 ..< 6, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.1)).frame(width: 560, height: 114)
                            }
                        }
                        .skeletonPulse()
                    }
                }
                if let topSongs, !topSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        title("Classement des morceaux").opacity(scrolled ? 1 : 0).animation(.easeInOut(duration: 0.4), value: scrolled)
                        LazyHGrid(rows: [GridItem(.fixed(114), spacing: 38), GridItem(.fixed(114))], spacing: Self.gap) {
                            ForEach(Array(topSongs.prefix(20).enumerated()), id: \.offset) { _, song in
                                Button { open(song) } label: { SongCard(song: song, owned: has(song)) }
                                    .buttonStyle(CardStyle())
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Self.margin)
        }
        .scrollClipDisabled()
        .scrollIndicators(.never)
        .focusSection()
    }

    /// Les plus écoutés de ses albums, en grand.
    @ViewBuilder
    private func essentials(_ discography: Discography) -> some View {
        let keys = topAlbums.prefix(6).map { Discography.titleKey($0.title) }
        let picks = keys.compactMap { key in discography.albums.first { Discography.titleKey($0.title ?? "") == key } }
        if !picks.isEmpty {
            shelf("Albums indispensables", picks, side: 560)
        }
    }

    @ViewBuilder
    private func releases(_ name: String, _ items: [Release]) -> some View {
        if !items.isEmpty { shelf(name, items, side: 320) }
    }

    /// En attendant la discographie : le titre et des pochettes vides.
    private func skeletonShelf(_ name: String, side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 18 + side * 0.04) {
            title(name)
            HStack(spacing: Self.gap) {
                ForEach(0 ..< Int(1800 / (side + Self.gap)) + 1, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.1)).frame(width: side, height: side)
                }
            }
            .skeletonPulse()
        }
        .padding(.leading, Self.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private func shelf(_ name: String, _ items: [Release], side: CGFloat) -> some View {
        // Au focus, une pochette grandit de 6 % : le titre au-dessus s'écarte d'autant.
        VStack(alignment: .leading, spacing: 18 + side * 0.04) {
            title(name).padding(.horizontal, Self.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Self.gap) {
                    ForEach(items, id: \.id) { release in
                        NavigationLink(value: release.album(by: artist)) {
                            CoverCard(cover: release.album(by: artist).cover, side: side,
                                      title: release.title ?? "", subtitle: release.year.map(String.init),
                                      owned: release.inLibrary == true)
                        }
                        .buttonStyle(CardStyle(lift: false))
                    }
                }
                .padding(.horizontal, Self.margin)
            }
            .scrollClipDisabled()
            .scrollIndicators(.never)
        }
        .focusSection()
    }

    @ViewBuilder
    private var playlist: some View {
        if let owned, owned.count >= 3 {
            VStack(alignment: .leading, spacing: 18) {
                title("Playlists de l'artiste")
                NavigationLink(value: Route("this-is-\(artist.id)") {
                    ThisIsView(artist: artist, image: image ?? "", tracks: owned)
                }) {
                    CoverCard(cover: nil, side: 320, title: "This Is \(artist.name)", subtitle: "\(owned.count) incontournables") {
                        ThisIsCover(name: artist.name, image: image ?? "", side: 320)
                    }
                }
                .buttonStyle(CardStyle(lift: false))
            }
            .padding(.horizontal, Self.margin)
        }
    }

    /// La biographie sur trois lignes, « PLUS » l'ouvre en entier ; la fiche à droite.
    @ViewBuilder
    private var about: some View {
        let facts = self.facts
        if !(bio ?? "").isEmpty || !facts.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                title("À propos de : \(artist.name)")
                HStack(alignment: .top, spacing: 60) {
                    if let bio, !bio.isEmpty {
                        Button { readsBio = true } label: {
                            Text(bio).font(.system(size: 26)).lineLimit(3).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // Comme Musique : la fin de la troisième ligne s'efface sous « PLUS ».
                                .mask {
                                    VStack(spacing: 0) {
                                        Rectangle()
                                        HStack(spacing: 0) {
                                            Rectangle()
                                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 80)
                                            Color.clear.frame(width: 80)
                                        }
                                        .frame(height: 34)
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    Text("PLUS").font(.system(size: 22, weight: .bold)).padding(.bottom, 3)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 16)
                        }
                        .buttonStyle(CardStyle())
                        .frame(width: 1266)
                    }
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(facts, id: \.label) { fact in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fact.label.uppercased()).font(.system(size: 22)).foregroundStyle(.secondary)
                                Text(fact.value).font(.system(size: 28))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Self.margin)
            .focusSection()
        }
    }

    private var facts: [(label: String, value: String)] {
        let begin = info?.lifeSpan?.begin.map { String($0.prefix(4)) }
        let rows: [(String, String?)] = [
            ("De", info?.country.flatMap { Locale.current.localizedString(forRegionCode: $0) }),
            (info?.type == "Person" ? "Naissance" : "Date de formation", begin),
            ("Genre", info?.tags?.first?.capitalized),
        ]
        return rows.compactMap { label, value in value.map { (label, $0) } }
    }

    @ViewBuilder
    private var similarArtists: some View {
        if !similar.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                title("Artistes similaires").padding(.horizontal, Self.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Self.gap) {
                        ForEach(similar) { other in
                            NavigationLink(value: ArtistRef(id: other.musicbrainzId, name: other.name)) {
                                VStack(spacing: 16) {
                                    Cover(path: other.imageUrl ?? DroppedNeedle.artistImage(other.musicbrainzId), size: 260, radius: 130)
                                    Caption(title: other.name, subtitle: nil).frame(width: 260)
                                }
                            }
                            .buttonStyle(CardStyle(lift: false))
                        }
                    }
                    .padding(.horizontal, Self.margin)
                }
                .scrollClipDisabled()
                .scrollIndicators(.never)
            }
            .focusSection()
        }
    }

    // MARK: Actions

    /// La sortie la plus récente, tous formats confondus.
    private var latest: Release? {
        guard let discography else { return nil }
        return (discography.albums + discography.eps + discography.singles).max { ($0.year ?? 0) < ($1.year ?? 0) }
    }

    private func has(_ song: TopSong) -> Bool { ownedKeys.contains(Discography.titleKey(song.title)) }

    /// Un morceau qu'on a se lit, avec les suivants du classement qu'on a ; sinon on propose de le demander.
    private func open(_ song: TopSong) {
        guard let owned else { return }
        let key = Discography.titleKey(song.title)
        if let index = owned.firstIndex(where: { Discography.titleKey($0.title) == key }) {
            player.play(owned, from: index, using: client)
        } else {
            asking = PanelRequest(
                cover: DroppedNeedle.cover(nil, album: song.releaseGroupMbid), title: song.title,
                subtitle: [artist.name, song.releaseName].compactMap(\.self).joined(separator: " – "),
                recording: song.recordingMbid,
                request: TrackRequest(artistName: artist.name, trackTitle: song.title, albumTitle: song.releaseName,
                                      durationSeconds: nil, releaseGroupMbid: song.releaseGroupMbid,
                                      artistMbid: artist.id, releaseId: song.originalReleaseMbid),
                album: song.releaseGroupMbid.map { album in
                    LocalAlbum(musicbrainzId: album, name: song.releaseName ?? song.title, artistName: artist.name,
                               artistMbid: artist.id, year: nil, trackCount: nil, primaryFormat: nil, coverUrl: nil,
                               releaseGroupMbid: album)
                })
        }
    }

    /// Ses albums et EP qui ne sont pas dans les bacs.
    private var missingReleases: [Release] {
        guard let discography else { return [] }
        return (discography.albums + discography.eps).filter { $0.inLibrary != true && $0.id != nil }
    }

    private func requestDiscography() {
        let items = missingReleases.map { release in
            BatchItem(musicbrainzId: release.id ?? "", albumTitle: release.title, artistMbid: artist.id,
                      artistName: artist.name, year: release.year)
        }
        discographySent = "Envoi…"
        Task {
            if let answer = try? await client.requestDiscography(items) {
                discographySent = answer.requested.map { "\($0) disque\($0 > 1 ? "s" : "") demandé\($0 > 1 ? "s" : "")" } ?? "Demandée"
            } else {
                discographySent = nil
            }
        }
    }

    private func playAll() {
        if let owned, !owned.isEmpty { player.play(owned, using: client) }
    }

    private func toggleFollow() {
        details.toggleFollow(artist, using: client, includeConcerts: false)
    }
}

// MARK: Cartes

/// Les cartes de Musique : grandissent un peu au focus ; `lift` : voile clair derrière (les cartes à
/// fond), sinon seule l'ombre.
private struct CardStyle: ButtonStyle {
    var lift = true

    func makeBody(configuration: Configuration) -> some View {
        Body(label: configuration.label, pressed: configuration.isPressed, lift: lift)
    }

    private struct Body<Label: View>: View {
        let label: Label
        let pressed: Bool
        let lift: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            label
                .background {
                    if lift { RoundedRectangle(cornerRadius: 14).fill(.white.opacity(focused ? 0.32 : 0.12)) }
                }
                .clipShape(lift ? AnyShape(RoundedRectangle(cornerRadius: 14)) : AnyShape(Rectangle().inset(by: -400)))
                .scaleEffect(pressed ? 0.98 : focused ? 1.06 : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 20, y: 12)
                .animation(.easeOut(duration: 0.18), value: focused)
        }
    }
}

/// Un titre et une ligne sous une pochette, centrés ; plus clairs au focus.
private struct Caption: View {
    let title: String
    let subtitle: String?
    @Environment(\.isFocused) private var focused

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 26)).foregroundStyle(focused ? .primary : .secondary).oneLine()
            if let subtitle { Text(subtitle).font(.system(size: 26)).foregroundStyle(.tertiary).oneLine() }
        }
    }
}

/// Une pochette (ou une image donnée) et sa légende centrée.
private struct CoverCard<Art: View>: View {
    let cover: String?
    let side: CGFloat
    let title: String
    let subtitle: String?
    var owned = false
    let art: Art

    init(cover: String?, side: CGFloat, title: String, subtitle: String?, owned: Bool = false,
         @ViewBuilder art: () -> Art = { EmptyView() }) {
        self.owned = owned
        self.cover = cover
        self.side = side
        self.title = title
        self.subtitle = subtitle
        self.art = art()
    }

    var body: some View {
        // Au focus, la pochette grandit de 6 % : la légende s'écarte d'autant (les grandes surtout).
        VStack(spacing: 16 + side * 0.04) {
            Group {
                if Art.self == EmptyView.self { Cover(path: cover, size: side, radius: 14) } else { art }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 14))
            .overlay(alignment: .bottomTrailing) { if owned { OwnedPill().padding(12) } }
            Caption(title: title, subtitle: subtitle).frame(width: side)
        }
    }
}

/// La dernière sortie : la pochette à gauche, l'année, le titre et le type à droite.
private struct LatestCard: View {
    let release: Release
    let artist: ArtistRef

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            Cover(path: release.album(by: artist).cover, size: 266, radius: 0)
            VStack(alignment: .leading, spacing: 4) {
                if let year = release.year { Text(String(year)).font(.system(size: 24)).foregroundStyle(.secondary) }
                Text(release.title ?? "").font(.system(size: 29, weight: .medium)).lineLimit(2)
                Text(kind).font(.system(size: 26)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 560, height: 266)
    }

    private var kind: String {
        switch release.type?.lowercased() { case "single": "Single"; case "ep": "EP"; default: "Album" }
    }
}

/// Un morceau du classement : sa pochette carrée, le titre, l'album.
private struct SongCard: View {
    let song: TopSong
    let owned: Bool

    var body: some View {
        HStack(spacing: 14) {
            Cover(path: DroppedNeedle.cover(nil, album: song.releaseGroupMbid), size: 114, radius: 0)
                .overlay(alignment: .bottomTrailing) { if owned { OwnedPill().padding(6) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.system(size: 28, weight: .medium)).oneLine()
                if let release = song.releaseName { Text(release).font(.system(size: 26)).foregroundStyle(.secondary).oneLine() }
            }
            Spacer(minLength: 12)
        }
        .frame(width: 560, height: 114)
    }
}

/// La biographie entière, comme « PLUS » dans Musique ; chaque paragraphe prend le focus pour défiler.
private struct BioView: View {
    let name: String
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(name).font(.system(size: 46, weight: .bold))
                ForEach(Array(text.split(separator: "\n", omittingEmptySubsequences: true).enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph).font(.system(size: 28)).focusable()
                }
            }
            .frame(width: 1100, alignment: .leading)
            .padding(.vertical, 80)
            .frame(maxWidth: .infinity)
        }
        .background(.ultraThinMaterial)
    }
}

/// Déjà dans la discothèque : une pastille, l'icône seule.
struct OwnedPill: View {
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 18, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 34, height: 34)
            .background(Circle().fill(.white.opacity(0.9)))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            .accessibilityLabel("Dans tes bacs")
    }
}
