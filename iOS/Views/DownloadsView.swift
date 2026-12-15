import SwiftUI

/// Les téléchargements, comme la page du web : ce qui arrive, ce qui est
/// arrivé, ce qui a échoué, et les fichiers mis de côté pour vérification.
/// La liste se rafraîchit seule tant qu'elle est à l'écran.
struct DownloadsView: View {
    enum Filter: String, CaseIterable {
        case active = "En cours"
        case done = "Arrivés"
        case failed = "Échecs"
        case held = "À vérifier"
        case unknown = "Autres"

        /// La pastille de la puce, aux couleurs des états.
        var color: Color {
            switch self {
            case .active: .sky
            case .done: .sage
            case .failed: .red
            case .held: .yellow
            case .unknown: .secondary
            }
        }
    }

    @Environment(\.client) private var client
    @State private var filter = Filter.active
    @State private var tasks: [JSON]?
    @State private var held: [JSON]?
    @State private var tasksError: String?
    @State private var heldError: String?
    @State private var alert: ServerAlert?
    /// Le champ de l'en-tête : filtre par titre ou artiste, sans requête.
    @State private var query = ""
    /// « album », « track » ; vide : tout. Le serveur ne donne pas de genre : pas de puces de genre.
    @State private var kind = ""
    /// Par titre, ou dans l'ordre du serveur (les plus récents d'abord).
    @AppStorage("downloadsByTitle") private var byTitle = false
    @AppStorage("downloadsAscending") private var ascending = false
    @AppStorage("downloadsAsList") private var asList = true

    @State private var refresh = RefreshCoordinator()

    private var filters: [Filter] {
        let hasUnknown = tasks?.contains { DownloadStatus($0["status"]?.string ?? "").category == .unknown } == true
        return Filter.allCases.filter { $0 != .unknown || hasUnknown || filter == .unknown }
    }

    var body: some View {
        content
            .pageBackground()
            .serverAlert($alert)
            .periodicRefresh(every: .seconds(3), using: refresh) { await load() }
    }

    private var rowLayout: CollectionRowLayout { filter == .held ? .text : .square(52) }

    @ViewBuilder
    private var content: some View {
        let source = items
        let rows = shown(source)
        let state = pageStatus(source, rows)
        #if os(tvOS)
        List {
            FilterChips(options: filters.map { ($0.rawValue, $0.rawValue) },
                        selection: Binding(get: { filter.rawValue }, set: { filter = Filter(rawValue: $0) ?? .active }))
                .bareRow()
            ForEach(rows) { row($0) }
        }
        .listStyle(.plain)
        .overlay {
            if state.isLoading { SkeletonList() } else { state }
        }
        .navigationTitle("Téléchargements")
        .toolbar { Menu { bulkActions } label: { Image(systemName: "ellipsis.circle") } }
        #else
        CollectionPage("Téléchargements", items: rows, status: state,
                       query: $query, prompt: "Rechercher dans les téléchargements",
                       recent: "Récents", byTitle: $byTitle, ascending: $ascending, asList: $asList,
                       layout: .album, format: .square, rowLayout: rowLayout, swipeActions: true) {
            FilterBar {
                ForEach(filters, id: \.self) { item in
                    FilterChip(item.rawValue, selected: filter == item, dot: item.color) { filter = item }
                }
                FilterBarDivider()
                FilterChip("Tout", selected: kind.isEmpty) { kind = "" }
                FilterChip("Albums", selected: kind == "album") { kind = "album" }
                FilterChip("Plages", selected: kind == "track") { kind = "track" }
            }
        } row: { entry in
            row(entry)
        } card: { entry in
            card(entry)
        } actions: {
            Menu { bulkActions } label: { GlassCircleIcon("ellipsis") }
                .compactMenu()
                .accessibilityLabel("Actions")
        }
        #endif
    }

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        if entry.isHeld { heldRow(entry.item) } else { taskRow(entry.item) }
    }

    #if !os(tvOS)
    @ViewBuilder private func card(_ entry: Entry) -> some View {
        let item = entry.item
        let artist = item["artist_name"]?.string ?? ""
        if entry.isHeld {
            card(cover: nil, title: Self.title(held: item), subtitle: artist) { heldDetails(item) }
                .contextMenu { heldActions(item) }
        } else {
            card(cover: DroppedNeedle.cover(nil, album: item["release_group_mbid"]?.string),
                 title: Self.title(task: item), subtitle: artist) { taskDetails(item) }
                .contextMenu { taskActions(item) }
        }
    }

    private func card(cover: String?, title: String, subtitle: String, @ViewBuilder details: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Cover(path: cover, size: nil, radius: 8)
            Text(title).font(.subheadline.weight(.medium)).oneLine()
            Text(subtitle).font(.caption).foregroundStyle(.secondary).oneLine()
            details()
        }
        .contentShape(.rect)
    }
    #endif

    private func pageStatus(_ source: [Entry], _ rows: [Entry]) -> CollectionStatus {
        if !rows.isEmpty { return .content }
        if !source.isEmpty { return .filtered { query = ""; kind = "" } }
        if let message = filter == .held ? heldError : tasksError {
            return .failed("Impossible de charger", description: message)
        }
        if (filter == .held ? held : tasks) == nil { return .loading }
        return .empty(Self.empty(filter), systemImage: "arrow.down.circle")
    }

    /// Les actions de toute la liste : dans l'en-tête, ou la barre sur Apple TV.
    @ViewBuilder
    private var bulkActions: some View {
        Button("Réessayer tous les échecs", systemImage: "arrow.clockwise") { run("/downloads/retry-all-failed") }
        Button("Arrêter les nouveaux essais", systemImage: "stop.circle") { run("/downloads/stop-all-retries") }
        Button("Revérifier les fichiers mis de côté", systemImage: "checkmark.seal") { run("/downloads/held/reverify") }
        Button("Nettoyer la liste", systemImage: "trash", role: .destructive) { run("/downloads/clear") }
    }

    /// L'identifiant du serveur reste attaché à la bonne ligne quand le tri ou sa progression change.
    private struct Entry: Identifiable {
        let id: String
        let item: JSON
        let isHeld: Bool

        static func serverID(_ item: JSON) -> String? {
            if let key = item["id"]?.string, !key.isEmpty { return key }
            guard let number = item["id"]?.number, let key = Int(exactly: number) else { return nil }
            return String(key)
        }

        init(_ item: JSON, held: Bool, index: Int) {
            self.item = item
            isHeld = held
            let key = Self.serverID(item)
            let source = held ? "held" : "task"
            id = key.map { "\(source):\($0)" } ?? "\(source)-missing:\(index)"
        }
    }

    /// L'état choisi, avant la recherche et le type.
    private var items: [Entry] {
        let isHeld = filter == .held
        let source = (isHeld ? held : tasks) ?? []
        return source.enumerated().compactMap { index, item in
            let status = DownloadStatus(item["status"]?.string ?? "")
            let matches = switch filter {
            case .active: status.category == .active
            case .done: status.category == .done
            case .failed: status.category == .failed
            case .unknown: status.category == .unknown
            case .held: true
            }
            return matches ? Entry(item, held: isHeld, index: index) : nil
        }
    }

    /// L'état choisi, filtré par type et par la recherche, puis trié.
    private func shown(_ items: [Entry]) -> [Entry] {
        let search = query.trimmingCharacters(in: .whitespaces)
        func title(_ entry: Entry) -> String {
            entry.isHeld ? Self.title(held: entry.item) : Self.title(task: entry.item)
        }
        let found = items.filter { entry in
            let item = entry.item
            // Une plage seule a son titre de plage ; un envoi mis de côté sans album, aussi.
            let track = entry.isHeld ? item["album_title"]?.string == nil : item["track_title"]?.string != nil
            return (kind.isEmpty || (kind == "track") == track)
                && (search.isEmpty || title(entry).localizedStandardContains(search)
                    || (item["artist_name"]?.string ?? "").localizedStandardContains(search))
        }
        guard byTitle else { return ascending ? found.reversed() : found }
        return found.sorted {
            let order = title($0).localizedStandardCompare(title($1))
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private static func title(task: JSON) -> String {
        task["track_title"]?.string ?? task["album_title"]?.string ?? ""
    }

    private static func title(held item: JSON) -> String {
        let first = item["files"]?.array?.first
        return item["album_title"]?.string ?? first?["track_title"]?.string ?? first?["original_name"]?.string ?? "Fichier"
    }

    private func taskRow(_ task: JSON) -> some View {
        MediaRow(title: Self.title(task: task), subtitle: task["artist_name"]?.string,
                 spacing: rowLayout.spacing, titleFont: .body) {
            Cover(path: DroppedNeedle.cover(nil, album: task["release_group_mbid"]?.string), size: rowLayout.width, radius: 6)
        } detail: {
            taskDetails(task)
        }
        .listRowBackground(Color.clear)
        .rowActions { taskActions(task) }
    }

    /// L'état et la source, la progression, l'erreur.
    @ViewBuilder
    private func taskDetails(_ task: JSON) -> some View {
        let status = task["status"]?.string ?? ""
        let state = DownloadStatus(status)
        HStack(spacing: 6) {
            Pill(text: state.title, color: state.tint.color)
            Text(task["source"]?.string?.capitalized ?? "").font(.caption).foregroundStyle(.secondary)
        }
        if status == "downloading", let progress = task["progress_percent"]?.number {
            ProgressView(value: progress, total: 100).tint(Color.sage)
        }
        if let message = task["error_message"]?.string, !message.isEmpty {
            Text(message).font(.caption).foregroundStyle(.yellow).lineLimit(2)
        }
    }

    @ViewBuilder
    private func taskActions(_ task: JSON) -> some View {
        if let id = Entry.serverID(task) {
            switch DownloadStatus(task["status"]?.string ?? "").action {
            case .manage:
                Button("Annuler", role: .destructive) { run("/downloads/tasks/\(id)/cancel") }
                if task["has_next_source"]?.bool == true {
                    Button("Autre source") { run("/downloads/tasks/\(id)/next-source") }.tint(.indigo)
                }
            case .retry:
                Button("Réessayer") { run("/downloads/tasks/\(id)/retry") }.tint(.base300)
            case .none: EmptyView()
            }
        }
    }

    /// Un envoi mis de côté : un album ou une plage, avec ses fichiers et la raison de l'attente.
    private func heldRow(_ item: JSON) -> some View {
        let files = item["files"]?.array ?? []
        let subtitle = [item["artist_name"]?.string, files.count > 1 ? "\(files.count) fichiers" : nil]
            .compactMap(\.self).joined(separator: " · ")
        return MediaRow(title: Self.title(held: item), subtitle: subtitle, spacing: rowLayout.spacing, titleFont: .body) {
            EmptyView()
        } detail: {
            heldDetails(item)
        }
        .listRowBackground(Color.clear)
        .rowActions { heldActions(item) }
    }

    /// La raison de l'attente.
    private func heldDetails(_ item: JSON) -> some View {
        let first = item["files"]?.array?.first
        return Text(first?["reason_text"]?.string ?? first?["reason_detail"]?.string ?? "")
            .font(.caption).foregroundStyle(.yellow).lineLimit(2)
    }

    @ViewBuilder
    private func heldActions(_ item: JSON) -> some View {
        if let id = Entry.serverID(item) {
            // Sans liste de fichiers, l'action vaut pour tous ceux de l'envoi.
            Button("Écarter", role: .destructive) { run("/held/\(id)/discard", body: .object([:])) }
            Button("Importer") { run("/held/\(id)/import", body: .object([:])) }.tint(.base300)
            Button("Revérifier") { run("/held/\(id)/recheck", body: .object([:])) }.tint(.indigo)
        }
    }

    private func load() async {
        async let tasks: Void = load(held: false)
        async let held: Void = load(held: true)
        _ = await (tasks, held)
    }

    /// Une panne ou une réponse lente sur une source ne masque pas l'autre.
    private func load(held isHeld: Bool) async {
        do {
            let response = try await client.json("GET", isHeld ? "/held" : "/downloads/tasks?page_size=100")
            guard let entries = response[isHeld ? "entries" : "items"]?.array else { throw URLError(.cannotParseResponse) }
            guard client.cache.isValid, !Task.isCancelled else { return }
            if isHeld {
                if held != entries { held = entries }
                if heldError != nil { heldError = nil }
            } else {
                if tasks != entries { tasks = entries }
                if tasksError != nil { tasksError = nil }
            }
        } catch {
            guard client.cache.isValid, !Task.isCancelled else { return }
            if isHeld { heldError = error.localizedDescription } else { tasksError = error.localizedDescription }
        }
    }

    private func run(_ path: String, body: JSON? = nil) {
        Task {
            do {
                _ = try await client.json("POST", path, body: body)
                guard client.cache.isValid, !Task.isCancelled else { return }
                await refresh.run { await load() }
            } catch {
                guard client.cache.isValid, !Task.isCancelled else { return }
                alert = ServerAlert(title: "Téléchargements", message: error.localizedDescription)
            }
        }
    }

    private static func empty(_ filter: Filter) -> String {
        switch filter {
        case .active: "Rien en route"
        case .done: "Rien d'arrivé récemment"
        case .failed: "Aucun échec"
        case .held: "Rien à vérifier"
        case .unknown: "Aucun autre état"
        }
    }
}

private extension DownloadStatus.Tint {
    var color: Color {
        switch self {
        case .sky: .sky
        case .sage: .sage
        case .yellow: .yellow
        case .red: .red
        case .neutral: .secondary
        }
    }
}
