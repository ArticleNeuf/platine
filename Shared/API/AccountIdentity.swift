import Foundation

/// Un compte enregistré : son serveur et qui. Le jeton est dans le trousseau, sous `id`.
struct Account: Codable, Hashable, Identifiable {
    let server: String
    let userID: String
    var name: String

    var id: String { server + "|" + userID }
    static func == (a: Account, b: Account) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Une ancienne sauvegarde peut contenir deux noms pour la même personne.
    static func deduplicated(_ values: [Account]) -> [Account] {
        var unique: [Account] = []
        for account in values {
            if let index = unique.firstIndex(of: account) { unique[index] = account }
            else { unique.append(account) }
        }
        return unique
    }

    static var saved: [Account] {
        get { UserDefaults.standard.data(forKey: "accounts").flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "accounts") }
    }
}
