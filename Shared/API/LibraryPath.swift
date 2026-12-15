import Foundation

/// Les modèles construisent leurs adresses de pochettes sans dépendre du client réseau.
nonisolated enum LibraryPath {
    static let prefix = "/api/v3"

    /// La base est une adresse HTTP ou HTTPS, éventuellement derrière un proxy
    /// qui expose le service sous un chemin comme /music.
    static func server(_ text: String) -> URL? {
        guard let address = URLComponents(string: text),
              ["https", "http"].contains(address.scheme?.lowercased() ?? ""),
              let host = address.host, !host.isEmpty,
              address.query == nil, address.fragment == nil else { return nil }
        return address.url
    }

    static func apiRoot(_ server: URL) -> URL {
        server.appending(path: prefix)
    }

    /// Les réglages fournissent parfois une route dont la requête est déjà
    /// encodée. Seuls les paramètres bruts passés à part restent à encoder.
    static func url(server: URL, path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let route = URLComponents(string: path) else { throw URLError(.badURL) }
        return try resolve(route, under: apiRoot(server), query: query)
    }

    static func imageURL(server: URL, path: String) throws -> URL {
        guard let image = URLComponents(string: path) else { throw URLError(.badURL) }
        if image.host != nil {
            guard let external = image.url(relativeTo: server)?.absoluteURL,
                  ["https", "http"].contains(external.scheme?.lowercased() ?? "") else { throw URLError(.badURL) }
            return external
        }
        // Un serveur peut déjà avoir ajouté le chemin public à ses pochettes.
        if !path.hasPrefix(prefix + "/") {
            let base = server.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !base.isEmpty, path.hasPrefix("/" + base + "/"), let url = image.url(relativeTo: server) {
                return url.absoluteURL
            }
        }
        return try resolve(image, under: server, query: [])
    }

    private static func resolve(_ route: URLComponents, under base: URL, query: [URLQueryItem]) throws -> URL {
        guard var url = URLComponents(url: base, resolvingAgainstBaseURL: false),
              route.scheme == nil, route.host == nil, route.fragment == nil else { throw URLError(.badURL) }
        let separator = url.percentEncodedPath.hasSuffix("/") ? "" : "/"
        url.percentEncodedPath += separator + route.percentEncodedPath.drop(while: { $0 == "/" })
        url.percentEncodedQuery = route.percentEncodedQuery
        if !query.isEmpty {
            var fields = URLComponents()
            fields.queryItems = query
            // Les serveurs qui décodent un formulaire lisent un « + » nu comme une espace.
            let encoded = fields.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            url.percentEncodedQuery = [route.percentEncodedQuery, encoded].compactMap { $0 }.joined(separator: "&")
        }
        guard let result = url.url else { throw URLError(.badURL) }
        return result
    }

    /// Une pochette : l'adresse donnée par le serveur, sinon celle de l'album sur MusicBrainz.
    /// Les identifiants locaux sont aussi des UUID : ne passer en `album` qu'un identifiant MusicBrainz.
    static func cover(_ url: String?, album mbid: String?) -> String? {
        if let url, !url.isEmpty { return url }
        guard let mbid, UUID(uuidString: mbid) != nil else { return nil }
        return prefix + "/covers/release-group/\(mbid)?size=500"
    }

    /// La pochette d'un album de la discothèque : son image à lui (dossier ou fichier).
    static func artwork(album id: String, version: Int? = nil) -> String {
        prefix + "/library/albums/\(id)/artwork?size=500" + (version.map { "&v=\($0)" } ?? "")
    }
}
