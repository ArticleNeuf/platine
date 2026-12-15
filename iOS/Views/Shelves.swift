import SwiftUI
import Synchronization

extension View {
    /// Les pages qu'on peut ouvrir de partout : un album, un artiste, un mix.
    /// `ownHeader` : une page principale qui dessine son en-tête (`PageTitle`) et règle sa barre elle-même.
    func platineDestinations(ownHeader: Bool = false) -> some View {
        Group { if ownHeader { self } else { compactTitle() } }
            .navigationDestination(for: LocalAlbum.self) { AlbumView(album: $0) }
            .navigationDestination(for: ArtistRef.self) { artistPage($0) }
            .navigationDestination(for: Route.self) { $0.page.compactTitle(pushed: true) }
    }
}

extension View {
    /// Une page dont l'image passe sous la barre : sur Mac, une barre vide et transparente, et le retour
    /// qui flotte sur l'image en rond de verre (⌘[). Ailleurs, rien ne change.
    /// `title` : gardé pour les appels ; sur Mac la fenêtre n'affiche plus de titre.
    func heroBar(title: String) -> some View { modifier(HeroBar()) }
}

private struct HeroBar: ViewModifier {
    /// Poussée dans une pile : un retour. Racine d'une pile (une playlist de la barre latérale du Mac) :
    /// aucun, il n'y a rien derrière.
    @Environment(\.isPresented) private var pushed

    func body(content: Content) -> some View {
        content.floatingBack(pushed)
    }
}

/// Une ligne de texte qui n'est pas encore arrivée.
struct SkeletonLine: View {
    @TVScaled var width: CGFloat? = nil
    @TVScaled var height: CGFloat = 12
    /// Sur un fond teinté, comme la page d'un album, un blanc transparent prend sa couleur.
    var color = Color.base300

    var body: some View {
        Capsule().fill(color).frame(width: width, height: height).skeletonPulse()
    }
}

/// La fiche d'un artiste, d'un album ou d'une playlist : une ligne par fait, libellé à gauche.
struct FactsTable: View {
    let facts: [(label: String, value: String)]
    /// Sur un fond teinté, comme la page d'un album, un blanc transparent prend sa couleur.
    var background = Color.base200

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5) }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(fact.label).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(fact.value).multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 14)
        .background(background, in: .rect(cornerRadius: 14))
    }

    /// Les faits connus, dans l'ordre, sans les vides.
    static func known(_ facts: [(String, String?)]) -> [(label: String, value: String)] {
        facts.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
    }
}

/// Le bas d'une page comme dans Musique : date, nombre de plages, durée, en petit.
struct PageFooter: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines, id: \.self) { Text($0) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
        .listRowBackground(Color.clear)
        .noRowSeparator()
    }
}

enum Credits {
    /// « Sum 41, Blink-182, Green Day et 4 autres » : les plus présents d'abord.
    static func artists(_ names: [String], shown: Int = 3) -> String? {
        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        let ranked = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        guard !ranked.isEmpty else { return nil }
        let rest = ranked.count - shown
        return ranked.prefix(shown).joined(separator: ", ") + (rest > 0 ? " et \(rest) autre\(rest > 1 ? "s" : "")" : "")
    }
}

enum Dates {
    private static let dayCache = Mutex<[String: String?]>([:])

    /// « 2001-06-13 » ou « 2026-11-03T12:38:46+00:00 » : la date seule, à la française.
    static func day(_ text: String?) -> String? {
        guard let text else { return nil }
        let prefix10 = String(text.prefix(10))
        if let hit = dayCache.withLock({ $0[prefix10] }) { return hit }
        let result: String?
        if let date = try? Date(prefix10, strategy: .iso8601.year().month().day()) {
            result = date.formatted(.dateTime.day().month(.wide).year())
        } else {
            result = String(text.prefix(4))
        }
        dayCache.withLock { cache in
            if cache.count > 512 { cache.removeAll(keepingCapacity: true) }
            cache[prefix10] = result
        }
        return result
    }

    /// Une date en secondes depuis 1970, comme la v3 les donne.
    static func day(seconds: Double?) -> String? {
        seconds.map { Date(timeIntervalSince1970: $0).formatted(.dateTime.day().month(.wide).year()) }
    }

    /// « 51 minutes », « 1 heure 4 minutes ».
    static func length(seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    /// « 11 plages, 51 minutes ».
    static func summary(tracks: Int, seconds: Double?) -> String {
        let count = tracks == 1 ? "1 plage" : "\(tracks) plages"
        guard let seconds, seconds > 0 else { return count }
        return count + ", " + length(seconds: seconds)
    }
}

/// Des lignes en cours de chargement, à poser dans une liste à la place des vraies.
struct SkeletonRows: View {
    var count = 10
    /// Le côté de la vignette ; sans, les numéros d'un album.
    @TVScaled var side: CGFloat? = 44
    var round = false
    var color = Color.base300

    private static let widths: [CGFloat] = [180, 140, 200, 120, 160, 190, 130, 170]

    var body: some View {
        ForEach(0 ..< count, id: \.self) { index in
            HStack(spacing: 12) {
                if let side {
                    RoundedRectangle(cornerRadius: round ? side / 2 : 6).fill(color)
                        .frame(width: side, height: side).skeletonPulse()
                } else {
                    Text(String(index + 1)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(minWidth: 24)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SkeletonLine(width: Self.widths[index % Self.widths.count], color: color)
                    if side != nil { SkeletonLine(width: 100, height: 10, color: color) }
                }
                Spacer(minLength: 0)
            }
            .macRowSpacing()
            .listRowBackground(Color.clear)
            .noRowSeparator()
        }
        .accessibilityHidden(true)
    }
}

/// Une page de lignes en cours de chargement, à la place d'une liste qui n'existe pas encore.
struct SkeletonList: View {
    var body: some View {
        List { SkeletonRows() }
            .listStyle(.plain)
            .clearScrollBackground()
            .scrollDisabled(true)
            .allowsHitTesting(false)
    }
}

/// Une grille de disques en cours de chargement.
struct SkeletonGrid: View {
    var count = 12

    var body: some View {
        ForEach(0 ..< count, id: \.self) { _ in MediaSkeleton(format: .square) }
    }
}

/// Un rayon en cours de chargement : son titre, et des pochettes vides à la bonne taille.
struct SkeletonShelf: View {
    let title: String
    var count = 6
    @TVScaled var side: CGFloat = 150
    var round = false

    var body: some View {
        Shelf(title) {
            ForEach(0 ..< count, id: \.self) { _ in
                VStack(alignment: round ? .center : .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: round ? side / 2 : 6)
                        .fill(Color.base300)
                        .frame(width: side, height: side)
                        .skeletonPulse()
                    // Les lignes se mettent elles-mêmes à l'échelle de la télé.
                    SkeletonLine(width: side / TV.scale * 0.75)
                    if !round { SkeletonLine(width: side / TV.scale * 0.45, height: 10) }
                }
            }
        }
        .scrollDisabled(true)
        .accessibilityLabel("\(title), chargement")
    }
}

/// Les morceaux phares en cours de chargement.
struct SkeletonTrackList: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.display(20, relativeTo: .title3))
            ForEach(0 ..< 5, id: \.self) { index in
                HStack(spacing: 12) {
                    Text(String(index + 1)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonLine(width: [190, 150, 170, 130, 160][index])
                        SkeletonLine(width: 100, height: 10)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal)
        .accessibilityLabel("\(title), chargement")
    }
}

/// La page à ouvrir depuis le lecteur : il se referme et l'accueil la pose sur sa pile.
/// ponytail: toujours sur l'onglet Accueil ; viser l'onglet en cours demanderait un chemin par onglet.
@Observable
final class PlayerNavigation {
    static let shared = PlayerNavigation()

    var target: Route?
}

extension Track {
    /// La page de son album, si on sait laquelle.
    var albumRoute: Route? {
        guard let albumID else { return nil }
        let album = LocalAlbum(musicbrainzId: albumID, name: self.album, artistName: artist,
                               artistMbid: artistRef?.id, year: nil, trackCount: nil,
                               primaryFormat: nil, coverUrl: cover)
        return Route("album-\(albumID)") { AlbumView(album: album) }
    }

    /// La page de son artiste, si on la retrouve.
    var artistRoute: Route? {
        artistRef.map { artist in Route("artist-\(artist.id)") { artistPage(artist) } }
    }

    private var artistRef: ArtistRef? { ArtistDirectory.shared.ref(id: artistID, named: artist) }
}

/// Une page ouverte par valeur, comme les albums. Les liens qui portent leur page en dur
/// (`NavigationLink { … }`) se mélangent mal avec ceux à valeur : ouvrir un album depuis un
/// mix ouvert ainsi réempilait le mix par-dessus l'album.
struct Route: Hashable {
    let id: String
    let page: AnyView

    init(_ id: String, @ViewBuilder page: () -> some View) {
        self.id = id
        self.page = AnyView(page())
    }

    static func == (a: Route, b: Route) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Un rayon : un titre, un « Tout voir » facultatif, et des pochettes qui défilent. Le rayon de
/// Coulisse, celui de Projecteur.
struct Shelf<Content: View, More: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var more: More

    var body: some View {
        #if os(tvOS)
        // La place du soulèvement au focus, sous le titre et autour des cartes.
        Rail(title, spacing: 14 * TV.scale, content: { content.padding(.vertical, 24) }, accessory: { more })
        #else
        Rail(title, spacing: 14 * TV.scale, content: { content }, accessory: { more })
        #endif
    }
}

extension Shelf where More == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content) { EmptyView() }
    }
}

/// Un artiste en médaillon rond, comme « Trending Artists » sur le web.
struct ArtistBubble: View {
    let name: String
    let image: String?
    @TVScaled var size: CGFloat = 120

    var body: some View {
        VStack(spacing: 8) {
            Cover(path: image, size: size, radius: size / 2)
            Text(name).font(.subheadline.weight(.medium)).oneLine()
        }
        .frame(width: size)
        .foregroundStyle(.primary)
    }
}

/// La date d'un concert en petite page de calendrier, comme dans Musique.
struct DateTile: View {
    let date: Date?

    var body: some View {
        VStack(spacing: 0) {
            Text(date?.formatted(.dateTime.month(.abbreviated)) ?? "—")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.sage)
                .textCase(.lowercase)
            Text(date?.formatted(.dateTime.day()) ?? "?")
                .font(.display(26, relativeTo: .title))
        }
        .frame(width: 56 * TV.scale, height: 56 * TV.scale)
        .background(Color.base300, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08)))
    }
}

/// Un concert : la date, la ville, la salle et l'heure ; un tap ouvre la billetterie.
struct ConcertRow: View {
    let concert: Concert
    var showsArtist = true

    var body: some View {
        let date = Self.day.date(from: concert.localDate)
        let cancelled = concert.status == "cancelled"
        let row = HStack(spacing: 14) {
            DateTile(date: date)
            VStack(alignment: .leading, spacing: 3) {
                Text(showsArtist ? concert.artistName : concert.city ?? concert.eventName)
                    .font(.headline).oneLine()
                    .strikethrough(cancelled)
                Text([showsArtist ? concert.city : nil, concert.venueName,
                      date?.formatted(.dateTime.weekday(.abbreviated)), time]
                    .compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).oneLine()
            }
            Spacer(minLength: 0)
            if cancelled {
                Pill(text: "Annulé", color: .red)
            } else if concert.status == "rescheduled" {
                Pill(text: "Reporté", color: .yellow)
            }
        }
        .contentShape(.rect)

        if let link = concert.ticketUrl.flatMap(URL.init(string:)) {
            Link(destination: link) { row }.rowButton()
        } else {
            row
        }
    }

    private var time: String? {
        guard let startsAt = concert.startsAt, let date = try? Date(startsAt, strategy: .iso8601) else { return nil }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

/// Une porte vers une autre page, de la taille d'une pochette : un symbole, un titre, une ligne.
struct ExploreCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    @TVScaled var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LinearGradient(colors: [Color.sage.opacity(0.55), Color.base300], startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: width, height: width)
                .overlay { Image(systemName: symbol).font(.system(size: width * 0.3, weight: .medium)).foregroundStyle(.white) }
                .clipShape(.rect(cornerRadius: 8))
            Text(title).font(.subheadline.weight(.medium)).oneLine()
            Text(subtitle).font(.caption).foregroundStyle(.secondary).oneLine()
        }
        .frame(width: width)
        .foregroundStyle(.primary)
    }
}

/// La page d'un artiste : celle de Musique sur Apple TV, celle de l'iPhone ailleurs.
@ViewBuilder func artistPage(_ artist: ArtistRef) -> some View {
    #if os(tvOS)
    TVArtistView(artist: artist)
    #else
    ArtistView(artist: artist)
    #endif
}
