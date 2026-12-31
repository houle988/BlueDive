import Foundation
import CLibDiveComputer

/// One connect-and-download, run on a dedicated thread (libdivecomputer blocks for
/// seconds at a time and is not thread-safe per context/device). Every libdivecomputer
/// object is created, used and freed on that thread; teardown always completes before
/// the event stream ends, so no C pointer outlives the session.
final class DeviceSession: @unchecked Sendable {

    let request: SessionRequest
    private let link: any SessionLink
    private let continuation: AsyncThrowingStream<SessionEvent, any Error>.Continuation

    private let stateLock = NSLock()
    private var cancelled = false
    /// Set when the device reported a backup serial: makes libdivecomputer's cancel check
    /// stop the download step before its next command (the manifest request), without cutting
    /// the link as a user cancel does. Cleared before the clock is set.
    private var stoppingForBackup = false
    /// The cancel callback refused a command because of the backup stop (not a user cancel):
    /// from then on libdivecomputer's errors and warnings only report that refusal (a refused
    /// command never reaches the link, and every later one goes through the same check), so
    /// they are logged as expected information, not errors.
    private var backupRefused = false
    private var finished = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []

    // Session-thread state
    private var device: OpaquePointer?
    private var openedPair: (family: DeviceFamily, model: UInt32)?
    private var libraryName = ""
    private var identity: DeviceIdentity?
    private var storedFingerprint: Data?
    private var lastProgress = Date.distantPast
    /// Every progress event, for the dive count of the families whose backend sets it.
    private var expectedDiveCount = ExpectedDiveCount()
    /// The first dive reached the callback: the dive count was sent (or not available).
    private var expectedDivesChecked = false
    #if DEBUG
    /// `SessionRequest.simulatedTimeoutAfterDives` stopped the download.
    private var simulatedTimeoutReached = false
    #endif
    private var logCount = 1
    private var hasNewDives = false
    private var fingerprintMatched = false
    private var cutoffReached = false
    private var newestFingerprint: Data?
    /// The device reported a serial in `request.backupSerials`.
    private var isBackupComputer = false
    /// A backup computer's backend delivered a dive despite the stop (it did not check the
    /// cancel flag before its next command, e.g. after a libdivecomputer update).
    private var backupReachedDive = false

    init(request: SessionRequest, link: any SessionLink,
         continuation: AsyncThrowingStream<SessionEvent, any Error>.Continuation) {
        self.request = request
        self.link = link
        self.continuation = continuation
    }

    // MARK: - Control (any thread)

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "app.bluedive.divecomputer.session"
        thread.qualityOfService = .userInitiated
        thread.stackSize = 1 << 20
        thread.start()
    }

    var isCancelled: Bool { stateLock.withLock { cancelled } }

    /// What libdivecomputer's cancel callback reads: a user cancel or the backup stop.
    fileprivate var shouldStopLibrary: Bool {
        stateLock.withLock {
            if cancelled { return true }
            if stoppingForBackup { backupRefused = true; return true }
            return false
        }
    }

    /// libdivecomputer's messages are expected while the backup stop refuses its commands.
    fileprivate var libraryMessagesExpected: Bool { stateLock.withLock { stoppingForBackup && backupRefused } }

    /// Torn down: every libdivecomputer object and the connection are released.
    var isFinished: Bool { stateLock.withLock { finished } }

    /// Cancels and returns once teardown is complete.
    func cancel() async {
        stateLock.withLock { cancelled = true }
        link.cancel()
        await waitUntilFinished()
    }

    func waitUntilFinished() async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let done = stateLock.withLock { () -> Bool in
                if finished { return true }
                finishWaiters.append(waiter)
                return false
            }
            if done { waiter.resume() }
        }
    }

    /// Families whose libdivecomputer backend never calls `device_is_cancelled`, so a backup
    /// computer stops only at its first dive (`Docs/DECISIONS.md` L11). Neither can set its clock
    /// over BLE. Re-check at every libdivecomputer sync (`UPSTREAM.md`, step 10).
    static let familiesWithoutCancelCheck: Set<DeviceFamily> = [.cressiGoa, .pelagicI330R]

    // MARK: - Session thread

    private func run() {
        let result = Result { () throws(SessionError) -> DownloadOutcome in try download() }
        // Teardown is complete here: mark the session finished before its stream ends, so a
        // caller starting the next session as soon as it sees the end is not refused as busy.
        let waiters = stateLock.withLock { () -> [CheckedContinuation<Void, Never>] in
            finished = true
            defer { finishWaiters = [] }
            return finishWaiters
        }
        switch result {
        case .success(let outcome) where !isCancelled:
            continuation.yield(.finished(outcome))
            continuation.finish()
        case .success:
            // Cancelled after the dives were transferred (clock sync, close): nothing is
            // returned, as for any cancel (Docs/DECISIONS.md, O3).
            DiveComputerLog.shared.log("Session ended: cancelled", level: .info)
            continuation.finish(throwing: SessionError.cancelled)
        case .failure(let error):
            DiveComputerLog.shared.log("Session ended: \(error)", level: error == .cancelled ? .info : .warning)
            continuation.finish(throwing: error)
        }
        waiters.forEach { $0.resume() }
    }

    private func download() throws(SessionError) -> DownloadOutcome {
        continuation.yield(.connecting(.connecting))
        do {
            try link.open()
        } catch {
            link.close()
            throw Self.map(error)
        }

        // The session is the userdata of every libdivecomputer callback; it outlives the context
        // (freed below, on this thread, before run() returns).
        let unmanaged = Unmanaged.passUnretained(self).toOpaque()
        var context: OpaquePointer?
        _ = dc_context_new(&context)
        dc_context_set_loglevel(context, DiveComputerLog.shared.libdcLevel)
        dc_context_set_logfunc(context, libdcLogFunction, unmanaged)

        let stream = DCIOStream(link: link, authorization: request.authorization,
                                authorizationRequest: AuthorizationRequest(peripheralID: request.peripheralID,
                                                                           advertisedName: link.advertisedName))
        defer {
            // Teardown order matters: the device close sends the protocol's exit
            // command, which must reach the device before the link is cut.
            if let device {
                // libdivecomputer disables cancellation for the close, so the exit command
                // reaches the device after a cancel too, including one that arrives during
                // the close (the link would refuse it otherwise).
                link.prepareForClose()
                _ = dc_device_close(device)
                Thread.sleep(forTimeInterval: BLETiming.closeFlush)
                self.device = nil
            }
            stream.close()
            dc_context_free(context)
            link.close()
        }

        guard stream.open(context: context) == DC_STATUS_SUCCESS else { throw .deviceOpenFailed(.io) }
        try openDevice(context: context, stream: stream)
        guard let device else { throw .deviceOpenFailed(.io) }
        continuation.yield(.connected(openedPair.flatMap { DeviceCatalog.model(family: $0.family, modelID: $0.model) }))

        let events = DC_EVENT_DEVINFO.rawValue | DC_EVENT_PROGRESS.rawValue | DC_EVENT_CLOCK.rawValue
        dc_device_set_events(device, events, eventCallback, unmanaged)
        dc_device_set_cancel(device, cancelCallback, unmanaged)

        let foreachStatus = DCStatus(dc_device_foreach(device, diveCallback, unmanaged))
        #if DEBUG
        // A simulated timeout ends the download as a real one would (DownloadDecision).
        let status = simulatedTimeoutReached ? DCStatus.timeout : foreachStatus
        #else
        let status = foreachStatus
        #endif
        // The backup stop only concerns the download step: cleared at once, before a cancel or
        // the close can log anything, so nothing after it is taken for the expected refusal.
        stateLock.withLock { stoppingForBackup = false }
        if status != .success, !isBackupComputer {
            DiveComputerLog.shared.log("Download ended with \(status.name) after \(logCount - 1) dives " +
                                       "(fingerprint matched: \(fingerprintMatched), stored fingerprint: \(storedFingerprint != nil))",
                                       level: .warning)
        }
        if isCancelled { throw .cancelled }

        // A backup computer: the download step was stopped on purpose right after the serial,
        // before any dive or manifest, so its status says nothing. Only the clock is set.
        if isBackupComputer, let identity {
            DiveComputerLog.shared.log("Backup computer \(identity.serial): download step refused on purpose after the serial (\(status.name)), no dive downloaded", level: .info)
            if backupReachedDive {
                // The stop fell back to the first dive: the dive list and one dive were
                // transferred (nothing kept). Expected for the families whose backend never
                // checks the cancel flag; for any other one it means a libdivecomputer change, so
                // it is visible outside debug mode.
                if Self.familiesWithoutCancelCheck.contains(identity.family) {
                    DiveComputerLog.shared.log("Backup computer \(identity.serial): \(identity.family) does not check the stop flag (expected), stopped at its first dive; the dive was discarded", level: .info)
                } else {
                    DiveComputerLog.shared.log("Backup computer \(identity.serial): a dive reached the session before the stop — this backend did not refuse its next command; the dive was discarded", level: .warning)
                }
            }
            var clock: ClockSyncResult?
            if request.syncClock {
                let result = syncClock(device)
                clock = result
                continuation.yield(.clockSync(result))
            }
            if isCancelled { throw .cancelled }
            return DownloadDecision.backupOutcome(identity: identity, status: status, clockSync: clock)
        }

        var clockResult: ClockSyncResult?
        if request.syncClock,
           DownloadDecision.shouldSyncClock(status: status, fingerprintMatched: fingerprintMatched, cutoffReached: cutoffReached) {
            let result = syncClock(device)
            clockResult = result
            continuation.yield(.clockSync(result))
        }

        let facts = DownloadDecision.Facts(status: status, hasNewDives: hasNewDives, fingerprintMatched: fingerprintMatched,
                                           cutoffReached: cutoffReached, useFingerprint: request.useFingerprint,
                                           hadStoredFingerprint: storedFingerprint != nil, diveCount: logCount - 1,
                                           newestFingerprint: newestFingerprint, identity: identity)
        let outcome = try DownloadDecision.decide(facts, clockSync: clockResult).get()
        // Every decided download, successful ones included, so a diagnostic log shows whether
        // the watermark moves: the app writes the returned one to DeviceFingerprint later, and
        // logs that in the system log only.
        let watermark = outcome.newestFingerprint.map { "→ " + $0.map { String(format: "%02x", $0) }.joined() } ?? "kept"
        DiveComputerLog.shared.log("Download finished: \(outcome.kind), \(outcome.status.name), \(outcome.diveCount) dives, " +
                                   "watermark \(watermark)", level: .info)
        return outcome
    }

    /// Configuration priority: forced > stored > advertised name. When a forced or stored
    /// model fails to open, the advertised name's model is tried, unless it is the same
    /// protocol family (another model of the same family cannot help).
    private func openDevice(context: OpaquePointer?, stream: DCIOStream) throws(SessionError) {
        let name = link.advertisedName
        let detected = DeviceCatalog.resolve(advertisedName: name).map { (family: $0.family, model: $0.modelID) }
        var primary: (family: DeviceFamily, model: UInt32)?
        var isConfigured = true
        switch request.modelSelection {
        case .forced(let family, let model), .stored(let family, let model): primary = (family, model)
        case .autoDetect: primary = detected; isConfigured = false
        }
        guard let primary else { throw .unsupportedDevice(name) }

        var status = open(primary, context: context, stream: stream)
        if status != .success, isConfigured, !isCancelled, let detected, detected.family != primary.family {
            DiveComputerLog.shared.log("Opening as \(primary.family) failed; trying \(detected.family) from the name", level: .warning)
            status = open(detected, context: context, stream: stream)
        }
        if isCancelled { throw .cancelled }
        guard status == .success else { throw .deviceOpenFailed(status) }
    }

    /// `dc_device_open`, retried on the same link (Aqualung i300C / Pelagic OEMs ignore
    /// commands for a few seconds after the link comes up).
    private func open(_ pair: (family: DeviceFamily, model: UInt32), context: OpaquePointer?,
                      stream: DCIOStream) -> DCStatus {
        var last = DCStatus.unsupported
        for attempt in 1...BLETiming.openAttempts {
            if isCancelled { return .cancelled }
            if attempt > 1 { link.sleep(milliseconds: UInt32(BLETiming.openRetryDelay * 1000)) }
            continuation.yield(.connecting(.openingDevice(attempt: attempt)))
            var opened: OpaquePointer?
            var vendorProduct = ""
            let status = DescriptorLookup.withDescriptor(family: pair.family.dcFamily, model: pair.model) { descriptor in
                vendorProduct = "\(String(cString: dc_descriptor_get_vendor(descriptor))) \(String(cString: dc_descriptor_get_product(descriptor)))"
                return dc_device_open(&opened, context, descriptor, stream.pointer)
            }.map(DCStatus.init) ?? .unsupported
            if status == .success, let opened {
                device = opened
                openedPair = pair
                libraryName = vendorProduct
                return .success
            }
            last = status
            DiveComputerLog.shared.log("dc_device_open attempt \(attempt) failed: \(status.name)", level: .warning)
            if status == .unsupported || status == .cancelled { break }
        }
        return last
    }

    private func syncClock(_ device: OpaquePointer) -> ClockSyncResult {
        guard var now = ClockSync.datetime(for: Date()) else { return .failed(.invalidArgs) }
        let status = DCStatus(dc_device_timesync(device, &now))
        switch status {
        case .success: DiveComputerLog.shared.log("Clock synchronized", level: .info); return .synced
        case .unsupported: return .unsupported
        default: DiveComputerLog.shared.log("Clock sync failed: \(status.name)", level: .warning); return .failed(status)
        }
    }

    // MARK: - libdivecomputer callbacks (session thread)

    fileprivate func handleEvent(_ device: OpaquePointer?, _ type: dc_event_type_t, _ data: UnsafeRawPointer?) {
        guard let data else { return }
        switch type {
        case DC_EVENT_DEVINFO:
            let info = data.load(as: dc_event_devinfo_t.self)
            guard identity == nil, let pair = openedPair else { return }
            let serial = String(format: "%08x", info.serial)
            let identity = DeviceIdentity(family: pair.family, descriptorModel: pair.model, hardwareModel: info.model,
                                          firmware: info.firmware, serial: serial, libraryName: libraryName)
            self.identity = identity
            if DownloadDecision.isBackup(serial: serial, in: request.backupSerials) {
                // No fingerprint is applied: nothing will be downloaded.
                isBackupComputer = true
                stateLock.withLock { stoppingForBackup = true }
                DiveComputerLog.shared.log("\(serial) is a backup computer: stopping before any dive", level: .info)
                continuation.yield(.deviceIdentified(identity, fingerprintApplied: false))
                return
            }
            var applied = false
            if request.useFingerprint, let stored = request.fingerprintsBySerial[serial], !stored.isEmpty {
                storedFingerprint = stored
                let status = stored.withUnsafeBytes {
                    dc_device_set_fingerprint(device, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(stored.count))
                }
                applied = status == DC_STATUS_SUCCESS
                DiveComputerLog.shared.log("Fingerprint \(stored.map { String(format: "%02x", $0) }.joined()) for \(serial): \(DCStatus(status).name)",
                                           level: applied ? .info : .warning)
            } else if !request.useFingerprint {
                DiveComputerLog.shared.log("Download all dives: no fingerprint applied for \(serial)", level: .info)
            } else {
                DiveComputerLog.shared.log("No stored fingerprint for \(serial)", level: .info)
            }
            continuation.yield(.deviceIdentified(identity, fingerprintApplied: applied))

        case DC_EVENT_PROGRESS:
            let progress = data.load(as: dc_event_progress_t.self)
            expectedDiveCount.record(current: progress.current, maximum: progress.maximum)
            let now = Date()
            if now.timeIntervalSince(lastProgress) >= BLETiming.progressInterval || progress.current == progress.maximum {
                lastProgress = now
                continuation.yield(.progress(current: progress.current, maximum: progress.maximum))
            }

        default:
            break
        }
    }

    /// 1 = continue, 0 = stop. Dives arrive newest first.
    fileprivate func handleDive(_ bytes: Data, fingerprint: Data) -> Int32 {
        // A backend that reaches a dive despite the backup stop: nothing is kept.
        if isCancelled { return 0 }
        if isBackupComputer {
            backupReachedDive = true
            return 0
        }
        if request.useFingerprint, let stored = storedFingerprint, stored == fingerprint {
            fingerprintMatched = true
            return 0
        }
        guard let pair = openedPair else { return 0 }
        reportExpectedDives(family: pair.family)

        let dive: DiveData
        do {
            dive = try parse(bytes, pair: pair)
        } catch {
            DiveComputerLog.shared.log("Dive skipped: \(error)", level: .warning)
            continuation.yield(.diveSkipped(error))
            return 1
        }

        if let stopBefore = request.stopBefore, dive.datetime < stopBefore {
            cutoffReached = true
            if logCount == 1 { newestFingerprint = fingerprint }
            return 0
        }

        var downloaded = dive
        downloaded.rawData = bytes
        downloaded.fingerprint = fingerprint
        if logCount == 1 { newestFingerprint = fingerprint }
        continuation.yield(.dive(downloaded))
        hasNewDives = true
        logCount += 1
        #if DEBUG
        if let limit = request.simulatedTimeoutAfterDives, limit > 0, logCount - 1 >= limit {
            simulatedTimeoutReached = true
            DiveComputerLog.shared.log("DEBUG: simulated timeout after \(limit) dive(s)", level: .warning)
            return 0
        }
        #endif
        return 1
    }

    /// Sends the number of dives the download will deliver, once, before its first dive
    /// (Docs/DECISIONS.md L23). Not with a date cutoff: the backend counts every dive since
    /// the fingerprint, including those older than the cutoff, which are never delivered.
    private func reportExpectedDives(family: DeviceFamily) {
        guard !expectedDivesChecked else { return }
        expectedDivesChecked = true
        guard ExpectedDiveCount.rule(for: family) != nil else { return }
        guard request.stopBefore == nil else {
            DiveComputerLog.shared.log("Dives to download: not shown (date cutoff)", level: .info)
            return
        }
        guard let count = expectedDiveCount.count(for: family), count > 0 else {
            DiveComputerLog.shared.log("Dives to download: not read from the progress values", level: .warning)
            return
        }
        DiveComputerLog.shared.log("Dives to download: \(count)", level: .info)
        continuation.yield(.expectedDives(count))
    }

    /// Parses with the model the device reports, falling back to the opened descriptor's
    /// model when libdivecomputer has no descriptor for the reported one.
    private func parse(_ bytes: Data, pair: (family: DeviceFamily, model: UInt32)) throws(ParseError) -> DiveData {
        if let identity, identity.hardwareModel != 0, identity.hardwareModel != pair.model {
            do {
                return try DiveParser.parse(family: pair.family, modelID: identity.hardwareModel, data: bytes, diveNumber: logCount)
            } catch .parserCreationFailed {
                // fall through to the opened model
            }
        }
        return try DiveParser.parse(family: pair.family, modelID: pair.model, data: bytes, diveNumber: logCount)
    }

    private static func map(_ error: LinkOpenError) -> SessionError {
        switch error {
        case .connectionTimeout: return .connectionTimeout
        case .connectionFailed(let reason): return .connectionFailed(reason)
        case .pairingRemoved: return .pairingRemoved
        case .serviceDiscoveryFailed: return .serviceDiscoveryFailed
        case .notificationEnableFailed: return .notificationEnableFailed
        case .disconnected: return .disconnected
        case .cancelled: return .cancelled
        }
    }

    fileprivate static func from(_ userdata: UnsafeMutableRawPointer?) -> DeviceSession? {
        userdata.map { Unmanaged<DeviceSession>.fromOpaque($0).takeUnretainedValue() }
    }
}

// MARK: - C callbacks

private let eventCallback: dc_event_callback_t = { device, type, data, userdata in
    DeviceSession.from(userdata)?.handleEvent(device, type, data)
}

private let cancelCallback: dc_cancel_callback_t = { userdata in
    (DeviceSession.from(userdata)?.shouldStopLibrary ?? true) ? 1 : 0
}

/// `data` and `fingerprint` belong to the backend and are reused: copied at once.
private let diveCallback: dc_dive_callback_t = { data, size, fingerprint, fsize, userdata in
    guard let session = DeviceSession.from(userdata), let data, let fingerprint else { return 0 }
    return session.handleDive(Data(bytes: data, count: Int(size)), fingerprint: Data(bytes: fingerprint, count: Int(fsize)))
}

private let libdcLogFunction: dc_logfunc_t = { _, level, file, line, function, message, userdata in
    let expected = DeviceSession.from(userdata)?.libraryMessagesExpected ?? false
    DiveComputerLog.shared.logLibrary(level: level, file: file.map { String(cString: $0) } ?? "",
                                      line: line, function: function.map { String(cString: $0) } ?? "",
                                      message: message.map { String(cString: $0) } ?? "",
                                      expectedBackupStop: expected)
}
