import SwiftUI

// MARK: Revue

/// Les albums qui attendent une décision : l'identification n'a pas su
/// trancher seule, ou une édition est à confirmer.
struct ReviewPane: View {
    @Environment(\.client) private var client
    @State private var state = "pending"
    @State private var search = ""
    @State private var page: JSON?
    @State private var loadError: String?
    @State private var request = UUID()
    @State private var displayedFilter: JSON?
    @State private var bulkPreview: (action: String, preview: JSON)?
    @State private var retryPreview: JSON?
    @State private var bulkError: String?

    private static let states = [("pending", "À décider"), ("rejected", "Étiquettes gardées"), ("excluded", "Exclus"),
                                 ("resolved", "Résolus"), ("all", "Tous")]

    var body: some View {
        List {
            // Les filtres reposent sur le dégradé, sans carte, comme les rayons de l'Accueil.
            ListFilters(Self.states, selection: $state, search: $search, prompt: "Chercher un album ou un artiste") { Task { await load() } }
            HStack {
                if let total = page?["total"]?.int {
                    Text("^[\(total) album](inflect: true)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if state == "pending", displayedFilter == filter, loadError == nil, (page?["total"]?.int ?? 0) > 0 {
                    Menu {
                        Button("Garder mes étiquettes", systemImage: "tag") { bulk("keep_tagged") }
                        Button("Prendre la meilleure édition", systemImage: "checkmark.seal") { bulk("accept") }
                        Button("Chercher à nouveau", systemImage: "arrow.clockwise") { retryAll() }
                        Button("Retirer de la discothèque", systemImage: "eye.slash", role: .destructive) { bulk("exclude") }
                    } label: {
                        Label("Tout traiter", systemImage: "ellipsis.circle").font(.subheadline)
                    }
                    // Sur Mac, un menu sans style de bouton s'étale en barre grise.
                    .menuStyle(.button).buttonStyle(.glass).fixedSize().pointer()
                }
            }
            .bareRow()

            Section {
                if page == nil || loadError != nil { LoadStatusRow(loadError, retry: load) }
                let items = page?["items"]?.array ?? []
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    NavigationLink { ReviewDetailView(id: item["id"]?.string ?? "") } label: {
                        HStack(spacing: 12) {
                            Cover(path: ReviewDetailView.cover(item), size: 48, radius: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item["album_title"]?.string ?? "").oneLine()
                                Text(item["artist_name"]?.string ?? "").font(.subheadline).foregroundStyle(.secondary).oneLine()
                                Text(item["reason"]?["message"]?.string ?? ReviewDetailView.reason(item["reason_code"]?.string))
                                    .font(.caption).foregroundStyle(.yellow).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            if item["state"]?.string != "pending" {
                                Text(ReviewDetailView.stateName(item["state"]?.string)).font(.caption).foregroundStyle(.secondary)
                            } else if let count = item["candidates"]?.array?.count, count > 0 {
                                Pill(text: "\(count) candidat\(count > 1 ? "s" : "")", color: .sky)
                            }
                        }
                    }
                }
                if items.isEmpty, page != nil, loadError == nil {
                    Text("Aucun album dans cette file.").foregroundStyle(.secondary)
                }
            }
            .settingsRow()
        }
        .task(id: state) { await load() }
        .refreshable { await load() }
        .confirmationDialog("Appliquer à \(bulkPreview?.preview["eligible"]?.int ?? 0) album(s) ?",
                            isPresented: .constant(bulkPreview != nil), titleVisibility: .visible) {
            Button("Appliquer") { applyBulk() }
            Button("Annuler", role: .cancel) { bulkPreview = nil }
        } message: {
            let preview = bulkPreview?.preview
            let skipped = (preview?["skipped"]?.array ?? []).reduce(0) { $0 + ($1["count"]?.int ?? 0) }
            Text("\(preview?["eligible"]?.int ?? 0) concernés sur \(preview?["matched"]?.int ?? 0), \(skipped) laissés de côté. Rien n'a encore changé.")
        }
        .confirmationDialog("Relancer l'identification de \(retryPreview?["started"]?.int ?? 0) album(s) ?",
                            isPresented: .constant(retryPreview != nil), titleVisibility: .visible) {
            Button("Relancer") { retryAll(confirmed: true) }
            Button("Annuler", role: .cancel) { retryPreview = nil }
        } message: {
            Text("Les fichiers sont revérifiés en arrière-plan. La lecture reste disponible.")
        }
        .alert("Action groupée", isPresented: .constant(bulkError != nil)) { Button("OK") { bulkError = nil } } message: { Text(bulkError ?? "") }
    }

    /// Le filtre de la file, tel que le serveur l'attend dans une action groupée.
    private var filter: JSON {
        var filter: [String: JSON] = ["state": .string(state)]
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { filter["search"] = .string(query) }
        return .object(filter)
    }

    private func bulkBody(_ action: String, token: JSON = .null) -> JSON {
        .object(["action": .string(action), "review_ids": .array([]), "filter": filter,
                 "candidate_key": .null, "preview_token": token])
    }

    /// Une action groupée : l'aperçu dit combien d'albums seront touchés, puis on applique.
    private func bulk(_ action: String) {
        let target = filter
        let body = bulkBody(action)
        Task {
            do {
                let value = try await client.json("POST", "/library/reviews/bulk-preview", body: body)
                guard target == filter, target == displayedFilter, !Task.isCancelled else { return }
                bulkPreview = (action, value)
            } catch {
                bulkError = error.localizedDescription
            }
        }
    }

    private func applyBulk() {
        guard let (action, preview) = bulkPreview, displayedFilter == filter else { return }
        let body = bulkBody(action, token: preview["preview_token"] ?? .null)
        bulkPreview = nil
        Task {
            do {
                _ = try await client.json("POST", "/library/reviews/bulk-apply", body: body)
                await load()
            } catch {
                bulkError = error.localizedDescription
            }
        }
    }

    /// Relancer l'identification de toute la file : un aperçu d'abord, puis la tâche de fond.
    private func retryAll(confirmed: Bool = false) {
        guard let target = displayedFilter, target == filter else { return }
        retryPreview = nil
        Task {
            do {
                let result = try await client.json("POST", "/library/reviews/retry-pending", body: .object([
                    "confirm_local_metadata": .bool(false), "filter": target, "scope_ids": .array([]), "preview": .bool(!confirmed),
                ]))
                if confirmed { await load() } else if target == filter, target == displayedFilter { retryPreview = result }
            } catch {
                bulkError = error.localizedDescription
            }
        }
    }

    private func load() async {
        let current = UUID()
        request = current
        let target = filter
        if displayedFilter != target { page = nil }
        var path = "/library/reviews?limit=100&sort=newest&state=\(state)"
        if let encoded = target["search"]?.string?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            path += "&search=\(encoded)"
        }
        do {
            let result = try await client.json("GET", path)
            guard !Task.isCancelled, request == current else { return }
            guard result["items"]?.array != nil else { throw URLError(.cannotParseResponse) }
            page = result
            displayedFilter = target
            loadError = nil
        } catch {
            if !Task.isCancelled, request == current { loadError = error.localizedDescription }
        }
    }
}

/// Un album à revoir : les éditions candidates et leurs preuves par plage, et
/// les décisions possibles, avec les confirmations du web.
struct ReviewDetailView: View {
    let id: String

    @Environment(\.client) private var client
    @Environment(Session.self) private var session
    @State private var review: JSON?
    @State private var loadError: String?
    @State private var confirm: (action: String, title: String, message: String)?
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            if let review {
                let state = review["state"]?.string ?? ""
                Section {
                    HStack(spacing: 14) {
                        Cover(path: Self.cover(review), size: 72, radius: 8)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(review["album_title"]?.string ?? "").font(.headline)
                            Text(review["artist_name"]?.string ?? "").foregroundStyle(.secondary)
                            Text(Self.stateName(state)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Label(review["reason"]?["message"]?.string ?? Self.reason(review["reason_code"]?.string),
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    if let hint = review["reason"]?["action"]?.string, !hint.isEmpty {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .settingsRow()

                let candidates = review["candidates"]?.array ?? []
                if !candidates.isEmpty {
                    Section("Éditions candidates") {
                        ForEach(candidates.indices, id: \.self) { index in
                            candidateRow(candidates[index], selected: review["selected_candidate_key"], pending: state == "pending")
                        }
                    }
                    .settingsRow()
                } else if state == "pending" {
                    Section {
                        Text("Aucune édition candidate. Cherche à nouveau, ou choisis une édition depuis la page de l'album.")
                            .foregroundStyle(.secondary)
                    }
                    .settingsRow()
                }

                Section("Décision") {
                    if state == "pending" {
                        Button("Garder mes étiquettes", systemImage: "tag") { act("keep-tagged") }
                        Button("Retirer la correspondance…", systemImage: "link.badge.minus") {
                            confirm = ("detach", "Retirer la correspondance MusicBrainz ?",
                                       "L'album garde ses propres étiquettes. On peut défaire depuis la page de l'album.")
                        }
                        Button("Décider plus tard", systemImage: "clock") { act("dismiss") }
                        if session.isAdmin {
                            if review["manual_identity"]?.bool != true {
                                Button("Chercher à nouveau", systemImage: "arrow.clockwise") { retry() }
                            }
                            Button("Retirer de la discothèque…", systemImage: "eye.slash", role: .destructive) {
                                confirm = ("exclude", "Retirer cet album de la discothèque ?",
                                           "Il sera masqué de DroppedNeedle et des applis connectées. Les fichiers restent sur le disque et la décision est réversible.")
                            }
                        }
                    } else if state == "excluded", session.isAdmin {
                        Button("Remettre dans la discothèque", systemImage: "arrow.uturn.backward") { act("restore") }
                    } else {
                        Button("Rouvrir", systemImage: "arrow.uturn.backward") { act("reopen") }
                    }
                }
                .settingsRow()
            } else {
                LoadStatusRow(loadError, retry: load).settingsRow()
            }
        }
        .settingsStyle()
        .navigationTitle("Revue")
        .inlineTitle()
        .confirmationDialog(confirm?.title ?? "", isPresented: .constant(confirm != nil), titleVisibility: .visible) {
            Button("Confirmer", role: confirm?.action == "exclude" ? .destructive : nil) {
                if let action = confirm?.action { act(action) }
                confirm = nil
            }
            Button("Annuler", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm?.message ?? "")
        }
        .serverAlert($alert)
        .task { await load() }
    }

    private func candidateRow(_ candidate: JSON, selected: JSON?, pending: Bool) -> some View {
        let fit = candidate["supported_tracks"]?.int ?? 0
        let total = candidate["track_evidence"]?.array?.count ?? 0
        let contradictions = candidate["contradictory_tracks"]?.int ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Cover(path: DroppedNeedle.cover(nil, album: candidate["release_group_mbid"]?.string), size: 52, radius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate["album_title"]?.string ?? "").oneLine()
                    Text([candidate["album_artist_name"]?.string, total > 0 ? "\(fit) plages sur \(total) concordent" : nil,
                          contradictions > 0 ? "\(contradictions) ne collent pas" : nil]
                        .compactMap(\.self).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    Text("Score \(candidate["score"]?.number ?? 0, format: .number.precision(.fractionLength(2)))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if candidate["candidate_key"] == selected, selected != nil, selected != .null {
                    Pill(text: "Choisie", color: .sage)
                }
            }
            if pending {
                Button("Prendre cette édition") { choose(candidate) }.buttonStyle(.bordered).pointer()
            }
        }
    }

    private var revision: JSON { review?["row_revision"] ?? .null }

    private func act(_ action: String) {
        send("/library/reviews/\(id)/\(action)", ["expected_revision": revision])
    }

    private func retry() {
        send("/library/reviews/\(id)/retry", ["expected_revision": revision, "confirm_local_metadata": .bool(false),
                                              "idempotency_key": .string(UUID().uuidString.lowercased())])
    }

    private func choose(_ candidate: JSON) {
        send("/library/reviews/\(id)/approve", ["expected_revision": revision, "candidate_key": candidate["candidate_key"] ?? .null])
    }

    private func send(_ path: String, _ body: [String: JSON]) {
        Task {
            do {
                _ = try await client.json("POST", path, body: .object(body))
                alert = ServerAlert(title: "Décision enregistrée", message: "")
            } catch {
                alert = ServerAlert(title: "Décision refusée", message: error.localizedDescription)
            }
            await load()
        }
    }

    private func load() async {
        do {
            let value = try await client.json("GET", "/library/reviews/\(id)")
            guard !Task.isCancelled else { return }
            guard case .object = value else { throw URLError(.cannotParseResponse) }
            review = value
            loadError = nil
        } catch {
            if !Task.isCancelled {
                review = nil
                loadError = error.localizedDescription
            }
        }
    }

    /// La pochette de la meilleure candidate : la revue ne porte plus d'identité à elle.
    static func cover(_ review: JSON) -> String? {
        let candidates = review["candidates"]?.array ?? []
        let selected = candidates.first { $0["candidate_key"] == review["selected_candidate_key"] }
        return DroppedNeedle.cover(nil, album: (selected ?? candidates.first)?["release_group_mbid"]?.string)
    }

    static func stateName(_ state: String?) -> String {
        ["pending": "À décider", "approved": "Résolu", "dismissed": "Pour plus tard", "rejected": "Étiquettes gardées",
         "excluded": "Exclu"][state ?? ""] ?? (state ?? "")
    }

    static func reason(_ code: String?) -> String {
        let code = code?.uppercased()
        return [
            "NO_CANDIDATE": "Aucun résultat externe", "AMBIGUOUS": "Plusieurs sorties aussi probables",
            "CONTRADICTORY": "Les plages se contredisent", "EDITION_UNCERTAIN": "Édition à confirmer",
            "MAX_DEFERRALS_EXCEEDED": "Limite d'essais atteinte", "SUBJECT_NOT_AVAILABLE": "Album plus disponible",
            "RELEASE_TYPE_REQUIRES_CONFIRMATION": "Compilation ou live à confirmer", "UNSAFE_RELEASE_TYPE": "Compilation ou live à confirmer",
            "NO_EXTERNAL_RESULT": "Aucun résultat externe", "INVALID_EMBEDDED_IDS": "Identifiants intégrés invalides",
            "CONFLICTING_TRACK_EVIDENCE": "Les plages se contredisent", "MULTIPLE_LIKELY_RELEASES": "Plusieurs sorties probables",
            "INCOMPLETE_SUPPORT": "Preuves incomplètes", "UNKNOWN_EXTRAS": "Plages en trop inconnues",
        ][code ?? ""] ?? (code.map { $0.replacingOccurrences(of: "_", with: " ").lowercased().capitalized(with: nil) } ?? "")
    }
}
