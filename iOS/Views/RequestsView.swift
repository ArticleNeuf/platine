import SwiftUI

/// Les demandes : en cours, terminées, et celles que DroppedNeedle relance seul.
/// Les trois listes se chargent ensemble ; changer d'onglet ne recharge rien,
/// pour ne pas faire clignoter l'écran.
struct RequestsView: View {
    @Environment(\.client) private var client
    @State private var tab = RequestTab.active
    @State private var active: [ActiveRequest]?
    @State private var history: [PastRequest]?
    @State private var wanted: [WantedItem]?
    @State private var errors: [RequestTab: String] = [:]
    /// Le champ de l'en-tête : filtre par titre ou artiste, sans requête.
    @State private var query = ""
    /// Par titre, ou dans l'ordre du serveur (les plus récentes d'abord).
    @AppStorage("requestsByTitle") private var byTitle = false
    @AppStorage("requestsAscending") private var ascending = false
    /// En liste, comme avant, ou en grille de pochettes.
    @AppStorage("requestsAsList") private var asList = true

    private enum RequestTab: String, CaseIterable {
        case active = "En cours"
        case history = "Historique"
        case wanted = "Wanted"

        /// La pastille de la puce : de quoi reconnaître l'onglet d'un coup d'œil.
        var color: Color {
            switch self {
            case .active: .sky
            case .history: .sage
            case .wanted: .yellow
            }
        }
    }

    @State private var refresh = RefreshCoordinator()

    var body: some View {
        content
            .pageBackground()
            .periodicRefresh(every: .seconds(5), using: refresh) { await load() }
            .refreshable { await refresh.run { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        let source = entries
        let rows = shown(source)
        let state = pageStatus(source, rows)
        #if os(tvOS)
        List {
            FilterChips(options: RequestTab.allCases.map { ($0.rawValue, $0.rawValue) },
                        selection: Binding(get: { tab.rawValue }, set: { tab = RequestTab(rawValue: $0) ?? .active }))
                .bareRow()
            ForEach(rows) { row($0) }
        }
        .listStyle(.plain)
        .overlay {
            if state.isLoading { SkeletonList() } else { state }
        }
        .navigationTitle("Demandes")
        #else
        CollectionPage("Demandes", items: rows, status: state,
                       query: $query, prompt: "Rechercher dans les demandes",
                       recent: "Récentes", byTitle: $byTitle, ascending: $ascending, asList: $asList,
                       layout: .album, format: .square, rowLayout: .album) {
            FilterBar {
                ForEach(RequestTab.allCases, id: \.self) { item in
                    FilterChip(item.rawValue, selected: tab == item, dot: item.color) { tab = item }
                }
            }
        } row: { entry in
            row(entry)
        } card: { entry in
            card(entry)
        }
        #endif
    }

    private func row(_ entry: RequestEntry) -> some View {
        AlbumRow(cover: entry.cover, title: entry.title, subtitle: entry.artist, detail: entry.detail) {
            accessory(entry)
        }
    }

    #if !os(tvOS)
    /// La pochette, le titre, l'artiste et où en est la demande, en couleur.
    private func card(_ entry: RequestEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Cover(path: entry.cover, size: nil, radius: 8)
            Text(entry.title).font(.subheadline.weight(.medium)).oneLine()
            Text(entry.artist).font(.caption).foregroundStyle(.secondary).oneLine()
            HStack(spacing: 5) {
                Circle().fill(entry.color).frame(width: 7, height: 7)
                Text(entry.detail).lineLimit(1)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(entry.color)
            if let progress = entry.progress {
                ProgressView(value: min(progress, 100), total: 100).tint(.sage)
            } else if entry.transferring {
                ProgressView().progressViewStyle(.linear).tint(.sage)
            }
        }
    }
    #endif

    @ViewBuilder
    private func accessory(_ entry: RequestEntry) -> some View {
        // La barre tourne sans pourcentage quand le client n'en donne pas.
        if let progress = entry.progress {
            VStack(alignment: .trailing, spacing: 3) {
                ProgressView(value: min(progress, 100), total: 100).tint(.sage)
                Text("\(Int(progress)) %").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(width: 70)
        } else if entry.transferring {
            ProgressView().progressViewStyle(.linear).tint(.sage).frame(width: 70)
        } else if entry.inLibrary {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sage)
        }
    }

    private func pageStatus(_ source: [RequestEntry], _ rows: [RequestEntry]) -> CollectionStatus {
        if !rows.isEmpty { return .content }
        if !source.isEmpty { return .filtered { query = "" } }
        // L'onglet actif dépend aussi de l'historique pour les demandes en attente.
        if let message = errors[tab] ?? (tab == .active ? errors[.history] : nil) {
            return .failed("Impossible de charger", description: message)
        }
        switch tab {
        case .active:
            return active == nil || history == nil ? .loading : .empty("Aucune demande en cours", systemImage: "tray")
        case .history:
            return history == nil ? .loading : .empty("Aucune demande", systemImage: "tray")
        case .wanted:
            return wanted == nil ? .loading : .empty("Rien en attente", systemImage: "binoculars")
        }
    }

    /// L'onglet choisi, filtré par la recherche puis trié.
    private func shown(_ entries: [RequestEntry]) -> [RequestEntry] {
        let search = query.trimmingCharacters(in: .whitespaces)
        let found = entries.filter {
            search.isEmpty || $0.title.localizedStandardContains(search) || $0.artist.localizedStandardContains(search)
        }
        guard byTitle else { return ascending ? found.reversed() : found }
        return found.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private var entries: [RequestEntry] {
        let requests: [RequestEntry] = switch tab {
        case .active: running.map { RequestEntry($0) }
        case .history: finished.map { RequestEntry($0) }
        case .wanted: (wanted ?? []).map { RequestEntry($0) }
        }
        // L'historique peut contenir plusieurs demandes pour le même enregistrement.
        // Numéroter avant de trier ou filtrer pour conserver l'identité de chaque ligne.
        var counts: [String: Int] = [:]
        return requests.map { request in
            var entry = request
            counts[request.id, default: 0] += 1
            entry.id = "\(tab.rawValue):\(request.id):\(counts[request.id, default: 0])"
            return entry
        }
    }

    /// Ce qui est en cours : la liste du serveur, plus ce qu'elle omet pour un admin (file d'attente,
    /// import, pause) et qu'on retrouve dans l'historique.
    private var running: [RunningRequest] {
        let listed = active ?? []
        let ids = Set(listed.map(\.musicbrainzId))
        return listed.map(RunningRequest.init)
            + (history ?? []).filter { !ids.contains($0.musicbrainzId) && !RequestStatus.allowsNewRequest($0.status) }
                .map(RunningRequest.init)
    }

    /// L'historique, sans ce qui est encore en cours et déjà affiché dans l'autre onglet.
    private var finished: [PastRequest] {
        (history ?? []).filter { RequestStatus.allowsNewRequest($0.status) }
    }

    private func load() async {
        async let active = client.activeRequests().items
        // L'historique sert aussi à retrouver ce qui n'est plus listé en cours.
        async let history = client.requestHistory(pageSize: 100).items
        async let wanted = client.wanted().items

        // Chaque source peut échouer séparément. Garder sa dernière réponse et les autres onglets.
        do {
            let found = try await active
            try Task.checkCancellation()
            self.active = found
            errors[.active] = nil
        } catch { if !Task.isCancelled { errors[.active] = error.localizedDescription } }
        do {
            let found = try await history
            try Task.checkCancellation()
            self.history = found
            errors[.history] = nil
        } catch { if !Task.isCancelled { errors[.history] = error.localizedDescription } }
        do {
            let found = try await wanted
            try Task.checkCancellation()
            self.wanted = found
            errors[.wanted] = nil
        } catch { if !Task.isCancelled { errors[.wanted] = error.localizedDescription } }
    }
}

/// Une ligne de l'onglet « En cours », qu'elle vienne de la liste ou de l'historique.
private struct RunningRequest: Identifiable {
    let id: String
    let cover: String?
    let title: String
    let artist: String
    let status: String
    let progress: Double?
    let error: String?

    init(_ request: ActiveRequest) {
        id = request.musicbrainzId
        cover = request.coverUrl
        title = request.trackTitle ?? request.albumTitle
        artist = request.artistName
        status = request.status
        progress = request.progress
        error = request.errorMessage
    }

    init(_ request: PastRequest) {
        id = request.musicbrainzId
        cover = request.cover
        title = request.trackTitle ?? request.albumTitle
        artist = request.artistName
        status = request.status
        progress = nil
        error = nil
    }
}

/// Une demande à l'écran, quel que soit son onglet : la même ligne, la même carte, la même recherche.
private struct RequestEntry: Identifiable {
    var id: String
    let cover: String?
    let title: String
    let artist: String
    let detail: String
    var progress: Double?
    var transferring = false
    var inLibrary = false
    /// La couleur de l'état, sur la carte.
    var color: Color = .sky

    init(_ request: RunningRequest) {
        id = request.id
        cover = request.cover
        title = request.title
        artist = request.artist
        detail = request.error ?? RequestStatus.label(request.status)
        progress = request.progress
        transferring = RequestStatus.isTransferring(request.status)
        color = request.error == nil ? .sky : .red
    }

    init(_ request: PastRequest) {
        id = request.musicbrainzId
        cover = request.cover
        title = request.trackTitle ?? request.albumTitle
        artist = request.artistName
        detail = RequestStatus.label(request.status)
        inLibrary = request.inLibrary == true
        color = request.status == "imported" ? .sage : request.status == "incomplete" ? .yellow : .red
    }

    init(_ item: WantedItem) {
        id = item.id
        cover = item.coverUrl
        title = item.albumTitle
        artist = item.artistName
        detail = "\(item.state) · \(item.checkCount) recherches" + (item.lastOutcome.map { " · \($0)" } ?? "")
        color = .yellow
    }
}

/// Les statuts d'une demande, partagés par la page d'album et Demandes.
enum RequestStatus {
    /// Les plages seules encore en route, par enregistrement.
    static func tracks(active: [ActiveRequest], past: [PastRequest]) -> [String: String] {
        let held = past.filter { $0.requestKind == "track" && !allowsNewRequest($0.status) }
        return Dictionary(active.filter { $0.requestKind == "track" }.map { ($0.musicbrainzId, $0.status) }
                          + held.map { ($0.musicbrainzId, $0.status) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Les états finaux, sans fichiers à attendre : on peut redemander.
    static func allowsNewRequest(_ status: String) -> Bool {
        ["failed", "cancelled", "rejected", "importFailed", "importBlocked", "incomplete", "imported"].contains(status)
    }

    /// Des fichiers bougent : la barre de progression a du sens.
    static func isTransferring(_ status: String?) -> Bool {
        status == "downloading" || status == "importing"
    }

    static func label(_ status: String?) -> String {
        switch status {
        case "pending", nil: "Demande envoyée"
        case "queued": "En file d'attente"
        case "awaiting_approval": "En attente de validation"
        case "downloading": "Téléchargement en cours"
        case "importing": "Import dans ta discothèque"
        case "paused": "En pause"
        case "downloadClientUnavailable": "Client de téléchargement indisponible"
        case "imported": "Dans tes bacs"
        case "incomplete": "Incomplet"
        case "importFailed": "Échec de l'import"
        case "importBlocked": "Import bloqué"
        case "failed": "Échec"
        case "cancelled": "Annulée"
        case "rejected": "Refusée"
        default: status?.capitalized ?? ""
        }
    }
}
