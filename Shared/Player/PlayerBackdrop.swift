import SwiftUI

/// Le fond Échos teinté par la pochette, commun aux lecteurs et à la file Apple TV.
struct PlayerBackdrop: View {
    let cover: String?
    var artworkOpacity: Double = 0.4
    @Environment(\.client) private var client
    @State private var artwork: (profile: UUID, image: UIImage)?

    private struct Key: Equatable {
        let cover: String?
        let profile: UUID
    }

    var body: some View {
        EchoBackdrop()
            .overlay {
                if let artwork, artwork.profile == client.revision {
                    Image(uiImage: artwork.image)
                        .resizable().scaledToFill()
                        .opacity(artworkOpacity)
                        .id(artwork.image)
                        .transition(.opacity)
                }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .task(id: Key(cover: cover, profile: client.revision)) {
                // Une petite image floutée en cache, même sur le grand écran de la télé.
                let next: UIImage?
                if let cover { next = await Cover.blurred(cover, client: client, radius: 32) }
                else { next = nil }
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.55)) {
                    artwork = next.map { (client.revision, $0) }
                }
            }
    }
}
