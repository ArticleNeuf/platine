import SwiftUI

// MARK: Discothèque

/// Les dossiers de la discothèque et leur politique, l'analyse et son calendrier.
/// L'enregistrement passe par l'aperçu d'impact, comme sur le web.
struct LibrarySettingsView: View {
    @Environment(\.client) private var client
    @State private var settings: JSON?
    @State private var original: JSON?
    @State private var impact: JSON?
    @State private var alert: ServerAlert?
    @State private var busy = false
    @State private var loadError: String?
    @State private var confirmsReload = false

    private static let policies: [(String, String)] = [
        ("automatic", "Identification automatique"), ("local_metadata", "Métadonnées locales"), ("excluded", "Exclu"),
    ]

    var body: some View {
        Form {
            if let settings {
                Section {
                    Toggle("Discothèque locale", isOn: bool("enabled"))
                } footer: {
                    Text("Tant que c'est activé, l'analyse, l'identification et le rangement des fichiers tournent.")
                }
                .settingsRow()

                Section("Dossiers") {
                    ForEach(Array((settings["library_roots"]?.array ?? []).enumerated()), id: \.offset) { index, _ in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Nom (ex. Discothèque principale)", text: rootText(index, "label"))
                                .font(.headline)
                            TextField("Chemin (ex. /music)", text: rootText(index, "path"))
                                .font(.callout.monospaced())
                                .textInputAutocapitalization(.never)
                            Picker("Politique", selection: rootText(index, "policy")) {
                                ForEach(Self.policies, id: \.0) { Text($0.1).tag($0.0) }
                            }
                            let rules = self.settings?["library_roots"]?.array?[index]["rules"]?.array?.count ?? 0
                            NavigationLink {
                                RulesEditor(rules: rulesBinding(index))
                            } label: {
                                Text(rules == 0 ? "Exceptions par sous-dossier" : "^[\(rules) exception](inflect: true) par sous-dossier")
                                    .font(.subheadline)
                            }
                        }
                    }
                    .onDelete { offsets in
                        var roots = self.settings?["library_roots"]?.array ?? []
                        roots.remove(atOffsets: offsets)
                        self.settings?["library_roots"] = .array(roots)
                    }
                    Button("Ajouter un dossier", systemImage: "plus") {
                        var roots = self.settings?["library_roots"]?.array ?? []
                        roots.append(.object(["id": .string(UUID().uuidString.lowercased()), "path": .string(""),
                                              "label": .string(""), "policy": .string("automatic"), "rules": .array([])]))
                        self.settings?["library_roots"] = .array(roots)
                    }
                }
                .settingsRow()

                Section {
                    TextEditor(text: text("naming_script"))
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .clearScrollBackground()
                        .frame(minHeight: 100)
                } header: {
                    Text("Script de nommage")
                } footer: {
                    if let example = settings["naming_example"]?.string, !example.isEmpty {
                        Text("Où sont rangés les téléchargements et les fichiers déposés. Exemple : \(example)")
                    } else {
                        Text("Où sont rangés les téléchargements et les fichiers déposés.")
                    }
                }
                .settingsRow()

                Section {
                    SecureField("Clé d'API AcoustID", text: text("acoustid_api_key"))
                } header: {
                    Text("Identification")
                } footer: {
                    Text("AcoustID identifie la musique sans étiquettes par son empreinte, et vérifie les téléchargements.")
                }
                .settingsRow()

                if settings["reconciliation_required"]?.bool == true {
                    Section {
                        Button("Appliquer les changements…", systemImage: "arrow.triangle.2.circlepath") { applyPolicy() }
                            .clickDisabled(self.settings != original || busy)
                    } footer: {
                        Text("Des changements de politique attendent d'être appliqués aux fichiers déjà indexés.")
                    }
                    .settingsRow()
                }

                Section("Analyse") {
                    // Bouton par bouton : sur Mac, le sens interdit se pose sur ce qui se clique.
                    Button("Analyser maintenant", systemImage: "magnifyingglass") { scan("incremental") }.clickDisabled(busy)
                    Button("Réanalyser tous les fichiers", systemImage: "arrow.clockwise") { scan("rescan_files") }.clickDisabled(busy)
                    NavigationLink { FormPanel(title: "Calendrier", spec: .librarySchedule) } label: {
                        Label("Calendrier", systemImage: "calendar")
                    }
                    .clickDisabled(busy)
                }
                .settingsRow()
            }
            if settings == nil || loadError != nil {
                LoadStatusRow(loadError, retry: load).settingsRow()
            }
        }
        .disabled(busy)
        .settingsStyle()
        .navigationTitle("Discothèque")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") { preview() }.clickDisabled(settings == original || busy)
            }
        }
        .confirmationDialog("Enregistrer la politique de la discothèque ?", isPresented: .constant(impact != nil),
                            titleVisibility: .visible) {
            Button("Enregistrer") { save() }
            Button("Annuler", role: .cancel) { impact = nil }
        } message: {
            Text(impactSummary)
        }
        .confirmationDialog("Les réglages ont été modifiés ailleurs.", isPresented: $confirmsReload, titleVisibility: .visible) {
            Button("Recharger et perdre mes modifications", role: .destructive) { Task { await load() } }
            Button("Garder mes modifications", role: .cancel) {}
        }
        .serverAlert($alert)
        .task { if settings == nil { await load() } }
    }

    private var impactSummary: String {
        guard let impact else { return "" }
        var lines: [String] = []
        if let count = impact["indexed_file_count"]?.int { lines.append("\(count) fichiers indexés concernés.") }
        if impact["content_will_become_unavailable"]?.bool == true { lines.append("Du contenu deviendra indisponible.") }
        if impact["queued_work_will_be_cancelled"]?.bool == true { lines.append("Des tâches en attente seront annulées.") }
        lines += (impact["warnings"]?.array ?? []).compactMap(\.string)
        lines.append("Enregistrer ne lance pas d'analyse.")
        return lines.joined(separator: "\n")
    }

    private func bool(_ key: String) -> Binding<Bool> {
        Binding(get: { settings?[key]?.bool ?? false }, set: { settings?[key] = .bool($0) })
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { settings?[key]?.string ?? "" }, set: { settings?[key] = .string($0) })
    }

    private func rootText(_ index: Int, _ key: String) -> Binding<String> {
        Binding(
            get: { settings?["library_roots"]?.array?[index][key]?.string ?? "" },
            set: { newValue in
                guard var roots = settings?["library_roots"]?.array, roots.indices.contains(index) else { return }
                roots[index][key] = .string(newValue)
                settings?["library_roots"] = .array(roots)
            }
        )
    }

    private func rulesBinding(_ index: Int) -> Binding<[JSON]> {
        Binding(
            get: { settings?["library_roots"]?.array?[index]["rules"]?.array ?? [] },
            set: { rules in
                guard var roots = settings?["library_roots"]?.array, roots.indices.contains(index) else { return }
                roots[index]["rules"] = .array(rules)
                settings?["library_roots"] = .array(roots)
            }
        )
    }

    /// Ce que le PUT attend : les réglages typés, sans les champs d'état.
    private var typedSettings: JSON {
        var typed: [String: JSON] = [:]
        for key in ["library_roots", "staging_path", "naming_script", "acoustid_api_key", "enabled"] {
            if let value = settings?[key], value != .null { typed[key] = value }
        }
        return .object(typed)
    }

    private func load() async {
        do {
            let value = try await client.librarySettings()
            guard !Task.isCancelled else { return }
            settings = value
            original = value
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    private func preview() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await client.previewLibraryPolicy(typedSettings, revision: original?["policy_revision"])
                guard !Task.isCancelled else { return }
                if result["stale"]?.bool == true {
                    confirmsReload = true
                } else if (result["current_policy_revision"] ?? .null) == .null {
                    throw URLError(.cannotParseResponse)
                } else {
                    impact = result
                }
            } catch {
                alert = ServerAlert(title: "Aperçu impossible", message: error.localizedDescription)
            }
        }
    }

    private func save() {
        let revision = impact?["current_policy_revision"] ?? .null
        impact = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                settings = try await client.saveLibrarySettings(typedSettings, revision: revision)
                original = settings
            } catch {
                alert = ServerAlert(title: "Enregistrement impossible", message: error.localizedDescription)
            }
        }
    }

    private func applyPolicy() {
        busy = true
        Task {
            defer { busy = false }
            do {
                guard let settings else { return }
                let count = try await client.applyLibraryPolicy(settings)
                alert = ServerAlert(title: "Changements appliqués", message: "\(count) fichiers à reprendre.")
                await load()
            } catch {
                alert = ServerAlert(title: "Application impossible", message: error.localizedDescription)
            }
        }
    }

    private func scan(_ kind: String) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let run = try await client.startLibraryScan(kind, revision: settings?["policy_revision"])
                let disposition = run["disposition"]?.string ?? "started"
                alert = ServerAlert(title: "Analyse", message: [
                    "started": "L'analyse a démarré.", "queued": "L'analyse attend son tour.",
                    "coalesced": "Une analyse identique tourne déjà.", "expanded": "L'analyse en cours a été élargie.",
                    "conflict": "Une autre opération bloque l'analyse.",
                ][disposition] ?? disposition)
            } catch {
                alert = ServerAlert(title: "Analyse impossible", message: error.localizedDescription)
            }
        }
    }
}

/// Les exceptions d'un dossier : un sous-dossier relatif et sa propre politique.
private struct RulesEditor: View {
    @Binding var rules: [JSON]

    private static let policies: [(String, String)] = [
        ("automatic", "Identification automatique"), ("local_metadata", "Métadonnées locales"), ("excluded", "Exclu"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(rules.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Sous-dossier (ex. Compilations/Live)", text: text(index, "relative_path"))
                            .font(.callout.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Picker("Politique", selection: text(index, "policy")) {
                            ForEach(Self.policies, id: \.0) { Text($0.1).tag($0.0) }
                        }
                    }
                }
                .onDelete { rules.remove(atOffsets: $0) }
                Button("Ajouter une exception", systemImage: "plus") {
                    rules.append(.object(["id": .string(UUID().uuidString.lowercased()), "relative_path": .string(""),
                                          "policy": .string("excluded")]))
                }
            } footer: {
                Text("Chemins relatifs au dossier. Pense à enregistrer la discothèque en revenant.")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Exceptions")
    }

    private func text(_ index: Int, _ key: String) -> Binding<String> {
        Binding(get: { rules[index][key]?.string ?? "" }, set: { rules[index][key] = .string($0) })
    }
}
