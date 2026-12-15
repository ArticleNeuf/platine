import SwiftUI

// MARK: Description d'un formulaire

/// Un champ d'un réglage du serveur, repéré par son chemin JSON (« a.b »).
struct Field {
    enum Kind {
        case toggle
        case text
        /// Les secrets reviennent masqués du serveur ; on les renvoie tels quels si on n'y touche pas.
        case secret
        case number
        case url
        case choice([(value: String, label: String)])
        /// Un choix parmi des valeurs numériques (durées, seuils).
        case numberChoice([(value: Double, label: String)])
        /// Plusieurs valeurs cochées dans une liste de textes.
        case multi([(value: String, label: String)])
        /// Une liste de textes, un par ligne.
        case lines
    }

    let key: String
    let label: String
    var kind: Kind = .text
    var help: String?
}

struct FormSection {
    var title: String?
    let fields: [Field]
    var footer: String?
}

/// Un bouton d'action du serveur : vérifier une connexion, synchroniser, vider un cache…
struct FormAction {
    let title: String
    let symbol: String
    let method: String
    let path: String
    /// Envoie le formulaire en cours, pour tester ce qu'on vient de saisir.
    var sendsForm = false
    var destructive = false
}

/// Un formulaire lu par un GET et enregistré par un PUT du même objet.
struct FormSpec {
    let load: String
    var save: String?
    var saveMethod = "PUT"
    let sections: [FormSection]
    var actions: [FormAction] = []
}

// MARK: Formulaire

/// Un réglage du serveur rendu en natif depuis sa description.
struct FormPanel: View {
    let title: String
    let spec: FormSpec

    @Environment(\.client) private var client
    @State private var value: JSON?
    @State private var original: JSON?
    @State private var error: String?
    @State private var saving = false
    @State private var running: String?
    @State private var result: (title: String, message: String)?

    var body: some View {
        Form {
            if error != nil || value == nil { LoadStatusRow(error, retry: load).settingsRow() }
            if value != nil {
                ForEach(Array(spec.sections.enumerated()), id: \.offset) { _, section in
                    Section {
                        ForEach(section.fields, id: \.key) { field in
                            row(field).settingsRow()
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    } footer: {
                        if let footer = section.footer { Text(footer) }
                    }
                }
                if !spec.actions.isEmpty {
                    Section {
                        ForEach(spec.actions, id: \.path) { action in
                            Button(role: action.destructive ? .destructive : nil) { run(action) } label: {
                                HStack {
                                    Label(action.title, systemImage: action.symbol)
                                    Spacer()
                                    if running == action.path { ProgressView() }
                                }
                            }
                            .clickDisabled(running != nil)
                            .settingsRow()
                        }
                    }
                }
            }
        }
        .disabled(saving)
        .settingsStyle()
        .navigationTitle(title)
        .inlineTitle()
        .toolbar {
            if spec.save != nil {
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Enregistrer") { save() }.clickDisabled(value == original)
                    }
                }
            }
        }
        .alert(result?.title ?? "", isPresented: .constant(result != nil)) {
            Button("OK") { result = nil }
        } message: {
            Text(result?.message ?? "")
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func row(_ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch field.kind {
            case .toggle:
                Toggle(field.label, isOn: binding(field.key, \.bool, false, JSON.bool))
            case .text, .url:
                LabeledContent(field.label) {
                    TextField(field.label, text: binding(field.key, \.string, "", JSON.string))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(field.kind.isURL ? .URL : .default)
                }
            case .secret:
                LabeledContent(field.label) {
                    SecureField("Non défini", text: binding(field.key, \.string, "", JSON.string))
                        .multilineTextAlignment(.trailing)
                }
            case .number:
                LabeledContent(field.label) {
                    TextField(field.label, value: binding(field.key, \.number, 0, JSON.number), format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                }
            case let .choice(options):
                Picker(field.label, selection: binding(field.key, \.string, "", JSON.string)) {
                    ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                }
            case let .numberChoice(options):
                Picker(field.label, selection: binding(field.key, \.number, 0, JSON.number)) {
                    ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                }
            case let .multi(options):
                Text(field.label)
                ForEach(options, id: \.value) { option in
                    let selected = (value?[field.key]?.array ?? []).contains(.string(option.value))
                    Button {
                        var items = value?[field.key]?.array ?? []
                        if selected { items.removeAll { $0 == .string(option.value) } } else { items.append(.string(option.value)) }
                        value?[field.key] = .array(items)
                    } label: {
                        HStack {
                            Text(option.label).foregroundStyle(.primary)
                            Spacer()
                            if selected { Image(systemName: "checkmark").foregroundStyle(Color.sage) }
                        }
                    }
                }
            case .lines:
                Text(field.label)
                TextEditor(text: Binding(
                    get: { (value?[field.key]?.array ?? []).compactMap(\.string).joined(separator: "\n") },
                    set: { text in
                        value?[field.key] = .array(text.split(separator: "\n").map { .string(String($0)) })
                    }
                ))
                .frame(minHeight: 80)
                .font(.callout.monospaced())
                .clearScrollBackground()
            }
            if let help = field.help {
                Text(help).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func binding<Value>(_ key: String, _ read: KeyPath<JSON, Value?>, _ fallback: Value,
                                _ write: @escaping (Value) -> JSON) -> Binding<Value> {
        Binding(get: { value?[key]?[keyPath: read] ?? fallback }, set: { value?[key] = write($0) })
    }

    private func load() async {
        do {
            guard value == original, !saving else { return }
            let previous = original
            let loaded = try await client.json("GET", spec.load)
            guard !Task.isCancelled, value == previous, original == previous, !saving else { return }
            value = loaded
            original = loaded
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func save() {
        guard let value, let path = spec.save else { return }
        saving = true
        Task {
            do {
                let saved = try await client.json(spec.saveMethod, path, body: value)
                // Certaines routes renvoient l'objet enregistré, d'autres rien.
                if case .object = saved { self.value = saved; original = saved } else { original = value }
                error = nil
                result = ("Enregistré", "Le serveur a pris en compte les changements.")
            } catch {
                result = ("Échec de l'enregistrement", error.localizedDescription)
            }
            saving = false
        }
    }

    private func run(_ action: FormAction) {
        running = action.path
        Task {
            do {
                let response = try await client.json(action.method, action.path, body: action.sendsForm ? value : nil)
                result = (action.title, Self.summary(of: response))
            } catch {
                result = (action.title, error.localizedDescription)
            }
            running = nil
        }
    }

    /// Ce que le serveur répond à une action, en une phrase.
    static func summary(of response: JSON) -> String {
        for key in ["message", "detail", "redirect_uri", "status"] {
            if let text = response[key]?.string, !text.isEmpty { return text }
        }
        if let ok = response["valid"]?.bool ?? response["success"]?.bool ?? response["ok"]?.bool {
            return ok ? "C'est bon." : "Ça n'a pas marché."
        }
        return "Fait."
    }
}

private extension Field.Kind {
    var isURL: Bool { if case .url = self { true } else { false } }
}

// MARK: Composants des contrôles

/// Des chiffres alignés en grille, valeur au-dessus, libellé dessous.
struct StatGrid: View {
    let items: [(label: String, value: Int)]
    var columns = 3

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), spacing: 14) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(items[index].value.formatted()).font(.display(22, relativeTo: .title3)).monospacedDigit()
                    Text(items[index].label).font(.caption).foregroundStyle(.secondary).oneLine().minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
