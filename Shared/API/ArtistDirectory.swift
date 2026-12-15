import Coulisse
import Foundation
import Observation

/// Retrouve la page d'un artiste à partir de son nom. Les réponses de la discothèque locale
/// (albums, pistes du bac, recherche) ne donnent pas d'identifiant d'artiste : sans cet annuaire,
/// ni le nom sur la page d'un album ni « Aller à l'artiste » ne mènent nulle part.
@Observable
final class ArtistDirectory {
    static let shared = ArtistDirectory()

    private var refs: [String: ArtistRef] = [:]
    @ObservationIgnored private var loadID = UUID()

    func reset() {
        loadID = UUID()
        refs = [:]
    }

    /// La page d'un artiste : son identifiant s'il est déjà connu, sinon son nom, sinon celui de
    /// l'artiste principal (« Linkin Park feat. Jonathan Davis » mène à Linkin Park).
    func ref(id: String? = nil, named name: String) -> ArtistRef? {
        if let id, !id.isEmpty { return ArtistRef(id: id, name: Self.main(of: name)) }
        let directKey = Self.key(name)
        if let hit = refs[directKey] { return hit }
        let main = Self.main(of: name)
        if main != name, let hit = refs[Self.key(main)] { return hit }
        // Puis le premier d'un duo (« Solal & Mozart l'opéra Rock ») : « Simon & Garfunkel » a déjà
        // été trouvé entier au premier essai.
        if let amp = name.range(of: " & "), let hit = refs[Self.key(String(name[..<amp.lowerBound]))] { return hit }
        return nil
    }

    /// Les artistes de la discothèque. Ceux qu'elle n'a pas pu relier à MusicBrainz sont cherchés
    /// par leur nom exact : « Ye » ne doit pas devenir « Glutamato Ye-Ye ».
    func load(_ client: DroppedNeedle) async {
        guard client.cache.isValid, !Task.isCancelled else { return }
        let id = UUID()
        loadID = id
        await CachedLoad.run { await populate(client, id: id) }
    }

    private func populate(_ client: DroppedNeedle, id: UUID) async {
        func active() -> Bool { id == loadID && client.cache.isValid && !Task.isCancelled }
        // Deux listes distinctes chargées en parallèle : ceux qui ont un album, et ceux qui sont seulement invités.
        async let albumArtists = Self.readScope("album_artists", client: client)
        async let contributors = Self.readScope("contributors", client: client)
        let (first, second) = await (albumArtists, contributors)
        guard active() else { return }
        let artists = first.items + second.items
        let complete = first.complete && second.complete
        // Construction de l'annuaire hors du fil principal.
        let (found, missing) = await Self.index(artists, existing: complete ? [:] : refs, previous: refs)
        guard active() else { return }
        refs = found
        guard !missing.isEmpty else { return }
        let resolved = await Self.resolveMissing(missing, client: client)
        guard active(), !resolved.isEmpty else { return }
        for (name, ref) in resolved { refs[name] = ref }
    }

    @concurrent
    private static func readScope(_ scope: String, client: DroppedNeedle) async -> (items: [LibraryArtist], complete: Bool) {
        var items: [LibraryArtist] = []
        var cursor: String?
        var visited = Set<String>()
        var complete = true
        repeat {
            guard client.cache.isValid, !Task.isCancelled else { return ([], false) }
            guard let page = try? await client.libraryArtists(after: cursor, scope: scope) else {
                complete = false
                break
            }
            items += page.items
            cursor = page.next
            if let cursor, !visited.insert(cursor).inserted {
                complete = false
                break
            }
        } while cursor != nil
        return (items, complete)
    }

    @concurrent
    private static func index(_ artists: [LibraryArtist], existing: [String: ArtistRef],
                              previous: [String: ArtistRef]) async -> ([String: ArtistRef], [(key: String, name: String)]) {
        var found = existing
        found.reserveCapacity(max(existing.count, artists.count))
        // Seuls les identifiants fournis par cette passe font autorité. La valeur
        // précédente reste utilisable pendant la recherche et si le réseau échoue.
        var identified = Set<String>()
        var candidates: [(key: String, name: String)] = []
        for artist in artists {
            let name = Self.key(artist.name)
            guard !name.isEmpty else { continue }
            if let id = artist.musicbrainzArtistId, !id.isEmpty {
                found[name] = ArtistRef(id: id, name: artist.name)
                identified.insert(name)
            } else {
                if found[name] == nil { found[name] = previous[name] }
                candidates.append((name, artist.name))
            }
        }
        // Un autre rôle du même artiste a pu fournir son identifiant plus loin.
        let missing = candidates.filter { identified.insert($0.key).inserted }
        return (found, missing)
    }

    @concurrent
    private static func resolveMissing(_ missing: [(key: String, name: String)],
                                       client: DroppedNeedle) async -> [(String, ArtistRef)] {
        await withTaskGroup(of: (String, ArtistRef)?.self) { group in
            var next = 0
            let limit = min(6, missing.count)
            while next < limit {
                let entry = missing[next]
                next += 1
                group.addTask {
                    guard client.cache.isValid, !Task.isCancelled else { return nil }
                    let results = (try? await client.search(entry.name))?.artists ?? []
                    guard let match = results.first(where: { Self.key($0.title) == entry.key }) else { return nil }
                    return (entry.key, ArtistRef(id: match.musicbrainzId, name: entry.name))
                }
            }
            var found: [(String, ArtistRef)] = []
            while let result = await group.next() {
                if let result { found.append(result) }
                if next < missing.count && client.cache.isValid && !Task.isCancelled {
                    let entry = missing[next]
                    next += 1
                    group.addTask {
                        guard client.cache.isValid, !Task.isCancelled else { return nil }
                        let results = (try? await client.search(entry.name))?.artists ?? []
                        guard let match = results.first(where: { Self.key($0.title) == entry.key }) else { return nil }
                        return (entry.key, ArtistRef(id: match.musicbrainzId, name: entry.name))
                    }
                }
            }
            return found
        }
    }

    /// Le nom sans casse, accents ni ponctuation : « alt‐J » et « alt-J » sont le même artiste.
    nonisolated static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(folded.unicodeScalars.count)
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            let isAlnum: Bool
            if scalar.isASCII {
                let v = scalar.value
                isAlnum = (v >= 48 && v <= 57) || (v >= 97 && v <= 122) || (v >= 65 && v <= 90)
            } else {
                isAlnum = CharacterSet.alphanumerics.contains(scalar)
            }
            if isAlnum {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(scalar)
            } else {
                pendingSpace = true
            }
        }
        return String(out)
    }

    /// L'artiste principal d'un crédit, sans ses invités.
    nonisolated static func main(of credit: String) -> String {
        // Parcours UTF-8 direct de « \s+(feat\.?|ft\.?|featuring)\s+ », sans moteur regex ni copie.
        let utf8 = credit.utf8
        let end = utf8.endIndex
        @inline(__always) func afterSpace(_ index: String.UTF8View.Index) -> String.UTF8View.Index? {
            let b = utf8[index]
            if b < 128 {
                return b == 32 || (9...13).contains(b) ? utf8.index(after: index) : nil
            }
            // Les octets de continuation ne commencent jamais un séparateur.
            guard b >= 0xC2, credit.unicodeScalars[index].properties.isWhitespace else { return nil }
            return credit.unicodeScalars.index(after: index)
        }
        @inline(__always) func lower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? b &+ 32 : b }
        @inline(__always) func matches(_ start: String.UTF8View.Index, _ token: StaticString) -> String.UTF8View.Index? {
            var i = start
            let count = token.utf8CodeUnitCount
            var k = 0
            while k < count {
                guard i < end, lower(utf8[i]) == token.utf8Start[k] else { return nil }
                utf8.formIndex(after: &i)
                k &+= 1
            }
            return i
        }
        var i = utf8.startIndex
        while i < end {
            if let next = afterSpace(i) {
                let wsStart = i
                i = next
                while i < end, let next = afterSpace(i) { i = next }
                guard i < end else { break }
                let b = lower(utf8[i])
                if b == 102 { // 'f'
                    let after: String.UTF8View.Index? =
                        matches(i, "featuring")
                        ?? matches(i, "feat.")
                        ?? matches(i, "feat")
                        ?? matches(i, "ft.")
                        ?? matches(i, "ft")
                    if let after, after < end, afterSpace(after) != nil {
                        return String(credit[..<wsStart])
                    }
                }
            } else {
                utf8.formIndex(after: &i)
            }
        }
        return credit
    }
}
