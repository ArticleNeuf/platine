import Foundation

/// Un seul parcours complet par requête. Le point de reprise reste privé jusqu'à
/// la dernière page, afin de conserver l'index précédent en cas d'échec.
@MainActor
final class CursorLoader<Element: Identifiable> {
    enum Failure: LocalizedError {
        case cycle
        var errorDescription: String? { "Le serveur a renvoyé un curseur déjà parcouru." }
    }

    private struct Progress {
        let query: String
        var next: String?
        var visited = Set<String>()
        var items: [Element] = []
        var ids = Set<Element.ID>()
    }

    private var resume: Progress?
    private var generation = 0

    func load(query: String = "", disk: Bool = false,
              page: (String?) async throws -> (items: [Element], next: String?)) async throws -> [Element] {
        try Task.checkCancellation()
        generation &+= 1
        let ticket = generation
        var progress = Progress(query: query)
        if !disk, let resume, resume.query == query { progress = resume }
        resume = nil
        do {
            repeat {
                try Task.checkCancellation()
                let result = try await page(progress.next)
                try Task.checkCancellation()
                guard generation == ticket else { throw CancellationError() }
                if let cursor = result.next, !progress.visited.insert(cursor).inserted {
                    throw Failure.cycle
                }
                for item in result.items where progress.ids.insert(item.id).inserted {
                    progress.items.append(item)
                }
                progress.next = result.next
            } while progress.next != nil
            return progress.items
        } catch {
            guard generation == ticket, !Task.isCancelled else { throw CancellationError() }
            if !disk, !(error is CancellationError) { resume = progress }
            throw error
        }
    }
}
