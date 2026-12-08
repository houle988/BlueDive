import SwiftUI
import DiveComputerKit

// MARK: - Device Icon View

struct DiveComputerIconView: View {
    let name: String?
    let isSelected: Bool

    var body: some View {
        if let assetName = Self.assetName(forName: name) {
            Image(assetName)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle()
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1))
                    .frame(width: 44, height: 44)
                Image(systemName: Self.fallbackIcon(forName: name))
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Asset resolution

    private static func assetName(forName name: String?) -> String? {
        guard let name = name else { return nil }
        // Exact model name → per-model asset (used when model is known/resolved). Not every
        // supported model has artwork: without it, fall through to the brand-level icon below
        // (a missing asset name would draw an empty circle).
        if DeviceCatalog.supportedModels.contains(where: { $0.name == name }) {
            let modelAsset = modelLevelAssetName(name)
            if PlatformImage(named: modelAsset) != nil {
                return modelAsset
            }
        }
        // BLE advertisement name → brand-level fallback
        // Order matters: "oceanic" must precede "oceans"; "deepblu" must precede any future "deep" prefix.
        let lowercased = name.lowercased()
        if lowercased.contains("shearwater")                                         { return "DeviceIcon_Shearwater" }
        if lowercased.contains("suunto")                                             { return "DeviceIcon_Suunto" }
        if lowercased.contains("scubapro")                                           { return "DeviceIcon_Scubapro" }
        if lowercased.contains("mares")                                              { return "DeviceIcon_Mares" }
        if lowercased.contains("oceanic")                                            { return "DeviceIcon_Oceanic" }
        if lowercased.contains("aqualung")                                           { return "DeviceIcon_Aqualung" }
        if lowercased.contains("sherwood")                                           { return "DeviceIcon_Sherwood" }
        if lowercased.contains("heinrichs") || lowercased.contains("weikamp") || lowercased.contains("ostc") {
            return "DeviceIcon_HeinrichsWeikamp"
        }
        if lowercased.contains("cressi")                                             { return "DeviceIcon_Cressi" }
        if lowercased.contains("divesoft")                                           { return "DeviceIcon_Divesoft" }
        if lowercased.contains("deep six")                                           { return "DeviceIcon_DeepSix" }
        if lowercased.contains("deepblu")                                            { return "DeviceIcon_Deepblu" }
        if lowercased.contains("mclean")                                             { return "DeviceIcon_McLean" }
        if lowercased.contains("oceans")                                             { return "DeviceIcon_Oceans" }
        if lowercased.contains("seac")                                               { return "DeviceIcon_Seac" }
        if lowercased.contains("halcyon")                                            { return "DeviceIcon_Halcyon" }
        if lowercased.contains("ratio")                                              { return "DeviceIcon_Ratio" }
        if lowercased.contains("divesystem") || lowercased.contains("idive")        { return "DeviceIcon_DiveSystem" }
        if lowercased.contains("apeks")                                              { return "DeviceIcon_Apeks" }
        return nil
    }

    // Converts an exact model name to its asset catalog name.
    // "Heinrichs Weikamp OSTC 2" → "DeviceIcon_HeinrichsWeikamp_OSTC_2"
    // "Deepblu Cosmiq+"          → "DeviceIcon_Deepblu_Cosmiq"
    private static func modelLevelAssetName(_ name: String) -> String {
        let sanitized = name
            .replacingOccurrences(of: "Heinrichs Weikamp", with: "HeinrichsWeikamp")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
        return "DeviceIcon_\(sanitized)"
    }

    private static func fallbackIcon(forName name: String?) -> String {
        let lowercased = name?.lowercased() ?? ""
        if lowercased.contains("garmin") { return "applewatch.watchface" }
        return "gauge.with.dots.needle.bottom.50percent"
    }
}

// MARK: - Device Row

struct DeviceRow: View {
    let peripheral: DiscoveredDevice
    let isSelected: Bool
    let isConnecting: Bool
    let modelOverride: ComputerModel?
    let onTap: () -> Void
    let onChangeModel: () -> Void

    var body: some View {
        let stored = DeviceStorage.shared.getStoredDevice(uuid: peripheral.identifier.uuidString)
        HStack(spacing: 12) {
            // Device icon
            DiveComputerIconView(name: effectiveModelName(stored: stored), isSelected: isSelected)

            // Device information
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(deviceDisplayName(stored: stored))
                        .font(.headline)
                        .foregroundStyle(.primary)

                    if modelOverride != nil {
                        Text(autoDetectedName)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    if let serial = stored?.serial {
                        Text(verbatim: String(format: NSLocalizedString("Serial: %@", bundle: Bundle.forAppLanguage(), comment: "A subheading displaying the serial number of a device. The argument is the serial number of the device."), DiveComputerSerial.displayText(serial, family: stored?.family)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(peripheral.identifier.uuidString.prefix(8) + "...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            // Change model button
            Button(action: onChangeModel) {
                Image(systemName: modelOverride != nil ? "pencil.circle.fill" : "info.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(modelOverride != nil ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Change Model for %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that changes the detected computer model for a specific paired device, naming the device"), deviceDisplayName(stored: stored))))

            // Connection indicator
            if isConnecting {
                ProgressView()
                    .controlSize(.small)
            } else if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            Button {
                onChangeModel()
            } label: {
                Label("Change Model", systemImage: "pencil")
            }
        }
    }

    private func deviceDisplayName(stored: StoredDevice?) -> String {
        if let override = modelOverride {
            return override.name
        }
        if let stored = stored,
           let modelInfo = DeviceCatalog.supportedModels.first(where: { $0.modelID == stored.model && $0.family == stored.family }) {
            return modelInfo.name
        }
        guard let name = peripheral.name else {
            return "Unknown Device"
        }
        return DeviceCatalog.displayName(forAdvertisedName: name)
    }

    private var autoDetectedName: String {
        let detected = DeviceCatalog.displayName(forAdvertisedName: peripheral.name ?? "Unknown")
        return "Detected: \(detected)"
    }

    // Resolves the best model name for icon selection: override > stored model > resolved BLE display name
    private func effectiveModelName(stored: StoredDevice?) -> String? {
        if let override = modelOverride { return override.name }
        if let stored = stored,
           let modelInfo = DeviceCatalog.supportedModels.first(where: { $0.modelID == stored.model && $0.family == stored.family }) {
            return modelInfo.name
        }
        guard let name = peripheral.name else { return nil }
        return DeviceCatalog.displayName(forAdvertisedName: name)
    }
}

// MARK: - Known Device Row

struct KnownDeviceRow: View {
    let computerName: String
    /// The name the icon is picked from (the catalog model's, so it follows family + model).
    var iconName: String? = nil
    let serial: String
    /// The computer's family, to show its serial as the computer does (`DiveComputerSerial`).
    let family: DeviceFamily?
    let lastSynced: Date
    let diverName: String?
    /// A backup dive computer: a sync only sets its clock.
    var isBackup: Bool = false
    let onTap: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                DiveComputerIconView(name: iconName ?? computerName, isSelected: true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(computerName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if isBackup {
                            // Its own key: the catalog's "Backup" is a data backup.
                            Text(verbatim: NSLocalizedString("Backup (dive computer badge)", bundle: .forAppLanguage(), value: "Backup", comment: "Badge on a known dive computer marked as a backup dive computer (a second computer recording the same dives): its dives are never downloaded."))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.15)))
                        }
                    }

                    if let name = diverName {
                        // Not a Label: in a List/Form row iOS gives a Label's icon a fixed-width
                        // column, which leaves a wide gap before the name.
                        HStack(spacing: 4) {
                            Image(systemName: "person.fill")
                                .accessibilityHidden(true)
                            Text(name)
                        }
                        .font(.caption)
                        .foregroundStyle(.teal)
                    }

                    Text(verbatim: String(format: NSLocalizedString("Serial: %@", bundle: Bundle.forAppLanguage(), comment: "A subheading displaying the serial number of a device. The argument is the serial number of the device."), DiveComputerSerial.displayText(serial, family: family)))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("Last synced \(lastSynced, format: .relative(presentation: .named).locale(locale))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Dive Computer Report Footer

/// The last section of the Known Devices and Search screens: a footer-only section inviting
/// the user to report whether their dive computer works, linking to the website's supported
/// computers page (the list, and its "report" section) and the wiki table it reads. Each
/// translation links to the website page in its own language (/fr/computers, /de/computers…),
/// so the page matches the in-app language rather than the browser's.
struct DiveComputerReportFooter: View {
    var body: some View {
        Section {
        } footer: {
            Text("Does your dive computer work with BlueDive — or not? See the [supported dive computers](https://www.bluedive.app/en/computers) and [report your result](https://www.bluedive.app/en/computers#report) to help other divers. The list is also on the [wiki](https://github.com/houle988/BlueDive/wiki/Supported-Dive-Computers).")
        }
    }
}

// MARK: - Device Reassociation Picker Sheet

struct DeviceReassociationPickerSheet: View {
    let candidates: [ReassociationCandidate]
    let onSelect: (ReassociationCandidate?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(candidates) { candidate in
                        Button {
                            onSelect(candidate)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                DiveComputerIconView(name: candidate.iconName, isSelected: false)
                                VStack(alignment: .leading, spacing: 3) {
                                    if let name = candidate.diverName {
                                        // Not a Label, for the same reason as in KnownDeviceRow.
                                        HStack(spacing: 4) {
                                            Image(systemName: "person.fill")
                                                .accessibilityHidden(true)
                                            Text(name)
                                        }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        Text(candidate.computerName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text(candidate.computerName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(verbatim: String(format: NSLocalizedString("Serial: %@", bundle: Bundle.forAppLanguage(), comment: "A subheading displaying the serial number of a device. The argument is the serial number of the device."), DiveComputerSerial.displayText(candidate.serial, family: candidate.family)))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(candidate.lastSynced, format: .dateTime.day().month(.wide).year().locale(locale))
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                        .listRowButton()
                    }
                } header: {
                    Text("Known Dive Computers")
                } footer: {
                    Text("Select the computer you're connecting, or choose to add it as a new device.")
                }

                Section {
                    Button {
                        onSelect(nil)
                        dismiss()
                    } label: {
                        Text("Connect as New Device")
                            .accentLabelOnMac()
                    }
                    .listRowButton()
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Which device is this?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Model Picker Sheet

struct ModelPickerSheet: View {
    let detectedName: String
    let currentOverride: ComputerModel?
    /// false in Edit Dive Computer: with no device in range there is nothing to auto-detect
    /// from, so only the catalog models are offered.
    var showsAutoDetect: Bool = true
    let onSelect: (ComputerModel?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var groupedModels: [(brand: String, models: [ComputerModel])] {
        let models = DeviceCatalog.supportedModels.filter { model in
            searchText.isEmpty || model.name.localizedCaseInsensitiveContains(searchText)
        }

        let grouped = Dictionary(grouping: models) { model -> String in
            // Extract brand from model name (first word, or first two for "Deep Six", "Heinrichs Weikamp")
            let parts = model.name.split(separator: " ")
            if parts.count >= 2 {
                let twoWord = "\(parts[0]) \(parts[1])"
                if ["Deep Six", "Heinrichs Weikamp"].contains(twoWord) {
                    return twoWord
                }
            }
            return String(parts.first ?? "Other")
        }

        return grouped
            .sorted { $0.key < $1.key }
            .map { (brand: $0.key, models: $0.value.sorted { $0.name < $1.name }) }
    }

    var body: some View {
        NavigationStack {
            groupedList {
                if showsAutoDetect {
                    Section {
                        Button {
                            onSelect(nil)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Auto-detect")
                                        .foregroundStyle(.primary)
                                    Text(detectedName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if currentOverride == nil {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityAddTraits(currentOverride == nil ? .isSelected : [])
                        .foregroundStyle(.primary)
                        .listRowButton()
                    } header: {
                        Text("Detected Model")
                    } footer: {
                        Text("If the detected model is incorrect, select the correct one below.")
                    }
                }

                ForEach(groupedModels, id: \.brand) { group in
                    Section(group.brand) {
                        ForEach(group.models) { model in
                            Button {
                                onSelect(model)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(model.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    // Compare by name, not by ==: ComputerModel equality is (family, modelID)
                                    // only, so sibling models sharing an ID (e.g. the Mares Puck 0x35 group)
                                    // would all show a checkmark. Names are unique in supportedModels.
                                    if currentOverride?.name == model.name {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .accessibilityAddTraits(currentOverride?.name == model.name ? .isSelected : [])
                            .foregroundStyle(.primary)
                            .listRowButton()
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search models")
            .navigationTitle("Select Model")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Synced Dive Row

/// One dive added or updated by a Bluetooth import, on the sync results screen.
struct SyncedDiveRow: View {
    let dive: Dive
    let isNew: Bool

    @Environment(\.locale) private var locale
    private let prefs = UserPreferences.shared

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let number = dive.diveNumber {
                        // Same form as the dive list, with the region's grouping separator.
                        Text(verbatim: "#" + Double(number).localizedString(decimals: 0))
                            .font(.headline)
                            .foregroundStyle(.cyan)
                    }
                    Text(verbatim: dive.timestamp.formatted(.dateTime.day().month().year().hour().minute().locale(locale).inTimeZone(dive.importTimeZone)))
                        .font(.headline)
                }

                let site = dive.siteName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !site.isEmpty {
                    Text(verbatim: site)
                        .font(.subheadline)
                        .lineLimit(1)
                }

                Text(verbatim: dive.displayMaxDepth.localizedString(decimals: 1) + prefs.depthUnit.symbol + " · " + dive.formattedDuration)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            badge
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var badge: some View {
        // Own keys: the badge agrees with "dive" (fr-CA "Nouvelle", "Mise à jour").
        if isNew {
            badgeLabel(NSLocalizedString("New (synced dive)", bundle: .forAppLanguage(), value: "New", comment: "Badge on a dive the Bluetooth sync just added to the logbook."), color: .green)
        } else {
            badgeLabel(NSLocalizedString("Updated (synced dive)", bundle: .forAppLanguage(), value: "Updated", comment: "Badge on an existing dive the Bluetooth sync just refreshed with the dive computer's data (Download All Dives)."), color: .blue)
        }
    }

    private func badgeLabel(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
    }
}
