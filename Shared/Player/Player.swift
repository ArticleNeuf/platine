import AVFoundation
import Coulisse
import MediaPlayer
import Observation
import UIKit

/// La lecture : une file de pistes, un AVPlayer, et l'écran verrouillé.
@Observable
final class Player {
    /// Le même lecteur pour l'app, Siri et CarPlay.
    static let shared = Player()

    private(set) var queue: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    /// Pourquoi la piste en cours ne joue pas, si elle ne joue pas.
    private(set) var error: String?
    /// Les dernières écoutes, de la plus récente à la plus ancienne, gardées sur l'iPhone.
    /// Les dernières écoutes : un album ou une playlist lancés comptent pour un, pas pour leurs plages.
    /// D'où vient la pile, et les plages qui en font partie.
    @ObservationIgnored private var source: PlaySource?
    @ObservationIgnored private var sourceTracks: Set<String> = []

    /// L'album, la playlist ou la radio de la plage en cours.
    var currentSource: PlaySource? { current.flatMap { sourceTracks.contains($0.id) ? source : nil } }
    private(set) var history: [RecentListen] = []

    enum Repeat: String { case off, all, one }

    /// Répéter rien, toute la pile, ou le morceau en cours.
    var repeatMode: Repeat = Repeat(rawValue: UserDefaults.standard.string(forKey: "repeat") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
            preloadNext()
        }
    }

    /// Le volume de l'app ; celui du système passe par `VolumeBar`.
    var volume: Float = 1 { didSet { player.volume = volume } }

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var upcoming: ArraySlice<Track> { queue.isEmpty ? [] : queue[(index + 1)...] }
    /// La commande manuelle attend un vrai morceau suivant, même pendant le remplissage.
    var canSkipForward: Bool { !upcoming.isEmpty || (repeatMode == .all && queue.count > 1) }

    /// Le morceau en cours, et derrière lui le suivant déjà préparé : il démarre sans blanc.
    @ObservationIgnored private let player = AVQueuePlayer()

    /// La position exacte, à lire à chaque image (la barre de l'Apple TV) : `elapsed` ne bouge que
    /// toutes les 0,5 s.
    var livePosition: Double {
        if let position = pendingSeek.position { return position }
        let time = player.currentTime().seconds
        return time.isFinite ? time : elapsed
    }
    @ObservationIgnored private var preloaded: (id: String, item: AVPlayerItem)?
    /// Le flux du morceau en cours : en panne, la file le retire aussitôt, on le reconnaît par là.
    @ObservationIgnored private var streaming: ObjectIdentifier?
    @ObservationIgnored private var client: DroppedNeedle?
    @ObservationIgnored private var childPlayback = false
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var status: NSKeyValueObservation?
    /// Vrai pendant qu'on tire de nouveaux disques du bac pour la pile.
    private(set) var refilling = false
    @ObservationIgnored private var refill: Task<Void, Never>?
    private var refillPolicy = RefillPolicy.automatic
    var canRetryRefill: Bool { !refilling && refillPolicy == .waiting(after: index) }
    /// Même une reprise du même album ouvre une nouvelle file.
    private var lifetime = PlaybackLifetime()
    var queueGeneration: UUID { lifetime.revision }

    func acceptsArrival(_ generation: UUID, anchor: Track) -> Bool {
        lifetime.accepts(generation) && queue.contains(anchor)
    }
    @ObservationIgnored private let presence = PlaybackPresence()
    @ObservationIgnored private var listeners: [DroppedNeedle] = []
    /// Le début de l'écoute en cours et si elle est déjà envoyée au scrobbling.
    @ObservationIgnored private var listenStart = Date.now
    @ObservationIgnored private var scrobbled = false
    /// La musique jouait quand iOS l'a coupée.
    @ObservationIgnored private var interrupted = false
    /// Les reprises après une panne de réseau, pour ce morceau et à cet endroit.
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var retryPosition: Double = 0
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// La dernière commande reste prioritaire tant que le flux n'est pas prêt.
    @ObservationIgnored private var pendingSeek = PlaybackSeek()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            let id = ObjectIdentifier(item)
            MainActor.assumeIsolated {
                guard let self, self.streaming == id else { return }
                self.finished()
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription
            let transient = Self.isTransient(error)
            let item = (notification.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.fail(message, transient: transient, item: item) }
        }
        // Un appel, Siri ou une alarme coupe le son : on reprend après si iOS le propose.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let began = info?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self else { return }
                if began {
                    self.interrupted = self.isPlaying
                    self.pause()
                } else if self.interrupted, options.contains(.shouldResume) {
                    self.resume()
                }
            }
        }
        // Écouteurs débranchés ou AirPods retirés : on s'arrête, comme Musique.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            MainActor.assumeIsolated { self?.pause() }
        }
        setUpRemoteCommands()
    }

    // MARK: Commandes

    /// Les commandes externes et les réponses tardives passent par le même contrôle.
    private static func canPlay(_ client: DroppedNeedle, child: Bool = false) -> Bool {
        let session = Session.shared
        return client.cache.isValid && session.client?.revision == client.revision && session.isChild == child
    }

    private var active: Bool {
        guard let client else { return false }
        return Self.canPlay(client, child: childPlayback)
    }

    func connect(_ client: DroppedNeedle) {
        let child = Session.shared.isChild
        guard Self.canPlay(client, child: child) else { return }
        if self.client?.revision != client.revision || childPlayback != child {
            if self.client != nil { stop() }
            childPlayback = child
            history = child ? [] : Self.savedHistory(using: client)
        }
        self.client = client
    }

    /// Quitter prend effet immédiatement. Les nouveaux profils entrent au début
    /// de la prochaine piste pour ne pas leur attribuer une écoute déjà entamée.
    func retainCompanions(_ companions: [DroppedNeedle]) {
        guard let client else { return }
        let retained = Set(([client] + companions).map(\.revision))
        listeners.removeAll { !retained.contains($0.revision) }
        presence.retain(retained)
    }

    #if DEBUG
    /// Pour les tests : une file à l'arrêt, sans son ni rien envoyé au serveur (ni présence, ni écoute).
    @ObservationIgnored private var debugSeeded = false

    func debugSeed(_ tracks: [Track]) {
        guard active, !childPlayback else { return }
        debugSeeded = true
        replaceQueue()
        queue = tracks
    }

    /// `-platineScreen player-retry` : une panne au lancement puis une en pleine lecture, sans son ni rien envoyé.
    @ObservationIgnored private var debugBadStreams = 0
    @ObservationIgnored private var debugFailedMidPlay = false
    @ObservationIgnored private var debugFirstAfterRetry: Double?

    func debugRetryTest(_ tracks: [Track], using client: DroppedNeedle) {
        guard Self.canPlay(client) else { return }
        debugSeeded = true
        debugBadStreams = 2
        volume = 0
        self.client = client
        replaceQueue()
        queue = tracks
        index = 0
        load()
    }
    #endif

    func play(_ tracks: [Track], from index: Int = 0, source: PlaySource? = nil, using client: DroppedNeedle) {
        guard Self.canPlay(client) else { return }
        start(tracks, from: index, source: source, using: client)
    }

    /// Seules les listes reçues de la discothèque du profil enfant entrent ici.
    func playChildLibrary(_ tracks: [Track], from index: Int, using client: DroppedNeedle) {
        guard Self.canPlay(client, child: true) else { return }
        start(tracks, from: index, source: nil, using: client)
    }

    private func start(_ tracks: [Track], from index: Int, source: PlaySource?, using client: DroppedNeedle) {
        guard tracks.indices.contains(index) else { return }
        connect(client)
        replaceQueue()
        self.source = source
        sourceTracks = Set(tracks.map(\.id))
        queue = tracks
        self.index = index
        load()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        // Platine vide : on pose le premier disque du bac.
        guard active else { return }
        guard current != nil else {
            if !childPlayback { Task { await playCrate() } }
            return
        }
        // Après une erreur, « lecture » retente le chargement.
        if error != nil { return load() }
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        guard canSkipForward else { return }
        jump(to: upcoming.isEmpty ? 0 : index + 1)
    }

    /// Comme partout : au début du morceau on revient au précédent, sinon on le reprend.
    func previous() {
        guard elapsed < 3, index > 0 else { return seek(to: 0) }
        index -= 1
        load()
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, current != nil else { return }
        elapsed = max(0, duration > 0 ? min(seconds, duration) : seconds)
        if retries > 0 { retryPosition = elapsed }
        pendingSeek.request(elapsed)
        applySeekIfReady()
        updateNowPlaying()
    }

    private func applySeekIfReady() {
        guard retryTask == nil, let item = player.currentItem, item.status == .readyToPlay,
              ObjectIdentifier(item) == streaming, let target = pendingSeek.begin() else { return }
        let id = ObjectIdentifier(item)
        player.seek(to: CMTime(seconds: target.seconds, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.streaming == id else { return }
                self.pendingSeek.finish(target)
            }
        }
    }

    // MARK: File d'attente

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        self.index = index
        load()
    }

    /// Les positions sont celles de `upcoming`, comme dans la liste « À suivre ».
    func removeUpcoming(at offsets: IndexSet) {
        guard offsets.allSatisfy({ $0 < upcoming.count }) else { return }
        queue.remove(atOffsets: IndexSet(offsets.map { $0 + index + 1 }))
        preloadNext()
    }

    func moveUpcoming(from offsets: IndexSet, to destination: Int) {
        guard (0...upcoming.count).contains(destination), offsets.allSatisfy({ $0 < upcoming.count }) else { return }
        queue.move(fromOffsets: IndexSet(offsets.map { $0 + index + 1 }), toOffset: destination + index + 1)
        preloadNext()
    }

    /// « À la fin de la pile ».
    func enqueue(_ tracks: [Track], using client: DroppedNeedle) {
        guard Self.canPlay(client) else { return }
        guard current != nil, self.client?.cache.revision == client.cache.revision else { return play(tracks, using: client) }
        refillPolicy = .automatic
        queue += tracks
        preloadNext()
    }

    /// « Lire ensuite » : juste après le morceau en cours.
    func playNext(_ tracks: [Track], using client: DroppedNeedle) {
        guard Self.canPlay(client) else { return }
        guard current != nil, self.client?.cache.revision == client.cache.revision else { return play(tracks, using: client) }
        refillPolicy = .automatic
        queue.insert(contentsOf: tracks, at: index + 1)
        preloadNext()
    }

    /// En fin de pile, on puise dans le bac sauf si l'utilisateur vient de la vider.
    func refillIfNeeded(manual: Bool = false) {
        guard current != nil, upcoming.count < 5, !refilling, let client, Self.canPlay(client),
              refillPolicy.allows(at: index, manual: manual) else { return }
        let generation = queueGeneration
        refilling = true
        refill = Task {
            defer {
                if queueGeneration == generation {
                    refilling = false
                    refill = nil
                }
            }
            let crate = try? await client.crate()
            guard !Task.isCancelled, Self.canPlay(client), lifetime.accepts(generation), upcoming.count < 5 else { return }
            let additions = refillPolicy.additions(crate?.items.map(\.track), to: queue, at: index)
            guard !additions.isEmpty else { return }
            let needsPreload = upcoming.isEmpty && repeatMode != .one
            queue += additions
            if needsPreload { preloadNext() }
        }
    }

    private func replaceQueue(stopping: Bool = false) {
        if stopping { lifetime.stop() } else { lifetime.begin() }
        refill?.cancel()
        refill = nil
        refilling = false
        refillPolicy = .automatic
        RadioArrivals.shared.cancel()
    }

    func clearUpcoming() {
        guard current != nil else { return }
        replaceQueue()
        refillPolicy = .disabled
        queue.removeSubrange((index + 1)...)
        preloadNext()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
    }

    func shuffleUpcoming() {
        guard index + 1 < queue.count else { return }
        queue[(index + 1)...].shuffle()
        preloadNext()
    }

    func stop() {
        replaceQueue(stopping: true)
        streaming = nil
        status = nil
        interrupted = false
        pendingSeek = PlaybackSeek()
        retryTask?.cancel()
        retryTask = nil
        presence.retain([])
        listeners = []
        player.removeAllItems()
        preloaded = nil
        queue = []
        index = 0
        source = nil
        sourceTracks = []
        artwork = nil
        client = nil
        childPlayback = false
        history = []
        elapsed = 0
        duration = 0
        error = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Interne

    private func load() {
        guard active, let track = current, let client else { return }
        retryTask?.cancel()
        retryTask = nil
        retries = 0
        pendingSeek = PlaybackSeek()
        startStream(of: track, using: client)
        error = nil
        elapsed = 0
        duration = track.duration ?? 0
        beginListening(to: track, using: client)
        refillIfNeeded()
        artwork = nil
        try? AVAudioSession.sharedInstance().setActive(true)
        resume()

        guard let path = track.cover else { return }
        let revision = client.cache.revision
        Task {
            guard let image = await Cover.load(path, client: client), client.cache.isValid, !Task.isCancelled,
                  revision == self.client?.cache.revision, current == track else { return }
            artwork = Self.artwork(image)
            updateNowPlaying()
        }
    }

    private func startStream(of track: Track, using client: DroppedNeedle) {
        let item: AVPlayerItem
        if let preloaded, preloaded.id == track.id, player.items().contains(preloaded.item) {
            // Déjà derrière le morceau en cours (ou déjà passé devant, à la fin naturelle).
            item = preloaded.item
            if player.currentItem !== item { player.advanceToNextItem() }
        } else {
            item = Self.item(for: track, using: client)
            #if DEBUG
            if debugBadStreams > 0, let refused = URL(string: "http://127.0.0.1:9/") {
                debugBadStreams -= 1
                player.removeAllItems()
                player.insert(AVPlayerItem(url: refused), after: nil)
                return observe(player.currentItem!)
            }
            #endif
            player.removeAllItems()
            player.insert(item, after: nil)
        }
        self.preloaded = nil
        observe(item)
        preloadNext()
    }

    private static func item(for track: Track, using client: DroppedNeedle) -> AVPlayerItem {
        // ponytail: clé AVURLAsset non documentée mais répandue ; un AVAssetResourceLoader si Apple la retire.
        let url = client.streamURL(track.id)
        if url.isFileURL { return AVPlayerItem(url: url) }
        let options: [String: Any] = Demo.isDemo(client.server)
            ? [AVURLAssetOverrideMIMETypeKey: "audio/mpeg"]
            : ["AVURLAssetHTTPHeaderFieldsKey": client.authHeaders]
        let asset = AVURLAsset(url: url, options: options)
        return AVPlayerItem(asset: asset)
    }

    /// Prépare derrière le morceau en cours celui qui suivra (le même, en répétition d'un seul).
    /// À rappeler quand la file change : un morceau préparé qui n'est plus le bon serait joué.
    private func preloadNext() {
        guard active, let current = player.currentItem, let client else { return }
        for item in player.items() where item !== current { player.remove(item) }
        preloaded = nil
        let next = repeatMode == .one ? index : repeatMode == .all && index + 1 >= queue.count ? 0 : index + 1
        if queue.indices.contains(next) {
            let item = Self.item(for: queue[next], using: client)
            player.insert(item, after: current)
            preloaded = (queue[next].id, item)
        }
        // Sans suivant, le lecteur s'arrête sur la fin du morceau au lieu de se vider.
        player.actionAtItemEnd = preloaded == nil ? .pause : .advance
    }

    private func observe(_ item: AVPlayerItem) {
        streaming = ObjectIdentifier(item)
        status = item.observe(\.status, options: [.initial]) { [weak self] item, _ in
            let id = ObjectIdentifier(item)
            if item.status == .readyToPlay {
                Task { @MainActor in
                    guard let self, self.streaming == id else { return }
                    self.applySeekIfReady()
                }
            }
            guard item.status == .failed else { return }
            let message = item.error?.localizedDescription
            let transient = Self.isTransient(item.error)
            Task { @MainActor in self?.fail(message, transient: transient, item: id) }
        }
    }

    /// Une panne de réseau passagère, pas un fichier absent ou illisible. AVFoundation met parfois
    /// l'erreur d'origine en dessous de la sienne.
    nonisolated static func isTransient(_ error: Error?) -> Bool {
        let codes = [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                     NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet]
        var current = error as NSError?
        while let found = current {
            if codes.contains(found.code) { return true }
            current = found.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// La fin naturelle d'un morceau : la répétition décide de la suite.
    private func finished() {
        switch repeatMode {
        case .one:
            // L'élément préparé devient celui dont on attend les notifications.
            if let copy = preloaded?.item, player.items().contains(copy) {
                if player.currentItem !== copy { player.advanceToNextItem() }
                observe(copy)
            }
            seek(to: 0)
            if let track = current, let client { beginListening(to: track, using: client) }
            resume()
            preloadNext()
        case .all where index + 1 >= queue.count:
            jump(to: 0)
        case .off where upcoming.isEmpty:
            // Seule la fin naturelle remet le dernier morceau au début.
            pause()
            seek(to: 0)
        default:
            next()
        }
    }

    /// Le lecteur d'Apple abandonne dès 9 s sans données, et le serveur a des à-coups : on reprend
    /// au même endroit avant de parler d'erreur.
    private func fail(_ message: String?, transient: Bool, item: ObjectIdentifier?) {
        // Une panne d'un morceau déjà remplacé ne concerne plus personne.
        guard let item, item == streaming else { return }
        guard retryTask == nil else { return }
        // La file a déjà retiré le flux en panne : le morceau préparé derrière ne doit pas partir à sa place.
        streaming = nil
        status = nil
        player.removeAllItems()
        preloaded = nil
        if transient, retries < 3, let track = current, let client {
            retries += 1
            let position = pendingSeek.position ?? elapsed
            retryPosition = position
            pendingSeek.request(position)
            let delay = retries
            #if DEBUG
            print("platine retry \(delay) à \(Int(position)) s")
            #endif
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.active, self.current == track else { return }
                self.retryTask = nil
                self.startStream(of: track, using: client)
                if self.isPlaying { self.player.play() }
            }
            return
        }
        pendingSeek = PlaybackSeek()
        player.pause()
        isPlaying = false
        if let client, Demo.isDemo(client.server) {
            error = "Ce morceau de démo est indisponible."
        } else {
            error = message ?? "Lecture impossible"
        }
        updateNowPlaying()
    }

    private func tick(_ time: CMTime) {
        // Pendant une reprise, le lecteur repart de zéro le temps d'arriver à la position.
        guard current != nil, let streaming, retryTask == nil, pendingSeek.position == nil, time.seconds.isFinite,
              player.currentItem.map(ObjectIdentifier.init) == streaming else { return }
        elapsed = time.seconds
        if retries > 0, elapsed > retryPosition + 15 { retries = 0 }
        #if DEBUG
        if debugSeeded, volume == 0, elapsed > 5, !debugFailedMidPlay {
            debugFailedMidPlay = true
            fail("panne simulée", transient: true, item: player.currentItem.map(ObjectIdentifier.init))
        } else if debugFailedMidPlay {
            let first = debugFirstAfterRetry ?? elapsed
            debugFirstAfterRetry = first
            if elapsed > first + 3 {
                print("platine retry test: \(first >= retryPosition - 1 ? "ok" : "ÉCHEC"), panne à \(Int(retryPosition)) s, reprise à \(Int(first)) s, lecture à \(Int(elapsed)) s")
            }
        }
        #endif
        if let seconds = player.currentItem?.duration.seconds, seconds.isFinite { duration = seconds }
        // La règle de Last.fm et ListenBrainz : plus de 30 s, écoutées à moitié ou 4 min.
        if !scrobbled, duration > 30, elapsed >= min(duration / 2, 240), let track = current {
            scrobbled = true
            var listen = listenFor(track)
            listen.timestamp = Int(listenStart.timeIntervalSince1970)
            for listener in listeners { Task { try? await listener.scrobble(listen) } }
        }
    }

    #if DEBUG
    /// `-platineSeedHistory YES` : un album, une playlist et une plage seule dans les dernières écoutes,
    /// pour les captures. À ne lancer que sur un simulateur de test : l'historique est enregistré.
    func debugSeedHistory(album: Track, playlist: PlaySource) {
        guard active, !childPlayback else { return }
        let albumSource = PlaySource(kind: .album, id: album.albumID ?? "", title: album.album,
                                     subtitle: album.artist, covers: album.cover.map { [$0] } ?? [])
        // L'album posé sur la platine, à l'arrêt et sans son : son bouton doit rester affiché.
        debugSeeded = true
        replaceQueue()
        queue = [album]
        index = 0
        source = albumSource
        sourceTracks = [album.id]
        history = [RecentListen(track: album, source: albumSource),
                   RecentListen(track: album, source: playlist),
                   RecentListen(track: album, source: nil)]
        if let client { Self.saveHistory(history, using: client) }
    }
    #endif

    private static func savedHistory(using client: DroppedNeedle) -> [RecentListen] {
        ProfilePreferences.shared.value(forKey: client.cache.preferenceKey("listens")) ?? []
    }

    private static func saveHistory(_ history: [RecentListen], using client: DroppedNeedle) {
        ProfilePreferences.shared.save(history, forKey: client.cache.preferenceKey("listens")) { client.cache.isValid }
    }

    /// Pose les disques du bac sur la platine.
    func playCrate() async {
        let generation = queueGeneration
        guard let client, Self.canPlay(client) else { return }
        let crate = try? await client.crate()
        guard Self.canPlay(client), !Task.isCancelled, generation == queueGeneration else { return }
        guard let crate, !crate.items.isEmpty else {
            if current == nil { error = crate == nil ? "Bac indisponible. Réessaie." : "Le bac est vide." }
            return
        }
        play(crate.items.map(\.track), using: client)
    }

    private func beginListening(to track: Track, using client: DroppedNeedle) {
        listenStart = .now
        scrobbled = false
        #if DEBUG
        if debugSeeded { scrobbled = true }
        #endif
        let session = Session.shared
        listeners = [client]
        if !childPlayback, session.revision == client.revision { listeners += session.companionClients }
        let listening = listenFor(track)
        for listener in listeners {
            if !childPlayback {
                let primary = listener.revision == client.revision
                // Une playlist ou une radio peut être privée. Seul l'album se partage tel quel.
                let origin = primary || currentSource?.kind == .album ? currentSource : nil
                let recent = RecentListen(track: track, source: origin)
                let previous = primary ? history : Self.savedHistory(using: listener)
                let latest = Array(([recent] + previous.filter { $0.id != recent.id }).prefix(20))
                if primary { history = latest }
                Self.saveHistory(latest, using: listener)
            }

            guard !scrobbled else { continue }
            Task { try? await listener.scrobbleNowPlaying(listening) }
            presence.start(listener.revision) { [weak self] reported in
                await self?.reportPresence(using: listener, reported: reported) ?? reported
            } end: {
                await listener.endPlaybackSession()
            }
        }
    }

    private func listenFor(_ track: Track) -> Listen {
        Listen(trackName: track.title, artistName: track.artist, albumName: track.album,
               durationMs: Int((track.duration ?? duration) * 1000), releaseGroupMbid: track.albumID)
    }

    /// Le web retire la session quand rien ne joue ; on fait pareil.
    private func reportPresence(using client: DroppedNeedle, reported: Bool) async -> Bool {
        #if DEBUG
        guard !debugSeeded else { return reported }
        #endif
        guard let track = current, error == nil else {
            guard reported, (try? await client.clearNowPlaying()) != nil,
                  client.cache.isValid, !Task.isCancelled else { return reported }
            return false
        }
        let report = NowPlayingReport(
            trackName: track.title, artistName: track.artist, albumName: track.album,
            coverUrl: track.cover ?? "", isPaused: !isPlaying,
            progressMs: Int(elapsed * 1000), durationMs: Int(duration * 1000)
        )
        // La requête a pu parvenir au serveur même en cas d'annulation
        // ou de perte de la réponse. L'arrêt doit alors retirer la présence.
        try? await client.reportNowPlaying(report)
        return true
    }

    /// Hors de l'acteur principal : MediaPlayer appelle ce bloc depuis n'importe quel fil.
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.canSkipForward else { return .noSuchContent }
            self.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
    }
}

/// 3:07, comme sur tous les lecteurs.
func clock(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "--:--" }
    return PlaybackProgress.time(seconds)
}

/// D'où vient une pile : un album, une playlist ou une station de radio.
nonisolated struct PlaySource: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case album, playlist, radio }

    let kind: Kind
    let id: String
    let title: String
    let subtitle: String
    let covers: [String]
    /// La graine d'une radio : artiste, album, genre…
    var seedType: String?

    /// Le même disque, quelle que soit la pochette ou le titre retenus par la carte.
    func same(as other: PlaySource?) -> Bool { other?.kind == kind && other?.id == id }
}

/// Une écoute récente : un disque entier ou une plage seule.
nonisolated struct RecentListen: Codable, Hashable, Sendable, Identifiable {
    let track: Track
    let source: PlaySource?

    var id: String { source.map { "\($0.kind.rawValue)-\($0.id)" } ?? track.id }
}
