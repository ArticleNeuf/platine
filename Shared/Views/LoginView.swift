import SwiftUI

struct LoginView: View {
    @Environment(Session.self) private var session
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case server, username, password }

    var body: some View {
        @Bindable var session = session
        ScrollView {
            LoginForm("Platine", brand: .platine, subtitle: "Ta platine pour DroppedNeedle", button: "Poser l'aiguille",
                      busy: working, error: error, submit: signIn) {
                LoginField(.server) {
                    TextField("Serveur", text: $session.server)
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = .username }
                }
                LoginField(.username) {
                    TextField("Identifiant", text: $username)
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                LoginField(.password) {
                    SecureField("Mot de passe", text: $password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                }
            } footer: {
                if session.previous != nil {
                    Button("Annuler") { session.cancelAdding() }
                        .buttonStyle(.borderless).pointer()
                        .disabled(working)
                }
            }
            .frame(maxWidth: 560)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .background { EchoBackdrop(login: true).ignoresSafeArea() }
    }

    private func signIn() {
        guard !username.isEmpty, !password.isEmpty else { return }
        working = true
        error = nil
        Task {
            do {
                try await session.login(username: username, password: password)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
