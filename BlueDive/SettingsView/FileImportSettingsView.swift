import SwiftUI

struct FileImportSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                FileImportSettingsCards()
            }
            .padding(.vertical)
        }
        .settingsGradientBackground()
        .navigationTitle(Text(verbatim: NSLocalizedString("File Import", bundle: .forAppLanguage(), value: "File Import", comment: "")))
    }
}

/// The File Import preferences, shown in Settings → File Import and in Getting Started.
struct FileImportSettingsCards: View {
    @State private var prefs = UserPreferences.shared

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                // Indigo and number, as the matching switch in the import options.
                Label("Continue numbering from my logbook", systemImage: "number")
                    .font(.subheadline)
                    .foregroundStyle(.indigo)
                Picker("Continue numbering from my logbook", selection: $prefs.continueNumberingMode) {
                    ForEach(SwitchStartMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .fullWidthSegmentedPicker()
                SettingDefaultCaption(UserPreferences.Defaults.continueNumberingMode.label)
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Text("Sets whether Continue Numbering is on when you import a dive file. Last Used keeps the choice you made for your last import, and starts on. When on, the imported dives are numbered after the diver's highest dive number, in date order; when off, they keep the numbers in the file. Dives older than the logbook's newest dive are numbered after it too. A dive is numbered with its diver: the diver named in the file, else the diver of its dive computer in Equipment; a dive with neither is numbered with the dives without a diver. BlueDive XML files always keep their numbers.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                )
        )
        .padding(.horizontal)
    }
}
