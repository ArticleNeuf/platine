import SwiftUI

// MARK: Plugins

/// Les plugins : les activer, les régler, en installer, en retirer.
struct PluginsView: View {
    @Environment(\.client) private var client
    @State private var plugins: [JSON] = []
    @State private var read = SettingsRead()
    @State private var repository = ""
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            read.status(retry: load)
            Section {
                ForEach(plugins.indices, id: \.self) { index in
                    let plugin = plugins[index]
                    NavigationLink { PluginView(plugin: plugin) { await load() } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(plugin["display_name"]?.string ?? plugin["name"]?.string ?? "")
                                Text(plugin["version"]?.string ?? "").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                if plugin["error"]?.string != nil {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                                } else if plugin["enabled"]?.bool == true {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sage)
                                }
                            }
                            if let description = plugin["description"]?.string, !description.isEmpty {
                                Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .settingsRow()
            Section {
                TextField("https://github.com/…", text: $repository)
                    .textInputAutocapitalization(.never).keyboardType(.URL)
                Button("Installer", systemImage: "square.and.arrow.down") { install() }.clickDisabled(repository.isEmpty)
            } header: {
                Text("Installer depuis GitHub")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Plugins")
        .serverAlert($alert)
        .task { await load() }
    }

    private func load() async {
        await read.run { try await client.settingsRows("/plugins", key: "plugins") } apply: { plugins = $0 }
    }

    private func install() {
        Task {
            do {
                _ = try await client.json("POST", "/plugins/install", body: .object(["repository_url": .string(repository)]))
                repository = ""
                await load()
            } catch {
                alert = ServerAlert(title: "Installation impossible", message: error.localizedDescription)
            }
        }
    }
}

private struct PluginView: View {
    let plugin: JSON
    let changed: () async -> Void

    @Environment(\.client) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var enabled = false
    @State private var values: [String: String] = [:]
    @State private var removing = false
    @State private var alert: ServerAlert?

    private var name: String { plugin["name"]?.string ?? "" }

    var body: some View {
        Form {
            if let error = plugin["error"]?.string {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }.settingsRow()
            }
            Section {
                Toggle("Activé", isOn: $enabled)
                if let author = plugin["author"]?.string { LabeledContent("Auteur", value: author) }
                if let capabilities = plugin["capabilities"]?.array, !capabilities.isEmpty {
                    LabeledContent("Capacités", value: capabilities.compactMap(\.string).joined(separator: ", "))
                }
            }
            .settingsRow()
            let fields = plugin["settings_fields"]?.array ?? []
            if !fields.isEmpty {
                Section("Réglages") {
                    ForEach(fields.indices, id: \.self) { index in
                        let field = fields[index]
                        let key = field["key"]?.string ?? ""
                        let binding = Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
                        VStack(alignment: .leading, spacing: 4) {
                            if field["secret"]?.bool == true {
                                SecureField(field["label"]?.string ?? key, text: binding)
                            } else {
                                TextField(field["label"]?.string ?? key, text: binding).textInputAutocapitalization(.never)
                            }
                            if let help = field["help"]?.string, !help.isEmpty {
                                Text(help).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .settingsRow()
            }
            Section {
                Button("Retirer ce plugin", role: .destructive) { removing = true }
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle(plugin["display_name"]?.string ?? name)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } } }
        .confirmationDialog("Retirer ce plugin ?", isPresented: $removing, titleVisibility: .visible) {
            Button("Retirer", role: .destructive) { remove() }
        }
        .serverAlert($alert)
        .onAppear {
            enabled = plugin["enabled"]?.bool ?? false
            values = (plugin["settings_values"]?.object ?? [:]).compactMapValues(\.string)
        }
    }

    private func save() {
        Task {
            do {
                _ = try await client.json("PUT", "/plugins/\(name)", body: .object([
                    "enabled": .bool(enabled), "settings": .object(values.mapValues(JSON.string)),
                ]))
                await changed()
                alert = ServerAlert(title: "Enregistré", message: "Le plugin a pris en compte les changements.")
            } catch {
                alert = ServerAlert(title: "Enregistrement impossible", message: error.localizedDescription)
            }
        }
    }

    private func remove() {
        Task {
            do {
                _ = try await client.json("DELETE", "/plugins/\(name)")
                await changed()
                dismiss()
            } catch {
                alert = ServerAlert(title: "Impossible de retirer", message: error.localizedDescription)
            }
        }
    }
}
