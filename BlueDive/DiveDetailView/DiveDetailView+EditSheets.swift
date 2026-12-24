import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import CoreLocation
#if os(iOS)
import UIKit
#endif

// MARK: - Edit Popup Views

/// Popup de modification pour l'onglet Menu (stats principales)
struct EditMenuStatsView: View {
    @Bindable var dive: Dive
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(DiveStore.self) private var store
    @AppStorage("autoSequenceEnabled") private var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled

    @State private var workingMaxDepth: Double
    @State private var workingAvgDepth: Double
    @State private var workingDuration: Int
    @State private var workingWeights: Double?
    @State private var workingWeightsText: String
    @State private var workingDiverName: String
    @State private var workingBuddies: String
    @State private var workingTypes: String
    @State private var workingRating: Int
    @State private var workingTags: String
    @State private var workingDiveNumber: String
    @State private var workingDiveMaster: String
    @State private var workingSkipper: String
    @State private var workingBoat: String
    @State private var workingDiveCenter: String
    @State private var workingEntryType: String
    @State private var newTag: String = ""
    /// Suggestions for the single-value fields, built once when the sheet appears.
    @State private var fieldSuggestions = DiveFieldSuggestions()
    @State private var newBuddy: String = ""
    /// The buddy, dive type and tag fields, for `keepsSuggestionsAboveKeyboard`.
    @FocusState private var buddyFieldFocused: Bool
    @FocusState private var diveTypeFieldFocused: Bool
    @FocusState private var tagFieldFocused: Bool
    @State private var buddyScrollID = UUID()
    @State private var diveTypeScrollID = UUID()
    @State private var tagScrollID = UUID()
    @State private var newType: String = ""
    @State private var workingMaxDepthText: String
    @State private var workingAvgDepthText: String
    /// Stored depths behind the 2-decimal pre-fill text, so an untouched field saves the stored
    /// value unchanged (see PrefilledDouble). @State: captured once when the sheet opens, like
    /// the text, so a parent re-render (e.g. an iCloud sync) cannot unpair them.
    @State private var prefilledMaxDepth: PrefilledDouble
    @State private var prefilledAvgDepth: PrefilledDouble
    @State private var workingDurationText: String
    /// The duration's pre-fill text (empty when the stored duration is 0 or less), so an
    /// untouched field keeps the stored duration exactly.
    @State private var initialDurationText: String
    @State private var workingComputerName: String
    @State private var workingSerialNumber: String
    @State private var workingTimestamp: Date
    /// The Import Time Zone being edited (`Dive.importUTCOffsetSeconds` / `importTimeZoneIdentifier`),
    /// written on save only when the user picked one (`importZoneTouched`).
    @State private var workingImportOffset: Int?
    @State private var workingImportZoneID: String?
    @State private var importZoneTouched = false
    /// The start and Import Time Zone offset when the editor opened. Another device can record
    /// the dive's zone while the editor is open (Review Older Dive Times, then iCloud sync):
    /// the row and the start picker keep showing the zone they opened with, and an edited start
    /// is saved as the clock time the user saw (`startInDiveZone`).
    @State private var initialTimestamp: Date
    @State private var initialImportOffset: Int?
    /// Camera-clock corrections that would keep this dive's photos in place after an Import Time Zone
    /// change (`Dive.photoCorrections(forImportOffset:)`); non-nil while Save asks.
    @State private var pendingPhotoCorrections: [UUID: Double]?

    init(dive: Dive) {
        self.dive = dive
        _workingMaxDepth  = State(initialValue: dive.maxDepth)
        _workingAvgDepth  = State(initialValue: dive.averageDepth)
        _workingDuration  = State(initialValue: dive.duration)
        _workingWeights   = State(initialValue: dive.weights)
        _workingWeightsText = State(initialValue: dive.weights.map { $0.editableString(decimals: 2) } ?? "")
        _workingDiverName = State(initialValue: dive.diverName)
        _workingBuddies   = State(initialValue: dive.buddies)
        _workingTypes = State(initialValue: dive.diveTypes ?? "")
        _workingRating    = State(initialValue: dive.rating)
        _workingTags      = State(initialValue: dive.tags ?? "")
        _workingDiveNumber = State(initialValue: dive.diveNumber.map { "\($0)" } ?? "")
        _workingDiveMaster = State(initialValue: dive.diveMaster ?? "")
        _workingSkipper    = State(initialValue: dive.skipper ?? "")
        _workingBoat       = State(initialValue: dive.boat ?? "")
        _workingDiveCenter = State(initialValue: dive.diveOperator ?? "")
        _workingEntryType  = State(initialValue: dive.entryType ?? "")
        // A depth of 0 means "not recorded" and is shown as an empty field.
        let maxDepth = PrefilledDouble(value: dive.maxDepth,
                                       text: dive.maxDepth > 0 ? dive.maxDepth.editableString(decimals: 2) : "")
        let avgDepth = PrefilledDouble(value: dive.averageDepth,
                                       text: dive.averageDepth > 0 ? dive.averageDepth.editableString(decimals: 2) : "")
        _prefilledMaxDepth    = State(initialValue: maxDepth)
        _prefilledAvgDepth    = State(initialValue: avgDepth)
        _workingMaxDepthText  = State(initialValue: maxDepth.text)
        _workingAvgDepthText  = State(initialValue: avgDepth.text)
        let durationText = dive.duration > 0 ? String(dive.duration) : ""
        _workingDurationText  = State(initialValue: durationText)
        _initialDurationText  = State(initialValue: durationText)
        _workingComputerName  = State(initialValue: dive.computerName)
        _workingSerialNumber  = State(initialValue: dive.computerSerialNumber ?? "")
        _workingTimestamp     = State(initialValue: dive.timestamp)
        _workingImportOffset   = State(initialValue: dive.importUTCOffsetSeconds)
        _workingImportZoneID   = State(initialValue: dive.importTimeZoneIdentifier)
        _initialTimestamp      = State(initialValue: dive.timestamp)
        _initialImportOffset   = State(initialValue: dive.importUTCOffsetSeconds)
    }

    /// The zone the start time is shown and edited in: the Import Time Zone being edited, else
    /// the device's (a dive without one, as before).
    private var workingImportZone: TimeZone {
        WallClock.zone(offsetSeconds: workingImportOffset) ?? .autoupdatingCurrent
    }

    /// "UTC−04:00 · Atlantic Time", "UTC−04:00" (no identifier), or nil when not recorded.
    private var workingImportZoneText: String? {
        guard let offset = workingImportOffset else { return nil }
        let offsetText = DiveTimeZonePicker.utcOffsetText(offset)
        guard let zoneID = workingImportZoneID, let zone = TimeZone(identifier: zoneID),
              let name = zone.localizedName(for: .generic, locale: locale) else { return offsetText }
        return offsetText + " · " + name
    }

    /// Import Time Zone: the zone the dive's time was read in at import. A recorded zone is a fact and
    /// reads the time back correctly anywhere, so it is shown read-only (changing it could only
    /// break the time shown); an older dive without one gets the "Where was this dive imported?"
    /// picker.
    @ViewBuilder
    private var importedInRow: some View {
        if initialImportOffset != nil {
            HStack {
                Text("Import Time Zone", comment: "Dive editor row and page title: the time zone the dive's time was read in when it was downloaded or imported")
                Spacer()
                Text(verbatim: workingImportZoneText ?? "")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
        } else {
            importedInPickerRow
        }
    }

    private var importedInPickerRow: some View {
        NavigationLink {
            DiveTimeZonePicker(diveStart: workingTimestamp,
                               siteCoordinate: OpenMeteoWeatherService.coordinate(for: dive),
                               selectedIdentifier: workingImportZoneID) { zone in
                // The stored start is kept: only how it reads back changes (the picker above
                // shows the new clock time at once).
                // A zone whose offset is not storable (only historical local mean times) is ignored.
                guard let offset = Dive.importOffset(of: zone, at: workingTimestamp) else { return }
                workingImportOffset = offset
                workingImportZoneID = zone.identifier
                importZoneTouched = true
            }
            .closeSheetButtonOnMac { dismiss() }
        } label: {
            HStack {
                Text("Import Time Zone", comment: "Dive editor row and page title: the time zone the dive's time was read in when it was downloaded or imported")
                Spacer()
                if let text = workingImportZoneText {
                    Text(verbatim: text)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not recorded")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var tagsArray: [String] {
        DiveNameList.split(workingTags)
    }

    private var buddiesArray: [String] {
        DiveNameList.split(workingBuddies)
    }

    private var diveTypesArray: [String] {
        DiveNameList.split(workingTypes).filter { $0 != "None" }
    }

    private func addTag(_ tag: String) {
        // A tag already on the dive with different capitals ("reef" vs "Reef") is not added again.
        let tags = DiveNameList.adding([tag], to: tagsArray)
        if tags.count != tagsArray.count {
            workingTags = tags.joined(separator: ", ")
        }
    }

    private func removeTag(_ tag: String) {
        var tags = tagsArray
        tags.removeAll { $0 == tag }
        workingTags = tags.joined(separator: ", ")
    }

    private func addBuddy(_ buddy: String) {
        // A buddy already on the dive with different capitals is not added again.
        let buddies = DiveNameList.adding([buddy], to: buddiesArray)
        if buddies.count != buddiesArray.count {
            workingBuddies = buddies.joined(separator: ", ")
        }
    }

    private func removeBuddy(_ buddy: String) {
        var buddies = buddiesArray
        buddies.removeAll { $0 == buddy }
        workingBuddies = buddies.joined(separator: ", ")
    }

    private func addDiveType(_ type: String) {
        guard !DiveNameList.isNoneType(type) else { return }

        // A dive type already on the dive with different capitals is not added again.
        let types = DiveNameList.adding([type], to: diveTypesArray)
        if types.count != diveTypesArray.count {
            workingTypes = types.joined(separator: ", ")
        }
    }

    private func removeDiveType(_ type: String) {
        var types = diveTypesArray
        types.removeAll { $0 == type }
        workingTypes = types.joined(separator: ", ")
    }

    // DiveStore's complete diver list (dives, gear, certifications, insurance).
    private var uniqueDiverNames: [String] { store.cachedUniqueDivers }

    // Buddy, dive type and tag suggestions read the store's summaries (plain values, already
    // split and trimmed for types and tags) rather than Dive objects, so no attribute is
    // faulted and a dive deleted on another device is never read.
    private func uniqueNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { name -> String? in
            let key = name.lowercased()
            guard seen.insert(key).inserted else { return nil }
            return name
        }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var uniqueBuddyNames: [String] {
        uniqueNames(store.cachedSummaries.flatMap { summary in
            summary.buddies
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        })
    }

    private var uniqueDiveTypeNames: [String] {
        uniqueNames(store.cachedSummaries.flatMap(\.diveTypes))
    }

    private var uniqueTagNames: [String] {
        uniqueNames(store.cachedSummaries.flatMap(\.tags))
    }

    var body: some View {
        iOSBody
            .onAppear {
                fieldSuggestions = DiveFieldSuggestions(
                    dives: store.dives,
                    fields: [\.computerName],
                    optionalFields: [\.computerSerialNumber, \.diveOperator, \.diveMaster,
                                     \.skipper, \.boat, \.entryType])
            }
    }


    @ViewBuilder
    private var iOSManualDiveSections: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.to.line")
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                Text("Max Depth (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))")
                    .foregroundStyle(.primary)
                formTextField("Max Depth (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))", text: $workingMaxDepthText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(.primary)
                    .onChange(of: workingMaxDepthText) {
                        workingMaxDepth = parseFlexibleDouble(workingMaxDepthText) ?? 0
                    }
                if !workingMaxDepthText.isEmpty {
                    Button {
                        workingMaxDepthText = ""
                        workingMaxDepth = 0
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "arrow.left.and.right")
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                Text("Avg Depth (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))")
                    .foregroundStyle(.primary)
                formTextField("Avg Depth (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))", text: $workingAvgDepthText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(.primary)
                    .onChange(of: workingAvgDepthText) {
                        workingAvgDepth = parseFlexibleDouble(workingAvgDepthText) ?? 0
                    }
                if !workingAvgDepthText.isEmpty {
                    Button {
                        workingAvgDepthText = ""
                        workingAvgDepth = 0
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "clock")
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                Text("Duration (min)")
                    .foregroundStyle(.primary)
                formTextField("Duration (min)", text: $workingDurationText)
                    .platformKeyboardType(.numberPad)
                    .foregroundStyle(.primary)
                    .onChange(of: workingDurationText) {
                        workingDuration = Self.durationMinutes(workingDurationText) ?? 0
                    }
                if !workingDurationText.isEmpty {
                    Button {
                        workingDurationText = ""
                        workingDuration = 0
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            MenuSectionHeader(title: "Dive Stats", icon: "chart.bar", color: .cyan)
        } footer: {
            Text("Unit (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit)) matches the original import format and cannot be changed.")
                .font(.caption2)
        }
        Section {
            AutocompleteMenuTextField(label: "Computer Name", text: $workingComputerName, icon: "desktopcomputer", color: .purple, suggestions: fieldSuggestions[\Dive.computerName])
            AutocompleteMenuTextField(label: "Serial Number", text: $workingSerialNumber, icon: "number", color: .purple, suggestions: fieldSuggestions[\Dive.computerSerialNumber])
        } header: {
            MenuSectionHeader(title: "Dive Computer", icon: "desktopcomputer", color: .purple)
        }
    }

    private var iOSBody: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                Form {
                    Section {
                        AutocompleteMenuTextField(label: "Diver", text: $workingDiverName, icon: "person", color: .cyan, suggestions: uniqueDiverNames)
                        HStack(spacing: 12) {
                            Image(systemName: "number")
                                .foregroundStyle(.orange)
                                .frame(width: 24)
                            Text("Dive #")
                                .foregroundStyle(.primary)
                            Spacer()
                            formTextField("Dive #", text: $workingDiveNumber)
                                .platformKeyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                                .foregroundStyle(.cyan)
                            if !workingDiveNumber.isEmpty {
                                Button {
                                    workingDiveNumber = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        MenuSectionHeader(title: "Diver", icon: "person", color: .blue)
                    }

                    Section {
                        DatePicker("Date & Time", selection: $workingTimestamp, displayedComponents: [.date, .hourAndMinute])
                            .adaptiveDatePickerStyle()
                            // The dive computer's clock time, as the dive page shows it.
                            .environment(\.timeZone, workingImportZone)
                        importedInRow
                    } header: {
                        MenuSectionHeader(title: "Date & Time", icon: "calendar", color: .indigo)
                    }

                    Section {
                        AutocompleteMenuTextField(label: "Dive Center", text: $workingDiveCenter, icon: "building.2", color: .blue, suggestions: fieldSuggestions[\Dive.diveOperator])
                        AutocompleteMenuTextField(label: "Guide/Instructor", text: $workingDiveMaster, icon: "person.badge.shield.checkmark", color: .teal, suggestions: fieldSuggestions[\Dive.diveMaster])
                        AutocompleteMenuTextField(label: "Captain", text: $workingSkipper, icon: "person.fill.turn.right", color: .indigo, suggestions: fieldSuggestions[\Dive.skipper])
                        AutocompleteMenuTextField(label: "Boat", text: $workingBoat, icon: "ferry", color: .mint, suggestions: fieldSuggestions[\Dive.boat])
                        AutocompleteMenuTextField(label: "Entry Type", text: $workingEntryType, icon: "arrow.down.to.line.circle", color: .yellow, suggestions: fieldSuggestions[\Dive.entryType])
                    } header: {
                        MenuSectionHeader(title: "Operator", icon: "building.2", color: .teal)
                    }

                    Section {
                        // Current buddies
                        if !buddiesArray.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(buddiesArray.chunked(into: 3), id: \.self) { chunk in
                                    HStack(spacing: 8) {
                                        ForEach(chunk, id: \.self) { buddy in
                                            HStack(spacing: 6) {
                                                Text(buddy)
                                                    .font(.subheadline)
                                                Button {
                                                    withAnimation {
                                                        removeBuddy(buddy)
                                                    }
                                                } label: {
                                                    // Chip grid: 12 pt horizontal / 6 pt vertical
                                                    // chip padding, 8 pt between chips and 8 pt
                                                    // between rows. Grows only half of each 8 pt
                                                    // gap (4 pt) so neighbouring chips' targets
                                                    // touch without overlapping. 36 × 34 pt.
                                                    TapTargetInset(top: 10, leading: 6, bottom: 10, trailing: 16) {
                                                        Image(systemName: "xmark.circle")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), buddy)))
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color.green.opacity(0.15))
                                            .foregroundStyle(.green)
                                            .cornerRadius(16)
                                        }
                                    }
                                }
                            }
                        }

                        // Add new buddy
                        let filteredBuddySuggestions = newBuddy.isEmpty ? [] : uniqueBuddyNames.filter { name in
                            name.localizedCaseInsensitiveContains(newBuddy) && name.lowercased() != newBuddy.lowercased()
                                && !buddiesArray.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(.green)
                                formTextField("Add a buddy", text: $newBuddy)
                                    .autocorrectionDisabled()
                                    .focused($buddyFieldFocused)
                                    .foregroundStyle(.primary)
                                if !newBuddy.isEmpty {
                                    Button {
                                        newBuddy = ""
                                    } label: {
                                        ClearButtonGlyph()
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button("Add") {
                                    withAnimation {
                                        addBuddy(newBuddy)
                                        newBuddy = ""
                                    }
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(newBuddy.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.green)
                                .disabled(newBuddy.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if !filteredBuddySuggestions.isEmpty {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(filteredBuddySuggestions.prefix(5), id: \.self) { suggestion in
                                        Button {
                                            addBuddy(suggestion)
                                            newBuddy = ""
                                        } label: {
                                            Text(suggestion)
                                                .foregroundStyle(.primary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 8)
                                                // The whole suggestion responds, not only its text
                                                // (a plain Button only responds where something is drawn).
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .background(Color.primary.opacity(0.05))
                                        .cornerRadius(4)
                                    }
                                }
                                .padding(.leading, 28)
                                .padding(.top, 4)
                            }
                        }
                        .revealsSuggestionsAboveKeyboard(id: buddyScrollID, isFocused: buddyFieldFocused,
                                                         showsSuggestions: !filteredBuddySuggestions.isEmpty, text: newBuddy)
                    } header: {
                        MenuSectionHeader(title: "Buddies", icon: "person.2", color: .green)
                    }

                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "scalemass")
                                .foregroundStyle(.gray)
                                .frame(width: 24)
                            Text("Weight (\(dive.storedWeightUnit.symbol))")
                                .foregroundStyle(.primary)
                            formTextField("Weight (\(dive.storedWeightUnit.symbol))", text: $workingWeightsText)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                                .onChange(of: workingWeightsText) {
                                    workingWeights = parseFlexibleDouble(workingWeightsText)
                                }
                            if workingWeights != nil {
                                Button {
                                    workingWeights = nil
                                    workingWeightsText = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        // "Weights" (the diver's ballast: Lestage, Lastre…), not the shared "Weight"
                        // key that gear weight and units also use.
                        MenuSectionHeader(title: "Weights", icon: "scalemass", color: .gray)
                    } footer: {
                        Text("Unit (\(dive.storedWeightUnit.symbol)) matches the original import format and cannot be changed.")
                            .font(.caption2)
                    }

                    if dive.sourceImport == "Manual" {
                        iOSManualDiveSections
                    }

                    Section {
                        // Current dive types
                        if !diveTypesArray.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(diveTypesArray.chunked(into: 3), id: \.self) { chunk in
                                    HStack(spacing: 8) {
                                        ForEach(chunk, id: \.self) { type in
                                            HStack(spacing: 6) {
                                                Text(type)
                                                    .font(.subheadline)
                                                Button {
                                                    withAnimation {
                                                        removeDiveType(type)
                                                    }
                                                } label: {
                                                    // Same chip grid geometry as the buddy chips:
                                                    // grows 4 pt (half of the 8 pt gap) toward the
                                                    // next chip and the next row. 36 × 34 pt.
                                                    TapTargetInset(top: 10, leading: 6, bottom: 10, trailing: 16) {
                                                        Image(systemName: "xmark.circle")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), type)))
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color.purple.opacity(0.15))
                                            .foregroundStyle(.purple)
                                            .cornerRadius(16)
                                        }
                                    }
                                }
                            }
                        }

                        // Add new dive type
                        let filteredDiveTypeSuggestions = newType.isEmpty ? [] : uniqueDiveTypeNames.filter { name in
                            name.localizedCaseInsensitiveContains(newType) && name.lowercased() != newType.lowercased()
                                && !diveTypesArray.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(.purple)
                                formTextField("Add a dive type", text: $newType)
                                    .autocorrectionDisabled()
                                    .focused($diveTypeFieldFocused)
                                    .foregroundStyle(.primary)
                                if !newType.isEmpty {
                                    Button {
                                        newType = ""
                                    } label: {
                                        ClearButtonGlyph()
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button("Add") {
                                    withAnimation {
                                        addDiveType(newType)
                                        newType = ""
                                    }
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(newType.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.purple)
                                .disabled(newType.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if !filteredDiveTypeSuggestions.isEmpty {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(filteredDiveTypeSuggestions.prefix(5), id: \.self) { suggestion in
                                        Button {
                                            addDiveType(suggestion)
                                            newType = ""
                                        } label: {
                                            Text(suggestion)
                                                .foregroundStyle(.primary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 8)
                                                // The whole suggestion responds, not only its text
                                                // (a plain Button only responds where something is drawn).
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .background(Color.primary.opacity(0.05))
                                        .cornerRadius(4)
                                    }
                                }
                                .padding(.leading, 28)
                                .padding(.top, 4)
                            }
                        }
                        .revealsSuggestionsAboveKeyboard(id: diveTypeScrollID, isFocused: diveTypeFieldFocused,
                                                         showsSuggestions: !filteredDiveTypeSuggestions.isEmpty, text: newType)

                        HStack {
                            Image(systemName: "star")
                                .foregroundStyle(.yellow)
                            Text("Rating")
                                .foregroundStyle(.primary)
                            Spacer()
                            HStack(spacing: 8) {
                                ForEach(1...5, id: \.self) { star in
                                    Image(systemName: star <= workingRating ? "star.fill" : "star")
                                        .font(.title3)
                                        .foregroundStyle(star <= workingRating ? .yellow : .secondary)
                                        .onTapGesture {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                workingRating = star == workingRating ? 0 : star
                                            }
                                        }
                                        .accessibilityElement()
                                        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("%lld star", bundle: .forAppLanguage(), comment: "Star rating button label; tapping it sets the dive rating to this many stars"), star)))
                                        .accessibilityAddTraits(star <= workingRating ? [.isButton, .isSelected] : .isButton)
                                        // onTapGesture isn't reliably fired by VoiceOver's activate
                                        // gesture; this makes double-tap set the rating.
                                        .accessibilityAction {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                workingRating = star == workingRating ? 0 : star
                                            }
                                        }
                                }
                            }
                        }
                    } header: {
                        MenuSectionHeader(title: "Type & Rating", icon: "star", color: .yellow)
                    }

                    Section {
                        // Current tags
                        if !tagsArray.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(tagsArray.chunked(into: 3), id: \.self) { chunk in
                                    HStack(spacing: 8) {
                                        ForEach(chunk, id: \.self) { tag in
                                            HStack(spacing: 6) {
                                                Text(tag)
                                                    .font(.subheadline)
                                                Button {
                                                    withAnimation {
                                                        removeTag(tag)
                                                    }
                                                } label: {
                                                    // Same chip grid geometry as the buddy chips:
                                                    // grows 4 pt (half of the 8 pt gap) toward the
                                                    // next chip and the next row. 36 × 34 pt.
                                                    TapTargetInset(top: 10, leading: 6, bottom: 10, trailing: 16) {
                                                        Image(systemName: "xmark.circle")
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), tag)))
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color.cyan.opacity(0.15))
                                            .foregroundStyle(.cyan)
                                            .cornerRadius(16)
                                        }
                                    }
                                }
                            }
                        }

                        // Add new tag
                        let filteredTagSuggestions = newTag.isEmpty ? [] : uniqueTagNames.filter { name in
                            name.localizedCaseInsensitiveContains(newTag) && name.lowercased() != newTag.lowercased()
                                && !tagsArray.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(.cyan)
                                formTextField("Add a tag", text: $newTag)
                                    .autocorrectionDisabled()
                                    .focused($tagFieldFocused)
                                    .foregroundStyle(.primary)
                                if !newTag.isEmpty {
                                    Button {
                                        newTag = ""
                                    } label: {
                                        ClearButtonGlyph()
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button("Add") {
                                    withAnimation {
                                        addTag(newTag)
                                        newTag = ""
                                    }
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(newTag.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.cyan)
                                .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if !filteredTagSuggestions.isEmpty {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(filteredTagSuggestions.prefix(5), id: \.self) { suggestion in
                                        Button {
                                            addTag(suggestion)
                                            newTag = ""
                                        } label: {
                                            Text(suggestion)
                                                .foregroundStyle(.primary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 8)
                                                // The whole suggestion responds, not only its text
                                                // (a plain Button only responds where something is drawn).
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .background(Color.primary.opacity(0.05))
                                        .cornerRadius(4)
                                    }
                                }
                                .padding(.leading, 28)
                                .padding(.top, 4)
                            }
                        }
                        .revealsSuggestionsAboveKeyboard(id: tagScrollID, isFocused: tagFieldFocused,
                                                         showsSuggestions: !filteredTagSuggestions.isEmpty, text: newTag)
                    } header: {
                        MenuSectionHeader(title: "Tags", icon: "tag", color: .pink)
                    }
                }
                .groupedFormStyleOnMac()
                .scrollContentBackground(.hidden)
                .keepsSuggestionsAboveKeyboard()
            }
            .navigationTitle("Edit Dive")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveAskingAboutPhotos() }
                        .bold()
                }
            }
            // Both choices save the new zone; they decide only whether the photos follow the dive.
            // The corrections reach the buttons as the presented value, so they do not depend on
            // whether the alert clears `pendingPhotoCorrections` before or after an action runs.
            .alert(Text("Move the photos with the dive?", comment: "Alert title on saving a dive whose Import Time Zone changed: its photos would move on the profile"),
                   isPresented: Binding(get: { pendingPhotoCorrections != nil },
                                        set: { if !$0 { pendingPhotoCorrections = nil } }),
                   presenting: pendingPhotoCorrections) { corrections in
                Button { save(photoCorrections: corrections) } label: {
                    Text("Move Photos with the Dive", comment: "Alert button: correct the photos' camera time so they stay at their place on the dive profile")
                }
                Button { save() } label: {
                    Text("Keep Photos' Camera Time", comment: "Alert button: save the new zone and leave the photos' camera time unchanged")
                }
                Button("Cancel", role: .cancel) {}
            } message: { corrections in
                Text(verbatim: photoPromptMessage(for: corrections))
            }
        }
    }

    /// The prompt's message, with the dive's time change ("+1h") when every moved photo shifts
    /// by the same amount (the usual case), else without it.
    private func photoPromptMessage(for corrections: [UUID: Double]) -> String {
        let amounts = Set(corrections.values.map { $0.rounded() })
        if amounts.count == 1, let amount = amounts.first, let text = WallClock.signedDuration(amount, locale: locale) {
            return String(format: NSLocalizedString("The dive's time changes by %@. Its photos can move by the same amount, so they stay at their place on the profile, or keep the time their camera recorded.",
                                                    bundle: .forAppLanguage(),
                                                    value: "The dive's time changes by %@. Its photos can move by the same amount, so they stay at their place on the profile, or keep the time their camera recorded.",
                                                    comment: "Import Time Zone change prompt (photos would move): %@ is the change of the dive's time, e.g. +1h"),
                          text)
        }
        return NSLocalizedString("The dive's time changes. Its photos can move by the same amount, so they stay at their place on the profile, or keep the time their camera recorded.",
                                 bundle: .forAppLanguage(),
                                 value: "The dive's time changes. Its photos can move by the same amount, so they stay at their place on the profile, or keep the time their camera recorded.",
                                 comment: "Import Time Zone change prompt when the photos would move by different amounts")
    }

    /// Saves, first asking whether to keep the photos in place when an Import Time Zone change
    /// would move them on the profile (their camera time is compared with the dive's new time).
    private func saveAskingAboutPhotos() {
        let corrections = photoCorrectionsForZoneChange()
        if corrections.isEmpty {
            save()
        } else {
            pendingPhotoCorrections = corrections
        }
    }

    /// The zone the user picked, resolved at the start being saved (`Dive.importZoneChoice`):
    /// its offset at that start, which may differ from the one shown when the date was moved
    /// across the zone's daylight-saving change after picking it. Nil when none was picked.
    private var pickedImportZone: (offsetSeconds: Int, start: Date)? {
        guard importZoneTouched, let zoneID = workingImportZoneID, let zone = TimeZone(identifier: zoneID) else { return nil }
        return dive.importZoneChoice(zone, pickedStart: workingTimestamp, shownOffset: workingImportOffset)
    }

    /// An edited start, as a date `Dive.applyEditedStart` reads as the clock time the picker
    /// showed: unchanged unless the dive's offset changed since the editor opened (a zone
    /// recorded on another device), when the same clock time is re-read in the dive's zone.
    private func startInDiveZone(_ picked: Date) -> Date {
        guard dive.importUTCOffsetSeconds != initialImportOffset else { return picked }
        var shown = Calendar(identifier: .gregorian)
        shown.timeZone = workingImportZone
        let clock = shown.dateComponents([.year, .month, .day, .hour, .minute, .second], from: picked)
        return WallClock.instant(of: clock, in: dive.importTimeZone) ?? picked
    }

    /// The corrections that keep each photo at its place when the chosen zone replaces the
    /// dive's offset (its start unchanged; a start time edited too moves the photos as before).
    private func photoCorrectionsForZoneChange() -> [UUID: Double] {
        guard let picked = pickedImportZone else { return [:] }
        return dive.photoCorrections(forImportOffset: picked.offsetSeconds)
    }

    /// Accepted duration range in minutes (about 69 days). Rejecting values outside it keeps
    /// later Int arithmetic safe (e.g. `duration * 60` in DiveSummary and surface intervals).
    private static let durationMinutesRange = 0...100_000

    /// Whole minutes from the duration text, rounded to the nearest minute (45.9 → 46), or nil
    /// when empty, unreadable or outside durationMinutesRange (Int(exactly:) never traps).
    private static func durationMinutes(_ text: String) -> Int? {
        guard let minutes = parseFlexibleDouble(text).flatMap({ Int(exactly: $0.rounded()) }),
              durationMinutesRange.contains(minutes) else { return nil }
        return minutes
    }

    /// - Parameter photoCorrections: camera-clock corrections the user accepted to keep the
    ///   photos in place after an Import Time Zone change, added to each photo's correction.
    private func save(photoCorrections: [UUID: Double] = [:]) {
        // An untouched field keeps the stored value at full precision (the text is rounded).
        dive.maxDepth     = prefilledMaxDepth.resolve(workingMaxDepthText) ?? workingMaxDepth
        dive.averageDepth = prefilledAvgDepth.resolve(workingAvgDepthText) ?? workingAvgDepth
        // Duration is stored in whole minutes: a decimal entry is rounded to the nearest minute.
        // An untouched field keeps the stored duration exactly; an emptied one clears it (0, as
        // before); an entry that cannot be read, or is out of range, keeps the stored duration.
        let trimmedDuration = workingDurationText.trimmingCharacters(in: .whitespaces)
        // Changed minutes go through setDuration(minutes:), which also clears a computer time
        // that would no longer match; the same minutes typed differently ("45" → "45.0") keep it.
        if trimmedDuration != initialDurationText {
            let minutes = trimmedDuration.isEmpty ? 0 : (Self.durationMinutes(trimmedDuration) ?? dive.duration)
            if minutes != dive.duration {
                dive.setDuration(minutes: minutes)
            }
        }
        dive.weights      = workingWeights
        let originalDiverName = dive.diverName
        dive.diverName    = workingDiverName.trimmingCharacters(in: .whitespaces)
        let diverNameDidChange = dive.diverName != originalDiverName
        dive.buddies      = workingBuddies.trimmingCharacters(in: .whitespaces)

        // Save dive types
        let types = diveTypesArray
        dive.diveTypes = types.isEmpty ? nil : types.joined(separator: ", ")

        dive.rating       = workingRating
        dive.tags         = workingTags.isEmpty ? nil : workingTags
        dive.diveNumber   = Int(workingDiveNumber.trimmingCharacters(in: .whitespaces))
        let trimmedDiveMaster  = workingDiveMaster.trimmingCharacters(in: .whitespaces)
        dive.diveMaster   = trimmedDiveMaster.isEmpty ? nil : trimmedDiveMaster
        let trimmedSkipper     = workingSkipper.trimmingCharacters(in: .whitespaces)
        dive.skipper      = trimmedSkipper.isEmpty ? nil : trimmedSkipper
        let trimmedBoat        = workingBoat.trimmingCharacters(in: .whitespaces)
        dive.boat         = trimmedBoat.isEmpty ? nil : trimmedBoat
        let trimmedDiveCenter  = workingDiveCenter.trimmingCharacters(in: .whitespaces)
        dive.diveOperator = trimmedDiveCenter.isEmpty ? nil : trimmedDiveCenter
        let trimmedEntryType   = workingEntryType.trimmingCharacters(in: .whitespaces)
        dive.entryType    = trimmedEntryType.isEmpty ? nil : trimmedEntryType
        let trimmedComputerName = workingComputerName.trimmingCharacters(in: .whitespaces)
        dive.computerName = trimmedComputerName
        let trimmedSerial = workingSerialNumber.trimmingCharacters(in: .whitespaces)
        dive.computerSerialNumber = trimmedSerial.isEmpty ? nil : trimmedSerial
        // Seconds must always be written back exactly as they were recorded by the dive computer.
        // The picker never exposes seconds to the user, so discarding them would silently destroy
        // sub-minute precision that the dive computer captured (e.g. surface-interval calculations).
        // An Import Time Zone the user picked first: the start time below is read in it.
        var pickedStart = workingTimestamp
        if let picked = pickedImportZone {
            dive.applyImportTimeZone(offsetSeconds: picked.offsetSeconds, identifier: workingImportZoneID,
                                     photoCorrections: photoCorrections)
            pickedStart = picked.start
        } else if workingTimestamp != initialTimestamp {
            pickedStart = startInDiveZone(workingTimestamp)
        } else {
            // An untouched start keeps the dive's current one, which another device may have
            // corrected meanwhile (Review Older Dive Times' Dive Computer Clock).
            pickedStart = dive.timestamp
        }
        // The picker offers .hourAndMinute only (seconds are unavailable on macOS) — the
        // original seconds are grafted back so they are never lost (`applyEditedStart`).
        let timestampDidChange = dive.applyEditedStart(pickedStart)
        if timestampDidChange || diverNameDidChange {
            // Flush changes to the persistent store so the background context sees
            // the updated values when it fetches all dives for recalculation.
            try? modelContext.save()
            if autoSequenceEnabled {
                store.recalcSequencesInBackground(
                    container: modelContext.container,
                    newDiverName: dive.diverName,
                    originalDiverName: originalDiverName
                )
            }
        }
        // First commit triggers an immediate list rebuild; surface intervals update
        // via the second commit from the background task when applicable.
        store.commit(dive, affects: .list)
        dismiss()
    }
}

/// Edit sheet for the Notes tab: the dive's notes in a full-height editor. When Settings →
/// Dive Profile → Format notes as Markdown is on, a format bar above the editor adds or removes
/// Markdown markers around the selection, and Edit / Preview shows the note as the Notes tab
/// will draw it.
struct EditNotesView: View {
    @Bindable var dive: Dive
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(DiveStore.self) private var store

    @State private var prefs = UserPreferences.shared
    @State private var workingNotes: String
    @State private var selection: TextSelection?
    @State private var showsPreview = false
    @State private var showsSyntaxHelp = false
    @FocusState private var isEditorFocused: Bool
    #if os(macOS)
    // iOS commands go through the text view's own undo (see `show(_:in:)`).
    @Environment(\.undoManager) private var undoManager
    /// Owns the format bar's undo actions, so they are removed when the sheet closes.
    @State private var undoTarget = NotesUndoTarget()
    #endif

    init(dive: Dive) {
        self.dive = dive
        _workingNotes = State(initialValue: dive.notes)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                // The same card header as the Notes tab.
                VStack(alignment: .leading, spacing: 10) {
                    Label("Notes", systemImage: "note.text")
                        .font(.headline)
                        .foregroundStyle(DiveTab.notes.color)
                    if prefs.formatNotesAsMarkdown {
                        Picker("Notes View", selection: $showsPreview) {
                            Text("Edit").tag(false)
                            Text("Preview").tag(true)
                        }
                        .fullWidthSegmentedPicker()
                    }
                    if prefs.formatNotesAsMarkdown && !showsPreview {
                        MarkdownFormatBar(perform: apply) { showsSyntaxHelp = true }
                    }
                    // The editor stays in place, hidden, under the preview: rebuilding it would
                    // drop its undo history (on iOS that holds the format bar's commands too).
                    ZStack(alignment: .topLeading) {
                        editor
                            .opacity(isPreviewShown ? 0 : 1)
                            .allowsHitTesting(!isPreviewShown)
                            .accessibilityHidden(isPreviewShown)
                            // Nor focus (Tab), so it is never edited out of sight.
                            .disabled(isPreviewShown)
                        if isPreviewShown {
                            preview
                        }
                    }
                }
                .padding()
                .detailCardBackground()
                .padding()
            }
            .navigationTitle("Edit Notes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                }
            }
            .sheet(isPresented: $showsSyntaxHelp) {
                MarkdownSyntaxHelpView()
                    .standardSheetPresentation()
            }
            #if os(macOS)
            // The format bar's undo actions refer to this sheet's draft: none outlives it.
            .onDisappear { undoManager?.removeAllActions(withTarget: undoTarget) }
            #endif
        }
    }

    private var isPreviewShown: Bool {
        prefs.formatNotesAsMarkdown && showsPreview
    }

    /// The note's editor. With Markdown on it reports its selection (for the format bar and list
    /// continuation); with it off it is the plain editor, which tracks nothing.
    @ViewBuilder
    private var editor: some View {
        if prefs.formatNotesAsMarkdown {
            styled(TextEditor(text: $workingNotes, selection: $selection))
                .focused($isEditorFocused)
                .onChange(of: workingNotes) { old, new in
                    continueList(from: old, to: new)
                }
                // Hidden under the preview, it must not keep the keyboard.
                .onChange(of: showsPreview) { _, shown in
                    if shown { isEditorFocused = false }
                }
        } else {
            styled(TextEditor(text: $workingNotes))
        }
    }

    private func styled(_ editor: TextEditor) -> some View {
        editor
            .font(.body)
            .scrollContentBackground(.hidden)
            .foregroundStyle(.primary)
    }

    /// The note as the Notes tab will draw it ("—" when empty): trimmed, as Save stores it.
    private var preview: some View {
        let notes = workingNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScrollView {
            if notes.isEmpty {
                Text(verbatim: "—")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                MarkdownText(notes)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Markdown commands

    /// Runs a format bar command on the selection, then shows its result selection in the
    /// editor. Before the editor has a cursor (nothing clicked or typed yet), it only puts the
    /// cursor at the end of the note, rather than styling a part the user never chose.
    private func apply(_ command: MarkdownFormatBar.Command) {
        let text = workingNotes
        guard let range = selectedOffsets(in: text) else {
            selection = TextSelection(insertionPoint: text.endIndex)
            isEditorFocused = true
            return
        }
        #if os(iOS)
        // iOS edits go through the focused text view (see `show`): with the keyboard closed,
        // the first tap only gives the editor focus again.
        guard let textView = focusedNoteTextView() else {
            isEditorFocused = true
            return
        }
        #endif
        let result: MarkdownEditing.Result
        switch command {
        case .inline(let style):
            result = MarkdownEditing.toggle(style, in: text, selection: range)
        case .line(let prefix):
            result = MarkdownEditing.toggle(prefix, in: text, selection: range)
        case .link:
            result = MarkdownEditing.insertLink(in: text, selection: range)
        case .codeBlock:
            result = MarkdownEditing.insertCodeBlock(in: text, selection: range)
        case .table:
            result = MarkdownEditing.insertTable(in: text, selection: range,
                                                 headers: MarkdownEditing.localizedTableHeaders())
        case .rule:
            result = MarkdownEditing.insertRule(in: text, selection: range)
        }
        #if os(iOS)
        show(result, in: textView)
        #else
        show(result)
        #endif
        isEditorFocused = true
    }

    /// Continues a list or quote after Return (`MarkdownEditing.continueList`). Only an edit
    /// that adds one UTF-8 byte can be a typed line break, so other keystrokes cost one count
    /// comparison (constant time for native strings). The break is located from the cursor the
    /// editor reports after it, read on the next turn of the main loop once the editor has
    /// updated it: the old and new texts alone cannot tell Return at the end of a line from
    /// Return at the start of the next one. Only an edit that is exactly that line break counts
    /// (so a letter typed while the reported cursor lags never adds a marker); any other edit (a
    /// paste, a format bar command, this function's own edit, a Return that also autocorrects
    /// a word) is left alone, and so is a line break put back by Undo or Redo.
    private func continueList(from old: String, to new: String) {
        guard new.utf8.count == old.utf8.count + 1 else { return }
        Task { @MainActor in
            guard workingNotes == new, let selection,
                  case .selection(let range) = selection.indices, range.isEmpty,
                  range.lowerBound > new.startIndex, range.lowerBound <= new.endIndex else { return }
            let breakIndex = new.index(before: range.lowerBound)
            guard new[breakIndex].isNewline,
                  new[..<breakIndex] + new[range.lowerBound...] == old else { return }
            // A typed edit clears the editor's Redo; one that leaves something to redo came
            // from Undo or Redo (e.g. redoing a line break), which must not add a marker. The
            // editor's typing is in the text view's own undo manager on iOS, in the window's
            // (the one SwiftUI provides) on macOS.
            #if os(iOS)
            guard let textView = focusedNoteTextView(), textView.undoManager?.canRedo != true else { return }
            #else
            guard undoManager?.canRedo != true else { return }
            #endif
            let offset = new.distance(from: new.startIndex, to: breakIndex)
            if let result = MarkdownEditing.continueList(afterLineBreakAt: offset, in: new) {
                #if os(iOS)
                show(result, in: textView)
                #else
                show(result)
                #endif
            }
        }
    }

    #if os(iOS)
    /// Puts a command's text in the editor through its text view and selects its result range
    /// (only the selection moves when the text is unchanged). The text view keeps its own undo
    /// history, which neither the SwiftUI undo manager nor a whole-text replacement reaches;
    /// editing through it puts the command in that history, as a paste would.
    private func show(_ result: MarkdownEditing.Result, in textView: UITextView) {
        guard result.text != workingNotes else {
            selection = textSelection(result.selection, in: workingNotes)
            return
        }
        replace(in: textView, with: result)
    }
    #else
    /// Puts a command's text in the editor and selects its result range, as one step of Undo
    /// (none when the text is unchanged: only the selection moves).
    private func show(_ result: MarkdownEditing.Result) {
        guard result.text != workingNotes else {
            selection = textSelection(result.selection, in: workingNotes)
            return
        }
        registerRestore(text: workingNotes, selection: selection)
        workingNotes = result.text
        selection = textSelection(result.selection, in: result.text)
    }
    #endif

    /// A `Character` offset range as a selection in `text`, clamped to it.
    private func textSelection(_ range: Range<Int>, in text: String) -> TextSelection {
        let lower = text.index(text.startIndex, offsetBy: range.lowerBound, limitedBy: text.endIndex) ?? text.endIndex
        let upper = text.index(lower, offsetBy: range.count, limitedBy: text.endIndex) ?? text.endIndex
        return TextSelection(range: lower..<upper)
    }

    #if os(iOS)
    /// The focused text view when it is this editor: a `UITextView` holding the current note
    /// (a text field elsewhere, even one with the same text, is never edited).
    private func focusedNoteTextView() -> UITextView? {
        guard let textView = UIResponder.focusedResponder() as? UITextView,
              textView.text == workingNotes else { return nil }
        return textView
    }

    /// Replaces only the changed part of the note in the text view (`UITextInput`), then
    /// selects the result range; the text view then updates `workingNotes` and `selection` as it
    /// does for typing.
    private func replace(in textView: UITextView, with result: MarkdownEditing.Result) {
        let old = Array(workingNotes)
        let new = Array(result.text)
        // The changed part: everything between the common start and the common end.
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let maxSuffix = min(old.count, new.count) - prefix
        let suffix = zip(old.reversed(), new.reversed()).prefix(maxSuffix).prefix { $0 == $1 }.count
        // Text positions count UTF-16 units.
        let utf16 = { (chars: ArraySlice<Character>) in String(chars).utf16.count }
        guard let start = textView.position(from: textView.beginningOfDocument, offset: utf16(old[..<prefix])),
              let end = textView.position(from: start, offset: utf16(old[prefix..<(old.count - suffix)])),
              let changed = textView.textRange(from: start, to: end) else { return }
        textView.replace(changed, withText: String(new[prefix..<(new.count - suffix)]))

        // Clamped: offsets are never past the note's end.
        let lowerBound = min(result.selection.lowerBound, new.count)
        let upperBound = min(max(result.selection.upperBound, lowerBound), new.count)
        if let lower = textView.position(from: textView.beginningOfDocument, offset: utf16(new[..<lowerBound])),
           let upper = textView.position(from: lower, offset: utf16(new[lowerBound..<upperBound])) {
            textView.selectedTextRange = textView.textRange(from: lower, to: upper)
        }
    }
    #endif

    #if os(macOS)
    /// Registers putting back `text` and `selection` with the sheet's undo manager; running it
    /// registers the state it replaced, so Undo and Redo alternate. The editor's own undo does
    /// not know about text the app sets, so without this ⌘Z skips the command and undoes earlier
    /// typing. Restoring the exact earlier text keeps the editor's own typing undo valid.
    private func registerRestore(text: String, selection: TextSelection?) {
        guard let undoManager else { return }
        Self.registerRestore(on: undoManager, target: undoTarget, notes: $workingNotes,
                             selection: $selection, text: text, textSelection: selection)
    }

    private static func registerRestore(on undoManager: UndoManager, target: NotesUndoTarget,
                                        notes: Binding<String>, selection: Binding<TextSelection?>,
                                        text: String, textSelection: TextSelection?) {
        // Weak: the manager keeps this action, so a strong capture would keep the manager.
        undoManager.registerUndo(withTarget: target) { [weak undoManager] target in
            guard let undoManager else { return }
            let replacedText = notes.wrappedValue
            let replacedSelection = selection.wrappedValue
            notes.wrappedValue = text
            selection.wrappedValue = textSelection
            registerRestore(on: undoManager, target: target, notes: notes, selection: selection,
                            text: replacedText, textSelection: replacedSelection)
        }
    }
    #endif

    /// The selection as `Character` offsets into `text`, nil before the editor has one. Several
    /// selections (macOS) count as one from the first to the last.
    private func selectedOffsets(in text: String) -> Range<Int>? {
        guard let selection else { return nil }
        let bounds: Range<String.Index>
        switch selection.indices {
        case .selection(let range):
            bounds = range
        case .multiSelection(let ranges):
            guard let first = ranges.ranges.first, let last = ranges.ranges.last else { return nil }
            bounds = first.lowerBound..<last.upperBound
        @unknown default:
            return nil
        }
        // The selection may refer to the text before its last edit: clamp it to this one.
        let lower = text.distance(from: text.startIndex, to: min(bounds.lowerBound, text.endIndex))
        let upper = text.distance(from: text.startIndex, to: min(bounds.upperBound, text.endIndex))
        return lower..<max(lower, upper)
    }

    private func save() {
        let trimmedNotes = workingNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only matters to the dive list's notes search (a store query): with it off, notes are
        // left to autosave as before.
        let notesNeedSave = dive.notes != trimmedNotes && UserPreferences.shared.searchDiveNotes
        dive.notes = trimmedNotes
        if notesNeedSave {
            // Flush to the persistent store so the notes search sees the new notes at once
            // rather than after autosave.
            try? modelContext.save()
            store.notesMayHaveChanged()
        }
        // Notes are not shown in list rows and do not affect order or badges.
        store.commit(dive, affects: .nothing)
        dismiss()
    }
}

#if os(iOS)
private extension UIResponder {
    /// The responder found by the last `focusedResponder()` call.
    @MainActor private static weak var found: UIResponder?

    /// The current first responder (the focused text view): an action sent to no target goes
    /// to it.
    @MainActor static func focusedResponder() -> UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.recordAsFocused(_:)), to: nil, from: nil, for: nil)
        return found
    }

    @objc func recordAsFocused(_ sender: Any?) {
        UIResponder.found = self
    }
}
#endif

#if os(macOS)
/// The target of the Edit Notes sheet's format bar undo actions on macOS (one per sheet, so
/// closing the sheet removes only them).
private final class NotesUndoTarget {}
#endif

/// The Edit Notes sheet's Markdown format bar: inline styles, headings, lists, quote, then
/// blocks. One row that scrolls sideways when the card is narrower than it, with the syntax
/// help button kept visible at its end.
private struct MarkdownFormatBar: View {
    enum Command {
        case inline(MarkdownEditing.InlineStyle)
        case line(MarkdownEditing.LinePrefix)
        case link, codeBlock, table, rule
    }

    let perform: (Command) -> Void
    let showHelp: () -> Void

    @ScaledMetric(relativeTo: .body) private var buttonWidth: CGFloat = 36
    @ScaledMetric(relativeTo: .body) private var buttonHeight: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var dividerHeight: CGFloat = 20

    var body: some View {
        HStack(spacing: 0) {
            commands
            groupDivider
            Button(action: showHelp) {
                icon("Markdown Syntax", systemImage: "questionmark")
            }
            .borderlessButton()
            .help("Markdown Syntax")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Markdown Formatting"))
    }

    private var commands: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                button("Bold", systemImage: "bold", .inline(.bold))
                button("Italic", systemImage: "italic", .inline(.italic))
                button("Strikethrough", systemImage: "strikethrough", .inline(.strikethrough))
                button("Inline Code", systemImage: "chevron.left.forwardslash.chevron.right", .inline(.code))
                button("Web Link", systemImage: "link", .link)
                groupDivider
                headingMenu
                button("Bulleted List", systemImage: "list.bullet", .line(.bullet))
                button("Numbered List", systemImage: "list.number", .line(.numbered))
                button("Quote", systemImage: "text.quote", .line(.quote))
                groupDivider
                button("Code Block", systemImage: "curlybraces", .codeBlock)
                button("Table", systemImage: "tablecells", .table)
                button("Horizontal Rule", systemImage: "minus", .rule)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, _ command: Command) -> some View {
        Button {
            perform(command)
        } label: {
            icon(title, systemImage: systemImage)
        }
        .borderlessButton()
        .help(title)
    }

    private var headingMenu: some View {
        Menu {
            Button("Heading 1") { perform(.line(.heading(1))) }
            Button("Heading 2") { perform(.line(.heading(2))) }
            Button("Heading 3") { perform(.line(.heading(3))) }
        } label: {
            icon("Heading", systemImage: "textformat.size")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Heading")
    }

    private func icon(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .foregroundStyle(DiveTab.notes.color)
            .frame(width: buttonWidth, height: buttonHeight)
            .contentShape(Rectangle())
    }

    private var groupDivider: some View {
        Divider()
            .frame(height: dividerHeight)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}

/// Edit sheet for the Equipment tab: Quick Add (a gear group's items, or another dive's), the
/// gear on the dive (each with a remove button), then the active gear that can be added (by
/// category, each with an add button). Changes are kept in `workingGear` and stored on Save;
/// Cancel drops them.
struct EditEquipmentView: View {
    @Bindable var dive: Dive
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(DiveStore.self) private var store
    @Query private var allGear: [Gear]
    @Query(sort: \GearGroup.name) private var gearGroups: [GearGroup]

    /// The gear on the dive while editing: its stored order, then the items added.
    @State private var workingGear: [Gear]
    /// The dive's gear when the sheet opened: Save applies only the difference from it, so gear
    /// added to this dive on another device meanwhile is kept.
    @State private var originalGearIDs: Set<PersistentIdentifier>
    /// Identifiers of the dives that have gear, read once when the sheet opens (one store query).
    @State private var divesWithGear: Set<PersistentIdentifier> = []
    /// "From Another Dive" candidates, built when the sheet opens and again only when the
    /// store's summaries change, not on every redraw (adding or removing an item).
    @State private var copyCandidates: [DiveSummary] = []
    /// The dive chosen in Quick Add's "From Another Dive".
    @State private var copySource: DiveSummary?
    /// The gear group chosen in Quick Add's "From a Gear Group".
    @State private var selectedGroupID: PersistentIdentifier?
    /// "Create Gear Group…" (shown while there is none) opens the new-group sheet.
    @State private var showAddGroup = false

    init(dive: Dive) {
        self.dive = dive
        _workingGear = State(initialValue: dive.usedGear ?? [])
        _originalGearIDs = State(initialValue: Set((dive.usedGear ?? []).map(\.persistentModelID)))
    }

    /// `workingGear` without items deleted since the sheet opened (on another device): the
    /// draft is kept across redraws, so a deleted item is dropped before any attribute is read
    /// (reading a deleted SwiftData object crashes) and is never saved back.
    private var liveWorkingGear: [Gear] {
        workingGear.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    /// By record, not by `Gear.id`: a gear item sharing an id with one already on the dive
    /// (e.g. imported on two devices before they synced) stays available.
    private var workingIDs: Set<PersistentIdentifier> {
        Set(liveWorkingGear.map(\.persistentModelID))
    }

    /// The gear on the dive in category order, as the Equipment tab shows it.
    private var usedGear: [Gear] {
        gearCategorySections(liveWorkingGear, locale: locale).flatMap(\.items)
    }

    /// Active gear not on the dive, by category, sorted by name within each category.
    private var availableSections: [(key: String, items: [Gear])] {
        let ids = workingIDs
        let available = allGear
            .filter { !ids.contains($0.persistentModelID) && !$0.isInactive }
            .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
        return gearCategorySections(available, locale: locale)
    }

    /// Other dives of this dive's diver that have gear, newest first: plain summaries, so the
    /// search reads no dive's gear (only the dive copied from is read).
    private func buildCopyCandidates() -> [DiveSummary] {
        guard !divesWithGear.isEmpty else { return [] }
        // Trimmed as `DiveSummary.diverName` is, so the names compare equal.
        let diver = dive.diverName.trimmingCharacters(in: .whitespaces)
        return store.cachedSummaries
            .filter { summary in
                guard summary.id != dive.id, summary.diverName == diver,
                      let source = store.diveByID[summary.id] else { return false }
                return divesWithGear.contains(source.persistentModelID)
            }
            .sorted { $0.timestamp > $1.timestamp }
    }

    /// The 3 dives just before this one (consecutive dives often use the same gear).
    private func recentCopyCandidates(_ candidates: [DiveSummary]) -> [DiveSummary] {
        Array(candidates.filter { $0.timestamp < dive.timestamp }.prefix(3))
    }

    /// Reads which dives have gear: identifiers only, matched by the store, so no dive or gear
    /// is loaded. `contains(where:)`, not `isEmpty`: a to-many `isEmpty` predicate crashes.
    private func loadDivesWithGear() {
        let descriptor = FetchDescriptor<Dive>(predicate: #Predicate { dive in
            dive.usedGear?.contains(where: { _ in true }) ?? false
        })
        divesWithGear = Set((try? modelContext.fetchIdentifiers(descriptor)) ?? [])
        copyCandidates = buildCopyCandidates()
    }

    /// Adds several items at once, each way in a card of its own under the "Quick Add" title: a
    /// gear group's items (when there are groups), then another dive's (when another dive of
    /// this diver has gear). The title goes on the first card shown; nothing when neither is.
    @ViewBuilder
    private var quickAddSection: some View {
        let candidates = copyCandidates
        if !gearGroups.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    quickAddCaption("From a Gear Group")
                    // Chosen first, then added with the button below (as a dive, or a
                    // tank template in Edit Gas).
                    Picker("Gear Group", selection: $selectedGroupID) {
                        Text("Select a gear group...").tag(PersistentIdentifier?.none)
                        ForEach(gearGroups) { group in
                            Text(verbatim: "\(group.name) (\(Double(group.gearCount).localizedString(decimals: 0)))")
                                .tag(Optional(group.persistentModelID))
                        }
                    }
                    .tint(DiveTab.equipment.color)
                    // Only the pop-up, under its caption (the label stays for VoiceOver).
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                quickAddButton("Apply Gear Group", systemImage: "tray.2", isEnabled: selectedGroup != nil) {
                    if let group = selectedGroup { applyGearGroup(group) }
                }
            } header: {
                quickAddHeader
            }
        }
        if !candidates.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    quickAddCaption("From Another Dive")
                    DiveCopySearchField(selection: $copySource,
                                        recents: recentCopyCandidates(candidates),
                                        candidates: candidates)
                }
                .suggestionScrollTarget()

                quickAddButton("Copy Equipment", systemImage: "doc.on.doc", isEnabled: copySource != nil) {
                    copyEquipment()
                }
            } header: {
                // The title only when the gear-group card above is not shown.
                if gearGroups.isEmpty {
                    quickAddHeader
                }
            }
        }
    }

    private var quickAddHeader: some View {
        MenuSectionHeader(title: "Quick Add", icon: "bolt", color: DiveTab.equipment.color)
    }

    /// The gear group chosen in Quick Add, nil when none is (or it was deleted meanwhile).
    private var selectedGroup: GearGroup? {
        guard let id = selectedGroupID else { return nil }
        return gearGroups.first { $0.persistentModelID == id }
    }

    /// A Quick Add option's action row, dimmed and disabled until its source is chosen.
    private func quickAddButton(_ title: LocalizedStringKey, systemImage: String, isEnabled: Bool,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
            }
            // Inside the label: on macOS the row button style colours the label with the accent
            // colour otherwise.
            .foregroundStyle(isEnabled ? DiveTab.equipment.color : Color.secondary)
        }
        .disabled(!isEnabled)
        .listRowButton()
    }

    /// A Quick Add option's small grey caption.
    private func quickAddCaption(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// Adds the chosen dive's active gear that is not on this dive yet (inactive gear, retired
    /// since, is skipped, as the add list only offers active gear). Saved on Save, like any edit.
    private func copyEquipment() {
        guard let summary = copySource,
              let source = store.diveByID[summary.id], !source.isDeleted, source.modelContext != nil else {
            copySource = nil
            return
        }
        let ids = workingIDs
        let added = (source.usedGear ?? []).filter { !$0.isInactive && !ids.contains($0.persistentModelID) }
        guard !added.isEmpty else { return }
        withAnimation {
            workingGear.append(contentsOf: added)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                groupedList {
                    quickAddSection

                    Section {
                        if usedGear.isEmpty {
                            Text("No Equipment Recorded")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .listRowBackground(Color.primary.opacity(0.05))
                        } else {
                            ForEach(usedGear) { gear in
                                gearRow(gear, isOnDive: true)
                            }
                        }
                    } header: {
                        MenuSectionHeader(title: "Equipment Used", icon: "wrench.and.screwdriver", color: DiveTab.equipment.color)
                    }

                    if availableSections.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("No Equipment Available")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Text("All your equipment is already added to this dive or you haven't created any equipment yet.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .listRowBackground(Color.primary.opacity(0.05))
                        }
                    } else {
                        ForEach(availableSections, id: \.key) { section in
                            Section {
                                ForEach(section.items) { gear in
                                    gearRow(gear, isOnDive: false)
                                }
                            } header: {
                                GearCategorySectionTitle(key: section.key)
                            }
                        }
                    }

                    // While there is no group, Quick Add's gear-group card is not shown: this
                    // row tells that groups exist (only with active gear to put in one). Last, so
                    // the gear rows never move.
                    if gearGroups.isEmpty && allGear.contains(where: { !$0.isInactive }) {
                        Section {
                            quickAddButton("Create Gear Group…", systemImage: "tray.2", isEnabled: true) {
                                showAddGroup = true
                            }
                        } footer: {
                            Text("Save a set of gear you often dive with, then add it to a dive with one tap.")
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .keepsSuggestionsAboveKeyboard()
            }
            .sheet(isPresented: $showAddGroup) {
                AddGearGroupView()
                    .standardSheetPresentation()
            }
            .navigationTitle("Edit Equipment")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task { loadDivesWithGear() }
            .onChange(of: store.cachedSummaries) { copyCandidates = buildCopyCandidates() }
            // A chosen group deleted meanwhile (on another device) leaves the picker on no option.
            .onChange(of: gearGroups.map(\.persistentModelID)) { _, ids in
                if let id = selectedGroupID, !ids.contains(id) { selectedGroupID = nil }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                }
            }
        }
    }

    /// One gear row: the whole row adds the item (`isOnDive` false) or removes it from the dive.
    private func gearRow(_ gear: Gear, isOnDive: Bool) -> some View {
        Button {
            withAnimation {
                if isOnDive {
                    workingGear.removeAll { $0.persistentModelID == gear.persistentModelID }
                } else {
                    workingGear.append(gear)
                }
            }
        } label: {
            HStack(spacing: 12) {
                // The main Equipment list's row (stacked: this list has no column header).
                gearListRow(gear)

                Image(systemName: isOnDive ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(isOnDive ? Color.red : DiveTab.equipment.color)
                    .accessibilityHidden(true)
            }
        }
        .listRowBackground(Color.primary.opacity(0.05))
        .foregroundStyle(.primary)
        .listRowButton()
        .accessibilityLabel(isOnDive
            ? Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), gear.name))
            : Text(verbatim: String(format: NSLocalizedString("Add %@", bundle: .forAppLanguage(), value: "Add %@", comment: "Accessibility label of the button that adds a gear item to the dive in Edit Equipment, naming the item"), gear.name)))
    }

    private func gearListRow(_ gear: Gear) -> some View {
        // Stacked: this list has no column header.
        GearRow(gear: gear, allowsOneLine: false)
    }

    private func applyGearGroup(_ group: GearGroup) {
        let ids = workingIDs
        let added = (group.gear ?? []).filter { !ids.contains($0.persistentModelID) }
        guard !added.isEmpty else { return }
        withAnimation {
            workingGear.append(contentsOf: added)
        }
    }

    private func save() {
        // Only the items removed or added here change, applied to the dive's current gear: gear
        // added to this dive on another device while the sheet was open stays. Nothing is written
        // when nothing changed (the tab shows gear in category order, so order is not an edit).
        let edited = liveWorkingGear
        let editedIDs = Set(edited.map(\.persistentModelID))
        let removedIDs = originalGearIDs.subtracting(editedIDs)
        let added = edited.filter { !originalGearIDs.contains($0.persistentModelID) }
        if !removedIDs.isEmpty || !added.isEmpty {
            var current = (dive.usedGear ?? []).filter { !removedIDs.contains($0.persistentModelID) }
            let currentIDs = Set(current.map(\.persistentModelID))
            current.append(contentsOf: added.filter { !currentIDs.contains($0.persistentModelID) })
            dive.usedGear = current
            try? modelContext.save()
        }
        // The gear on a dive is not shown in list rows and does not affect order or badges.
        store.commit(dive, affects: .nothing)
        dismiss()
    }
}

struct EditSiteDetailsView: View {
    @Bindable var dive: Dive
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store
    /// The edited dive's id, read once: the summaries handler runs on the rebuild that may
    /// deliver this dive's deletion on another device, when its attributes can no longer be read.
    private let editedDiveID: UUID
    /// The summary of the site picked in Copy from Existing Site. Resolve its dive through
    /// `liveSelectedSite` before reading any of the dive's attributes.
    @State private var selectedSite: DiveSummary? = nil
    /// The site lists of Copy from Existing Site, rebuilt when the store's summaries change.
    @State private var siteIndex = SiteIndex()
    /// Starts as Settings → Dive Profile says (off, on or the last choice) each time the sheet
    /// opens; only the user's own flips are recorded as the last choice (see the Toggle).
    @State private var copyGPSCoordinates: Bool
    /// The dive (`Dive.id`, stable across saves) of the Nearby pick that turned Include GPS
    /// Coordinates off; the switch is turned back on when a site that is not a Nearby pick (or
    /// none) is selected, unless the user flipped it meanwhile.
    @State private var gpsTurnedOffForNearbySite: UUID? = nil
    /// Sites dived near the coordinates in the form, closest first (`nearbySitesKey`), one more
    /// than shown so the form's own site name can be left out.
    @State private var nearbySites: [NearbySite] = []
    /// Bumped on every summary change, so the nearby sites follow edits made elsewhere.
    @State private var summariesVersion = 0
    @Environment(\.locale) private var locale
    @State private var workingCountry: String
    @State private var workingLocation: String
    @State private var workingSiteName: String
    @State private var workingWaterType: String
    @State private var workingBodyOfWater: String
    @State private var workingLatitude: String
    @State private var workingLongitude: String
    @State private var workingAltitude: String
    @State private var workingDifficulty: String
    @State private var workingExitLatitude: String
    @State private var workingExitLongitude: String
    /// Stored values behind the rounded pre-fill text ("%.6f" coordinates, whole-metre
    /// altitude), so untouched fields save the stored value unchanged (see preservedDouble).
    /// Updated by applySite, so copying a site keeps the source's full precision.
    @State private var prefilledLatitude: PrefilledDouble
    @State private var prefilledLongitude: PrefilledDouble
    @State private var prefilledAltitude: PrefilledDouble
    @State private var prefilledExitLatitude: PrefilledDouble
    @State private var prefilledExitLongitude: PrefilledDouble

    @State private var showEntryCoordinatePicker = false
    @State private var showExitCoordinatePicker = false
    @State private var showSameAsEntryConfirm = false
    /// Suggestions for the site name, country, location and body of water fields, built once
    /// when the sheet appears.
    @State private var fieldSuggestions = DiveFieldSuggestions()

    /// Which GPS section a "Use Current Location" action fills.
    private enum GPSTarget { case entry, exit }
    /// The section whose current-location lookup is running (both rows are disabled meanwhile).
    @State private var locatingTarget: GPSTarget? = nil
    /// The section waiting for the user to confirm replacing its coordinates with the current
    /// location; the alert hands it to its Replace button through `presenting:`.
    @State private var currentLocationReplaceTarget: GPSTarget? = nil
    @State private var showCurrentLocationReplaceConfirm = false
    @State private var currentLocationFailure: CurrentLocationFetcher.Failure? = nil
    /// The running lookup, cancelled when the sheet closes.
    @State private var currentLocationTask: Task<Void, Never>? = nil

    /// The entry coordinate currently in the form fields, or nil if unset/invalid — mirrors
    /// `Dive.hasGPSCoordinates`'s (0, 0)-sentinel handling.
    private var entryCoordinate: CLLocationCoordinate2D? {
        guard let lat = parseFlexibleDouble(workingLatitude),
              let lon = parseFlexibleDouble(workingLongitude),
              !(lat == 0 && lon == 0) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// The exit coordinate currently in the form fields, or nil if unset/invalid.
    private var exitCoordinate: CLLocationCoordinate2D? {
        guard let lat = parseFlexibleDouble(workingExitLatitude),
              let lon = parseFlexibleDouble(workingExitLongitude),
              !(lat == 0 && lon == 0) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// Whether a coordinate field would save a number outside ±`limit` (90 for latitude,
    /// 180 for longitude) that differs from the dive's stored `original`. A stored value kept
    /// as is (e.g. one imported out of range) never blocks an unrelated edit. Compared with the
    /// stored value rather than the field's pre-fill text, because the +/− button and copying
    /// a site replace that text (a typed 91 flipped to −91 must still be caught).
    private func isOutOfRange(_ text: String, prefilled: PrefilledDouble, original: Double?,
                              limit: Double) -> Bool {
        guard let value = prefilled.resolve(text) else { return false }
        return abs(value) > limit && value != original
    }

    private var entryGPSOutOfRange: Bool {
        isOutOfRange(workingLatitude, prefilled: prefilledLatitude,
                     original: dive.siteLatitude, limit: 90)
            || isOutOfRange(workingLongitude, prefilled: prefilledLongitude,
                            original: dive.siteLongitude, limit: 180)
    }

    private var exitGPSOutOfRange: Bool {
        isOutOfRange(workingExitLatitude, prefilled: prefilledExitLatitude,
                     original: dive.exitLatitude, limit: 90)
            || isOutOfRange(workingExitLongitude, prefilled: prefilledExitLongitude,
                            original: dive.exitLongitude, limit: 180)
    }

    private func copyEntryToExit() {
        // Copy the entry's exact values, not just its rounded text, so an untouched entry and
        // its copy stay identical (the Site Details map shows one "Entry & exit" pin then).
        prefilledExitLatitude  = PrefilledDouble(value: prefilledLatitude.resolve(workingLatitude), text: workingLatitude)
        prefilledExitLongitude = PrefilledDouble(value: prefilledLongitude.resolve(workingLongitude), text: workingLongitude)
        workingExitLatitude = workingLatitude
        workingExitLongitude = workingLongitude
    }

    /// Small text-button style shared by the Reset / Pick on Map / Same as Entry actions
    /// in each GPS section header, matching the pre-existing "Reset" button's appearance.
    private func gpsHeaderActionButton(_ title: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(enabled ? .blue : .secondary)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var canResetEntryGPS: Bool {
        guard let rawData = dive.rawDiveComputerData else { return false }
        return ShearwaterPNFGPS.extractEntryGPS(from: rawData) != nil
    }

    private var canResetExitGPS: Bool {
        guard let rawData = dive.rawDiveComputerData else { return false }
        return ShearwaterPNFGPS.extractExitGPS(from: rawData) != nil
    }

    static let difficultyScale: [(level: Int, label: String)] = [
        (1, "Very Easy"),
        (2, "Easy"),
        (3, "Easy-Moderate"),
        (4, "Moderate"),
        (5, "Moderate"),
        (6, "Moderate-Challenging"),
        (7, "Challenging"),
        (8, "Very Challenging"),
        (9, "Expert"),
        (10, "Extreme")
    ]

    /// A `difficultyScale` label as localized text, through literal keys so Xcode extracts each
    /// one (a label passed as a runtime key would not be).
    static func difficultyText(_ label: String) -> Text {
        switch label {
        case "Very Easy":            return Text("Very Easy")
        case "Easy":                 return Text("Easy")
        case "Easy-Moderate":        return Text("Easy-Moderate")
        case "Moderate":             return Text("Moderate")
        case "Moderate-Challenging": return Text("Moderate-Challenging")
        case "Challenging":          return Text("Challenging")
        case "Very Challenging":     return Text("Very Challenging")
        case "Expert":               return Text("Expert")
        case "Extreme":              return Text("Extreme")
        default:                     return Text(verbatim: label)
        }
    }

    private var workingDifficultyLevel: Int {
        // Try parsing as number first, then match by label
        if let n = Int(workingDifficulty), (1...10).contains(n) { return n }
        return Self.difficultyScale.first(where: { $0.label == workingDifficulty })?.level ?? 0
    }

    /// The chosen site's dive, or nil once it is deleted (on another device, while the sheet is
    /// open, or pending a remote deletion): only a live dive is ever read.
    private var liveSelectedSite: Dive? {
        selectedSite.flatMap { store.liveDive(id: $0.id) }
    }

    /// What the nearby search depends on: the form's valid entry point (else valid exit point)
    /// and the summaries' version. Not the site name, so typing it does not rescan every dive.
    private struct NearbySitesKey: Hashable {
        let latitude: Double?
        let longitude: Double?
        let version: Int
    }

    private var nearbySitesKey: NearbySitesKey {
        let reference = [entryCoordinate, exitCoordinate].lazy.compactMap { $0 }
            .first { NearbySiteFinder.isValidCoordinate($0.latitude, $0.longitude) }
        return NearbySitesKey(latitude: reference?.latitude, longitude: reference?.longitude,
                              version: summariesVersion)
    }

    /// The 3 closest nearby sites other than the form's own site name, whose dive is still live
    /// (a dive deleted on another device is dropped), with the distance in the depth unit (a
    /// computed metre value, not stored data).
    private var nearbySuggestions: [NearbySiteSuggestion] {
        let ownName = NearbySiteFinder.nameKey(workingSiteName)
        return Array(nearbySites
            .filter { NearbySiteFinder.nameKey($0.siteName) != ownName }
            .compactMap { nearby -> NearbySiteSuggestion? in
                guard store.liveDive(id: nearby.diveID) != nil else { return nil }
                return NearbySiteSuggestion(
                    site: nearby.summary,
                    distance: UserPreferences.shared.depthUnit.formatted(nearby.distanceMeters, decimals: 0))
            }
            .prefix(3))
    }

    /// The 3 most recently dived sites (by date, unique by name), leaving out the nearby ones
    /// and dives no longer live.
    private func recentSites(excluding nearby: [NearbySiteSuggestion]) -> [DiveSummary] {
        let nearbyNames = Set(nearby.map { NearbySiteFinder.nameKey($0.site.siteName) })
        return Array(siteIndex.byDate.lazy
            .filter { !nearbyNames.contains(NearbySiteFinder.nameKey($0.siteName))
                && store.liveDive(id: $0.id) != nil }
            .prefix(3))
    }


    private func applySite(from source: Dive) {
        workingCountry     = source.siteCountry ?? ""
        workingLocation    = source.location
        workingSiteName    = source.siteName
        workingWaterType   = source.siteWaterType ?? ""
        workingBodyOfWater = source.siteBodyOfWater ?? ""
        workingDifficulty  = source.siteDifficulty ?? ""
        if copyGPSCoordinates {
            prefilledLatitude      = .coordinate(source.siteLatitude)
            prefilledLongitude     = .coordinate(source.siteLongitude)
            prefilledAltitude      = .decimals(altitude(of: source), 0)
            prefilledExitLatitude  = .coordinate(source.exitLatitude)
            prefilledExitLongitude = .coordinate(source.exitLongitude)
            workingLatitude      = prefilledLatitude.text
            workingLongitude     = prefilledLongitude.text
            workingAltitude      = prefilledAltitude.text
            workingExitLatitude  = prefilledExitLatitude.text
            workingExitLongitude = prefilledExitLongitude.text
        }
    }

    /// The source dive's site altitude in this dive's distance unit (the field shows and saves
    /// this dive's unit): unchanged when both dives use the same unit.
    private func altitude(of source: Dive) -> Double? {
        guard let value = source.siteAltitude else { return nil }
        let sourceInFeet = source.importDistanceUnit == "feet"
        let targetInFeet = dive.importDistanceUnit == "feet"
        switch (sourceInFeet, targetInFeet) {
        case (false, true): return value * DepthUnit.metersToFeetFactor
        case (true, false): return value / DepthUnit.metersToFeetFactor
        default:            return value
        }
    }

    init(dive: Dive) {
        self.dive = dive
        editedDiveID = dive.id
        _copyGPSCoordinates = State(initialValue: UserPreferences.shared.initialCopySiteGPSCoordinates)
        _workingCountry     = State(initialValue: dive.siteCountry ?? "")
        _workingLocation    = State(initialValue: dive.location)
        _workingSiteName    = State(initialValue: dive.siteName)
        _workingWaterType   = State(initialValue: dive.siteWaterType ?? "")
        _workingBodyOfWater = State(initialValue: dive.siteBodyOfWater ?? "")
        let latitude      = PrefilledDouble.coordinate(dive.siteLatitude)
        let longitude     = PrefilledDouble.coordinate(dive.siteLongitude)
        let altitude      = PrefilledDouble.decimals(dive.siteAltitude, 0)
        let exitLatitude  = PrefilledDouble.coordinate(dive.exitLatitude)
        let exitLongitude = PrefilledDouble.coordinate(dive.exitLongitude)
        _prefilledLatitude      = State(initialValue: latitude)
        _prefilledLongitude     = State(initialValue: longitude)
        _prefilledAltitude      = State(initialValue: altitude)
        _prefilledExitLatitude  = State(initialValue: exitLatitude)
        _prefilledExitLongitude = State(initialValue: exitLongitude)
        _workingLatitude     = State(initialValue: latitude.text)
        _workingLongitude    = State(initialValue: longitude.text)
        _workingAltitude     = State(initialValue: altitude.text)
        _workingDifficulty   = State(initialValue: dive.siteDifficulty ?? "")
        _workingExitLatitude  = State(initialValue: exitLatitude.text)
        _workingExitLongitude = State(initialValue: exitLongitude.text)
    }

    var body: some View {
        Group {
            iOSBody
        }
        // The site lists and the selection are revalidated together: a chosen site whose dive
        // was deleted on another device is cleared once the list drops it.
        .onChange(of: store.cachedSummaries) { _, newSummaries in
            summariesVersion += 1
            siteIndex = SiteIndex(summaries: newSummaries, excluding: editedDiveID)
            if selectedSite != nil && liveSelectedSite == nil { selectedSite = nil }
        }
        // A Nearby pick turned GPS copying off; another pick (or clearing the field) gets the
        // switch back as it was.
        .onChange(of: selectedSite?.id) { _, newID in
            if let nearbyID = gpsTurnedOffForNearbySite, newID != nearbyID {
                gpsTurnedOffForNearbySite = nil
                copyGPSCoordinates = true
            }
        }
        .task(id: nearbySitesKey) {
            guard let latitude = nearbySitesKey.latitude, let longitude = nearbySitesKey.longitude else {
                nearbySites = []
                return
            }
            nearbySites = NearbySiteFinder.nearbySites(
                to: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                in: store.cachedSummaries,
                excluding: editedDiveID,
                // One more than shown: names are unique, so leaving out the form's own site
                // name removes at most one.
                limit: 4)
        }
        .onAppear {
            siteIndex = SiteIndex(summaries: store.cachedSummaries, excluding: editedDiveID)
            fieldSuggestions = DiveFieldSuggestions(
                dives: store.dives,
                fields: [\.siteName, \.location],
                optionalFields: [\.siteCountry, \.siteBodyOfWater])
        }
        .sheet(isPresented: $showEntryCoordinatePicker) {
            CoordinatePickerView(
                navigationTitle: "Set Entry Coordinates",
                existingCoordinate: entryCoordinate,
                pinIcon: "arrow.down",
                pinColor: .green,
                secondaryCoordinate: exitCoordinate,
                secondaryIcon: "arrow.up",
                secondaryLabel: "Exit",
                secondaryColor: .orange
            ) { coordinate in
                workingLatitude  = String(format: "%.6f", coordinate.latitude)
                workingLongitude = String(format: "%.6f", coordinate.longitude)
            }
            .standardSheetPresentation()
        }
        .sheet(isPresented: $showExitCoordinatePicker) {
            CoordinatePickerView(
                navigationTitle: "Set Exit Coordinates",
                existingCoordinate: exitCoordinate,
                pinIcon: "arrow.up",
                pinColor: .orange,
                secondaryCoordinate: entryCoordinate,
                secondaryIcon: "arrow.down",
                secondaryLabel: "Entry",
                secondaryColor: .green
            ) { coordinate in
                workingExitLatitude  = String(format: "%.6f", coordinate.latitude)
                workingExitLongitude = String(format: "%.6f", coordinate.longitude)
            }
            .standardSheetPresentation()
        }
        .alert("Replace Exit Coordinates", isPresented: $showSameAsEntryConfirm) {
            Button("Replace", role: .destructive) { copyEntryToExit() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will replace the existing exit coordinates with the entry coordinates.")
        }
        .alert("Replace Coordinates", isPresented: $showCurrentLocationReplaceConfirm,
               presenting: currentLocationReplaceTarget) { target in
            Button("Replace", role: .destructive) { fetchCurrentLocation(for: target) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This will replace the existing coordinates with your current location.")
        }
        .alert("Location Unavailable", isPresented: Binding(
            get: { currentLocationFailure != nil },
            set: { if !$0 { currentLocationFailure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            if currentLocationFailure == .denied {
                Text("BlueDive doesn't have access to your location. Allow it in Privacy & Security → Location Services.")
            } else {
                Text("Your current position couldn't be determined accurately enough. Try again outdoors, or pick the position on the map.")
            }
        }
        // Stop a running lookup when the sheet closes, so Location Services do not keep running.
        .onDisappear { currentLocationTask?.cancel() }
    }

    /// "Use Current Location": asks before replacing coordinates already in the section.
    private func useCurrentLocation(for target: GPSTarget) {
        let existing = target == .entry ? entryCoordinate : exitCoordinate
        if existing != nil {
            currentLocationReplaceTarget = target
            showCurrentLocationReplaceConfirm = true
        } else {
            fetchCurrentLocation(for: target)
        }
    }

    private func fetchCurrentLocation(for target: GPSTarget) {
        guard locatingTarget == nil else { return }
        locatingTarget = target
        currentLocationTask = Task {
            defer {
                locatingTarget = nil
                currentLocationTask = nil
            }
            do {
                let coordinate = try await CurrentLocationFetcher.fetch()
                // Replace the whole PrefilledDouble so the exact fix is saved, not its "%.6f" text.
                switch target {
                case .entry:
                    prefilledLatitude  = .coordinate(coordinate.latitude)
                    prefilledLongitude = .coordinate(coordinate.longitude)
                    workingLatitude  = prefilledLatitude.text
                    workingLongitude = prefilledLongitude.text
                case .exit:
                    prefilledExitLatitude  = .coordinate(coordinate.latitude)
                    prefilledExitLongitude = .coordinate(coordinate.longitude)
                    workingExitLatitude  = prefilledExitLatitude.text
                    workingExitLongitude = prefilledExitLongitude.text
                }
            } catch is CancellationError {
                // The sheet closed during the lookup: nothing to fill or report.
            } catch let failure as CurrentLocationFetcher.Failure {
                currentLocationFailure = failure
            } catch {
                currentLocationFailure = .unavailable
            }
        }
    }


    @ViewBuilder
    private var copyFromSiteSection: some View {
        if !siteIndex.all.isEmpty {
            let nearby = nearbySuggestions
            Section {
                SiteSearchField(selection: $selectedSite,
                                nearby: nearby,
                                recents: recentSites(excluding: nearby),
                                allSites: siteIndex.all,
                                isLive: { store.liveDive(id: $0) != nil }) {
                    // A nearby site keeps this dive's own coordinates: copying stops including
                    // GPS (the user can turn it back on), without changing Settings' Last Used.
                    if let site = selectedSite, copyGPSCoordinates {
                        copyGPSCoordinates = false
                        gpsTurnedOffForNearbySite = site.id
                    }
                }

                // Only the user's own flips are recorded as Settings' Last Used choice (whatever
                // the mode), not the sheet's own change for a Nearby site.
                Toggle(isOn: Binding(
                    get: { copyGPSCoordinates },
                    set: { newValue in
                        copyGPSCoordinates = newValue
                        gpsTurnedOffForNearbySite = nil
                        UserPreferences.shared.copySiteGPSLastChoice = newValue
                    })) {
                    HStack(spacing: 12) {
                        Image(systemName: "location.circle")
                            .foregroundStyle(.green)
                            .frame(width: 24)
                        Text("Include GPS Coordinates (Entry & Exit)")
                    }
                }
                .tint(.green)
                .fullWidthSwitch()

                Button {
                    if let source = liveSelectedSite {
                        applySite(from: source)
                    } else {
                        selectedSite = nil
                    }
                } label: {
                    HStack {
                        Image(systemName: "doc.on.doc")
                        Text("Copy Site Information")
                    }
                    #if os(macOS)
                    // On the label: macOS's list-row button style redraws the label in the
                    // default text colour (and dims it while disabled).
                    .foregroundStyle(.orange)
                    #endif
                }
                .disabled(liveSelectedSite == nil)
                // iOS does not dim an explicit colour while disabled: grey until a site is chosen.
                .foregroundStyle(liveSelectedSite == nil ? Color.secondary : Color.orange)
                .listRowButton()
            } header: {
                MenuSectionHeader(title: "Copy from Existing Site", icon: "doc.on.doc", color: .orange)
            } footer: {
                // Tells the user the field has nearby suggestions before they open it.
                if !nearby.isEmpty && liveSelectedSite == nil {
                    let sites = nearby
                        .map {
                            String(format: NSLocalizedString("%@ (%@)", bundle: Bundle.forAppLanguage(), value: "%@ (%@)", comment: "One site in the Dived nearby footer: site name, then its distance from this dive, e.g. Reef (35 m)"),
                                   $0.site.siteName.trimmingCharacters(in: .whitespaces), $0.distance)
                        }
                        .formatted(.list(type: .and).locale(locale))
                    Text(verbatim: String(format: NSLocalizedString("Dived nearby: %@", bundle: Bundle.forAppLanguage(), value: "Dived nearby: %@", comment: "Footer under Copy from Existing Site: the sites dived near this dive's GPS coordinates, with their distance, e.g. Reef (35 m) and Wall (120 m)"), sites))
                }
            }
        }
    }

    private var iOSBody: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                Form {
                    copyFromSiteSection

                    Section {
                        AutocompleteMenuTextField(label: "Site Name", text: $workingSiteName, icon: "location", color: .cyan, suggestions: fieldSuggestions[\Dive.siteName])
                        AutocompleteMenuTextField(label: "Country", text: $workingCountry, icon: "flag", color: .blue, suggestions: fieldSuggestions[\Dive.siteCountry])
                        AutocompleteMenuTextField(label: "Location", text: $workingLocation, icon: "mappin.and.ellipse", color: .orange, suggestions: fieldSuggestions[\Dive.location])
                        Picker(selection: $workingDifficulty) {
                            Text("—").tag("")
                            ForEach(Self.difficultyScale, id: \.level) { item in
                                Text("\(item.level) — \(Self.difficultyText(item.label))").tag(String(item.level))
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "star")
                                    .foregroundStyle(.purple)
                                    .frame(width: 24)
                                Text("Difficulty")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .tint(.purple)
                    } header: {
                        MenuSectionHeader(title: "Location", icon: "mappin.and.ellipse", color: .blue)
                    }

                    Section {
                        Picker(selection: $workingWaterType) {
                            Text("—").tag("")
                            Text("Freshwater").tag("Freshwater")
                            Text("Saltwater").tag("Saltwater")
                            Text("Brackish water (EN13319)").tag("EN13319")
                            if !["", "Freshwater", "Saltwater", "EN13319"].contains(workingWaterType) {
                                Text(workingWaterType).tag(workingWaterType)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "drop")
                                    .foregroundStyle(.blue)
                                    .frame(width: 24)
                                Text("Water Type")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .tint(.blue)
                        AutocompleteMenuTextField(label: "Body of Water", text: $workingBodyOfWater, icon: "water.waves", color: .teal, suggestions: fieldSuggestions[\Dive.siteBodyOfWater])
                    } header: {
                        MenuSectionHeader(title: "Water", icon: "drop", color: .teal)
                    }

                    Section {
                        gpsActionRow("Pick on Map", icon: "mappin.and.ellipse", showsChevron: true) { showEntryCoordinatePicker = true }
                        gpsActionRow("Use Current Location", icon: "location", enabled: locatingTarget == nil,
                                     isBusy: locatingTarget == .entry) { useCurrentLocation(for: .entry) }
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.arrow.down")
                                .foregroundStyle(.green)
                                .frame(width: 24)
                            Text("Latitude")
                                .foregroundStyle(.primary)
                            formTextField("Latitude", text: $workingLatitude)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                            signToggleButton(for: $workingLatitude, prefilled: $prefilledLatitude, color: .green)
                            if !workingLatitude.isEmpty {
                                Button {
                                    workingLatitude = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(.green)
                                .frame(width: 24)
                            Text("Longitude")
                                .foregroundStyle(.primary)
                            formTextField("Longitude", text: $workingLongitude)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                            signToggleButton(for: $workingLongitude, prefilled: $prefilledLongitude, color: .green)
                            if !workingLongitude.isEmpty {
                                Button {
                                    workingLongitude = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "mountain.2")
                                .foregroundStyle(.brown)
                                .frame(width: 24)
                            Text("Altitude (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))")
                                .foregroundStyle(.primary)
                            formTextField("Altitude (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit))", text: $workingAltitude)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                            if !workingAltitude.isEmpty {
                                Button {
                                    workingAltitude = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        HStack {
                            MenuSectionHeader(title: "GPS Coordinates (Entry)", icon: "location.circle", color: .green)
                            if dive.rawDiveComputerData != nil {
                                Spacer()
                                Button { resetEntryGPS() } label: {
                                    Text("Reset")
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundStyle(canResetEntryGPS ? .blue : .secondary)
                                }
                                .disabled(!canResetEntryGPS)
                                .borderlessButton()
                            }
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            if entryGPSOutOfRange {
                                coordinateRangeMessage
                            }
                            Text("Unit (\(DepthUnit(rawValue: dive.importDistanceUnit)?.symbol ?? dive.importDistanceUnit)) matches the original import format and cannot be changed.")
                                .font(.caption2)
                        }
                    }

                    Section {
                        gpsActionRow("Pick on Map", icon: "mappin.and.ellipse", showsChevron: true) { showExitCoordinatePicker = true }
                        gpsActionRow("Use Current Location", icon: "location", enabled: locatingTarget == nil,
                                     isBusy: locatingTarget == .exit) { useCurrentLocation(for: .exit) }
                        gpsActionRow("Same as Entry", icon: "arrow.turn.right.up", enabled: entryCoordinate != nil) {
                            if exitCoordinate != nil {
                                showSameAsEntryConfirm = true
                            } else {
                                copyEntryToExit()
                            }
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.arrow.down")
                                .foregroundStyle(.green)
                                .frame(width: 24)
                            Text("Latitude")
                                .foregroundStyle(.primary)
                            formTextField("Latitude", text: $workingExitLatitude)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                            signToggleButton(for: $workingExitLatitude, prefilled: $prefilledExitLatitude, color: .green)
                            if !workingExitLatitude.isEmpty {
                                Button {
                                    workingExitLatitude = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(.green)
                                .frame(width: 24)
                            Text("Longitude")
                                .foregroundStyle(.primary)
                            formTextField("Longitude", text: $workingExitLongitude)
                                .platformKeyboardType(.decimalPad)
                                .foregroundStyle(.primary)
                            signToggleButton(for: $workingExitLongitude, prefilled: $prefilledExitLongitude, color: .green)
                            if !workingExitLongitude.isEmpty {
                                Button {
                                    workingExitLongitude = ""
                                } label: {
                                    ClearButtonGlyph()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        HStack {
                            MenuSectionHeader(title: "GPS Coordinates (Exit)", icon: "location.circle", color: .green)
                            if dive.rawDiveComputerData != nil {
                                Spacer()
                                Button { resetExitGPS() } label: {
                                    Text("Reset")
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundStyle(canResetExitGPS ? .blue : .secondary)
                                }
                                .disabled(!canResetExitGPS)
                                .borderlessButton()
                            }
                        }
                    } footer: {
                        if exitGPSOutOfRange {
                            coordinateRangeMessage
                        }
                    }
                }
                .groupedFormStyleOnMac()
                .scrollContentBackground(.hidden)
                .keepsSuggestionsAboveKeyboard()
            }
            .navigationTitle("Edit Site Details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                        .disabled(entryGPSOutOfRange || exitGPSOutOfRange)
                }
            }
        }
    }

    /// Shown under a GPS section while one of its edited coordinates is out of range;
    /// Save stays disabled until it is fixed or cleared.
    private var coordinateRangeMessage: some View {
        Text("Latitude must be between −90 and 90, and longitude between −180 and 180.")
            .font(.caption)
            .foregroundStyle(.red)
    }

    /// A full-width tappable row for GPS actions (Pick on Map, Use Current Location, Same as Entry)
    /// inside a Form section — a larger, more discoverable target than a small header text link.
    /// `isBusy` shows a spinner while the action runs. `showsChevron` is only for a row that
    /// opens another screen (Pick on Map); rows that act in place show none.
    private func gpsActionRow(_ title: LocalizedStringKey, icon: String, enabled: Bool = true, isBusy: Bool = false, showsChevron: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(enabled ? .blue : .secondary)
                    .frame(width: 24)
                Text(title)
                    .foregroundStyle(enabled ? .blue : .secondary)
                Spacer()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else if enabled && showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            // The whole row responds, including the empty space after the title (a plain Button
            // only responds where something is drawn).
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        // VoiceOver announces the running action, which the spinner only shows visually.
        .accessibilityValue(isBusy ? Text("Locating…") : Text(verbatim: ""))
    }

    private func resetEntryGPS() {
        guard let rawData = dive.rawDiveComputerData,
              let gps = ShearwaterPNFGPS.extractEntryGPS(from: rawData) else { return }
        // Restore the dive computer's exact values, not just their "%.6f" text.
        prefilledLatitude  = .coordinate(gps.latitude)
        prefilledLongitude = .coordinate(gps.longitude)
        workingLatitude  = prefilledLatitude.text
        workingLongitude = prefilledLongitude.text
    }

    private func resetExitGPS() {
        guard let rawData = dive.rawDiveComputerData,
              let gps = ShearwaterPNFGPS.extractExitGPS(from: rawData) else { return }
        prefilledExitLatitude  = .coordinate(gps.latitude)
        prefilledExitLongitude = .coordinate(gps.longitude)
        workingExitLatitude  = prefilledExitLatitude.text
        workingExitLongitude = prefilledExitLongitude.text
    }

    private func save() {
        let trimmedCountry     = workingCountry.trimmingCharacters(in: .whitespaces)
        dive.siteCountry    = trimmedCountry.isEmpty ? nil : trimmedCountry
        dive.location       = workingLocation.trimmingCharacters(in: .whitespaces)
        dive.siteName       = workingSiteName.trimmingCharacters(in: .whitespaces)
        let trimmedWaterType   = workingWaterType.trimmingCharacters(in: .whitespaces)
        dive.siteWaterType  = trimmedWaterType.isEmpty ? nil : trimmedWaterType
        let trimmedBodyOfWater = workingBodyOfWater.trimmingCharacters(in: .whitespaces)
        dive.siteBodyOfWater = trimmedBodyOfWater.isEmpty ? nil : trimmedBodyOfWater
        // Untouched fields keep the stored (or copied) value at full precision.
        dive.siteLatitude   = prefilledLatitude.resolve(workingLatitude)
        dive.siteLongitude  = prefilledLongitude.resolve(workingLongitude)
        dive.siteAltitude   = prefilledAltitude.resolve(workingAltitude)
        let trimmedDifficulty  = workingDifficulty.trimmingCharacters(in: .whitespaces)
        dive.siteDifficulty = trimmedDifficulty.isEmpty ? nil : trimmedDifficulty
        dive.exitLatitude   = prefilledExitLatitude.resolve(workingExitLatitude)
        dive.exitLongitude  = prefilledExitLongitude.resolve(workingExitLongitude)
        // Site fields do not affect sort order, list grouping, or widget fingerprint.
        // cachedAvailableCountries refreshes lazily when the filter sheet opens.
        store.commit(dive, affects: .rowFields)
        dismiss()
    }
}

/// Popup de modification pour l'onglet Conditions
struct EditConditionsView: View {
    @Bindable var dive: Dive
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store

    @State private var workingWaterTemp: Double?
    @State private var workingMinTemp: String
    @State private var workingAirTemp: String
    @State private var workingMaxTemp: String
    /// Stored temperatures behind the 1-decimal pre-fill text (see PrefilledDouble); @State so
    /// they stay paired with the text across parent re-renders.
    @State private var prefilledMinTemp: PrefilledDouble
    @State private var prefilledAirTemp: PrefilledDouble
    @State private var prefilledMaxTemp: PrefilledDouble
    @State private var workingWeather: String
    @State private var workingSurface: String
    @State private var workingCurrent: String
    @State private var workingWind: String
    @State private var workingWindDirection: String
    @State private var workingVisibility: String
    /// Tide height text, edited in the dive's stored distance unit (m or ft, like the site
    /// altitude), so editing never converts it.
    @State private var workingTideHeight: String
    @State private var prefilledTideHeight: PrefilledDouble
    @State private var workingTideState: String
    @State private var prefs = UserPreferences.shared
    @State private var isFetchingWeather = false
    /// Outcome of the last Fetch Weather, shown under the button. Kept as a case, not as
    /// text, so it is localized when drawn and follows an in-app language change.
    @State private var weatherFetchResult: WeatherFetchResult?
    /// Set when a fetch fails; presents the error alert.
    @State private var weatherFetchFailure: WeatherFetchFailure?
    /// When on, Fetch Weather replaces values already in the fields; when off, it fills only
    /// empty ones. Starts as Settings → Online Services says (off, on or the last choice) each
    /// time the sheet opens; each change is recorded as the last choice.
    @State private var replaceExistingWeather: Bool
    /// The running fetch, cancelled when the sheet closes.
    @State private var weatherFetchTask: Task<Void, Never>?


    /// Suggestions for the Visibility field, built once when the sheet appears.
    @State private var fieldSuggestions = DiveFieldSuggestions()

    init(dive: Dive) {
        self.dive = dive
        _replaceExistingWeather = State(initialValue: UserPreferences.shared.initialReplaceExistingWeather)
        _workingWaterTemp  = State(initialValue: dive.waterTemperature)
        let minTemp = PrefilledDouble.decimals(dive.minTemperature, 1)
        let airTemp = PrefilledDouble.decimals(dive.airTemperature, 1)
        let maxTemp = PrefilledDouble.decimals(dive.maxTemperature, 1)
        _prefilledMinTemp  = State(initialValue: minTemp)
        _prefilledAirTemp  = State(initialValue: airTemp)
        _prefilledMaxTemp  = State(initialValue: maxTemp)
        _workingMinTemp    = State(initialValue: minTemp.text)
        _workingAirTemp    = State(initialValue: airTemp.text)
        _workingMaxTemp    = State(initialValue: maxTemp.text)
        _workingWeather    = State(initialValue: dive.weather ?? "")
        _workingSurface    = State(initialValue: dive.surfaceConditions ?? "")
        _workingCurrent    = State(initialValue: dive.current ?? "")
        _workingWind       = State(initialValue: dive.wind ?? "")
        _workingWindDirection = State(initialValue: dive.windDirection ?? "")
        _workingVisibility = State(initialValue: dive.visibility ?? "")
        let tideHeight = PrefilledDouble.decimals(dive.tideHeight, 2)
        _prefilledTideHeight = State(initialValue: tideHeight)
        _workingTideHeight = State(initialValue: tideHeight.text)
        _workingTideState  = State(initialValue: dive.tideState ?? "")
    }

    /// The tide height to save: the stored value while the field is untouched, else the typed
    /// value when it is a plausible tide height. Nil when empty or invalid.
    private var resolvedTideHeight: Double? {
        Dive.validatedTideHeight(prefilledTideHeight.resolve(workingTideHeight), inFeet: tideHeightInFeet)
    }

    /// Whether the dive stores distances, and so the tide height, in feet.
    private var tideHeightInFeet: Bool { dive.importDistanceUnit == "feet" }

    /// Text in the tide field that is not a valid tide height (Save is disabled meanwhile, so
    /// a typo is never silently dropped).
    private var tideHeightIsInvalid: Bool {
        !workingTideHeight.trimmingCharacters(in: .whitespaces).isEmpty && resolvedTideHeight == nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                Form {
                    if prefs.fetchWeatherOnline {
                        // Read the dive's coordinates once for the button and the footer.
                        let hasCoordinate = OpenMeteoWeatherService.coordinate(for: dive) != nil
                        let canFetchWeather = hasCoordinate && !isFetchingWeather
                        Section {
                            Button {
                                fetchWeather()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "cloud.sun.rain")
                                        .frame(width: 24)
                                    Text("Fetch Weather")
                                    Spacer()
                                    if isFetchingWeather {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                }
                                // On the label, not the Button: macOS's list-row button style
                                // redraws the label and would otherwise show it in the default
                                // text colour. An explicit colour also overrides iOS's disabled
                                // dimming, so the disabled state is shown here.
                                .foregroundStyle(canFetchWeather ? Color.orange : Color.secondary)
                            }
                            .listRowButton()
                            .disabled(!canFetchWeather)

                            Toggle(isOn: $replaceExistingWeather) {
                                HStack(spacing: 12) {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .foregroundStyle(.orange)
                                        .frame(width: 24)
                                    Text("Replace existing weather")
                                }
                            }
                            .tint(.orange)
                            .fullWidthSwitch()
                            // Read when the response arrives, so locked like the fields it governs.
                            .disabled(isFetchingWeather)
                            // The last result described the previous mode; let the footer
                            // explain what the next fetch will do instead. Recorded whatever the
                            // mode, so Settings' Last Used starts from the latest choice.
                            .onChange(of: replaceExistingWeather) { _, newValue in
                                weatherFetchResult = nil
                                UserPreferences.shared.replaceWeatherLastChoice = newValue
                            }
                        } header: {
                            // Same key as the Settings → Online Services switch it depends on.
                            ConditionsSectionHeader(title: "Fetch weather online", icon: "cloud.sun", color: .orange)
                        } footer: {
                            VStack(alignment: .leading, spacing: 4) {
                                if !hasCoordinate {
                                    Text("Add the dive site's GPS coordinates in Site Details to fetch the weather online.")
                                } else if let weatherFetchResult {
                                    weatherFetchResultText(weatherFetchResult)
                                } else if replaceExistingWeather {
                                    Text("Fills the fields with the online weather for the dive site at the time the dive started, replacing existing values, including the air temperature.")
                                } else {
                                    Text("Fills only empty fields with the online weather for the dive site at the time the dive started.")
                                }
                                Text("Weather data by [Open-Meteo.com](https://open-meteo.com/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), converted to BlueDive's weather, wind and wind direction options.")
                            }
                            .font(.caption2)
                        }
                    }

                    Section {
                        ConditionsTemperatureField(label: "Air Temp.", text: $workingAirTemp, icon: "thermometer.medium", unit: dive.storedTemperatureUnit.symbol)
                            // The fields a fetch fills are locked while it runs, so its result
                            // cannot overwrite a choice made in the meantime.
                            .disabled(isFetchingWeather)
                        ConditionsTemperatureField(label: "Min Temp.", text: $workingMinTemp, icon: "thermometer.low", unit: dive.storedTemperatureUnit.symbol)
                        ConditionsTemperatureField(label: "Max Temp.", text: $workingMaxTemp, icon: "thermometer.high", unit: dive.storedTemperatureUnit.symbol)
                    } header: {
                        ConditionsSectionHeader(title: "Temperatures (\(dive.storedTemperatureUnit.symbol))", icon: "thermometer.medium", color: .orange)
                    } footer: {
                        Text("Unit (\(dive.storedTemperatureUnit.symbol)) matches the original import format and cannot be changed.")
                            .font(.caption2)
                    }

                    Section {
                        ConditionsPickerRow(label: "Weather", selection: $workingWeather, options: DiveConditionOptions.weather, icon: "cloud.sun", optionLabel: { DiveConditionOptions.localizedWeather($0) })
                            .disabled(isFetchingWeather)
                        ConditionsPickerRow(label: "Wind", selection: $workingWind, options: DiveConditionOptions.wind, icon: "wind", optionLabel: { DiveConditionOptions.localizedWind($0) })
                            .disabled(isFetchingWeather)
                        ConditionsPickerRow(label: "Wind Direction", selection: $workingWindDirection, options: DiveConditionOptions.windDirection, icon: "location.north", optionLabel: { DiveConditionOptions.localizedWindDirection($0) })
                            .disabled(isFetchingWeather)
                        ConditionsPickerRow(label: "Surface", selection: $workingSurface, options: DiveConditionOptions.surface, icon: "water.waves", optionLabel: { DiveConditionOptions.localizedSurface($0) })
                        ConditionsPickerRow(label: "Current", selection: $workingCurrent, options: DiveConditionOptions.current, icon: "arrow.right.arrow.left", optionLabel: { DiveConditionOptions.localizedCurrent($0) })
                    } header: {
                        ConditionsSectionHeader(title: "Weather & Sea", icon: "cloud.sun", color: .blue)
                    }

                    Section {
                        ConditionsTemperatureField(label: "Tide Height", text: $workingTideHeight, icon: "water.waves.and.arrow.up", unit: (tideHeightInFeet ? DepthUnit.feet : DepthUnit.meters).symbol, signPrefilled: $prefilledTideHeight, iconColor: .teal)
                        ConditionsPickerRow(label: "Tide State", selection: $workingTideState, options: DiveConditionOptions.tideState, icon: "arrow.up.arrow.down", optionLabel: { DiveConditionOptions.localizedTideState($0) })
                    } header: {
                        ConditionsSectionHeader(title: "Tide", icon: "water.waves.and.arrow.up", color: .teal)
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            if tideHeightIsInvalid {
                                Group {
                                    if tideHeightInFeet {
                                        Text("Enter a tide height between −15 and +65 ft.")
                                    } else {
                                        Text("Enter a tide height between −5 and +20 m.")
                                    }
                                }
                                .foregroundStyle(.red)
                            }
                            // Same sentence as the Temperatures footer: the tide is stored and
                            // edited in the dive's distance unit.
                            Text("Unit (\((tideHeightInFeet ? DepthUnit.feet : DepthUnit.meters).symbol)) matches the original import format and cannot be changed.")
                            Text("Height from your local tide table, above its chart datum. Not for navigation.")
                        }
                        .font(.caption2)
                    }

                    Section {
                        AutocompleteMenuTextField(label: "Visibility", text: $workingVisibility, icon: "eye", color: .green, suggestions: fieldSuggestions[\Dive.visibility])
                    } header: {
                        ConditionsSectionHeader(title: "Visibility", icon: "eye", color: .green)
                    }
                }
                .groupedFormStyleOnMac()
                .scrollContentBackground(.hidden)
                .keepsSuggestionsAboveKeyboard()
            }
            .navigationTitle("Edit Conditions")
            .onAppear {
                fieldSuggestions = DiveFieldSuggestions(dives: store.dives, optionalFields: [\.visibility])
            }
            .onDisappear { weatherFetchTask?.cancel() }
            // `presenting:` keeps the failure for the alert's content while it animates out,
            // after the binding has cleared `weatherFetchFailure`.
            .alert("Weather could not be fetched", isPresented: Binding(
                get: { weatherFetchFailure != nil },
                set: { if !$0 { weatherFetchFailure = nil } }
            ), presenting: weatherFetchFailure) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                switch failure {
                case .serviceUnavailable:
                    Text("Open-Meteo could not provide the weather right now. Try again later.")
                case .rateLimited:
                    Text("Open-Meteo's request limit was reached. Try again later.")
                case .unreachable:
                    Text("Open-Meteo could not be reached. Check your internet connection or try again later.")
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                        // Saving mid-fetch would close the sheet and drop the fetched values.
                        .disabled(isFetchingWeather || tideHeightIsInvalid)
                }
            }
        }
    }

    // iOS Helpers - Renamed to avoid conflicts
    private struct ConditionsSectionHeader: View {
        let title: LocalizedStringKey
        let icon: String
        let color: Color

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .foregroundStyle(color)
            }
            .font(.subheadline)
            .fontWeight(.semibold)
            .textCase(.uppercase)
        }
    }

    private struct ConditionsTemperatureField: View {
        let label: LocalizedStringKey
        @Binding var text: String
        let icon: String
        let unit: String
        /// For a value that can be negative (the tide height): the stored value behind the text,
        /// flipped with it by the "+/−" button shown on iOS (the decimal pad has no minus key).
        let signPrefilled: Binding<PrefilledDouble>?
        /// Icon colour: orange for temperatures, the section's colour otherwise (teal for tide).
        let iconColor: Color

        init(label: LocalizedStringKey, text: Binding<String>, icon: String, unit: String, signPrefilled: Binding<PrefilledDouble>? = nil, iconColor: Color = .orange) {
            self.label = label
            self._text = text
            self.icon = icon
            self.unit = unit
            self.signPrefilled = signPrefilled
            self.iconColor = iconColor
        }


        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(iconColor)
                    .frame(width: 24)
                Text(label)
                    .foregroundStyle(.primary)
                Spacer()
                TextField("", text: $text)
                    .platformKeyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                    .foregroundStyle(.cyan)
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let signPrefilled {
                    signToggleButton(for: $text, prefilled: signPrefilled, color: .teal)
                }
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .clearButtonTapTarget()
                            .accessibilityLabel(Text("Clear"))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private struct ConditionsPickerRow: View {
        let label: LocalizedStringKey
        @Binding var selection: String
        let options: [String]
        let icon: String
        /// Localized label for a stored option value (a `DiveConditionOptions` localizer). The
        /// bare value cannot be the key: some English words are also other keys (e.g. "Light").
        let optionLabel: @MainActor (String) -> String

        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(.blue)
                    .frame(width: 24)
                Picker(label, selection: $selection) {
                    Text("—").tag("")
                    ForEach(options, id: \.self) { opt in
                        Text(verbatim: optionLabel(opt)).tag(opt)
                    }
                }
            }
        }
    }

    private enum WeatherFetchResult {
        case filled, allFieldsSet, noValueForEmptyFields, noData
    }

    private enum WeatherFetchFailure {
        case unreachable, serviceUnavailable, rateLimited
    }

    /// Literal keys, resolved through the sheet's locale when drawn.
    private func weatherFetchResultText(_ result: WeatherFetchResult) -> Text {
        switch result {
        case .filled:                return Text("The weather fields were filled. Review them before saving.")
        case .allFieldsSet:          return Text("Every weather field already has a value. Nothing was changed.")
        case .noValueForEmptyFields: return Text("Nothing was changed. Open-Meteo had no value for the empty fields.")
        case .noData:                return Text("No weather data is available for this dive's date and place.")
        }
    }

    private func fetchWeather() {
        isFetchingWeather = true
        weatherFetchResult = nil
        weatherFetchTask = Task {
            defer { isFetchingWeather = false }
            do {
                let fetched = try await OpenMeteoWeatherService.fetch(for: dive)
                guard !Task.isCancelled else { return }
                applyFetchedWeather(fetched)
            } catch is CancellationError {
                // The sheet was closed mid-fetch; nothing to report.
            } catch OpenMeteoWeatherError.noData {
                weatherFetchResult = .noData
            } catch OpenMeteoWeatherError.serviceUnavailable {
                weatherFetchFailure = .serviceUnavailable
            } catch OpenMeteoWeatherError.rateLimited {
                weatherFetchFailure = .rateLimited
            } catch {
                weatherFetchFailure = .unreachable
            }
        }
    }

    /// Fills the working fields from a fetch. With Replace existing weather on, every field
    /// Open-Meteo returned a value for is replaced; with it off, only empty fields are filled.
    /// A field Open-Meteo returned nothing for (e.g. the direction of a calm wind) is never
    /// touched. Nothing is stored until Save.
    private func applyFetchedWeather(_ fetched: FetchedWeather) {
        let replace = replaceExistingWeather
        var filled = false
        // `filled` counts only fields whose value actually changes, so a repeat fetch with
        // Replace on reports "Nothing was changed" rather than "filled".
        if replace || workingWeather.isEmpty, let weather = fetched.weather, weather != workingWeather {
            workingWeather = weather
            filled = true
        }
        if replace || workingAirTemp.trimmingCharacters(in: .whitespaces).isEmpty, let temperature = fetched.airTemperature,
           prefilledAirTemp.resolve(workingAirTemp) != temperature {
            // Replace the whole PrefilledDouble so an untouched field saves the fetched value
            // at full precision, not its 1-decimal text.
            prefilledAirTemp = .decimals(temperature, 1)
            workingAirTemp = prefilledAirTemp.text
            filled = true
        }
        if replace || workingWind.isEmpty, let wind = fetched.wind, wind != workingWind {
            workingWind = wind
            filled = true
        }
        if replace || workingWindDirection.isEmpty, let direction = fetched.windDirection, direction != workingWindDirection {
            workingWindDirection = direction
            filled = true
        }
        if filled {
            weatherFetchResult = .filled
        } else if workingWeather.isEmpty || workingAirTemp.trimmingCharacters(in: .whitespaces).isEmpty
                    || workingWind.isEmpty || (workingWindDirection.isEmpty && workingWind != "Calm") {
            // Some field is still empty: Open-Meteo had nothing for it, so "every field already
            // has a value" would be wrong. A Calm wind needs no direction (same rule as
            // Dive.emptyWeatherFieldNames, used after Bluetooth downloads).
            weatherFetchResult = .noValueForEmptyFields
        } else {
            weatherFetchResult = .allFieldsSet
        }
    }


    private func save() {
        dive.waterTemperature  = workingWaterTemp
        // Untouched fields keep the stored temperature at full precision.
        dive.minTemperature    = prefilledMinTemp.resolve(workingMinTemp)
        dive.airTemperature    = prefilledAirTemp.resolve(workingAirTemp)
        dive.maxTemperature    = prefilledMaxTemp.resolve(workingMaxTemp)
        let trimmedWeather     = workingWeather.trimmingCharacters(in: .whitespaces)
        dive.weather           = trimmedWeather.isEmpty    ? nil : trimmedWeather
        let trimmedSurface     = workingSurface.trimmingCharacters(in: .whitespaces)
        dive.surfaceConditions = trimmedSurface.isEmpty    ? nil : trimmedSurface
        let trimmedCurrent     = workingCurrent.trimmingCharacters(in: .whitespaces)
        dive.current           = trimmedCurrent.isEmpty    ? nil : trimmedCurrent
        dive.wind              = workingWind.isEmpty       ? nil : workingWind
        dive.windDirection     = workingWindDirection.isEmpty ? nil : workingWindDirection
        let trimmedVisibility  = workingVisibility.trimmingCharacters(in: .whitespaces)
        dive.visibility        = trimmedVisibility.isEmpty ? nil : trimmedVisibility
        // Untouched: the stored value at full precision; Save is disabled while it is invalid.
        dive.tideHeight        = resolvedTideHeight
        dive.tideState         = workingTideState.isEmpty ? nil : workingTideState
        // Conditions fields do not affect sort order, list grouping, or widget fingerprint.
        // @Observable handles row display updates automatically.
        store.commit(dive, affects: .rowFields)
        dismiss()
    }
}

/// The rules of the O₂ and He fields in `EditGazView`, kept out of the view so they can be
/// tested: whole percentages only, the steppers' limits (O₂ 1–100, He 0–99, O₂ + He ≤ 100),
/// and the stored fraction kept when the user leaves a percentage unchanged.
enum GasBlendInput {
    static let oxygenRange = 1...100
    static let heliumRange = 0...99

    /// The first limit a typed mix breaks, shown under the Gas Blend section; Save is
    /// disabled while there is one.
    enum Issue {
        case oxygenRange, heliumRange, total
    }

    /// Pre-fill text of a percentage field (no grouping separator, never traps).
    static func percentText(_ percent: Int, locale: Locale = .current) -> String {
        Double(percent).editableString(decimals: 0, locale: locale)
    }

    /// A whole percentage for display ("99%", "99 %"), with the percent sign placed as the
    /// region writes it, so the range messages never hard-code one language's spacing.
    static func displayPercent(_ percent: Int, locale: Locale = .current) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// A typed percentage: trimmed, whole numbers only. "18.5" is rejected rather than
    /// rounded, so the saved mix is always the number the user typed.
    static func parsedPercent(_ text: String) -> Int? {
        guard let value = parseFlexibleDouble(text), value == value.rounded() else { return nil }
        return Int(exactly: value)
    }

    static func issue(o2Text: String, heText: String) -> Issue? {
        guard let o2 = parsedPercent(o2Text), oxygenRange.contains(o2) else { return .oxygenRange }
        guard let he = parsedPercent(heText), heliumRange.contains(he) else { return .heliumRange }
        guard o2 + he <= 100 else { return .total }
        return nil
    }

    /// The value a stepper counts from: the typed percentage when it is within its own
    /// range (so "−" on a typed 80 gives 79, even while the total is over 100), else the last
    /// valid one.
    static func stepperValue(text: String, working: Int, range: ClosedRange<Int>) -> Int {
        if let typed = parsedPercent(text), range.contains(typed) { return typed }
        return working
    }

    /// A stepper's range: from the gas's minimum up to what the other gas leaves (O₂ + He ≤ 100),
    /// widened to the current value when the mix is over 100, so "−" still steps down from it
    /// and "+" stays disabled. Never empty: `value` and `minimum` are both within it.
    static func stepperRange(value: Int, otherValue: Int, minimum: Int) -> ClosedRange<Int> {
        minimum...max(minimum, 100 - otherValue, value)
    }

    /// The fraction to save for one gas: the stored one while the shown whole percentage is
    /// unchanged (an imported 0.325 shown as 33 stays 0.325), else the new percentage.
    static func savedFraction(working: Int, original: Int, stored: Double) -> Double {
        working == original ? stored : Double(working) / 100.0
    }
}

/// A mix as whole O₂ and He percentages: the selection of the Edit Gas mix picker.
struct StandardGasMix: Hashable {
    let o2: Int
    let he: Int

    /// The common mixes the picker offers, in the order shown (FR #146).
    static let standard: [StandardGasMix] = [
        StandardGasMix(o2: 21, he: 0),   // Air
        StandardGasMix(o2: 32, he: 0),
        StandardGasMix(o2: 36, he: 0),
        StandardGasMix(o2: 50, he: 0),
        StandardGasMix(o2: 100, he: 0),  // Oxygen
        StandardGasMix(o2: 21, he: 35),
        StandardGasMix(o2: 18, he: 45),
        StandardGasMix(o2: 15, he: 55),
        StandardGasMix(o2: 10, he: 70),
    ]

    /// The mix the picker shows: the one in the O₂ and He fields, or nil while they do not
    /// hold a valid mix, so choosing any mix (the last valid one included) rewrites them.
    static func selection(o2Text: String, heText: String) -> StandardGasMix? {
        guard GasBlendInput.issue(o2Text: o2Text, heText: heText) == nil,
              let o2 = GasBlendInput.parsedPercent(o2Text),
              let he = GasBlendInput.parsedPercent(heText) else { return nil }
        return StandardGasMix(o2: o2, he: he)
    }

    /// The picker's choices: the current mix first when it is not a standard one, so the
    /// row always shows the mix being edited.
    static func pickerChoices(current: StandardGasMix?) -> [StandardGasMix] {
        guard let current, !standard.contains(current) else { return standard }
        return [current] + standard
    }

    var displayName: String {
        TankData.gasDisplayName(o2Percentage: o2, hePercentage: he)
    }
}

// MARK: - Edit Gas

/// One tank's working values in Edit Gas, kept while the user switches between the dive's
/// tanks: the text of each field, the exact values behind it, and the markers of text the code
/// wrote itself. Save turns every changed draft back into a `TankData` (`resolvedTank`).
struct TankDraft: Identifiable {
    /// The stored tank's id, or a new one for a tank not added to the dive yet.
    let id: UUID
    /// The tank as stored when the editor opened; nil for a new tank.
    let storedTank: TankData?

    /// Original gas percentages as loaded — used by `resolvedTank` to avoid silently mutating
    /// imported fractions that the user never touched.
    let originalO2: Int
    let originalHe: Int

    /// Last valid mix (O₂ + He ≤ 100): the gas type label and `resolvedTank` read these, and a
    /// stepper counts from them while its field is out of range. A typed field updates them
    /// only once the whole mix is valid.
    var workingO2: Int
    var workingHe: Int
    /// Whole-number text of the O₂ and He fields, beside the steppers.
    var o2Text: String
    var heText: String
    var workingCylinderSize: Double?
    var cylinderSizeText: String
    var workingCylinderMaterial: String
    var workingCylinderType: String
    var workingStartPressureText: String
    var workingEndPressureText: String
    /// Stored pressures behind the 1-decimal pre-fill text, so an untouched field saves the
    /// stored value unchanged (e.g. 206.84 bar stays 206.84, not 206.8); see PrefilledDouble.
    var prefilledStartPressure: PrefilledDouble
    var prefilledEndPressure: PrefilledDouble
    /// Text the code itself just wrote from an exact value (template apply, usage-time unit
    /// switch). Its onChange must not re-parse it, which would round the value to its text; any
    /// other change — every user keystroke — is parsed. See skipsProgrammaticText.
    var programmaticCylinderSizeText: String?
    var programmaticWorkingPressureText: String?
    var programmaticUsageStartText: String?
    var programmaticUsageEndText: String?
    /// Working pressure of the tank, in the import unit (`storedPressureUnit`).
    /// Used for conversion from gas-capacity → water volume (cu ft → L) in RMV/SAC calculation.
    /// `nil` = not provided (calculation falls back to 3000 PSI default).
    var workingWorkingPressure: Double?
    var workingPressureText: String
    var workingUsageStartTime: Double?  // always in seconds
    var usageStartTimeText: String
    var workingUsageEndTime: Double?    // always in seconds
    var usageEndTimeText: String
    var usageTimeUnit: EditGazView.UsageTimeUnit = .seconds

    /// A draft of a stored tank, or of a new tank (Air, no other value) when `tank` is nil.
    init(tank: TankData?) {
        id = tank?.id ?? UUID()
        storedTank = tank
        let rawO2 = max(1, tank?.o2Percentage ?? 21)
        // Never below 0, even for a stored O₂ above 100 % (an import): the field would open
        // on a negative He.
        let rawHe = max(0, min(tank?.hePercentage ?? 0, 100 - min(rawO2, 100)))
        originalO2 = rawO2
        originalHe = rawHe
        workingO2 = rawO2
        workingHe = rawHe
        o2Text = GasBlendInput.percentText(rawO2)
        heText = GasBlendInput.percentText(rawHe)
        workingCylinderSize = tank?.volume
        cylinderSizeText = Self.formatDouble(tank?.volume)
        workingCylinderMaterial = tank?.tankMaterial ?? ""
        workingCylinderType = tank?.tankType ?? ""
        // Shown with up to 1 decimal (whole values stay whole), so a decimal pressure the user
        // entered is shown again; editableString never traps, unlike Int(_:) on a huge value.
        prefilledStartPressure = PrefilledDouble.decimals(tank?.startPressure, 1)
        prefilledEndPressure = PrefilledDouble.decimals(tank?.endPressure, 1)
        workingStartPressureText = prefilledStartPressure.text
        workingEndPressureText = prefilledEndPressure.text
        workingWorkingPressure = tank?.workingPressure
        workingPressureText = Self.formatDouble(tank?.workingPressure)
        workingUsageStartTime = tank?.usageStartTime
        usageStartTimeText = Self.formatDouble(tank?.usageStartTime)
        workingUsageEndTime = tank?.usageEndTime
        usageEndTimeText = Self.formatDouble(tank?.usageEndTime)
    }

    /// A tank not in the dive yet: Save appends it (even left blank: Air), Cancel drops it.
    var isNew: Bool { storedTank == nil }

    var gasBlendIssue: GasBlendInput.Issue? { GasBlendInput.issue(o2Text: o2Text, heText: heText) }

    /// The mix is unchanged while its percentages are the ones the editor opened with, or
    /// while the fields are back to their opening text (a stored mix the fields cannot hold
    /// leaves the last valid typed mix in `workingO2`/`workingHe`): `resolvedTank` then keeps
    /// the stored fractions, which is what the fields show.
    private var mixIsUnchanged: Bool {
        mixTextIsUntouched || (workingO2 == originalO2 && workingHe == originalHe)
    }

    /// The O₂ and He fields still show the text they opened with. A stored mix the fields
    /// cannot hold (e.g. above 100 % from an import) is then left as stored, not reported.
    private var mixTextIsUntouched: Bool {
        o2Text == GasBlendInput.percentText(originalO2) && heText == GasBlendInput.percentText(originalHe)
    }

    /// A mix the user typed that cannot be saved: Save is disabled, and the Tank menu marks
    /// the tank.
    var blocksSave: Bool { gasBlendIssue != nil && !mixTextIsUntouched }

    /// The tank Save stores for this draft. An untouched mix keeps the stored fractions (an
    /// imported fraction may round to the same whole percentage); untouched pressure fields keep
    /// the stored value at full precision; edited ones are parsed as entered ('.' or ','
    /// decimals), an emptied one is cleared.
    var resolvedTank: TankData {
        let o2: Double
        let he: Double
        if let stored = storedTank, mixIsUnchanged {
            // Both stored fractions exactly, even when they add up to more than 1 (an import):
            // editing another field never changes the mix.
            o2 = stored.o2
            he = stored.he
        } else if let stored = storedTank {
            // A gas whose field was not changed keeps its stored fraction, unless the field
            // opened with another value than stored (O₂ raised to 1 %, He lowered so the mix
            // fits 100 %): Save then stores what the field shows.
            let shownO2 = stored.o2Percentage == originalO2 ? stored.o2 : Double(originalO2) / 100.0
            let shownHe = stored.hePercentage == originalHe ? stored.he : Double(originalHe) / 100.0
            o2 = GasBlendInput.savedFraction(working: workingO2, original: originalO2, stored: shownO2)
            he = min(GasBlendInput.savedFraction(working: workingHe, original: originalHe, stored: shownHe), 1.0 - o2)
        } else {
            o2 = Double(workingO2) / 100.0
            he = Double(workingHe) / 100.0
        }
        // An untouched value keeps the stored text exactly (e.g. an imported "Steel "); only a
        // picked one is trimmed.
        func savedText(_ working: String, stored: String?) -> String? {
            if working == (stored ?? "") { return stored }
            let trimmed = working.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        let material = savedText(workingCylinderMaterial, stored: storedTank?.tankMaterial)
        let type = savedText(workingCylinderType, stored: storedTank?.tankType)
        return TankData(
            id: id,
            o2: o2,
            he: he,
            volume: workingCylinderSize,
            startPressure: prefilledStartPressure.resolve(workingStartPressureText),
            endPressure: prefilledEndPressure.resolve(workingEndPressureText),
            workingPressure: workingWorkingPressure,
            tankMaterial: material,
            tankType: type,
            usageStartTime: workingUsageStartTime,
            usageEndTime: workingUsageEndTime
        )
    }

    /// True when Save would change the stored tank (for a new tank: a value differing from a
    /// blank tank's). An untouched stored tank is never rewritten.
    var hasChanges: Bool {
        if blocksSave || !mixIsUnchanged { return true }
        return !Self.sameDetails(resolvedTank, storedTank ?? TankData())
    }

    /// Whether this tank holds the same values as `other`: the mix and every stored field
    /// (Apply Tank Templates' footer counts a tank its template left unchanged).
    func holdsSameValues(as other: TankDraft) -> Bool {
        let mine = resolvedTank
        let theirs = other.resolvedTank
        return mine.o2 == theirs.o2 && mine.he == theirs.he && Self.sameDetails(mine, theirs)
    }

    /// Compares every stored field of two tanks except the mix.
    private static func sameDetails(_ a: TankData, _ b: TankData) -> Bool {
        a.volume == b.volume
            && a.startPressure == b.startPressure && a.endPressure == b.endPressure
            && a.workingPressure == b.workingPressure
            && a.tankMaterial == b.tankMaterial && a.tankType == b.tankType
            && a.usageStartTime == b.usageStartTime && a.usageEndTime == b.usageEndTime
    }

    /// The Tank menu's entry, e.g. "2 — EAN32 · Diluent (CCR)", with the mix and format being
    /// edited (the stored mix's name while it is untouched).
    func menuLabel(index: Int) -> String {
        TankData.pickerLabel(index: index, mix: mixDisplayName, format: workingCylinderType)
    }

    /// `menuLabel` named as a tank ("Tank 2 — EAN32 · Diluent (CCR)"), for a sentence: the
    /// Remove Tank alert.
    func sentenceLabel(index: Int) -> String {
        TankData.pickerLabel(index: index, mix: mixDisplayName, format: workingCylinderType, namesTank: true)
    }

    /// The tank's mix as `menuLabel` names it, without the tank number (Apply Tank Templates).
    var mixDisplayName: String {
        if let stored = storedTank, mixIsUnchanged { return stored.gasDisplayName() }
        return TankData(o2: Double(workingO2) / 100.0, he: Double(workingHe) / 100.0).gasDisplayName()
    }

    /// Formats a Double? into an editable string for TextField pre-fill (no grouping separators).
    static func formatDouble(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.editableString(decimals: 4)
    }
}

/// Edit Gas: every tank of the dive in one editor. The Tank menu (the Gas tab's) switches
/// between them, keeping each tank's edits; Add Tank and Remove Tank change the list. Save
/// stores everything at once; Cancel discards everything.
struct EditGazView: View {
    let dive: Dive
    /// The Gas tab's selected tank: the editor opens on it, and the Gas tab follows the tank
    /// picked in the editor (a stored tank).
    @Binding private var selectedTankIndex: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store

    /// One draft per tank, in the dive's order, new tanks last.
    @State private var drafts: [TankDraft]
    @State private var selectedID: UUID
    /// Stored tanks removed in this session; Save removes them with their readings.
    @State private var removedIDs: [UUID] = []
    @State private var showRemoveTankConfirmation = false
    /// The tank named by the Remove Tank alert, kept from when it opened: the selection
    /// changes while the alert closes.
    @State private var removeTankLabel = ""
    /// The tank the Remove Tank alert is about was added in this session (its message then
    /// says only that what was entered is discarded).
    @State private var removeTankIsNew = false
    /// The dive's import units, read once and kept: they never change, and the form then
    /// reads nothing of the dive while it is shown (another device may delete it meanwhile;
    /// a rebuild then keeps these instead of the fallback units).
    @State private var volumeUnit: VolumeUnit
    @State private var pressureUnit: PressureUnit
    /// The dive's diver, trimmed, read once like the units: Create Tank Template starts its
    /// Diver field with it, and Apply Tank Templates suggests the templates for it.
    @State private var diveDiverName: String
    /// "Create Tank Template…" (shown while there is none) opens the new-template sheet. Kept
    /// on the editor, not the row: the row is replaced once a template exists (e.g. synced
    /// from another device), which would close a sheet attached to it.
    @State private var showAddTemplate = false
    /// Apply Tank Templates (shown while a template exists).
    @State private var showApplyTemplates = false
    /// The template picked under Copy from Tank Template, kept while switching tanks so it can
    /// be copied to several of them.
    @State private var copyTemplateID: PersistentIdentifier?
    /// "Also copy gas mix", once the user flipped it; nil follows its starting value
    /// (`TankDraft.templateGasStartsOnUse`). Reset when the tank or the template changes.
    @State private var copyTemplateGasChoice: Bool?
    /// The template last copied with Copy Tank Information, with its tank: the card's footer
    /// names it and says what it could not copy.
    @State private var copiedTemplate: CopiedTemplate?
    /// What the last Apply Tank Templates did, counted for the Tank card's footer (nil before
    /// any, and after Copy Tank Information).
    @State private var appliedTemplates: AppliedTemplatesCount?
    @Query(sort: \TankTemplate.name) private var templates: [TankTemplate]

    /// Apply Tank Templates' result, in counts: the existing tanks a template changed, those
    /// that already held its values, and the tanks added.
    struct AppliedTemplatesCount: Equatable {
        var updated = 0
        var unchanged = 0
        var added = 0
    }

    struct CopiedTemplate: Equatable {
        let tankID: UUID
        let templateID: PersistentIdentifier
    }

    /// Templates still in the store (one may be deleted on another device while this is open).
    private var liveTemplates: [TankTemplate] {
        templates.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    enum UsageTimeUnit: String, CaseIterable {
        case minutes = "Minutes"
        case seconds = "Seconds"

        var symbol: String {
            switch self {
            case .minutes: return "min"
            case .seconds: return "sec"
            }
        }

        func toSeconds(_ value: Double) -> Double {
            switch self {
            case .minutes: return value * 60.0
            case .seconds: return value
            }
        }

        func fromSeconds(_ value: Double) -> Double {
            switch self {
            case .minutes: return value / 60.0
            case .seconds: return value
            }
        }
    }

    init(dive: Dive, selectedTankIndex: Binding<Int>) {
        self.dive = dive
        _selectedTankIndex = selectedTankIndex
        // Runs on every redraw of the dive page, after a remote deletion too: a deleted dive
        // is not read (@State keeps the first values anyway).
        let isLive = !dive.isDeleted && dive.modelContext != nil
        _volumeUnit = State(initialValue: isLive ? dive.storedVolumeUnit : .liters)
        _pressureUnit = State(initialValue: isLive ? dive.storedPressureUnit : .bar)
        _diveDiverName = State(initialValue: isLive ? dive.diverName.trimmingCharacters(in: .whitespacesAndNewlines) : "")
        var drafts = (isLive ? dive.tanks : []).map { TankDraft(tank: $0) }
        // A dive without a tank opens on a new one (Air), which Save adds.
        if drafts.isEmpty {
            drafts = [TankDraft(tank: nil)]
        }
        let index = min(max(selectedTankIndex.wrappedValue, 0), drafts.count - 1)
        _drafts = State(initialValue: drafts)
        _selectedID = State(initialValue: drafts[index].id)
    }

    private var selectedIndex: Int {
        drafts.firstIndex { $0.id == selectedID } ?? 0
    }

    /// The selected draft, found by id: a binding by position could read past the end while a
    /// removal and the new selection are applied.
    private func draftBinding(for id: UUID) -> Binding<TankDraft> {
        Binding(
            get: { drafts.first { $0.id == id } ?? TankDraft(tank: nil) },
            set: { newValue in
                if let index = drafts.firstIndex(where: { $0.id == id }) {
                    drafts[index] = newValue
                }
            }
        )
    }

    private var hasInvalidTank: Bool {
        drafts.contains(where: \.blocksSave)
    }

    /// Edits not saved yet: swiping the sheet down (iOS) is then disabled, so they are only
    /// discarded by Cancel. A new tank beside another counts even blank (it was added with
    /// Add Tank); the blank tank a dive without a tank opens on does not.
    private var hasUnsavedChanges: Bool {
        !removedIDs.isEmpty
            || drafts.contains { $0.hasChanges || ($0.isNew && drafts.count > 1) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                Form {
                    // The same Tank menu as the Gas tab's Tanks card, to edit another tank,
                    // with the buttons that add and remove tanks.
                    Section {
                        Picker(selection: $selectedID) {
                            ForEach(Array(drafts.enumerated()), id: \.element.id) { index, draft in
                                // A tank whose mix cannot be saved is marked, so it can be found.
                                if draft.blocksSave {
                                    // In words too: VoiceOver does not read the symbol.
                                    Label(String(format: NSLocalizedString("%@ (invalid gas mix)", bundle: Bundle.forAppLanguage(), value: "%@ (invalid gas mix)", comment: "Edit Gas: Tank menu entry of a tank whose typed mix cannot be saved; %@ is the tank, e.g. \"2 — EAN32 · Diluent (CCR)\""),
                                                 draft.menuLabel(index: index)),
                                          systemImage: "exclamationmark.triangle.fill")
                                        .tag(draft.id)
                                } else {
                                    Text(verbatim: draft.menuLabel(index: index))
                                        .tag(draft.id)
                                }
                            }
                        } label: {
                            Text("Tank")
                        }
                        .pickerStyle(.menu)

                        Button {
                            addTank()
                        } label: {
                            Label("Add Tank", systemImage: "plus.circle")
                                // On the label: macOS's list-row button style redraws the
                                // label in the default text colour.
                                .foregroundStyle(.green)
                        }
                        .listRowButton()

                        // Templates for several tanks at once: the tanks the dive has (e.g. a
                        // dive computer's, without their size) and new ones. While there is no
                        // template, the row tells that templates exist.
                        if templates.isEmpty {
                            Button {
                                showAddTemplate = true
                            } label: {
                                Label("Create Tank Template…", systemImage: "cylinder")
                                    // On the label: macOS's list-row button style redraws the
                                    // label in the default text colour.
                                    .foregroundStyle(.orange)
                            }
                            .listRowButton()
                        } else {
                            Button {
                                showApplyTemplates = true
                            } label: {
                                Label("Apply Tank Templates…", systemImage: "cylinder")
                                    .foregroundStyle(.orange)
                            }
                            .listRowButton()
                        }

                        if drafts.count > 1 {
                            Button(role: .destructive) {
                                // A tank added in this session and left blank is removed at
                                // once (nothing is lost); one with values asks first.
                                let draft = drafts[selectedIndex]
                                if draft.isNew && !draft.hasChanges {
                                    removeSelectedTank()
                                } else {
                                    removeTankLabel = draft.sentenceLabel(index: selectedIndex)
                                    removeTankIsNew = draft.isNew
                                    showRemoveTankConfirmation = true
                                }
                            } label: {
                                Label("Remove Tank", systemImage: "minus.circle")
                            }
                            .listRowButton()
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let applied = appliedTemplates {
                                appliedTemplatesFooter(applied)
                            }
                            Text("Save stores the changes to every tank. Cancel discards them.")
                        }
                        .font(.caption2)
                    }

                    // The selected tank's fields. Keyed on the tank, so switching tanks builds
                    // them afresh from its draft: no field's onChange runs for the switch (it
                    // would re-parse text the code wrote and round the value behind it).
                    ForEach([selectedID], id: \.self) { id in
                        if !liveTemplates.isEmpty {
                            copyFromTemplateSection(for: id)
                        }
                        TankDraftSections(draft: draftBinding(for: id),
                                          volumeUnit: volumeUnit,
                                          pressureUnit: pressureUnit)
                    }
                }
                .groupedFormStyleOnMac()
                .scrollContentBackground(.hidden)
            }
            .sheet(isPresented: $showAddTemplate) {
                // The dive's diver (not the filter's): Apply Tank Templates on this dive lists
                // only the templates for every diver and for the dive's diver.
                AddTankTemplateView(prefilledDiverName: diveDiverName)
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showApplyTemplates) {
                ApplyTankTemplatesSheet(drafts: drafts, volumeUnit: volumeUnit, pressureUnit: pressureUnit,
                                        diverName: diveDiverName) { assignments, additions, gasCopiedTankIDs in
                    applyTemplates(assignments: assignments, additions: additions, gasCopiedTankIDs: gasCopiedTankIDs)
                }
                .standardSheetPresentation()
            }
            .alert("Remove Tank?", isPresented: $showRemoveTankConfirmation) {
                Button("Remove", role: .destructive) { removeSelectedTank() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: removeTankMessage)
            }
            // Unsaved edits of every tank are discarded only by Cancel, not by a stray swipe (iOS).
            .interactiveDismissDisabled(hasUnsavedChanges)
            // The Gas tab follows each tank picked (not on close: moving to another dive closes
            // the sheet, and this dive's position would select a tank of that dive).
            .onChange(of: selectedID) { _, _ in
                showsSelectedTankOnGasTab()
                // Another tank: its own gas-mix starting value.
                copyTemplateGasChoice = nil
            }
            .navigationTitle("Edit Gas")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // The Gas tab already follows each tank picked (onChange of selectedID).
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                        .disabled(hasInvalidTank)
                }
            }
        }
    }

    private var removeTankMessage: String {
        if removeTankIsNew {
            return String(format: NSLocalizedString("Remove %@? What you entered for it is discarded.",
                                                    bundle: Bundle.forAppLanguage(),
                                                    value: "Remove %@? What you entered for it is discarded.",
                                                    comment: "Remove Tank confirmation for a tank added in Edit Gas and not saved yet. %@ is a tank (e.g. Tank 2 — Oxygen)."),
                          removeTankLabel)
        }
        // The removed tank's gas switches are cleared (and, for tank 1, the start of the dive),
        // so those parts of the profile carry another tank's gas: the GF and PPO₂ change.
        return String(format: NSLocalizedString("Remove %@? When you save, its pressure readings in the dive profile are deleted too, and the parts of the dive breathed from it are calculated with another tank's gas.",
                                         bundle: Bundle.forAppLanguage(),
                                         value: "Remove %@? When you save, its pressure readings in the dive profile are deleted too, and the parts of the dive breathed from it are calculated with another tank's gas.",
                                         comment: "Edit Gas: Remove Tank confirmation for a stored tank (removed by Save). %@ is a tank (e.g. Tank 2 — Oxygen)."),
               removeTankLabel)
    }

    /// Adds a new tank (Air) after the others and edits it. Nothing is stored before Save.
    private func addTank() {
        let draft = TankDraft(tank: nil)
        drafts.append(draft)
        selectedID = draft.id
        // The tanks no longer are those the footer counted.
        appliedTemplates = nil
    }

    /// Applies Apply Tank Templates' choices to the tanks, and edits the first new tank.
    /// Nothing is stored before Save.
    private func applyTemplates(assignments: [UUID: TankTemplate], additions: [TankTemplate],
                                gasCopiedTankIDs: Set<UUID>) {
        let result = TankDraft.applyingTemplates(to: drafts, assignments: assignments, additions: additions,
                                                 gasCopiedTankIDs: gasCopiedTankIDs,
                                                 volumeUnit: volumeUnit, pressureUnit: pressureUnit)
        // Counted against the tanks before the apply: a template may leave a tank as it was
        // (e.g. applied again), which the footer says, since nothing on screen changes then.
        var count = AppliedTemplatesCount()
        for before in drafts where assignments[before.id] != nil {
            if let after = result.drafts.first(where: { $0.id == before.id }), after.holdsSameValues(as: before) {
                count.unchanged += 1
            } else {
                count.updated += 1
            }
        }
        count.added = additions.count
        drafts = result.drafts
        appliedTemplates = count == AppliedTemplatesCount() ? nil : count
        // The sheet's templates replace what the card's footer describes.
        copiedTemplate = nil
        if let first = result.firstAddedID {
            selectedID = first
        }
    }

    /// The Tank card's footer after Apply Tank Templates: how many tanks changed, already held
    /// their template's values, or were added. Nothing is stored before Save.
    @ViewBuilder
    private func appliedTemplatesFooter(_ applied: AppliedTemplatesCount) -> some View {
        if applied.updated > 0 {
            Text("Templates applied to \(applied.updated) tanks.",
                 comment: "Edit Gas: footer after Apply Tank Templates; the number of existing tanks a template changed (plural)")
        }
        if applied.unchanged > 0 {
            Text("\(applied.unchanged) tanks already had their template's values.",
                 comment: "Edit Gas: footer after Apply Tank Templates; the number of tanks whose chosen template changed nothing (plural)")
        }
        if applied.added > 0 {
            Text("\(applied.added) tanks added from templates.",
                 comment: "Edit Gas: footer after Apply Tank Templates; the number of new tanks it added (plural)")
        }
    }

    // MARK: Copy from Tank Template

    /// Copy from Tank Template, for the selected tank: a template, whether its gas mix is copied
    /// too, and Copy Tank Information, with the same rule as Apply Tank Templates
    /// (`TankDraft.apply`).
    private func copyFromTemplateSection(for id: UUID) -> some View {
        let draft = draftBinding(for: id).wrappedValue
        let template = liveTemplates.first { $0.persistentModelID == copyTemplateID }
        let copied = copiedTemplate.flatMap { copied in
            copied.tankID == id ? liveTemplates.first { $0.persistentModelID == copied.templateID } : nil
        }
        return Section {
            Picker("Template", selection: Binding(
                get: { template?.persistentModelID },
                set: {
                    copyTemplateID = $0
                    // Another template: its own gas-mix starting value.
                    copyTemplateGasChoice = nil
                })) {
                Text("Select a template...").tag(PersistentIdentifier?.none)
                ForEach(liveTemplates) { template in
                    Text(verbatim: template.name).tag(Optional(template.persistentModelID))
                }
            }
            .tint(.orange)

            if let template, let mix = draft.templateGasChoice(for: template) {
                Toggle(isOn: Binding(
                    get: { copiesTemplateGas(draft) },
                    set: {
                        copyTemplateGasChoice = $0
                        // Recorded whatever the mode, for Settings' Last Used.
                        UserPreferences.shared.copyTemplateGasLastChoice = $0
                    })) {
                    // A Label, like the Gas Type row, so the icon and text line up with it.
                    Label {
                        Text("Also copy gas mix (\(mix.displayName))")
                    } icon: {
                        Image(systemName: "bubbles.and.sparkles")
                            .foregroundStyle(.purple)
                    }
                }
                .fullWidthSwitch()
            } else if let template, ApplyTankTemplatesSheet.hasMixNotCopied(template) {
                Text("This template's gas mix is not copied: its percentages are outside the limits of Edit Gas. Edit the template to correct it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                if let template {
                    copyTemplate(template, to: draft)
                }
            } label: {
                // A Label, like the rows around it, so its icon and text line up with them.
                Label {
                    Text("Copy Tank Information")
                } icon: {
                    Image(systemName: "doc.on.doc")
                }
                #if os(macOS)
                // On the label: macOS's list-row button style redraws the label
                // in the default text colour (and dims it while disabled).
                .foregroundStyle(.orange)
                #endif
            }
            .disabled(template == nil)
            .foregroundStyle(.orange)
            .listRowButton()
        } header: {
            Label("Copy from Tank Template", systemImage: "doc.on.doc")
                .foregroundStyle(.orange)
                .font(.caption)
                .fontWeight(.semibold)
                .textCase(nil)
        } footer: {
            if let copied {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: String(format: NSLocalizedString(
                        "%@ applied.", bundle: Bundle.forAppLanguage(), value: "%@ applied.",
                        comment: "Edit Gas: footer after Copy Tank Information copied a tank template into the selected tank; %@ is the template's name"),
                        copied.name))
                    if TankDraft.hasSizeNotCopied(copied, volumeUnit: volumeUnit) {
                        Text("This template's size is not copied: it has no working pressure to convert it to this dive's units.")
                    }
                    if draft.holdsBackWorkingPressure(of: copied, volumeUnit: volumeUnit) {
                        Text("This template's working pressure is not copied without its size: in cubic feet, a tank's size depends on its working pressure.")
                    }
                }
                .font(.caption2)
            }
        }
    }

    /// Whether Copy Tank Information also copies the template's mix: the user's choice, else
    /// as the sheet starts a tank (Settings → Dive Profile → Use the template's gas mix: Off, On
    /// or Last Used; on for a blank new tank, whose Air is only a placeholder).
    private func copiesTemplateGas(_ draft: TankDraft) -> Bool {
        copyTemplateGasChoice ?? draft.templateGasStartsOnUse(preference: UserPreferences.shared.initialCopyTemplateGas)
    }

    /// Copies a template into one tank. The mix follows the switch when it is shown
    /// (`templateGasChoice`); otherwise nothing is to choose (`applyWithoutGasChoice`).
    /// Nothing is stored before Save.
    private func copyTemplate(_ template: TankTemplate, to draft: TankDraft) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        if drafts[index].templateGasChoice(for: template) != nil {
            drafts[index].apply(template: template, volumeUnit: volumeUnit, pressureUnit: pressureUnit,
                                copyGas: copiesTemplateGas(drafts[index]))
        } else {
            drafts[index].applyWithoutGasChoice(template: template, volumeUnit: volumeUnit,
                                                pressureUnit: pressureUnit)
        }
        copiedTemplate = CopiedTemplate(tankID: draft.id, templateID: template.persistentModelID)
        // The copy card's footer now describes the last template change.
        appliedTemplates = nil
        // The tank's mix may now be the template's: the switch starts afresh.
        copyTemplateGasChoice = nil
    }

    /// Takes the selected tank out of the list and edits the one that took its place. A stored
    /// tank is removed, with its readings, only by Save.
    private func removeSelectedTank() {
        guard drafts.count > 1 else { return }
        let index = selectedIndex
        let removed = drafts[index]
        var remaining = drafts
        remaining.remove(at: index)
        // The tank that took the removed one's position, or the last tank when the last was removed.
        selectedID = remaining[Dive.selectionAfterRemovingTank(at: index, remaining: remaining.count)].id
        drafts = remaining
        if !removed.isNew {
            removedIDs.append(removed.id)
        }
        // The tanks no longer are those the footer counted.
        appliedTemplates = nil
    }

    /// The dive is still in the logbook: reading a SwiftData object deleted meanwhile (on
    /// another device, merged while the editor is open) crashes.
    private var diveIsLive: Bool { !dive.isDeleted && dive.modelContext != nil }

    private func save() {
        guard diveIsLive else {
            dismiss()
            return
        }
        let changed = drafts.filter { !$0.isNew && $0.hasChanges }.map(\.resolvedTank)
        let added = drafts.filter(\.isNew).map(\.resolvedTank)
        if dive.applyTankEdits(changed: changed, added: added, removedIDs: removedIDs) {
            // Gas/tank fields do not affect sort order, list grouping, or widget fingerprint.
            // cachedAvailableGasTypes refreshes lazily when the filter sheet opens.
            // If filterGasType is active, rebuildFilteredDives() reads gasType live and
            // correctly includes/excludes this dive without a full rebuild.
            store.commit(dive, affects: .rowFields)
        }
        showsSelectedTankOnGasTab()
        dismiss()
    }

    /// The Gas tab shows the tank last edited, when it is (still) one of the dive's tanks.
    private func showsSelectedTankOnGasTab() {
        guard diveIsLive else { return }
        if let index = dive.tanks.firstIndex(where: { $0.id == selectedID }) {
            selectedTankIndex = index
        }
    }
}

/// Edit Gas's fields for one tank (gas blend, tank, pressure, usage time), edited in its draft.
private struct TankDraftSections: View {
    @Binding var draft: TankDraft
    /// The dive's import units, which its tanks are stored in.
    let volumeUnit: VolumeUnit
    let pressureUnit: PressureUnit

    // The draft's values, under the names the fields use.
    private var workingO2: Int { get { draft.workingO2 } nonmutating set { draft.workingO2 = newValue } }
    private var workingHe: Int { get { draft.workingHe } nonmutating set { draft.workingHe = newValue } }
    private var o2Text: String { get { draft.o2Text } nonmutating set { draft.o2Text = newValue } }
    private var heText: String { get { draft.heText } nonmutating set { draft.heText = newValue } }
    private var workingCylinderSize: Double? { get { draft.workingCylinderSize } nonmutating set { draft.workingCylinderSize = newValue } }
    private var cylinderSizeText: String { get { draft.cylinderSizeText } nonmutating set { draft.cylinderSizeText = newValue } }
    private var workingCylinderMaterial: String { get { draft.workingCylinderMaterial } nonmutating set { draft.workingCylinderMaterial = newValue } }
    private var workingCylinderType: String { get { draft.workingCylinderType } nonmutating set { draft.workingCylinderType = newValue } }
    private var workingStartPressureText: String { get { draft.workingStartPressureText } nonmutating set { draft.workingStartPressureText = newValue } }
    private var workingEndPressureText: String { get { draft.workingEndPressureText } nonmutating set { draft.workingEndPressureText = newValue } }
    private var programmaticCylinderSizeText: String? { get { draft.programmaticCylinderSizeText } nonmutating set { draft.programmaticCylinderSizeText = newValue } }
    private var programmaticWorkingPressureText: String? { get { draft.programmaticWorkingPressureText } nonmutating set { draft.programmaticWorkingPressureText = newValue } }
    private var programmaticUsageStartText: String? { get { draft.programmaticUsageStartText } nonmutating set { draft.programmaticUsageStartText = newValue } }
    private var programmaticUsageEndText: String? { get { draft.programmaticUsageEndText } nonmutating set { draft.programmaticUsageEndText = newValue } }
    private var workingWorkingPressure: Double? { get { draft.workingWorkingPressure } nonmutating set { draft.workingWorkingPressure = newValue } }
    private var workingPressureText: String { get { draft.workingPressureText } nonmutating set { draft.workingPressureText = newValue } }
    private var workingUsageStartTime: Double? { get { draft.workingUsageStartTime } nonmutating set { draft.workingUsageStartTime = newValue } }
    private var usageStartTimeText: String { get { draft.usageStartTimeText } nonmutating set { draft.usageStartTimeText = newValue } }
    private var workingUsageEndTime: Double? { get { draft.workingUsageEndTime } nonmutating set { draft.workingUsageEndTime = newValue } }
    private var usageEndTimeText: String { get { draft.usageEndTimeText } nonmutating set { draft.usageEndTimeText = newValue } }
    private var usageTimeUnit: EditGazView.UsageTimeUnit { draft.usageTimeUnit }

    /// Validation: whether the volume typed looks out of range for the stored unit.
    private var cylinderSizeIsValid: Bool {
        guard let size = workingCylinderSize else { return true } // empty is valid
        switch volumeUnit {
        case .liters:
            // Standard tanks: 0.5 L (pony) to 30 L (double manifold)
            return size >= 0.5 && size <= 30
        case .cubicFeet:
            // US gas capacity: 6 cu ft (pony) to 400 cu ft (double configuration)
            return size >= 6 && size <= 400
        }
    }

    /// Validation: working pressure consistent with stored pressure unit.
    private var workingPressureIsValid: Bool {
        guard let wp = workingWorkingPressure else { return true } // optional
        switch pressureUnit {
        case .bar:  return wp >= 150 && wp <= 350
        case .psi:  return wp >= 2000 && wp <= 5000
        case .pa:   return wp >= 15_000_000 && wp <= 35_000_000
        }
    }

    /// A usage time (stored in seconds) as text in the selected unit.
    private func usageTimeText(_ seconds: Double?) -> String {
        seconds.map { TankDraft.formatDouble(usageTimeUnit.fromSeconds($0)) } ?? ""
    }

    /// True when `text` is the programmatic text just written (the marker is then consumed).
    /// Any other change clears the marker and must be parsed, so what the field shows is always
    /// what is saved.
    private static func skipsProgrammaticText(_ text: String, marker: inout String?) -> Bool {
        // Callers check `marker != nil` first: an inout @State argument is written back even
        // when unchanged, which would cost a state write (and re-render) per keystroke.
        guard let programmatic = marker else { return false }
        marker = nil
        return text == programmatic
    }

    private let materialOptions = ["Steel", "Galvanized Steel", "Aluminium", "Carbon"]
    private let typeOptions     = ["Single tank", "Twinset", "Sidemount", "Pony", "Stage", "Bailout", "Drysuit", "Rebreather", "Diluent", "O2", "Other"]

    /// The mix picker's selection: the fields' mix, nil while they are invalid. Choosing a mix
    /// writes both fields, whose onChange takes it as the working mix (as typing it would), so
    /// an unchanged percentage keeps its stored fraction on save.
    private var gasMixSelection: Binding<StandardGasMix?> {
        Binding(
            get: { StandardGasMix.selection(o2Text: o2Text, heText: heText) },
            set: { mix in
                guard let mix else { return }
                o2Text = GasBlendInput.percentText(mix.o2)
                heText = GasBlendInput.percentText(mix.he)
            }
        )
    }

    /// Minimum O₂ % — 1% supports hypoxic diluents used in CCR diving
    private let o2Min: Int = GasBlendInput.oxygenRange.lowerBound

    private var typedO2: Int? { GasBlendInput.parsedPercent(o2Text) }
    private var typedHe: Int? { GasBlendInput.parsedPercent(heText) }
    private var o2TextIsValid: Bool { typedO2.map(GasBlendInput.oxygenRange.contains) ?? false }
    private var heTextIsValid: Bool { typedHe.map(GasBlendInput.heliumRange.contains) ?? false }
    private var gasBlendIssue: GasBlendInput.Issue? { GasBlendInput.issue(o2Text: o2Text, heText: heText) }

    /// Takes the typed mix as the working mix once it is valid as a whole.
    private func applyTypedMix() {
        guard gasBlendIssue == nil, let o2 = typedO2, let he = typedHe else { return }
        workingO2 = o2
        workingHe = he
    }

    /// The values the steppers count from, and their ranges (see GasBlendInput.stepperRange).
    private var o2StepperBase: Int {
        GasBlendInput.stepperValue(text: o2Text, working: workingO2, range: GasBlendInput.oxygenRange)
    }
    private var heStepperBase: Int {
        GasBlendInput.stepperValue(text: heText, working: workingHe, range: GasBlendInput.heliumRange)
    }
    private var o2StepperRange: ClosedRange<Int> {
        GasBlendInput.stepperRange(value: o2StepperBase, otherValue: heStepperBase, minimum: o2Min)
    }
    private var heStepperRange: ClosedRange<Int> {
        GasBlendInput.stepperRange(value: heStepperBase, otherValue: o2StepperBase, minimum: GasBlendInput.heliumRange.lowerBound)
    }

    /// Stepper bindings: a step rewrites its field, whose onChange takes the mix once valid.
    private var o2StepperValue: Binding<Int> {
        Binding(get: { o2StepperBase }, set: { o2Text = GasBlendInput.percentText($0) })
    }

    private var heStepperValue: Binding<Int> {
        Binding(get: { heStepperBase }, set: { heText = GasBlendInput.percentText($0) })
    }

    /// The whole-number field of one gas, with its "%" sign and clear button.
    /// The digits keep the gas colour: a focused text field does not redraw a colour change
    /// while the user types, so an invalid mix turns the "%" orange instead (with the footer).
    private func percentField(_ title: LocalizedStringKey, accessibilityLabel: Text, text: Binding<String>, isValid: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            formTextField(title, text: text)
                .platformKeyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .frame(width: 44)
                .accessibilityLabel(accessibilityLabel)
                .onChange(of: text.wrappedValue) { applyTypedMix() }
            Text(verbatim: "%")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(isValid ? color : Color.orange)
                .accessibilityHidden(true)
            // Kept in the layout while the field is empty (hidden and inactive), so the
            // "%" and the stepper do not shift when the field is cleared or typed in.
            let isEmpty = text.wrappedValue.isEmpty
            Button {
                text.wrappedValue = ""
            } label: {
                ClearButtonGlyph()
            }
            .buttonStyle(.plain)
            .opacity(isEmpty ? 0 : 1)
            .disabled(isEmpty)
            .accessibilityHidden(isEmpty)
        }
    }

    var body: some View {
        Section {
            // Standard mixes; the name is worked out from the O₂ and He values,
            // so a hand-edited mix shows its own.
            Picker(selection: gasMixSelection) {
                // While the fields hold no valid mix (the footer says why).
                if gasMixSelection.wrappedValue == nil {
                    Text("—").tag(StandardGasMix?.none)
                }
                ForEach(StandardGasMix.pickerChoices(current: gasMixSelection.wrappedValue), id: \.self) { mix in
                    Text(verbatim: mix.displayName).tag(StandardGasMix?.some(mix))
                }
            } label: {
                Label {
                    Text("Gas Type")
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "bubbles.and.sparkles")
                        .foregroundStyle(.purple)
                }
            }
            .tint(.purple)

            // Oxygen
            HStack {
                Label {
                    Text("Oxygen (O₂)")
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "o.circle")
                        .foregroundStyle(.green)
                }
                Spacer()
                percentField("O₂", accessibilityLabel: Text("Oxygen percentage"), text: $draft.o2Text, isValid: o2TextIsValid && gasBlendIssue != .total, color: .green)
                Stepper("", value: o2StepperValue, in: o2StepperRange)
                    .labelsHidden()
            }

            // Helium
            HStack {
                Label {
                    Text("Helium (He)")
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "h.circle")
                        .foregroundStyle(.cyan)
                }
                Spacer()
                percentField("He", accessibilityLabel: Text("Helium percentage"), text: $draft.heText, isValid: heTextIsValid && gasBlendIssue != .total, color: .cyan)
                Stepper("", value: heStepperValue, in: heStepperRange)
                    .labelsHidden()
            }
        } header: {
            Text("Gas blend")
        } footer: {
            switch gasBlendIssue {
            case .oxygenRange:
                Text("Enter a whole O₂ percentage from \(GasBlendInput.displayPercent(1)) to \(GasBlendInput.displayPercent(100)).")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            case .heliumRange:
                Text("Enter a whole He percentage from \(GasBlendInput.displayPercent(0)) to \(GasBlendInput.displayPercent(99)).")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            case .total:
                Text("O₂ and He together cannot exceed \(GasBlendInput.displayPercent(100)).")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            case nil:
                EmptyView()
            }
        }
        Section {
            HStack(spacing: 12) {
                Image(systemName: "cylinder")
                    .foregroundStyle(.blue)
                    .frame(width: 24)
                Text("Volume (\(volumeUnit.symbol))")
                    .foregroundStyle(.primary)
                formTextField("Volume (\(volumeUnit.symbol))", text: $draft.cylinderSizeText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(cylinderSizeIsValid ? Color.primary : Color.orange)
                    .onChange(of: cylinderSizeText) {
                        if programmaticCylinderSizeText != nil, Self.skipsProgrammaticText(cylinderSizeText, marker: &programmaticCylinderSizeText) { return }
                        workingCylinderSize = parseFlexibleDouble(cylinderSizeText)
                    }
                if workingCylinderSize != nil {
                    Button {
                        workingCylinderSize = nil
                        cylinderSizeText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            // Working pressure — essential for gas-capacity (cu ft) → L conversion
            // and therefore for accurate RMV/SAC calculation in PSI/cu ft system
            HStack(spacing: 12) {
                Image(systemName: "gauge.badge.plus")
                    .foregroundStyle(.blue)
                    .frame(width: 24)
                Text("Service pressure (\(pressureUnit.symbol))")
                    .foregroundStyle(.primary)
                    .fixedSize()
                formTextField("Service pressure (\(pressureUnit.symbol))", text: $draft.workingPressureText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(workingPressureIsValid ? Color.primary : Color.orange)
                    .onChange(of: workingPressureText) {
                        if programmaticWorkingPressureText != nil, Self.skipsProgrammaticText(workingPressureText, marker: &programmaticWorkingPressureText) { return }
                        workingWorkingPressure = parseFlexibleDouble(workingPressureText)
                    }
                if workingWorkingPressure != nil {
                    Button {
                        workingWorkingPressure = nil
                        workingPressureText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            Picker("Material", selection: $draft.workingCylinderMaterial) {
                Text("—").tag("")
                ForEach(materialOptions, id: \.self) { opt in Text(verbatim: localizedTankMaterial(opt)).tag(opt) }
            }
            Picker("Format", selection: $draft.workingCylinderType) {
                Text("—").tag("")
                ForEach(typeOptions, id: \.self) { opt in Text(verbatim: localizedTankFormat(opt)).tag(opt) }
            }
        } header: {
            Text("Tank")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if volumeUnit == .cubicFeet {
                    Text("The service pressure is used to convert the gas capacity (ft³) into actual water volume (L) for RMV and SAC calculations. Typical value: 3000 PSI.")
                        .font(.caption2)
                } else {
                    Text("Service pressure is optional in metric (L). It is only required for tanks imported in ft³.")
                        .font(.caption2)
                }
                Text("Volume unit (\(volumeUnit.symbol)) and pressure unit (\(pressureUnit.symbol)) match the original import format and cannot be changed.")
                    .font(.caption2)
            }
        }
        Section {
            HStack(spacing: 12) {
                Image(systemName: "gauge.with.needle")
                    .foregroundStyle(.red)
                    .frame(width: 24)
                Text("Start pressure (\(pressureUnit.symbol))")
                    .foregroundStyle(.primary)
                    .fixedSize()
                // Decimal input: an edited pressure keeps its decimals ('.' or ',').
                formTextField("Start pressure (\(pressureUnit.symbol))", text: $draft.workingStartPressureText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(.primary)
                if !workingStartPressureText.isEmpty {
                    Button {
                        workingStartPressureText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                    .foregroundStyle(.orange)
                    .frame(width: 24)
                Text("End pressure (\(pressureUnit.symbol))")
                    .foregroundStyle(.primary)
                    .fixedSize()
                formTextField("End pressure (\(pressureUnit.symbol))", text: $draft.workingEndPressureText)
                    .platformKeyboardType(.decimalPad)
                    .foregroundStyle(.primary)
                if !workingEndPressureText.isEmpty {
                    Button {
                        workingEndPressureText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Pressure")
        } footer: {
            Text("Pressure unit (\(pressureUnit.symbol)) matches the original import format and cannot be changed.")
                .font(.caption2)
        }
        Section {
            Picker("Unit", selection: $draft.usageTimeUnit) {
                ForEach(EditGazView.UsageTimeUnit.allCases, id: \.self) { unit in
                    Text(LocalizedStringKey(unit.rawValue)).tag(unit)
                }
            }
            .fullWidthSegmentedPicker()
            .onChange(of: usageTimeUnit) {
                // Rewritten from the exact seconds: marked so it is not re-parsed.
                TankDraft.setProgrammaticText(usageTimeText(workingUsageStartTime), into: &usageStartTimeText,
                                    marker: &programmaticUsageStartText)
                TankDraft.setProgrammaticText(usageTimeText(workingUsageEndTime), into: &usageEndTimeText,
                                    marker: &programmaticUsageEndText)
            }

            HStack(spacing: 12) {
                Image(systemName: "play")
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                Text(verbatim: NSLocalizedString("Usage Start", bundle: Bundle.forAppLanguage(), value: "Usage Start", comment: "") + " (\(usageTimeUnit.symbol))")
                    .foregroundStyle(.primary)
                    .fixedSize()
                formTextField("Usage Start", text: $draft.usageStartTimeText)
                    .platformKeyboardType(.decimalPad)
                    .onChange(of: usageStartTimeText) {
                        if programmaticUsageStartText != nil, Self.skipsProgrammaticText(usageStartTimeText, marker: &programmaticUsageStartText) { return }
                        if let parsed = parseFlexibleDouble(usageStartTimeText) {
                            workingUsageStartTime = usageTimeUnit.toSeconds(parsed)
                        } else {
                            workingUsageStartTime = nil
                        }
                    }
                if workingUsageStartTime != nil {
                    Button {
                        workingUsageStartTime = nil
                        usageStartTimeText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "stop")
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                Text(verbatim: NSLocalizedString("Usage End", bundle: Bundle.forAppLanguage(), value: "Usage End", comment: "") + " (\(usageTimeUnit.symbol))")
                    .foregroundStyle(.primary)
                    .fixedSize()
                formTextField("Usage End", text: $draft.usageEndTimeText)
                    .platformKeyboardType(.decimalPad)
                    .onChange(of: usageEndTimeText) {
                        if programmaticUsageEndText != nil, Self.skipsProgrammaticText(usageEndTimeText, marker: &programmaticUsageEndText) { return }
                        if let parsed = parseFlexibleDouble(usageEndTimeText) {
                            workingUsageEndTime = usageTimeUnit.toSeconds(parsed)
                        } else {
                            workingUsageEndTime = nil
                        }
                    }
                if workingUsageEndTime != nil {
                    Button {
                        workingUsageEndTime = nil
                        usageEndTimeText = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Usage Time")
        } footer: {
            Text("Optional. Specify when this tank was used during the dive for more accurate RMV/SAC calculation.")
                .font(.caption2)
        }
    }
}

/// A "+/−" button that toggles the sign of a number typed with the decimal pad, which has no
/// minus key (GPS coordinates, tide height). It also negates the exact value behind the text,
/// so flipping an untouched value keeps its full precision instead of saving its rounded text.
/// iOS only: a Mac keyboard has a minus key.
@ViewBuilder
func signToggleButton(for value: Binding<String>, prefilled: Binding<PrefilledDouble>, color: Color) -> some View {
    #if os(iOS)
    Button {
        let trimmed = value.wrappedValue.trimmingCharacters(in: .whitespaces)
        let exact = prefilled.wrappedValue.resolve(trimmed)
        let newText: String
        // Pre-filled text may start with U+2212 MINUS SIGN (e.g. Norwegian number format).
        if trimmed.hasPrefix("-") || trimmed.hasPrefix("\u{2212}") {
            newText = String(trimmed.dropFirst())
        } else if !trimmed.isEmpty {
            newText = "-" + trimmed
        } else {
            newText = "-"
        }
        prefilled.wrappedValue = PrefilledDouble(value: exact.map { -$0 }, text: newText)
        value.wrappedValue = newText
    } label: {
        Text("+/−")
            .font(.system(.body, design: .rounded, weight: .medium))
            .foregroundStyle(color)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Change Sign"))
    #endif
}
