import Foundation
import FITSwiftSDK

// MARK: - Garmin FIT Parser
//
// Parses Garmin FIT activity files and outputs [BlueDiveGlobalData] for import.
//
// FIT uses scaled SI units internally:
//   - Depth:       metres (Float64, scale applied by SDK)
//   - Temperature: °C (Int8)
//   - Pressure:    Pa (UInt32, ambient water pressure — not tank)
//   - NDL:         seconds (UInt32)
//   - Time:        FIT epoch seconds (1989-12-31 00:00:00 UTC)
//
// All values are output in metric (matching UDDF output contract):
//   distanceFormat: "meters", temperatureFormat: "°c", pressureFormat: "bar"

final class GarminFITParser: MesgListener, @unchecked Sendable {

    // MARK: - Public Result

    private(set) var dives: [BlueDiveGlobalData] = []

    // MARK: - Accumulators (filled during decode, then assembled)

    private var fileSerial: UInt32?
    private var deviceSerial: UInt32?
    /// What the creator DeviceInfo messages and the FileId say about the device; see
    /// `computerName`.
    private var creatorNaming = DeviceNaming()
    private var fileIdNaming = DeviceNaming()
    private var userName: String?

    /// All DiveGasMesg keyed by FIT messageIndex (the gas slot number used by gas-switch events).
    private var gasMap: [UInt16: DiveGasMesg] = [:]

    private var sessions: [SessionMesg] = []
    private var diveSummaries: [DiveSummaryMesg] = []
    private var records: [RecordMesg] = []
    private var events: [EventMesg] = []
    private var tankSummaries: [TankSummaryMesg] = []
    private var tankUpdates: [TankUpdateMesg] = []
    private var diveSettings: [DiveSettingsMesg] = []
    /// Watch time-zone offset (local − UTC, seconds) from the Activity message; nil when the
    /// file has none. Used to store the dive's wall-clock start like every other importer.
    private var localTimeOffset: Int?

    // MARK: - Public API

    func parse(data: Data) -> [BlueDiveGlobalData]? {
        let stream = FITSwiftSDK.InputStream(data: data)
        let decoder = Decoder(stream: stream)
        decoder.addMesgListener(self)
        do { try decoder.read() } catch { return nil }
        assembleDives()
        return dives.isEmpty ? nil : dives
    }

    /// FIT times are UTC. Other importers store the dive computer's wall-clock time read in
    /// `TimeZone.current`, so the dive shows the time on the watch at the site. Convert the UTC
    /// start to that convention using the watch's offset; without one, keep the UTC instant.
    private func wallClockDate(fromUTC date: Date) -> Date {
        guard let localTimeOffset else { return date }
        let wallClock = WallClock.components(of: date, offsetFromUTC: TimeInterval(localTimeOffset))
        return WallClock.storedDate(from: wallClock) ?? date
    }

    // MARK: - MesgListener

    func onMesg(_ mesg: Mesg) throws {
        switch mesg.mesgNum {
        case Profile.MesgNum.fileId:
            let m = FileIdMesg(mesg: mesg)
            fileSerial = m.getSerialNumber()
            fileIdNaming.fill(productName: m.getProductName(), garminProduct: try? m.getGarminProduct())

        case Profile.MesgNum.userProfile:
            let m = UserProfileMesg(mesg: mesg)
            if userName == nil { userName = m.getFriendlyName() }

        case Profile.MesgNum.deviceInfo:
            let m = DeviceInfoMesg(mesg: mesg)
            // Serial and name come from the creator DeviceInfo (the watch itself), never from a
            // paired sensor such as a tank transmitter. A message without a valid device index
            // is taken as the creator. Each is taken from the first creator message that has it,
            // so an incomplete creator message does not hide a later complete one.
            guard m.getDeviceIndex().map({ $0 == DeviceIndexValues.creator }) ?? true else { break }
            if deviceSerial == nil { deviceSerial = m.getSerialNumber() }
            creatorNaming.fill(productName: m.getProductName(), garminProduct: try? m.getGarminProduct())

        case Profile.MesgNum.diveGas:
            let m = DiveGasMesg(mesg: mesg)
            if let idx = m.getMessageIndex() { gasMap[idx] = m }

        case Profile.MesgNum.session:
            sessions.append(SessionMesg(mesg: mesg))

        case Profile.MesgNum.diveSummary:
            diveSummaries.append(DiveSummaryMesg(mesg: mesg))

        case Profile.MesgNum.record:
            records.append(RecordMesg(mesg: mesg))

        case Profile.MesgNum.event:
            events.append(EventMesg(mesg: mesg))

        case Profile.MesgNum.tankSummary:
            tankSummaries.append(TankSummaryMesg(mesg: mesg))

        case Profile.MesgNum.tankUpdate:
            tankUpdates.append(TankUpdateMesg(mesg: mesg))

        case Profile.MesgNum.diveSettings:
            diveSettings.append(DiveSettingsMesg(mesg: mesg))

        case Profile.MesgNum.activity:
            let m = ActivityMesg(mesg: mesg)
            if localTimeOffset == nil,
               let utc = m.getTimestamp()?.timestamp, utc >= DateTime.min, utc != DateTime.invalid,
               let local = m.getLocalTimestamp(), local >= LocalDateTimeValues.min, local != DateTime.invalid {
                // Real time-zone offsets are whole quarter hours within ±14 h; anything else
                // is treated as missing so the UTC start is kept as before.
                let raw = Int(Int64(local) - Int64(utc))
                let rounded = Int((Double(raw) / 900).rounded()) * 900
                if abs(rounded) <= 14 * 3600 { localTimeOffset = rounded }
            }

        default:
            break
        }
    }

    // MARK: - Assembly

    private func assembleDives() {
        let serial = fileSerial ?? deviceSerial

        // Map DiveSummaryMesg by the messageIndex of the SessionMesg it references.
        // DiveSummaryMesg.referenceIndex is the target session's own messageIndex field,
        // NOT its position in the sessions array. Using array position is wrong for
        // multi-session files where referenceIndex values may not be 0-based sequential.
        var summaryBySessionMsgIdx: [UInt16: DiveSummaryMesg] = [:]
        // Descent files also carry a DiveSummaryMesg per lap (referenceMesg = lap) with the same
        // referenceIndex 0 and fewer fields (no dive number), so only summaries referencing a
        // session are kept. One without referenceMesg is used only when no session summary
        // has that index.
        for summary in diveSummaries {
            guard let refIdx = summary.getReferenceIndex() else { continue }
            switch summary.getReferenceMesg() {
            case .session:
                summaryBySessionMsgIdx[refIdx] = summary
            case nil:
                if summaryBySessionMsgIdx[refIdx] == nil { summaryBySessionMsgIdx[refIdx] = summary }
            default:
                continue
            }
        }

        // Accept sessions that are explicitly tagged as diving, or that have a
        // correlated DiveSummaryMesg (handles computers that omit the sport field).
        let diveSessions: [(index: Int, session: SessionMesg)] = sessions.enumerated().compactMap { i, s in
            let hasSummary = s.getMessageIndex().flatMap { summaryBySessionMsgIdx[$0] } != nil
            guard s.getSport() == .diving || hasSummary else { return nil }
            return (i, s)
        }
        guard !diveSessions.isEmpty else { return }

        // Build the global tank array from all DiveGasMesg, ordered by messageIndex.
        // Gas-switch events reference gases by messageIndex; we build a lookup map
        // to translate FIT gas index → position in the tanks array.
        let sortedGasIndices = gasMap.keys.sorted()
        var gasIndexToTankPos: [UInt16: Int] = [:]
        var globalTanks: [BlueDiveTankData] = []
        // Whether each global tank's gas is marked "backup only" (carried, e.g. a CCR bailout).
        var globalGasIsBackup: [Bool] = []
        for (pos, idx) in sortedGasIndices.enumerated() {
            gasIndexToTankPos[idx] = pos
            let gas = gasMap[idx]!
            globalGasIsBackup.append(gas.getStatus() == .backupOnly)
            globalTanks.append(BlueDiveTankData(
                id: nil,
                oxygen: gas.getOxygenContent().map { Int($0) },
                helium: gas.getHeliumContent().map { Int($0) },
                double: false,
                volume: nil,
                startPressure: nil,
                endPressure: nil,
                workingPressure: nil,
                tankMaterial: nil,
                tankType: gas.getMode() == .closedCircuitDiluent ? "Diluent" : nil
            ))
        }

        for (_, session) in diveSessions {
            guard let startDateTime = session.getStartTime(),
                  let totalElapsed = session.getTotalElapsedTime() else { continue }

            let startDate = startDateTime.date
            // Int(exactly:) gives nil (→ 0) instead of trapping on an out-of-range value.
            let durationSec = Int(exactly: totalElapsed.rounded()) ?? 0
            let endDate = startDate.addingTimeInterval(totalElapsed)
            let summary = session.getMessageIndex().flatMap { summaryBySessionMsgIdx[$0] }

            // Slice records and events to this session's time window.
            // Strict upper bound (<) prevents the first sample of session N+1 from
            // bleeding into session N when sessions are back-to-back.
            let sessionRecords = records.filter { r in
                guard let ts = r.getTimestamp()?.date else { return false }
                return ts >= startDate && ts < endDate
            }
            let sessionEvents = events.filter { e in
                guard let ts = e.getTimestamp()?.date else { return false }
                return ts >= startDate && ts < endDate
            }

            // Build gas-switch timeline for this session.
            // EventMesg.getData() for a diveGasSwitched event carries the FIT gas messageIndex.
            var gasSwitches: [(date: Date, tankIndex: Int)] = []
            for event in sessionEvents {
                guard event.getEvent() == .diveGasSwitched,
                      let ts = event.getTimestamp()?.date,
                      let rawData = event.getData() else { continue }
                let gasIdx = UInt16(rawData & 0xFFFF)
                if let tankPos = gasIndexToTankPos[gasIdx] {
                    gasSwitches.append((date: ts, tankIndex: tankPos))
                }
            }
            gasSwitches.sort { $0.date < $1.date }

            // If Garmin firmware omits the t=0 initial-gas event, seed a synthetic entry so
            // that the initial gas's usage window begins at t=0. Global position 0 matches the
            // per-sample loop's currentTankIndex default for an unknown starting gas.
            if !gasSwitches.isEmpty && gasSwitches.first!.date > startDate {
                gasSwitches.insert((date: startDate, tankIndex: 0), at: 0)
            }

            // Tank start/end pressures from TankSummaryMesg (one per transmitter per session).
            // Upper bound extended by 120 s: TankSummaryMesg is a post-dive message and is
            // commonly emitted 1–2 s after the computed endDate.
            let sessionTankSummaries = tankSummaries.filter { ts in
                guard let tsDate = ts.getTimestamp()?.date else { return false }
                return tsDate >= startDate && tsDate <= endDate.addingTimeInterval(120)
            }
            var sensorOrder: [UInt32] = []
            var sensorPressures: [UInt32: (start: Double?, end: Double?)] = [:]
            for ts in sessionTankSummaries {
                guard let sensor = ts.getSensor() else { continue }
                if sensorPressures[sensor] == nil {
                    let startP = ts.getStartPressure().flatMap { $0 > 0 ? $0 : nil }
                    let endP   = ts.getEndPressure().flatMap   { $0 > 0 ? $0 : nil }
                    sensorPressures[sensor] = (startP, endP)
                    sensorOrder.append(sensor)
                }
            }
            // Restrict sessionTanks to gases referenced by this session's gas-switch events.
            // Single-gas dives with no switch events default to the first global gas (position 0).
            let referencedPositions: [Int]
            if gasSwitches.isEmpty {
                referencedPositions = globalTanks.isEmpty ? [] : [0]
            } else {
                referencedPositions = Array(Set(gasSwitches.map { $0.tankIndex })).sorted()
            }
            var posRemap: [Int: Int] = [:]
            for (newIdx, oldIdx) in referencedPositions.enumerated() {
                posRemap[oldIdx] = newIdx
            }
            gasSwitches = gasSwitches.map { (date: $0.date, tankIndex: posRemap[$0.tankIndex] ?? 0) }
            var sessionTanks = referencedPositions.map { globalTanks[$0] }

            // Filter TankUpdateMesg here (before sensor-to-tank inference) so updates are
            // available for both the inference pass and the profile sample loop below.
            // Updates fire every ~4–8 s; only samples coinciding with an update get a reading
            // (no step-hold interpolation — sparse data is expected).
            let sessionTankUpdates = tankUpdates.filter { tu in
                guard let tuDate = tu.getTimestamp()?.date else { return false }
                return tuDate >= startDate && tuDate <= endDate
            }

            // Build sensor→tank mapping. With multiple tanks, infer which transmitter belongs to
            // which tank by analysing pressure drops during each gas's active breathing period —
            // mirrors inferShearwaterGasMixToTank on the BLE path. Positional fallback (first
            // sensor → tank[0]) is used when inference is inconclusive or there is only one tank.
            var sensorToTankPos: [UInt32: Int] = [:]
            let inferred = sessionTanks.count > 1
                ? inferFITSensorToTank(
                    updates: sessionTankUpdates,
                    gasSwitches: gasSwitches,
                    sensorOrder: sensorOrder,
                    tankCount: sessionTanks.count)
                : nil
            if let inferred = inferred {
                for (sensor, tankPos) in inferred {
                    sensorToTankPos[sensor] = tankPos
                }
                // Fill remaining sensors positionally, skipping already-claimed slots.
                let claimedTanks = Set(sensorToTankPos.values)
                var nextFree = 0
                for sensor in sensorOrder where sensorToTankPos[sensor] == nil {
                    while nextFree < sessionTanks.count && claimedTanks.contains(nextFree) { nextFree += 1 }
                    if nextFree < sessionTanks.count {
                        sensorToTankPos[sensor] = nextFree
                        nextFree += 1
                    }
                }
            } else {
                // For single-tank dives with multiple sensors, promote the sensor with the
                // highest start pressure to position 0. CCR O2 supply transmitters appear in
                // TankSummaryMesg but have no DiveGasMesg counterpart (FIT's DiveGasMode has
                // no closedCircuitOxygen — the O2 supply is pressure-only). Without this,
                // the O2 sensor lands at position 1, which is out of range for a 1-tank session.
                let orderedSensors: [UInt32]
                if sessionTanks.count == 1 && sensorOrder.count > 1 {
                    orderedSensors = sensorOrder.sorted {
                        (sensorPressures[$0]?.start ?? 0) > (sensorPressures[$1]?.start ?? 0)
                    }
                } else {
                    orderedSensors = sensorOrder
                }
                for (pos, sensor) in orderedSensors.enumerated() {
                    sensorToTankPos[sensor] = pos
                }
            }

            // Apply start/end pressures from TankSummaryMesg to the correct tank slot.
            for (sensor, tankPos) in sensorToTankPos where tankPos < sessionTanks.count {
                guard let p = sensorPressures[sensor] else { continue }
                let orig = sessionTanks[tankPos]
                sessionTanks[tankPos] = BlueDiveTankData(
                    id: orig.id,
                    oxygen: orig.oxygen,
                    helium: orig.helium,
                    double: orig.double,
                    volume: orig.volume,
                    startPressure: p.start,
                    endPressure: p.end,
                    workingPressure: orig.workingPressure,
                    tankMaterial: orig.tankMaterial,
                    tankType: orig.tankType
                )
            }

            // Assign positions to any sensors seen only in updates (no paired TankSummaryMesg).
            // Cap at sessionTanks.count: indices beyond the tank array are orphaned and unusable.
            // Free-slot search skips inference-claimed positions — the inferred path can assign
            // non-contiguous slots (e.g. A→2, B→0), so a bare count-based start would collide.
            let takenSlots = Set(sensorToTankPos.values)
            var nextUpdatePos = 0
            for tu in sessionTankUpdates {
                guard let sensor = tu.getSensor(), sensorToTankPos[sensor] == nil else { continue }
                while nextUpdatePos < sessionTanks.count && takenSlots.contains(nextUpdatePos) { nextUpdatePos += 1 }
                guard nextUpdatePos < sessionTanks.count else { continue }
                sensorToTankPos[sensor] = nextUpdatePos
                nextUpdatePos += 1
            }

            // Keep a gas the diver marked "backup only" (e.g. a CCR bailout) but did not breathe
            // as a gas-only tank, after the breathed ones. Added only now, so the transmitter
            // mapping above sees the breathed tanks alone: a leftover transmitter (such as a
            // CCR's O₂ supply) never lands on it. No gas switch refers to it, so it gets no
            // pressures, usage window or profile samples. "Enabled" gases that were not breathed
            // are not kept: open-circuit files list configured gases the diver did not carry.
            for position in globalTanks.indices
            where globalGasIsBackup[position] && !referencedPositions.contains(position) {
                sessionTanks.append(globalTanks[position])
            }
            // Build FIT-timestamp keyed lookup: rawTimestamp → [tankPos: bar].
            var updatesByTimestamp: [UInt32: [Int: Double]] = [:]
            for tu in sessionTankUpdates {
                guard let ts = tu.getTimestamp(),
                      let sensor = tu.getSensor(),
                      let pressure = tu.getPressure(), pressure > 0,
                      let tankPos = sensorToTankPos[sensor] else { continue }
                updatesByTimestamp[ts.timestamp, default: [:]][tankPos] = pressure
            }

            // Build dive profile samples with per-sample currentGas tracking.
            var sampleList: [BlueDiveSamplesData] = []
            var currentTankIndex: Int? = sessionTanks.isEmpty ? nil : 0
            var switchIterator = gasSwitches.makeIterator()
            var nextSwitch = switchIterator.next()
            // Track NDL history so we can extend the deco event flag into the final stop.
            // Some Descent firmware versions drop both ndlTime AND nextStopDepth when the diver
            // transitions to the last scheduled stop (e.g. 3 m), so we can't rely on either field
            // being present. We continue flagging samples as deco whenever NDL was last seen as 0
            // and the diver is still at meaningful depth (> 1.5 m), stopping when NDL recovers
            // to a positive value or the diver reaches the surface.
            var sampleNdlWasZero = false

            for record in sessionRecords {
                guard let ts = record.getTimestamp()?.date else { continue }
                let elapsed = ts.timeIntervalSince(startDate)
                guard elapsed >= 0, let depthM = record.getDepth() else { continue }

                // Advance active gas for any switches at or before this sample.
                // Suppress didSwitch for the t=0 initial-gas entry (real from Garmin or seeded):
                // it establishes the starting gas, not a mid-dive switch.
                var didSwitch = false
                while let sw = nextSwitch, sw.date <= ts {
                    currentTankIndex = sw.tankIndex
                    nextSwitch = switchIterator.next()
                    if sw.date > startDate { didSwitch = true }
                }

                // NDL: FIT stores in seconds; BlueDiveSamplesData.ndt is minutes.
                let ndlTime = record.getNdlTime()
                if let n = ndlTime {
                    sampleNdlWasZero = (n == 0)   // resets to false when NDL recovers
                }
                let ndlMin = ndlTime.map { Int($0) / 60 }
                // Po2: SDK returns scaled value (raw UINT8 / 100); represents partial pressure.
                let ppo2 = record.getPo2()
                let tempC = record.getTemperature().map { Double($0) }

                // Mark sample as mandatory deco when:
                // • NDL is explicitly 0 (computer confirmed deco obligation), OR
                // • NDL was zero and Garmin dropped the field (nil) while the diver is still at
                //   depth — this covers the final deco stop where the watch stops reporting both
                //   ndlTime and nextStopDepth (firmware limitation on some Descent models).
                let isMandatoryDeco = (ndlTime == 0)
                    || (ndlTime == nil && sampleNdlWasZero && depthM > 1.5)

                // Decompression ceiling (metres) for this sample, gated on the same
                // mandatory-vs-safety-stop predicate used by the stopsByDepth aggregation
                // below: Garmin reports nextStopDepth > 0 for safety stops on plain NDL
                // dives too. Left nil when the record carries no stop data, rather than
                // carrying forward a stale value.
                let stopDepthM = record.getNextStopDepth()
                let ceilingM: Double? = (isMandatoryDeco && (stopDepthM ?? 0) > 0)
                    ? stopDepthM.map { Double($0) }
                    : nil
                // Remaining required time at that ceiling. nextStopTime is seconds
                // (UInt32); ceilingTime is minutes. Gated on the same predicate as
                // ceilingM, and left nil when either field is missing.
                let stopTimeSeconds = record.getNextStopTime()
                let ceilingTimeMin: Double? = (ceilingM != nil && (stopTimeSeconds ?? 0) > 0)
                    ? stopTimeSeconds.map { Double($0) / 60.0 }
                    : nil

                sampleList.append(BlueDiveSamplesData(
                    time: elapsed,
                    depth: depthM,
                    pressure: nil,          // absolutePressure is ambient water, not tank
                    tankPressures: record.getTimestamp().flatMap { dt -> [Int: Double]? in
                        let t = dt.timestamp
                        // Exact match first; fall back ±1 s to handle independent clocks between
                        // the transmitter and the dive computer's record stream.
                        return updatesByTimestamp[t] ?? updatesByTimestamp[t - 1] ?? updatesByTimestamp[t + 1]
                    },
                    temperature: tempC,
                    ppo2: ppo2,
                    sensorPPO2: nil,
                    ndt: ndlMin,
                    ceilingDepth: ceilingM,
                    ceilingTime: ceilingTimeMin,
                    // FIT documents no hold/delta semantics for cnsLoad, so a record
                    // without it stays nil rather than carrying the prior value forward.
                    cns: record.getCnsLoad().map { Double($0) },
                    events: {
                    var evts: [DiveProfileEvent] = []
                    if isMandatoryDeco { evts.append(.decoStop) }
                    if didSwitch { evts.append(.gasChange) }
                    return evts
                }(),
                    currentGas: currentTankIndex,
                    // Time to surface and air time remaining (the air-integrated RBT): FIT
                    // stores seconds, the profile minutes. A record without them stays nil.
                    tts: record.getTimeToSurface().map { Double($0) / 60.0 },
                    rbt: record.getAirTimeRemaining().map { Double($0) / 60.0 },
                    // Heart rate (bpm) as the watch recorded it (wrist sensor or a paired chest
                    // strap); a record without one stays nil. FIT records carry no heading.
                    heartRate: record.getHeartRate().map { Double($0) }
                ))
            }

            // Derive per-tank usage start/end times (seconds from dive start) from the
            // gas-switch timeline. Use totalElapsed as the dive-end anchor — it comes from
            // the FIT session summary and is unaffected by nil-depth gaps in profile samples.
            let diveEndSeconds = totalElapsed
            sessionTanks = applyFITTankUsageTimes(
                to: sessionTanks,
                gasSwitches: gasSwitches,
                startDate: startDate,
                diveEndSeconds: diveEndSeconds
            )

            // Deco stops from the next-stop schedule recorded in profile samples.
            // nextStopDepth = stop the computer is scheduling (metres, Float64).
            // nextStopTime  = remaining required time at that stop (seconds, UInt32).
            // Classify by NDL: NDL == 0 → mandatory deco (type 2); NDL > 0 → safety stop (type 1).
            // Garmin emits nextStopDepth > 0 for safety stops on NDL dives too, so NDL is the
            // only reliable distinguisher. Some Descent firmware versions drop the ndlTime field
            // entirely once deco is entered (nil rather than 0); track whether NDL was previously
            // reported and treat nil-after-reported as exhausted (mandatory).
            var ndlWasReported = false
            var stopsByDepth: [Int: (depth: Double, time: TimeInterval, type: Int)] = [:]
            for record in sessionRecords {
                let ndl = record.getNdlTime()
                if ndl != nil { ndlWasReported = true }
                guard let stopDepth = record.getNextStopDepth(), stopDepth > 0,
                      let stopTimeSec = record.getNextStopTime(), stopTimeSec > 0 else { continue }
                let key = Int(stopDepth.rounded())
                let t = TimeInterval(stopTimeSec)
                let isMandatory = ndl == 0 || (ndl == nil && ndlWasReported)
                let stopType = isMandatory ? 2 : 1
                if let existing = stopsByDepth[key] {
                    let upgradedType = (existing.type == 2 || isMandatory) ? 2 : 1
                    stopsByDepth[key] = (depth: existing.depth, time: max(t, existing.time), type: upgradedType)
                } else {
                    stopsByDepth[key] = (depth: Double(stopDepth), time: t, type: stopType)
                }
            }
            let sessionDecoStops: [DecoStop] = stopsByDepth.values
                .sorted { $0.depth > $1.depth }
                .map { DecoStop(depth: $0.depth, time: $0.time, type: $0.type) }

            // Depth and duration: prefer DiveSummary over Session (summary is more precise).
            let maxDepth = summary?.getMaxDepth() ?? session.getMaxDepth() ?? 0.0
            let avgDepth = summary?.getAvgDepth() ?? session.getAvgDepth()
            // getBottomTime() from DiveSummary is the Descent's recorded dive time and matches
            // what the watch displays. totalElapsedTime is the broader session time and may
            // include pre-entry surface time if the diver activated dive mode early.
            let finalDuration = summary?.getBottomTime().flatMap { Int(exactly: $0.rounded()) } ?? durationSec
            let endCns = (summary?.getEndCns()
                ?? session.getEndCns()
                ?? sessionRecords.last(where: { $0.getCnsLoad() != nil })?.getCnsLoad()
            ).map { Double($0) }
            let surfaceIntervalMin = summary?.getSurfaceInterval().map { Int($0) / 60 }
            let diveNumber = summary?.getDiveNumber().map { Int($0) }
            let tempLow = session.getMinTemperature().map { Double($0) }
            let tempHigh = session.getMaxTemperature().map { Double($0) }

            // Stable identifier for duplicate detection: serial-startFITTimestamp.
            // Not a UUID, so the dedup engine routes it to the identifier path (not Path A/A-L).
            // Stable across re-imports of the same file.
            let startFIT = startDateTime.timestamp
            let identifier: String?
            if let s = serial {
                identifier = "\(s)-\(startFIT)"
            } else if startFIT > DateTime.min {
                identifier = "\(startFIT)"
            } else {
                identifier = nil
            }

            // Derived from classified stops — any mandatory stop (type 2) confirms a deco dive.
            // Consistent with BLE which checks decoStop.type == 2.
            let isDecompressionDive = sessionDecoStops.contains { $0.type == 2 }

            // GPS coordinates: FIT stores positions as signed 32-bit semicircles.
            // Conversion: degrees = semicircles × (180 / 2^31).
            let entryLat = session.getStartPositionLat().map { fitSemiToDeg($0) }
            let entryLon = session.getStartPositionLong().map { fitSemiToDeg($0) }
            let exitLat  = session.getEndPositionLat().map { fitSemiToDeg($0) }
            let exitLon  = session.getEndPositionLong().map { fitSemiToDeg($0) }

            // DiveSettingsMesg: gradient factors and water type.
            // Settings are global (not per-session) — pick the most recent one before this session.
            // A nil timestamp means the message has no time context and applies to all sessions.
            let settings: DiveSettingsMesg? = diveSettings.filter {
                guard let tsDate = $0.getTimestamp()?.date else { return true }
                return tsDate <= startDate
            }.last ?? diveSettings.first

            // Deco model string: "Bühlmann ZH-L16C GF lo/hi", "Bühlmann ZH-L16C", or "GF lo/hi".
            // Suunto omits the model enum but still exports gf_low/gf_high, so fall back to a
            // bare GF string when the model is absent.
            let decoModel: String? = {
                guard let s = settings else { return nil }
                let lo = s.getGfLow()
                let hi = s.getGfHigh()
                let base: String? = s.getModel().flatMap { model in
                    switch model {
                    case .zhl16c:  return "Bühlmann ZH-L16C"
                    case .invalid: return nil
                    }
                }
                if let b = base {
                    if let lo = lo, let hi = hi { return "\(b) GF \(lo)/\(hi)" }
                    return b
                }
                if let lo = lo, let hi = hi { return "GF \(lo)/\(hi)" }
                return nil
            }()

            // Water type from dive settings (Fresh → "Fresh", Salt → "Salt", EN13319 → "EN13319").
            let fitWaterType: String? = settings.flatMap { s in
                switch s.getWaterType() {
                case .fresh:   return "Fresh"
                case .salt:    return "Salt"
                case .en13319: return "EN13319"
                default:       return nil
                }
            }

            let siteData: BlueDiveSiteData? = (entryLat != nil && entryLon != nil) || fitWaterType != nil ?
                BlueDiveSiteData(name: "", location: nil, country: nil, bodyOfWater: nil,
                                 waterType: fitWaterType, difficulty: nil, altitude: nil,
                                 latitude: entryLat, longitude: entryLon,
                                 exitLatitude: exitLat, exitLongitude: exitLon) : nil

            let storedStart = wallClockDate(fromUTC: startDate)
            // The watch's clock time is stored like every other import (read in the device's
            // zone), so its offset is the device's; without the watch's offset the UTC start is
            // kept and its clock time is unknown.
            let importOffset = localTimeOffset == nil ? (nil, nil) : BlueDiveGlobalData.deviceImportOffset(for: storedStart)
            dives.append(BlueDiveGlobalData(
                distanceFormat: "meters",
                temperatureFormat: "°c",
                pressureFormat: "bar",
                volumeFormat: "liters",
                weightFormat: "kg",
                sourceImport: "Garmin FIT",
                isBlueDiveXMLImport: false,
                date: storedStart,
                identifier: identifier,
                recordID: nil,
                diveNumber: diveNumber,
                rating: nil,
                repetitiveDive: nil,
                diver: userName,
                computer: computerName,
                serial: serial.map { String($0) },
                maxDepth: maxDepth,
                averageDepth: avgDepth,
                duration: finalDuration,
                interval: nil,
                cns: endCns,
                decoModel: decoModel,
                isDecompressionDive: isDecompressionDive,
                tempAir: nil,
                tempHigh: tempHigh,
                tempLow: tempLow,
                visibility: nil,
                weight: nil,
                weather: nil,
                current: nil,
                surfaceConditions: nil,
                entryType: nil,
                diveMaster: nil,
                diveOperator: nil,
                skipper: nil,
                boat: nil,
                surfaceInterval: surfaceIntervalMin,
                notes: nil,
                tags: nil,
                site: siteData,
                types: Self.diveTypes(forSubSport: session.getSubSport()),
                buddies: [],
                gases: [],
                tanks: sessionTanks,
                gear: [],
                samples: sampleList,
                marineLifeSeen: [],
                decoStops: sessionDecoStops,
                rawDiveComputerData: nil,
                fingerprintData: nil,
                importUTCOffsetSeconds: importOffset.0,
                importTimeZoneIdentifier: importOffset.1
            ))
        }
    }

    // MARK: - Dive Type

    /// The dive type for a session's diving sub-sport, in the words the Bluetooth import uses
    /// (`DiveImportMapper`). FIT has no semi-closed sub-sport; a session without a diving
    /// sub-sport gets no type rather than a default.
    static func diveTypes(forSubSport subSport: SubSport?) -> [String] {
        switch subSport {
        case .ccrDiving?:                         return ["Rebreather"]
        case .singleGasDiving?, .multiGasDiving?: return ["Open Circuit"]
        case .gaugeDiving?:                       return ["Gauge"]
        case .apneaDiving?, .apneaHunting?:       return ["Freediving"]
        default:                                  return []
        }
    }

    // MARK: - Tank Usage Times

    /// Derives per-tank usage start/end times (seconds from dive start) from the remapped
    /// gas-switch timeline. The timeline is guaranteed to start at t=0 by construction: either
    /// Garmin emits a diveGasSwitched event at session start, or a synthetic entry is seeded
    /// upstream so the initial gas window always begins at 0.
    ///
    /// Switch-back guard: a tank appearing in multiple non-contiguous segments is left without
    /// usage times, matching the BLE path's behaviour and preventing an inflated RMV/SAC
    /// denominator.
    private func applyFITTankUsageTimes(
        to tanks: [BlueDiveTankData],
        gasSwitches: [(date: Date, tankIndex: Int)],
        startDate: Date,
        diveEndSeconds: Double
    ) -> [BlueDiveTankData] {
        guard !tanks.isEmpty else { return tanks }

        // Build a flat list of (start, end, tankIdx) segments in seconds.
        let segments: [(start: Double, end: Double, tankIdx: Int)]
        if gasSwitches.isEmpty {
            // No switch events at all: full dive on tank 0.
            segments = [(start: 0.0, end: diveEndSeconds, tankIdx: 0)]
        } else {
            segments = gasSwitches.enumerated().map { i, sw in
                let start = max(0.0, sw.date.timeIntervalSince(startDate))
                let end = i + 1 < gasSwitches.count
                    ? max(start, gasSwitches[i + 1].date.timeIntervalSince(startDate))
                    : diveEndSeconds
                return (start: start, end: end, tankIdx: sw.tankIndex)
            }
        }

        return tanks.enumerated().map { idx, tank in
            let mine = segments.filter { $0.tankIdx == idx }
            guard !mine.isEmpty else { return tank }

            // Merge adjacent same-tank segments caused by duplicate switch events.
            // Epsilon matches the BLE path (1e-6): segments are built so each end equals the
            // next segment's start by construction, making any larger tolerance unnecessary and
            // a hazard that could defeat the switch-back guard on rapid A→B→A dives.
            let merged = mine.reduce(into: [(start: Double, end: Double)]()) { acc, seg in
                if let last = acc.last, abs(last.end - seg.start) < 1e-6 {
                    acc[acc.count - 1] = (start: last.start, end: seg.end)
                } else {
                    acc.append((start: seg.start, end: seg.end))
                }
            }

            // Switch-back guard: skip tanks used in multiple non-contiguous windows.
            guard merged.count == 1, merged[0].end > merged[0].start else { return tank }

            return tank.withUsageTimes(start: merged[0].start, end: merged[0].end)
        }
    }

    // MARK: - Sensor-to-Tank Inference

    /// Infers which FIT sensor ID belongs to which session tank by accumulating pressure drops
    /// from TankUpdateMesg per gas-switch period. The sensor that shows the largest pressure drop
    /// while a given tank's gas is active is assigned to that tank.
    ///
    /// Mirrors inferShearwaterGasMixToTank on the BLE path. Returns nil when the profile lacks
    /// sufficient data for a reliable determination (e.g. single-gas dives, no update messages).
    ///
    /// Confidence thresholds (matching BLE constants):
    /// - absolute margin ≥ 10 bar over the runner-up, OR
    /// - drop ratio ≥ 3× the runner-up (handles short/shallow dives with small total consumption)
    private func inferFITSensorToTank(
        updates: [TankUpdateMesg],
        gasSwitches: [(date: Date, tankIndex: Int)],
        sensorOrder: [UInt32],
        tankCount: Int
    ) -> [UInt32: Int]? {
        guard tankCount > 1, !updates.isEmpty, !sensorOrder.isEmpty else { return nil }

        let sorted = updates.sorted { ($0.getTimestamp()?.timestamp ?? 0) < ($1.getTimestamp()?.timestamp ?? 0) }

        // Accumulate pressure drops per sensor, attributed to the tank active at that moment.
        var dropsBySensor: [UInt32: [Int: Double]] = [:]
        var lastPressureBySensor: [UInt32: Double] = [:]

        for tu in sorted {
            guard let tsDate = tu.getTimestamp()?.date,
                  let sensor = tu.getSensor(),
                  let pressure = tu.getPressure(), pressure > 0 else { continue }
            defer { lastPressureBySensor[sensor] = pressure }
            guard let lastP = lastPressureBySensor[sensor] else { continue }
            let drop = lastP - pressure
            // Skip rising readings (valve adjustments, temperature) and dropout artifacts.
            // A diver cannot consume 10 bar in a single sample interval under any realistic conditions.
            guard drop > 0, drop <= 10.0 else { continue }
            let activeTankIdx = gasSwitches.last(where: { $0.date <= tsDate })?.tankIndex ?? 0
            dropsBySensor[sensor, default: [:]][activeTankIdx, default: 0] += drop
        }

        guard !dropsBySensor.isEmpty else { return nil }

        // For each sensor, pick the tank with the dominant pressure drop.
        var sensorToTank: [UInt32: Int] = [:]
        var assignedTanks = Set<Int>()

        // Process sensors in descending order of their best drop so the most-confident
        // sensor always gets first pick, regardless of TankSummaryMesg arrival order.
        let rankedSensors = sensorOrder.sorted {
            (dropsBySensor[$0]?.values.max() ?? 0) > (dropsBySensor[$1]?.values.max() ?? 0)
        }
        for sensor in rankedSensors {
            guard let tankDrops = dropsBySensor[sensor] else { continue }
            let sortedDrops = tankDrops.sorted { $0.value > $1.value }
            guard let best = sortedDrops.first, best.value > 0,
                  !assignedTanks.contains(best.key) else { continue }
            let runnerUp = sortedDrops.dropFirst().first?.value ?? 0
            let margin = best.value - runnerUp
            let ratio  = runnerUp > 0 ? best.value / runnerUp : Double.infinity
            guard runnerUp == 0 || margin >= 10.0 || ratio >= 3.0 else { continue }
            sensorToTank[sensor] = best.key
            assignedTanks.insert(best.key)
        }

        return sensorToTank.isEmpty ? nil : sensorToTank
    }

    // MARK: - Coordinate Conversion

    private func fitSemiToDeg(_ semicircles: Int32) -> Double {
        Double(semicircles) * (180.0 / 2_147_483_648.0)
    }

    // MARK: - Device Name

    /// What one message (the FileId or a creator DeviceInfo) says about the device. Each value
    /// is kept from the first message that has it, so an incomplete message does not hide a
    /// later complete one.
    private struct DeviceNaming {
        /// The message's own product name.
        var productName: String?
        /// A known Descent model from the message's Garmin product ID.
        var descentModel: String?
        /// The message has a Garmin product ID, known to the SDK or not. The SDK gives one only
        /// when the message's manufacturer uses Garmin product IDs.
        var hasGarminProduct = false

        mutating func fill(productName: String?, garminProduct: GarminProduct?) {
            if self.productName == nil, let productName, !productName.isEmpty {
                self.productName = productName
            }
            if descentModel == nil { descentModel = garminProduct.flatMap(GarminFITParser.descentModelName) }
            if garminProduct != nil { hasGarminProduct = true }
        }
    }

    /// The dive computer's name, most specific first: a product name the watch or the FileId
    /// gives, else a known Descent model from either product ID, else "Garmin" for any other
    /// Garmin product (a non-Descent watch, or an ID the SDK does not know yet), else none —
    /// another brand without a product name, or no product at all.
    private var computerName: String? {
        creatorNaming.productName
            ?? fileIdNaming.productName
            ?? creatorNaming.descentModel
            ?? fileIdNaming.descentModel
            ?? (creatorNaming.hasGarminProduct || fileIdNaming.hasGarminProduct ? "Garmin" : nil)
    }

    /// Name of a known Descent model from its Garmin product ID; nil for any other product.
    nonisolated private static func descentModelName(_ product: GarminProduct) -> String? {
        switch product {
        case .descent:         return "Garmin Descent"
        // The Asia variants are the same watches sold under a regional product ID.
        case .descentMk2, .descentMk2Asia:   return "Garmin Descent Mk2"
        case .descentMk2s, .descentMk2sAsia: return "Garmin Descent Mk2s"
        case .descentG1, .descentG1Asia:     return "Garmin Descent G1"
        case .descentG2:       return "Garmin Descent G2"
        case .descentMk3:      return "Garmin Descent Mk3"
        case .descentMk3i:     return "Garmin Descent Mk3i"
        case .descentX10:      return "Garmin Descent X10"
        default:               return nil
        }
    }
}
