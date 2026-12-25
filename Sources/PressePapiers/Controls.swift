import SwiftUI

extension Color {
    /// Texte secondaire : plus foncé que `.secondary`, trop pâle sur du verre.
    static let ink2 = Color.primary.opacity(0.72)
    static let fill = Color.primary.opacity(0.075)
}

/// Bouton du système, en capsule. Dans un panneau de verre, il n'est pas lui-même en verre : Apple déconseille d'empiler le verre.
struct PillStyle: PrimitiveButtonStyle {
    enum Kind { case neutral, prominent, plain }
    var kind = Kind.neutral
    var size = ControlSize.large

    func makeBody(configuration: Configuration) -> some View {
        Group {
            switch kind {
            case .neutral: Button(configuration).buttonStyle(.bordered)
            case .prominent: Button(configuration).buttonStyle(.borderedProminent)
            case .plain: Button(configuration).buttonStyle(.borderless).foregroundStyle(.primary)
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(size)
        .lineLimit(1)
    }
}

extension PrimitiveButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static func pill(_ kind: PillStyle.Kind = .neutral, size: ControlSize = .large) -> PillStyle { PillStyle(kind: kind, size: size) }
}

/// Bouton rond du système, avec une icône.
struct RoundButton: View {
    let symbol: String
    let label: String
    var tint = Color.primary
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol).foregroundStyle(tint) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .help(label)
            .accessibilityLabel(label)
    }
}

/// Sélecteur segmenté du système.
struct Segments<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .fixedSize()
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
