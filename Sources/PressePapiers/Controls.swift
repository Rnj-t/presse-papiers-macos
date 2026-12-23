import SwiftUI

extension Color {
    /// Texte secondaire : plus foncé que `.secondary`, trop pâle sur du verre.
    static let ink2 = Color.primary.opacity(0.72)
    static let fill = Color.primary.opacity(0.075)
}

/// Bouton en capsule, neutre ou de la couleur d'accentuation pour l'action principale.
struct PillStyle: ButtonStyle {
    enum Kind { case neutral, prominent, plain }
    var kind = Kind.neutral
    var height: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, height: height)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .lineLimit(1)
                .fontWeight(kind == .prominent ? .semibold : .medium)
                .foregroundStyle(kind == .prominent ? Color.white : Color.primary)
                .padding(.horizontal, kind == .plain ? 8 : height > 30 ? 17 : height < 26 ? 5 : 13)
                .frame(minWidth: height, minHeight: height, maxHeight: height)
                .background {
                    if kind == .prominent {
                        Capsule().fill(Color.accentColor)
                            .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)))
                    } else {
                        Capsule().fill(Color.primary.opacity((kind == .plain ? 0 : 0.075) + (hovered && enabled ? 0.05 : 0)))
                    }
                }
                .brightness(configuration.isPressed ? -0.08 : 0)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Capsule())
                .onHover { hovered = $0 }
        }
    }
}

extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static func pill(_ kind: PillStyle.Kind = .neutral, height: CGFloat = 28) -> PillStyle { PillStyle(kind: kind, height: height) }
}

/// Bouton rond avec une icône.
struct RoundButton: View {
    let symbol: String
    let label: String
    var tint = Color.primary
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(hovered ? 0.125 : 0.075), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Sélecteur en capsule, avec une pastille claire sur le choix actif.
struct Segments<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label)
                        .fontWeight(on ? .semibold : .medium)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background {
                            if on {
                                Capsule()
                                    .fill(scheme == .dark ? Color.white.opacity(0.24) : Color.white)
                                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "choix", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.fill, in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Texte dont les mots recherchés sont surlignés.
func highlighted(_ string: String, words: [String]) -> Text {
    var text = AttributedString(string)
    for word in words {
        var start = string.startIndex
        while let range = string.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: start..<string.endIndex) {
            if let found = Range(range, in: text) {
                text[found].backgroundColor = Color(red: 0.74, green: 0.83, blue: 0.87)
                text[found].foregroundColor = Color(red: 0.06, green: 0.1, blue: 0.11)
            }
            start = range.upperBound
        }
    }
    return Text(text)
}
