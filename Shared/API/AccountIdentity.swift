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

    /// L'identifiant d'une piste locale n'a de sens que sur le serveur qui la joue.
    func companions(_ selection: [Account], among saved: [Account]) -> [Account] {
        let eligible = Set(saved)
        return Account.deduplicated(selection).filter {
            $0.server == server && $0 != self && eligible.contains($0)
        }
    }

    static var saved: [Account] {
        get { UserDefaults.standard.data(forKey: "accounts").flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "accounts") }
    }
}
