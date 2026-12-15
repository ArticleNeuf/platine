import SwiftUI

/// La connexion, aux couleurs de DroppedNeedle : le grand disque du lecteur
/// déborde en haut et tourne, puis le serveur et le compte sous du verre.
struct LoginView: View {
    @Environment(Session.self) private var session
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    /// Le bras se pose sur le disque à l'arrivée sur l'écran.
    @State private var playing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case server, username, password }

    var body: some View {
        @Bindable var session = session
        GeometryReader { geometry in
            // Sur iPad, le formulaire garde une largeur de téléphone.
            let side = min(geometry.size.width, 520) * 1.25
            ScrollView {
                LoginForm("Platine", subtitle: "Ta platine pour DroppedNeedle", button: "Poser l'aiguille",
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
                .frame(maxWidth: 520)
                .padding(.top, side * 0.62)
                .padding(.bottom, 40)
                .background(alignment: .top) {
                    // Le disque du lecteur, coupé par le haut de l'écran.
                    Turntable(cover: nil, isPlaying: playing)
                        .frame(width: side, height: side)
                        .offset(y: -side * 0.45)
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack {
                Color.base100
                // Un halo sauge qui respire sous le disque, en 6 s.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                    let breath = reduceMotion ? 0.5 : (1 + sin(context.date.timeIntervalSinceReferenceDate * .pi / 3)) / 2
                    RadialGradient(colors: [Color.sage.opacity(0.12 + 0.14 * breath), .clear], center: .top,
                                   startRadius: 0, endRadius: 440 + 120 * breath)
                }
            }
            .ignoresSafeArea()
        }
        .task {
            guard !playing else { return }
            if reduceMotion { playing = true; return }
            try? await Task.sleep(for: .seconds(0.6))
            withAnimation(.spring(duration: 1.4, bounce: 0.15)) { playing = true }
        }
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
