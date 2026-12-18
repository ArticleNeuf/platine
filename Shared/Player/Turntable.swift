import SwiftUI

/// La lumière reste fixe sur les sillons circulaires. Seule l'étiquette a besoin
/// d'être redessinée pendant la rotation.
struct Turntable: View {
    let cover: String?
    let isPlaying: Bool
    var showsArm = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spun: TimeInterval = 0
    @State private var since: Date?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                VinylSurface()
                label(side)
                if showsArm { Tonearm(side: side, playing: isPlaying) }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .onChange(of: isPlaying && !reduceMotion, initial: true) { _, spinning in
            // Le disque repart à l'angle où il s'est arrêté.
            if let since { spun += Date.now.timeIntervalSince(since) }
            since = spinning ? .now : nil
        }
    }

    private func label(_ side: CGFloat) -> some View {
        let diameter = side * 0.35
        return ZStack {
            Circle().fill(.black)
                .frame(width: diameter + 3)
            TimelineView(.animation(paused: since == nil)) { context in
                let seconds = spun + (since.map { context.date.timeIntervalSince($0) } ?? 0)
                Group {
                    if let cover {
                        Cover(path: cover, size: diameter, radius: 0)
                    } else {
                        // L’étiquette du disque de l’icône quand la pochette manque.
                        Circle()
                            .fill(Color.echoGradient)
                            .overlay(Circle().strokeBorder(Color.brandContent.opacity(0.25), lineWidth: 1.5).padding(diameter * 0.18))
                            .overlay(Circle().fill(.white.opacity(0.22)).scaleEffect(0.43))
                    }
                }
                .clipShape(.circle)
                .rotationEffect(.degrees(seconds / 4.2 * 360))
            }
            .frame(width: diameter, height: diameter)
            .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1))
            // L'axe métallique reste fixe pendant que l'étiquette tourne.
            Circle()
                .fill(LinearGradient(colors: [.white, .gray, Color(white: 0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.black.opacity(0.65), lineWidth: 0.8))
                .frame(width: side * 0.024)
                .shadow(color: .black.opacity(0.8), radius: 1, y: 1)
        }
    }
}

/// Le même pressage sur la platine et dans les pochettes de la file TV.
struct VinylSurface: View {
    // Deux éventails de lumière, avec un reflet plus fin sur le côté éclairé.
    private static let highlights = AngularGradient(stops: [
        .init(color: .clear, location: 0),
        .init(color: .white.opacity(0.035), location: 0.055),
        .init(color: .white.opacity(0.15), location: 0.093),
        .init(color: .white.opacity(0.09), location: 0.108),
        .init(color: .white.opacity(0.12), location: 0.12),
        .init(color: .clear, location: 0.195),
        .init(color: .clear, location: 0.47),
        .init(color: .white.opacity(0.04), location: 0.54),
        .init(color: .white.opacity(0.17), location: 0.585),
        .init(color: .white.opacity(0.23), location: 0.598),
        .init(color: .white.opacity(0.1), location: 0.613),
        .init(color: .white.opacity(0.14), location: 0.625),
        .init(color: .white.opacity(0.035), location: 0.665),
        .init(color: .clear, location: 0.745),
        .init(color: .clear, location: 1)
    ], center: .center)

    var body: some View {
        Circle()
            .fill(Color(white: 0.045))
            .overlay(Circle().fill(Self.highlights))
            .overlay {
                Canvas { context, size in
                    let side = size.width
                    let bounds = CGRect(origin: .zero, size: size)
                    func ring(_ inset: CGFloat, _ color: Color, _ width: CGFloat) {
                        let path = Path(ellipseIn: bounds.insetBy(dx: inset, dy: inset))
                        context.stroke(path, with: .color(color), lineWidth: width)
                    }
                    // La densité varie légèrement d'une plage à l'autre. Le dessin
                    // est déterministe pour rester stable en défilant sur la télé.
                    let bands: [CGFloat] = [0.014, 0.079, 0.128, 0.207, 0.252, 0.296]
                    let pitch = max(1.5, side / 350)
                    for (start, end) in zip(bands, bands.dropFirst()) {
                        let spacing = pitch * (1 + 0.09 * sin(start * 100))
                        ring(side * start, .black.opacity(0.3), pitch * 0.9)
                        for inset in stride(from: side * start + spacing, to: side * end - spacing, by: spacing) {
                            let light = 0.06 + 0.018 * sin(inset * 0.48)
                            ring(inset, .white.opacity(light), 0.5)
                            ring(inset + spacing / 2, .black.opacity(0.28), 0.65)
                        }
                    }
                    // Zone lisse de fin de face, puis rebord légèrement surélevé.
                    ring(side * 0.296, .white.opacity(0.08), 0.6)
                    ring(side * 0.317, .white.opacity(0.12), 0.7)
                    ring(side * 0.009, .white.opacity(0.16), 0.8)
                }
            }
            .overlay {
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .black, .white.opacity(0.18)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.46), radius: 12, y: 10)
    }
}

private struct Tonearm: View {
    let side: CGFloat
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pivot = UnitPoint(x: 0.92, y: 0.08)
    private let metal = LinearGradient(colors: [.gray, .white, Color(white: 0.68), Color(white: 0.29), .gray],
                                       startPoint: .leading, endPoint: .trailing)

    var body: some View {
        // Le cadre du bras couvre le disque entier, même lorsque son axe est hors de l'écran.
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Capsule().fill(metal).frame(width: side * 0.018, height: side * 0.46)
                RoundedRectangle(cornerRadius: 2).fill(metal)
                    .frame(width: side * 0.028, height: side * 0.032)
                    .overlay { Rectangle().fill(.black.opacity(0.7)).frame(height: side * 0.007) }
                cartridge
            }
            .position(x: side * pivot.x, y: side * (pivot.y + 0.28))

            RoundedRectangle(cornerRadius: side * 0.009)
                .fill(metal)
                .frame(width: side * 0.054, height: side * 0.052)
                .position(x: side * pivot.x, y: side * (pivot.y - 0.047))
            Circle()
                .fill(Color(white: 0.12))
                .overlay(Circle().strokeBorder(metal, lineWidth: side * 0.007))
                .overlay(Circle().fill(metal).padding(side * 0.021))
                .frame(width: side * 0.087)
                .position(x: side * pivot.x, y: side * pivot.y)
        }
        .frame(width: side, height: side)
        .compositingGroup()
        .shadow(color: .black.opacity(0.75), radius: side * 0.007, x: side * 0.007, y: side * 0.012)
        // Au repos le diamant quitte le bord, mais le bras reste sous la pochette sur la télé.
        .rotationEffect(.degrees(playing ? 18 : -8.5), anchor: pivot)
        .animation(reduceMotion ? nil : .spring(duration: 0.85, bounce: 0.12), value: playing)
        .allowsHitTesting(false)
    }

    private var cartridge: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.007)
        return shape
            .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.075)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(.white.opacity(0.46), lineWidth: 0.9))
            .overlay(alignment: .top) {
                HStack(spacing: side * 0.015) {
                    Circle().fill(metal).frame(width: side * 0.008)
                    Circle().fill(metal).frame(width: side * 0.008)
                }
                .padding(.top, side * 0.01)
            }
            .overlay(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.brand)
                    .frame(width: side * 0.035, height: side * 0.016)
                    .padding(.bottom, side * 0.005)
            }
            .frame(width: side * 0.048, height: side * 0.068)
    }
}

/// Un vinyle dessiné : le bord, un sillon, l'étiquette et son trou.
struct VinylGlyph: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(lineWidth: 2)
            Circle().strokeBorder(lineWidth: 1).padding(5).opacity(0.6)
            Circle().frame(width: 7, height: 7)
            Circle().fill(.black).frame(width: 2, height: 2).blendMode(.destinationOut)
        }
        .compositingGroup()
        .frame(width: 22, height: 22)
    }
}
