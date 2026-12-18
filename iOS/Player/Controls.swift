import AVKit
import Combine
import MediaPlayer
import SwiftUI

/// Commandes du menu du morceau sur iPhone, iPad et Mac.
struct PlaybackMenuActions: View {
    @Environment(Player.self) private var player
    let open: (Route?) -> Void

    var body: some View {
        if let route = player.current?.albumRoute {
            Button("Aller à l'album", systemImage: "square.stack") { open(route) }
        }
        if let route = player.current?.artistRoute {
            Button("Aller à l'artiste", systemImage: "music.microphone") { open(route) }
        }
        Button("Mélanger la pile", systemImage: "shuffle") { player.shuffleUpcoming() }
            .disabled(player.upcoming.count < 2)
        Button("Vider la pile", systemImage: "text.badge.minus", role: .destructive) { player.clearUpcoming() }
            .disabled(player.upcoming.isEmpty)
    }
}

/// La grande pochette du lecteur, avec un filet pour les illustrations très sombres.
struct PlayerCover: View {
    let cover: String?

    var body: some View {
        Group {
            if let cover {
                Cover(path: cover, size: nil, radius: 14)
            } else {
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [.base300, .base100], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { Image("Record").resizable().scaledToFit().scaleEffect(0.8) }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.2)))
        .shadow(color: .black.opacity(0.46), radius: 22, y: 14)
    }
}

/// Le bouton principal, commun au lecteur et au mini-lecteur Mac.
struct PlayPauseButton: View {
    @Environment(Player.self) private var player
    let diameter: CGFloat

    var body: some View {
        Button { player.toggle() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .contentTransition(.symbolEffect(.replace))
                .offset(x: player.isPlaying ? 0 : diameter * 0.025)
                .frame(width: diameter, height: diameter)
                .foregroundStyle(.white)
                .contentShape(.circle)
        }
        .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
        .pointer()
    }
}

/// Les compteurs et le curseur suivent ensemble la position choisie sous le doigt.
struct PlaybackTimeline: View {
    @Environment(Player.self) private var player
    @State private var scrubbing: Double?

    var body: some View {
        let position = scrubbing ?? player.elapsed
        VStack(spacing: 0) {
            Scrubber(elapsed: player.elapsed, duration: player.duration, scrubbing: $scrubbing) {
                player.seek(to: $0)
            }
            HStack(spacing: 8) {
                Text(clock(position)).frame(maxWidth: .infinity, alignment: .leading)
                if let format = player.current?.format, !format.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Label(format.uppercased(), systemImage: "waveform")
                        Text(format.uppercased())
                    }
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: 100)
                }
                Text("−" + clock(max(player.duration - position, 0)))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .lineLimit(1)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.72))
        }
        .onChange(of: player.current?.id) { scrubbing = nil }
    }
}

private struct Scrubber: View {
    let elapsed: Double
    let duration: Double
    /// La position sous le doigt, partagée avec les compteurs de temps.
    @Binding var scrubbing: Double?
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            let progress = PlaybackProgress.fraction(at: scrubbing ?? elapsed, duration: duration)
            let x = geometry.size.width * progress
            Capsule().fill(.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.echoGradient)
                        .opacity(scrubbing == nil ? 0.86 : 1)
                        .frame(width: x)
                }
                .frame(height: scrubbing == nil ? 5 : 10)
                .overlay(alignment: .leading) {
                    let size: CGFloat = scrubbing == nil ? 10 : 16
                    Circle()
                        .fill(.white)
                        .frame(width: size, height: size)
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .offset(x: x - size / 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            scrubbing = PlaybackProgress.position(x: drag.location.x, width: geometry.size.width, duration: duration)
                        }
                        .onEnded { _ in
                            if let scrubbing { seek(scrubbing) }
                            scrubbing = nil
                        }
                )
                .animation(.spring(duration: 0.3), value: scrubbing == nil)
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(clock(elapsed))
        .accessibilityAdjustableAction { direction in
            guard duration.isFinite, duration > 0 else { return }
            seek(min(max(elapsed + (direction == .increment ? 15 : -15), 0), duration))
        }
    }
}

/// La barre de volume de Musique. Elle règle le volume du système par un
/// MPVolumeView caché (seul moyen public), et suit les boutons de l'iPhone.
/// Le simulateur et le Mac n'ont pas de volume système réglable : on y règle celui de l'app.
struct VolumeBar: View {
    @Environment(Player.self) private var player
    @State private var level = AVAudioSession.sharedInstance().outputVolume
    @State private var slider: UISlider?
    @State private var dragging = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(dragging ? Color.echoSecondary : .white.opacity(0.6))
                        .frame(width: geometry.size.width * CGFloat(level))
                }
                .frame(height: dragging ? 10 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            dragging = true
                            set(Float(min(max(drag.location.x / geometry.size.width, 0), 1)))
                        }
                        .onEnded { _ in dragging = false }
                )
                .animation(.spring(duration: 0.3), value: dragging)
            }
            .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill")
        }
        .background { HiddenVolumeView(slider: $slider).frame(width: 1, height: 1).opacity(0.01) }
        .onReceive(AVAudioSession.sharedInstance().publisher(for: \.outputVolume).receive(on: RunLoop.main)) {
            if !dragging, !Self.simulator { level = $0 }
        }
        .onAppear { if Self.simulator { level = player.volume } }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(Text(Double(level), format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            set(min(max(level + (direction == .increment ? 0.1 : -0.1), 0), 1))
        }
    }

    private func set(_ value: Float) {
        level = value
        if Self.simulator { player.volume = value } else { slider?.value = value }
    }

    #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
    private static let simulator = true
    #else
    private static let simulator = false
    #endif
}

private struct HiddenVolumeView: UIViewRepresentable {
    @Binding var slider: UISlider?

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        Task { slider = view.subviews.lazy.compactMap { $0 as? UISlider }.first }
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

/// Sous les commandes, comme dans Musique : « À suivre » quand un disque
/// tourne (on y saute, on remonte, on retire, on mélange ; quand la pile
/// s'épuise, le lecteur la complète depuis le bac), et le bac lui-même
/// quand la platine est à l'arrêt.
struct QueueSection: View {
    @Environment(Player.self) private var player
    @Environment(\.client) private var client
    @State private var crate: [CrateTrack]?

    var body: some View {
        if player.current == nil { idle } else { upNext }
    }

    private var upNext: some View {
        let upcoming = Array(player.upcoming)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    ShelfTitle("À suivre")
                    if !upcoming.isEmpty {
                        Text(upcoming.count == 1 ? "1 morceau" : "\(upcoming.count) morceaux")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { player.shuffleUpcoming() } label: { Image(systemName: "shuffle") }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Mélanger la pile")
                    .clickDisabled(upcoming.count < 2)
                // Comme dans Musique : rien, toute la pile, puis le morceau seul.
                Button {
                    player.cycleRepeat()
                } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                        .foregroundStyle(player.repeatMode == .off ? Color.white : Color.brandContent)
                }
                .buttonStyle(.glass)
                .tint(player.repeatMode == .off ? nil : Color.echoButton)
                .background(player.repeatMode == .off ? Color.clear : Color.echoButton, in: .capsule)
                .accessibilityLabel("Répéter")
                .pointer()
                .accessibilityValue(["off": "Non", "all": "La pile", "one": "Ce morceau"][player.repeatMode.rawValue] ?? "")
            }

            LazyVStack(spacing: 14) {
                ForEach(Array(upcoming.enumerated()), id: \.element.id) { offset, track in
                    TrackRow(track: track, menu: false) { player.jump(to: player.index + 1 + offset) }
                        .contextMenu {
                            Button("Lire maintenant", systemImage: "play.fill") {
                                player.jump(to: player.index + 1 + offset)
                            }
                            Button("Mettre en haut de la pile", systemImage: "arrow.up.to.line") {
                                player.moveUpcoming(from: IndexSet(integer: offset), to: 0)
                            }
                            Button("Retirer de la pile", systemImage: "minus.circle", role: .destructive) {
                                player.removeUpcoming(at: IndexSet(integer: offset))
                            }
                        }
                        .onAppear { if offset >= upcoming.count - 3 { player.refillIfNeeded() } }
                }
                if upcoming.isEmpty {
                    if player.refilling {
                        ProgressView("Remplissage de la pile…").frame(maxWidth: .infinity)
                    } else {
                        Text(endOfQueue).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if player.canRetryRefill {
                    Button("Réessayer de remplir la pile", systemImage: "arrow.clockwise") {
                        player.refillIfNeeded(manual: true)
                    }
                    .font(.subheadline)
                }
            }
            .onChange(of: upcoming.isEmpty, initial: true) { _, empty in
                if empty { player.refillIfNeeded() }
            }
        }
    }

    private var endOfQueue: String {
        switch player.repeatMode {
        case .off: "La lecture s’arrête après ce morceau."
        case .all where player.canSkipForward: "La pile reprend au premier morceau."
        case .one, .all: "Ce morceau se répète."
        }
    }

    /// Platine à l'arrêt : le bac de la Listening Room, prêt à poser.
    private var idle: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfTitle("Dans le bac")
            LazyVStack(spacing: 14) {
                switch crate {
                case nil:
                    ProgressView().frame(maxWidth: .infinity)
                case let items? where items.isEmpty:
                    Text("Le bac est vide.").font(.subheadline).foregroundStyle(.white.opacity(0.5))
                case let items?:
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        TrackRow(track: item.track) {
                            player.play(items.map(\.track), from: index, using: client)
                        }
                    }
                }
            }
        }
        .task {
            // Une erreur réseau laisse le bac vide plutôt qu'un chargement sans fin.
            crate = (try? await client.crate().items) ?? []
        }
    }
}
