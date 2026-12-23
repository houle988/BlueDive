import SwiftUI
import SwiftData
import WidgetKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct DataManagementSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DiveStore.self) private var store
    /// Closes the Settings sheet, for the Mac close button of the pages pushed from here.
    @Environment(\.sheetDismiss) private var sheetDismiss
    @State private var showingResetAlert = false
    @State private var showingEraseAllDataAlert = false
    private enum ErasePhase {
        case erasing
        case done(errorCount: Int)
    }
    @State private var erasePhase: ErasePhase?
    @State private var backupError: String?
    /// The backup being built (copying and zipping the store can take a while with photos).
    /// While it runs the Backup button is disabled; cancelled when the screen closes.
    @State private var backupTask: Task<Void, Never>?
    @State private var backupProgress = BackupProgress()
    @State private var showConvertPhotosAlert = false
    @State private var photoConversionSummary: PhotoImporter.ConversionSummary?
    @State private var photoRepairSummary: PhotoImporter.RepairSummary?
    /// The last repair result, kept after its alert closes (`photoRepairSummary` is cleared
    /// then), so the alert's title does not change while it animates out.
    @State private var lastPhotoRepairSummary: PhotoImporter.RepairSummary?
    /// Photos the user chose to delete, waiting for the confirmation.
    @State private var unlinkedPhotosToDelete: [PersistentIdentifier]?
    /// The size of the app's temporary folder, in bytes; nil while it is measured.
    @State private var temporaryFilesSize: Int64?
    /// Numbers the measurements: only the latest one is shown (an earlier, slower one finishing
    /// after it would show a stale size).
    @State private var temporaryFilesMeasurement = 0
    /// Restore backup: the folder picker, the folder picked (shown in `RestorePrepareSheet`), the
    /// restore staged for the next launch, and a zip picked instead of its unzipped folder.
    @State private var showRestorePicker = false
    @State private var restoreFolder: PickedRestoreFolder?
    @State private var pendingRestore: PendingRestore?
    /// The size of the logbook a restore replaced on this device (`BlueDive Restore/previous`);
    /// nil when there is none.
    @State private var replacedLogbookSize: Int64?
    @State private var showDeleteReplacedLogbookAlert = false
    /// Numbers the restore-state reads: only the latest is shown (an earlier, slower size walk
    /// finishing after it would show a deleted logbook's size again).
    @State private var restoreStateRead = 0
    @State private var showDeleteTemporaryFilesAlert = false
    /// The backup being built is the export of the replaced logbook: its progress is shown on
    /// the Restore card instead of the Backup card.
    @State private var isExportingReplacedLogbook = false
    @State private var showUnzipFirstAlert = false
    #if os(iOS)
    @State private var showBackupMover = false
    /// The backup zip offered in the save dialog (`DatabaseBackup.build` names it).
    @State private var backupArchiveURL: URL?
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            backupDatabase()
                        } label: {
                            HStack {
                                Label("Backup database", systemImage: "externaldrive.fill.badge.timemachine")
                                Spacer()
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .borderlessButton()
                        .disabled(isDataOperationRunning)
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    if let phase = backupProgress.phase, !isExportingReplacedLogbook {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.8)
                            Text(verbatim: backupPhaseText(phase))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)
                    } else {
                        Text("Export a compressed backup of your database.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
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

                restoreCard

                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            showConvertPhotosAlert = true
                        } label: {
                            HStack {
                                Label("Convert photos", systemImage: "photo.stack")
                                Spacer()
                                if let (done, total) = activity.photoConversionProgress {
                                    Text(verbatim: "\(Double(done).localizedString(decimals: 0)) / \(Double(total).localizedString(decimals: 0))")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    ProgressView().scaleEffect(0.8)
                                }
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .disabled(isDataOperationRunning)
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Convert photos added with earlier versions of BlueDive: each photo gets its own record with a thumbnail and its capture time, and photos taken during a dive appear on its profile. The images are not changed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            repairPhotos()
                        } label: {
                            HStack {
                                Label("Repair photos", systemImage: "photo.badge.checkmark")
                                Spacer()
                                if activity.isRepairingPhotos {
                                    ProgressView().scaleEffect(0.8)
                                }
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .disabled(isDataOperationRunning)
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Puts photos that no longer appear on their dive back on it. Photos that cannot be put back are listed, and you choose whether to delete them.")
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

                olderDiveTimesCard

                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            // The replaced logbook may be the only copy of dives a restore
                            // replaced: deleting it is confirmed first.
                            if pendingRestore == nil, replacedLogbookSize != nil {
                                showDeleteTemporaryFilesAlert = true
                            } else {
                                deleteTemporaryFiles()
                            }
                        } label: {
                            HStack {
                                Label("Delete temporary files", systemImage: "xmark.bin")
                                Spacer()
                                // While a data operation runs (also one started before the screen
                                // was reopened), tmp is changing: the size is measured once it ends.
                                if isTemporaryFilesOperationRunning || temporaryFilesSize == nil {
                                    ProgressView().scaleEffect(0.8)
                                } else if let temporaryFilesSize {
                                    Text(verbatim: temporaryFilesSize.localizedFileSize)
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .disabled(isDataOperationRunning)
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Removes the copies BlueDive makes to preview, share or save photos and to build backups, and the logbook a restore replaced. Your current dives and photos are not affected.")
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
                        Button(role: .destructive) {
                            showingResetAlert = true
                        } label: {
                            HStack {
                                Label("Reset preferences", systemImage: "arrow.counterclockwise")
                                Spacer()
                            }
                            // The padding sits inside the button so the whole card responds, not only the
                            // drawn label (a borderless Button only responds where something is drawn).
                            .padding()
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.red)
                        .borderlessButton()
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Return all preferences to their default values.")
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
                        Button(role: .destructive) {
                            showingEraseAllDataAlert = true
                        } label: {
                            HStack {
                                Label("Erase all data", systemImage: "trash.fill")
                                Spacer()
                                if activity.isErasing {
                                    ProgressView().scaleEffect(0.8)
                                }
                            }
                            // The padding sits inside the button so the whole card responds. While the
                            // status text is shown, it carries the bottom padding instead.
                            .padding(erasePhase == nil ? .all : [.horizontal, .top])
                            .contentShape(Rectangle())
                        }
                        // An explicit colour is not dimmed by `.disabled`: it greys out itself, like
                        // the other buttons while a backup or a conversion runs.
                        .foregroundStyle(isEraseDisabled ? Color.secondary : Color.red)
                        .disabled(isEraseDisabled)
                        .borderlessButton()

                        if let erasePhase {
                            Group {
                                switch erasePhase {
                                case .erasing:
                                    Text("Erasing all data…")
                                case .done(let errorCount) where errorCount == 0:
                                    Text(verbatim: NSLocalizedString("All data erased. Wait for iCloud sync to finish uploading before closing the app. Monitor the cloud icon on the main screen.", bundle: Bundle.forAppLanguage(), comment: "Status message shown after all local and iCloud data has been erased."))
                                case .done(let errorCount):
                                    Text(verbatim: errorCount == 1
                                        ? NSLocalizedString("Completed with 1 error. Wait for iCloud sync to finish uploading before closing the app. Monitor the cloud icon on the main screen.", bundle: Bundle.forAppLanguage(), comment: "Status message when exactly one error occurs during erase.")
                                        : String(format: NSLocalizedString("Completed with %lld errors. Wait for iCloud sync to finish uploading before closing the app. Monitor the cloud icon on the main screen.", bundle: Bundle.forAppLanguage(), comment: "Status message when multiple errors occur during erase. %lld is the error count."), errorCount))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding([.horizontal, .bottom])
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                    Text("Permanently deletes all data from this device and iCloud. This action cannot be undone. Wait for iCloud sync to finish uploading before closing the app.")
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
            .padding(.vertical)
        }
        .settingsGradientBackground()
        .navigationTitle(Text(verbatim: NSLocalizedString("Data Management", bundle: .forAppLanguage(), value: "Data Management", comment: "")))
        .alert("Convert photos?", isPresented: $showConvertPhotosAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Convert") {
                convertAllLegacyPhotos()
            }
        } message: {
            Text("All dives are checked; this can take a while with many photos. Keep BlueDive open until it finishes.")
        }
        .alert("Photos Converted", isPresented: Binding(
            get: { photoConversionSummary != nil },
            set: { if !$0 { photoConversionSummary = nil } }
        ), presenting: photoConversionSummary) { _ in
            Button("OK", role: .cancel) { }
        } message: { summary in
            Text(verbatim: [
                String(format: NSLocalizedString("Photos converted: %@", bundle: .forAppLanguage(), value: "Photos converted: %@", comment: "Legacy photo conversion summary line: photos converted"), Double(summary.photos).localizedString(decimals: 0)),
                String(format: NSLocalizedString("Dives: %@", bundle: .forAppLanguage(), value: "Dives: %@", comment: "Legacy photo conversion summary line: dives whose photos were converted"), Double(summary.dives).localizedString(decimals: 0)),
                String(format: NSLocalizedString("Dives with photos left in the previous format (a photo could not be read or saved): %@", bundle: .forAppLanguage(), value: "Dives with photos left in the previous format (a photo could not be read or saved): %@", comment: "Legacy photo conversion summary line: dives that still have photos in the old format"), Double(summary.divesKept).localizedString(decimals: 0))
            ].joined(separator: "\n"))
        }
        .alert(photoRepairTitle, isPresented: Binding(
            get: { photoRepairSummary != nil },
            set: { if !$0 { photoRepairSummary = nil } }
        ), presenting: photoRepairSummary) { summary in
            if summary.leftIDs.isEmpty {
                Button("OK", role: .cancel) { }
            } else {
                Button("Delete Photos…", role: .destructive) {
                    unlinkedPhotosToDelete = summary.leftIDs
                }
                Button("Keep", role: .cancel) { }
            }
        } message: { summary in
            Text(verbatim: photoRepairMessage(summary))
        }
        .alert("Delete photos?", isPresented: Binding(
            get: { unlinkedPhotosToDelete != nil },
            set: { if !$0 { unlinkedPhotosToDelete = nil } }
        ), presenting: unlinkedPhotosToDelete) { ids in
            Button("Delete Photos", role: .destructive) {
                deleteUnlinkedPhotos(ids)
            }
            Button("Keep", role: .cancel) { }
        } message: { _ in
            Text("These photos are not shown on any dive. If you use iCloud sync, first make sure all your devices are up to date: a photo whose dive has not arrived yet would be deleted on every device. Deleting them also removes their species tags. This cannot be undone.")
        }
        .alert("Reset preferences?", isPresented: $showingResetAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                withAnimation {
                    UserPreferences.shared.resetToDefaults()
                    // resetToDefaults() already clears the persisted sort order (via
                    // DiveSortOrder.resetPersisted()), but UserPreferences has no handle
                    // to the live DiveStore — this line updates the in-memory value (and
                    // re-persists it) so the toolbar icon and list order change immediately.
                    store.sortOrder = .dateDesc
                }
            }
        } message: {
            Text("All preferences will return to their default values.")
        }
        .alert("Erase all local and remote data?", isPresented: $showingEraseAllDataAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Erase All Data", role: .destructive) {
                eraseAllData()
            }
        } message: {
            Text("This will permanently delete all your data from this device and iCloud. This action cannot be undone. Wait for the iCloud sync to finish uploading before closing the app.")
        }
        .sheet(item: $restoreFolder) { picked in
            RestorePrepareSheet(folderURL: picked.url) {
                refreshRestoreState()
            }
            .standardSheetPresentation()
        }
        .alert("Unzip the Backup First", isPresented: $showUnzipFirstAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            #if os(macOS)
            Text("Double-click the backup in the Finder to unzip it, then choose the “BlueDive Backup” folder.")
            #else
            Text("Tap the backup in the Files app to unzip it, then choose the “BlueDive Backup” folder.")
            #endif
        }
        .alert(
            "Backup Failed",
            isPresented: Binding(get: { backupError != nil }, set: { if !$0 { backupError = nil } })
        ) {
            Button("OK", role: .cancel) { backupError = nil }
        } message: {
            Text(backupError ?? "")
        }
        #if os(iOS)
        // The archive (it holds every photo original and can be several GB) is moved, not
        // exported: a file exporter first writes a full staging copy of its document in tmp,
        // which it leaves there when the save is cancelled. Once the dialog is done, the
        // archive's folder is deleted with whatever is still in it (all of it after a cancel,
        // nothing but the empty folder after a move).
        .fileMover(isPresented: $showBackupMover, file: backupArchiveURL) { result in
            if case .failure = result {
                backupError = NSLocalizedString("Backup failed: could not save the backup file.", bundle: .forAppLanguage(), value: "Backup failed: could not save the backup file.", comment: "Database backup error: the archive could not be written where the user chose")
            }
            removeBackupArchive()
        } onCancellation: {
            removeBackupArchive()
        }
        // Backstop for a dialog closed without either callback. The dialog closes once the
        // move is done (the document picker moves the file before reporting it), so this never
        // deletes a zip being moved; a second removal does nothing (the URL is cleared).
        .onChange(of: showBackupMover) { _, isShown in
            if !isShown { removeBackupArchive() }
        }
        #endif
        // A backup still being built when the screen closes is not presented: its zip is
        // deleted once it is done (`backupDatabase`).
        .onDisappear { backupTask?.cancel() }
        .task { await measureTemporaryFiles() }
        // A backup adds and removes its staging folder there: measure again once it ends.
        .onChange(of: isTemporaryFilesOperationRunning) { _, isRunning in
            if !isRunning { Task { await measureTemporaryFiles() } }
        }
    }

    // MARK: - Restore

    /// Opens Review Older Dive Times, which records the import time zone of the dives saved
    /// before BlueDive recorded it (`ImportZoneReviewView`).
    private var olderDiveTimesCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink {
                    ImportZoneReviewView()
                        .closeSheetButtonOnMac(sheetDismiss)
                } label: {
                    HStack {
                        Label("Review Older Dive Times", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    // The padding sits inside the link so the whole card responds, not only the
                    // drawn label (a borderless button only responds where something is drawn).
                    .padding()
                    .contentShape(Rectangle())
                }
                .borderlessButton()
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Text("Give dives saved before BlueDive recorded time zones the zone they were imported in, so their time shows the same on every device.")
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

    /// Restore backup: picks an unzipped backup and prepares it (`RestorePrepareSheet`); the
    /// restore runs at the next launch. A prepared restore can be cancelled here.
    private var restoreCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    showRestorePicker = true
                } label: {
                    HStack {
                        Label("Restore backup", systemImage: "externaldrive.badge.timemachine")
                        Spacer()
                    }
                    // The padding sits inside the button so the whole card responds, not only the
                    // drawn label (a borderless Button only responds where something is drawn).
                    .padding()
                    .contentShape(Rectangle())
                }
                .borderlessButton()
                .disabled(isDataOperationRunning)
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            if pendingRestore != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A restore is ready: it runs the next time BlueDive opens.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Cancel Prepared Restore", role: .destructive) {
                        cancelPreparedRestore()
                    }
                    .font(.caption)
                    // Red set explicitly, as Erase all data: the role alone does not colour a
                    // borderless button on macOS.
                    .foregroundStyle(Color.red)
                    .borderlessButton()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            } else {
                Text("Replace the logbook on this device with a backup. BlueDive restores it the next time it opens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }

            // The logbook a restore replaced, kept on this device until the next restore: it can
            // be exported as a backup (restorable later) or deleted.
            if pendingRestore == nil, let replacedLogbookSize {
                Text(verbatim: String(format: NSLocalizedString("The logbook a restore replaced is kept on this device (%@).", bundle: .forAppLanguage(), value: "The logbook a restore replaced is kept on this device (%@).", comment: "Restore backup: size of the replaced logbook kept on the device; %@ is a size such as 2.1 GB"), replacedLogbookSize.localizedFileSize))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        exportReplacedLogbook()
                    } label: {
                        HStack {
                            Label("Export Replaced Logbook", systemImage: "square.and.arrow.up")
                            Spacer()
                        }
                        .padding()
                        .contentShape(Rectangle())
                    }
                    .borderlessButton()
                    .disabled(isDataOperationRunning)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

                if let phase = backupProgress.phase, isExportingReplacedLogbook {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text(verbatim: backupPhaseText(phase))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Button(role: .destructive) {
                        showDeleteReplacedLogbookAlert = true
                    } label: {
                        HStack {
                            Label("Delete Replaced Logbook", systemImage: "trash")
                            Spacer()
                        }
                        .padding()
                        .contentShape(Rectangle())
                    }
                    // As Erase all data: an explicit colour is not dimmed by `.disabled`, so it
                    // greys out itself while another data operation runs.
                    .foregroundStyle(isDataOperationRunning ? Color.secondary : Color.red)
                    .borderlessButton()
                    .disabled(isDataOperationRunning)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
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
        // On the card, not the screen: the screen already presents the backup's file mover on
        // iOS, and two file dialogs on one view can keep one of them from appearing.
        .fileImporter(isPresented: $showRestorePicker, allowedContentTypes: [.folder, .zip]) { result in
            guard case .success(let url) = result else { return }
            if url.pathExtension.lowercased() == "zip" {
                showUnzipFirstAlert = true
            } else {
                restoreFolder = PickedRestoreFolder(url: url)
            }
        }
        .onAppear { refreshRestoreState() }
        .alert("Delete temporary files and the replaced logbook?", isPresented: $showDeleteTemporaryFilesAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) { deleteTemporaryFiles() }
        } message: {
            Text(verbatim: String(format: NSLocalizedString("The logbook a restore replaced (%@) is deleted with the temporary files. It is the logbook this device had before the last restore and cannot be recovered. Your current logbook is not affected.", bundle: .forAppLanguage(), value: "The logbook a restore replaced (%@) is deleted with the temporary files. It is the logbook this device had before the last restore and cannot be recovered. Your current logbook is not affected.", comment: "Delete temporary files confirmation; %@ is a size such as 2.1 GB"), (replacedLogbookSize ?? 0).localizedFileSize))
        }
        .alert("Delete the replaced logbook?", isPresented: $showDeleteReplacedLogbookAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) { deleteReplacedLogbook() }
        } message: {
            Text("It is the logbook this device had before the last restore. Deleting it frees its space and cannot be undone. Your current logbook is not affected.")
        }
    }

    /// Reads whether a restore is prepared and the size of the replaced logbook (off the main
    /// thread: the size walks the folder).
    private func refreshRestoreState() {
        restoreStateRead += 1
        let read = restoreStateRead
        Task {
            let state = await Task.detached(priority: .utility) {
                (DatabaseRestore.readPending(), DatabaseRestore.replacedLogbookSize())
            }.value
            guard read == restoreStateRead else { return }
            pendingRestore = state.0
            replacedLogbookSize = state.1
        }
    }

    private func deleteReplacedLogbook() {
        Task {
            await Task.detached(priority: .utility) { DatabaseRestore.deleteReplacedLogbook() }.value
            refreshRestoreState()
        }
    }

    /// Deletes the staged backup. The live store is untouched (a prepared restore has not
    /// started replacing it: that happens only in restore mode).
    private func cancelPreparedRestore() {
        let storeURL = BlueDiveApp.liveStoreURL
        Task {
            await Task.detached(priority: .userInitiated) {
                try? DatabaseRestore.cancel(liveStoreURL: storeURL)
            }.value
            refreshRestoreState()
        }
    }

    // MARK: - Temporary Files

    /// The app's temporary folder: Quick Look, Share and Save As copies of photos, Quick Look
    /// copies of gear attachments, backup
    /// staging folders (left if the app was stopped during a backup), and files the system
    /// passes through it. Nothing in it is part of the logbook.
    private nonisolated static var temporaryFolder: URL { FileManager.default.temporaryDirectory }

    private func measureTemporaryFiles() async {
        temporaryFilesMeasurement += 1
        let measurement = temporaryFilesMeasurement
        temporaryFilesSize = nil
        let size = await Task.detached(priority: .utility) {
            Self.sizeOfTemporaryFiles()
        }.value
        guard measurement == temporaryFilesMeasurement else { return }
        temporaryFilesSize = size
    }

    /// Deletes everything in the temporary folder. It is a data operation of its own (in
    /// `DataOperationActivity`, so it keeps excluding a backup when the screen is closed and
    /// reopened): a backup builds its archive there.
    private func deleteTemporaryFiles() {
        guard !isDataOperationRunning else { return }
        let activity = activity
        activity.isDeletingTemporaryFiles = true
        // The Quick Look copies go with the rest; a reopened photo or gear attachment finds its
        // copy missing and writes a new one (`QuickLookCopies.copy(for:byteCount:)`).
        Task {
            await Task.detached(priority: .utility) {
                Self.removeTemporaryFiles()
            }.value
            // Measured again by `onChange(of: isTemporaryFilesOperationRunning)`.
            activity.isDeletingTemporaryFiles = false
            refreshRestoreState()
        }
    }

    private nonisolated static func sizeOfTemporaryFiles() -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: temporaryFolder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        // The logbook a restore replaced counts too when Delete temporary files can remove it.
        return total + (DatabaseRestore.deletableReplacedLogbookSize() ?? 0)
    }

    /// Removes each item of the temporary folder (not the folder itself). A file another part
    /// of the app still uses is removed too (e.g. a Share copy in a photo viewer open in another
    /// window, which then has to be shared again); nothing in tmp is part of the logbook. The
    /// logbook a restore replaced goes too (`DatabaseRestore.deleteReplacedLogbook`).
    private nonisolated static func removeTemporaryFiles() {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: temporaryFolder, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? fileManager.removeItem(at: item)
        }
        // Not tmp, but not part of the current logbook either (never while a restore is pending).
        DatabaseRestore.deleteReplacedLogbook()
    }

    // MARK: - Backup

    #if os(iOS)
    private func removeBackupArchive() {
        guard let url = backupArchiveURL else { return }
        Self.removeBackupArchive(at: url)
        backupArchiveURL = nil
        // The archive counted in the size measured when the backup ended.
        Task { await measureTemporaryFiles() }
    }
    #endif

    /// Deletes a backup zip with the folder of its own it was built in (`DatabaseBackup.build`).
    private nonisolated static func removeBackupArchive(at url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// The operations running on this screen, kept outside the view (`DataOperationActivity`).
    private var activity: DataOperationActivity { .shared }

    /// A backup, a photo conversion, an erase, a temporary-files deletion or a photo repair is
    /// running. They exclude each other: an erase or a conversion removes files a backup is
    /// still copying, a backup of a log being erased, converted or repaired would be
    /// incomplete, and the deletion empties tmp, where a backup builds its archive.
    private var isDataOperationRunning: Bool {
        isTemporaryFilesOperationRunning || activity.isRepairingPhotos
    }

    /// The operations after which the temporary files are measured again (a photo repair does
    /// not touch them).
    private var isTemporaryFilesOperationRunning: Bool {
        activity.isBackingUp || activity.photoConversionProgress != nil || activity.isErasing
            || activity.isDeletingTemporaryFiles
    }

    private var isEraseDisabled: Bool { isDataOperationRunning || erasePhase != nil }

    private func backupDatabase() {
        guard !isDataOperationRunning else { return }
        try? modelContext.save()

        guard let storeURL = modelContext.container.configurations.first?.url else {
            backupError = NSLocalizedString("Backup failed: could not locate the database.", bundle: .forAppLanguage(), comment: "")
            return
        }
        buildAndSaveBackup(of: storeURL, fileNamePrefix: "BlueDive-Backup", replacedLogbook: false)
    }

    /// Exports the logbook a restore replaced (`BlueDive Restore/previous`) as an ordinary
    /// backup, which Restore backup can bring back later. Its store is closed (never opened by
    /// the app), so the snapshot is taken from it as from the live store.
    private func exportReplacedLogbook() {
        guard !isDataOperationRunning, pendingRestore == nil else { return }
        let storeURL = DatabaseRestore.previousFolder()
            .appendingPathComponent(BlueDiveApp.liveStoreURL.lastPathComponent)
        buildAndSaveBackup(of: storeURL, fileNamePrefix: "BlueDive-Replaced-Logbook", replacedLogbook: true)
    }

    /// Builds a backup of the store at `storeURL` and offers it in the save dialog.
    private func buildAndSaveBackup(of storeURL: URL, fileNamePrefix: String, replacedLogbook: Bool) {
        isExportingReplacedLogbook = replacedLogbook
        let modelTypes = BlueDiveApp.appModelTypes
        let iCloudOn = UserDefaults.standard.bool(forKey: BlueDiveApp.iCloudSyncEnabledKey)
        let progress = backupProgress
        progress.phase = .preparing
        let activity = activity
        activity.isBackingUp = true

        backupTask = Task {
            defer {
                backupTask = nil
                progress.phase = nil
                activity.isBackingUp = false
            }
            // The copy runs detached; cancelling this task (the screen closing) cancels it too.
            let build = Task.detached(priority: .userInitiated) {
                DatabaseBackup.build(liveStoreURL: storeURL, modelTypes: modelTypes, iCloudSyncEnabled: iCloudOn,
                                     fileNamePrefix: fileNamePrefix) { phase in
                    Task { @MainActor in progress.update(phase) }
                }
            }
            let result = await withTaskCancellationHandler {
                await build.value
            } onCancel: {
                build.cancel()
            }
            if Task.isCancelled {
                if case .success(let backup) = result { Self.removeBackupArchive(at: backup.url) }
                return
            }

            switch result {
            case .failure(.snapshotFailed):
                backupError = NSLocalizedString("Backup failed: could not take a snapshot of the database.", bundle: .forAppLanguage(), value: "Backup failed: could not take a snapshot of the database.", comment: "Database backup error")
            case .failure(.insufficientSpace(let needed)):
                // In the app language (ByteCountFormatter follows the system language).
                let size = needed.localizedFileSize
                backupError = String(format: NSLocalizedString("Backup failed: not enough free space. About %@ is needed.", bundle: .forAppLanguage(), value: "Backup failed: not enough free space. About %@ is needed.", comment: "Database backup error; %@ is a size such as 2.1 GB"), size)
            case .failure(.copyFailed):
                backupError = NSLocalizedString("Backup failed: could not copy database files.", bundle: .forAppLanguage(), comment: "")
            case .failure(.manifestFailed):
                backupError = NSLocalizedString("Backup failed: could not write the backup description.", bundle: .forAppLanguage(), value: "Backup failed: could not write the backup description.", comment: "Database backup error")
            case .failure(.archiveFailed):
                backupError = NSLocalizedString("Backup failed: could not create the archive.", bundle: .forAppLanguage(), comment: "")
            case .failure(.cancelled):
                break
            case .success(let backup):
                #if os(macOS)
                // No caption while the save panel is open; "Saving" while the archive is moved
                // (instant on the same volume) or copied (a full copy to another drive).
                progress.phase = nil
                let savePanel = NSSavePanel()
                savePanel.title = NSLocalizedString("Save Backup", bundle: .forAppLanguage(), comment: "")
                savePanel.nameFieldStringValue = backup.name
                savePanel.allowedContentTypes = [.zip]
                savePanel.canCreateDirectories = true
                if savePanel.runModal() == .OK, let destination = savePanel.url {
                    progress.phase = .saving
                    // Moved, else copied, off the main thread.
                    let saved = await Task.detached(priority: .userInitiated) {
                        let fm = FileManager.default
                        try? fm.removeItem(at: destination)
                        return (try? fm.moveItem(at: backup.url, to: destination)) != nil
                            || (try? fm.copyItem(at: backup.url, to: destination)) != nil
                    }.value
                    if !saved {
                        backupError = NSLocalizedString("Backup failed: could not save the backup file.", bundle: .forAppLanguage(), value: "Backup failed: could not save the backup file.", comment: "Database backup error: the archive could not be written where the user chose")
                    }
                }
                Self.removeBackupArchive(at: backup.url)
                #else
                // The archive is moved where the user saves it; its folder is deleted once the
                // dialog is done.
                backupArchiveURL = backup.url
                showBackupMover = true
                #endif
            }
        }
    }

    /// The caption shown under the Backup button while a backup is being built.
    private func backupPhaseText(_ phase: DatabaseBackup.Phase) -> String {
        switch phase {
        case .preparing:
            return NSLocalizedString("Preparing backup…", bundle: .forAppLanguage(), value: "Preparing backup…", comment: "Database backup progress")
        case .copyingFiles(let done, let total):
            return String(format: NSLocalizedString("Copying photos… %@ / %@", bundle: .forAppLanguage(), value: "Copying photos… %@ / %@", comment: "Database backup progress: files copied / total"),
                          Double(done).localizedString(decimals: 0), Double(total).localizedString(decimals: 0))
        case .compressing:
            return NSLocalizedString("Compressing backup…", bundle: .forAppLanguage(), value: "Compressing backup…", comment: "Database backup progress")
        case .saving:
            return NSLocalizedString("Saving backup…", bundle: .forAppLanguage(), value: "Saving backup…", comment: "Database backup progress (macOS): the archive is written where the user chose")
        }
    }

    // MARK: - Convert Legacy Photos

    private func convertAllLegacyPhotos() {
        guard !isDataOperationRunning else { return }
        let activity = activity
        activity.photoConversionProgress = (0, 0)
        Task {
            let summary = await PhotoImporter.convertAllLegacyPhotos(container: modelContext.container) { done, total in
                activity.photoConversionProgress = (done, total)
            }
            activity.photoConversionProgress = nil
            // No list refresh: a dive's photos only change format, so its photo badge is the same.
            photoConversionSummary = summary
        }
    }

    // MARK: - Repair Photos

    private func repairPhotos() {
        guard !isDataOperationRunning else { return }
        let activity = activity
        activity.isRepairingPhotos = true
        Task {
            let summary = await PhotoImporter.repairUnlinkedPhotos(container: modelContext.container)
            activity.isRepairingPhotos = false
            // Photos put back change their dives' photo badges. A dive deleted during the run
            // is skipped: reading a deleted dive crashes.
            for diveID in summary.relinkedDiveIDs {
                if let dive = store.liveDive(id: diveID) { store.commit(dive, affects: .rowBadges) }
            }
            lastPhotoRepairSummary = summary
            photoRepairSummary = summary
        }
    }

    /// "Photos Repaired" only when a photo was put back on its dive.
    private var photoRepairTitle: Text {
        guard let summary = lastPhotoRepairSummary else { return Text("Photos Repaired") }
        if summary.foundNothing { return Text("No Photos to Repair") }
        return summary.relinked > 0 ? Text("Photos Repaired") : Text("Photo Repair")
    }

    private func photoRepairMessage(_ summary: PhotoImporter.RepairSummary) -> String {
        if summary.foundNothing {
            return NSLocalizedString("Every photo is on its dive.", bundle: .forAppLanguage(), value: "Every photo is on its dive.", comment: "Photo repair result when no photo had lost its dive")
        }
        var lines: [String] = []
        if summary.relinked > 0 {
            lines.append(String(format: NSLocalizedString("Photos put back on their dive: %@", bundle: .forAppLanguage(), value: "Photos put back on their dive: %@", comment: "Photo repair summary line: photos linked to their dive again"), Double(summary.relinked).localizedString(decimals: 0)))
        }
        if !summary.leftIDs.isEmpty {
            lines.append(String(format: NSLocalizedString("Photos that could not be put back: %@", bundle: .forAppLanguage(), value: "Photos that could not be put back: %@", comment: "Photo repair summary line: photos without a dive link whose dive is missing, ambiguous, or already shows the same photo"), Double(summary.leftIDs.count).localizedString(decimals: 0)))
            lines.append("")
            lines.append(NSLocalizedString("Their dive is not in this logbook, several dives share its identifier, or the dive already shows the same photo. You can delete them, or keep them.", bundle: .forAppLanguage(), value: "Their dive is not in this logbook, several dives share its identifier, or the dive already shows the same photo. You can delete them, or keep them.", comment: "Photo repair: why some photos could not be put back on their dive, and that they can be deleted or kept"))
        }
        return lines.joined(separator: "\n")
    }

    private func deleteUnlinkedPhotos(_ ids: [PersistentIdentifier]) {
        guard !isDataOperationRunning else { return }
        let activity = activity
        activity.isRepairingPhotos = true
        Task {
            let result = await PhotoImporter.deleteUnlinkedPhotos(ids, container: modelContext.container)
            activity.isRepairingPhotos = false
            // Deleted photos were on no dive (no badge changes); a photo put back instead
            // changes its dive's badge.
            for diveID in result.relinkedDiveIDs {
                if let dive = store.liveDive(id: diveID) { store.commit(dive, affects: .rowBadges) }
            }
        }
    }

    // MARK: - Erase All Data

    /// Whether no record of a model with external storage is left (after the erase).
    private static func hasNoExternalStorageRecords(in context: ModelContext) -> Bool {
        ((try? context.fetchCount(FetchDescriptor<Dive>())) ?? 1) == 0
            && ((try? context.fetchCount(FetchDescriptor<DivePhotoOriginal>())) ?? 1) == 0
            && ((try? context.fetchCount(FetchDescriptor<DivePhotoThumbnail>())) ?? 1) == 0
            && ((try? context.fetchCount(FetchDescriptor<SpeciesImage>())) ?? 1) == 0
            && ((try? context.fetchCount(FetchDescriptor<GearAttachmentFile>())) ?? 1) == 0
            && ((try? context.fetchCount(FetchDescriptor<GearAttachmentThumbnail>())) ?? 1) == 0
    }

    /// Deletes the external-storage files left by the erase. Only files last modified before the
    /// erase began are removed: a file written meanwhile (a record arriving from iCloud during
    /// the erase) is kept.
    private nonisolated static func removeExternalFiles(in folder: URL, olderThan date: Date) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else { return }
        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified < date else { continue }
            try? fm.removeItem(at: file)
        }
    }

    private func eraseAllData() {
        guard !isDataOperationRunning, erasePhase == nil else { return }
        let activity = activity
        activity.isErasing = true
        erasePhase = .erasing

        let eraseStarted = Date()
        Task {
            var errors: [String] = []
            var externalDataFolder: URL?

            await MainActor.run {
                do { try modelContext.delete(model: Dive.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<Dive>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("Dive: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: MarineSight.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<MarineSight>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("MarineSight: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: DivePhoto.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<DivePhoto>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("DivePhoto: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: Species.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<Species>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("Species: \(e.localizedDescription)") }
                }
                // A batch delete skips delete rules: the image records are deleted explicitly.
                do { try modelContext.delete(model: DivePhotoThumbnail.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<DivePhotoThumbnail>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("DivePhotoThumbnail: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: DivePhotoOriginal.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<DivePhotoOriginal>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("DivePhotoOriginal: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: SpeciesImage.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<SpeciesImage>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("SpeciesImage: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: GearAttachment.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<GearAttachment>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("GearAttachment: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: GearAttachmentFile.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<GearAttachmentFile>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("GearAttachmentFile: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: GearAttachmentThumbnail.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<GearAttachmentThumbnail>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("GearAttachmentThumbnail: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: Gear.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<Gear>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("Gear: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: Certification.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<Certification>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("Certification: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: DivingInsurance.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<DivingInsurance>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("DivingInsurance: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: TankTemplate.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<TankTemplate>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("TankTemplate: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: GearGroup.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<GearGroup>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("GearGroup: \(e.localizedDescription)") }
                }
                do { try modelContext.delete(model: DeviceFingerprint.self) } catch {
                    do { try modelContext.fetch(FetchDescriptor<DeviceFingerprint>()).forEach { modelContext.delete($0) }
                    } catch let e { errors.append("DeviceFingerprint: \(e.localizedDescription)") }
                }
                do {
                    try modelContext.save()
                } catch {
                    errors.append("Save: \(error.localizedDescription)")
                }
                // A batch delete removes rows without their external-storage files (photo
                // originals, large images, legacy photo arrays). Once nothing that stores such
                // files is left, the files are unreferenced and are removed below.
                if errors.isEmpty, Self.hasNoExternalStorageRecords(in: modelContext),
                   let storeURL = modelContext.container.configurations.first?.url {
                    externalDataFolder = storeURL.deletingLastPathComponent()
                        .appendingPathComponent(DatabaseRestore.supportFolderName(forStoreAt: storeURL))
                        .appendingPathComponent("_EXTERNAL_DATA")
                }
            }
            if let externalDataFolder {
                await Task.detached(priority: .utility) {
                    Self.removeExternalFiles(in: externalDataFolder, olderThan: eraseStarted)
                }.value
            }
            // The temporary copies dive photos and gear attachments were opened from in Quick Look.
            QuickLookCopies.removeAll()
            // A prepared restore would bring the backup back at the next launch, and the logbook a
            // restore replaced is still this device's data: both go with the rest. Off the main
            // thread: the replaced logbook can hold gigabytes of photos.
            await Task.detached(priority: .utility) { DatabaseRestore.eraseAll() }.value

            NotificationManager.shared.cancelAllNotifications()
            NotificationManager.shared.clearAllCatchUpMarkers()
            await NotificationManager.shared.clearBadge()
            UserDefaults.standard.removeObject(forKey: DiverFilter.storageKey)
            UserDefaults.standard.removeObject(forKey: "lastMilestoneNotified")

            let shared = UserDefaults(suiteName: "group.app.bluedive.universal")
            shared?.set(0, forKey: "totalDiveCount")
            shared?.set(0, forKey: "totalMinutesUnderwater")
            shared?.set(0.0, forKey: "maxDepthMeters")
            shared?.set(0, forKey: "longestDiveMinutes")
            shared?.removeObject(forKey: "mostRecentDiveDate")
            shared?.removeObject(forKey: "diverNames")
            shared?.removeObject(forKey: "diveCountByDiver")
            shared?.removeObject(forKey: "totalMinutesByDiver")
            shared?.removeObject(forKey: "maxDepthMetersByDiver")
            shared?.removeObject(forKey: "longestDiveMinutesByDiver")
            shared?.removeObject(forKey: "mostRecentDiveDateByDiver")
            WidgetCenter.shared.reloadTimelines(ofKind: "DiveCountWidget")
            WidgetCenter.shared.reloadTimelines(ofKind: "DiverStatsWidget")
            WidgetCenter.shared.reloadTimelines(ofKind: "DaysSinceLastDiveWidget")

            await MainActor.run {
                activity.isErasing = false
                erasePhase = .done(errorCount: errors.count)
                refreshRestoreState()
            }
        }
    }
}


/// The phase of the backup being built, updated from the background copy.
@MainActor @Observable
private final class BackupProgress {
    var phase: DatabaseBackup.Phase?

    /// Applies an update from the copy. Updates hop to the main actor in separate tasks, so they
    /// can arrive out of order: the phase never goes back (preparing → copying → compressing),
    /// an older file count never replaces a newer one, and nothing arrives after the backup has
    /// ended or reached the save panel (`phase` nil).
    func update(_ new: DatabaseBackup.Phase) {
        guard let current = phase else { return }
        if new == .preparing, current != .preparing { return }
        if case .copyingFiles(let done, _) = new, case .copyingFiles(let shown, _) = current, done < shown { return }
        if case .copyingFiles = new, case .compressing = current { return }
        phase = new
    }
}

/// The backup, photo conversion and erase in progress, shared by every instance of the Data
/// Management screen: a conversion and an erase keep running when the screen is closed (only a
/// backup is cancelled), so a reopened screen must still see them and keep the other actions off.
@MainActor @Observable
private final class DataOperationActivity {
    static let shared = DataOperationActivity()

    var isBackingUp = false
    /// (dives processed, total) while converting legacy photos.
    var photoConversionProgress: (Int, Int)?
    var isErasing = false
    /// Delete temporary files is emptying tmp, where a backup builds its archive.
    var isDeletingTemporaryFiles = false
    /// Repair photos is linking photos to their dives, or deleting the ones it could not.
    var isRepairingPhotos = false
}

/// The backup folder picked for a restore, presented in `RestorePrepareSheet`.
private struct PickedRestoreFolder: Identifiable {
    let id = UUID()
    let url: URL
}
