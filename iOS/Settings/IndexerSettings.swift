import SwiftUI

// MARK: Indexeurs

/// Indexeurs Newznab ou Prowlarr : la source des recherches Usenet.
struct IndexersView: View {
    @Environment(\.client) private var client
    @State private var backend = "indexers"
    @State private var read = SettingsRead()
    @State private var indexers: [JSON] = []
    @State private var editing: JSON?
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            read.status(retry: load)
            Section {
                Picker("Rechercher avec", selection: Binding(get: { backend }, set: { setBackend($0) })) {
                    Text("Mes indexeurs").tag("indexers")
                    Text("Prowlarr").tag("prowlarr")
                }
                NavigationLink { FormPanel(title: "Prowlarr", spec: .prowlarr) } label: {
                    Label { Text("Connexion à Prowlarr") } icon: { IconTile(.logo("logo-prowlarr")) }
                }
            }
            .settingsRow()

            Section {
                ForEach(Array(indexers.enumerated()), id: \.offset) { _, indexer in
                    Button { editing = indexer } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(indexer["name"]?.string ?? "Sans nom").foregroundStyle(.primary)
                                Text(indexer["url"]?.string ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { indexer["enabled"]?.bool ?? false },
                                                     set: { toggle(indexer, $0) }))
                                .labelsHidden()
                        }
                    }
                }
                .onDelete { delete($0) }
                .onMove { move($0, $1) }
                Button("Ajouter un indexeur", systemImage: "plus") {
                    editing = .object(["id": .string(""), "type": .string("newznab"), "name": .string(""),
                                       "url": .string(""), "api_key": .string(""), "enabled": .bool(true),
                                       "priority": .number(1),
                                       "categories": .array([.number(3000), .number(3010), .number(3040)])])
                }
            } header: {
                Text("Indexeurs")
            } footer: {
                Text("Glisse pour réordonner : le premier est interrogé d'abord.")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Indexeurs")
        .toolbar { EditButton() }
        .sheet(item: Binding(get: { editing.map(IdentifiedJSON.init) }, set: { editing = $0?.value })) { item in
            IndexerEditor(indexer: item.value) { await load() }
        }
        .serverAlert($alert)
        .task { await load() }
    }

    private func load() async {
        await read.run {
            async let config = client.settingsObject("/settings/indexers/search-backend")
            async let rows = client.settingsRows("/settings/indexers")
            return try await (config, rows)
        } apply: { result in
            backend = result.0["backend"]?.string ?? backend
            indexers = result.1
        }
    }

    private func setBackend(_ value: String) {
        backend = value
        Task { await report { _ = try await client.json("PUT", "/settings/indexers/search-backend", body: .object(["backend": .string(value)])) } }
    }

    private func toggle(_ indexer: JSON, _ enabled: Bool) {
        var updated = indexer
        updated["enabled"] = .bool(enabled)
        updated["api_key"] = .string("indexer****")
        Task { await report { _ = try await client.json("PUT", "/settings/indexers/\(indexer["id"]?.string ?? "")", body: updated) } }
    }

    private func delete(_ offsets: IndexSet) {
        let ids = offsets.compactMap { indexers[$0]["id"]?.string }
        indexers.remove(atOffsets: offsets)
        Task { await report { for id in ids { _ = try await client.json("DELETE", "/settings/indexers/\(id)") } } }
    }

    private func move(_ offsets: IndexSet, _ destination: Int) {
        indexers.move(fromOffsets: offsets, toOffset: destination)
        let ids = JSON.array(indexers.compactMap { $0["id"] })
        Task { await report { _ = try await client.json("POST", "/settings/indexers/reorder", body: .object(["ordered_ids": ids])) } }
    }

    private func report(_ work: () async throws -> Void) async {
        do { try await work() } catch { alert = ServerAlert(title: "Indexeurs", message: error.localizedDescription) }
        await load()
    }
}

/// Une valeur JSON qu'on présente (feuille, navigation). Son identité vient de
/// son contenu : stable d'un rendu à l'autre, sinon l'écran se rouvrirait.
struct IdentifiedJSON: Identifiable, Hashable {
    let value: JSON
    let id: String

    init(value: JSON) {
        self.value = value
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        id = (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? UUID().uuidString
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Un indexeur Newznab : nom, adresse, clé, catégories, et un test.
private struct IndexerEditor: View {
    @State var indexer: JSON
    let saved: () async -> Void

    @Environment(\.client) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var alert: ServerAlert?
    @State private var suggested: String?

    private static let categories: [(Double, String)] = [(3000, "Audio"), (3010, "MP3"), (3040, "Sans perte")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom (ex. Mon indexeur)", text: text("name"))
                    TextField("Adresse (https://indexer.example/api)", text: text("url"))
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                    SecureField("Clé d'API", text: text("api_key"))
                }
                .settingsRow()
                Section("Catégories") {
                    ForEach(Self.categories, id: \.0) { value, label in
                        let selected = (indexer["categories"]?.array ?? []).contains(.number(value))
                        Button {
                            var items = indexer["categories"]?.array ?? []
                            if selected { items.removeAll { $0 == .number(value) } } else { items.append(.number(value)) }
                            indexer["categories"] = .array(items)
                        } label: {
                            HStack {
                                Text("\(label) (\(Int(value)))").foregroundStyle(.primary)
                                Spacer()
                                if selected { Image(systemName: "checkmark").foregroundStyle(Color.sage) }
                            }
                        }
                    }
                }
                .settingsRow()
                Section {
                    Button("Tester", systemImage: "checkmark.seal") { test() }
                    if let suggested {
                        Button("Utiliser \(suggested)") {
                            indexer["url"] = .string(suggested)
                            self.suggested = nil
                            test()
                        }
                    }
                }
                .settingsRow()
            }
            .settingsStyle()
            .navigationTitle(indexer["id"]?.string?.isEmpty == false ? "Indexeur" : "Nouvel indexeur")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
            .serverAlert($alert)
        }
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { indexer[key]?.string ?? "" }, set: { indexer[key] = .string($0) })
    }

    private func test() {
        Task {
            do {
                let result = try await client.json("POST", "/settings/indexers/test", body: indexer)
                suggested = result["suggested_url"]?.string
                alert = ServerAlert(title: result["valid"]?.bool == true ? "Ça répond" : "Échec du test",
                                    message: FormPanel.summary(of: result))
            } catch {
                alert = ServerAlert(title: "Échec du test", message: error.localizedDescription)
            }
        }
    }

    private func save() {
        Task {
            do {
                let id = indexer["id"]?.string ?? ""
                _ = try await client.json(id.isEmpty ? "POST" : "PUT", id.isEmpty ? "/settings/indexers" : "/settings/indexers/\(id)", body: indexer)
                await saved()
                dismiss()
            } catch {
                alert = ServerAlert(title: "Enregistrement impossible", message: error.localizedDescription)
            }
        }
    }
}

// MARK: Ordre des sources

/// L'ordre dans lequel les sources sont essayées, enregistré à chaque déplacement.
struct SourcePriorityView: View {
    @Environment(\.client) private var client
    @State private var order: [String] = []
    @State private var read = SettingsRead()
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            read.status(retry: load)
            Section {
                ForEach(order, id: \.self) { key in
                    Label(Self.name(key), systemImage: key == "soulseek" ? "arrow.down.circle" : key == "usenet" ? "arrow.down.doc" : "puzzlepiece.extension")
                }
                .onMove { offsets, destination in
                    order.move(fromOffsets: offsets, toOffset: destination)
                    Task {
                        do {
                            _ = try await client.json("PUT", "/settings/download-clients/source-priority",
                                                      body: .object(["order": .array(order.map(JSON.string))]))
                        } catch {
                            alert = ServerAlert(title: "Ordre non enregistré", message: error.localizedDescription)
                        }
                    }
                }
            } footer: {
                Text("La première source est essayée d'abord.")
            }
            .settingsRow()
        }
        .environment(\.editMode, .constant(.active))
        .settingsStyle()
        .navigationTitle("Ordre des sources")
        .serverAlert($alert)
        .task { await load() }
    }

    private func load() async {
        await read.run {
            try await client.settingsRows("/settings/download-clients/source-priority", key: "order")
        } apply: { order = $0.compactMap(\.string) }
    }

    private static func name(_ key: String) -> String {
        switch key {
        case "soulseek": "Soulseek (slskd)"
        case "usenet": "Usenet (SABnzbd)"
        default: key.capitalized
        }
    }
}

// MARK: Import Lidarr

/// Reprendre les artistes suivis par Lidarr.
struct LidarrImportView: View {
    @Environment(\.client) private var client
    @State private var artists: [JSON] = []
    @State private var selected: Set<String> = []
    @State private var read = SettingsRead()
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            read.status(retry: load)
            Section {
                NavigationLink { FormPanel(title: "Lidarr", spec: .lidarr) } label: {
                    Label { Text("Connexion à Lidarr") } icon: { IconTile(.logo("logo-lidarr")) }
                }
            }
            .settingsRow()
            Section {
                ForEach(artists.indices, id: \.self) { index in
                    let artist = artists[index]
                    let mbid = artist["mbid"]?.string ?? ""
                    let following = artist["already_following"]?.bool == true
                    Button {
                        if selected.contains(mbid) { selected.remove(mbid) } else { selected.insert(mbid) }
                    } label: {
                        HStack {
                            Text(artist["name"]?.string ?? mbid).foregroundStyle(following ? .secondary : .primary)
                            Spacer()
                            if following {
                                Text("Déjà suivi").font(.caption).foregroundStyle(.secondary)
                            } else if selected.contains(mbid) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sage)
                            } else {
                                Image(systemName: "circle").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .clickDisabled(following)
                }
            } header: {
                HStack {
                    Text("Artistes de Lidarr")
                    Spacer()
                    Button("Revérifier") { Task { await load() } }.font(.caption)
                }
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Import Lidarr")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Importer \(selected.count)") { importSelected() }.clickDisabled(selected.isEmpty)
            }
        }
        .serverAlert($alert)
        .task { await load() }
    }

    private func load() async {
        await read.run {
            try await client.settingsRows("/acquire/lidarr-import/artists", key: "artists")
        } apply: { rows in
            artists = rows
            selected = Set(artists.filter { $0["already_following"]?.bool != true }.compactMap { $0["mbid"]?.string })
        }
    }

    private func importSelected() {
        Task {
            do {
                let result = try await client.json("POST", "/acquire/lidarr-import/import",
                                                   body: .object(["selected_mbids": .array(selected.map(JSON.string))]))
                alert = ServerAlert(title: "Import terminé",
                                    message: "\(result["imported"]?.int ?? 0) artistes suivis, \(result["already_following"]?.int ?? 0) déjà suivis.")
                await load()
            } catch {
                alert = ServerAlert(title: "Import impossible", message: error.localizedDescription)
            }
        }
    }
}
