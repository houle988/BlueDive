import SwiftUI

struct DiveProfileSettingsView: View {
    /// The Settings sheet's close action on macOS, for the Dive Detail Tabs page pushed from here.
    @Environment(\.sheetDismiss) private var sheetDismiss
    /// Opens scrolled to the tank template card (the page shown from the tank template
    /// information's link, `DiveProfileSettingsSheet`).
    var scrollsToTankTemplates = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    DiveProfileSettingsCards()

                    diveDetailTabsCard
                }
                .padding(.vertical)
            }
            .onAppear {
                guard scrollsToTankTemplates else { return }
                proxy.scrollTo(DiveProfileSettingsCards.tankTemplatesCardID, anchor: .top)
            }
        }
        .settingsGradientBackground()
        .navigationTitle(Text(verbatim: NSLocalizedString("Dive Profile", bundle: .forAppLanguage(), value: "Dive Profile", comment: "")))
    }

    /// Opens Dive Detail Tabs: the order of the dive detail tabs and which ones are shown
    /// (including the Samples tab, whose switch used to be on this page).
    private var diveDetailTabsCard: some View {
        SettingsLinkCard(
            title: "Dive Detail Tabs", icon: "rectangle.split.3x1", color: .teal,
            caption: "Choose the order of the dive detail tabs and which ones are shown, including the Samples tab with the raw data recorded by your dive computer."
        ) {
            TabLayoutSettingsView()
                .closeSheetButtonOnMac(sheetDismiss)
        }
    }
}

/// Settings → Dive Profile shown in a sheet of its own, above a tank template editor (the link in
/// its Match on Bluetooth import information, `TankTemplateBluetoothInfoSheet`): Settings itself
/// is presented by the main window, which cannot show it over the editor's sheets. Opens on the tank template
/// card; a changed tolerance applies at once (both read `UserPreferences`).
struct DiveProfileSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DiveProfileSettingsView(scrollsToTankTemplates: true)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        closeToolbarButton { dismiss() }
                    }
                }
                #if os(macOS)
                // The Dive Detail Tabs page pushed from here gets this sheet's close button.
                .environment(\.sheetDismiss, SheetDismissAction(action: { dismiss() }))
                #endif
        }
    }
}

/// The dive page, notes and site-copy preferences, shared by Settings → Dive Profile and
/// Getting Started. The Dive Detail Tabs link stays on the page.
struct DiveProfileSettingsCards: View {
    /// The tank template card's scroll identifier (`DiveProfileSettingsSheet`).
    static let tankTemplatesCardID = "tankTemplatesCard"
    // Bound to the shared UserPreferences rather than @AppStorage: UserPreferences.init()
    // reads the key once at launch, so an @AppStorage write would leave the in-memory prefs
    // stale and the chart would keep rendering the old state until the next launch.
    @State private var prefs = UserPreferences.shared

    /// A suggestion tolerance row: its title and the value, e.g. "±2 points".
    private func toleranceRow(_ title: LocalizedStringKey, points: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(verbatim: Self.toleranceText(points))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    /// "±2 points": percentage points of O₂ or He (0 to 20: no grouping separator needed).
    private static func toleranceText(_ points: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString(
            "±%lld points", bundle: Bundle.forAppLanguage(), value: "±%lld points",
            comment: "Settings → Dive Profile: a template suggestion tolerance, in percentage points of O₂ or He; %lld is a number from 0 to 20, e.g. ±2 points"),
            points)
    }

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $prefs.hideClearedDecoStops) {
                        // Orange to match the diamond mark's colour on the dive chart
                        // (UnifiedDiveChartFixed.swift's decoMarks PointMark).
                        Label {
                            Text("Hide early-cleared decompression stops")
                        } icon: {
                            Image(systemName: "diamond")
                                .foregroundStyle(.orange)
                        }
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.hideClearedDecoStops)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("When on, the orange diamond markers are hidden for mandatory decompression stops that your dive computer cleared earlier than expected, before you reached that depth. This applies to the dive profile chart and to the PDF logbook.")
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $prefs.showPhotosOnProfile) {
                        // Pink to match the Photos section of the dive detail view.
                        Label {
                            Text("Show photos on the profile")
                        } icon: {
                            Image(systemName: "photo")
                                .foregroundStyle(.pink)
                        }
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.showPhotosOnProfile)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("When on, each photo taken during the dive appears on the profile chart at the moment it was taken, at the depth recorded by your dive computer. Tap a thumbnail to open the photo.")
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $prefs.searchDiveNotes) {
                        Label {
                            Text("Search dive notes")
                        } icon: {
                            Image(systemName: "note.text")
                                .foregroundStyle(.yellow)
                        }
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.searchDiveNotes)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("When on, the dive list search also looks in each dive's notes, ignoring capitals and accents. With a large logbook, search results can take a moment longer to appear.")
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $prefs.formatNotesAsMarkdown) {
                        Label {
                            Text("Format notes as Markdown")
                        } icon: {
                            Image(systemName: "textformat")
                                .foregroundStyle(.purple)
                        }
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.formatNotesAsMarkdown)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("When on, the dive details and the PDF logbook show notes with Markdown formatting: headings, bold and italic text, lists, quotes, code blocks and tables. Notes are still saved and exported exactly as typed.")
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    // Green and location.circle, as the matching switch in Edit Site Details.
                    Label("Include GPS coordinates when copying a site", systemImage: "location.circle")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                    Picker("Include GPS coordinates when copying a site", selection: $prefs.copySiteGPSMode) {
                        ForEach(SwitchStartMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .fullWidthSegmentedPicker()
                    SettingDefaultCaption(UserPreferences.Defaults.copySiteGPSMode.label)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("Sets whether Include GPS Coordinates (Entry & Exit) is on when Edit Site Details opens. Last Used keeps the choice you made the last time. When on, Copy from Existing Site also copies the chosen site's entry and exit GPS coordinates and altitude; when off, the dive keeps its own.")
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

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    // Purple and bubbles, as the gas mix in Edit Gas.
                    Label("Use the template's gas mix", systemImage: "bubbles.and.sparkles")
                        .font(.subheadline)
                        .foregroundStyle(.purple)
                    Picker("Use the template's gas mix", selection: $prefs.copyTemplateGasMode) {
                        ForEach(SwitchStartMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .fullWidthSegmentedPicker()
                    SettingDefaultCaption(UserPreferences.Defaults.copyTemplateGasMode.label)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("In Edit Gas, when you pick a template whose gas mix differs from the tank's, sets whether its mix is used: Also copy gas mix under Copy from Tank Template, Use rather than Keep in Apply Tank Templates. Last Used keeps the choice you made the last time. A template Apply Tank Templates already chose for a tank always starts on Keep, and a new tank on its template's mix.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)

                VStack(alignment: .leading, spacing: 8) {
                    Stepper(value: $prefs.templateSuggestionOxygenTolerance,
                            in: UserPreferences.templateSuggestionOxygenToleranceRange) {
                        toleranceRow("O₂ tolerance", points: prefs.templateSuggestionOxygenTolerance)
                    }
                    SettingDefaultCaption(verbatim: Self.toleranceText(UserPreferences.Defaults.templateSuggestionOxygenTolerance))
                    Divider()
                    Stepper(value: $prefs.templateSuggestionHeliumTolerance,
                            in: UserPreferences.templateSuggestionHeliumToleranceRange) {
                        toleranceRow("He tolerance", points: prefs.templateSuggestionHeliumTolerance)
                    }
                    SettingDefaultCaption(verbatim: Self.toleranceText(UserPreferences.Defaults.templateSuggestionHeliumTolerance))
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Text("When a dive's tank has a gas mix within these limits of exactly one template that does not contradict its size, working pressure, material or format, Apply Tank Templates already chooses that template for it, and a template set to Match on Bluetooth import fills that tank on a new Bluetooth dive. 0 chooses a template only for the same mix.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            .id(Self.tankTemplatesCardID)

            // The dive list's profile preview: macOS (also toggled from View → Show Profile
            // Preview) and iPad, where it shows in a wide window. iPhone has no preview.
            if WideWindowLayout.isSupportedOnDevice {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $prefs.showDiveListProfilePreview) {
                            Label {
                                Text("Show profile preview in dive list")
                            } icon: {
                                Image(systemName: "chart.xyaxis.line")
                                    .foregroundStyle(.cyan)
                            }
                        }
                        .fullWidthSwitch()
                        SettingDefaultCaption(isOn: UserPreferences.defaultShowsDiveListProfilePreview)
                    }
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Group {
                        #if os(macOS)
                        Text("When on, the profile chart of the selected dive is shown above the dive list. Drag the line below the chart to resize it. Click a dive to select it; double-click it or press Return to open it. When off, a click opens the dive.")
                        #else
                        Text("When on, the profile chart of the selected dive is shown above the dive list in a wide window. Drag the line below the chart to resize it. Tap a dive to select it; tap it again to open it. When off, a tap opens the dive.")
                        #endif
                    }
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
    }
}
