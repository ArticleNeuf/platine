import SwiftUI

extension JSON {
    var object: [String: JSON]? { if case let .object(value) = self { value } else { nil } }
    /// Un texte lisible pour une valeur quelconque.
    var display: String {
        switch self {
        case .null: "—"
        case let .bool(value): value ? "Oui" : "Non"
        case let .number(value): Int(exactly: value).map(String.init) ?? value.formatted()
        case let .string(value): value.isEmpty ? "—" : value
        case let .array(items): items.isEmpty ? "—" : items.map(\.display).joined(separator: ", ")
        case let .object(fields): "\(fields.count) champs"
        }
    }
}

/// Un message du serveur en alerte, pour les écrans sur mesure.
struct ServerAlert: Identifiable {
    let title: String
    let message: String
    var id: String { title + message }
}

extension View {
    func serverAlert(_ alert: Binding<ServerAlert?>) -> some View {
        self.alert(item: alert) { Alert(title: Text($0.title), message: Text($0.message)) }
    }
}

/// Les réglages conservent le contenu chargé si la lecture suivante échoue.
/// Le résultat est appliqué ensemble et seulement si la page est toujours active.
@MainActor @Observable
final class SettingsRead {
    private let refresh = RefreshCoordinator()
    private(set) var loaded = false
    private(set) var error: String?

    func run<Value>(_ request: @MainActor () async throws -> Value, apply: @MainActor (Value) -> Void) async {
        await refresh.run {
            do {
                let value = try await request()
                guard !Task.isCancelled else { return }
                apply(value)
                loaded = true
                error = nil
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    @ViewBuilder func status(retry: @escaping @MainActor () async -> Void) -> some View {
        if !loaded || error != nil { LoadStatusRow(error, retry: retry).settingsRow() }
    }
}

extension DroppedNeedle {
    func settingsRows(_ path: String, key: String? = nil) async throws -> [JSON] {
        let response = try await json("GET", path)
        guard let rows = (key.map { response[$0] ?? .null } ?? response).array else {
            throw URLError(.cannotParseResponse)
        }
        return rows
    }

    func settingsObject(_ path: String) async throws -> JSON {
        let response = try await json("GET", path)
        guard case .object = response else { throw URLError(.cannotParseResponse) }
        return response
    }
}
