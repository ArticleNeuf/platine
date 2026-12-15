import SwiftUI

/// Les routes et la validation du protocole restent propres à DroppedNeedle.
extension DroppedNeedle {
    func libraryOperations(limit: Int) async throws -> [LibraryOperation] {
        let page = try await json("GET", "/library/management/operations?limit=\(limit)")
        guard let rows = page["items"]?.array else { throw URLError(.cannotParseResponse) }
        return try rows.map {
            guard let operation = LibraryOperation($0) else { throw URLError(.cannotParseResponse) }
            return operation
        }
    }

    func libraryOperation(_ id: String) async throws -> LibraryOperation {
        let detail = try await json("GET", "/library/management/operations/\(id)")
        guard let operation = LibraryOperation(detail, id: id), operation.id == id else { throw URLError(.cannotParseResponse) }
        return operation
    }

    func controlOperation(_ id: String, action: String, revision: JSON?) async throws {
        _ = try await json("POST", "/library/operations/\(id)/\(action)",
                           body: .object(["expected_row_revision": revision ?? .null]))
    }

    func undoPreview(_ id: String, revision: JSON?) async throws -> JSON {
        try await json("POST", "/library/management/operations/\(id)/undo-preview", body: .object([
            "expected_operation_row_revision": revision ?? .null,
            "idempotency_key": .string(UUID().uuidString.lowercased()),
        ]))
    }

    func discardPreview(_ id: String, revision: JSON?) async throws {
        _ = try await json("POST", "/library/management/previews/\(id)/discard",
                           body: .object(["expected_operation_row_revision": revision ?? .null]))
    }

    func applyPreview(_ id: String, token: String, revision: JSON?) async throws -> JSON {
        try await json("POST", "/library/management/previews/\(id)/apply", body: .object([
            "preview_token": .string(token), "expected_operation_row_revision": revision ?? .null,
            "idempotency_key": .string(UUID().uuidString.lowercased()), "confirmation": .bool(true),
        ]))
    }

    func libraryActivity() async throws -> JSON {
        let activity = try await json("GET", "/library/activity")
        guard activity["work_items"]?.array != nil else { throw URLError(.cannotParseResponse) }
        return activity
    }

    func librarySettings() async throws -> JSON {
        let value = try await json("GET", "/settings/library")
        guard case .object = value else { throw URLError(.cannotParseResponse) }
        return value
    }

    func startLibraryScan(_ kind: String, revision: JSON?, scopes: JSON = .array([])) async throws -> JSON {
        try await json("POST", "/library/scan/runs", body: .object([
            "kind": .string(kind), "scope_ids": scopes, "expected_policy_revision": revision ?? .null,
        ]))
    }

    func applyLibraryPolicy(_ settings: JSON) async throws -> Int {
        let scopes = settings["affected_scope_ids"] ?? .array([])
        let preview = try await json("POST", "/settings/library/policy-apply-preview", body: .object([
            "scope_ids": scopes, "expected_policy_revision": settings["pending_policy_revision"] ?? .null,
        ]))
        guard let revision = preview["policy_revision"], revision != .null else { throw URLError(.cannotParseResponse) }
        try Task.checkCancellation()
        _ = try await startLibraryScan("policy_reconcile", revision: revision, scopes: preview["scope_ids"] ?? scopes)
        return preview["estimated_file_count"]?.int ?? 0
    }

    func previewLibraryPolicy(_ settings: JSON, revision: JSON?) async throws -> JSON {
        try await json("POST", "/settings/library/policy-impact", body: .object([
            "settings": settings, "expected_policy_revision": revision ?? .null,
        ]))
    }

    func saveLibrarySettings(_ settings: JSON, revision: JSON) async throws -> JSON {
        try await json("PUT", "/settings/library", body: .object([
            "settings": settings, "expected_policy_revision": revision,
        ]))
    }
}

extension LibraryLabels {
    static func color(_ state: String?) -> Color {
        switch state {
        case "succeeded": .sage
        case "failed", "cancelled", "stopped": .red
        case "ready": .sky
        default: .yellow
        }
    }
}
