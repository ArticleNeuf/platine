import SwiftUI

/// La même connexion pour les claviers et la télécommande.
struct LoginView: View {
    var maxWidth: CGFloat = 560
    @Environment(Session.self) private var session
    @State private var gate = ProfileGate()
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case server, username, password }
    private var name: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var address: String { session.server.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool {
        !["", "https://", "http://"].contains(address.lowercased()) && !name.isEmpty && !password.isEmpty
    }

    var body: some View {
        @Bindable var session = session
        ScrollView {
            LoginForm("Platine", brand: .platine, subtitle: "Connexion à ton serveur DroppedNeedle", button: "Se connecter",
                      busy: working, canSubmit: canSubmit, error: error, submit: signIn) {
                LoginField(.server) {
                    TextField("Adresse du serveur", text: $session.server, prompt: prompt("Adresse du serveur"))
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = .username }
                        .onChange(of: session.server) { error = nil }
                }
                LoginField(.username) {
                    TextField("Identifiant", text: $username, prompt: prompt("Identifiant"))
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                LoginField(.password) {
                    SecureField("Mot de passe", text: $password, prompt: prompt("Mot de passe"))
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                }
            } footer: {
                if let previous = session.previous {
                    Button("Annuler") { session.select(previous, gate: gate) }
                        .buttonStyle(.borderless).pointer()
                        .disabled(working)
                } else if !session.accounts.isEmpty {
                    SavedProfileButton(session.accounts) { session.select($0, gate: gate) }
                        .disabled(working)
                } else {
                    Button {
                        guard !working else { return }
                        session.server = "demo"
                        connect("demo", password: "demo")
                    } label: {
                        Label("Essayer la démo", systemImage: "play.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .disabled(working).pointer()
                }
            }
            .frame(maxWidth: maxWidth)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .profilePrompts(gate)
        .defaultScrollAnchor(.center, for: .alignment)
        #if !os(tvOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .scrollBounceBehavior(.basedOnSize)
        .background { EchoBackdrop(login: true).ignoresSafeArea() }
        .onAppear {
            if session.server == "https://" || session.server == "http://" { session.server = "" }
        }
    }

    private func prompt(_ title: String) -> Text? {
        #if os(tvOS)
        nil
        #else
        Text(title).foregroundColor(.white.opacity(0.74))
        #endif
    }

    private func signIn() {
        guard !working else { return }
        guard address.lowercased() == "demo" || LibraryPath.server(address) != nil else {
            error = "Indique l’adresse complète de DroppedNeedle, par exemple https://musique.exemple.fr."
            focus = .server
            return
        }
        guard !name.isEmpty else { focus = .username; return }
        guard !password.isEmpty else { focus = .password; return }
        connect(name, password: password)
    }

    private func connect(_ user: String, password: String) {
        focus = nil
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await session.login(username: user, password: password)
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
