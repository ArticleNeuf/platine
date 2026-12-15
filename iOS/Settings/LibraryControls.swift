import SwiftUI

/// Les contrôles de la discothèque, pour les admins (`/library/management` et
/// `/library/review` du web), rangés comme l'app Réglages : ce qui tourne en
/// direct en haut, puis une page par sujet.
struct LibraryControlsView: View {
    @Environment(\.client) private var client
    @State private var activity: JSON?
    @State private var reviews = 0
    @State private var ready = 0
    @State private var loadError: String?
    @State private var refresh = RefreshCoordinator()

    var body: some View {
        List {
            Section {
                let work = (activity?["work_items"]?.array ?? []).filter { $0["synthetic"]?.bool != true }
                if loadError != nil || activity == nil {
                    LoadStatusRow(loadError) { await refresh.run { await load() } }
                }
                if activity != nil, work.isEmpty, loadError == nil {
                    Label("Tout est calme", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
                ForEach(work.indices, id: \.self) { index in
                    let item = work[index]
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ActivityPane.title(item)).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(LibraryLabels.state(item["state"]?.string)).font(.caption).foregroundStyle(.secondary)
                        }
                        if let total = item["total"]?.number, total > 0, item["indeterminate"]?.bool != true {
                            ProgressView(value: min(item["processed"]?.number ?? 0, total), total: total).tint(.sage)
                        } else {
                            ProgressView().progressViewStyle(.linear).tint(.sage)
                        }
                        if let phase = item["phase"]?.string {
                            Text(ActivityPane.phase(phase)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("En direct")
            }
            .settingsRow()

            Section("Discothèque") {
                link("Analyse et identification", "magnifyingglass", .blue) { ActivityPane().paneStyle("Analyse") }
                link("Revue des albums", "checklist", .orange, badge: reviews) { ReviewPane().paneStyle("Revue") }
                link("Doublons d'artistes", "person.2.fill", .purple) { ArtistDeskView() }
            }
            .settingsRow()

            Section {
                link("Ranger les fichiers", "wand.and.stars", .sage.mix(with: .green, by: 0.3), badge: ready) {
                    OrganizePane().paneStyle("Ranger")
                }
                link("Automatisation", "gearshape.2.fill", .gray) { AutomationPane().paneStyle("Automatisation") }
                link("Historique des opérations", "clock.arrow.circlepath", .indigo) { HistoryPane().paneStyle("Historique") }
            } header: {
                Text("Fichiers")
            } footer: {
                Text("Rien n'est écrit dans tes fichiers sans un aperçu que tu appliques.")
            }
            .settingsRow()
        }
        .settingsStyle()
        .navigationTitle("Admin")
        .periodicRefresh(every: .seconds(3), using: refresh) { await load() }
    }

    private func load() async {
        async let activity = try? client.libraryActivity()
        async let reviews = try? client.json("GET", "/library/reviews?state=pending&limit=1")
        async let operations = try? client.libraryOperations(limit: 20)
        let (live, pending, jobs) = await (activity, reviews, operations)
        guard !Task.isCancelled else { return }
        self.activity = live ?? self.activity
        self.reviews = pending?["total"]?.int ?? self.reviews
        if let jobs { ready = jobs.filter(\.ready).count }
        loadError = live == nil || pending == nil || jobs == nil ? "L’activité ou les compteurs n’ont pas pu être actualisés." : nil
    }

    private func link(_ title: String, _ symbol: String, _ color: Color, badge: Int = 0,
                      @ViewBuilder destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) {
            SettingsLabel(title, symbol, color, badge: badge)
        }
    }
}

extension View {
    /// Une page des contrôles : fond, titre en ligne.
    func paneStyle(_ title: String) -> some View {
        settingsStyle()
            .navigationTitle(title)
            .inlineTitle()
    }
}
