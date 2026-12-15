import SwiftUI

// MARK: Diagnostics

/// Les files de travail et les fournisseurs du serveur, tels qu'il les rapporte.
struct DiagnosticsView: View {
    @Environment(\.client) private var client
    @State private var queues: JSON?
    @State private var providers: JSON?
    @State private var loadError: String?

    var body: some View {
        List {
            if let queues { JSONRows(title: "Files de travail", value: queues) }
            if let providers { JSONRows(title: "Fournisseurs", value: providers) }
            if queues == nil || providers == nil || loadError != nil { LoadStatusRow(loadError, retry: load).settingsRow() }
        }
        .settingsStyle()
        .navigationTitle("Diagnostics")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        async let queues = try? client.json("GET", "/admin/queue-stats")
        async let providers = try? client.json("GET", "/admin/provider-stats")
        let values = await (queues, providers)
        guard !Task.isCancelled else { return }
        self.queues = values.0 ?? self.queues
        self.providers = values.1 ?? self.providers
        loadError = values.0 == nil || values.1 == nil ? "Certains diagnostics sont indisponibles." : nil
    }
}

/// Un objet JSON en lignes lisibles, les objets imbriqués en sous-pages.
struct JSONRows: View {
    let title: String
    let value: JSON

    var body: some View {
        Section(title) {
            switch value {
            case let .object(fields):
                ForEach(fields.keys.sorted(), id: \.self) { key in row(key, fields[key] ?? .null) }
            case let .array(items):
                ForEach(items.indices, id: \.self) { index in row("\(index + 1)", items[index]) }
            default:
                Text(value.display)
            }
        }
        .settingsRow()
    }

    @ViewBuilder
    private func row(_ key: String, _ value: JSON) -> some View {
        let label = key.replacingOccurrences(of: "_", with: " ").capitalized
        switch value {
        case .object, .array:
            NavigationLink(label) { List { JSONRows(title: label, value: value) }.settingsStyle().navigationTitle(label) }
        default:
            LabeledContent(label, value: value.display)
        }
    }
}
