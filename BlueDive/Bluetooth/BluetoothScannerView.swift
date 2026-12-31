import SwiftUI
import SwiftData
import DiveComputerKit
import os.log

/// Value-type snapshot of the DeviceFingerprint fields read during a BLE scan.
/// Replaces a live @Model reference in @State so that iCloud/SwiftData mutations
/// to the source record mid-scan do not affect the cached values.
struct CachedDeviceFingerprint {
    let serial: String
    let computerName: String
    let family: DeviceFamily?
    let modelID: UInt32
}

/// Value-type snapshot of a DeviceFingerprint used for the reassociation prompt.
/// Keeps display data stable while the SwiftData record may update mid-scan.
struct ReassociationCandidate: Identifiable {
    let id: String
    let serial: String
    let computerName: String
    /// The name the icon is picked from (the catalog model's, as in the known-device list).
    let iconName: String
    let family: DeviceFamily?
    let modelID: UInt32
    let lastSynced: Date
    let diverName: String?
}

// MARK: - Bluetooth Scanner View

struct BluetoothScannerView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Environment(\.locale) var locale
    /// Not `private`: the import path that calls `commitListRebuild()` lives in an extension in
    /// another file (BluetoothScannerView+Import.swift), which `private` would not reach.
    @Environment(DiveStore.self) var store

    // MARK: State

    @Query(sort: \DeviceFingerprint.updatedAt, order: .reverse) var knownDevices: [DeviceFingerprint]
    @Query(filter: #Predicate<Gear> { $0.category == "Computer" }) var gearComputers: [Gear]

    /// Scanning and downloads (DiveComputerKit). `@Observable`: the views refresh on the
    /// properties they read.
    let bleManager = DiveComputerManager.shared
    /// The PIN prompt shown while a Pelagic computer (Aqualung i330R, Apeks DSX) pairs.
    let pairingPrompt = BLEPairingPrompt.shared
    @State var pairingPIN: String = ""
    @State var syncState: BluetoothSyncState = .idle
    /// Mirrors `Self.isTeardownUnsafe(syncState)` out to the presenting view so it can
    /// block swipe-to-dismiss with `.interactiveDismissDisabled(...)`. Kept in sync by the
    /// `.onChange(of: syncState, initial: true)` below — never assigned anywhere else, and only
    /// when the computed value actually changes (see the guard there).
    @Binding var isTeardownUnsafe: Bool
    @State var selectedDevice: DiscoveredDevice?
    @State var downloadedDives: [DiveData] = []
    @State var importProgress: Double = 0
    @State var showingImportConfirmation = false
    @State var importSaveErrorMessage: String? = nil
    /// Weather fetch after the import (see WeatherBatchFetcher).
    @State var weatherFetchStatus: WeatherBatchFetchStatus?
    @State var weatherFetchTask: Task<Void, Never>?
    /// The weather question after a download, asked inline on the completed screen, not in an
    /// alert: it would follow the Import alert while that one is still closing and could be
    /// dropped.
    @State var pendingWeatherFetch: PendingWeatherFetch?
    /// The dives the last import added or updated, listed on the completed screen.
    @State var syncedDives: [SyncedDive] = []
    /// The dive computer of the last import, for the Dive Computer card on the completed screen
    /// (nil: no card). With it, the card's diver (a known diver's row, or a new name typed, which
    /// takes precedence) and what it did once the computer was added to Equipment.
    @State var syncedComputer: SyncedComputer?
    @State var computerDiverName: String = ""
    @State var computerNewDiverName: String = ""
    @State var computerCardResult: ComputerCardResult?
    @State var computerCardError: String?
    /// The completed screen's fetched synced dives and the card's pending dive count, kept
    /// between redraws (typing a diver name redraws the screen) and cleared on any change.
    @State var syncedResultsCache = SyncedResultsCache()
    /// Bumped when the cache is cleared by a change seen after a redraw (`invalidateSyncedResults`),
    /// so the screen redraws and fetches again.
    @State var syncedResultsVersion = 0
    @Environment(\.scenePhase) var scenePhase

    /// Screen stays awake during a sync, and while the weather fetch runs after the import:
    /// an auto-lock would suspend the app, fail the request and stop the run as if offline.
    var preventsScreenLock: Bool {
        syncState.isActive || (weatherFetchStatus?.isRunning ?? false)
    }
    @State var connectedDeviceName: String?
    @State var downloadAllDives: Bool = false
    @AppStorage("filterUnusedTanks") var filterUnusedTanks: Bool = UserPreferences.Defaults.filterUnusedTanks
    /// Tanks of the new dives filled from the tank templates by the last import (sync results).
    @State var templateFilledTankCount: Int = 0
    @AppStorage("syncDeviceClock") var syncDeviceClock: Bool = true
    /// For the Dive Computer card: saving dives for a diver renumbers both divers' dives when
    /// Auto Sequence is on, as Move to Diver does.
    @AppStorage("autoSequenceEnabled") var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled
    /// The app-wide diver filter. Read only as a fallback hint when seeding the import cutoff
    /// for a device whose owning diver cannot be resolved; nothing here writes to it.
    @AppStorage(DiverFilter.storageKey) var selectedDiver: String = ""
    #if os(iOS)
    @State var showLogExporter = false
    @State var logExportDocument: ExportableFileDocument?
    @State var logExportFileName: String = ""
    #endif
    @State var diveCountDuringDownload: Int = 0
    /// The number of dives this download will deliver, when the computer's family reports it
    /// before the first dive (Shearwater, Halcyon Symbios, Cressi Goa, Deepblu Cosmiq; no date
    /// cutoff); nil otherwise.
    @State var expectedDiveCount: Int?
    /// The running download; cancelling it discards everything it downloaded.
    @State var sessionHandle: DeviceSessionHandle?
    /// The newest downloaded dive's fingerprint to store as the device's watermark after
    /// the import (nil when the watermark must not move).
    @State var sessionWatermark: Data?
    @State var isSearching: Bool = false
    @State var cachedTargetFingerprint: CachedDeviceFingerprint?
    @State var pendingDeviceStorageSeed: (uuid: String, name: String, family: DeviceFamily, modelID: UInt32, serial: String)?
    /// The exact `StoredDevice` entries removed by a reassociation prune whose corresponding
    /// connection attempt has not yet been confirmed to reach the right unit. Armed by every
    /// reassociation, which prunes before connecting. Restored when the connection fails or
    /// the device reports another serial than the candidate's, and cleared (without
    /// restoring) once the reported serial matches (or, for a device that reports none, once
    /// the download succeeds).
    @State var pendingReassociationPruneRestore: [StoredDevice]? = nil
    @State var deviceToDelete: DeviceFingerprint?
    /// The known device whose Edit sheet is shown (swipe right or context menu).
    @State var deviceToEdit: KnownDeviceSnapshot?
    @State var showingDeleteConfirmation = false
    /// A backup dive computer was tapped while Sync device clock is off: nothing to do.
    @State var backupWithoutClockSync: String?
    @State var modelOverrides: [String: ComputerModel] = [:]
    /// Identifiers whose override was set only to open a known device found under a new
    /// identifier (the first model with its family and number, not the user's pick); removed with
    /// the pending seed, and never taken as the model the user chose.
    @State var seededOverrideUUIDs: Set<String> = []
    @State var peripheralForModelPicker: DiscoveredDevice?
    @State var showInfo = false
    @State var peripheralPendingReassociation: DiscoveredDevice?
    @State var peripheralForReassociationPicker: DiscoveredDevice?
    @State var reassociationCandidates: [ReassociationCandidate] = []
    @State var showingReassociationAlert = false
    @State var isPartialSync: Bool = false

    // MARK: Import date cutoff

    /// User opted in to an import cutoff for this sync. Per-session only — never persisted.
    /// After the first import the fingerprint watermark handles incremental sync, so a
    /// remembered cutoff would silently drop dives on later syncs.
    @State var importCutoffEnabled: Bool = false
    /// DatePicker binding (non-optional). Seeded by prepareImportCutoffDefault().
    @State var importCutoffDate: Date = Date()
    /// One-shot guard so the newest-dive fetch runs once per sheet session.
    @State var importCutoffDateInitialized: Bool = false
    /// True once the user has picked a cutoff date by hand. The seeding helpers assign
    /// `importCutoffDate` directly, so only the DatePicker's binding below can set this —
    /// which is what lets a re-seed know it would be discarding a deliberate choice.
    @State var importCutoffDateUserEdited: Bool = false
    /// Downloaded dives discarded by the cutoff, for the results UI.
    @State var cutoffFilteredCount: Int = 0
    /// The cutoff actually applied; nil when none was.
    @State var cutoffAppliedDate: Date?
    /// The cutoff the download stopped at (older dives were never transferred); nil when the
    /// download did not reach it.
    @State var cutoffStopDate: Date?

    /// DatePicker binding for the import cutoff. Routing user interaction through this setter
    /// (rather than `$importCutoffDate`) is what distinguishes a hand-picked date from a
    /// programmatic seed, since only interaction goes through a binding.
    var importCutoffDateBinding: Binding<Date> {
        Binding(
            get: { importCutoffDate },
            set: { newValue in
                importCutoffDateUserEdited = true
                importCutoffDate = newValue
            }
        )
    }

    // Logger for debugging
    static let logger = Logger(subsystem: "com.bluedive.app", category: "Bluetooth")

    /// True while a connection, a download or an import is running. Dismissing the sheet then
    /// would discard the download (the session is cancelled on disappear, which is safe) or
    /// interrupt the import, so a swipe or the toolbar Close cannot end it by accident; the
    /// downloading screen has an explicit Cancel button instead.
    ///
    /// Both dismissal routes must be blocked, and both read this one helper so they cannot
    /// drift: the toolbar Close button's `.disabled(...)` (BluetoothScannerView+Views.swift)
    /// and the `isTeardownUnsafe` binding that drives the presenting view's
    /// `.interactiveDismissDisabled(...)`. The switch is exhaustive on purpose — a new
    /// `BluetoothSyncState` case will not compile until it is classified here.
    static func isTeardownUnsafe(_ state: BluetoothSyncState) -> Bool {
        switch state {
        case .connecting, .downloading, .importing:
            return true
        case .idle, .scanning, .completed, .backupComputer, .error:
            return false
        }
    }

    /// De-duplicated by serial, keeping the most recently updated record per serial (the query
    /// above is already sorted updatedAt descending, so the first occurrence for each serial is
    /// that one — the same "most recent wins" rule persistFingerprintRecord and
    /// fingerprintFromDatabase use). Duplicate serials can occur after an iCloud merge;
    /// without this, the known-devices ForEach and the reassociation candidate list would both
    /// produce duplicate Identifiable IDs for one physical device.
    ///
    /// Sentinel and empty serials are exempt and always kept, matching `deleteKnownDevice`,
    /// `fingerprintFromDatabase` and `confirmReassociation`: a value like "0"/"00000000" is
    /// reported by hardware that doesn't expose a real serial, so two *different* physical
    /// computers can share it and must not collapse into one row.
    var dedupedKnownDevices: [DeviceFingerprint] {
        var seen = Set<String>()
        return knownDevices.filter { device in
            guard let key = device.serial.normalizedComputerSerial() else { return true }
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    // Keys are lowercased for case-insensitive lookup (some devices report mixed-case serials); a
    // serial typed in decimal is also keyed by its hexadecimal form (`gearComputerSerialKeys`).
    var diverNameBySerial: [String: String] {
        var map: [String: String] = [:]
        var ambiguous = Set<String>()
        for gear in gearComputers {
            guard let rawSerial = gear.serialNumber else { continue }
            let name = gear.diverName.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            for serial in gearComputerSerialKeys(rawSerial) {
                if ambiguous.contains(serial) { continue }
                if let existing = map[serial], existing != name {
                    ambiguous.insert(serial)
                    map.removeValue(forKey: serial)
                } else {
                    map[serial] = name
                }
            }
        }
        return map
    }

    /// Note appended to the import confirmation alert when the cutoff discarded some of the
    /// downloaded dives. Written as a plain function (not inline in the alert's `message:`
    /// closure) because that closure is `@ViewBuilder`-typed — a top-level if/else *statement*
    /// there is parsed as conditional view content, not plain code, and fails to type-check.
    private func cutoffAlertNote() -> String {
        guard cutoffFilteredCount > 0, let cutoffAppliedDate else { return "" }
        let countText = Double(cutoffFilteredCount).localizedString(decimals: 0)
        let dateText = cutoffAppliedDate.formatted(.dateTime.locale(locale).day().month(.wide).year())
        return "\n\n" + (cutoffFilteredCount == 1
            ? String(format: NSLocalizedString("1 more dive was downloaded but will not be imported — it was recorded before %@.", bundle: .forAppLanguage(), value: "1 more dive was downloaded but will not be imported — it was recorded before %@.", comment: "Note appended to the Bluetooth import confirmation alert when exactly one downloaded dive falls before the user's import cutoff date. %@ is the cutoff date."), dateText)
            : String(format: NSLocalizedString("%1$@ more dives were downloaded but will not be imported — they were recorded before %2$@.", bundle: .forAppLanguage(), value: "%1$@ more dives were downloaded but will not be imported — they were recorded before %2$@.", comment: "Note appended to the Bluetooth import confirmation alert when several downloaded dives fall before the user's import cutoff date. %1$@ is the locale-formatted dive count, %2$@ is the cutoff date."), countText, dateText))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Status header
                syncStatusHeader

                Divider()

                // Main content
                mainContent
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                toolbarContent
            }
            .alert("Import Dives", isPresented: $showingImportConfirmation) {
                Button("Cancel", role: .cancel) {
                    downloadedDives = []
                    selectedDevice = nil
                    connectedDeviceName = nil
                    isPartialSync = false
                    importSaveErrorMessage = nil
                    clearCutoffResults()
                    syncState = .idle
                }
                Button("Import") {
                    importDownloadedDives()
                }
            } message: {
                let base = downloadedDives.count == 1
                    ? NSLocalizedString("Do you want to import 1 dive from your dive computer?", bundle: .forAppLanguage(), comment: "An alert message asking the user to confirm importing exactly one dive from their dive computer.")
                    : String(format: NSLocalizedString("Do you want to import %lld dives from your dive computer?", bundle: .forAppLanguage(), comment: "An alert message asking the user to confirm importing multiple dives from their dive computer."), downloadedDives.count)
                let cutoffNote = cutoffAlertNote()
                let partial = isPartialSync
                    ? "\n\n" + NSLocalizedString("Sync was incomplete — one or more older dives on the device could not be read.", bundle: .forAppLanguage(), value: "Sync was incomplete — one or more older dives on the device could not be read.", comment: "Note appended to the import confirmation alert and shown on the Bluetooth sync results when a BLE sync completed only partially: a protocol error on the dive computer (e.g. a corrupt dive slot) or a timeout after some dives were downloaded.")
                    : ""
                let saveError = importSaveErrorMessage.map {
                    "\n\n" + String(format: NSLocalizedString("Previous save failed:\n%@", bundle: .forAppLanguage(), value: "Previous save failed:\n%@", comment: "Note appended to the import confirmation alert when re-presented after a save failure. %@ is the system error description explaining why the previous import save did not complete."), $0)
                } ?? ""
                Text(verbatim: base + cutoffNote + partial + saveError)
            }
            .onAppear {
                // Don't auto-scan; show known devices first
            }
            .onChange(of: bleManager.discoveredDevices) { _, _ in
                checkForTargetDevice()
            }
            .onDisappear {
                weatherFetchTask?.cancel()
                stopScanning()
                BLEDiagnosticSession.shared.stop()
                cancelDownload()
                isSearching = false
                cachedTargetFingerprint = nil
                clearCutoffResults()
                // Kept alongside clearCutoffResults() for internal consistency — @State already resets fresh on each sheet presentation, so this has no observable effect today, but the two should travel together.
                disarmImportCutoff()
                discardPendingSeed()
                // SwiftUI dismisses the retry alert on disappear but leaves syncState .importing; clear all session state so orphaned dives cannot be silently overwritten.
                if case .importing = syncState {
                    syncState = .idle
                    downloadedDives = []
                    importSaveErrorMessage = nil
                    showingImportConfirmation = false
                    isPartialSync = false
                }
                #if os(iOS)
                UIApplication.shared.isIdleTimerDisabled = false
                Self.logger.debug("Screen lock re-enabled (onDisappear)")
                #endif
            }
            #if os(iOS)
            // iOS suspends a backgrounded app, failing the request in flight: stop the weather
            // run cleanly instead (what was fetched is saved) rather than report "no connection".
            .onChange(of: scenePhase) { _, phase in
                if phase == .background, weatherFetchStatus?.isRunning == true {
                    weatherFetchTask?.cancel()
                }
            }
            // A Bool, so the handler runs only on a real change, not on every download-progress tick.
            .onChange(of: preventsScreenLock) { _, shouldPreventLock in
                guard UIApplication.shared.isIdleTimerDisabled != shouldPreventLock else { return }
                UIApplication.shared.isIdleTimerDisabled = shouldPreventLock
                Self.logger.debug("Screen lock \(shouldPreventLock ? "disabled" : "re-enabled") (syncState: \(String(describing: syncState)))")
            }
            #endif
            // Not inside the #if os(iOS) gate above: dismiss-safety applies on every platform
            // this view ships on, unlike the idle-timer handling.
            // Write-guarded: `.downloading(current:total:)` is reassigned on every
            // libdivecomputer progress callback (many times per second), and every one of those
            // maps to the same Bool. Writing the binding unconditionally would invalidate the
            // presenting ContentView (the dive list) on a hot path.
            .onChange(of: syncState, initial: true) { _, newState in
                let newValue = Self.isTeardownUnsafe(newState)
                if isTeardownUnsafe != newValue {
                    isTeardownUnsafe = newValue
                }
            }
            .alert("Backup Dive Computer", isPresented: Binding(
                get: { backupWithoutClockSync != nil },
                set: { if !$0 { backupWithoutClockSync = nil } }
            )) {
                Button("OK", role: .cancel) { backupWithoutClockSync = nil }
            } message: {
                if let name = backupWithoutClockSync {
                    Text("\(name) is a backup dive computer: its dives are never downloaded. Turn on Sync device clock to set its clock.")
                }
            }
            .alert("Delete Dive Computer", isPresented: $showingDeleteConfirmation) {
                Button("Cancel", role: .cancel) {
                    deviceToDelete = nil
                }
                Button("Delete", role: .destructive) {
                    if let device = deviceToDelete {
                        deleteKnownDevice(device)
                    }
                    deviceToDelete = nil
                }
            } message: {
                if let device = deviceToDelete {
                    Text("Remove \(device.computerName) (\(DiveComputerSerial.displayText(device.serial, family: device.family))) from known devices? The next sync will re-download all dives from this computer.")
                }
            }
            .alert("Update Bluetooth Pairing?", isPresented: $showingReassociationAlert) {
                Button("Connect") {
                    DiveComputerLog.shared.log("[Reassociation] Alert: Connect", level: .info)
                    if let peripheral = peripheralPendingReassociation,
                       let candidate = reassociationCandidates.first {
                        confirmReassociation(peripheral, candidate: candidate)
                    }
                    clearReassociationState()
                }
                Button("Connect as New Device") {
                    DiveComputerLog.shared.log("[Reassociation] Alert: Connect as New Device", level: .info)
                    if let peripheral = peripheralPendingReassociation {
                        // Pairing as a new device still means a full-history download, and the
                        // matched candidate is the best available clue to who owns the hardware,
                        // so anchor the cutoff on that diver. Read from the same
                        // `reassociationCandidates.first` the alert's message and Connect button
                        // use; must run before clearReassociationState() empties the array.
                        prepareImportCutoffDefault(forDiver: reassociationCandidates.first?.diverName)
                        connectToDevice(peripheral)
                    }
                    clearReassociationState()
                }
                Button("Cancel", role: .cancel) {
                    DiveComputerLog.shared.log("[Reassociation] Alert: Cancel", level: .info)
                    clearReassociationState()
                }
            } message: {
                if let candidate = reassociationCandidates.first {
                    if let diverName = candidate.diverName {
                        Text(verbatim: String(format: NSLocalizedString(
                            "This looks like %1$@\u{2019}s %2$@, last synced %3$@. Connect and update the Bluetooth pairing?",
                            bundle: Bundle.forAppLanguage(),
                            comment: "Reassociation alert message when a scanned device matches a known dive computer with a diver name. %1$@ = diver name, %2$@ = computer name, %3$@ = last sync date."),
                            diverName, candidate.computerName,
                            candidate.lastSynced.formatted(.dateTime.locale(locale).day().month(.wide).year())))
                    } else {
                        Text(verbatim: String(format: NSLocalizedString(
                            "This looks like your %1$@ (serial \u{2026}%2$@), last synced %3$@. Connect and update the Bluetooth pairing?",
                            bundle: Bundle.forAppLanguage(),
                            comment: "Reassociation alert message when a scanned device matches a known dive computer without a diver name. %1$@ = computer name, %2$@ = last 4 chars of serial, %3$@ = last sync date."),
                            candidate.computerName,
                            String(DiveComputerSerial.displayText(candidate.serial, family: candidate.family).suffix(4)),
                            candidate.lastSynced.formatted(.dateTime.locale(locale).day().month(.wide).year())))
                    }
                }
            }
            .sheet(item: $peripheralForReassociationPicker, onDismiss: clearReassociationState) { peripheral in
                DeviceReassociationPickerSheet(
                    candidates: reassociationCandidates,
                    onSelect: { selected in
                        if let candidate = selected {
                            confirmReassociation(peripheral, candidate: candidate)
                        } else {
                            // Multiple candidates matched this peripheral by name/model, so there's no
                            // single owning device to anchor to the way confirmReassociation does — but
                            // if every candidate happens to share the same diver, that's still a safe,
                            // better-than-generic anchor. If they disagree (or none have a diver), fall
                            // through to the generic seed via nil.
                            let candidateDiverNames = Set(reassociationCandidates.compactMap { $0.diverName })
                            prepareImportCutoffDefault(forDiver: candidateDiverNames.count == 1 ? candidateDiverNames.first : nil)
                            connectToDevice(peripheral)
                        }
                    }
                )
                .standardSheetPresentation()
            }
            .sheet(isPresented: $showInfo) {
                infoSheet
                    .standardSheetPresentation()
            }
            // Only the buttons answer: SwiftUI may dismiss the alert before it runs the Pair
            // action, so answering on dismissal could cancel a pairing the user confirmed.
            // A download cancelled with the prompt open answers it (cancelDownload).
            .alert("Pair Dive Computer", isPresented: Binding(
                get: { pairingPrompt.pendingDeviceName != nil },
                set: { _ in }
            )) {
                TextField("PIN Code", text: $pairingPIN)
                    .platformKeyboardType(.numberPad)
                Button("Cancel", role: .cancel) {
                    pairingPIN = ""
                    pairingPrompt.answer(nil)
                }
                Button("Pair") {
                    let pin = pairingPIN
                    pairingPIN = ""
                    pairingPrompt.answer(pin)
                }
            } message: {
                Text(verbatim: String(format: NSLocalizedString("Enter the 6-digit PIN code shown on %@.", bundle: Bundle.forAppLanguage(), value: "Enter the 6-digit PIN code shown on %@.", comment: "Message of the Bluetooth pairing prompt for Aqualung i330R / Apeks DSX dive computers. %@ is the dive computer name."), pairingPrompt.pendingDeviceName ?? ""))
            }
        }
        // ⚠️ Temporary — remove after testing delete feature - Add Dummy Dive computer to database
        // #if DEBUG
        // .onAppear {
        //     let testDevices: [(String, String)] = [
        //         ("TEST-001", "Shearwater Perdix 2"),
        //         ("TEST-002", "Suunto D5"),
        //         ("TEST-003", "Garmin Descent Mk3i")
        //     ]
        //     for (serial, name) in testDevices {
        //         let s = serial
        //         let predicate = #Predicate<DeviceFingerprint> { $0.serial == s }
        //         let existing = (try? modelContext.fetch(FetchDescriptor(predicate: predicate))) ?? []
        //         if existing.isEmpty {
        //             modelContext.insert(DeviceFingerprint(serial: serial, computerName: name, fingerprintData: Data()))
        //         }
        //     }
        //     try? modelContext.save()
        // }
        // #endif
        #if os(macOS)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}

// MARK: - Preview

#Preview {
    BluetoothScannerView(isTeardownUnsafe: .constant(false))
        .modelContainer(for: Dive.self, inMemory: true)
        .environment(DiveStore())
}
