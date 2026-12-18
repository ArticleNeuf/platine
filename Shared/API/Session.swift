import Coulisse
import Foundation
import Observation
import Security
import SwiftUI

/// La connexion au serveur : l'adresse dans les préférences, le jeton dans le
/// trousseau. `client` vaut nil tant qu'on n'est pas connecté.
@Observable
final class Session {
    /// La même session pour l'app, Siri et CarPlay.
    static let shared = Session()

    #if DEBUG
    static let defaultServer = "https://diffusion.tail1c4018.ts.net:8454"
    #else
    static let defaultServer = "https://"
    #endif

    let access = ProfileAccess()
    private(set) var restoring = false
    private(set) var choosing = false
    private(set) var startID: String?
    var isChild: Bool { current.map { access.isChild($0.id) } ?? false }

    func select(_ account: Account, companions others: [Account] = [], gate: ProfileGate, done: (() -> Void)? = nil) {
        let start = revision
        gate.select(account, companions: others, among: accounts, current: current, active: companions, access: access) { [weak self] group in
            guard let self, revision == start, accounts.contains(account) else { return }
            if current != account { open(account) }
            guard current == account else { showLogin(); return }
            setCompanions(group)
            done?()
        }
    }

    /// Une préférence accélère la sélection, elle n’accorde aucun droit.
    private func start() {
        let connected = accounts.filter { Keychain.load($0.id) != nil }
        guard !connected.isEmpty else { return }
        let preferred = access.preferred(among: accounts.map(\.id))
        let id = connected.count == 1 ? connected.first?.id : preferred
        if let account = connected.first(where: { $0.id == id }) {
            use(account)
        } else {
            choosing = true
        }
    }

    private func use(_ account: Account) {
        if access.needsPIN(account.id) {
            lock()
            startID = account.id
        } else {
            open(account)
        }
    }

    func lock() {
        showLogin()
        choosing = !accounts.isEmpty
        if let only = accounts.first, accounts.count == 1, access.needsPIN(only.id) {
            startID = only.id
        }
    }

    func accessChanged() {
        guard let current else { return }
        open(current)
    }

    func showLogin() {
        previous = nil
        choosing = false
        startID = nil
        if current != nil { activate(nil, account: nil) }
    }

    private(set) var client: DroppedNeedle?
    private(set) var revision = UUID()
    private(set) var current: Account?
    var searchHistoryKey: String { client?.cache.preferenceKey("searchHistory") ?? "searchHistory.\(revision)" }
    var listenCountsKey: String { client?.cache.preferenceKey("listenCounts") ?? "listenCounts.\(revision)" }
    /// Le compte connecté ; son rôle ouvre l'administration.
    private(set) var user: User?
    var server: String

    var isAdmin: Bool { !isChild && user?.role == "admin" }

    /// Les comptes déjà connectés sur cet appareil, pour passer de l'un à l'autre (Apple TV).
    private(set) var accounts: [Account] = Account.saved {
        didSet { Account.saved = accounts }
    }

    /// Sélection de la séance, jamais enregistrée avec les comptes.
    private(set) var companions: [Account] = []
    @ObservationIgnored private var otherClients: [String: DroppedNeedle] = [:]

    /// Les avatars et les écoutes utilisent le jeton et le cache de leur propre profil.
    func client(for account: Account) -> DroppedNeedle? {
        if account == current { return client }
        guard accounts.contains(account) else { return nil }
        if let existing = otherClients[account.id] { return existing }
        guard let token = Keychain.load(account.id), let url = URL(string: account.server) else { return nil }
        let other = DroppedNeedle(server: url, token: token, cache: ProfileCache(server: url, account: account.id))
        otherClients[account.id] = other
        return other
    }

    var companionClients: [DroppedNeedle] {
        companions.compactMap { otherClients[$0.id] }
    }

    private func setCompanions(_ selection: [Account]) {
        guard let current else { return }
        companions = current.companions(selection, among: accounts).filter { client(for: $0) != nil }
        Player.shared.retainCompanions(companionClients)
    }

    /// L'identité du client change même si l'on revient au profil initial après une bascule.
    private func activate(_ next: DroppedNeedle?, account: Account?, user: User? = nil) {
        // Même chemin pour un changement manuel, une réponse 401 et la dernière
        // déconnexion TV. Dans ce dernier cas, aucun nouveau lecteur ne se connectera.
        if client != nil, client?.revision != next?.revision { Player.shared.stop() }
        companions = []
        for other in otherClients.values { other.cache.invalidate() }
        otherClients.removeAll()
        client?.cache.invalidate()
        PlayerNavigation.shared.target = nil
        ArtistDirectory.shared.reset()
        ListenCounts.clearMemory()
        client = next
        revision = next?.revision ?? UUID()
        current = account
        choosing = false
        startID = nil
        self.user = user
        UserDefaults.standard.set(account?.id, forKey: "currentAccount")
    }

    private func forget(_ account: Account) {
        if companions.contains(account) { setCompanions(companions.filter { $0 != account }) }
        otherClients.removeValue(forKey: account.id)?.cache.invalidate()
        Keychain.save(nil, for: account.id)
        accounts.removeAll { $0 == account }
        guard let url = URL(string: account.server) else { return }
        // Une fois le dernier profil de démonstration oublié, proposer une vraie connexion.
        if accounts.isEmpty, Demo.isDemo(url) {
            server = ""
            UserDefaults.standard.set(server, forKey: "server")
        }
        let profile = ProfileCache(server: url, account: account.id)
        UserDefaults.standard.removeObject(forKey: profile.preferenceKey("searchHistory"))
        ProfilePreferences.shared.remove(forKey: profile.preferenceKey("listenCounts"))
        ProfilePreferences.shared.remove(forKey: profile.preferenceKey("listens"))
        profile.remove()
    }

    func remove(_ account: Account, gate: ProfileGate) {
        let start = revision
        gate.authorize(access, profiles: [(account.id, account.profileName)], parent: access.isChild(account.id)) { [weak self] in
            guard let self, revision == start, accounts.contains(account) else { return }
            access.forget(account.id)
            if account == current {
                logoutToLogin()
                self.start()
            } else {
                if account == previous { previous = nil }
                forget(account)
            }
        }
    }

    init() {
        // Les anciens historiques ne portent aucune identité de compte.
        for key in ["listens", "history", "searchHistory", "listenCounts"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        Task.detached(priority: .utility) {
            for path in ["api", "covers", "discover.json"] {
                try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: path))
            }
        }
        #if DEBUG
        // Pour les tests sur simulateur : un jeton déposé dans Documents/token-import est
        // rangé dans le trousseau puis effacé, sans passer par la saisie au clavier.
        let drop = URL.documentsDirectory.appending(path: "token-import")
        if let token = try? String(contentsOf: drop, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            Keychain.token = token
            UserDefaults.standard.removeObject(forKey: "currentAccount")
            try? FileManager.default.removeItem(at: drop)
        }
        #endif
        server = UserDefaults.standard.string(forKey: "server") ?? Self.defaultServer
        let unique = Account.deduplicated(accounts)
        if unique.count != accounts.count {
            accounts = unique
            Account.saved = unique
        }
        if let url = URL(string: server), let token = Keychain.token {
            if accounts.isEmpty {
                // Identifier l’ancienne session avant d’exposer son client aux vues, à Siri ou à CarPlay.
                restoring = true
                Task { await restoreLegacy(server: url, token: token) }
                return
            }
            if let id = UserDefaults.standard.string(forKey: "currentAccount"),
               accounts.contains(where: { $0.id == id && $0.server == server }), Keychain.load(id) == nil {
                Keychain.save(token, for: id)
            }
        }
        start()
    }

    private func restoreLegacy(server: URL, token: String) async {
        defer { restoring = false }
        let start = revision
        let legacy = DroppedNeedle(server: server, token: token, cache: ProfileCache())
        guard let me = try? await legacy.me(), !Task.isCancelled, revision == start else { return }
        let account = Account(server: server.absoluteString, userID: me.id, name: me.displayName)
        remember(account, token: token)
        use(account)
    }

    func login(username: String, password: String) async throws {
        let text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = text.lowercased() == "demo" ? Demo.server : LibraryPath.server(text) else {
            throw URLError(.badURL)
        }
        let initial = revision
        let auth = try await DroppedNeedle(server: url).login(username: username, password: password)
        guard initial == revision, !Task.isCancelled else { throw CancellationError() }
        guard let token = auth.token else { throw DroppedNeedle.Failure.status(0, "Le serveur n'a pas renvoyé de jeton.") }
        UserDefaults.standard.set(url.absoluteString, forKey: "server")
        Keychain.token = token
        let account = Account(server: url.absoluteString, userID: auth.user.id, name: auth.user.displayName)
        previous = nil
        if access.needsPIN(account.id) {
            remember(account, token: token)
            use(account)
            return
        }
        let cache = ProfileCache(server: url, account: account.id)
        activate(DroppedNeedle(server: url, token: token, cache: cache), account: account, user: auth.user)
        remember(account, token: token)
    }

    func refreshUser() async {
        guard let client, let token = client.token, let me = try? await client.me(),
              client.revision == revision, !Task.isCancelled else { return }
        let account = Account(server: client.server.absoluteString, userID: me.id, name: me.displayName)
        if account != current {
            if access.needsPIN(account.id) {
                remember(account, token: token)
                use(account)
                return
            }
            let cache = ProfileCache(server: client.server, account: account.id)
            activate(DroppedNeedle(server: client.server, token: client.token, cache: cache), account: account, user: me)
        } else {
            current = account
            user = me
        }
        remember(account, token: token)
    }

    /// Le compte en cours rejoint la liste, avec son jeton, pour y revenir sans mot de passe.
    private func remember(_ account: Account, token: String) {
        Keychain.save(token, for: account.id)
        if let index = accounts.firstIndex(of: account) { accounts[index] = account } else { accounts.append(account) }
    }

    /// Passe sur un autre compte enregistré. Ses caches ne doivent pas se mêler à ceux du précédent.
    private func open(_ account: Account) {
        guard let token = Keychain.load(account.id), let url = URL(string: account.server) else { return }
        server = account.server
        UserDefaults.standard.set(account.server, forKey: "server")
        Keychain.token = token
        previous = nil
        let cache = ProfileCache(server: url, account: account.id)
        activate(DroppedNeedle(server: url, token: token, cache: cache), account: account)
    }

    /// Le compte quitté pour en ajouter un : « Annuler » y revient.
    private(set) var previous: Account?

    /// Ajouter un compte : l'écran de connexion, les comptes enregistrés restent.
    func addAccount() {
        previous = current
        activate(nil, account: nil)
    }

    /// En cas de 401 le transport a déjà fermé cette session. Une réponse
    /// tardive, même positive, ne concerne jamais le compte devenu actif.
    func logoutAll(using client: DroppedNeedle) async throws {
        guard revision == client.revision, !Task.isCancelled else { throw CancellationError() }
        _ = try await client.json("POST", "/auth/logout-all")
        logout(ifCurrent: client.revision)
    }

    /// Une réponse d'une ancienne connexion ne doit pas déconnecter le nouveau profil.
    func logout(ifCurrent origin: UUID) {
        guard origin == revision, !Task.isCancelled else { return }
        logout()
    }

    /// Oublie le compte en cours. Les autres comptes gardent leurs données locales.
    func logout() {
        logoutToLogin()
        if let next = accounts.first { use(next) }
    }

    /// Depuis l’erreur réseau, laisser modifier l’adresse même si un autre profil est enregistré.
    func logoutToLogin() {
        let removed = current
        previous = nil
        Keychain.token = nil
        activate(nil, account: nil)
        if let removed { forget(removed) }
    }

}

/// Les jetons de DroppedNeedle.
enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "fr.cbrunie.platine",
        kSecAttrAccount: "droppedneedle-token",
    ]

    static var token: String? {
        get {
            var result: AnyObject?
            var lookup = query
            lookup[kSecReturnData] = true
            guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data
            else { return fallback }
            return String(decoding: data, as: UTF8.self)
        }
        set {
            SecItemDelete(query as CFDictionary)
            fallback = nil
            guard let newValue else { return }
            var item = query
            item[kSecValueData] = Data(newValue.utf8)
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            if SecItemAdd(item as CFDictionary, nil) == errSecMissingEntitlement { fallback = newValue }
        }
    }

    #if DEBUG && (targetEnvironment(macCatalyst) || targetEnvironment(simulator))
    /// Sans droit au trousseau, les autres profils restent utilisables pour cette seule séance.
    private static var temporaryAccounts: [String: String] = [:]
    #endif

    /// Le jeton d'un compte enregistré.
    static func load(_ account: String) -> String? {
        #if DEBUG && (targetEnvironment(macCatalyst) || targetEnvironment(simulator))
        if let token = temporaryAccounts[account] { return token }
        #endif
        var lookup = query
        lookup[kSecAttrAccount] = "droppedneedle-token-" + account
        lookup[kSecReturnData] = true
        var result: AnyObject?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String?, for account: String) {
        var item = query
        item[kSecAttrAccount] = "droppedneedle-token-" + account
        SecItemDelete(item as CFDictionary)
        #if DEBUG && (targetEnvironment(macCatalyst) || targetEnvironment(simulator))
        temporaryAccounts[account] = nil
        #endif
        guard let token else { return }
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(item as CFDictionary, nil) == errSecMissingEntitlement {
            #if DEBUG && (targetEnvironment(macCatalyst) || targetEnvironment(simulator))
            temporaryAccounts[account] = token
            #endif
        }
    }

    #if DEBUG && targetEnvironment(macCatalyst)
    /// ponytail: une app Mac signée sans équipe Apple n'a pas droit au trousseau (-34018). En debug
    /// seulement, le jeton va alors dans un fichier lisible par le seul utilisateur. Disparaît dès
    /// qu'une équipe signe l'app : le trousseau accepte, et le fichier n'est plus jamais écrit.
    private static var fallback: String? {
        get { try? String(contentsOf: file, encoding: .utf8) }
        set {
            guard let newValue else { try? FileManager.default.removeItem(at: file); return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: Data(newValue.utf8), attributes: [.posixPermissions: 0o600])
        }
    }

    private static let file = URL.applicationSupportDirectory.appending(path: "Platine/token")
    #elseif DEBUG && targetEnvironment(simulator)
    // Un simulateur sans signature ne dispose pas non plus du trousseau.
    private static var fallback: String?
    #else
    private static var fallback: String? { get { nil } set {} }
    #endif
}

extension EnvironmentValues {
    /// Le client connecté, pour les vues qui suivent la connexion.
    @Entry var client = DroppedNeedle(server: URL(string: Session.defaultServer)!)
}
