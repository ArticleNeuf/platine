import Foundation

/// Les sorties d'un artiste rangées comme sur Musique : une seule version de chaque disque
/// (pas dix rééditions de « Discovery »). Pas de rayon live : le serveur n'envoie que le
/// studio (réglage « Types de sorties ») et ne dit pas quels disques sont live.
struct Discography: Sendable {
    var albums: [Release] = []
    var eps: [Release] = []
    var singles: [Release] = []

    init() {}

    init(_ releases: ArtistReleases) {
        albums = Self.unique(releases.albums)
        eps = Self.unique(releases.eps)
        singles = Self.unique(releases.singles)
    }

    /// Une version par titre : celle qu'on a, sinon la plus ancienne (l'originale). Les plus
    /// récentes d'abord, comme sur Musique.
    static func unique(_ releases: [Release]) -> [Release] {
        var kept: [String: Release] = [:]
        for release in releases where release.id != nil {
            let key = titleKey(release.title ?? "")
            guard let current = kept[key] else { kept[key] = release; continue }
            if better(release, than: current) { kept[key] = release }
        }
        return kept.values.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    private static func better(_ a: Release, than b: Release) -> Bool {
        if (a.inLibrary == true) != (b.inLibrary == true) { return a.inLibrary == true }
        return (a.year ?? .max) < (b.year ?? .max)
    }

    /// Mots qui signalent une autre version du même disque ou de la même plage.
    private nonisolated static let versionWords = ["remaster", "deluxe", "edition", "édition", "version", "expanded",
                                       "anniversary", "mono", "stereo", "bonus", "reissue", "explicit",
                                       "clean", "edit", "single", "mix"]

    /// Le titre sans ce qui distingue les versions : « Discovery (Beta Version) », « Discovery
    /// - 2011 Remaster » et « Discovery » donnent tous « discovery ».
    nonisolated static func titleKey(_ title: String) -> String {
        var text = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        // Les parenthèses et crochets qui parlent de version, parcourus directement sans regex.
        if text.utf8.contains(40) || text.utf8.contains(91) {
            var rebuilt = ""
            rebuilt.reserveCapacity(text.utf8.count)
            var cursor = text.startIndex
            let end = text.endIndex
            while cursor < end {
                guard let open = text[cursor...].firstIndex(where: { $0 == "(" || $0 == "[" }) else {
                    rebuilt.append(contentsOf: text[cursor...])
                    break
                }
                let afterOpen = text.index(after: open)
                guard let close = text[afterOpen...].firstIndex(where: { $0 == ")" || $0 == "]" }) else {
                    rebuilt.append(contentsOf: text[cursor...])
                    break
                }
                var cut = open
                while cut > cursor {
                    let prev = text.index(before: cut)
                    if text[prev].isWhitespace { cut = prev } else { break }
                }
                rebuilt.append(contentsOf: text[cursor..<cut])
                let inside = text[afterOpen..<close]
                if !versionWords.contains(where: { inside.contains($0) }) {
                    rebuilt.append(" ")
                    rebuilt.append(contentsOf: inside)
                }
                cursor = text.index(after: close)
            }
            text = rebuilt
        }
        // « Titre - 2011 Remaster », « Titre - Radio Edit ».
        if text.utf8.contains(45), let dash = text.range(of: " - ", options: .backwards),
           versionWords.contains(where: { text[dash.upperBound...].contains($0) }) {
            text = String(text[..<dash.lowerBound])
        }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        var pendingSpace = false
        for scalar in text.unicodeScalars {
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
}
