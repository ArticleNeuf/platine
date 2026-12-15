import Foundation

@MainActor
protocol ProfileDefaults {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: ProfileDefaults {}

/// L'encodage peut finir dans n'importe quel ordre. Seule la dernière sauvegarde
/// d'une clé encore active peut publier, sur le même acteur que l'oubli du compte.
@MainActor
final class ProfilePreferences {
    static let shared = ProfilePreferences()

    private struct Save {
        let id: UUID
        let value: any Sendable
        let isValid: @MainActor () -> Bool
    }

    private let defaults: any ProfileDefaults
    private var pending: [String: Save] = [:]

    init(defaults: any ProfileDefaults = UserDefaults.standard) {
        self.defaults = defaults
    }

    func value<Value: Decodable>(forKey key: String) -> Value? {
        if let save = pending[key], save.isValid(), let value = save.value as? Value { return value }
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    @discardableResult
    func save<Value: Encodable & Sendable>(_ value: Value, forKey key: String,
                                          whileValid isValid: @escaping @MainActor () -> Bool) -> Task<Void, Never>? {
        guard isValid(), !Task.isCancelled else { return nil }
        let id = UUID()
        pending[key] = Save(id: id, value: value, isValid: isValid)
        let encoding = Task.detached(priority: .utility) { try? JSONEncoder().encode(value) }
        return Task {
            let data = await encoding.value
            guard pending[key]?.id == id else { return }
            pending[key] = nil
            guard let data, isValid(), !Task.isCancelled else { return }
            defaults.set(data, forKey: key)
        }
    }

    func remove(forKey key: String) {
        pending[key] = nil
        defaults.removeObject(forKey: key)
    }
}
