import BridgeCore
import SwiftUI

/// First run: one sentence and one button.
struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text(L10n.emptySteamTitle)
                .font(.system(size: 38, weight: .bold))
            Text(model.isRosettaInstalled ? L10n.emptySteamSubtitle : L10n.rosettaNeeded)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            if let busy = model.busyMessage {
                BusyRow(message: busy)
            } else {
                Button {
                    model.isRosettaInstalled ? model.installSteam() : model.installRosetta()
                } label: {
                    Text(model.isRosettaInstalled ? L10n.setupSteam : L10n.installRosetta)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.horizontal, 30)
                        .frame(height: 46)
                }
                .buttonStyle(StageButtonStyle(isMain: true))
                .keyboardShortcut(.defaultAction)

                if model.isRosettaInstalled {
                    Text(.init(L10n.downloadNotice))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .tint(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(34)
        .background(alignment: .trailing) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 220, height: 220)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
                .padding(.trailing, 70)
                .padding(.bottom, 60)
                .accessibilityHidden(true)
        }
    }
}

struct NoGamesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.emptyLibraryTitle)
                .font(.system(size: 38, weight: .bold))
            if let busy = model.busyMessage {
                BusyRow(message: busy)
            } else {
                Text(L10n.emptyLibrarySubtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    model.openSteam()
                } label: {
                    Text(L10n.openSteam)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.horizontal, 30)
                        .frame(height: 46)
                }
                .buttonStyle(StageButtonStyle(isMain: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .padding(.leading, 30)
    }
}

/// Everything that is not about playing: language, compatibility, help.
struct SettingsButton: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmForceQuit = false

    var body: some View {
        Menu {
            Picker(L10n.language, selection: $model.language) {
                Text(L10n.languageAuto).tag(AppLanguage.auto)
                Text("English").tag(AppLanguage.en)
                Text("ภาษาไทย").tag(AppLanguage.th)
            }
            .pickerStyle(.menu)

            Divider()
            Button(L10n.reportProblem) { model.openIssuePage() }
            Button(L10n.copyReport) { model.copyDiagnosticsReport() }
            Button(L10n.openLogsFolder) { model.openLogsFolder() }

            if model.bottle != nil {
                Divider()
                Button(L10n.forceQuitGames, role: .destructive) { confirmForceQuit = true }
            }
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 14))
                .frame(width: 34, height: 32)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.settings)
        .accessibilityLabel(L10n.settings)
        .confirmationDialog(
            L10n.forceQuitConfirmTitle, isPresented: $confirmForceQuit, titleVisibility: .visible
        ) {
            Button(L10n.forceQuitGames, role: .destructive) { model.forceQuitGames() }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.forceQuitConfirmBody)
        }
    }
}
