import Noyau
import SwiftUI

/// Une modification en cours.
struct Draft: Equatable {
    let id: UUID
    var title: String
    var text: String

    init(_ clip: Clip) {
        id = clip.id
        title = clip.title
        text = clip.text
    }
}

/// Titre et texte d'un élément. Les images, couleurs et fichiers n'ont que leur titre à changer.
struct EditForm: View {
    @Binding var draft: Draft
    let clip: Clip
    let pasteLabel: String
    let cancel: () -> Void
    let save: (_ thenPaste: Bool) -> Void
    @FocusState private var focusedText: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Nom", text: $draft.title)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Color(nsColor: .textBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            if clip.isEditable {
                TextEditor(text: $draft.text)
                    .font(clip.kind == .code ? .system(size: 12, design: .monospaced) : .system(size: 15))
                    .scrollContentBackground(.hidden)
                    .focused($focusedText)
                    .padding(10)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    .accessibilityLabel("Texte")
                if clip.rtf != nil || clip.html != nil {
                    Text("Changer le texte retire sa mise en forme d’origine.").font(.system(size: 11)).foregroundStyle(Color.ink2)
                }
            } else {
                Text("Seul le nom de cet élément se modifie.").font(.system(size: 11)).foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button("Annuler", action: cancel).buttonStyle(.pill(size: .extraLarge))
                Button("Enregistrer") { save(false) }.buttonStyle(.pill(size: .extraLarge))
                Button { save(true) } label: { Text("Enregistrer et \(pasteLabel)").frame(maxWidth: .infinity) }
                    .buttonStyle(.pill(.prominent, size: .extraLarge))
            }
            .disabled(clip.isEditable && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear { focusedText = clip.isEditable }
    }
}

/// Remplace l'historique tant qu'il est verrouillé.
struct LockView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "touchid").font(.system(size: 42, weight: .light)).foregroundStyle(Color.accentColor)
            Text("Historique verrouillé").font(.system(size: 17, weight: .semibold)).padding(.top, 8)
            Text("Utilise Touch ID ou le mot de passe de ta session pour afficher tes copies.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.unlock() } label: { Text("Déverrouiller").frame(maxWidth: .infinity) }
                .buttonStyle(.pill(.prominent, size: .extraLarge))
                .disabled(model.authenticating)
                .padding(.top, 14)
        }
        .padding(.init(top: 40, leading: 36, bottom: 32, trailing: 36))
    }
}
