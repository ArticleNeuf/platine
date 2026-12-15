import SwiftUI

/// Un album ou une playlist sur Apple TV, comme dans Musique (mesuré sur ses captures, en points d'un
/// écran 1920 × 1080) : la pochette en grand à gauche ; à droite le titre, l'artiste, une ligne de
/// détails, « Lecture », « Aléatoire » et « ••• », puis les plages, qui défilent avec l'en-tête.
struct TVCollectionPage<Art: View, Rows: View, Actions: View>: View {
    let title: String
    let subtitle: String?
    /// Le sous-titre ouvre la page de l'artiste.
    var artist: ArtistRef? = nil
    let meta: String?
    let canPlay: Bool
    let play: () -> Void
    let shuffle: () -> Void
    /// Pas dans la discothèque : « Demander » (ou son état) à la place de « Lecture » et « Aléatoire ».
    var request: (label: String, done: Bool, send: () -> Void)? = nil
    /// Les plages arrivent : des lignes vides en attendant.
    var loading = false
    @ViewBuilder let art: Art
    /// Les choix de « ••• ».
    @ViewBuilder let actions: Actions
    @ViewBuilder let rows: Rows

    /// Le focus part de « Lecture » (ou « Demander »), pas du nom de l'artiste. Ce bouton n'existe
    /// qu'une fois les plages connues : on le lui donne à ce moment-là, si on n'a pas encore bougé.
    @FocusState private var primary: Bool
    @State private var opened = Date.now

    var body: some View {
        // Sous la barre de navigation, la pochette alignée sur son icône.
        HStack(alignment: .top, spacing: 80) {
            art
                .frame(width: 800, height: 800)
                .clipShape(.rect(cornerRadius: 16))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                .padding(.top, 150)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rows
                        if loading {
                            ForEach(0 ..< 9, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.1))
                                    .frame(width: index % 3 == 2 ? 360 : 520, height: 26)
                                    .padding(.leading, 86)
                                    .frame(height: 90, alignment: .leading)
                            }
                            .skeletonPulse()
                        }
                    }
                        .padding(.top, 40)
                        .focusSection()
                }
                .padding(.top, 170)
                .padding(.bottom, 80)
            }
            .scrollClipDisabled()
            .scrollIndicators(.never)
        }
        .padding(.leading, 58)
        .padding(.trailing, 80)
        .ignoresSafeArea()
        .onAppear { opened = .now; primary = true }
        .onChange(of: canPlay || request != nil) { _, ready in
            if ready, Date.now.timeIntervalSince(opened) < 3 { primary = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 48, weight: .bold)).lineLimit(2)
            if let subtitle {
                Group {
                    if let artist {
                        // Sur toute la largeur : on y monte depuis « Aléatoire » ou « ••• » aussi.
                        NavigationLink(value: artist) { Text(subtitle) }.buttonStyle(LinkStyle())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusSection()
                    } else {
                        Text(subtitle)
                    }
                }
                .font(.system(size: 34)).foregroundStyle(.secondary)
            }
            if let meta { Text(meta).font(.system(size: 26)).foregroundStyle(.secondary) }
            HStack(spacing: 24) {
                if let request {
                    Button(action: request.send) {
                        Label(request.label, systemImage: request.done ? "checkmark" : "plus").font(.system(size: 26, weight: .semibold))
                            .padding(.horizontal, 30).frame(height: 70)
                    }
                    .buttonStyle(RoundStyle(shape: .capsule, selected: true))
                    .focused($primary)
                    .disabled(request.done)
                } else {
                    Group {
                        Button(action: play) {
                            Label("Lecture", systemImage: "play.fill").font(.system(size: 26, weight: .semibold))
                                .padding(.horizontal, 30).frame(height: 70)
                        }
                        .buttonStyle(RoundStyle(shape: .capsule, selected: true))
                        .focused($primary)
                        Button(action: shuffle) {
                            Label("Aléatoire", systemImage: "shuffle").font(.system(size: 26, weight: .semibold))
                                .padding(.horizontal, 30).frame(height: 70)
                        }
                        .buttonStyle(RoundStyle(shape: .capsule))
                    }
                    .disabled(!canPlay)
                }
                Spacer()
                Menu { actions } label: {
                    Image(systemName: "ellipsis").font(.system(size: 26, weight: .semibold)).frame(width: 70, height: 70)
                }
                .buttonStyle(RoundStyle())
            }
            .padding(.top, 70)
            .focusSection()
        }
    }
}

/// Un nom qu'on ouvre (l'artiste) : il s'éclaircit et grandit un peu au focus, sans voile.
private struct LinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }

    private struct Body<Label: View>: View {
        let label: Label
        @Environment(\.isFocused) private var focused

        var body: some View {
            label
                .foregroundStyle(focused ? .white : .white.opacity(0.6))
                .scaleEffect(focused ? 1.06 : 1, anchor: .leading)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 8, y: 4)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Une plage : le numéro (un album) ou la pochette et l'artiste (une playlist). Estompée au repos,
/// claire sur un voile au focus, comme dans Musique ; un point devant celle qui joue.
struct TVTrackRow: View {
    var number: String? = nil
    var cover: String? = nil
    let title: String
    var subtitle: String? = nil
    var playing = false
    /// Pas dans les bacs : plus estompée.
    var missing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                Circle().frame(width: 10, height: 10).opacity(playing ? 1 : 0)
                if let number { Text(number).font(.system(size: 28).monospacedDigit()).frame(minWidth: 36, alignment: .leading) }
                if let cover { Cover(path: cover, size: 64, radius: 6) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 30)).oneLine()
                    if let subtitle { Text(subtitle).font(.system(size: 24)).opacity(0.7).oneLine() }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: cover == nil ? 76 : 86)
        }
        .buttonStyle(RowStyle(missing: missing))
        .padding(.vertical, 7)
    }

    private struct RowStyle: ButtonStyle {
        let missing: Bool

        func makeBody(configuration: Configuration) -> some View {
            Body(label: configuration.label, missing: missing)
        }

        private struct Body<Label: View>: View {
            let label: Label
            let missing: Bool
            @Environment(\.isFocused) private var focused

            var body: some View {
                label
                    .foregroundStyle(.white.opacity(focused ? 1 : missing ? 0.3 : 0.55))
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(focused ? 0.22 : 0)))
                    .scaleEffect(focused ? 1.02 : 1)
                    .animation(.easeOut(duration: 0.15), value: focused)
            }
        }
    }
}

// MARK: Demander

/// Un morceau qu'on n'a pas, prêt à être demandé depuis le panneau du bas.
struct PanelRequest: Identifiable {
    let id = UUID()
    let cover: String?
    let title: String
    let subtitle: String
    let recording: String?
    let request: TrackRequest
    /// Son album, quand le panneau s'ouvre ailleurs que sur sa page.
    var album: LocalAlbum? = nil
}

extension View {
    /// Le panneau du bas d'« Infos » pour demander un morceau ; Menu le referme, la page dessous
    /// ne prend plus le focus.
    func requestPanel(_ item: Binding<PanelRequest?>) -> some View {
        disabled(item.wrappedValue != nil)
            .overlay(alignment: .bottom) {
                if let request = item.wrappedValue {
                    RequestPanel(item: request) { item.wrappedValue = nil }
                        .padding(.horizontal, 80)
                        .padding(.bottom, 68)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onExitCommand { item.wrappedValue = nil }
                }
            }
            .animation(.easeInOut(duration: 0.35), value: item.wrappedValue?.id)
    }
}

private struct RequestPanel: View {
    let item: PanelRequest
    let close: () -> Void

    @Environment(\.client) private var client
    @State private var state = State.idle

    private enum State { case idle, sending, sent, failed }

    var body: some View {
        TVPanel(cover: item.cover, title: item.title, subtitle: item.subtitle, detail: detail) {
            if let recording = item.recording {
                Button { send(recording) } label: {
                    PanelLabel(state == .sent ? "Demandé" : "Demander", state == .sent ? "checkmark" : "plus")
                }
                .panelButton(first: true)
                .disabled(state == .sending || state == .sent)
            }
            if let album = item.album {
                NavigationLink(value: album) { PanelLabel("Voir l'album", "music.note.square.stack") }
                    .panelButton(first: item.recording == nil)
                    .simultaneousGesture(TapGesture().onEnded(close))
            }
        }
    }

    private var detail: String {
        switch state {
        case .idle: "Pas encore dans tes bacs"
        case .sending: "Demande en cours…"
        case .sent: "Demandé : il arrivera dans tes bacs"
        case .failed: "La demande n'est pas passée, réessaie"
        }
    }

    private func send(_ recording: String) {
        state = .sending
        Task { state = (try? await client.requestTrack(recording, item.request)) == nil ? .failed : .sent }
    }
}
