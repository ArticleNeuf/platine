import SwiftUI

/// Un artiste, comme dans Musique : grande photo, lecture aléatoire de ce qu'on
/// a de lui, puis ses morceaux phares, ses disques, ses concerts et ses proches.
struct ArtistView: View {
    let artist: ArtistRef

    @Environment(\.client) private var client
    @Environment(Player.self) private var player
    @State private var details = ArtistDetails()
    private var info: Artist? { details.info }
    private var discography: Discography? { details.discography }
    private var topSongs: [TopSong]? { details.topSongs }
    private var followed: Bool { details.followed }
    private var infoLoaded: Bool { details.infoLoaded }
    private var thisIs: [Track]? { details.tracks }
    private var similar: [SimilarArtist]? { details.similar }
    private var concerts: Concerts? { details.concerts }
    private var bio: String?? { details.bio }
    private var topAlbum: TopAlbum? { details.topAlbums.first }
    private var owned: [Release] { details.owned }
    @State private var shuffling = false
    @State private var expandsBio = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                if let topSongs, !topSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Morceaux phares").font(.display(20, relativeTo: .title3))
                        ForEach(Array(topSongs.prefix(5).enumerated()), id: \.offset) { index, song in
                            if let album = song.releaseGroupMbid {
                                NavigationLink(value: LocalAlbum(
                                    musicbrainzId: album, name: song.releaseName ?? song.title,
                                    artistName: artist.name, artistMbid: artist.id, year: nil,
                                    trackCount: nil, primaryFormat: nil, coverUrl: nil
                                )) { topSong(song, index: index) }
                                    .rowButton()
                            } else {
                                topSong(song, index: index)
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                if topSongs == nil { SkeletonTrackList(title: "Morceaux phares") }

                if let discography {
                    releases("Albums", discography.albums)
                    releases("EP", discography.eps)
                    releases("Singles", discography.singles)
                } else {
                    SkeletonShelf(title: "Albums")
                    SkeletonShelf(title: "Singles")
                }

                // En dessous de trois morceaux, ce n'est pas une playlist.
                if thisIs == nil, !owned.isEmpty {
                    SkeletonShelf(title: "Playlist", count: 1, side: 170)
                }
                if let thisIs, thisIs.count >= 3 {
                    Shelf("Playlist") {
                        NavigationLink(value: Route("this-is-\(artist.id)") {
                            ThisIsView(artist: artist, image: artistImage, tracks: thisIs)
                        }) {
                            VStack(alignment: .leading, spacing: 6) {
                                ThisIsCover(name: artist.name, image: artistImage, side: 170)
                                Text("\(thisIs.count) incontournables").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .cardButton()
                    }
                }

                concertsSection

                if similar == nil { SkeletonShelf(title: "Dans le même bac", side: 110, round: true) }
                if let similar, !similar.isEmpty {
                    Shelf("Dans le même bac") {
                        ForEach(similar) { other in
                            NavigationLink(value: ArtistRef(id: other.musicbrainzId, name: other.name)) {
                                ArtistBubble(name: other.name,
                                             image: other.imageUrl ?? DroppedNeedle.artistImage(other.musicbrainzId))
                            }
                            .cardButton()
                        }
                    }
                }

                about
                photos
                links
            }
            .padding(.bottom, 32)
        }
        .defaultScrollAnchor(DebugScreen.anchor)
        .ignoresSafeArea(edges: .top)
        .pageBackground()
        .inlineTitle()
        .heroBar(title: artist.name)
        #if !os(tvOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route("radio-artist-\(artist.id)") {
                    RadioView(seedType: "artist", seedID: artist.id, title: artist.name)
                }) {
                    Label("Radio", systemImage: "dot.radiowaves.left.and.right")
                }
            }
        }
        #endif
        // La page gardée sur l'appareil d'abord, puis le serveur.
        .task(id: artist.id) {
            #if DEBUG
            if DebugScreen.slow { try? await Task.sleep(for: .seconds(30)) }
            #endif
            guard !Task.isCancelled else { return }
            let model = ArtistDetails()
            details = model
            await model.load(artist, using: client, includeConcerts: true)
        }
    }

    /// La photo en tête : plus basse, toutes proportions gardées, sur la télé.
    #if os(tvOS)
    static let heroHeight: CGFloat = 540
    #else
    static let heroHeight: CGFloat = 380
    #endif

    private var artistImage: String {
        info?.thumbUrl ?? info?.image ?? DroppedNeedle.artistImage(artist.id)
    }

    /// L'image de l'en-tête. Pas d'image avant la fiche : elle en choisit souvent une autre, qui
    /// remplacerait la première.
    private var heroImage: some View {
        Cover(path: infoLoaded ? info?.fanartUrl ?? artistImage : nil, size: nil, radius: 0, fills: true)
            .skeletonPulse(!infoLoaded)
    }

    #if os(tvOS)
    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            heroImage
                .frame(maxWidth: .infinity)
                .frame(height: Self.heroHeight)
                .clipped()
            LinearGradient(colors: [.clear, .base100], startPoint: .center, endPoint: .bottom)
            headerContent
                .padding()
                .padding(.horizontal, 80)
        }
        .frame(height: Self.heroHeight)
        // Jusqu'aux bords de l'écran, sous les marges de tvOS ; le texte reste aligné sur la page.
        .padding(.horizontal, -80)
    }
    #else
    /// Comme les fiches de Projecteur : la photo déborde sous l'en-tête et s'efface lentement derrière
    /// le premier rayon, qui remonte d'autant ; coupée au ras du nom, son dégradé s'arrêtait trop tôt.
    private var header: some View {
        Color.clear
            .frame(height: Self.heroHeight)
            .heroBackdrop(bleed: 160, fade: 300) {
                heroImage.overlay {
                    // Le nom reste lisible sur une photo claire.
                    LinearGradient(colors: [.clear, .base100.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                }
            }
            .overlay(alignment: .bottomLeading) { headerContent.padding() }
            .padding(.bottom, -12)
    }
    #endif

    private var headerContent: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(artist.name).font(.display(34, relativeTo: .largeTitle)).lineLimit(2)
                if let tags = info?.tags, !tags.isEmpty {
                    Text(tags.prefix(3).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                } else if !infoLoaded {
                    SkeletonLine(width: 180, height: 12).padding(.vertical, 3)
                }
                #if !os(tvOS)
                followButton.padding(.top, 10)
                #endif
            }
            Spacer()
            Button { shuffleLibrary() } label: {
                Group {
                    if shuffling { ProgressView().tint(Color.base100) } else { Image(systemName: "play.fill") }
                }
                .font(.title2)
                .frame(width: 56 * TV.scale, height: 56 * TV.scale)
                .background(Color.sage, in: .circle)
                .foregroundStyle(Color.base100)
            }
            .cardButton()
            .accessibilityLabel("Lecture aléatoire de sa discothèque")
            .clickDisabled(owned.isEmpty)
            #if os(tvOS)
            // La barre d'outils de l'iPhone n'apparaît pas sur la page à image de l'Apple TV.
            HStack(spacing: 24) {
                NavigationLink(value: Route("radio-artist-\(artist.id)") {
                    RadioView(seedType: "artist", seedID: artist.id, title: artist.name)
                }) {
                    Label("Radio", systemImage: "dot.radiowaves.left.and.right")
                }
                Button(followed ? "Suivi" : "Suivre", systemImage: followed ? "heart.fill" : "heart") { toggleFollow() }
            }
            .buttonStyle(.glass)
            .padding(.leading, 24)
            #endif
        }
    }

    /// « Suivre » en cœur, comme dans Projecteur : une capsule de verre, en grand, sous le nom.
    private var followButton: some View {
        Button { withAnimation(.snappy(duration: 0.2)) { toggleFollow() } } label: {
            Label(followed ? "Suivi" : "Suivre", systemImage: followed ? "heart.fill" : "heart").lineLimit(1)
                .padding(.horizontal, 14).frame(minWidth: 130, minHeight: 34)
        }
        .font(.headline)
        .buttonStyle(.glass).pointer()
        .controlSize(.large)
        .accessibilityLabel(followed ? "Ne plus suivre \(artist.name)" : "Suivre \(artist.name)")
    }

    // MARK: Concerts

    /// Le serveur ne cherche les dates que des artistes suivis, autour de ses villes : sans date,
    /// l'encart dit quoi faire. Rien du tout si aucune source de concerts n'est branchée.
    @ViewBuilder
    private var concertsSection: some View {
        if let concerts, concerts.configured {
            let dates = concerts.items.filter { $0.artistMbid == artist.id }
            VStack(alignment: .leading, spacing: 12) {
                Text("Concerts à venir").font(.display(20, relativeTo: .title3))
                if !dates.isEmpty {
                    ForEach(dates) { ConcertRow(concert: $0, showsArtist: false) }
                } else if followed {
                    Text("Aucune date en vue autour de tes villes.").foregroundStyle(.secondary)
                    NavigationLink(value: Route("cities") { CitiesView() }) {
                        Label("Mes villes", systemImage: "mappin.and.ellipse")
                    }
                    .buttonStyle(.glass).pointer()
                } else {
                    Text("Suis \(artist.name) pour voir ses dates autour de tes villes.").foregroundStyle(.secondary)
                    Button("Suivre", systemImage: "heart") { toggleFollow() }
                        .buttonStyle(.glass).pointer()
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: Bas de page

    /// La biographie et la fiche : origine, années, sorties, chiffres.
    @ViewBuilder
    private var about: some View {
        let facts = self.facts
        if bio == nil || !(bio??.isEmpty ?? true) || !facts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Notes de pochette").font(.display(20, relativeTo: .title3))
                if bio == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonLine()
                        SkeletonLine()
                        SkeletonLine(width: 220)
                    }
                } else if let text = bio ?? nil, !text.isEmpty {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(expandsBio ? nil : 4)
                    Button(expandsBio ? "Moins" : "Plus") { expandsBio.toggle() }.font(.subheadline).pointer()
                }
                if !facts.isEmpty { FactsTable(facts: facts) }
            }
            .padding(.horizontal)
        }
    }

    private var facts: [(label: String, value: String)] {
        var facts: [(label: String, value: String)] = []
        func add(_ label: String, _ value: String?) {
            if let value, !value.isEmpty { facts.append((label, value)) }
        }
        let group = info?.type != "Person"
        add("Type", info?.type.map { ["Group": "Groupe", "Person": "Artiste solo", "Orchestra": "Orchestre", "Choir": "Chœur"][$0] ?? $0 })
        add("Origine", info?.country.flatMap { Locale.current.localizedString(forRegionCode: $0) })
        let begin = info?.lifeSpan?.begin.map { String($0.prefix(4)) }
        let end = info?.lifeSpan?.end.map { String($0.prefix(4)) }
        if group {
            add("En activité", begin.map { "\($0) – \(end ?? "aujourd'hui")" })
        } else {
            add("Naissance", begin)
            add("Décès", end)
        }
        if let discography {
            let counts = [(discography.albums.count, "album"), (discography.eps.count, "EP"), (discography.singles.count, "single")]
                .filter { $0.0 > 0 }
                .map { count, name in "\(count) \(name)\(count > 1 && name != "EP" ? "s" : "")" }
            add("Discographie", counts.joined(separator: " · "))
            if !owned.isEmpty { add("Dans tes bacs", "\(owned.count) disque\(owned.count > 1 ? "s" : "")") }
        }
        add("Album le plus écouté", topAlbum.map { album in
            album.title + (album.listenCount.map { " · \($0.formatted(.number.notation(.compactName))) écoutes" } ?? "")
        })
        add("Titre le plus écouté", topSongs?.first.map { song in
            song.title + (song.listenCount.map { " · \($0.formatted(.number.notation(.compactName))) écoutes" } ?? "")
        })
        add("Styles", info?.tags?.prefix(6).joined(separator: ", "))
        let aliases = (info?.aliases ?? []).filter { $0 != artist.name }
        add("Aussi connu sous", aliases.prefix(4).joined(separator: ", "))
        return facts
    }

    /// Ses autres photos, quand il y en a.
    @ViewBuilder
    private var photos: some View {
        let images = [info?.fanartUrl2, info?.fanartUrl3, info?.fanartUrl4, info?.wideThumbUrl].compactMap(\.self)
        if !images.isEmpty {
            Shelf("Photos") {
                ForEach(images, id: \.self) { image in
                    Cover(path: image, size: 200 * TV.scale, radius: 10)
                }
            }
        }
    }

    /// Ses liens officiels, ouverts dans le navigateur.
    @ViewBuilder
    private var links: some View {
        let all = (info?.externalLinks ?? []).compactMap { link -> (label: String, url: URL)? in
            // Seulement du web : ces adresses viennent de MusicBrainz, pas de l'app. Pas de boutique postale.
            guard let label = link.label, link.type?.contains("mail-order") != true,
                  let url = URL(string: link.url), url.scheme == "https" || url.scheme == "http"
            else { return nil }
            return (label, url)
        }
        // Le site officiel d'abord.
        let links = all.filter { $0.label == "Official Website" } + all.filter { $0.label != "Official Website" }
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Liens").font(.display(20, relativeTo: .title3)).padding(.horizontal)
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(links, id: \.url) { link in
                            Link(destination: link.url) {
                                Label(link.label == "Official Website" ? "Site officiel" : link.label,
                                      systemImage: link.label == "Official Website" ? "globe" : "arrow.up.right")
                                    .font(.subheadline)
                            }
                            .linkStyle()
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
                .railScroll()
            }
        }
    }

    // MARK: Morceaux

    private func topSong(_ song: TopSong, index: Int) -> some View {
        HStack(spacing: 12) {
            Text(String(index + 1)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).oneLine()
                if let release = song.releaseName {
                    Text(release).font(.caption).foregroundStyle(.secondary).oneLine()
                }
            }
            Spacer(minLength: 0)
            if let listens = song.listenCount, listens > 0 {
                let count = listens.formatted(.number.notation(.compactName))
                Label(count, systemImage: "headphones")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(count) écoutes")
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }

    @ViewBuilder
    private func releases(_ title: String, _ items: [Release]) -> some View {
        if !items.isEmpty {
            Shelf(title) {
                ForEach(items, id: \.id) { release in
                    let album = release.album(by: artist)
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 4) {
                            AlbumCard(album: album, width: 150, playable: release.inLibrary == true)
                            HStack(spacing: 6) {
                                if let year = release.year { Text(String(year)) }
                                if release.inLibrary == true { Pill(text: "Dans les bacs") }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .cardButton()
                }
            }
        }
    }

    private func toggleFollow() {
        details.toggleFollow(artist, using: client, includeConcerts: true)
    }

    /// Ce qu'on a de l'artiste en local, mélangé : quelques albums suffisent.
    private func shuffleLibrary() {
        let albums = owned.prefix(6).map { $0.album(by: artist) }
        shuffling = true
        Task {
            await player.shuffle(albums: albums, using: client)
            shuffling = false
        }
    }
}

private extension View {
    /// Un lien du rayon « Liens » : du verre, sauf sur Mac, où le verre interactif dans un défilement
    /// de côté plantait à la molette ; un fond simple à la place, comme les filtres.
    @ViewBuilder func linkStyle() -> some View {
        #if targetEnvironment(macCatalyst)
        padding(.horizontal, 14).frame(height: 34)
            .background(Color.white.opacity(0.12), in: .capsule)
            .buttonStyle(.plain).pointer()
        #else
        buttonStyle(.glass)
        #endif
    }
}

/// La couverture de « This Is » : la photo de l'artiste passée au vert DroppedNeedle, et le titre.
struct ThisIsCover: View {
    let name: String
    let image: String
    let side: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Cover(path: image, size: side, radius: 0)
                .saturation(0)
                .colorMultiply(.sage)
            LinearGradient(colors: [.clear, .base100.opacity(0.9)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: side * 0.01) {
                Text("THIS IS")
                    .font(.system(size: side * 0.075, weight: .bold))
                    .tracking(side * 0.012)
                    .foregroundStyle(Color.sage)
                Text(name)
                    .font(.display(side * 0.15, relativeTo: .title))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
            }
            .padding(side * 0.07)
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.06))
    }
}

/// La page de « This Is » : on y entre d'abord, on lance la lecture ensuite.
struct ThisIsView: View {
    let artist: ArtistRef
    let image: String
    let tracks: [Track]

    @Environment(\.client) private var client
    @Environment(Player.self) private var player

    var body: some View {
        List {
            VStack(spacing: 16) {
                ThisIsCover(name: artist.name, image: image, side: 260)
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                Text("\(tracks.count) incontournables").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button { player.play(tracks.shuffled(), using: client) } label: {
                        Image(systemName: "shuffle").frame(width: 30 * TV.scale, height: 30 * TV.scale)
                    }
                    .buttonStyle(.glass).pointer()
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Aléatoire")

                    Button { player.play(tracks, using: client) } label: {
                        Label("Lecture", systemImage: "play.fill")
                            .font(.headline)
                            .frame(width: 140 * TV.scale, height: 30 * TV.scale)
                    }
                    .buttonStyle(.glassProminent).pointer()
                    .tint(.sage)
                    .foregroundStyle(Color.base100)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .noRowSeparator()

            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                TrackRow(track: track) { player.play(tracks, from: index, using: client) }
            }
        }
        .listStyle(.plain)
        .pageBackground()
        .navigationTitle("This Is \(artist.name)")
        .inlineTitle()
    }
}
