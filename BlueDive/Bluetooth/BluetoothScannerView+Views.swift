import SwiftUI
import SwiftData
import DiveComputerKit
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Views

extension BluetoothScannerView {

    // MARK: - Sync Status Header

    @ViewBuilder
    var syncStatusHeader: some View {
        VStack(spacing: 8) {
            // Status text, with the state's icon inline before the title (in the state's
            // colour and animated while a step is in progress) instead of a large circle,
            // so the header takes less height.
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    syncStatusSymbol
                        .font(.headline)
                        .imageScale(.large)
                        .accessibilityHidden(true)

                    Text(syncStateTitle)
                        .font(.headline)
                }

                Text(syncStateSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Progress bar
            if case .downloading(let current, let total) = syncState {
                VStack(spacing: 4) {
                    if total > 0 {
                        ProgressView(value: Double(current), total: Double(total))
                            .progressViewStyle(.linear)
                            .frame(maxWidth: 200)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }

                    // No caption before the first dive is read: the title already says
                    // "Downloading...".
                    if diveCountDuringDownload > 1 {
                        // One below the subtitle's number (the dives received), except once the
                        // last dive the computer announced has arrived, so the caption ends on
                        // "20/20" rather than "19/20".
                        let lastDiveReceived = expectedDiveCount.map { diveCountDuringDownload >= $0 } ?? false
                        let downloadedCount = lastDiveReceived ? diveCountDuringDownload : diveCountDuringDownload - 1
                        Text(verbatim: downloadCountCaption(downloadedCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text(verbatim: downloadCountAccessibilityLabel(downloadedCount)))
                    }
                }
            } else if case .importing = syncState {
                ProgressView(value: importProgress, total: 1.0)
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 200)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    /// The caption under the download bar: the dives downloaded, out of the dives to download
    /// when the computer reported that number (`expectedDiveCount`), else the count alone.
    private func downloadCountCaption(_ downloadedCount: Int) -> String {
        if let expectedDiveCount, expectedDiveCount >= downloadedCount {
            return String(format: NSLocalizedString("%@/%@ dives downloaded", bundle: Bundle.forAppLanguage(), value: "%@/%@ dives downloaded", comment: "Caption under the Bluetooth download bar. The first %@ is the locale-formatted number of dives downloaded so far, the second the locale-formatted number of dives this download will deliver."),
                          Double(downloadedCount).localizedString(decimals: 0),
                          Double(expectedDiveCount).localizedString(decimals: 0))
        }
        return downloadedCount == 1
            ? NSLocalizedString("1 dive downloaded", bundle: Bundle.forAppLanguage(), comment: "A text label displayed when exactly one dive has been downloaded.")
            : String(format: NSLocalizedString("%@ dives downloaded", bundle: Bundle.forAppLanguage(), value: "%@ dives downloaded", comment: "A text label displaying the number of dives that have been successfully downloaded. %@ is the locale-formatted number of dives (2 or more)."), Double(downloadedCount).localizedString(decimals: 0))
    }

    /// What VoiceOver reads for the caption: "66 of 84 dives downloaded" rather than the
    /// slash of the visible "66/84".
    private func downloadCountAccessibilityLabel(_ downloadedCount: Int) -> String {
        if let expectedDiveCount, expectedDiveCount >= downloadedCount {
            return String(format: NSLocalizedString("%@ of %@ dives downloaded", bundle: Bundle.forAppLanguage(), value: "%@ of %@ dives downloaded", comment: "VoiceOver label of the caption under the Bluetooth download bar. The first %@ is the locale-formatted number of dives downloaded so far, the second the locale-formatted number of dives this download will deliver."),
                          Double(downloadedCount).localizedString(decimals: 0),
                          Double(expectedDiveCount).localizedString(decimals: 0))
        }
        return downloadCountCaption(downloadedCount)
    }

    /// The state's icon shown before the header title.
    @ViewBuilder
    private var syncStatusSymbol: some View {
        switch syncState {
        case .scanning:
            Image(systemName: "antenna.radiowaves.left.and.right")
                .foregroundStyle(syncStateColor)
                .symbolEffect(.variableColor.iterative.reversing)
        case .connecting:
            Image(systemName: "link")
                .foregroundStyle(syncStateColor)
                .symbolEffect(.pulse)
        case .downloading:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(syncStateColor)
                .symbolEffect(.bounce.byLayer)
        case .importing:
            Image(systemName: "square.and.arrow.down")
                .foregroundStyle(syncStateColor)
                .symbolEffect(.bounce)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .backupComputer(_, let clock):
            Image(systemName: clock == .synced ? "clock.badge.checkmark" : "clock.badge.exclamationmark")
                .foregroundStyle(syncStateColor)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .idle:
            Image(systemName: "antenna.radiowaves.left.and.right.circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Main Content

    @ViewBuilder
    var mainContent: some View {
        switch syncState {
        case .completed(let imported, let merged, let skipped):
            completedView(imported: imported, merged: merged, skipped: skipped)
        case .backupComputer(_, let clock):
            backupComputerView(clock: clock)
        case .error(let message):
            errorView(message: message)
        case .idle where !isSearching:
            knownDevicesView
        case .scanning, .idle:
            deviceListView
        case .connecting, .downloading, .importing:
            Spacer()
        }
    }

    // MARK: - Known Devices View

    @ViewBuilder
    private var knownDevicesView: some View {
        let diverNames = diverNameBySerial
        Form {
            if !knownDevices.isEmpty {
                Section {
                    // Identified by persistentModelID, not serial: sentinel/empty serials are
                    // deliberately exempt from dedupedKnownDevices' de-duplication, so two
                    // different physical computers can both report e.g. "0" and would otherwise
                    // produce two rows sharing one SwiftUI id (undefined list diffing — a swipe
                    // or tap could land on the wrong row).
                    ForEach(dedupedKnownDevices, id: \.persistentModelID) { device in
                        KnownDeviceRow(
                            computerName: device.computerName,
                            iconName: device.iconName,
                            serial: device.serial,
                            family: device.family,
                            lastSynced: device.updatedAt,
                            diverName: diverNames[device.serial.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()],
                            isBackup: device.isEffectiveBackup,
                            onTap: { connectToKnownDevice(device) }
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                deviceToEdit = KnownDeviceSnapshot(device)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deviceToDelete = device
                                showingDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            // Explicit swipe buttons are coloured by the ambient tint on both
                            // platforms; without this the root .tint(.cyan) turns Delete cyan.
                            .tint(.red)
                        }
                        .contextMenu {
                            Button {
                                deviceToEdit = KnownDeviceSnapshot(device)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deviceToDelete = device
                                showingDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Known Dive Computers")
                } footer: {
                    Text("Tap a device to scan and connect automatically.")
                }
            }

            Section {
                Toggle("Download All Dives", isOn: $downloadAllDives)
                    .fullWidthSwitch()
            } footer: {
                Text("Re-downloads all dives and merges matched ones. Tap ⓘ at the top right for details.")
            }

            // The date cutoff is only offered alongside Download All Dives — the one known-device
            // case that re-downloads the whole history. A normal incremental sync is already
            // limited by the fingerprint watermark, so a cutoff would have nothing to do.
            if downloadAllDives {
                Section {
                    Toggle("Limit Import by Date", isOn: $importCutoffEnabled.animation(.easeInOut(duration: 0.2)))
                        .fullWidthSwitch()

                    if importCutoffEnabled {
                        DatePicker(
                            "Import Dives On or After",
                            selection: importCutoffDateBinding,
                            in: ...Date(),
                            displayedComponents: .date
                        )
                        .adaptiveDatePickerStyle()
                    }
                } footer: {
                    Text("The sync stops at the first dive recorded before this date — older dives are not downloaded, so they are neither re-imported nor updated. Applies to this sync only.")
                }
            }

            Section {
                Toggle("Sync device clock", isOn: $syncDeviceClock)
                    .fullWidthSwitch()
            } footer: {
                Text("Automatically set the dive computer's clock to your device's current time and time zone after each sync.")
            }

            Section {
                Button {
                    downloadAllDives = false
                    // Disarmed here explicitly rather than relying on the onChange below: tapping
                    // this button flips mainContent over to deviceListView in the same update, so
                    // SwiftUI tears this view down before an onChange on downloadAllDives would be
                    // delivered, and an armed cutoff would otherwise survive into the search flow
                    // unseen. Unconditional is correct — this screen's cutoff Section only exists
                    // while downloadAllDives is true, so either it was already false (the Section
                    // was never visible, nothing could have been armed from here) or it is true and
                    // about to become false, which is exactly the case needing the disarm.
                    disarmImportCutoff()
                    isSearching = true
                    startScanning()
                } label: {
                    Label(
                        "Search for Devices",
                        systemImage: "antenna.radiowaves.left.and.right"
                    )
                    .accentLabelOnMac()
                }
                .listRowButton()
            } footer: {
                if knownDevices.isEmpty {
                    Text("No previously synced dive computers found. Tap to search for nearby Bluetooth devices.")
                } else {
                    Text("Search for new or previously unpaired dive computers.")
                }
            }

            DiveComputerReportFooter()
        }
        .formStyle(.grouped)
        .onAppear {
            prepareImportCutoffDefault()
        }
        .sheet(item: $deviceToEdit) { device in
            EditKnownDeviceSheet(device: device)
                .standardSheetPresentation()
        }
        // The cutoff section only exists while Download All Dives is on, so turning that off has
        // to disarm the cutoff too — otherwise an invisible importCutoffEnabled would still apply
        // to a later sync the user never armed it for. This observer covers only the *manual*
        // toggle-off, where this view stays on screen to receive the change; the "Search for
        // Devices" button above does its own explicit disarm because it navigates away in the same
        // update and this handler cannot be relied on to fire for it. It deliberately does not live
        // in connectToKnownDevice: that function's scan-fallback path leaves downloadAllDives
        // untouched precisely so a cutoff already armed for the in-flight known-device sync
        // survives the switch to the scanning screen.
        .onChange(of: downloadAllDives) { _, isOn in
            if !isOn { disarmImportCutoff() }
        }
    }

    // MARK: - Device List View

    @ViewBuilder
    private var deviceListView: some View {
        // The Form is the outer structure in BOTH the empty and populated states, and the
        // "searching, nothing found yet" ContentUnavailableView lives INSIDE the devices Section
        // rather than replacing the whole Form. An earlier version swapped the entire Form out
        // while the peripheral list was empty, which also took the cutoff Section with it — so a
        // user who armed "Limit Import by Date" and then cancelled the import confirmation while
        // still scanning had no way to disarm it again until a device happened to be discovered.
        Form {
            Section {
                if bleManager.discoveredDevices.isEmpty {
                    // Only the hint: the status header above already shows the search state
                    // (and says "Ready" once a scan has stopped, which a "Searching..." title
                    // here would contradict).
                    Text("Make sure your dive computer is turned on and in Bluetooth transfer mode.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                } else {
                    ForEach(bleManager.discoveredDevices, id: \.id) { peripheral in
                        DeviceRow(
                            peripheral: peripheral,
                            isSelected: selectedDevice?.identifier == peripheral.identifier,
                            isConnecting: isConnecting(to: peripheral),
                            modelOverride: modelOverrides[peripheral.identifier.uuidString],
                            onTap: { handleDeviceTap(peripheral) },
                            onChangeModel: {
                                peripheralForModelPicker = peripheral
                            }
                        )
                        .disabled(syncState.isActive && syncState != .scanning)
                    }
                }
            } header: {
                HStack {
                    Text("Available Devices")
                    Spacer()
                    Text(verbatim: Double(bleManager.discoveredDevices.count).localizedString(decimals: 0))
                        .foregroundStyle(.secondary)
                }
            } footer: {
                // Dropped entirely while the list is empty: there is nothing to select and no
                // info button to tap, so the instruction would describe controls that aren't on
                // screen. The ContentUnavailableView above already carries the empty-state copy.
                if !bleManager.discoveredDevices.isEmpty {
                    Text("Select your dive computer to download new dives. Tap the info button to change the detected model if incorrect.")
                }
            }

            Section {
                Toggle("Download All Dives", isOn: $downloadAllDives)
                    .disabled(true)
                    .fullWidthSwitch()
            } footer: {
                // The toggle is always disabled here, but the value it displays is NOT always
                // false: connectToKnownDevice's scan fallback (and returning here after cancelling
                // the "Import Dives" alert) can both reach this screen with downloadAllDives still
                // true, carried over from knownDevicesView. The footer has to describe whichever
                // state is actually on screen rather than assume the toggle is inert.
                if downloadAllDives {
                    Text("Download All Dives is on for this sync, carried over from the known-devices screen — it re-downloads the full history and merges matched dives. Turn it off from the main screen.")
                } else {
                    Text("Download All Dives is only available for known dive computers. Sync this device once first, then use it from the main screen.")
                }
            }

            // Always shown, never gated on cachedTargetFingerprint or on whether any peripheral
            // has been discovered yet. This screen can start a sync for ANY row the user taps —
            // including an unrelated device tapped while a connectToKnownDevice scan fallback is
            // still searching for its own target in the background — and the cutoff, if armed,
            // applies to whichever device the tap actually connects to. Hiding this control during
            // that fallback used to let the cutoff silently apply to a device the user never saw it
            // armed for; it must stay visible so the user can always see, and disarm, what is about
            // to be applied.
            Section {
                Toggle("Limit Import by Date", isOn: $importCutoffEnabled.animation(.easeInOut(duration: 0.2)))
                    .disabled(syncState.isActive && syncState != .scanning)
                    .fullWidthSwitch()

                if importCutoffEnabled {
                    DatePicker(
                        "Import Dives On or After",
                        selection: importCutoffDateBinding,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    .adaptiveDatePickerStyle()
                    .disabled(syncState.isActive && syncState != .scanning)
                }
            } footer: {
                // This screen can start a sync for a known, already-synced device too — via
                // connectToKnownDevice's scan fallback, which leaves downloadAllDives exactly as
                // the user set it on the known-devices screen. That makes the two branches below
                // cover genuinely different guarantees:
                //
                // • downloadAllDives == true — NOT the plain scan screen (that path forces
                //   downloadAllDives false and disables its toggle above). Only reachable via a
                //   known device's scan fallback, or by returning here after cancelling the
                //   "Import Dives" alert with Download All Dives still on. Both are full-history
                //   downloads, so the cutoff always applies and the footer must NOT claim
                //   otherwise. It reuses knownDevicesView's exact wording rather than
                //   re-describing the same effect differently.
                // • downloadAllDives == false — the plain scan screen (never-synced device, cutoff
                //   always applies) OR the fallback for a known device whose fingerprint restored,
                //   where the download is incremental and the cutoff has no effect at all. Because
                //   this branch covers both, it has to keep the "already synced" caveat: it is the
                //   only hedge the user gets for the case where the control is armed but silently
                //   inert.
                if downloadAllDives {
                    Text("The sync stops at the first dive recorded before this date — older dives are not downloaded, so they are neither re-imported nor updated. Applies to this sync only.")
                } else {
                    // "the most recent dive in your logbook" rather than "your most recent logged
                    // dive": a never-synced computer has no Gear record tying it to a diver, so on
                    // this screen the default can only be narrowed as far as the active diver
                    // filter — it cannot promise to be the reader's own dive.
                    Text("The sync stops at the first dive recorded before this date — older dives are not downloaded or added to your logbook. The date defaults to the most recent dive in your logbook, or one year ago if your logbook is empty, and applies to this sync only. Has no effect on a device you've already synced.")
                }
            }

            Section {
                Toggle("Sync device clock", isOn: $syncDeviceClock)
                    .disabled(syncState.isActive && syncState != .scanning)
                    .fullWidthSwitch()
            } footer: {
                Text("Automatically set the dive computer's clock to your device's current time and time zone after each sync.")
            }

            DiveComputerReportFooter()
        }
        .formStyle(.grouped)
        .onAppear {
            prepareImportCutoffDefault()
        }
        .sheet(item: $peripheralForModelPicker) { peripheral in
            ModelPickerSheet(
                detectedName: DeviceCatalog.displayName(forAdvertisedName: peripheral.name ?? "Unknown"),
                currentOverride: modelOverrides[peripheral.identifier.uuidString],
                onSelect: { model in
                    // The user's pick, no longer a temporary seed override.
                    seededOverrideUUIDs.remove(peripheral.identifier.uuidString)
                    if let model = model {
                        modelOverrides[peripheral.identifier.uuidString] = model
                    } else {
                        modelOverrides.removeValue(forKey: peripheral.identifier.uuidString)
                    }
                }
            )
            .standardSheetPresentation()
        }
    }

    // MARK: - Completed View

    private func completedView(imported: Int, merged: Int, skipped: Int) -> some View {
        // The status header already shows the icon, the title and the headline count; the body
        // lists the weather question, the synced dives, the count breakdown and the notes.
        // No Close button: the toolbar's close button does it.
        let dives = resolvedSyncedDives
        // With more than one kind of count, every count is listed, the headline's included, so
        // the breakdown is complete; with a single kind, the header alone carries it.
        let countKinds = [imported, merged, skipped, cutoffFilteredCount].filter { $0 > 0 }.count
        let listsCounts = countKinds > 1
        let showsImported = listsCounts && imported > 0
        let showsMerged = listsCounts && merged > 0
        let showsSkipped = listsCounts && skipped > 0
        let showsCutoff = listsCounts && cutoffFilteredCount > 0
        let showsCutoffExplanation = cutoffFilteredCount > 0 && cutoffAppliedDate != nil
        // The partial-sync warning the pre-import confirmation alert shows, kept on the results:
        // once the alert is dismissed, nothing else says that older dives on the device were not
        // read (a protocol error, or a timeout after some dives). `isPartialSync` is set only when
        // dives were downloaded, so a sync with nothing new never shows it.
        let showsPartialWarning = isPartialSync
        let showsTemplateFill = templateFilledTankCount > 0
        let showsDetails = showsImported || showsMerged || showsSkipped || showsCutoff || showsCutoffExplanation
            || showsTemplateFill
            || cutoffStopDate != nil || showsPartialWarning

        // Read so a cleared cache redraws the screen (the cache itself is not observed).
        _ = syncedResultsVersion

        return Form {
            // First: the weather question, asked once.
            if let weatherFetchStatus {
                Section {
                    weatherFetchStatusView(weatherFetchStatus)
                        .frame(maxWidth: .infinity)
                }
            } else if let pendingWeatherFetch {
                Section {
                    weatherFetchConfirmationView(pendingWeatherFetch)
                        .frame(maxWidth: .infinity)
                }
            }

            // Then the dive computer: who its dives are saved for, and the offer to add it to
            // Equipment when it is not there yet.
            if let syncedComputer {
                computerCardSection(syncedComputer)
            }

            if !dives.isEmpty {
                let hiddenCount = syncedDives.count - Self.syncedDiveListLimit
                Section {
                    ForEach(dives) { item in
                        SyncedDiveRow(item: item)
                    }
                } header: {
                    HStack {
                        Text("Synced Dives")
                        Spacer()
                        Text(verbatim: Double(syncedDives.count).localizedString(decimals: 0))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    if hiddenCount > 0 {
                        Text(verbatim: hiddenCount == 1
                            ? NSLocalizedString("1 more dive not shown", bundle: .forAppLanguage(), value: "1 more dive not shown", comment: "Footer under the Synced Dives list after a Bluetooth sync, when exactly one older synced dive is left out of the list (it shows the most recent ones only).")
                            : String(format: NSLocalizedString("%@ more dives not shown", bundle: .forAppLanguage(), value: "%@ more dives not shown", comment: "Footer under the Synced Dives list after a Bluetooth sync, when older synced dives are left out of the list (it shows the most recent ones only). %@ is the locale-formatted number of dives left out."), Double(hiddenCount).localizedString(decimals: 0)))
                    }
                }
            }

            if showsDetails {
                Section {
                    if showsImported {
                        detailRow(importedCountText(imported), systemImage: "plus.circle", color: .green)
                    }
                    if showsMerged {
                        detailRow(mergedCountText(merged), systemImage: "arrow.triangle.2.circlepath", color: .blue)
                    }
                    if showsSkipped {
                        detailRow(skippedCountText(skipped), systemImage: "checkmark.circle", color: .secondary)
                    }
                    if showsCutoff {
                        detailRow(cutoffCountText(cutoffFilteredCount), systemImage: "calendar.badge.minus", color: .orange)
                    }
                    if showsTemplateFill {
                        detailRow(templateFilledCountText(templateFilledTankCount), systemImage: "cylinder", color: .orange)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if showsCutoffExplanation, let cutoffAppliedDate {
                            Text(verbatim: String(format: NSLocalizedString("They were downloaded from your dive computer, then discarded because they were recorded before %@.", bundle: .forAppLanguage(), value: "They were downloaded from your dive computer, then discarded because they were recorded before %@.", comment: "Explanation in the Bluetooth sync results for dives discarded by the import cutoff date. %@ is the cutoff date."), cutoffAppliedDate.formatted(.dateTime.locale(locale).day().month(.wide).year())))
                        }

                        // The download ended at the import cutoff: say so, since the dives it
                        // skipped were never downloaded and so are not counted anywhere above.
                        if let cutoffStopDate {
                            Text(verbatim: String(format: NSLocalizedString("The sync stopped at the first dive recorded before %@ — older dives were not downloaded.", bundle: .forAppLanguage(), value: "The sync stopped at the first dive recorded before %@ — older dives were not downloaded.", comment: "Note in the Bluetooth sync results when the download ended at the user's import cutoff date, so older dives were never transferred. %@ is the cutoff date."), cutoffStopDate.formatted(.dateTime.locale(locale).day().month(.wide).year())))
                        }

                        if showsPartialWarning {
                            Text(verbatim: NSLocalizedString("Sync was incomplete — one or more older dives on the device could not be read.", bundle: .forAppLanguage(), value: "Sync was incomplete — one or more older dives on the device could not be read.", comment: "Note appended to the import confirmation alert and shown on the Bluetooth sync results when a BLE sync completed only partially: a protocol error on the dive computer (e.g. a corrupt dive slot) or a timeout after some dives were downloaded."))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        // A dive edited, moved or deleted (here or on another device) changes the summaries.
        .onChange(of: store.cachedSummaries) { _, _ in invalidateSyncedResults() }
        // The rows keep the depth converted to the unit shown.
        .onChange(of: UserPreferences.shared.depthUnit) { _, _ in invalidateSyncedResults() }
    }

    private func detailRow(_ text: String, systemImage: String, color: Color) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(color)
        }
    }

    /// The most recent synced dives listed on the completed screen. A Download All Dives sync can
    /// return a computer's whole history; the counts below the list still give the totals.
    static let syncedDiveListLimit = 50

    /// The listed synced dives still in the logbook, newest first (`syncedDives` is stored
    /// sorted), so a redraw resolves at most `syncedDiveListLimit` dives.
    private var resolvedSyncedDives: [SyncedDiveItem] {
        // Values only: a dive deleted since the fetch is left out at the next summary change,
        // which clears the cache; no `Dive` is kept between redraws.
        if let cached = syncedResultsCache.items { return cached }
        // Fetched by identifier: a dive deleted meanwhile (here or on another device) is simply
        // not found, where `model(for:)` could return a fault for its deleted row.
        let entries = Array(syncedDives.prefix(Self.syncedDiveListLimit))
        let byID = Dictionary(fetchDives(withIDs: entries.map(\.id)).map { ($0.persistentModelID, $0) },
                              uniquingKeysWith: { first, _ in first })
        let items = entries.compactMap { entry in
            byID[entry.id].map { SyncedDiveItem(dive: $0, isNew: entry.isNew) }
        }
        syncedResultsCache.items = items
        return items
    }

    /// How many of the card's new dives are still in the logbook without a diver (the button's
    /// count), fetched once until the cache is cleared.
    private func pendingNewDiveCount(of computer: SyncedComputer) -> Int {
        if let cached = syncedResultsCache.pendingCount { return cached }
        let count = unassignedNewDives(of: computer).count
        syncedResultsCache.pendingCount = count
        return count
    }

    // MARK: - Dive Computer Card

    /// The dive computer of the last import (issue #162). A computer that is not in Equipment
    /// gets its dives saved without a diver, which a diver filter then hides: the card offers to
    /// add it to Equipment with a diver, so its next downloads are saved for that diver, and to
    /// save this download's new dives for that diver too. Otherwise one line says who the dives
    /// are saved for, or that the computer has no diver in Equipment.
    @ViewBuilder
    private func computerCardSection(_ computer: SyncedComputer) -> some View {
        if let computerCardResult {
            Section {
                detailRow(computerCardResultText(computerCardResult), systemImage: "checkmark.circle.fill", color: .green)
            } header: {
                Text("Dive Computer")
            }
        } else if !computer.diverName.isEmpty {
            Section {
                detailRow(String(format: NSLocalizedString("Dives from this dive computer are saved for %@.", bundle: .forAppLanguage(), value: "Dives from this dive computer are saved for %@.", comment: "Bluetooth sync results, Dive Computer card: the dive computer is in Equipment with a diver, so its new dives were saved for that diver. %@ is the diver's name."), computer.diverName),
                          systemImage: "person.fill", color: .cyan)
            } header: {
                Text("Dive Computer")
            }
        } else {
            switch equipmentComputerStatus(forSerial: computer.storedSerial,
                                           computers: gearComputers.map { ($0.serialNumber, $0.diverName) }) {
            case .notInEquipment:
                addComputerSection(computer)
            case .noDiver:
                Section {
                    detailRow(NSLocalizedString("This dive computer has no diver in Equipment, so its dives are saved without a diver.", bundle: .forAppLanguage(), value: "This dive computer has no diver in Equipment, so its dives are saved without a diver.", comment: "Bluetooth sync results, Dive Computer card: the dive computer is in Equipment but without a diver, so its dives (downloaded now or before) are saved without a diver."),
                              systemImage: "person.slash", color: .orange)
                } header: {
                    Text("Dive Computer")
                }
            case .conflictingDivers:
                Section {
                    detailRow(NSLocalizedString("Several dive computers in Equipment have this serial number with different divers, so its dives are saved without a diver. Keep one diver for this serial number in Equipment.", bundle: .forAppLanguage(), value: "Several dive computers in Equipment have this serial number with different divers, so its dives are saved without a diver. Keep one diver for this serial number in Equipment.", comment: "Bluetooth sync results, Dive Computer card: several Equipment computers share the downloaded computer's serial number with different divers, so no diver could be chosen for its dives."),
                              systemImage: "person.2.slash", color: .orange)
                } header: {
                    Text("Dive Computer")
                }
            case .diver(let diver):
                // Added to Equipment elsewhere (another device) since the import: the dives the
                // import saved without a diver can still be saved for that diver.
                equipmentDiverSection(computer, diver: diver)
            }
        }
    }

    /// The card for a computer added to Equipment with a diver after the import (on another
    /// device): who its next dives are saved for and, while some of this download's new dives are
    /// still without a diver, a button saving them for that diver.
    @ViewBuilder
    private func equipmentDiverSection(_ computer: SyncedComputer, diver: String) -> some View {
        let pendingCount = pendingNewDiveCount(of: computer)
        Section {
            if pendingCount == 0 {
                detailRow(String(format: NSLocalizedString("Dives from this dive computer are saved for %@.", bundle: .forAppLanguage(), value: "Dives from this dive computer are saved for %@.", comment: "Bluetooth sync results, Dive Computer card: the dive computer is in Equipment with a diver, so its new dives were saved for that diver. %@ is the diver's name."), diver),
                          systemImage: "person.fill", color: .cyan)
            } else {
                detailRow(String(format: NSLocalizedString("This dive computer was added to Equipment for %@ after its new dives were saved without a diver.", bundle: .forAppLanguage(), value: "This dive computer was added to Equipment for %@ after its new dives were saved without a diver.", comment: "Bluetooth sync results, Dive Computer card: the dive computer was added to Equipment with a diver (on another device) after the import saved its dives without a diver. %@ is the diver's name."), diver),
                          systemImage: "person.slash", color: .orange)
                VStack(spacing: 8) {
                    if let computerCardError {
                        Text(verbatim: computerCardError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        saveSyncedDivesForEquipmentDiver(diver)
                    } label: {
                        Label {
                            Text(verbatim: addComputerButtonTitle(diver: diver, newDiveCount: pendingCount))
                        } icon: {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
            }
        } header: {
            Text("Dive Computer")
        }
    }

    /// The offer to add a dive computer that is not in Equipment, laid out like Move to Diver:
    /// one row per known diver and a field for a new one, then one button that says what it
    /// does. The computer is added with its name, serial (in the form the computer shows, which
    /// still matches the stored one), manufacturer and model (see `addSyncedComputerToEquipment`);
    /// its other fields are filled in Equipment.
    @ViewBuilder
    private func addComputerSection(_ computer: SyncedComputer) -> some View {
        let diver = syncedComputerDiver
        // A diver filter or diver names in use: the dives may be hidden, so say why. A new
        // logbook without any diver gets the suggestion only.
        let diversInUse = !selectedDiver.trimmingCharacters(in: .whitespaces).isEmpty || !store.cachedUniqueDivers.isEmpty
        let typesNewDiver = !computerNewDiverName.trimmingCharacters(in: .whitespaces).isEmpty

        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: syncedComputerDisplayName(computer))
                    .font(.headline)
                Group {
                    if computer.newDiveIDs.isEmpty {
                        // Nothing new downloaded: the button adds the computer only, so its
                        // earlier dives keep no diver; say where they are moved (with or without
                        // divers in use).
                        Text("This dive computer isn't in Equipment, so its dives are saved without a diver. Adding it saves its next downloads for a diver; use Edit Multiple Dives to move its earlier dives.", comment: "Bluetooth sync results, Dive Computer card, after a sync with no new dive: the dive computer is not in Equipment, so its dives have no diver. Adding it only affects the next downloads; the dives already in the logbook are moved with Edit Multiple Dives (the Dives tab's menu).")
                    } else if diversInUse {
                        Text("This dive computer isn't in Equipment, so its dives were saved without a diver.", comment: "Bluetooth sync results, Dive Computer card: the dive computer is not in Equipment, so the downloaded dives have no diver (and a diver filter may hide them).")
                    } else {
                        Text("Add this dive computer to Equipment to save its dives under your name.", comment: "Bluetooth sync results, Dive Computer card, for a logbook without any diver yet: suggests adding the dive computer to Equipment with the user's name.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Dive Computer")
        }

        Section {
            ForEach(store.cachedUniqueDivers, id: \.self) { name in
                DiverChoiceRow(icon: "person", iconColor: .cyan,
                               isSelected: !typesNewDiver && computerDiverName == name) {
                    computerDiverName = name
                    computerNewDiverName = ""
                } title: {
                    Text(verbatim: name)
                }
            }
            MenuTextField(label: "Diver name", text: $computerNewDiverName, icon: "person.badge.plus", color: .green)
                .autocorrectionDisabled()
                .platformTextInputAutocapitalization(.capitalizeWords)
        } header: {
            Text("Choose a Diver")
        }

        Section {
            VStack(spacing: 8) {
                if let computerCardError {
                    Text(verbatim: computerCardError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                Button {
                    addSyncedComputerToEquipment()
                } label: {
                    Label {
                        Text(verbatim: addComputerButtonTitle(diver: diver, newDiveCount: pendingNewDiveCount(of: computer)))
                    } icon: {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(diver.isEmpty)
            }
            .frame(maxWidth: .infinity)
        } footer: {
            if !diver.isEmpty {
                Text(verbatim: String(format: NSLocalizedString("The dive computer is added to Equipment for %@, so its next downloads are saved for this diver too.", bundle: .forAppLanguage(), value: "The dive computer is added to Equipment for %@, so its next downloads are saved for this diver too.", comment: "Footer under the button of the Bluetooth sync results' Dive Computer card: what the button also does. %@ is the diver's name."), diver))
            }
        }
    }

    /// The card's button: what it does, with the diver chosen ("Add to Equipment" until one is).
    private func addComputerButtonTitle(diver: String, newDiveCount: Int) -> String {
        guard !diver.isEmpty else {
            return NSLocalizedString("Add to Equipment", bundle: .forAppLanguage(), value: "Add to Equipment", comment: "Button of the Bluetooth sync results' Dive Computer card, disabled until a diver is chosen.")
        }
        switch newDiveCount {
        case 0:
            return String(format: NSLocalizedString("Add to Equipment for %@", bundle: .forAppLanguage(), value: "Add to Equipment for %@", comment: "Button of the Bluetooth sync results' Dive Computer card when the download added no new dive: adds the dive computer to Equipment for the diver. %@ is the diver's name."), diver)
        case 1:
            return String(format: NSLocalizedString("Save the Dive for %@", bundle: .forAppLanguage(), value: "Save the Dive for %@", comment: "Button of the Bluetooth sync results' Dive Computer card: saves the one dive just downloaded for the diver and adds the dive computer to Equipment for them. %@ is the diver's name."), diver)
        default:
            return String(format: NSLocalizedString("Save the %1$@ Dives for %2$@", bundle: .forAppLanguage(), value: "Save the %1$@ Dives for %2$@", comment: "Button of the Bluetooth sync results' Dive Computer card: saves the dives just downloaded for the diver and adds the dive computer to Equipment for them. %1$@ is the locale-formatted number of dives (2 or more), %2$@ is the diver's name."), Double(newDiveCount).localizedString(decimals: 0), diver)
        }
    }

    /// What the Dive Computer card did, shown in its place.
    private func computerCardResultText(_ result: ComputerCardResult) -> String {
        guard result.addedToEquipment else {
            // Only the dives were saved (the computer was added to Equipment elsewhere).
            return result.savedDiveCount == 1
                ? String(format: NSLocalizedString("The new dive was saved for %@.", bundle: .forAppLanguage(), value: "The new dive was saved for %@.", comment: "Bluetooth sync results, Dive Computer card: the one dive just downloaded was also saved for the diver. %@ is the diver's name."), result.diverName)
                : String(format: NSLocalizedString("%1$@ new dives were saved for %2$@.", bundle: .forAppLanguage(), value: "%1$@ new dives were saved for %2$@.", comment: "Bluetooth sync results, Dive Computer card: the dives just downloaded were also saved for the diver. %1$@ is the locale-formatted number of dives (2 or more), %2$@ is the diver's name."), Double(result.savedDiveCount).localizedString(decimals: 0), result.diverName)
        }
        let added = String(format: NSLocalizedString("Added to Equipment for %@: its next downloads will be saved for this diver.", bundle: .forAppLanguage(), value: "Added to Equipment for %@: its next downloads will be saved for this diver.", comment: "Bluetooth sync results, Dive Computer card: the dive computer was added to Equipment with a diver. %@ is the diver's name."), result.diverName)
        switch result.savedDiveCount {
        case 0 where syncedComputer?.newDiveIDs.isEmpty ?? false:
            // Nothing new downloaded: the earlier dives keep no diver until moved.
            return added + " " + String(format: NSLocalizedString("To move its earlier dives to %@, use Edit Multiple Dives.", bundle: .forAppLanguage(), value: "To move its earlier dives to %@, use Edit Multiple Dives.", comment: "Bluetooth sync results, Dive Computer card, after adding the dive computer to Equipment from a sync with no new dive: its dives already in the logbook keep no diver; Edit Multiple Dives (the Dives tab's menu) moves them. %@ is the diver's name."), result.diverName)
        case 0:
            return added
        case 1:
            return added + " " + String(format: NSLocalizedString("The new dive was saved for %@.", bundle: .forAppLanguage(), value: "The new dive was saved for %@.", comment: "Bluetooth sync results, Dive Computer card: the one dive just downloaded was also saved for the diver. %@ is the diver's name."), result.diverName)
        default:
            return added + " " + String(format: NSLocalizedString("%1$@ new dives were saved for %2$@.", bundle: .forAppLanguage(), value: "%1$@ new dives were saved for %2$@.", comment: "Bluetooth sync results, Dive Computer card: the dives just downloaded were also saved for the diver. %1$@ is the locale-formatted number of dives (2 or more), %2$@ is the diver's name."), Double(result.savedDiveCount).localizedString(decimals: 0), result.diverName)
        }
    }

    /// The weather question after a download, asked inline rather than in an alert (see
    /// pendingWeatherFetch). Ignoring it and closing the sheet fetches nothing.
    private func weatherFetchConfirmationView(_ pending: PendingWeatherFetch) -> some View {
        VStack(spacing: 8) {
            Group {
                if pending.ids.count == 1 {
                    Text("Fetch the weather from Open-Meteo for the downloaded dive with GPS coordinates?", comment: "Question on the Bluetooth sync results when exactly one downloaded dive has GPS coordinates.")
                } else {
                    Text(verbatim: String(format: NSLocalizedString("Fetch the weather from Open-Meteo for %@ downloaded dives with GPS coordinates?", bundle: .forAppLanguage(), value: "Fetch the weather from Open-Meteo for %@ downloaded dives with GPS coordinates?", comment: "Question on the Bluetooth sync results after an import. %@ is the locale-formatted number of dives (2 or more)."), Double(pending.ids.count).localizedString(decimals: 0)))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button {
                pendingWeatherFetch = nil
                runWeatherFetch(for: pending.ids)
            } label: {
                Label("Fetch Weather", systemImage: "cloud.sun.rain")
            }
            .buttonStyle(.bordered)
        }
    }

    /// Progress, then result, of the weather fetch after the import. Closing the sheet is
    /// always allowed and cancels the remaining requests.
    private func weatherFetchStatusView(_ status: WeatherBatchFetchStatus) -> some View {
        WeatherBatchFetchStatusView(
            status: status,
            laterHint: Text("Use Fetch Weather in Edit Conditions later.", comment: "Hint after the weather fetch after a Bluetooth import stopped early: the user can fetch the remaining dives manually.")
        )
    }

    // MARK: - Backup Computer View

    /// The result of a session with a backup dive computer. The status header shows the
    /// clock result; the body says why nothing was downloaded. No Close button: the toolbar's
    /// close button does it.
    private func backupComputerView(clock: BackupClockResult) -> some View {
        Form {
            Section {
                detailRow(NSLocalizedString("No dive was downloaded.", bundle: .forAppLanguage(), value: "No dive was downloaded.", comment: "Bluetooth sync result for a backup dive computer: its dives are never downloaded."), systemImage: "tray", color: .secondary)
            } footer: {
                if clock == .failed {
                    Text("Make sure the dive computer is still in Bluetooth mode, then try again.")
                } else {
                    Text("Backup dive computers record the same dives as your main one, so their dives are never downloaded. To download this one, turn off Backup Dive Computer in Edit Dive Computer.")
                }
            }

            Section {
                Button {
                    abandonScanSession()
                } label: {
                    Text("Back to Dive Computers", comment: "Button on the Bluetooth sync result for a backup dive computer: returns to the list of known dive computers.")
                        .accentLabelOnMac()
                }
                .listRowButton()
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Error View

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(spacing: 20) {
            Spacer()

            // The status header shows the icon, "Sync Error" and a generic line; the detailed
            // message, which can be long, is shown only here.
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button("Retry") {
                    // The cutoff toggle is ungated on the Search-for-Devices scan screen, so
                    // abandoning a sync without completing it must not leave it silently armed
                    // for whatever the user does next.
                    abandonScanSession()
                }
                .buttonStyle(.bordered)

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            if let logURL = BLEDiagnosticSession.shared.currentLogURL {
                Button {
                    saveDiagnosticLog(logURL)
                } label: {
                    Label("Save Diagnostic Log", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
        .padding()
        #if os(iOS)
        .fileExporter(
            isPresented: $showLogExporter,
            document: logExportDocument,
            contentType: .plainText,
            defaultFilename: logExportFileName
        ) { _ in
            logExportDocument = nil
        }
        #endif
    }

    /// Saves the diagnostic log via the app's standard export flow (fileExporter on
    /// iOS / "Designed for iPad" on Mac, NSSavePanel on the macOS target), matching
    /// XML export and database backup. The log is saved as plain text (.txt).
    private func saveDiagnosticLog(_ url: URL) {
        guard let payload = BLEDiagnosticSession.shared.exportPayload(for: url) else { return }

        #if os(macOS)
        let panel = NSSavePanel()
        panel.title = NSLocalizedString("Save Diagnostic Log", bundle: .forAppLanguage(), value: "Save Diagnostic Log", comment: "")
        panel.nameFieldStringValue = payload.filename
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            try? payload.data.write(to: destination)
        }
        #else
        logExportDocument = ExportableFileDocument(data: payload.data)
        logExportFileName = payload.filename
        showLogExporter = true
        #endif
    }

    // MARK: - Toolbar

    /// Connecting or downloading: the session can be cancelled (nothing is imported).
    var isDownloadCancellable: Bool {
        switch syncState {
        case .connecting, .downloading: return true
        default: return false
        }
    }

    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            closeToolbarButton {
                stopScanning()
                cancelDownload()
                dismiss()
            }
            // Blocks the explicit tap path into the unsafe teardown. The swipe-to-dismiss
            // path is blocked separately by the presenting view's
            // `.interactiveDismissDisabled(...)`; both read `isTeardownUnsafe(_:)` so they
            // always agree on which states are unsafe to interrupt.
            .disabled(Self.isTeardownUnsafe(syncState))
        }

        if !(syncState.isActive && syncState != .scanning) {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showInfo = true
                } label: {
                    Image(systemName: "info")
                }
                .accessibilityLabel(Text("Information"))
            }
        }

        if isDownloadCancellable {
            ToolbarItem(placement: .sheetPrimaryAction) {
                Button {
                    cancelDownload()
                } label: {
                    Text("Cancel Download")
                }
            }
        }

        if syncState == .scanning {
            ToolbarItem(placement: .sheetPrimaryAction) {
                Button {
                    abandonScanSession()
                } label: {
                    Text("Cancel")
                }
            }

            ToolbarItem(placement: .sheetPrimaryAction) {
                Button {
                    stopScanning()
                    // Drop peripherals discovered by the previous scan so a rescan starts from a
                    // clean list — same pattern as connectToKnownDevice's scan-fallback path.
                    bleManager.clearDiscoveredDevices()
                    startScanning()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text("Rescan"))
            }
        }
    }

    // MARK: - Info Sheet

    var infoSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    VStack(alignment: .leading, spacing: 16) {
                        Label("Sync Computer Clock", systemImage: "clock.arrow.2.circlepath")
                            .font(.headline)
                            .foregroundStyle(.blue)
                        Text("When enabled, your dive computer's internal clock is set to match your device's current time and time zone immediately after each successful sync. This keeps dive timestamps accurate without needing to adjust the computer manually.")
                        Text("Clock sync is only performed on dive computers that support it. If your computer does not support clock setting, this option has no effect and the sync proceeds normally.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                        Text("A backup dive computer (Edit Dive Computer) only has its clock set: its dives are never downloaded.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("Download All Dives", systemImage: "arrow.down.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)

                        Text("Normally, only dives newer than your last sync are fetched. Enabling this toggle clears the sync bookmark so the computer re-sends every dive from the beginning.")

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Duplicate handling")
                                .font(.subheadline.weight(.semibold))
                            Text("Dives already in your logbook are normally skipped. In Download All Dives mode, matched dives are merged instead — the computer refreshes its recorded data while your personal entries stay untouched.")
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Refreshed from the computer")
                                .font(.subheadline.weight(.semibold))
                            Text("Depth, duration, temperatures, gas mixes, tank pressures, decompression data, dive profile, computer name, raw data, water type, and GPS coordinates.")
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Kept from your logbook")
                                .font(.subheadline.weight(.semibold))
                            Text("Notes, buddy, divemaster, rating, dive type, conditions, site name and details, dive number, and surface interval. Tank volume, working pressure, material, and type are also kept unless the computer explicitly reports them.")
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Fingerprint scope")
                                .font(.subheadline.weight(.semibold))
                            Text("Only the fingerprint for this specific dive computer is cleared. If no serial number is available yet, no fingerprint is cleared — a first sync has no bookmark to reset anyway.")
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("Limit Import by Date", systemImage: "calendar.badge.clock")
                            .font(.headline)
                            .foregroundStyle(.purple)

                        Text("Available when searching for new devices, and alongside Download All Dives for a known computer — the common cases where a dive computer sends its whole history. A never-synced computer has no sync bookmark, so it sends everything by default; that can mean hundreds of dives you already logged by hand or imported from another app. If a computer you've already synced turns out not to need a full re-download, the limit simply has nothing to do.")

                        Text("The sync stops at the first dive recorded before the date you choose, so older dives are never transferred from the computer — a computer holding hundreds of dives you already logged syncs in the time its new dives take. Those older dives are not added to your logbook and, when re-downloading a known computer, not refreshed with the computer's data.")

                        // Same wording caveat as the Search screen's footer: this paragraph covers
                        // both screens, and on the Search screen the owning diver is unknowable.
                        Text("The date defaults to the most recent dive in your logbook, or one year ago if your logbook is empty. The limit applies to a single sync and is never remembered: once a computer is known, the sync bookmark fetches only new dives on its own, so a saved date limit could silently hide dives later.")

                        Text("The sync bookmark is saved even when no dive on the computer is newer than your date, so the next sync still fetches only genuinely new dives.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 16) {
                        Label("Partial re-download", systemImage: "arrow.down.circle.dotted")
                            .font(.headline)
                            .foregroundStyle(.orange)

                        Text("To re-download only dives newer than a specific point, override the sync fingerprint in **Settings → Bluetooth Import → Sync Fingerprints**. [Instructions & details](https://github.com/houle988/BlueDive/wiki/Dive-Computer-Sync-Fingerprints#overriding-a-fingerprint)")
                    }

                }
                .padding(24)
            }
            .navigationTitle("Sync Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { showInfo = false }
                }
            }
        }
    }

    // MARK: - Computed Properties

    private var syncStateColor: Color {
        switch syncState {
        case .idle: return .secondary
        case .scanning: return .cyan
        case .connecting: return .orange
        case .downloading: return .blue
        case .importing: return .purple
        case .completed: return .green
        case .backupComputer(_, let clock):
            switch clock {
            case .synced: return .green
            case .unsupported, .notRequested: return .secondary
            case .failed: return .orange
            }
        case .error: return .red
        }
    }

    private var syncStateTitle: String {
        let bundle = Bundle.forAppLanguage()
        switch syncState {
        case .idle:
            return isSearching
                ? NSLocalizedString("Ready", bundle: bundle, comment: "Title shown in the Bluetooth scanner when ready to connect to a device")
                : NSLocalizedString("Sync", bundle: bundle, comment: "The title of the screen where users can sync their dives with their dive computer.")
        case .scanning:
            return NSLocalizedString("Searching...", bundle: bundle, comment: "A label with an image that indicates a search is in progress.")
        case .connecting(let name):
            return String(format: NSLocalizedString("Connecting to %@", bundle: bundle, comment: "Title shown while connecting to a Bluetooth dive computer. %@ is the device name."), name)
        case .downloading:
            return NSLocalizedString("Downloading...", bundle: bundle, comment: "A placeholder text displayed when downloading dives.")
        case .importing(let count):
            return count == 1
                ? NSLocalizedString("Importing 1 dive...", bundle: bundle, comment: "Title shown while importing exactly one dive from a dive computer.")
                : String(format: NSLocalizedString("Importing %lld dives...", bundle: bundle, comment: "Title shown while importing multiple dives from a dive computer. %lld is the number of dives."), count)
        case .completed(let imported, let merged, _):
            if (imported + merged) > 0 {
                return NSLocalizedString("Sync Complete", bundle: bundle, comment: "A title and some body text displayed after a successful Bluetooth sync.")
            }
            if cutoffFilteredCount > 0 {
                return NSLocalizedString("Older Dives Skipped", bundle: bundle, value: "Older Dives Skipped", comment: "Title shown after a Bluetooth sync in which every downloaded dive was discarded because it predated the user's import cutoff date.")
            }
            return NSLocalizedString("No New Dives", bundle: bundle, comment: "Title shown when there are no new dives to import from the dive computer")
        case .backupComputer:
            return NSLocalizedString("Backup Dive Computer", bundle: bundle, value: "Backup Dive Computer", comment: "Title of the Bluetooth sync result for a dive computer marked as a backup: nothing was downloaded, only its clock may have been set.")
        case .error:
            return NSLocalizedString("Sync Error", bundle: bundle, comment: "Title shown in the Bluetooth scanner when a sync failed.")
        }
    }

    private var syncStateSubtitle: String {
        let bundle = Bundle.forAppLanguage()
        switch syncState {
        case .idle:
            return isSearching
                ? NSLocalizedString("Select a device to begin", bundle: bundle, comment: "Subtitle shown in the Bluetooth scanner when ready to select a device")
                : NSLocalizedString("Select a dive computer to sync", bundle: bundle, comment: "Subtitle shown in the Bluetooth scanner idle state")
        case .scanning:
            return cachedTargetFingerprint != nil
                ? NSLocalizedString("Looking for your dive computer...", bundle: bundle, comment: "Subtitle shown while scanning for a specific known dive computer")
                : NSLocalizedString("Searching for Bluetooth dive computers...", bundle: bundle, comment: "Subtitle shown while scanning for Bluetooth dive computers")
        case .connecting:
            return NSLocalizedString("Establishing connection...", bundle: bundle, comment: "Subtitle shown while connecting to a Bluetooth dive computer")
        case .downloading:
            if diveCountDuringDownload > 0 {
                return String(format: NSLocalizedString("Downloading dive %@...", bundle: bundle, value: "Downloading dive %@...", comment: "Subtitle showing the current dive being downloaded. %@ is the locale-formatted dive number."), Double(diveCountDuringDownload).localizedString(decimals: 0))
            }
            return NSLocalizedString("Reading dive computer...", bundle: bundle, comment: "Subtitle shown while reading data from a dive computer")
        case .importing:
            return NSLocalizedString("Saving to logbook...", bundle: bundle, comment: "Subtitle shown while saving downloaded dives to the logbook")
        case .completed(let imported, let merged, let skipped):
            // One line, matching the title; completedView lists the count breakdown and notes.
            switch completedHeadline(imported: imported, merged: merged, skipped: skipped) {
            case .synced:
                // Both counts are non-zero here, so the total is always 2 or more.
                return String(format: NSLocalizedString("%@ dives synced", bundle: bundle, value: "%@ dives synced", comment: "Subtitle after a Bluetooth sync that both added and updated dives. %@ is the locale-formatted total of added and updated dives (2 or more), matching the Synced Dives list below."), Double(imported + merged).localizedString(decimals: 0))
            case .imported: return importedCountText(imported)
            case .merged: return mergedCountText(merged)
            case .cutoff: return cutoffCountText(cutoffFilteredCount)
            case .skipped: return skippedCountText(skipped)
            case .upToDate:
                return NSLocalizedString("Your logbook is up to date", bundle: bundle, comment: "Subtitle shown when the logbook is already up to date after sync")
            }
        case .backupComputer(let name, let clock):
            switch clock {
            case .synced:
                return String(format: NSLocalizedString("Clock set on %@", bundle: bundle, value: "Clock set on %@", comment: "Subtitle of the Bluetooth sync result for a backup dive computer whose clock was set. %@ is the dive computer's name."), name)
            case .unsupported:
                return NSLocalizedString("This dive computer cannot set its clock over Bluetooth.", bundle: bundle, value: "This dive computer cannot set its clock over Bluetooth.", comment: "Subtitle of the Bluetooth sync result for a backup dive computer that does not support setting its clock.")
            case .failed:
                return NSLocalizedString("The clock could not be set.", bundle: bundle, value: "The clock could not be set.", comment: "Subtitle of the Bluetooth sync result for a backup dive computer when setting its clock failed.")
            case .notRequested:
                return NSLocalizedString("Sync device clock is off: nothing was done.", bundle: bundle, value: "Sync device clock is off: nothing was done.", comment: "Subtitle of the Bluetooth sync result for a backup dive computer when the Sync device clock setting is off.")
            }
        case .error:
            // Generic on purpose: the detailed message, which can be long, is in errorView.
            return NSLocalizedString("The sync could not be completed.", bundle: bundle, value: "The sync could not be completed.", comment: "Subtitle shown in the Bluetooth scanner header when a sync failed. The detailed error message is shown below it.")
        }
    }

    // MARK: - Completed Counts

    /// The count the header shows under the completed title. It follows the title's own order
    /// (Sync Complete → added and updated together, else imported, else updated; Older Dives
    /// Skipped → the cutoff count; No New Dives → already in logbook, else up to date).
    enum CompletedHeadline {
        case synced, imported, merged, cutoff, skipped, upToDate
    }

    func completedHeadline(imported: Int, merged: Int, skipped: Int) -> CompletedHeadline {
        if imported > 0 && merged > 0 { return .synced }
        if imported > 0 { return .imported }
        if merged > 0 { return .merged }
        if cutoffFilteredCount > 0 { return .cutoff }
        if skipped > 0 { return .skipped }
        return .upToDate
    }

    // %@ + localizedString, not %lld + a raw Int: a dive count can reach four digits and must
    // carry the OS region's thousands separator per the Number Formatting rule.

    /// Tanks of the new dives filled from the tank templates set to Match on Bluetooth import.
    private func templateFilledCountText(_ count: Int) -> String {
        count == 1
            ? NSLocalizedString("1 tank filled from a tank template", bundle: .forAppLanguage(), value: "1 tank filled from a tank template", comment: "Bluetooth sync results: exactly one tank of the new dives got its empty size, working pressure, material or format from a tank template (templates set to Match on Bluetooth import).")
            : String(format: NSLocalizedString("%@ tanks filled from tank templates", bundle: .forAppLanguage(), value: "%@ tanks filled from tank templates", comment: "Bluetooth sync results: how many tanks of the new dives got their empty size, working pressure, material or format from a tank template (templates set to Match on Bluetooth import). %@ is the locale-formatted tank count."), Double(count).localizedString(decimals: 0))
    }

    /// "Added", not "imported": an updated dive is imported too, so "imported" would read as the total.
    private func importedCountText(_ count: Int) -> String {
        count == 1
            ? NSLocalizedString("1 dive added", bundle: .forAppLanguage(), value: "1 dive added", comment: "Bluetooth sync results: exactly one new dive was added to the logbook (as opposed to existing dives updated).")
            : String(format: NSLocalizedString("%@ dives added", bundle: .forAppLanguage(), value: "%@ dives added", comment: "Bluetooth sync results: how many new dives were added to the logbook (as opposed to existing dives updated). %@ is the locale-formatted dive count."), Double(count).localizedString(decimals: 0))
    }

    private func mergedCountText(_ count: Int) -> String {
        count == 1
            ? NSLocalizedString("1 dive updated", bundle: .forAppLanguage(), comment: "A label displayed when exactly one dive has been updated.")
            : String(format: NSLocalizedString("%@ dives updated", bundle: .forAppLanguage(), value: "%@ dives updated", comment: "A label indicating dives have been updated. %@ is the locale-formatted dive count."), Double(count).localizedString(decimals: 0))
    }

    private func skippedCountText(_ count: Int) -> String {
        count == 1
            ? NSLocalizedString("1 dive already in logbook", bundle: .forAppLanguage(), comment: "A footnote when exactly one dive was skipped because it was already in the logbook.")
            : String(format: NSLocalizedString("%@ dives already in logbook", bundle: .forAppLanguage(), value: "%@ dives already in logbook", comment: "A footnote showing how many dives were skipped because they were already in the logbook. %@ is the locale-formatted dive count."), Double(count).localizedString(decimals: 0))
    }

    private func cutoffCountText(_ count: Int) -> String {
        count == 1
            ? NSLocalizedString("1 older dive not imported", bundle: .forAppLanguage(), value: "1 older dive not imported", comment: "A footnote in the Bluetooth sync results when exactly one downloaded dive was discarded because it was recorded before the user's import cutoff date.")
            : String(format: NSLocalizedString("%@ older dives not imported", bundle: .forAppLanguage(), value: "%@ older dives not imported", comment: "A footnote in the Bluetooth sync results showing how many downloaded dives were discarded because they were recorded before the user's import cutoff date. %@ is the locale-formatted dive count."), Double(count).localizedString(decimals: 0))
    }

    private func isConnecting(to peripheral: DiscoveredDevice) -> Bool {
        // Match the connecting device by its unique identifier rather than its (non-unique) name
        guard case .connecting = syncState,
              let selectedDevice = selectedDevice else {
            return false
        }

        return peripheral.identifier == selectedDevice.identifier
    }

}

/// A synced dive's values shown on the completed screen, read once from the `Dive` (through its
/// display helpers) so no model object is kept between redraws. Kept only in
/// `SyncedResultsCache`, which is cleared whenever the dives or the depth unit may have changed.
struct SyncedDiveItem: Identifiable {
    let id: PersistentIdentifier
    let isNew: Bool
    let diveNumber: Int?
    let timestamp: Date
    let importTimeZone: TimeZone
    let siteName: String
    /// In the user's depth unit (`Dive.displayMaxDepth`).
    let displayMaxDepth: Double
    let formattedDuration: String

    @MainActor
    init(dive: Dive, isNew: Bool) {
        id = dive.persistentModelID
        self.isNew = isNew
        diveNumber = dive.diveNumber
        timestamp = dive.timestamp
        importTimeZone = dive.importTimeZone
        siteName = dive.siteName
        displayMaxDepth = dive.displayMaxDepth
        formattedDuration = dive.formattedDuration
    }
}

/// The completed screen's values that need a fetch: the synced dives listed and the Dive Computer
/// card's count of new dives still without a diver. Not observed: filled while the body is
/// computed, so a redraw that changes nothing (typing a diver name) fetches nothing, and cleared
/// (`invalidate`) whenever the dives may have changed (a summary change, a new sync, the card's
/// save).
@MainActor
final class SyncedResultsCache {
    var items: [SyncedDiveItem]?
    var pendingCount: Int?

    func invalidate() {
        items = nil
        pendingCount = nil
    }
}
