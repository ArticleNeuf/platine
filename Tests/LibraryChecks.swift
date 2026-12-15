import Foundation

extension ModelChecks {
    private static func checkPage<Page: Decodable>(_ type: Page.Type) {
        let decoder = JSONDecoder()
        for body in [#"{}"#, #"{"error":"indisponible"}"#, #"{"items":null}"#, #"{"items":{}}"#, #"{"items":"[]"}"#] {
            precondition((try? decoder.decode(type, from: Data(body.utf8))) == nil, "\(type) a accepté \(body)")
        }
        precondition((try? decoder.decode(type, from: Data(#"{"items":[]}"#.utf8))) != nil)
    }

    private static func checkTrackOrder() {
        func local(_ id: String, _ title: String) -> Track {
            Track(id: id, title: title, artist: "", album: "", cover: nil, duration: nil, albumID: nil, format: nil)
        }
        func catalog(_ disc: Int, _ position: Int, _ title: String) -> CatalogTrack {
            CatalogTrack(position: position, title: title, discNumber: disc, length: nil, recordingId: nil)
        }
        let tracks = [local("a", "Reprise"), local("b", "Reprise"), local("c", "Bonus")]
        let references = [catalog(2, 1, "Reprise"), catalog(1, 2, "Absent"),
                          catalog(2, 2, "Reprise"), catalog(1, 1, "Reprise")]
        let rows = AlbumTrackEntry.ordered(tracks, catalog: references)
        precondition(rows.map(\.id) == ["owned-a", "missing-1-2-Absent", "owned-b", "missing-2-2-Reprise", "owned-c"])
        let positions = rows.compactMap { row -> Int? in
            if case let .owned(_, number) = row { return number }
            return nil
        }
        precondition(positions == [1, 1, 3])
        precondition(AlbumTrackEntry.ordered(tracks, catalog: nil).map(\.id) == ["owned-a", "owned-b", "owned-c"])
    }

    static func library() {
        checkPage(LocalAlbumPage.self)
        checkPage(LocalTrackPage.self)
        checkPage(LibraryArtists.self)
        checkPage(LibraryTracks.self)
        checkPage(TopAlbumRange.self)
        checkPage(Crate.self)
        let mixed = Data(#"{"items":[{"id":"a"},null,{"sans":"id"},{"id":"b"}]}"#.utf8)
        let valid = try? JSONDecoder().decode(LocalAlbumPage.self, from: mixed)
        precondition(valid?.items.map(\.id) == ["a", "b"])
        checkTrackOrder()
        let job = JSON.object([
            "operation": .object(["id": .string("job-1"), "state": .string("ready"), "row_revision": .number(2)]),
            "mode": .string("preview"),
        ])
        let ready = LibraryOperation(job)
        precondition(ready?.id == "job-1" && ready?.revision == .number(2))
        precondition(ready?.ready == true && ready?.mode == "Aperçu")
        var activation = job
        activation["activation_preview"] = .bool(true)
        precondition(LibraryOperation(activation)?.ready == false)
        precondition(LibraryOperation(.null, id: "absent") == nil)
        precondition(LibraryOperation(.object(["state": .string("ready")])) == nil)

        var detail = JSON.object(["state": .string("paused"), "operation_row_revision": .number(3)])
        let paused = LibraryOperation(detail, id: "job-1")
        precondition(paused?.active == true && paused?.revision == .number(3))
        detail["undo_available_count"] = .number(2)
        detail["state"] = .string("succeeded")
        precondition(LibraryOperation(detail, id: "job-1")?.canUndo == true)
        detail["state"] = .string("future")
        detail["mode"] = .string("test")
        let unknown = LibraryOperation(detail, id: "job-1")
        precondition(unknown?.active == false && unknown?.canUndo == false && unknown?.ready == false)
        precondition(unknown?.mode == "Test" && LibraryLabels.state(unknown?.state) == "Future")

        var preview = JSON.object(["ready_for_confirmation": .bool(true), "state": .string("ready")])
        precondition(!LibraryPreview(detail: preview).canApply)
        preview["summary.eligible_count"] = .number(1)
        preview["summary.warning_count"] = .number(2)
        precondition(LibraryPreview(detail: preview).eligibleCount == 3)
        precondition(LibraryPreview(detail: preview).canApply)
        for key in ["stale", "expired"] {
            var outdated = preview
            outdated[key] = .bool(true)
            precondition(!LibraryPreview(detail: outdated).canApply && LibraryPreview(detail: outdated).finished)
        }
        preview["proposed_settings_revision"] = .string("v2")
        precondition(!LibraryPreview(detail: preview).canApply)
        preview["proposed_settings_revision"] = .null
        preview["state"] = .string("failed")
        precondition(!LibraryPreview(detail: preview).canApply)
    }
}
