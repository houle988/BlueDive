import SwiftUI
import SwiftData
import OSLog
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Prepares a restore from an unzipped backup folder (Settings → Data Management → Restore
/// backup): copies the backup once and makes its clean copy (`DatabaseRestore.prepareCandidate`,
/// which also checks it opens and migrates), shows what it holds, asks the user to confirm the
/// other devices and iCloud are ready, then makes it the pending restore (`commitCandidate`). The restore itself runs at the next launch, in restore mode
/// (`RestoreModeView`), while the database is closed.
struct RestorePrepareSheet: View {
    let folderURL: URL
    /// Called once the restore is staged.
    var onStaged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private static let logger = Logger(subsystem: "com.bluedive.app", category: "Restore")

    private enum Phase {
        case loading
        /// The backup is copied and migrated to the current model (its clean copy is made).
        case checking
        case notABackup
        /// The backup does not open or migrate (damaged, or a model this version cannot read).
        case unreadable
        /// Some of the backup's photos and files could not be copied (e.g. not downloaded).
        case missingFiles
        case newerVersion
        case notEnoughSpace(needed: Int64)
        case ready(RestoreSource, DatabaseRestore.Candidate)
        case staging
        case staged
        case failed
    }

    @State private var phase: Phase = .loading
    @State private var otherDevicesReady = false
    @State private var iCloudDataDeleted = false
    /// The current run of `load()`: a run started again by SwiftUI supersedes the earlier one,
    /// whose result is then ignored (its candidate discarded).
    @State private var loadRun: UUID?
    @State private var showOtherDevicesHelp = false
    /// The candidate was made the pending restore: it must not be discarded when the sheet closes.
    @State private var committed = false
    /// The current run's copy control, read on a timer for the progress line and the details.
    @State private var progressControl: RestoreCopyControl?
    /// What the details report about the backup (set once it is located).
    @State private var backupInfo: RestoreDiagnostics.BackupInfo?
    @State private var showDetails = false
    @State private var detailsText = ""
    /// When the sheet opened: the details list the restore log lines written since.
    @State private var openedAt = Date()

    private var iCloudSyncEnabled: Bool { BlueDiveApp.isICloudSyncEnabled }

    var body: some View {
        NavigationStack {
            Form {
                content
            }
            .groupedFormStyleOnMac()
            .navigationTitle("Restore Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                        .disabled(isStaging)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if case .staged = phase {
                        Button("Done") { dismiss() }
                    } else {
                        Button("Prepare Restore") { stage() }
                            .disabled(!canStage)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isStaging)
        .sheet(isPresented: $showOtherDevicesHelp) {
            RestoreOtherDevicesHelpView()
                .standardSheetPresentation()
        }
        // Closing the sheet cancels this task, which stops the copy between files; the candidate
        // is then discarded (`load`), or here once it is complete but not committed.
        .task { await load() }
        .onDisappear {
            if !committed, case .ready(_, let candidate) = phase {
                Task.detached(priority: .utility) { DatabaseRestore.discardCandidate(candidate.id) }
                // Should the sheet appear again (a disappear without dismissal), its `.task`
                // prepares the backup again instead of showing a deleted candidate.
                phase = .loading
            }
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Reading the backup…")
                }
            }
            // This step can wait too (the manifest's download, a cancelled run finishing).
            detailsSection
        case .checking:
            Section {
                // Read on a timer: the copy loop updates its status without waking the view.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 12) {
                        ProgressView()
                        progressText(progressControl?.status, now: context.date)
                    }
                }
            }
            detailsSection
        case .unreadable:
            problem(Text("The backup could not be read. Your logbook was not changed."))
            detailsSection
        case .missingFiles:
            problem(Text("Some of the backup's photos and files could not be read. If the backup is in iCloud Drive, make sure it is fully downloaded (in Files or the Finder), then try again. Your logbook was not changed."))
            detailsSection
        case .notABackup:
            problem(Text("This folder is not a BlueDive backup. Unzip the backup first, then choose the “BlueDive Backup” folder."))
        case .newerVersion:
            problem(Text("This backup was made with a newer version of BlueDive. Update BlueDive, then try again."))
        case .notEnoughSpace(let needed):
            problem(Text(verbatim: String(format: NSLocalizedString("Not enough free space to restore this backup. About %@ is needed.", bundle: .forAppLanguage(), value: "Not enough free space to restore this backup. About %@ is needed.", comment: "Restore backup error; %@ is a size such as 2.1 GB"), needed.localizedFileSize)))
            detailsSection
        case .failed:
            problem(Text("The backup could not be copied. Your logbook was not changed."))
            detailsSection
        case .ready(let source, let candidate):
            backupSection(source, counts: candidate.report.entityCounts)
            checklistSection
        case .staging:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Copying the backup…")
                }
            }
        case .staged:
            stagedSection
        }
    }

    /// The step the preparation is in, with its counts and the time spent where it may wait.
    private func progressText(_ status: RestorePreparationStatus?, now: Date) -> Text {
        guard let status else { return Text("Checking the backup…") }
        switch status.step {
        case .starting:
            return Text("Checking the backup…")
        case .copying:
            let number = Double(status.filesCopied + 1).localizedString(decimals: 0)
            let total = Double(status.fileCount).localizedString(decimals: 0)
            // A file that has not started after a few seconds: its storage service is still
            // providing it (downloading it), or not at all.
            if let started = status.fileStartedAt, now.timeIntervalSince(started) >= Self.waitingNoticeSeconds {
                return Text(verbatim: String(format: NSLocalizedString(
                    "Waiting for iCloud Drive or another storage service to provide file %1$@ of %2$@ (%3$@)…",
                    bundle: .forAppLanguage(),
                    value: "Waiting for iCloud Drive or another storage service to provide file %1$@ of %2$@ (%3$@)…",
                    comment: "Restore backup progress; %1$@ and %2$@ are numbers, %3$@ the time waited such as 0:45"),
                    number, total, RestoreDiagnostics.elapsedText(now.timeIntervalSince(started))))
            }
            return Text(verbatim: String(format: NSLocalizedString(
                "Copying the backup: %1$@ of %2$@ files",
                bundle: .forAppLanguage(), value: "Copying the backup: %1$@ of %2$@ files",
                comment: "Restore backup progress; %1$@ and %2$@ are numbers"),
                Double(status.filesCopied).localizedString(decimals: 0), total))
        case .checking:
            let elapsed = status.checkStartedAt.map { now.timeIntervalSince($0) } ?? 0
            return Text(verbatim: String(format: NSLocalizedString(
                "Checking the database… (%@)",
                bundle: .forAppLanguage(), value: "Checking the database… (%@)",
                comment: "Restore backup progress; %@ is the time spent such as 0:45"),
                RestoreDiagnostics.elapsedText(elapsed)))
        }
    }

    /// How long a file may take to start before the sheet says it is waiting for its storage.
    private static let waitingNoticeSeconds: TimeInterval = 10

    /// The restore details: system and app versions, where the backup is, its progress and the
    /// restore log lines since the sheet opened, to send to the developer. No dive data.
    private var detailsSection: some View {
        Section {
            DisclosureGroup("Details", isExpanded: $showDetails) {
                Text(verbatim: detailsText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button {
                    Task {
                        await refreshDetails()
                        copyToPasteboard(detailsText)
                    }
                } label: {
                    Label("Copy Details", systemImage: "doc.on.doc")
                        .accentLabelOnMac()
                }
                .listRowButton()
            }
        } footer: {
            Text("If the restore does not finish, copy these details and send them to the developer. They contain no dive data.")
        }
        // Refreshed while shown, so a preparation that is still running keeps its log current.
        .task(id: showDetails) {
            while showDetails, !Task.isCancelled {
                await refreshDetails()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refreshDetails() async {
        let since = openedAt
        let lines = await Task.detached(priority: .utility) { RestoreDiagnostics.logLines(since: since) }.value
        detailsText = RestoreDiagnostics.report(phase: phaseName, backup: backupInfo,
                                                status: progressControl?.status, logLines: lines, since: since)
    }

    /// The phase in the details (English, like the log lines).
    private var phaseName: String {
        switch phase {
        case .loading: "reading"
        case .checking: "checking"
        case .notABackup: "not a backup"
        case .unreadable: "unreadable"
        case .missingFiles: "missing files"
        case .newerVersion: "newer version"
        case .notEnoughSpace: "not enough space"
        case .ready: "ready"
        case .staging: "staging"
        case .staged: "staged"
        case .failed: "failed"
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    private func problem(_ text: Text) -> some View {
        Section {
            Label {
                text
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func backupSection(_ source: RestoreSource, counts: [String: Int]?) -> some View {
        Section {
            RestoreBackupSummaryRows(createdAt: source.manifest?.createdAt, appVersion: source.manifest?.app.version,
                                     entityCounts: counts, totalBytes: source.totalBytes)
        } header: {
            Text("Backup")
        } footer: {
            if source.manifest == nil {
                Text("A backup made with an earlier version of BlueDive: its date and version are not recorded.")
            }
        }
    }

    private var checklistSection: some View {
        Section {
            Toggle("BlueDive and its data are deleted from my other devices.",
                   isOn: $otherDevicesReady)
                .fullWidthSwitch()
            Button { showOtherDevicesHelp = true } label: {
                Text("How to delete it on your other devices")
                    .accentLabelOnMac()
            }
            .listRowButton()
            if iCloudSyncEnabled {
                Toggle("I will delete BlueDive's data from iCloud before opening BlueDive again.",
                       isOn: $iCloudDataDeleted)
                    .fullWidthSwitch()
            }
        } header: {
            Text("Before You Start")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("A device that keeps its old logbook can send it back to iCloud and mix it with the restored one.")
                Text("The logbook on this device is replaced by the backup at the next launch. BlueDive keeps the replaced logbook on this device.")
                RestoreICloudFooterText(iCloudSyncEnabled: iCloudSyncEnabled)
            }
        }
    }

    @ViewBuilder
    private var stagedSection: some View {
        Section {
            Label {
                Text("The restore is ready.")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                #if os(macOS)
                Text("Quit BlueDive (BlueDive → Quit BlueDive).")
                #else
                Text("Close BlueDive: swipe it away in the app switcher (Exposé on iPad).")
                #endif
                if iCloudSyncEnabled {
                    Text("Delete BlueDive's data from iCloud.")
                }
                Text("Open BlueDive again: it restores the backup.")
                Text("Changes made in BlueDive until then are not kept.")
            }
        }
        #if os(macOS)
        Section {
            Button {
                // A sheet still attached to the window keeps the app from quitting: close it,
                // then quit once it is gone.
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    NSApp.terminate(nil)
                }
            } label: {
                Text("Quit BlueDive")
                    .accentLabelOnMac()
            }
            .listRowButton()
        }
        #endif
    }

    // MARK: Actions

    private var isStaging: Bool {
        if case .staging = phase { return true }
        return false
    }

    private var canStage: Bool {
        guard case .ready = phase else { return false }
        return otherDevicesReady && (iCloudDataDeleted || !iCloudSyncEnabled)
    }

    private func load() async {
        // SwiftUI can cancel the `.task` and start it again while the sheet stays up. A run
        // cancelled while it was reading or checking the backup is then started again from the
        // beginning (an earlier version stayed on "Checking the backup…" with nothing running).
        switch phase {
        case .loading, .checking: break
        default: return
        }
        let run = UUID()
        if loadRun != nil { Self.logger.notice("Restore: preparation started again") }
        loadRun = run
        phase = .loading
        // A run started again waits until the cancelled one has returned: a database check
        // runs to its end, and its copies on disk would make the free-space check fail.
        if let previous = progressControl {
            while previous.isRunning {
                try? await Task.sleep(for: .milliseconds(200))
                guard loadRun == run, !Task.isCancelled else { return }
            }
        }
        let control = RestoreCopyControl()
        progressControl = control
        let accessing = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessing { folderURL.stopAccessingSecurityScopedResource() }
        }
        let folder = folderURL
        let modelTypes = BlueDiveApp.appModelTypes
        let currentBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        // Off the cooperative pool and cancelled with this task: the manifest's coordinated
        // read may wait for its file provider.
        let located: (Phase, RestoreSource?, RestoreDiagnostics.BackupInfo?)
        do {
            located = try await DatabaseRestore.runOffPool(control: control) {
                guard let source = DatabaseRestore.locateBackup(in: folder, control: control) else { return (Phase.notABackup, nil, nil) }
                // Only the located backup folder is scanned for the details, never the picked folder
                // (which could be a large folder that is not a backup).
                var located = RestoreDiagnostics.backupInfo(of: source.folder)
                located.add(source)
                // A manifest that exists but cannot be read: refused, never taken for a format 1
                // backup (which would skip the newer-build and file-count checks).
                if source.manifestNotDelivered { return (.missingFiles, nil, located) }
                if source.manifestUnreadable { return (.unreadable, nil, located) }
                if DatabaseRestore.isFromNewerBuild(source.manifest, currentBuild: currentBuild) { return (.newerVersion, nil, located) }
                let needed = DatabaseRestore.spaceNeeded(for: source)
                if let available = DatabaseRestore.availableSpace(), available < needed {
                    return (.notEnoughSpace(needed: needed), nil, located)
                }
                return (.checking, source, located)
            }
        } catch {
            // Only a cancellation throws here (the sheet closed or the run was superseded).
            return
        }
        // Superseded by a newer run, or closed while the backup was being located: nothing has
        // been copied yet, and the phase stays `.loading` for a run started again.
        guard loadRun == run, !Task.isCancelled else { return }
        backupInfo = located.2
        guard let source = located.1 else {
            phase = located.0
            return
        }
        phase = .checking
        // The one copy and migration of the backup: a backup that does not open or migrate is
        // refused now, before the user deletes anything on the other devices or in iCloud. Its
        // record counts are the ones the restore puts back. Cancelling this task (the sheet
        // closed) stops the copy at once, also while a file provider is still downloading a file.
        let result: Result<DatabaseRestore.Candidate, Error>
        do {
            result = .success(try await DatabaseRestore.prepareCandidateInBackground(source, modelTypes: modelTypes,
                                                                                     control: control))
        } catch {
            result = .failure(error)
        }
        let isCurrent = loadRun == run && !Task.isCancelled
        switch result {
        case .success(let candidate) where isCurrent:
            phase = .ready(source, candidate)
        case .success(let candidate):
            // Completed just as the sheet closed or the run was superseded: not kept.
            await Task.detached(priority: .utility) { DatabaseRestore.discardCandidate(candidate.id) }.value
            resetIfCancelled(run)
        case .failure(DatabaseRestore.CandidateFailure.missingExternalFiles) where isCurrent:
            phase = .missingFiles
        case .failure where isCurrent:
            phase = .unreadable
        case .failure:
            // A failed or cancelled preparation leaves nothing behind (`prepareCandidate`).
            resetIfCancelled(run)
        }
    }

    /// A cancelled run that is still the current one goes back to `.loading`, so a `.task`
    /// started again prepares the backup again instead of finding `.checking` with no work.
    private func resetIfCancelled(_ run: UUID) {
        if loadRun == run { phase = .loading }
    }

    private func stage() {
        guard canStage, case .ready(let source, let candidate) = phase else { return }
        phase = .staging
        Task {
            let staged = await Task.detached(priority: .userInitiated) {
                (try? DatabaseRestore.commitCandidate(candidate, source: source)) != nil
            }.value
            committed = staged
            phase = staged ? .staged : .failed
            if staged { onStaged() }
        }
    }
}

// MARK: - Restore Details

/// The diagnostic details the Restore Backup sheet offers to copy. Written in English, like the
/// log lines they include: they are read by the developer, not shown as interface text. They
/// hold no dive data and no paths; a logged system error message may name a backup file.
nonisolated enum RestoreDiagnostics {

    /// Where the picked backup is, and what it holds.
    struct BackupInfo: Sendable {
        /// Whether the folder is in iCloud Drive; nil when the system does not say.
        var isICloudDrive: Bool?
        /// Files iCloud Drive has not downloaded to this device yet (placeholders included).
        var notDownloaded = 0
        /// "internal", "external", "network" or "unknown".
        var volume = "unknown"
        var fileCount = 0
        var hasManifest: Bool?
        var manifestFiles: Int?
        var totalBytes: Int64?

        mutating func add(_ source: RestoreSource) {
            hasManifest = source.manifest != nil
            manifestFiles = source.manifest.map { $0.store.externalFileCount }
            totalBytes = source.totalBytes
        }
    }

    /// Reads, without downloading anything, where `folder` is and how many of its files are
    /// not downloaded. The caller holds the folder's security scope.
    static func backupInfo(of folder: URL) -> BackupInfo {
        var info = BackupInfo()
        let folderKeys: Set<URLResourceKey> = [.isUbiquitousItemKey, .volumeIsInternalKey, .volumeIsLocalKey]
        if let values = try? folder.resourceValues(forKeys: folderKeys) {
            info.isICloudDrive = values.isUbiquitousItem
            if values.volumeIsLocal == false {
                info.volume = "network"
            } else if let isInternal = values.volumeIsInternal {
                info.volume = isInternal ? "internal" : "external"
            }
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            return info
        }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            guard url.lastPathComponent != ".DS_Store" else { continue }
            info.fileCount += 1
            // `.downloaded` is a local copy with a newer version on the server: it is on this
            // device, so only `.notDownloaded` files and placeholders count.
            if DatabaseRestore.realName(ofPlaceholder: url.lastPathComponent) != nil
                || values.ubiquitousItemDownloadingStatus == .notDownloaded {
                info.notDownloaded += 1
            }
        }
        return info
    }

    /// A restore log line and the seconds since the sheet opened.
    struct LogLine: Sendable {
        var seconds: TimeInterval?
        var message: String
    }

    /// The restore log lines (`com.bluedive.app`, category Restore) this process wrote since
    /// `date`.
    static func logLines(since date: Date) -> [LogLine] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(format: "subsystem == %@ AND category == %@", "com.bluedive.app", "Restore")
            let entries = try store.getEntries(at: store.position(date: date), matching: predicate)
            return entries.compactMap { $0 as? OSLogEntryLog }.map {
                LogLine(seconds: $0.date.timeIntervalSince(date), message: $0.composedMessage)
            }
        } catch {
            return [LogLine(message: "(log not available: \(error.localizedDescription))")]
        }
    }

    /// A time spent as minutes and seconds, e.g. "0:45" or "12:03".
    static func elapsedText(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(max(seconds, 0))).formatted(.time(pattern: .minuteSecond))
    }

    /// A count in the region's number format (thousands separator).
    @MainActor
    private static func count(_ value: Int) -> String {
        Double(value).localizedString(decimals: 0)
    }

    @MainActor
    static func report(phase: String, backup: BackupInfo?, status: RestorePreparationStatus?,
                       logLines: [LogLine], since: Date) -> String {
        var lines: [String] = ["BlueDive restore details"]
        let bundle = Bundle.main.infoDictionary
        let version = bundle?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle?["CFBundleVersion"] as? String ?? "?"
        lines.append("App: \(version) (\(build))")
        #if os(macOS)
        lines.append("System: macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        #else
        lines.append("System: \(UIDevice.current.model), \(UIDevice.current.systemName) \(ProcessInfo.processInfo.operatingSystemVersionString)")
        #endif
        lines.append("Phase: \(phase)")
        if let backup {
            let iCloud = backup.isICloudDrive.map { $0 ? "yes" : "no" } ?? "unknown"
            lines.append("Backup location: iCloud Drive \(iCloud), volume \(backup.volume)")
            lines.append("Files in folder: \(count(backup.fileCount)), not downloaded \(count(backup.notDownloaded))")
            if let hasManifest = backup.hasManifest {
                let listed = backup.manifestFiles.map { ", external files listed \(count($0))" } ?? ""
                lines.append("Manifest: \(hasManifest ? "yes" : "no")\(listed)")
            }
            if let bytes = backup.totalBytes { lines.append("Backup size: \(bytes.localizedFileSize)") }
        }
        if let status {
            let now = Date()
            switch status.step {
            case .starting:
                lines.append("Step: starting")
            case .copying:
                var copying = "Step: copying, \(count(status.filesCopied)) of \(count(status.fileCount)) files"
                if let started = status.fileStartedAt {
                    copying += ", current file waiting \(elapsedText(now.timeIntervalSince(started)))"
                }
                lines.append(copying)
            case .checking:
                lines.append("Step: database check, \(elapsedText(status.checkStartedAt.map { now.timeIntervalSince($0) } ?? 0))")
            }
            if let seconds = status.copySeconds { lines.append("Copy took: \(elapsedText(seconds))") }
            if let seconds = status.checkSeconds { lines.append("Database check took: \(elapsedText(seconds))") }
        }
        lines.append("Since the sheet opened: \(elapsedText(Date().timeIntervalSince(since)))")
        lines.append("Log:")
        if logLines.isEmpty { lines.append("(no restore log lines)") }
        for line in logLines {
            if let seconds = line.seconds {
                lines.append("+\(seconds.localizedString(decimals: 1, minDecimals: 1)) s  \(line.message)")
            } else {
                lines.append(line.message)
            }
        }
        return lines.joined(separator: "\n")
    }
}
