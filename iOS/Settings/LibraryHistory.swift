import SwiftUI

struct HistoryPane: View {
    @Environment(\.client) private var client
    @State private var operations: [LibraryOperation]?
    @State private var loadError: String?
    @State private var refresh = RefreshCoordinator()

    var body: some View {
        List {
            if operations == nil || loadError != nil {
                LoadStatusRow(loadError, retry: load).settingsRow()
            }
            ForEach(operations ?? []) { job in
                NavigationLink { OperationDetailView(id: job.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.item["profile_name"]?.string ?? job.mode).oneLine()
                            Text("\(job.mode) · \(job.item["origin"]?.string?.replacingOccurrences(of: "_", with: " ") ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Pill(text: LibraryLabels.state(job.state), color: LibraryLabels.color(job.state))
                    }
                }
                .settingsRow()
            }
            if operations?.isEmpty == true, loadError == nil {
                Text("Aucune opération pour l'instant.").foregroundStyle(.secondary).settingsRow()
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        await refresh.run {
            do {
                let rows = try await client.libraryOperations(limit: 50)
                guard !Task.isCancelled else { return }
                operations = rows
                loadError = nil
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }
}

/// Une opération : sa progression, ses compteurs, et pause, reprise ou arrêt.
struct OperationDetailView: View {
    let id: String

    @Environment(\.client) private var client
    @State private var job: LibraryOperation?
    @State private var loadError: String?
    @State private var refresh = RefreshCoordinator()
    @State private var stopping = false
    @State private var undo: String?
    @State private var alert: ServerAlert?

    var body: some View {
        List {
            if job == nil || loadError != nil {
                LoadStatusRow(loadError) { await refresh.run { await load() } }.settingsRow()
            }
            if let job {
                let detail = job.item
                let operation = detail["operation"] ?? detail
                let state = job.state
                Section {
                    LabeledContent("État", value: LibraryLabels.state(state))
                    LabeledContent("Mode", value: job.mode)
                    if let profile = detail["profile_name"]?.string { LabeledContent("Profil", value: profile) }
                    if let expected = operation["expected_work_count"]?.number, expected > 0 {
                        ProgressView(value: operation["completed_count"]?.number ?? 0, total: expected).tint(.sage)
                    }
                }
                .settingsRow()
                Section {
                    LabeledContent("Réussis", value: operation["succeeded_count"]?.display ?? "0")
                    LabeledContent("Échecs", value: operation["failed_count"]?.display ?? "0")
                    LabeledContent("Ignorés", value: operation["skipped_count"]?.display ?? "0")
                }
                .settingsRow()
                if job.canUndo, loadError == nil {
                    Section {
                        Button("Préparer une annulation…", systemImage: "arrow.uturn.backward") { undoPreview() }
                    } footer: {
                        Text("Un aperçu d'annulation est créé ; rien ne change avant de l'appliquer.")
                    }
                    .settingsRow()
                }
                if job.active, loadError == nil {
                    Section {
                        if state == "paused" {
                            Button("Reprendre", systemImage: "play.fill") { control("resume") }
                        } else {
                            Button("Pause", systemImage: "pause.fill") { control("pause") }
                        }
                        Button("Arrêter…", systemImage: "stop.fill", role: .destructive) { stopping = true }
                    }
                    .settingsRow()
                }
            }
        }
        .settingsStyle()
        .navigationTitle("Opération")
        .navigationDestination(item: Binding(get: { undo.map { IdentifiedJSON(value: .string($0)) } },
                                             set: { undo = $0?.value.string })) { PreviewView(id: $0.value.string ?? "") }
        .confirmationDialog("Arrêter au prochain point sûr ?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Arrêter l'opération", role: .destructive) { control("stop") }
            Button("Continuer", role: .cancel) {}
        } message: {
            Text("Les changements déjà faits sont gardés, pas annulés.")
        }
        .serverAlert($alert)
        .periodicRefresh(every: .seconds(2), using: refresh) { await load() }
    }

    private func load() async {
        do {
            let value = try await client.libraryOperation(id)
            guard !Task.isCancelled else { return }
            job = value
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    private func undoPreview() {
        Task {
            do {
                guard let job, job.canUndo, loadError == nil else { return }
                let created = try await client.undoPreview(id, revision: job.item["operation_row_revision"] ?? job.revision)
                guard !Task.isCancelled, client.revision == Session.shared.revision else { return }
                if let job = created["job_id"]?.string {
                    PreviewTokens.shared[job, client.revision] = created["preview_token"]?.string
                    undo = job
                }
            } catch {
                alert = ServerAlert(title: "Annulation impossible", message: error.localizedDescription)
            }
        }
    }

    private func control(_ action: String) {
        guard let job, job.active, loadError == nil else { return }
        Task {
            do {
                try await client.controlOperation(id, action: action, revision: job.revision)
                await refresh.run { await load() }
            } catch {
                alert = ServerAlert(title: "Opération", message: error.localizedDescription)
            }
        }
    }
}
