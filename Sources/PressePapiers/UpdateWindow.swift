import Noyau
import SwiftUI

/// La fenêtre « Mise à jour » : étapes, progression, et invitation à redémarrer. Elle ne s'ouvre qu'à la demande.
@MainActor
final class UpdateWindow: ContentWindow {
    init(model: AppModel, updater: Updater) {
        super.init(title: "Mise à jour", size: CGSize(width: UpdateView.width, height: 300), minSize: .zero, name: "mise-a-jour", fits: true,
                   content: UpdateView(model: model, updater: updater))
    }
}

struct UpdateView: View {
    static let width: CGFloat = 480
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(updater.state.title).font(.system(size: 15, weight: .semibold))
                    Text(message).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if updater.state.showsSteps { steps }
            if showsNews { news }
            HStack(spacing: 10) {
                Text("Version installée : \(Updater.label)").font(.system(size: 11)).foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                buttons
            }
            .frame(minHeight: 28)
        }
        .font(.system(size: 13))
        .padding(.init(top: 14, leading: 28, bottom: 24, trailing: 28))
        .frame(width: Self.width)
    }

    private var message: String {
        updater.state.message(hold: updater.hold, stackCount: model.stack.ids.count, automatic: model.prefs.updatesAutomatically, current: Updater.label)
    }

    private var steps: some View {
        VStack(spacing: 0) {
            ForEach(UpdateStep.allCases, id: \.self) { step in
                if step != .search { Divider() }
                StepRow(step: step, state: updater.state, held: updater.hold?.allowsInstall == false)
            }
        }
        .padding(.horizontal, 16)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private var showsNews: Bool {
        switch updater.state {
        case .downloading, .verifying, .ready, .restarting, .installed: !updater.news.isEmpty
        default: false
        }
    }

    private var news: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nouveautés").fontWeight(.semibold)
            ForEach(updater.news, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.ink2)
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var buttons: some View {
        switch updater.state {
        case .idle, .upToDate:
            Button("Rechercher") { updater.check() }.buttonStyle(.pill)
        case .ready:
            let blocked = updater.hold?.allowsInstall == false
            if !blocked { Button("Plus tard") { updater.postpone() }.buttonStyle(.pill) }
            Button("Redémarrer l’app") { updater.installNow() }.buttonStyle(.pill(.prominent)).disabled(blocked)
        case .installed:
            Button("Terminé") { updater.closeWindow?() }.buttonStyle(.pill(.prominent))
        case .failed:
            Button("Réessayer") { updater.check() }.buttonStyle(.pill(.prominent))
        case .rolledBack:
            Button("Fermer") { updater.closeWindow?() }.buttonStyle(.pill)
        case .searching, .downloading, .verifying, .restarting:
            EmptyView()
        }
    }
}

private struct StepRow: View {
    let step: UpdateStep
    let state: UpdateState
    /// Redémarrer ferait perdre quelque chose : l'étape attend.
    let held: Bool

    private var status: UpdateStep.Status { state.status(of: step) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                icon.frame(width: 20, height: 20).accessibilityHidden(true)
                Text(step.label).fontWeight(state.step == step ? .semibold : .regular)
                    .foregroundStyle(status == .waiting && state.step != step ? Color.ink2 : Color.primary)
                Spacer(minLength: 0)
                Text(info).monospacedDigit().foregroundStyle(status == .failed ? Color.red : Color.ink2)
            }
            if case .downloading = state, step == .download {
                ProgressView(value: state.fraction).progressViewStyle(.linear).accessibilityLabel("Téléchargement")
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.white, Color.accentColor)
        case .running: ProgressView().controlSize(.small)
        case .waiting: Image(systemName: "\(step.rawValue + 1).circle").font(.system(size: 18, weight: .light)).foregroundStyle(Color.ink2)
        case .failed: Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.white, Color.red)
        }
    }

    private var info: String {
        switch status {
        case .done: return "Terminé"
        case .failed: return "Échec"
        case .running:
            if case .downloading = state { return state.amount }
            return "En cours"
        case .waiting:
            guard state.step == step else { return "À venir" }
            return held ? "En attente" : "À faire"
        }
    }
}

extension UpdateState {
    /// « 636 Ko sur 1,2 Mo ».
    var amount: String {
        guard case .downloading(_, let received, let total) = self else { return "" }
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_FR"))) }
        return total > 0 ? "\(size(received)) sur \(size(total))" : size(received)
    }
}

/// La version de l'app, en bas des barres latérales.
struct VersionLabel: View {
    var body: some View {
        Text("Version \(Updater.label)").font(.system(size: 11)).foregroundStyle(Color.ink2).lineLimit(1)
            .padding(.init(top: 0, leading: 16, bottom: 14, trailing: 16))
    }
}
