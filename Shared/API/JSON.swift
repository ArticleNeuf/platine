import Foundation

// MARK: JSON brut

/// Une valeur JSON quelconque, pour les formulaires de réglages.
nonisolated enum JSON: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSON].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value):
            // Les entiers repartent en entiers : le serveur les valide comme tels.
            if value.rounded() == value, abs(value) < 1e15 { try container.encode(Int(value)) } else { try container.encode(value) }
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// La valeur sous un chemin « a.b.c », ou nil.
    subscript(path: String) -> JSON? {
        get {
            path.split(separator: ".").reduce(Optional(self)) { node, key in
                if case let .object(fields)? = node { fields[String(key)] } else { nil }
            }
        }
        set {
            let keys = path.split(separator: ".").map(String.init)
            self = Self.setting(self, keys[...], newValue ?? .null)
        }
    }

    private static func setting(_ node: JSON, _ keys: ArraySlice<String>, _ value: JSON) -> JSON {
        guard let key = keys.first else { return value }
        var fields: [String: JSON] = if case let .object(existing) = node { existing } else { [:] }
        fields[key] = setting(fields[key] ?? .null, keys.dropFirst(), value)
        return .object(fields)
    }

    var bool: Bool? { if case let .bool(value) = self { value } else { nil } }
    var number: Double? { if case let .number(value) = self { value } else { nil } }
    var string: String? { if case let .string(value) = self { value } else { nil } }
    var array: [JSON]? { if case let .array(value) = self { value } else { nil } }
}
