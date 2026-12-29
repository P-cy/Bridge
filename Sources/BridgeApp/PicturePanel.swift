import BridgeCore
import SwiftUI

/// Graphics for the chosen game. Shows only what really changes something in it.
struct PicturePanel: View {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.picture).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L10n.close)
            }

            quality

            VStack(spacing: 13) {
                if model.canToggleMetalFX, model.selectedGameHasUpscaler {
                    SwitchRow(L10n.smoother, note: L10n.smootherNote, isOn: Binding(
                        get: { model.metalFXEnabled }, set: { model.setMetalFX($0) }))
                }
                if model.vsyncAvailable {
                    SwitchRow(L10n.noTearing, isOn: Binding(
                        get: { model.vsyncEnabled }, set: { model.setVSync($0) }))
                }
                SwitchRow(L10n.showFPS, isOn: Binding(
                    get: { model.showFPS }, set: { model.setShowFPS($0) }))
                if model.hotCornersInUse {
                    SwitchRow(L10n.keepMouseInGame, note: L10n.keepMouseInGameNote, isOn: Binding(
                        get: { model.pauseHotCorners }, set: { model.setPauseHotCorners($0) }))
                }
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 310)
        .background(Color(red: 0.09, green: 0.09, blue: 0.10).opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(model.busyMessage != nil)
        #if DEBUG
        .onAppear { showingDetails = UserDefaults.standard.bool(forKey: "preview.details") }
        #endif
    }

    @ViewBuilder private var quality: some View {
        if let only = model.availablePresets.first, model.availablePresets.count == 1, model.presetsUnlocked {
            // One preset is not a choice. Offer it once, then say where the rest is.
            if model.selectedPresetID != only.id {
                Button { model.setPreset(only.id) } label: {
                    Text(L10n.useRecommended)
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                }
                .buttonStyle(StageButtonStyle(isMain: true))
            } else {
                note(L10n.changeInsideGame)
            }
        } else if !model.availablePresets.isEmpty, model.presetsUnlocked {
            Picker(L10n.picture, selection: Binding(
                get: { model.selectedPresetID }, set: { model.setPreset($0) })
            ) {
                ForEach(model.availablePresets) { preset in
                    Text(preset.localizedLabel(thai: L10n.isThai)).tag(preset.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        } else if let unreal = model.unreal {
            LevelPicker(label: L10n.picture, level: unreal.overall) { model.setOverallQuality($0) }
        } else if model.unrealNeedsFirstLaunch || !model.availablePresets.isEmpty {
            note(L10n.presetsNeedFirstLaunch)
        } else {
            note(L10n.changeInsideGame)
        }

        if let unreal = model.unreal {
            Button {
                showingDetails.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(L10n.fineTune)
                    Image(systemName: showingDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13, weight: .medium))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showingDetails {
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(UnrealSettings.Option.allCases.filter { unreal.values[$0] != nil }) { option in
                            HStack {
                                Text(L10n.option(option)).font(.system(size: 13))
                                Spacer(minLength: 8)
                                Picker(L10n.option(option), selection: Binding(
                                    get: { unreal.values[option] ?? 0 }, set: { model.setQuality(option, to: $0) })
                                ) {
                                    ForEach(levels(including: unreal.values[option]), id: \.self) { level in
                                        Text(L10n.level(level)).tag(level)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 104)
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxHeight: 210)
            }
        }
    }

    /// Games can go one above Unreal's usual four. Show it, but only where it is set.
    private func levels(including current: Int?) -> [Int] {
        let usual = Array(UnrealSettings.levels)
        guard let current, !usual.contains(current) else { return usual }
        return usual + [current]
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.78))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct LevelPicker: View {
    let label: String
    let level: Int?
    let choose: (Int) -> Void

    var body: some View {
        Picker(label, selection: Binding(get: { level ?? -1 }, set: { choose($0) })) {
            ForEach(Array(UnrealSettings.levels), id: \.self) { Text(L10n.level($0)).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }
}

struct SwitchRow: View {
    let title: String
    let note: String?
    @Binding var isOn: Bool

    init(_ title: String, note: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.note = note
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let note {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(Color(red: 0.20, green: 0.70, blue: 0.42))
    }
}
