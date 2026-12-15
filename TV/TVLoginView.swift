import SwiftUI

/// La connexion sur Apple TV, parcourue de haut en bas à la télécommande.
struct TVLoginView: View {
    @Environment(Session.self) private var session
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        @Bindable var session = session
        ScrollView {
            LoginForm("Platine", brand: .platine, subtitle: "Ta platine pour DroppedNeedle", button: "Poser l'aiguille",
                      busy: working, canSubmit: !username.isEmpty && !password.isEmpty, error: error, submit: signIn) {
                LoginField(.server) { TextField("Serveur", text: $session.server).keyboardType(.URL) }
                LoginField(.username) { TextField("Identifiant", text: $username) }
                LoginField(.password) { SecureField("Mot de passe", text: $password) }
            } footer: {
                if session.previous != nil {
                    Button("Annuler") { session.cancelAdding() }.disabled(working)
                }
            }
            .frame(maxWidth: 748)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .background { EchoBackdrop(login: true).ignoresSafeArea() }
    }

    private func signIn() {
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
