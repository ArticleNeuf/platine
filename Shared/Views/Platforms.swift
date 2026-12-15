import SwiftUI

// Les vues de l'iPhone tournent aussi sur l'Apple TV : ce que tvOS n'a pas devient sans effet.
extension View {
    /// Le titre en petit dans la barre (tvOS n'a pas de barre de titre).
    func inlineTitle() -> some View {
        #if os(tvOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension View {
    /// Le fond du défileur caché, pour le fond de page (tvOS n'en dessine pas).
    func clearScrollBackground() -> some View {
        #if os(tvOS)
        self
        #else
        scrollContentBackground(.hidden)
        #endif
    }

    /// Les sections en cartes de l'iPhone ; la liste de tvOS les groupe déjà.
    func groupedList() -> some View {
        #if os(tvOS)
        self
        #else
        listStyle(.insetGrouped)
        #endif
    }
}

#if os(tvOS)
// Ce que tvOS n'a pas, sous le même nom : les formulaires de l'iPhone se compilent tels quels.

/// Un nombre : moins et plus de part et d'autre de sa valeur.
struct Stepper: View {
    let title: Text
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var step: Double = 1

    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1) {
        self.title = Text(title)
        self.value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        HStack {
            title
            Spacer()
            Button("Moins", systemImage: "minus") { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) }
                .labelStyle(.iconOnly)
            Button("Plus", systemImage: "plus") { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
                .labelStyle(.iconOnly)
        }
    }
}

/// Un curseur : le même réglage que `Stepper`, par vingtièmes de l'étendue.
struct Slider: View {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let editing: (Bool) -> Void

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.value = value
        self.range = range
        editing = onEditingChanged
    }

    var body: some View {
        Stepper("\(Int(value.wrappedValue))", value: Binding(get: { value.wrappedValue }, set: {
            value.wrappedValue = $0
            editing(false)
        }), in: range, step: (range.upperBound - range.lowerBound) / 20)
    }
}

/// Un texte long : un champ, que tvOS ouvre au clavier plein écran.
struct TextEditor: View {
    let text: Binding<String>
    init(text: Binding<String>) { self.text = text }
    var body: some View { TextField("", text: text) }
}

/// Une section repliable, toujours dépliée : le titre, puis le contenu.
struct DisclosureGroup<Label: View, Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
        content()
    }
}

/// Pas de mode édition sur l'Apple TV : rien à afficher.
struct EditButton: View {
    var body: some View { EmptyView() }
}

// ponytail: pas de presse-papiers sur l'Apple TV ; « Copier » n'y fait rien. Masquer ces boutons si ça gêne.
final class UIPasteboard {
    static let general = UIPasteboard()
    var string: String?
}
#endif

/// L'échelle de la télé : les pages de l'iPhone y gardent leurs proportions, avec les polices
/// du système déjà plus grandes sur tvOS.
enum TV {
    #if os(tvOS)
    static let scale: CGFloat = 1.7
    #else
    static let scale: CGFloat = 1
    #endif
}

/// Une taille de l'iPhone, multipliée sur l'Apple TV : `@TVScaled var width: CGFloat = 150`.
@propertyWrapper
struct TVScaled<Value: TVScalable> {
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }
    var wrappedValue: Value {
        get { value.tvScaled }
        set { value = newValue }
    }
}

protocol TVScalable { var tvScaled: Self { get } }
extension CGFloat: TVScalable { var tvScaled: CGFloat { self * TV.scale } }
extension Optional: TVScalable where Wrapped == CGFloat { var tvScaled: CGFloat? { map { $0 * TV.scale } } }

extension View {
    /// Une ligne (une plage, un concert) : sur Apple TV, un voile clair dans ses propres limites ;
    /// sur Mac, la main au survol.
    func rowButton() -> some View {
        #if os(tvOS)
        buttonStyle(RowFocusStyle())
        #else
        buttonStyle(.plain).pointer()
        #endif
    }
}

#if os(tvOS)
/// Le voile d'une ligne sous le focus, tenu dans son cadre : rien ne déborde sur les voisines.
struct RowFocusStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Row<Label: View>: View {
        let label: Label
        let pressed: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            label
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(.white.opacity(focused ? 0.16 : 0), in: .rect(cornerRadius: 16))
                .scaleEffect(pressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}
#endif

extension View {
    /// La teinte sauge ; pas sur Apple TV, où elle se lirait mal sur le blanc du focus.
    func brandTint() -> some View {
        #if os(tvOS)
        self
        #else
        tint(.sage)
        #endif
    }

    /// Un texte sauge ; sur Apple TV, la couleur du texte, qui passe au noir sous le focus.
    func sageText() -> some View {
        #if os(tvOS)
        self
        #else
        foregroundStyle(Color.sage)
        #endif
    }
}
