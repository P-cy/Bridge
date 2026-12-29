import AppKit
import BridgeCore
import SwiftUI

/// The whole window: the chosen game fills it, the others wait along the bottom.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingPicture = false
    @State private var confirmBlockedLaunch = false
    @FocusState private var isSearching: Bool

    private var errorPresented: Binding<Bool> {
        Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    }

    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.28) }

    var body: some View {
        ZStack {
            HeroBackground(game: model.selectedGame)
                .id(model.selectedGameID)
                .transition(.opacity)

            if !model.hasAnyPlayableLibrary {
                SetupView()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 60)
                    if let game = model.selectedGame {
                        stage(game)
                    } else {
                        NoGamesView()
                    }
                    strip.padding(.top, 26)
                }
            }
        }
        .foregroundStyle(.white)
        .animation(motion, value: model.selectedGameID)
        .overlay(alignment: .topTrailing) { topBar }
        .overlay(alignment: .topTrailing) {
            if showingPicture, model.selectedGame != nil {
                PicturePanel(isPresented: $showingPicture)
                    .padding(.top, 56)
                    .padding([.trailing, .bottom], 16)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(motion, value: showingPicture)
        .overlay(alignment: .top) {
            if let toast = model.toastMessage {
                Label(toast, systemImage: "checkmark")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(.top, 14)
                    .transition(.opacity)
            }
        }
        .animation(motion, value: model.toastMessage)
        .background { arrowKeys }
        #if DEBUG
        // `-preview.game Skyrim -preview.panel YES` opens a state for a screenshot.
        .onChange(of: model.installedGames) { games in
            let wanted = UserDefaults.standard
            if let name = wanted.string(forKey: "preview.game"),
               let game = games.first(where: { $0.name.contains(name) }) { model.selectedGameID = game.id }
            showingPicture = wanted.bool(forKey: "preview.panel")
        }
        #endif
        .alert(L10n.alertTitle, isPresented: errorPresented) {
            if model.canRepairEngine {
                Button(L10n.repairEngine) {
                    model.error = nil
                    model.installSteam()
                }
            }
            Button(L10n.copyReport) {
                model.copyDiagnosticsReport()
                model.error = nil
            }
            Button(L10n.ok, role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .confirmationDialog(
            L10n.antiCheatConfirmTitle, isPresented: $confirmBlockedLaunch, titleVisibility: .visible
        ) {
            Button(L10n.launchAnyway, role: .destructive) {
                if let game = model.selectedGame { model.play(game) }
            }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.antiCheatConfirmBody)
        }
    }

    // MARK: - The chosen game

    private func stage(_ game: LibraryGame) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            GameTitle(game: game)

            if let warning = warning(for: game) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.80, blue: 0.45))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440, alignment: .leading)
            }

            if let busy = model.busyMessage {
                BusyRow(message: busy)
            } else {
                HStack(spacing: 10) {
                    Button {
                        if game.isBlockedByAntiCheat {
                            confirmBlockedLaunch = true
                        } else {
                            model.play(game)
                        }
                    } label: {
                        Label(L10n.play, systemImage: "play.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .padding(.horizontal, 34)
                            .frame(height: 46)
                    }
                    .buttonStyle(StageButtonStyle(isMain: true))
                    .keyboardShortcut(isSearching ? nil : .defaultAction)

                    Button {
                        showingPicture.toggle()
                    } label: {
                        Label(L10n.picture, systemImage: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 16)
                            .frame(height: 46)
                    }
                    .buttonStyle(StageButtonStyle(isMain: false))
                }
            }
        }
        .padding(.leading, 30)
        .padding(.trailing, showingPicture ? 340 : 30)
    }

    /// At most one line, and only when it changes what the player should do.
    private func warning(for game: LibraryGame) -> String? {
        if let antiCheat = game.antiCheat { return L10n.antiCheatDetail(antiCheat) }
        if !game.isInstalled { return L10n.missingExecutable }
        if game.recipe?.status == .verified, let gb = model.lowMemoryGB { return L10n.lowMemory(gb) }
        return nil
    }

    // MARK: - The other games

    private var strip: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(model.filteredInstalled) { game in
                        Poster(game: game, isSelected: game.id == model.selectedGameID) {
                            model.selectedGameID = game.id
                        }
                        .contextMenu { menu(for: game) }
                        .id(game.id)
                    }
                    addTile
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selectedGameID) { id in
                withAnimation(motion) { scroller.scrollTo(id) }
            }
        }
        .padding(.bottom, 18)
    }

    @ViewBuilder private func menu(for game: LibraryGame) -> some View {
        Button(L10n.revealInFinder) { model.revealInFinder(game) }
        if game.id == model.selectedGameID, model.saveFolderURL != nil {
            Button(L10n.saveFolderHelp) { model.openSaveFolder() }
        }
        if let custom = game.customGame {
            Divider()
            Button(L10n.removeFromLibrary, role: .destructive) { model.removeCustomGame(custom) }
        }
    }

    private var addTile: some View {
        Menu {
            Button(L10n.addFromSteam) { model.isSteamInstalled ? model.openSteam() : model.installSteam() }
                .disabled(model.busyMessage != nil)
            Button(L10n.addFromFile) { model.addCustomGame() }
                .disabled(model.bottle == nil)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .medium))
                .frame(width: Poster.size.width, height: Poster.size.height)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.addGame)
        .accessibilityLabel(L10n.addGame)
    }

    // MARK: - Top bar and keys

    private var topBar: some View {
        HStack(spacing: 8) {
            if model.installedGames.count > 10 {
                TextField(L10n.searchGames, text: $model.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(width: 190, height: 32)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            if model.isSteamInstalled {
                Button {
                    model.isSteamSessionOpen ? model.closeSteamGracefully() : model.openSteam()
                } label: {
                    Text(model.isSteamSessionOpen ? L10n.closeSteam : L10n.openSteam)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                }
                .buttonStyle(StageButtonStyle(isMain: false))
                .disabled(!model.isSteamSessionOpen && model.busyMessage != nil)
            }
            SettingsButton()
        }
        .padding(.top, 12)
        .padding(.trailing, 16)
        .ignoresSafeArea()
    }

    /// Left and right choose a game, as on a console.
    private var arrowKeys: some View {
        Group {
            Button("") { model.selectNeighbour(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { model.selectNeighbour(1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .opacity(0)
        .disabled(isSearching)
        .accessibilityHidden(true)
    }
}

/// White for the one main action, dark glass for the rest.
struct StageButtonStyle: ButtonStyle {
    let isMain: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isMain ? Color.black : .white)
            .background(
                isMain ? Color.white.opacity(isHovered ? 0.88 : 1) : Color.black.opacity(isHovered ? 0.72 : 0.5),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct BusyRow: View {
    @EnvironmentObject var model: AppModel
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(message)
                .font(.system(size: 13.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 440, minHeight: 46, alignment: .leading)
    }
}
