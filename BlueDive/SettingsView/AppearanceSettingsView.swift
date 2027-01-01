import SwiftUI

struct AppearanceSettingsView: View {
    let onNeedsRootDismiss: () -> Void

    @State private var prefs = UserPreferences.shared
    @State private var previousAppearance: AppearanceMode = UserPreferences.shared.appearanceMode
    @State private var previousLanguage: AppLanguage = UserPreferences.shared.languageMode
    /// The Settings sheet's close action on macOS, for the Main Tabs page pushed from here.
    @Environment(\.sheetDismiss) private var sheetDismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                AppearanceSettingsCards()

                mainTabsCard
            }
            .padding(.vertical)
        }
        .settingsGradientBackground()
        .navigationTitle(Text(verbatim: NSLocalizedString("Appearance & Language", bundle: .forAppLanguage(), value: "Appearance & Language", comment: "Title of the settings page for the theme and the in-app language")))
        .preferredColorScheme(prefs.appearanceMode.colorScheme)
        .onChange(of: prefs.appearanceMode) {
            if previousAppearance == .system || prefs.appearanceMode == .system {
                onNeedsRootDismiss()
            }
            previousAppearance = prefs.appearanceMode
        }
        .onChange(of: prefs.languageMode) {
            if previousLanguage == .system || prefs.languageMode == .system {
                onNeedsRootDismiss()
            }
            previousLanguage = prefs.languageMode
        }
    }

    /// Opens Main Tabs: the order of the main window's tabs and which ones are shown.
    private var mainTabsCard: some View {
        SettingsLinkCard(
            title: "Main Tabs", icon: "dock.rectangle", color: .teal,
            caption: "Choose the order of the main tabs and which ones are shown. Dives always comes first."
        ) {
            MainTabLayoutSettingsView()
                .closeSheetButtonOnMac(sheetDismiss)
        }
    }
}

/// The language, theme and species photo format, shared by Settings → Appearance & Language
/// and Getting Started. Closing Settings on a change from or to System stays with the page.
struct AppearanceSettingsCards: View {
    @State private var prefs = UserPreferences.shared
    @Environment(\.isInGettingStarted) private var isInGettingStarted

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Language", systemImage: "globe")
                            .font(.subheadline)
                            .foregroundStyle(.cyan)
                        Spacer()
                        Picker("Language", selection: $prefs.languageMode) {
                            ForEach(AppLanguage.allCases, id: \.self) { lang in
                                Text(verbatim: lang.displayName).tag(lang)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    SettingDefaultCaption(verbatim: UserPreferences.Defaults.languageMode.displayName)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                #if os(macOS)
                Group {
                    if isInGettingStarted {
                        Text("Choose System to use your device's language (System Settings → General → Language & Region), or override with English, Français, Deutsch, Nederlands, Norsk bokmål, Español, or Italiano.")
                    } else {
                        Text("Choose System to use your device's language (System Settings → General → Language & Region), or override with English, Français, Deutsch, Nederlands, Norsk bokmål, Español, or Italiano. Switching from or to System will close Settings to apply the change.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                #else
                Group {
                    if isInGettingStarted {
                        Text("Choose System to use your device's language (Settings → General → Language & Region), or override with English, Français, Deutsch, Nederlands, Norsk bokmål, Español, or Italiano.")
                    } else {
                        Text("Choose System to use your device's language (Settings → General → Language & Region), or override with English, Français, Deutsch, Nederlands, Norsk bokmål, Español, or Italiano. Switching from or to System will close Settings to apply the change.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                #endif
                // Only relevant when iNaturalist lookups are on (off by default).
                if prefs.fetchTaxonomyOnline, prefs.taxonomyNameLanguage.isEmpty {
                    Text("Species names from iNaturalist can be fetched in this language in Settings → Online Services → Update Species from iNaturalist.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                        .font(.subheadline)
                        .foregroundStyle(.cyan)
                    Picker("Theme", selection: $prefs.appearanceMode) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .fullWidthSegmentedPicker()
                    SettingDefaultCaption(UserPreferences.Defaults.appearanceMode.label)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                #if os(macOS)
                Group {
                    if isInGettingStarted {
                        Text("Choose System to follow your device's appearance (System Settings → Appearance), or override with Light or Dark.")
                    } else {
                        Text("Choose System to follow your device's appearance (System Settings → Appearance), or override with Light or Dark. Switching from or to System will close Settings to apply the change.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                #else
                Group {
                    if isInGettingStarted {
                        Text("Choose System to follow your device's appearance (Settings → Display & Brightness), or override with Light or Dark.")
                    } else {
                        Text("Choose System to follow your device's appearance (Settings → Display & Brightness), or override with Light or Dark. Switching from or to System will close Settings to apply the change.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                #endif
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $prefs.wideSpeciesImages) {
                        Label {
                            Text("Wide species photos")
                        } icon: {
                            Image(systemName: "photo")
                                .foregroundStyle(.orange)
                        }
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.wideSpeciesImages)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("Shows species photos in a wider 3:2 format in Marine Life and on species pages. Photos that are taller than they are wide are cropped at the top and bottom.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    // rectangle.3.group, as the switch in Marine Life's filter sheet.
                    Label("Group by Category", systemImage: "rectangle.3.group")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    Picker("Group by Category", selection: $prefs.groupSpeciesByCategoryMode) {
                        ForEach(SwitchStartMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .fullWidthSegmentedPicker()
                    SettingDefaultCaption(UserPreferences.Defaults.groupSpeciesByCategoryMode.label)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("Sets whether Marine Life shows its species in one section per category when the tab opens. Last Used keeps the choice you made the last time in the tab's filters.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
}
