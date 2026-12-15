import Foundation

// MARK: Suivis

nonisolated struct FollowedArtists: Decodable, Sendable {
    let artists: [FollowedArtist]

    init(from decoder: Decoder) throws {
        artists = try decoder.container(keyedBy: AnyKey.self).lossyList(AnyKey("artists"))
    }
}

nonisolated struct FollowedArtist: Decodable, Sendable, Identifiable {
    let mbid: String
    let name: String
    let autoDownload: Bool?
    let imageUrl: String?

    var id: String { mbid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        mbid = try c.decode(String.self, forKey: AnyKey("artist_mbid"))
        name = c.value("name") ?? ""
        autoDownload = c.value("auto_download")
        imageUrl = nil
    }
}

nonisolated struct NewReleases: Decodable, Sendable {
    let items: [NewRelease]
    let total: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = c.lossyList(AnyKey("items"))
        total = c.value("total") ?? items.count
    }
}

nonisolated struct NewRelease: Decodable, Sendable, Identifiable {
    let releaseGroupMbid: String
    let title: String
    let artistName: String
    let artistMbid: String
    let primaryType: String?
    let firstReleaseDate: String?
    let inLibrary: Bool?

    var id: String { releaseGroupMbid }

    var album: LocalAlbum {
        LocalAlbum(musicbrainzId: releaseGroupMbid, name: title, artistName: artistName, artistMbid: artistMbid,
                   year: firstReleaseDate.flatMap { Int($0.prefix(4)) }, trackCount: nil, primaryFormat: nil, coverUrl: nil,
                   releaseGroupMbid: releaseGroupMbid)
    }
}

nonisolated struct Unseen: Decodable, Sendable {
    let count: Int
}

nonisolated struct ConcertCities: Codable, Sendable {
    let items: [ConcertCity]
}

nonisolated struct ConcertCity: Codable, Sendable, Hashable {
    let cityName: String
    let latitude: Double
    let longitude: Double
    var radiusKm: Double
    let countryCode: String?
}

nonisolated struct CitySearch: Decodable, Sendable {
    let items: [CityResult]
}

nonisolated struct CityResult: Decodable, Sendable, Hashable {
    let name: String
    let latitude: Double
    let longitude: Double
    let countryCode: String?
    let country: String?
    let region: String?
}
