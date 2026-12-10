import SwiftUI
import SwiftData
#if os(macOS)
import AppKit
#endif

struct DiveSequenceSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DiveStore.self) private var store
    @State private var showingRecalculateSurfaceAlert = false
    @State private var showingRecalculateSurfaceDone = false
    @State private var showingRenumberDivesAlert = false
    @State private var showingRenumberDivesDone = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            showingRecalculateSurfaceAlert = true
                        } label: {
                            HStack {
                                Label("Recalculate surface intervals", systemImage: "arrow.clockwise.circle.fill")
                                Spacer()
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            showingRenumberDivesAlert = true
                        } label: {
                            HStack {
                                Label("Renumber dives", systemImage: "number.circle.fill")
                                Spacer()
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Dives without a diver name are not affected.")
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

                DiveSequenceSettingsCards()

                #if os(macOS)
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            showDatabaseInFinder()
                        } label: {
                            HStack {
                                Label("Show database in Finder", systemImage: "folder.fill")
                                Spacer()
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Open the folder containing your database files.")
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
                #endif
            }
            .padding(.vertical)
        }
        .settingsGradientBackground()
        .navigationTitle(Text(verbatim: NSLocalizedString("Dive Sequence", bundle: .forAppLanguage(), value: "Dive Sequence", comment: "")))
        .alert("Recalculate Surface Intervals?", isPresented: $showingRecalculateSurfaceAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Recalculate") {
                recalculateSurfaceIntervals()
                showingRecalculateSurfaceDone = true
            }
        } message: {
            Text("This will update the surface interval for all dives based on each diver's previous dive. Dives without a diver name will not be affected.")
        }
        .alert("Done", isPresented: $showingRecalculateSurfaceDone) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Surface intervals have been recalculated.")
        }
        .alert("Renumber Dives?", isPresented: $showingRenumberDivesAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Renumber") {
                renumberDives()
                showingRenumberDivesDone = true
            }
        } message: {
            Text("This will assign each diver's dives a sequential number in date order, starting at 1. Dives without a diver name will not be affected.")
        }
        .alert("Done", isPresented: $showingRenumberDivesDone) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Dives have been renumbered.")
        }
    }

    private func recalculateSurfaceIntervals() {
        // Saving does not re-deliver the @Query (dive membership is unchanged), so patch the
        // store's summary caches directly or the list keeps the old intervals until relaunch.
        let updates = Dive.recalculateSurfaceIntervals(in: modelContext)
        store.commitSurfaceIntervals(updates)
    }

    private func renumberDives() {
        Dive.renumberDives(in: modelContext)
        store.commitListRebuild()
    }

    #if os(macOS)
    private func showDatabaseInFinder() {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: appSupport.path)
    }
    #endif
}

/// Automatic dive numbering and how dives are grouped into trips, shared by Settings → Dive
/// Sequence and Getting Started. The one-off Recalculate and Renumber actions stay on the page.
struct DiveSequenceSettingsCards: View {
    @AppStorage("autoSequenceEnabled") private var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled
    @State private var prefs = UserPreferences.shared
    @Environment(\.isInGettingStarted) private var isInGettingStarted
    /// The Statistics surface-interval limit as typed (plain digits); saved to `prefs` whenever
    /// it parses.
    @State private var maxSurfaceIntervalText = DiveSequenceSettingsCards.maxSurfaceIntervalText(UserPreferences.shared.statisticsMaxSurfaceIntervalHours)

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $autoSequenceEnabled) {
                        Label("Auto-update dive numbers", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .fullWidthSwitch()
                    SettingDefaultCaption(isOn: UserPreferences.Defaults.autoSequenceEnabled)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                Group {
                    if isInGettingStarted {
                        Text("When on, dive numbers and surface intervals are recalculated automatically when you add, delete, move, or change the date of a dive. Turn this off to update them only from Settings → Dive Sequence.")
                    } else {
                        Text("When on, dive numbers and surface intervals are recalculated automatically when you add, delete, move, or change the date of a dive. Turn this off to update them only with the buttons above.")
                    }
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

            tripsCard

            statisticsCard
        }
        .onChange(of: prefs.statisticsMaxSurfaceIntervalHours) { _, hours in
            // Reset to Defaults (or another window) changed the value: show it, unless the
            // field already reads as it (an empty field is 0).
            if Self.parsedMaxSurfaceIntervalHours(maxSurfaceIntervalText) != hours {
                maxSurfaceIntervalText = Self.maxSurfaceIntervalText(hours)
            }
        }
    }

    /// The text the field shows for a stored limit: plain digits, no grouping separator
    /// (`editableString`), so it parses back as typed; empty for 0 (no limit), which then shows
    /// as the field's "0" placeholder.
    static func maxSurfaceIntervalText(_ hours: Int) -> String {
        hours == 0 ? "" : Double(hours).editableString(decimals: 0)
    }

    /// The limit typed in the field, trimmed: whole hours in
    /// `statisticsMaxSurfaceIntervalHoursRange`, an empty field is 0 (no limit), anything else
    /// (letters, decimals, out of range, too large for `Int`) is nil.
    static func parsedMaxSurfaceIntervalHours(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        guard trimmed.allSatisfy({ $0.isASCII && $0.isNumber }), let hours = Int(trimmed),
              UserPreferences.statisticsMaxSurfaceIntervalHoursRange.contains(hours) else { return nil }
        return hours
    }

    /// Which surface intervals Statistics counts (its Surface Interval tile).
    private var statisticsCard: some View {
        VStack(spacing: 12) {
            Text("Statistics")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Maximum surface interval", systemImage: "hourglass")
                    Spacer()
                    HStack(spacing: 6) {
                        TextField(text: $maxSurfaceIntervalText, prompt: Text(verbatim: "0")) {
                            Text("Maximum surface interval")
                        }
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .monospacedDigit()
                        .platformKeyboardType(.numberPad)
                        .frame(width: 64)
                        if !maxSurfaceIntervalText.isEmpty {
                            Button {
                                maxSurfaceIntervalText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .clearButtonTapTarget()
                                    .accessibilityLabel(Text("Clear"))
                            }
                            .buttonStyle(.plain)
                        }
                        Text("h", comment: "Hours unit after the Statistics maximum surface interval field")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                }
                .onChange(of: maxSurfaceIntervalText) { _, text in
                    // Each valid value is saved at once; invalid text keeps the last valid one.
                    if let hours = Self.parsedMaxSurfaceIntervalHours(text),
                       hours != prefs.statisticsMaxSurfaceIntervalHours {
                        prefs.statisticsMaxSurfaceIntervalHours = hours
                    }
                }
                if Self.parsedMaxSurfaceIntervalHours(maxSurfaceIntervalText) == nil {
                    Text(verbatim: String(
                        format: NSLocalizedString("Enter whole hours from 0 to %@.", bundle: Bundle.forAppLanguage(), value: "Enter whole hours from 0 to %@.", comment: "Error under the Statistics maximum surface interval field; the argument is the largest number of hours"),
                        Double(UserPreferences.statisticsMaxSurfaceIntervalHoursRange.upperBound).localizedString(decimals: 0)
                    ))
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Read from `Defaults`, never written a second time here.
                if UserPreferences.Defaults.statisticsMaxSurfaceIntervalHours == 0 {
                    SettingDefaultCaption("0 (no limit)")
                } else {
                    SettingDefaultCaption(verbatim: Self.maxSurfaceIntervalText(UserPreferences.Defaults.statisticsMaxSurfaceIntervalHours))
                }
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Text("Surface intervals longer than this number of hours, such as the time between diving trips, are left out of the Surface Interval average, shortest and longest in Statistics. 0 includes every interval.")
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
    }

    /// How dives are grouped into trips (My Trips and the PDF logbook's Trip field).
    private var tripsCard: some View {
        VStack(spacing: 12) {
            Text("Trips")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)

            VStack(alignment: .leading, spacing: 8) {
                Stepper(value: $prefs.tripGapDays, in: UserPreferences.tripGapDaysRange) {
                    HStack {
                        Label("Maximum days between dives", systemImage: "calendar")
                        Spacer()
                        Text(verbatim: String(
                            format: NSLocalizedString("%lld days", bundle: Bundle.forAppLanguage(), value: "%lld days", comment: "Trip gap setting value (number of days)"),
                            prefs.tripGapDays
                        ))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                }
                SettingDefaultCaption(verbatim: String(
                    format: NSLocalizedString("%lld days", bundle: Bundle.forAppLanguage(), value: "%lld days", comment: "Trip gap setting value (number of days)"),
                    UserPreferences.defaultTripGapDays
                ))
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $prefs.splitTripsOnCountryChange) {
                    Label("New trip when the country changes", systemImage: "globe")
                }
                .fullWidthSwitch()
                SettingDefaultCaption(isOn: UserPreferences.Defaults.splitTripsOnCountryChange)
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            VStack(alignment: .leading, spacing: 8) {
                Stepper(value: $prefs.tripMinimumDives, in: UserPreferences.tripMinimumDivesRange) {
                    HStack {
                        Label("Minimum dives per trip", systemImage: "number")
                        Spacer()
                        Text(verbatim: Double(prefs.tripMinimumDives).localizedString(decimals: 0))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                SettingDefaultCaption(verbatim: Double(UserPreferences.Defaults.tripMinimumDives).localizedString(decimals: 0))
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Text("A dive joins the trip of the previous dive when it is no more than this number of days after it. When “New trip when the country changes” is on, a dive in a different country from the trip’s earlier dives starts a new trip; dives without a country never start one.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)

            Text("A group with fewer dives than “Minimum dives per trip” is not shown as a trip.")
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
    }
}
