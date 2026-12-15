import SwiftUI

// MARK: Cache

/// Le cache du serveur : les réponses des fournisseurs par source, les images,
/// la taille de la base ; de quoi vider les unes ou les autres et rafraîchir les images.
struct CacheView: View {
    @Environment(\.client) private var client
    @State private var stats: JSON?
    @State private var clearing: (key: String, label: String)?
    @State private var refreshing = false
    @State private var alert: ServerAlert?
    @State private var read = SettingsRead()

    private static let targets: [(key: String, label: String)] = [
        ("provider_data", "Données des fournisseurs"), ("covers", "Images"), ("all", "Tout"),
    ]

    var body: some View {
        List {
            read.status(retry: load)
            if let stats {
                Section {
                    LabeledContent("Données des fournisseurs",
                                   value: "\(stats["entries"]?.int?.formatted() ?? "—") · \(Self.bytes(providerBytes))")
                    LabeledContent("Images", value: "\(stats["cover_images"]?.int?.formatted() ?? "—") · \(Self.bytes(stats["cover_bytes"]))")
                    LabeledContent("Base de données", value: Self.bytes(stats["database_bytes"]))
                    LabeledContent("Journal d'écriture", value: Self.bytes(stats["wal_bytes"]))
                } header: {
                    Text("Occupation")
                } footer: {
                    if stats["provider_data_on"]?.bool == false {
                        Text("Le cache des fournisseurs est désactivé.")
                    }
                }
                .settingsRow()

                if !sources.isEmpty {
                    Section("Par source") {
                        ForEach(sources.indices, id: \.self) { index in
                            let source = sources[index]
                            LabeledContent(Self.sourceName(source["source"]?.string ?? ""),
                                           value: "\(source["rows"]?.int?.formatted() ?? "—") · \(Self.bytes(source["bytes"]))")
                        }
                    }
                    .settingsRow()
                }
            }
            Section {
                Button(refreshing ? "Rafraîchissement lancé…" : "Rafraîchir les images de la discothèque",
                       systemImage: "photo.on.rectangle.angled") { refreshImages() }
                    .clickDisabled(refreshing)
            } footer: {
                Text("Va chercher les images d'artistes et d'albums de la discothèque. Elles arrivent aussi après chaque analyse.")
            }
            .settingsRow()
            Section {
                ForEach(Self.targets, id: \.key) { target in
                    Button("Vider : \(target.label)", role: .destructive) { clearing = target }
                }
            } header: {
                Text("Vider")
            } footer: {
                Text("Ce qui est vidé est redemandé au besoin.")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Cache")
        .refreshable { await load() }
        .confirmationDialog("Vider « \(clearing?.label ?? "") » ?", isPresented: .constant(clearing != nil),
                            titleVisibility: .visible) {
            Button("Vider", role: .destructive) { clear() }
            Button("Annuler", role: .cancel) { clearing = nil }
        }
        .serverAlert($alert)
        .task { await load() }
    }

    /// Les sources les plus lourdes d'abord.
    private var sources: [JSON] {
        (stats?["sources"]?.array ?? []).sorted { ($0["bytes"]?.number ?? 0) > ($1["bytes"]?.number ?? 0) }
    }

    private var providerBytes: JSON {
        .number(sources.reduce(0) { $0 + ($1["bytes"]?.number ?? 0) })
    }

    private static func bytes(_ value: JSON?) -> String {
        guard let value = value?.number else { return "—" }
        return Int64(value).formatted(.byteCount(style: .file))
    }

    private static func sourceName(_ key: String) -> String {
        switch key {
        case "musicbrainz": "MusicBrainz"
        case "listenbrainz": "ListenBrainz"
        case "lastfm": "Last.fm"
        case "audiodb": "TheAudioDB"
        case "wikidata": "Wikidata"
        case "purchase": "Liens d'achat"
        case "plugins": "Plugins"
        case "youtube": "YouTube"
        case "lrclib": "LRCLIB (paroles)"
        case "previews": "Extraits"
        default: key
        }
    }

    private func load() async {
        await read.run { try await client.settingsObject("/admin/cache/stats") } apply: { stats = $0 }
    }

    private func clear() {
        guard let target = clearing else { return }
        clearing = nil
        Task {
            do {
                let result = try await client.json("POST", "/admin/cache/clear", body: .object(["scope": .string(target.key)]))
                alert = ServerAlert(title: "Cache vidé", message: FormPanel.summary(of: result))
            } catch {
                alert = ServerAlert(title: "Échec", message: error.localizedDescription)
            }
            await load()
        }
    }

    private func refreshImages() {
        refreshing = true
        Task {
            do {
                _ = try await client.json("POST", "/admin/precache/run")
            } catch {
                refreshing = false
                alert = ServerAlert(title: "Rafraîchissement impossible", message: error.localizedDescription)
            }
        }
    }
}

// MARK: MusicBrainz

/// La source MusicBrainz : officielle, miroir, communautaire ou BrainzMash.
/// Un miroir se teste avant d'être enregistré ; BrainzMash passe par ses étapes.
struct MusicBrainzView: View {
    @Environment(\.client) private var client
    @State private var settings: JSON?
    @State private var mode = "official"
    @State private var url = ""
    @State private var rateLimit: Double = 1
    @State private var acknowledged = false
    @State private var tested = false
    @State private var alert: ServerAlert?
    @State private var read = SettingsRead()

    var body: some View {
        Form {
            if let settings {
                Section {
                    LabeledContent("Source active", value: Self.name(settings["source_mode"]?.string ?? ""))
                    if settings["clamped_to_official_limits"]?.bool == true {
                        Label("Ramenée au rythme du serveur officiel", systemImage: "tortoise.fill")
                            .foregroundStyle(.yellow)
                    }
                }
                .settingsRow()

                Section("Changer de source") {
                    Picker("Source", selection: $mode) {
                        Text("BrainzMash (recommandé)").tag("brainzmash")
                        Text("Officielle").tag("official")
                        Text("Miroir auto-hébergé").tag("mirror")
                        Text("Serveur communautaire").tag("community")
                    }
                    .onChange(of: mode) { tested = false }
                    if mode == "mirror" || mode == "community" {
                        TextField("Adresse de l'API", text: $url).textInputAutocapitalization(.never).keyboardType(.URL)
                            .onChange(of: url) { tested = false }
                        LabeledContent("Requêtes par seconde (0 = illimité)") {
                            TextField("", value: $rateLimit, format: .number).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                        }
                    }
                    if mode == "community" {
                        Toggle("J'ai compris que ce serveur n'est pas tenu par MusicBrainz", isOn: $acknowledged)
                    }
                }
                .settingsRow()

                Section {
                    if mode == "brainzmash" {
                        Button("Préparer BrainzMash", systemImage: "1.circle") { step("/settings/musicbrainz/brainzmash/stage", nil) }
                        Button("Accepter les conditions", systemImage: "2.circle") { step("/settings/musicbrainz/brainzmash/consent", binding) }
                            .clickDisabled(settings["pending_brainzmash"] == nil || settings["pending_brainzmash"] == .null)
                        Button("Vérifier", systemImage: "3.circle") { step("/settings/musicbrainz/verify", binding) }
                            .clickDisabled(settings["pending_brainzmash"]?["consented"]?.bool != true)
                        Button("Activer", systemImage: "4.circle") { step("/settings/musicbrainz/activate", binding) }
                            .clickDisabled(settings["pending_brainzmash"]?["verified"]?.bool != true)
                    } else {
                        Button("Tester la connexion", systemImage: "checkmark.seal") { test() }
                        Button("Enregistrer", systemImage: "square.and.arrow.down") { save() }
                            .clickDisabled(!tested || (mode == "community" && !acknowledged))
                    }
                } footer: {
                    Text(mode == "brainzmash" ? "Chaque étape débloque la suivante." : "Enregistrer demande un test réussi.")
                }
                .settingsRow()
            }
            read.status(retry: load)
        }
        .settingsStyle()
        .navigationTitle("MusicBrainz")
        .serverAlert($alert)
        .task { await load() }
    }

    private var update: JSON {
        let offOfficial = mode == "mirror" || mode == "community"
        return .object([
            "source_mode": .string(mode),
            "api_url": offOfficial ? .string(url) : .null,
            "rate_limit": .number(mode == "official" ? 1 : mode == "brainzmash" ? 10 : rateLimit),
            "community_acknowledged": mode == "community" ? .bool(acknowledged) : .null,
        ])
    }

    /// Ce qui lie chaque étape BrainzMash à la précédente.
    private var binding: JSON {
        let pending = settings?["pending_brainzmash"]
        var fields: [String: JSON] = [:]
        for key in ["access_revision", "source_id", "generation", "disclosure_version"] { fields[key] = pending?[key] ?? .null }
        return .object(fields)
    }

    private func load() async {
        guard !read.loaded else { return }
        await read.run { try await client.settingsObject("/settings/musicbrainz") } apply: { value in
            settings = value
            mode = value["selected_source_mode"]?.string ?? value["source_mode"]?.string ?? "official"
            url = value["api_url"]?.string ?? ""
            rateLimit = value["rate_limit"]?.number ?? 1
            acknowledged = value["community_acknowledged"]?.bool ?? false
        }
    }

    private func test() {
        Task {
            do {
                _ = try await client.json("POST", "/settings/musicbrainz/verify", body: update)
                tested = true
                alert = ServerAlert(title: "Ça répond", message: "Tu peux enregistrer cette source.")
            } catch {
                alert = ServerAlert(title: "Échec du test", message: error.localizedDescription)
            }
        }
    }

    private func save() {
        Task {
            do {
                settings = try await client.json("PUT", "/settings/musicbrainz", body: update)
                alert = ServerAlert(title: "Enregistré", message: "La nouvelle source est active.")
            } catch {
                alert = ServerAlert(title: "Enregistrement impossible", message: error.localizedDescription)
            }
        }
    }

    private func step(_ path: String, _ body: JSON?) {
        Task {
            do { settings = try await client.json("POST", path, body: body) } catch {
                alert = ServerAlert(title: "BrainzMash", message: error.localizedDescription)
            }
        }
    }

    private static func name(_ mode: String) -> String {
        switch mode {
        case "brainzmash": "BrainzMash"
        case "mirror": "Miroir auto-hébergé"
        case "community": "Serveur communautaire"
        default: "Officielle"
        }
    }
}
