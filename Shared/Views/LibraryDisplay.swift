import Coulisse
import Foundation

nonisolated protocol LibraryEntry: Identifiable, Sendable where ID == String {
    var name: String { get }
    var artist: String? { get }
    func count(in listens: ListenCounts) -> Int?
}

nonisolated extension LocalAlbum: LibraryEntry {
    var artist: String? { artistName }
    func count(in listens: ListenCounts) -> Int? { listens.count(album: name, artist: artistName) }
}

nonisolated extension LibraryArtist: LibraryEntry {
    var artist: String? { nil }
    func count(in listens: ListenCounts) -> Int? { listens.count(artist: name) }
}

/// L'index et sa version à plat sont calculés une seule fois par chargement.
nonisolated struct LibraryCatalog<Item: LibraryEntry>: Sendable {
    let revision = UUID()
    let sections: [LetterSection<Item>]
    let items: [Item]

    @concurrent static func make(_ values: [Item], genre: Bool = false) async -> Self {
        #if os(tvOS)
        // Le rayon d'un genre sur Apple TV suit le serveur, sans index ni tri local.
        if genre { return Self(sections: [], items: values) }
        #endif
        guard !Task.isCancelled else { return Self(sections: [], items: []) }
        let sections = Alphabet.sections(values, name: \.name)
        // Dans un genre sans réglette, l’ordre localisé peut placer les titres
        // numériques en tête. Seul l’index range leur section « # » à la fin.
        let items = genre ? values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                          : sections.flatMap(\.items)
        return Self(sections: sections, items: items)
    }
}

nonisolated struct LibraryListens: Sendable {
    let revision = UUID()
    let counts: ListenCounts?

    @MainActor static var saved: Self? { ListenCounts.saved.map { Self(counts: $0) } }

    @MainActor static func load(using client: DroppedNeedle, previous: Self?) async -> Self {
        do {
            let counts = try await ListenCounts.fresh(using: client)
            return Self(counts: counts)
        } catch {
            return previous ?? Self(counts: nil)
        }
    }
}

/// Les révisions évitent de comparer dix mille lignes à chaque saisie.
nonisolated struct LibraryDisplayKey: Equatable, Sendable {
    enum Order: Sendable { case name, artist, listens }
    let profile: UUID
    let catalog: UUID
    let listens: UUID?
    let order: Order
    let ascending: Bool
    let sectioned: Bool
    let query: String
    let genre: String?

    func sameOrder(as other: Self) -> Bool {
        profile == other.profile && catalog == other.catalog && order == other.order && listens == other.listens
    }
}

nonisolated struct LibraryDisplay<Item: LibraryEntry>: Sendable {
    enum Rows: Sendable {
        case letters([LetterSection<Item>])
        case groups([(title: String?, items: [Item])])
        case flat([Item])
    }

    let key: LibraryDisplayKey
    let rows: Rows
    let counts: [String: Int]
    /// La recherche et les changements de sens réutilisent l’ordre déjà calculé.
    private let ordered: [Item]

    var isEmpty: Bool {
        switch rows {
        case let .letters(rows): rows.isEmpty
        case let .groups(rows): rows.isEmpty
        case let .flat(rows): rows.isEmpty
        }
    }

    @concurrent static func build(_ key: LibraryDisplayKey, catalog: LibraryCatalog<Item>,
                                  listens: ListenCounts?, previous: Self?) async -> Self {
        let search = key.query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ item: Item) -> Bool {
            item.name.localizedStandardContains(search) || item.artist?.localizedStandardContains(search) == true
        }
        let ordered: [Item]
        var counts: [String: Int] = [:]
        if let previous, key.sameOrder(as: previous.key) {
            ordered = previous.ordered
            counts = previous.counts
        } else {
            switch key.order {
            case .name:
                ordered = catalog.items
            case .artist:
                ordered = catalog.items.sorted {
                    let artist = ($0.artist ?? "").localizedStandardCompare($1.artist ?? "")
                    return artist == .orderedSame ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                                                  : artist == .orderedAscending
                }
            case .listens:
                if let listens {
                    for item in catalog.items {
                        if let count = item.count(in: listens) { counts[item.id] = count }
                    }
                }
                ordered = ListenCounts.ranked(catalog.items, name: \.name) { counts[$0.id] }
            }
        }

        let rows: Rows
        if key.order == .name, key.sectioned, key.ascending {
            let sections = search.isEmpty ? catalog.sections : Alphabet.filtered(catalog.sections, including: matches)
            #if os(tvOS)
            rows = .groups(sections.map { ($0.letter, $0.items) })
            #else
            rows = .letters(sections)
            #endif
        } else {
            var items = search.isEmpty ? ordered : ordered.filter(matches)
            if key.order == .listens ? key.ascending : !key.ascending { items.reverse() }
            if key.sectioned, key.order != .listens {
                var groups: [(title: String?, items: [Item])] = []
                for item in items {
                    let title = key.order == .artist ? item.artist ?? "" : Alphabet.letter(of: item.name)
                    if groups.last?.title == title { groups[groups.count - 1].items.append(item) }
                    else { groups.append((title, [item])) }
                }
                rows = .groups(groups)
            } else {
                rows = .flat(items)
            }
        }
        return Self(key: key, rows: rows, counts: counts, ordered: ordered)
    }

    #if os(tvOS)
    var tvSections: [(title: String?, items: [Item])] {
        switch rows {
        case let .flat(items): [(nil, items)]
        case let .groups(groups): groups
        case let .letters(sections): sections.map { ($0.letter, $0.items) }
        }
    }
    #endif
}
