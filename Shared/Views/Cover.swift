import CoreImage.CIFilterBuiltins
import Coulisse
import Synchronization
import SwiftUI

/// Une pochette chargée par l'API authentifiée, gardée en mémoire.
/// Sans `size`, elle prend toute la largeur disponible.
struct Cover: View {
    let path: String?
    var size: CGFloat? = 56
    var radius: CGFloat = 6
    /// Remplit tout le cadre, sans rester carrée : le haut de la photo reste visible.
    var fills = false

    @Environment(\.client) private var client
    @Environment(\.displayScale) private var scale
    private struct Key: Equatable {
        let path: String?
        let pixels: Int
        let revision: UUID
    }

    @State private var loaded: (key: Key, image: UIImage)?
    private static let thumbnails = ThumbnailLoader()

    /// La largeur en pixels à décoder, arrondie pour partager les tailles voisines.
    /// Sans taille, une pleine largeur d'écran suffit.
    private var pixels: Int {
        let points = size ?? 400
        return min(Int((points * scale / 128).rounded(.up)) * 128, 1536)
    }

    /// Sur Apple TV, un flou SwiftUI se recalculerait à chaque trame du défilement.
    static func blurred(_ path: String, client: DroppedNeedle, radius: Double = 10) async -> UIImage? {
        await thumbnails.image("blur/\(radius)/\(path)", pixels: 320, profile: client.cache) {
            guard let small = await load(path, client: client, pixels: 320),
                  let input = CIImage(image: small) else { return nil }
            return await Task.detached(priority: .utility) { () -> UIImage? in
                let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
                guard let cg = Self.context.createCGImage(blurred, from: input.extent) else { return nil }
                return UIImage(cgImage: cg)
            }.value
        }
    }

    /// Une taille nulle garde l'original pour l'écran verrouillé, CarPlay et la couleur de l'album.
    static func load(_ path: String, client: DroppedNeedle, pixels: Int = 0) async -> UIImage? {
        await thumbnails.image(path, pixels: pixels, profile: client.cache) {
            await fetch(path, client: client, pixels: pixels)
        }
    }

    @concurrent
    private static func fetch(_ path: String, client: DroppedNeedle, pixels: Int) async -> UIImage? {
        let key = "cover " + path
        if let data = try? client.cache.read(key),
           let image = await ThumbnailLoader.decode(data, pixels: pixels) { return image }

        // Une 202 sans contenu indique une pochette en préparation. Le réseau, les 429 et les
        // erreurs serveur se retentent aussi. Une 404 est définitive.
        for delay in [0, 1, 2, 3, 5] {
            guard client.cache.isValid, !Task.isCancelled else { return nil }
            do {
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                let data = try await client.image(path)
                if data.isEmpty { continue }
                guard let image = await ThumbnailLoader.decode(data, pixels: pixels) else { return nil }
                try? client.cache.store(data, for: key)
                return image
            } catch let DroppedNeedle.Failure.status(code, _) where code != 429 && code < 500 {
                return nil
            } catch is CancellationError {
                return nil
            } catch {}
        }
        return nil
    }

    nonisolated private static let context = CIContext()

    /// La couleur moyenne d'une pochette, calculée hors du fil principal sur une petite vignette.
    static func tint(path: String, client: DroppedNeedle) async -> Color? {
        guard let small = await load(path, client: client, pixels: 128), !Task.isCancelled else { return nil }
        return await Task.detached(priority: .utility) { Self.tint(of: small) }.value
    }

    /// La couleur moyenne d'une pochette, pour teinter la page de l'album.
    nonisolated static func tint(of image: UIImage) -> Color? {
        guard let input = CIImage(image: image) else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }

    /// Précharge plusieurs pochettes en parallèle (grille Apple TV).
    static func prefetch(_ paths: [String], pixels: Int, client: DroppedNeedle) {
        guard !paths.isEmpty else { return }
        Task {
            await withTaskGroup(of: Void.self) { group in
                var next = 0
                let limit = min(6, paths.count)
                while next < limit {
                    let path = paths[next]
                    next += 1
                    group.addTask { _ = await Self.load(path, client: client, pixels: pixels) }
                }
                while await group.next() != nil, next < paths.count {
                    let path = paths[next]
                    next += 1
                    group.addTask { _ = await Self.load(path, client: client, pixels: pixels) }
                }
            }
        }
    }

    private static let empty = Color(white: 0.2)

    var body: some View {
        let key = Key(path: path, pixels: pixels, revision: client.revision)
        let current = loaded?.key == key ? loaded?.image : nil
        let cached = current == nil ? path.flatMap { Self.thumbnails.cached($0, pixels: key.pixels, profile: client.cache) } : nil
        Group {
            // Un gris neutre en attendant (ou sans) pochette : pas la teinte de l'app.
            if fills {
                Self.empty
            } else {
                Self.empty.frame(width: size, height: size).aspectRatio(1, contentMode: .fit)
            }
        }
            .overlay(alignment: .top) {
                // Déjà décodée : affichée dès la première image, sans passer par l'icône.
                if let image = current ?? cached {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "opticaldisc").font(.title2).foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            .task(id: key) {
                guard !Task.isCancelled, client.cache.isValid else { return }
                guard let path else { loaded = nil; return }
                guard current == nil else { return }
                // Conserver aussi le succès immédiat. NSCache peut évincer la vignette
                // dès le rendu, ou le préchargement se terminer avant cette tâche.
                if let image = cached ?? Self.thumbnails.cached(path, pixels: key.pixels, profile: client.cache) {
                    loaded = (key, image)
                    return
                }
                loaded = nil
                guard let image = await Self.load(path, client: client, pixels: key.pixels),
                      !Task.isCancelled, client.cache.isValid else { return }
                loaded = (key, image)
            }
    }
}

#if DEBUG
/// ponytail: la vérification, lancée avec `-platineSelfTest YES` : une pochette d'abord en 202, puis servie ;
/// une 404 qu'on ne redemande pas. Le résultat s'imprime, c'est du réseau simulé mais du temps réel (3 s).
extension Cover {
    static func check() {
        URLProtocol.registerClass(CoverStub.self)
        Task {
            let client = DroppedNeedle(server: URL(string: "https://stub.platine")!)
            let pending = await load("https://stub.platine/pending", client: client)
            let missing = await load("https://stub.platine/missing", client: client)
            let calls = CoverStub.calls.withLock { $0 }
            let ok = pending != nil && calls["/pending"] == 3 && missing == nil && calls["/missing"] == 1
            print("platine cover test: \(ok ? "ok" : "ÉCHEC \(calls)")")
            URLProtocol.unregisterClass(CoverStub.self)
        }
    }
}

private nonisolated final class CoverStub: URLProtocol {
    static let calls = Mutex<[String: Int]>([:])

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "stub.platine" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path() ?? ""
        let call = Self.calls.withLock { $0[path, default: 0] += 1; return $0[path, default: 0] }
        let png = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }
        let status = path == "/missing" ? 404 : call < 3 ? 202 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        if status == 200 { client?.urlProtocol(self, didLoad: png) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
