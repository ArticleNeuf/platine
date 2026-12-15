import Foundation

/// La liste des opérations et leur fiche n’imbriquent pas toujours les mêmes champs.
/// Un état inconnu reste affichable, sans proposer de commande qui modifie les fichiers.
nonisolated struct LibraryOperation: Identifiable, Sendable {
    let id: String
    let item: JSON
    let state: String
    let revision: JSON?
    var active: Bool { ["queued", "running", "paused"].contains(state) }
    var ready: Bool { state == "ready" && item["activation_preview"]?.bool != true }
    var canUndo: Bool { ["succeeded", "stopped"].contains(state) && (item["undo_available_count"]?.int ?? 0) > 0 }
    var mode: String { LibraryLabels.mode(item["mode"]?.string) }

    init?(_ item: JSON, id fallback: String? = nil) {
        guard case .object = item else { return nil }
        let operation = item["operation"] ?? item
        guard case .object = operation else { return nil }
        guard let id = operation["id"]?.string ?? fallback, !id.isEmpty else { return nil }
        self.id = id
        self.item = item
        state = operation["state"]?.string ?? ""
        revision = operation["row_revision"] ?? item["operation_row_revision"]
    }
}

nonisolated struct LibraryPreview: Sendable {
    let detail: JSON

    var eligibleCount: Int {
        let eligible = detail["summary.eligible_count"]?.int ?? 0
        let warnings = detail["summary.warning_count"]?.int ?? 0
        guard eligible >= 0, warnings >= 0, eligible <= Int.max - warnings else { return 0 }
        return eligible + warnings
    }

    var ready: Bool {
        detail["ready_for_confirmation"]?.bool == true && detail["stale"]?.bool != true && detail["expired"]?.bool != true
            && (detail["state"]?.string ?? "ready") == "ready"
    }

    var canApply: Bool {
        ready && eligibleCount > 0 && (detail["proposed_settings_revision"] ?? .null) == .null
    }

    var finished: Bool {
        detail["ready_for_confirmation"]?.bool == true || detail["stale"]?.bool == true || detail["expired"]?.bool == true
            || ["failed", "cancelled", "discarded", "stopped", "succeeded"].contains(detail["state"]?.string ?? "")
    }
}

nonisolated enum LibraryLabels {
    static func state(_ state: String?) -> String {
        ["queued": "En file", "running": "En cours", "pausing": "Mise en pause…", "paused": "En pause", "stopping": "Arrêt…",
         "ready": "Prêt", "succeeded": "Réussi", "failed": "Échec", "cancelled": "Annulé", "stopped": "Arrêté"][state ?? ""]
            ?? (state?.capitalized ?? "")
    }

    static func mode(_ mode: String?) -> String {
        ["preview": "Aperçu", "apply": "Application", "automatic_apply": "Application automatique", "undo": "Annulation",
         "baseline_restore": "Retour à l'origine", "duplicate_resolution": "Doublons"][mode ?? ""] ?? (mode?.capitalized ?? "")
    }
}

extension JSON {
    nonisolated var int: Int? { number.flatMap { Int(exactly: $0.rounded(.towardZero)) } }
}
