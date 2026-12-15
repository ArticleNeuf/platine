import SwiftUI

/// La TV et le mobile publient les mêmes rubriques à mesure de leur arrivée.
/// Seul le mobile demande les concerts. Une panne conserve la dernière réponse valide.
@Observable @MainActor
final class ArtistDetails {
    private(set) var info: Artist?
    private(set) var infoLoaded = false
    private(set) var discography: Discography? {
        didSet {
            owned = discography.map { ($0.albums + $0.eps + $0.singles).filter { $0.inLibrary == true } } ?? []
        }
    }
    private(set) var owned: [Release] = []
    private(set) var topSongs: [TopSong]?
    private(set) var topAlbums: [TopAlbum] = []
    private(set) var similar: [SimilarArtist]?
    private(set) var concerts: Concerts?
    private(set) var bio: String??
    private(set) var tracks: [Track]?
    private(set) var ownedKeys = Set<String>()
    private(set) var followed = false
    private var followVersion = 0
    private var updatingFollow = false



    private func current(_ client: DroppedNeedle) -> Bool {
        !Task.isCancelled && client.cache.isValid && client.revision == Session.shared.revision
    }

    func load(_ artist: ArtistRef, using client: DroppedNeedle, includeConcerts: Bool) async {
        await CachedLoad.run {
            async let info: Void = loadInfo(artist, client)
            async let similar: Void = loadSimilar(artist, client)
            async let bio: Void = loadBio(artist, client)
            async let albums: Void = loadTopAlbums(artist, client)
            async let selection: Void = loadSelection(artist, client)
            async let events: Void = loadConcerts(client, enabled: includeConcerts)
            _ = await (info, similar, bio, albums, selection, events)
        }
    }

    private func loadInfo(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        let version = followVersion
        let found = try? await client.artist(artist.id)
        guard current(client), found != nil || !CachedLoad.fromDisk else { return }
        if let found {
            info = found
            if version == 0, followVersion == version { followed = found.followed ?? false }
        }
        infoLoaded = true
    }

    private func loadSimilar(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        let found = try? await client.similarArtists(to: artist.id)
        guard current(client), found != nil || !CachedLoad.fromDisk else { return }
        similar = found?.similarArtists ?? similar ?? []
    }

    private func loadBio(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        let found = try? await client.extended(artist.id)
        guard current(client) else { return }
        if let found { bio = .some(found.description) }
        else if !CachedLoad.fromDisk, bio == nil { bio = .some(nil) }
    }

    private func loadTopAlbums(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        if let found = try? await client.topAlbums(of: artist.id), current(client) { topAlbums = found.albums }
    }

    private func loadConcerts(_ client: DroppedNeedle, enabled: Bool) async {
        guard enabled else { return }
        let version = followVersion
        if let found = try? await client.concerts(), current(client), version == followVersion { concerts = found }
    }

    private func loadSongs(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        let found = try? await client.topSongs(of: artist.id)
        guard current(client), found != nil || !CachedLoad.fromDisk else { return }
        topSongs = found?.songs ?? topSongs ?? []
    }

    private func loadReleases(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        let found = try? await client.releases(of: artist.id)
        guard current(client), found != nil || !CachedLoad.fromDisk else { return }
        discography = found.map(Discography.init) ?? discography ?? Discography()
    }

    private func loadSelection(_ artist: ArtistRef, _ client: DroppedNeedle) async {
        async let songs: Void = loadSongs(artist, client)
        async let releases: Void = loadReleases(artist, client)
        _ = await (songs, releases)
        guard current(client), let topSongs, discography != nil else { return }
        var local = [String: Track]()
        var incomplete = false
        if !topSongs.isEmpty {
            let candidates = Array(owned.prefix(12))
            let batches = await Self.fetchTracks(candidates, artist: artist, client: client)
            guard current(client) else { return }
            for (album, found) in batches {
                guard let found else {
                    incomplete = true
                    continue
                }
                for song in found {
                    let track = song.track(in: album)
                    let key = Discography.titleKey(track.title)
                    if local[key] == nil { local[key] = track }
                }
            }
        }
        guard current(client) else { return }
        if incomplete {
            for track in tracks ?? [] {
                let key = Discography.titleKey(track.title)
                if local[key] == nil { local[key] = track }
            }
        }
        let matched = topSongs.compactMap { local.removeValue(forKey: Discography.titleKey($0.title)) }
        tracks = matched
        ownedKeys = Set(matched.map { Discography.titleKey($0.title) })
    }

    @concurrent
    private static func fetchTracks(_ releases: [Release], artist: ArtistRef,
                                    client: DroppedNeedle) async -> [(LocalAlbum, [LocalTrack]?)] {
        await withTaskGroup(of: (Int, LocalAlbum, [LocalTrack]?).self) { group in
            var next = 0
            let limit = min(6, releases.count)
            while next < limit {
                let index = next
                let album = releases[index].album(by: artist)
                next += 1
                group.addTask { (index, album, try? await client.tracks(of: album.musicbrainzId)) }
            }
            var found: [(Int, LocalAlbum, [LocalTrack]?)] = []
            while let entry = await group.next() {
                found.append(entry)
                if next < releases.count && client.cache.isValid && !Task.isCancelled {
                    let index = next
                    let album = releases[index].album(by: artist)
                    next += 1
                    group.addTask { (index, album, try? await client.tracks(of: album.musicbrainzId)) }
                }
            }
            return found.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
    }

    func toggleFollow(_ artist: ArtistRef, using client: DroppedNeedle, includeConcerts: Bool) {
        guard !updatingFollow else { return }
        updatingFollow = true
        followVersion &+= 1
        let wanted = !followed
        followed = wanted
        Task {
            defer { updatingFollow = false }
            let status = try? await client.follow(artist.id, wanted)
            guard current(client) else { return }
            followed = status?.followed ?? !wanted
            await loadConcerts(client, enabled: includeConcerts)
        }
    }
}
