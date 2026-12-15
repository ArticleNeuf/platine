import Foundation

/// États des tâches de téléchargement du serveur. Les demandes de titres et les
/// fichiers en attente de vérification ont chacun leur propre cycle de vie.
nonisolated struct DownloadStatus {
    enum Category { case active, done, failed, unknown }
    enum Action { case manage, retry, none }
    enum Tint { case sky, sage, yellow, red, neutral }

    let category: Category
    let title: String
    let tint: Tint
    let action: Action

    init(_ raw: String) {
        // Seuls les états déjà gérés par la route ont des actions. Une valeur nouvelle
        // reste visible et ne déclenche ni nouvel essai ni annulation.
        (category, title, tint, action) = switch raw {
        case "queued":      (.active, "En file", .sky, .manage)
        case "downloading": (.active, "Téléchargement", .sky, .manage)
        case "processing":  (.active, "Traitement", .sky, .manage)
        case "pending":     (.active, "En attente", .sky, .none)
        case "searching":   (.active, "Recherche", .sky, .none)
        case "importing":   (.active, "Rangement", .sky, .none)
        case "retrying":    (.active, "Nouvel essai", .yellow, .none)
        case "completed":   (.done, "Arrivé", .sage, .none)
        case "imported":    (.done, "Dans les bacs", .sage, .none)
        case "partial":     (.done, "Incomplet", .yellow, .none)
        case "failed":      (.failed, "Échec", .red, .retry)
        case "cancelled":   (.failed, "Annulé", .red, .retry)
        default:            (.unknown, raw.isEmpty ? "État inconnu" : raw.capitalized, .neutral, .none)
        }
    }
}
