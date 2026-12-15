import SwiftUI

// MARK: Activité

struct ActivityPane: View {
    @Environment(\.client) private var client
    @State private var activity: JSON?
    @State private var current: JSON?
    @State private var runs: [JSON] = []
    @State private var settings: JSON?
    @State private var stopping: JSON?
    @State private var alert: ServerAlert?
    @State private var loadError: String?
    @State private var refresh = RefreshCoordinator()

    var body: some View {
        List {
            Section("En cours") {
                let work = (activity?["work_items"]?.array ?? []).filter { $0["synthetic"]?.bool != true }
                if loadError != nil || activity == nil {
                    LoadStatusRow(loadError) { await refresh.run { await load() } }
                }
                if activity != nil, work.isEmpty, loadError == nil {
                    Text("Rien ne tourne en ce moment.").foregroundStyle(.secondary)
                }
                ForEach(work.indices, id: \.self) { index in workRow(work[index]) }
            }
            .settingsRow()

            if let run = current?["active"], run != .null {
                Section("Analyse") { scanCard(run) }.settingsRow()
            }

            if let identification = (activity?["items"]?.array ?? []).first(where: { $0["kind"]?.string == "identification" }) {
                Section("Identification") { identificationCard(identification) }.settingsRow()
            }

            Section {
                // Bouton par bouton : sur Mac, le sens interdit se pose sur ce qui se clique.
                let off = settings?["policy_revision"]?.string == nil || settings?["enabled"]?.bool == false
                Button("Analyser les changements", systemImage: "magnifyingglass") { scan("incremental") }.clickDisabled(off)
                Button("Réanalyser tous les fichiers", systemImage: "arrow.clockwise") { scan("rescan_files") }.clickDisabled(off)
            }
            .settingsRow()

            Section("Analyses récentes") {
                ForEach(runs.indices, id: \.self) { index in
                    NavigationLink { RunDetailView(run: runs[index]) } label: { runRow(runs[index]) }
                }
            }
            .settingsRow()
        }
        .confirmationDialog("Arrêter cette analyse ?", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
                            titleVisibility: .visible, presenting: stopping) { run in
            Button("Arrêter l'analyse", role: .destructive) { control("stop", run) }
            Button("Continuer l'analyse", role: .cancel) {}
        } message: { _ in
            Text("Les fichiers déjà indexés restent disponibles. Le travail inachevé est abandonné ; la prochaine analyse compare à nouveau la discothèque.")
        }
        .serverAlert($alert)
        .periodicRefresh(every: .seconds(2), using: refresh) { await load() }
    }

    private func workRow(_ item: JSON) -> some View {
        let processed = item["processed"]?.number ?? 0
        let total = item["total"]?.number
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.title(item)).font(.headline)
                Spacer()
                Text(LibraryLabels.state(item["state"]?.string)).font(.caption).foregroundStyle(.secondary)
            }
            if let phase = item["phase"]?.string { Text(Self.phase(phase)).font(.subheadline).foregroundStyle(.secondary) }
            if let total, total > 0, item["indeterminate"]?.bool != true {
                ProgressView(value: min(processed, total), total: total).tint(.sage)
                Text("\(Int(processed)) sur \(Int(total))").font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(Self.effect(item["effect"]?.string)).font(.caption)
                .foregroundStyle(item["effect"]?.string == "file_writing" ? Color.yellow : .secondary)
        }
    }

    @ViewBuilder
    private func scanCard(_ run: JSON) -> some View {
        let state = run["state"]?.string ?? ""
        let counters = run["counters"]
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.scanState(state)).font(.headline)
            StatGrid(items: [("Nouveaux", counters?["new_count"]?.int ?? 0), ("Modifiés", counters?["changed_count"]?.int ?? 0),
                             ("Inchangés", counters?["unchanged_count"]?.int ?? 0), ("Exclus", counters?["excluded_count"]?.int ?? 0),
                             ("Manquants", counters?["missing_count"]?.int ?? 0), ("Erreurs", counters?["errored_count"]?.int ?? 0)])
        }
        if state == "paused" {
            Button("Reprendre l'analyse", systemImage: "play.fill") { control("resume", run) }
        } else {
            Button("Mettre en pause", systemImage: "pause.fill") { control("pause", run) }
                .clickDisabled(state == "pausing" || state == "stopping")
        }
        Button("Arrêter l'analyse…", systemImage: "stop.fill", role: .destructive) { stopping = run }
    }

    @ViewBuilder
    private func identificationCard(_ item: JSON) -> some View {
        let state = item["state"]?.string ?? ""
        StatGrid(items: [("Identifiés", item["identified_count"]?.int ?? 0), ("En attente", item["waiting_count"]?.int ?? 0),
                         ("En local", item["kept_local_count"]?.int ?? 0), ("À décider", item["needs_review_count"]?.int ?? 0),
                         ("Échecs", item["failed_count"]?.int ?? 0), ("Reportés", item["deferred_count"]?.int ?? 0)])
        if item["provider_unavailable"]?.bool == true {
            Label("MusicBrainz est indisponible pour l'instant ; l'identification reprendra seule.", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.yellow)
        }
        if let revision = item["control_revision"], revision != .null {
            if state == "paused" {
                Button("Reprendre l'identification", systemImage: "play.fill") { identification("resume", revision) }
            } else if (item["waiting_count"]?.int ?? 0) > 0 {
                Button(state == "pausing" ? "Mise en pause…" : "Mettre en pause", systemImage: "pause.fill") {
                    identification("pause", revision)
                }
                .clickDisabled(state == "pausing")
            }
        }
    }

    private func runRow(_ run: JSON) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Self.scanState(run["state"]?.string ?? "")).font(.subheadline)
                Spacer()
                Text(Self.date(run["started_at"]?.number ?? run["queued_at"]?.number)).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(Self.kind(run["kind"]?.string)) · \(run["counters"]?["changed_count"]?.int ?? 0) modifiés · \(run["counters"]?["errored_count"]?.int ?? 0) erreurs")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func load() async {
        async let activity = try? client.libraryActivity()
        async let current = try? client.json("GET", "/library/scan/runs/current")
        async let runs = try? client.json("GET", "/library/scan/runs/history?limit=20")
        let config = settings == nil ? try? await client.librarySettings() : settings
        let (live, scan, history) = await (activity, current, runs)
        guard !Task.isCancelled else { return }
        self.activity = live ?? self.activity
        self.current = scan ?? self.current
        self.runs = history?["items"]?.array ?? self.runs
        settings = config
        loadError = live == nil || scan == nil || history == nil || config == nil
            ? "Certaines données d’analyse sont indisponibles." : nil
    }

    private func scan(_ kind: String) {
        Task {
            do {
                let result = try await client.startLibraryScan(kind, revision: settings?["policy_revision"])
                alert = ServerAlert(title: "Analyse", message: [
                    "started": "L'analyse a démarré.", "queued": "L'analyse attend son tour.",
                    "coalesced": "Une analyse identique tourne déjà.", "expanded": "L'analyse en cours a été élargie.",
                    "conflict": "Une autre opération bloque l'analyse.",
                ][result["disposition"]?.string ?? ""] ?? "Demandée.")
                await refresh.run { await load() }
            } catch {
                alert = ServerAlert(title: "Analyse impossible", message: error.localizedDescription)
                settings = try? await client.librarySettings()
            }
        }
    }

    private func control(_ action: String, _ run: JSON) {
        guard let id = run["id"]?.string else { return }
        Task {
            do {
                _ = try await client.json("POST", "/library/scan/runs/\(id)/\(action)",
                                          body: .object(["expected_revision": run["row_revision"] ?? .null]))
                await refresh.run { await load() }
            } catch {
                alert = ServerAlert(title: "Analyse", message: error.localizedDescription)
            }
        }
    }

    private func identification(_ action: String, _ revision: JSON) {
        Task {
            do {
                _ = try await client.json("POST", "/library/identification/\(action)", body: .object(["expected_revision": revision]))
                await refresh.run { await load() }
            } catch {
                alert = ServerAlert(title: "Identification", message: error.localizedDescription)
            }
        }
    }

    // MARK: Libellés

    static func title(_ item: JSON) -> String {
        [
            "scan": "Analyse de la discothèque", "identification": "Identification des albums modifiés",
            "identity_preparation": "Préparation des identités MusicBrainz", "reidentification": "Nouvelle identification",
            "identity_review": "Revue d'identité", "maintenance": "Maintenance",
            "library_management": "Étiquetage et rangement des fichiers", "recovery": "Restauration de l'état d'origine",
        ][item["kind"]?.string ?? ""] ?? (item["kind"]?.string?.capitalized ?? "Tâche")
    }

    static func phase(_ phase: String) -> String {
        [
            "discovering": "Comptage des fichiers locaux", "indexing": "Lecture des métadonnées",
            "reconciling": "Finalisation du catalogue", "identifying_albums": "Rapprochement des albums avec MusicBrainz",
            "planning": "Inspection des fichiers", "ready": "Prêt à vérifier", "applying": "Application des changements prévus",
            "undoing": "Retour à l'état précédent", "restoring": "Restauration de l'état d'origine",
            "preparing_snapshots": "Préparation des instantanés", "writing_staged_files": "Écriture des fichiers préparés",
            "validating_staged_files": "Vérification des fichiers préparés", "publishing_files": "Publication des fichiers vérifiés",
            "committing_catalog": "Mise à jour du catalogue", "cleaning_up": "Nettoyage",
            "checking_identities": "Vérification des identités exactes", "recovery": "La restauration demande un admin",
        ][phase] ?? phase.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func effect(_ effect: String?) -> String {
        switch effect {
        case "file_writing": "Écrit dans les fichiers musicaux"
        case "attention": "Demande ton attention"
        default: "Les fichiers ne sont pas modifiés"
        }
    }

    static func scanState(_ state: String) -> String {
        [
            "queued": "En file", "discovering": "Comptage des fichiers", "indexing": "Indexation des fichiers",
            "reconciling": "Rapprochement de la discothèque", "pausing": "Mise en pause après le fichier en cours…",
            "paused": "En pause", "stopping": "Arrêt après le fichier en cours…", "completed": "Terminée",
            "cancelled": "Arrêtée", "superseded_policy_changed": "Arrêtée : la politique a changé", "failed": "Échec",
        ][state] ?? state.capitalized
    }

    static func kind(_ kind: String?) -> String {
        ["incremental": "Changements", "rescan_files": "Réanalyse complète", "policy_reconcile": "Politique appliquée"][kind ?? ""] ?? ""
    }

    static func date(_ seconds: Double?) -> String {
        guard let seconds else { return "" }
        return Date(timeIntervalSince1970: seconds).formatted(.relative(presentation: .named))
    }
}

/// Une analyse passée : ses compteurs, ses durées et les fichiers en échec.
private struct RunDetailView: View {
    let run: JSON

    @Environment(\.client) private var client
    @State private var failures: [JSON] = []

    var body: some View {
        List {
            Section {
                LabeledContent("État", value: ActivityPane.scanState(run["state"]?.string ?? ""))
                LabeledContent("Type", value: ActivityPane.kind(run["kind"]?.string))
                LabeledContent("Déclenchée", value: run["trigger"]?.string?.capitalized ?? "")
                LabeledContent("Début", value: ActivityPane.date(run["started_at"]?.number))
                if let reason = run["terminal_code"]?.string { LabeledContent("Fin", value: reason.replacingOccurrences(of: "_", with: " ").capitalized) }
            }
            .settingsRow()
            JSONRows(title: "Compteurs", value: run["counters"] ?? .object([:]))
            if let timings = run["phase_timings"], timings != .null { JSONRows(title: "Durées par phase (s)", value: timings) }
            if !failures.isEmpty {
                Section("Fichiers en échec") {
                    ForEach(failures.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failures[index]["relative_path"]?.string ?? "").font(.callout.monospaced()).lineLimit(2)
                            Text(failures[index]["failure_detail"]?.string ?? failures[index]["failure_code"]?.string ?? "")
                                .font(.caption).foregroundStyle(.yellow)
                        }
                    }
                }
                .settingsRow()
            }
        }
        .settingsStyle()
        .navigationTitle("Analyse")
        .task {
            guard let id = run["id"]?.string,
                  run["state"]?.string == "failed" || (run["counters"]?["errored_count"]?.int ?? 0) > 0 else { return }
            failures = (try? await client.json("GET", "/library/scan/runs/\(id)/failures?limit=50"))?["items"]?.array ?? []
        }
    }
}
