import Foundation
import DiveComputerKit

/// What the mapping needs from the download session, captured once per import
/// (`BluetoothScannerView.makeImportContext(diverName:)`).
struct DiveImportContext {
    /// Family of the stored device; nil when unknown (the unused-tank filter then applies).
    let deviceFamily: DeviceFamily?
    /// Brand and model name from the catalog for the stored family and model, when known.
    let catalogComputerName: String?
    /// The name shown while connected.
    let connectedDeviceName: String?
    /// Hardware serial, trimmed; nil when unknown or empty.
    let computerSerial: String?
    /// Settings → Bluetooth Import → "Filter unused tanks".
    let filterUnusedTanks: Bool
    /// Symbol of the user's weight unit, stored as the dive's `importWeightUnit`.
    let importWeightUnit: String
    /// The device's time zone, which DiveComputerKit read the computer's clock time in
    /// (`DiveParser.localDate`); recorded with each dive as its clock offset.
    var timeZone: TimeZone = .current
    /// The tank templates with Match on Bluetooth import on and a gas mix, for every diver or
    /// for the batch's diver, in a download's units (litres, bar).
    var tankTemplates: [TankTemplateMatch.Candidate] = []
    /// The suggestion tolerances (Settings → Dive Profile), in percentage points.
    var templateOxygenTolerance: Int = 0
    var templateHeliumTolerance: Int = 0
}

/// Maps a downloaded `DiveData` to the logbook's `Dive`: a new dive (`makeDive`) or a
/// re-download merged into an existing one (`merge`). Main-actor isolated like `Dive`.
/// Every value comes from the dive computer or the context; nothing is estimated.
enum DiveImportMapper {


    // MARK: - Unused Tank Filtering
    //
    // PURPOSE
    // -------
    // Some dive computer families report ALL configured gas mix slots as tanks,
    // even when only one gas was actually breathed during the dive.  For example
    // the Aqualung i300C always reports 3 gas slots regardless of usage, creating
    // 2 phantom "tanks" with no pressure data.  This filter removes those phantom
    // entries so only tanks that were actually used appear in the dive log.
    //
    // AFFECTED BRANDS (no C-level filtering in libdivecomputer)
    // ---------------------------------------------------------
    // - Oceanic Atom2:  Aqualung i300C, i200C, i770R, i550C, Oceanic Geo/Veo,
    //                   Sherwood Sage/Wisdom — reports 3–6 configured gas slots
    // - Pelagic I330R:  Aqualung i330R, Apeks DSX — same Oceanic-derived protocol
    // - HW OSTC3:       Heinrichs Weikamp OSTC 2/3/4/Sport — reports 3–5 mixes
    // - Cressi Goa:     Cressi Goa, Cartesio, Leonardo 2.0, Donatello
    // - DeepSix:        DeepSix Excursion
    // - Deepblu:        Deepblu Cosmiq+
    // - Oceans:         Oceans S1
    // - McLean:         McLean Extreme
    //
    // NOT AFFECTED (C-level parser already filters unused tanks)
    // ----------------------------------------------------------
    // Shearwater, Suunto, Scubapro/Uwatec, Mares, Divesoft, DiveSystem/Ratio
    // — these parsers only report tanks that are active/enabled with pressure
    //   data.  Halcyon Symbios reports only its enabled gases (libdivecomputer
    //   e03cdf9), with or without a transmitter.  No Swift-side filtering is
    //   applied; data passes through as-is.
    //
    // LOGIC
    // -----
    // 1. Only runs when the "Filter unused tanks" toggle is ON (default: false)
    //    AND the connected device family is in familiesNeedingSwiftTankFilter.
    // 2. Determines which gas mix indices were actually used during the dive by:
    //    a) Scanning profile samples for DC_SAMPLE_GASMIX events (gas switches)
    //    b) Checking the header-level gasMix field (last-used gas index)
    //    c) Falling back to {0} (primary gas) if no evidence is found
    // 3. In the gas-mixes-only tank-building path (Path 3), only gas mixes whose
    //    index is in the used set are converted to TankData objects.
    // 4. The toggle is always shown (Settings → Bluetooth Import, and Getting
    //    Started); it has no effect on the families not listed above.
    //
    // USER OVERRIDE
    // -------------
    // A diver carrying a configured-but-unused tank (e.g. pony bottle, bailout)
    // can turn off the toggle to import all configured gas slots as tanks.
    // The setting persists via @AppStorage("filterUnusedTanks").

    /// Families whose libdivecomputer parser does NOT filter unused tanks/gas mixes
    /// at the C level.  Only these need the Swift-side usedGasMixIndices filter.
    static let familiesNeedingSwiftTankFilter: Set<DeviceFamily> = [
        .oceanicAtom2,   // Reports all configured gas slots (3–6)
        .pelagicI330R,   // Same Oceanic-derived protocol
        .hwOstc3,        // Reports all 3–5 configured mixes, no DC_FIELD_TANK
        .cressiGoa,      // No DC_FIELD_TANK
        .deepsixExcursion,
        .deepbluCosmiq,
        .oceansS1,
        .mcleanExtreme,
    ]

    /// Maximum pressure drop (bar) allowed per profile sample pair before the reading is
    /// considered an AI transmitter dropout rather than real gas consumption.
    /// A diver cannot consume 10 bar in a single 5-30 second sample interval under any
    /// realistic conditions; readings that large are always signal-loss artifacts.
    private static let dropoutFilterBar = 10.0

    /// Minimum pressure lead (bar) a candidate tank must hold over the runner-up to be
    /// trusted as the breathing tank during a gas mix's active period. Temperature changes
    /// on a closed-valve tank can cause ~10-14 bar of accumulated apparent pressure drop as
    /// the diver descends into colder water; requires the breathing tank's genuine consumption
    /// to exceed that level to be distinguishable from noise.
    private static let pressureNoiseCeilingBar = 10.0

    /// Minimum ratio (winner / runner-up accumulated drops) at which the winner is trusted
    /// even when the absolute margin is below pressureNoiseCeilingBar. Catches short or
    /// shallow dives where genuine consumption is small in absolute terms but still clearly
    /// dominant (e.g. 7 bar vs 1 bar = 7× ratio).
    private static let pressureDropRatioThreshold = 3.0

    /// Returns the set of gas mix indices that were actually used during the dive.
    /// Returns gas mix indices in the order they first appear via DC_SAMPLE_GASMIX in the profile.
    /// Used to infer which physical tank used which gas when the dive computer reports DC_GASMIX_UNKNOWN.
    static func orderedGasMixIndices(from diveData: DiveData) -> [Int] {
        var seen = Set<Int>()
        var ordered: [Int] = []
        for point in diveData.profile {
            if let gas = point.currentGas, gas >= 0, !seen.contains(gas) {
                seen.insert(gas)
                ordered.append(gas)
            }
        }
        return ordered
    }

    /// Checks profile gas-switch samples and the header-level gas mix.
    /// Falls back to {0} when no usage evidence is found (single-gas dive).
    static func usedGasMixIndices(from diveData: DiveData) -> Set<Int> {
        var indices = Set(diveData.profile.compactMap { $0.currentGas }.filter { $0 >= 0 })
        // Include the header-level gas mix (last-used gas) when available
        if let headerGas = diveData.gasMix { indices.insert(headerGas) }
        // If no evidence found, assume the primary gas (index 0) was used
        if indices.isEmpty { indices.insert(0) }
        return indices
    }

    /// Scans profile samples for the first and last non-zero pressure reading for a given tank index.
    /// Used when the dive computer header reports no begin/end pressure (e.g. pressure pod scenario).
    static func pressureRangeFromProfile(
        _ profile: [ProfileSample],
        tankIndex: Int
    ) -> (start: Double?, end: Double?) {
        let readings = profile.compactMap { point -> Double? in
            let p = point.pressures[tankIndex] ?? (tankIndex == 0 ? point.pressure : nil)
            return (p ?? 0) > 0 ? p : nil
        }
        return (readings.first, readings.last)
    }

    /// Returns the header pressure when reported (> 0), otherwise falls back to a profile-derived value.
    static func resolvedPressure(header: Double, fallback: Double?) -> Double? {
        header > 0 ? header : fallback
    }

    /// Infers which DC tank index each gas mix index corresponds to by scanning profile
    /// pressure data. For each gas mix's active period, the tank whose pressure is
    /// decreasing the most is the one being breathed.
    ///
    /// On Shearwater, DC_GASMIX_UNKNOWN is always reported so the "tank N = mix N"
    /// heuristic fails when AI transmitter slot order ≠ gas configuration slot order.
    /// Returns nil when the profile lacks sufficient data for a reliable determination.
    /// `tankIndices` / `mixIndices` restrict the candidates (a CCR's diluent transmitters to
    /// its diluent mixes, its other transmitters to its open-circuit mixes); nil keeps all.
    private static func inferShearwaterGasMixToTank(
        profile: [ProfileSample],
        tankCount: Int,
        gasMixCount: Int,
        minMappings: Int = 2,
        tankIndices: [Int]? = nil,
        mixIndices: Set<Int>? = nil
    ) -> [Int: Int]? {
        // No pressure drop to compare without two samples (and 1..<0 below would trap).
        guard profile.count > 1 else { return nil }
        // Accumulate total pressure drop per (gasMixIndex, tankIndex) pair across all segments.
        // lastKnownGas carries the active gas mix forward through segments that lack an
        // explicit annotation — the raw DiveComputerKit profile only places a currentGas value
        // on samples where a DC_SAMPLE_GASMIX event was fired; all other samples are nil.
        var drops: [Int: [Int: Double]] = [:]
        var lastKnownGas: Int? = nil
        for i in 1..<profile.count {
            let prev = profile[i - 1]
            let curr = profile[i]
            // Update lastKnownGas from prev first so the segment [prev→curr] is credited to
            // the gas that was active during the interval, not the incoming gas after a switch.
            if let g = prev.currentGas, g >= 0, g < gasMixCount { lastKnownGas = g }
            guard let gas = lastKnownGas, mixIndices?.contains(gas) ?? true else {
                if let g = curr.currentGas, g >= 0, g < gasMixCount { lastKnownGas = g }
                continue
            }
            for tankIdx in tankIndices ?? Array(0..<tankCount) {
                let prevP = prev.pressures[tankIdx] ?? 0
                let currP = curr.pressures[tankIdx] ?? 0
                guard prevP > 0, currP > 0, prevP > currP else { continue }
                let drop = prevP - currP
                // Skip transmitter dropout artifacts — genuine consumption cannot exceed
                // dropoutFilterBar in a single sample interval under any realistic conditions.
                guard drop <= Self.dropoutFilterBar else { continue }
                drops[gas, default: [:]][tankIdx, default: 0] += drop
            }
            // Advance lastKnownGas after attribution so the next segment inherits the new gas.
            if let g = curr.currentGas, g >= 0, g < gasMixCount { lastKnownGas = g }
        }
        // For each gas mix, pick the tank with the largest accumulated pressure drop.
        // Trust unconditionally when no competing tank exists (runnerUp == 0). Otherwise
        // require a convincing absolute margin or ratio over the runner-up to avoid
        // temperature-artifact false positives. The ratio check handles short or shallow
        // dives where genuine consumption is small in absolute terms but clearly dominant.
        var result: [Int: Int] = [:]
        for (mix, tankDrops) in drops {
            let sorted = tankDrops.sorted { $0.value > $1.value }
            guard let best = sorted.first, best.value > 0 else { continue }
            let runnerUp = sorted.dropFirst().first?.value ?? 0
            let margin = best.value - runnerUp
            let ratio  = runnerUp > 0 ? best.value / runnerUp : Double.infinity
            guard runnerUp == 0 || margin >= Self.pressureNoiseCeilingBar || ratio >= Self.pressureDropRatioThreshold else { continue }
            result[mix] = best.key
        }
        // Only trust the result when at least minMappings confirmed and every mapped mix
        // resolves to a distinct tank (no two mixes pointing at the same AI transmitter).
        guard result.count >= minMappings, Set(result.values).count == result.count else { return nil }
        return result
    }

    /// Resolves the O2/He fractions and the gas-mix index for a single tank, applying
    /// device-family-specific fallback tiers when the DC reports DC_GASMIX_UNKNOWN.
    static func resolveGasMix(
        mixIndex: Int,
        tankIndex: Int,
        tankCount: Int,
        tankUsage: GasUsage,
        dcGasMixes: [GasMix],
        profileGasMixOrder: [Int],
        deviceFamily: DeviceFamily?,
        headerGasMix: Int?
    ) -> (o2: Double, he: Double, resolvedMixIdx: Int?) {
        let o2: Double
        let he: Double
        var resolvedMixIdx: Int? = nil
        if mixIndex == Self.unreadableGasMix {
            // The tank's mix is known but could not be read (gasMixReferencesByPosition):
            // no other mix's gas is inferred for it; the no-gas-data default applies.
            DiveComputerLog.shared.log("Tank \(tankIndex): its gas mix could not be read; defaulting to 21% O2", level: .warning)
            o2 = 0.21
            he = 0.0
        } else if mixIndex >= 0 && mixIndex < dcGasMixes.count {
            o2 = dcGasMixes[mixIndex].oxygen
            he = dcGasMixes[mixIndex].helium
            resolvedMixIdx = mixIndex
        } else if deviceFamily == .shearwaterPetrel && tankIndex < dcGasMixes.count {
            // Shearwater-only: tank N uses mix N (DC_GASMIX_UNKNOWN for tanks without AI pod)
            o2 = dcGasMixes[tankIndex].oxygen
            he = dcGasMixes[tankIndex].helium
            resolvedMixIdx = tankIndex
        } else if deviceFamily != .halcyonSymbios,
                  tankIndex < profileGasMixOrder.count, profileGasMixOrder[tankIndex] < dcGasMixes.count {
            // DC_GASMIX_UNKNOWN on non-Shearwater: infer from profile appearance order.
            // Halcyon Symbios is excluded for two reasons: (a) tank enumeration order is
            // driven by transmitter wake-up time, decoupled from gas-switch order; (b) on
            // CCR dives unpaired transmitters carry DC_GASMIX_UNKNOWN by design (the O2 supply
            // is given pure oxygen before this, isSymbiosOxygenSupply) and have no corresponding
            // breathed mix — mapping them to "N-th breathed mix" is semantically wrong. Halcyon
            // falls to the positional tier below.
            if tankIndex >= dcGasMixes.count {
                DiveComputerLog.shared.log("Tank \(tankIndex): \(tankCount) tanks but only \(dcGasMixes.count) mixes; using profile-order fallback", level: .warning)
            }
            o2 = dcGasMixes[profileGasMixOrder[tankIndex]].oxygen
            he = dcGasMixes[profileGasMixOrder[tankIndex]].helium
            resolvedMixIdx = profileGasMixOrder[tankIndex]
        } else if tankIndex < dcGasMixes.count {
            // Positional last resort: no profile evidence for this tank's gas
            DiveComputerLog.shared.log("Tank \(tankIndex): no profile-order evidence; using positional mix \(tankIndex) (\(Int(exactly: (dcGasMixes[tankIndex].oxygen * 100).rounded(.towardZero)).map(String.init) ?? "?")% O2)", level: .info)
            o2 = dcGasMixes[tankIndex].oxygen
            he = dcGasMixes[tankIndex].helium
            resolvedMixIdx = tankIndex
        } else if let firstMix = dcGasMixes.first {
            DiveComputerLog.shared.log("Tank \(tankIndex): out of range; using first available mix (\(Int(exactly: (firstMix.oxygen * 100).rounded(.towardZero)).map(String.init) ?? "?")% O2)", level: .warning)
            o2 = firstMix.oxygen
            he = firstMix.helium
        } else {
            let pct = headerGasMix ?? 21
            DiveComputerLog.shared.log("Tank \(tankIndex): no gas mix data; defaulting to \(pct)% O2", level: .warning)
            o2 = Double(pct) / 100.0
            he = 0.0
        }
        return (o2, he, resolvedMixIdx)
    }

    /// Converts a DiveComputerKit SampleEvent to a BlueDive DiveProfileEvent
    private static func convertDiveEvent(_ event: SampleEvent) -> DiveProfileEvent {
        switch event {
        case .ascent:
            return .ascent
        case .violation:
            return .violation
        case .decoStop:
            return .decoStop
        case .gasChange:
            return .gasChange
        case .bookmark:
            return .bookmark
        case .safetyStop(let mandatory):
            return .safetyStop(mandatory)
        case .ceiling:
            return .ceiling
        case .po2:
            return .po2
        case .deepStop:
            return .deepStop
        }
    }

    /// Remaps `currentGas` on each profile point from gas-mix index to tank-array index
    /// so consumers can index directly into `Dive.tanks`. Points whose gas-mix index has
    /// no mapping (e.g. filtered-out mixes) retain `currentGas = nil`.
    static func remapProfileCurrentGas(
        _ points: [DiveProfilePoint],
        using gasMixToTankIndex: [Int: Int]
    ) -> [DiveProfilePoint] {
        points.map { point in
            guard let gasIdx = point.currentGas, gasIdx >= 0 else { return point }
            return DiveProfilePoint(
                time: point.time, depth: point.depth, temperature: point.temperature,
                tankPressure: point.tankPressure, tankPressures: point.tankPressures,
                ndl: point.ndl, ceilingDepth: point.ceilingDepth,
                ceilingTime: point.ceilingTime, cns: point.cns, ppo2: point.ppo2,
                sensorPPO2: point.sensorPPO2, events: point.events,
                currentGas: gasMixToTankIndex[gasIdx], setpoint: point.setpoint,
                tts: point.tts, rbt: point.rbt,
                heartRate: point.heartRate
            )
        }
    }

    /// Consolidates DiveComputerKit profile points by merging event-only points into their
    /// corresponding time-based points, and synthesising events from DC_SAMPLE_DECO data.
    ///
    /// Events are only added when the dive computer explicitly reports them via DC_SAMPLE_EVENT
    /// or when a mandatory deco obligation is present (decoStop depth set for DC_DECO_DECOSTOP, or,
    /// on the EON Steel family, for a deep stop with the computer's ceiling:
    /// `DiveParser.deepStopDepthIsCeiling`).
    /// NDL=0 alone does not generate a synthetic event.
    static func consolidateProfilePoints(
        _ profile: [ProfileSample]
    ) -> [DiveProfilePoint] {
        // Group all points by their timestamp (seconds)
        var pointsByTime: [(time: TimeInterval, points: [ProfileSample])] = []
        var lastTime: TimeInterval?

        for point in profile {
            if point.time == lastTime, !pointsByTime.isEmpty {
                pointsByTime[pointsByTime.count - 1].points.append(point)
            } else {
                pointsByTime.append((time: point.time, points: [point]))
                lastTime = point.time
            }
        }

        var result: [DiveProfilePoint] = []

        for group in pointsByTime {
            // Every value comes from the group's last point — the interval's own point, written
            // once the interval is complete — never from an event point built earlier in the
            // interval (a gas change, a bookmark), which still carries the previous sample's
            // depth, a stale single pressure without the per-tank readings, and the previous
            // deco state (e.g. the deco sample the Suunto EON Steel sends at the end of the
            // interval since libdivecomputer bc5582c). Only the events, the per-sensor PPO₂, the
            // gas and the heart rate below are gathered from every point of the group.
            let sample = group.points.last ?? group.points[0]
            // Collect explicit events from all points at this timestamp, deduplicating by type
            // (a computer firing both SAMPLE_EVENT_GASCHANGE and DC_SAMPLE_GASMIX at the same
            // timestamp would otherwise produce two .gasChange entries)
            var seen = Set<DiveProfileEvent>()
            var allEvents: [DiveProfileEvent] = group.points.flatMap { $0.events }
                .map { convertDiveEvent($0) }
                .filter { seen.insert($0).inserted }

            // Synthesize a decoStop event from DC_SAMPLE_DECO data when the dive computer
            // reports a mandatory deco obligation (decoStop depth is set for DC_DECO_DECOSTOP and,
            // on the EON Steel family, for a deep stop with the computer's ceiling).
            // NDL=0 alone does not imply a deco obligation and must not generate a synthetic event.
            // Gated on > 0, not just non-nil: a reported-but-zero ceiling is not a real
            // obligation, matching the ceilingDepth/ceilingTime gate below.
            if (sample.decoStop ?? 0) > 0 {
                // Mandatory deco stop (see above)
                if !allEvents.contains(.decoStop) {
                    allEvents.append(.decoStop)
                }
            }

            let perTank: [Int: Double]? = sample.pressures.isEmpty ? nil : sample.pressures
            // Derive tankPressure from per-tank dict when available:
            // prefer tank 0 (primary), then lowest-index tank, then legacy single value
            let primaryPressure: Double? = perTank.flatMap { dict in
                dict[0] ?? dict.min(by: { $0.key < $1.key })?.value
            } ?? sample.pressure

            // Merge per-sensor PPO2 across all points at this timestamp; the later point wins on
            // conflict, so the interval's own point has the last word.
            var mergedSensors: [Int: Double] = [:]
            for p in group.points { mergedSensors.merge(p.sensorPPO2) { _, new in new } }
            let sensorPPO2: [Int: Double]? = mergedSensors.isEmpty ? nil : mergedSensors

            // Use the last non-nil currentGas from this group — carries the most recent gas context.
            let currentGas: Int? = group.points.compactMap { $0.currentGas }.last

            // CCR setpoint (DC_SAMPLE_SETPOINT, bar) in effect at this sample as DiveComputerKit
            // reports it; nil when none is (e.g. on open-circuit bailout). The interval's own
            // point's, not the last non-nil value: an event point built before a bailout cleared
            // it would otherwise outlive the cleared state. Stored through DiveProfilePoint's rule
            // (0 or non-finite = no setpoint).
            let setpoint: Double? = sample.setpoint

            // Time to surface (DC_SAMPLE_DECO, seconds) and remaining bottom time
            // (DC_SAMPLE_RBT, minutes, reported in this interval only), from the interval's own
            // point. Stored through DiveProfilePoint's rules (a TTS of 0 is
            // none: libdivecomputer backends write 0 when the computer reports no TTS).
            let tts: Double? = sample.tts.map { Double($0) / 60.0 }
            let rbt: Double? = sample.reportedRBT.map { Double($0) }

            // Heart rate (bpm) reported in this interval only, never the value DiveComputerKit
            // carries forward. Stored through DiveProfilePoint's rule (0 bpm is no belt).
            // Bearing is not kept (DECISIONS.md L18: units differ between families).
            let heartRate: Double? = group.points.compactMap(\.reportedHeartbeat).last.map { Double($0) }

            result.append(DiveProfilePoint(
                time: sample.time / 60.0, // DiveComputerKit uses seconds, BlueDive uses minutes
                depth: sample.depth,
                temperature: sample.temperature,
                tankPressure: primaryPressure,
                tankPressures: perTank,
                ndl: sample.ndl.map { Double($0) / 60.0 }, // Seconds to minutes
                // decoStop is the libdc per-sample ceiling in metres, and this path
                // hardcodes importDistanceUnit = "meters". Gated on > 0 so a
                // reported-but-zero ceiling never reaches the sample — a literal 0 is not a
                // real obligation, and the Subsurface and Garmin importers already exclude
                // it the same way (see the fuller rationale on hasCeilingData in
                // UnifiedDiveChartFixed.swift).
                ceilingDepth: (sample.decoStop ?? 0) > 0 ? sample.decoStop : nil,
                // decoTime is the libdc per-sample remaining stop time in seconds. Also
                // requires the ceiling depth to be valid so there can be no orphaned stop
                // time with no matching ceiling.
                ceilingTime: (sample.decoStop ?? 0) > 0 ? sample.decoTime.map { Double($0) / 60.0 } : nil,
                cns: sample.cns,
                ppo2: sample.po2,
                sensorPPO2: sensorPPO2,
                events: allEvents,
                currentGas: currentGas,
                setpoint: setpoint,
                tts: tts,
                rbt: rbt,
                heartRate: heartRate
            ))
        }

        return result
    }

    /// Derives per-tank `usageStartTime` / `usageEndTime` from gas-switch events in the profile.
    /// Times are stored in seconds to match the convention expected by RMV/SAC calculations.
    ///
    /// - Parameters:
    ///   - tanks: Tank array to annotate.
    ///   - gasMixToTankIndex: Maps gas-mix index (as reported by `currentGas` / DC_SAMPLE_GASMIX)
    ///     to the corresponding index in `tanks`. Built during tank construction so that the
    ///     `dcTanks` path (where `tank.gasMix` ≠ array index) and filtered gas-mix paths are
    ///     handled correctly. When two tanks share the same gas-mix index (e.g. twinset sharing
    ///     a back-gas blend) the first tank in array order wins: the dictionary is built with
    ///     a `[resolved] == nil` guard so only the earliest tank keeps the entry and receives
    ///     usage times. This is intentional — tank 0 (the primary cylinder) should own the
    ///     gas-switch usage times for a shared blend.
    ///   - initialGasMixIndex: First gas-mix index active at dive start, derived from
    ///     `orderedGasMixIndices`. Opens a t=0 segment for the primary tank that the dive computer
    ///     never reports as an explicit switch event.
    ///   - profileSamples: Consolidated BlueDive profile points.
    static func applyGasSwitchUsageTimes(
        to tanks: [TankData],
        gasMixToTankIndex: [Int: Int],
        initialGasMixIndex: Int?,
        profileSamples: [DiveProfilePoint],
        switchesToUnknownGasEndUsage: Bool = false
    ) -> [TankData] {
        // currentGas on profile samples is already a tank-array index (remapped before storage).
        // Negative values are filtered out; nil means no gas context at this sample — except
        // with switchesToUnknownGasEndUsage (a dive with an unreadable gas mix), where a switch
        // with no gas is a switch to that mix: it ends the open tank's window (tank -1 is none).
        let rawSwitches: [(time: Double, tankIdx: Int)] = profileSamples
            .filter { $0.events.contains(.gasChange) }
            .compactMap { sample in
                guard let tankIdx = sample.currentGas else {
                    return switchesToUnknownGasEndUsage ? (time: sample.time, tankIdx: -1) : nil
                }
                guard tankIdx >= 0 else { return nil }
                return (time: sample.time, tankIdx: tankIdx)
            }
            .sorted { $0.time < $1.time }
        guard !rawSwitches.isEmpty else {
            // Single-tank dive with no gas-change events: seed a full-dive segment so
            // RMV/SAC is available for the most common case (one tank, one gas, no switches).
            guard let initMix = initialGasMixIndex, initMix >= 0,
                  let initTankIdx = gasMixToTankIndex[initMix],
                  let endTime = profileSamples.last?.time, endTime > 0 else { return tanks }
            return tanks.enumerated().map { (idx, tank) in
                guard idx == initTankIdx,
                      tank.usageStartTime == nil, tank.usageEndTime == nil else { return tank }
                return TankData(
                    id: tank.id,
                    o2: tank.o2, he: tank.he,
                    volume: tank.volume,
                    startPressure: tank.startPressure,
                    endPressure: tank.endPressure,
                    workingPressure: tank.workingPressure,
                    tankMaterial: tank.tankMaterial,
                    tankType: tank.tankType,
                    usageStartTime: 0,
                    usageEndTime: endTime * 60.0
                )
            }
        }

        // Coalesce near-simultaneous switches (within 1e-6 minutes ≈ 60 μs) to the last
        // event at that instant. Prevents a rapid A→B→A double-flip from creating a tiny
        // non-contiguous gap that would falsely trigger the switch-back guard.
        let switches = rawSwitches.reduce(into: [(time: Double, tankIdx: Int)]()) { acc, s in
            if let last = acc.last, abs(last.time - s.time) < 1e-6 {
                acc[acc.count - 1] = s
            } else {
                acc.append(s)
            }
        }

        let diveEndMinutes = max(profileSamples.last?.time ?? 0, switches.last!.time)

        // Build (tankArrayIndex, startMinutes, endMinutes) segments.
        var segments: [(tank: Int, start: Double, end: Double)] = []

        // Open a t=0 segment for the initial gas — derived from profile data, not hardcoded.
        // The dive computer never emits an explicit switch event for the starting gas, so we
        // infer it from the first gas-mix index seen in the profile via orderedGasMixIndices.
        // Guard against a DC that re-asserts the starting gas as its first switch event: if
        // switches[0] targets the same tank as initTankIdx, the switch itself already covers
        // the full segment — seeding a duplicate would create mine.count == 2 and falsely
        // trigger the switch-back skip for the primary tank.
        if let initMix = initialGasMixIndex, initMix >= 0,
           let initTankIdx = gasMixToTankIndex[initMix],
           switches[0].tankIdx != initTankIdx,
           switches[0].time > 0 {
            segments.append((tank: initTankIdx, start: 0.0, end: switches[0].time))
        }

        for i in 0..<switches.count {
            let endTime = i + 1 < switches.count ? switches[i + 1].time : diveEndMinutes
            segments.append((tank: switches[i].tankIdx, start: switches[i].time, end: endTime))
        }

        return tanks.enumerated().map { (idx, tank) in
            guard tank.usageStartTime == nil && tank.usageEndTime == nil else { return tank }
            let mine = segments.filter { $0.tank == idx }
            guard !mine.isEmpty else { return tank }
            // Merge contiguous same-tank segments produced by duplicate switch events
            // (e.g. OSTC-style computers that re-emit gasChange at adjacent samples).
            // Epsilon tolerance guards against sub-ulp float drift from seconds/minutes conversion.
            let merged = mine.reduce(into: [(tank: Int, start: Double, end: Double)]()) { acc, seg in
                if let last = acc.last, abs(last.end - seg.start) < 1e-6 {
                    acc[acc.count - 1] = (tank: last.tank, start: last.start, end: seg.end)
                } else {
                    acc.append(seg)
                }
            }
            // Drop zero-duration segments (e.g. seed at t=0 when first switch is also at t=0,
            // or a trailing gas-change on the very last sample).
            let valid = merged.filter { $0.end > $0.start }
            // Skip tanks used in multiple non-contiguous segments (switch-back dives).
            // A single usageStart…usageEnd span would cover the gap and inflate the RMV/SAC
            // denominator, producing a falsely low consumption rate.
            guard valid.count == 1 else { return tank }
            return TankData(
                id: tank.id,
                o2: tank.o2, he: tank.he,
                volume: tank.volume,
                startPressure: tank.startPressure,
                endPressure: tank.endPressure,
                workingPressure: tank.workingPressure,
                tankMaterial: tank.tankMaterial,
                tankType: tank.tankType,
                usageStartTime: valid[0].start * 60.0,
                usageEndTime: valid[0].end * 60.0
            )
        }
    }

    // MARK: - Computer Tanks

    /// The tank format for a cylinder the dive computer flags as a closed-circuit rebreather's
    /// diluent or oxygen (libdivecomputer's `dc_usage_t`); nil for any other usage, which
    /// leaves the format unset as before.
    static func tankType(forUsage usage: GasUsage) -> String? {
        switch usage {
        case .diluent: return "Diluent"
        case .oxygen:  return "O2"
        case .none, .sidemount: return nil
        }
    }

    /// The format for a computer tank: its own usage flag, else the flag of the gas mix the
    /// computer reports it is on (Divesoft flags only the mix). A mix matched by pressure
    /// inference or by position gives no format: a guessed match must not label a tank, or a
    /// breathed tank (e.g. a Shearwater bailout landing on the diluent) would silently leave
    /// RMV/SAC.
    private static func tankType(for tank: DiveData.Tank, dcGasMixes: [GasMix]) -> String? {
        if let type = tankType(forUsage: tank.usage) { return type }
        // DC_GASMIX_UNKNOWN (UInt32.max) and `unreadableGasMix` (-2) fall outside the indices.
        guard dcGasMixes.indices.contains(tank.gasMix) else { return nil }
        return tankType(forUsage: dcGasMixes[tank.gasMix].usage)
    }

    /// Whether a tank is a Halcyon Symbios CCR's oxygen supply: flagged oxygen (the
    /// rebreather record's cylinder) with no gas mix of its own. The Symbios gas table has no
    /// oxygen slot, so a reported 100 % gas is an open-circuit bottle, never this cylinder.
    static func isSymbiosOxygenSupply(_ tank: DiveData.Tank, dcGasMixes: [GasMix],
                                      deviceFamily: DeviceFamily?) -> Bool {
        deviceFamily == .halcyonSymbios && tank.usage == .oxygen
            && !dcGasMixes.indices.contains(tank.gasMix)
    }

    /// Whether a Shearwater dive's transmitters carry the rebreather flags libdivecomputer
    /// sets on CC/CC2/SC dives (transmitter named "O…"/"D…", or the HP-CCR slots). Such a
    /// dive's gases are matched by `shearwaterCCRMixForTank`, never by position across groups.
    private static func isFlaggedShearwaterCCR(_ dcTanks: [DiveData.Tank], deviceFamily: DeviceFamily?) -> Bool {
        deviceFamily == .shearwaterPetrel && dcTanks.contains { $0.usage == .oxygen || $0.usage == .diluent }
    }

    /// The gas mix of each non-oxygen transmitter on a flagged Shearwater CCR dive
    /// ([tank index → mix index]). Shearwater lists its open-circuit gases (bailouts) and its
    /// diluents, never the oxygen supply, and reports no mix for any transmitter
    /// (`DC_GASMIX_UNKNOWN`). So a diluent transmitter is matched only to a diluent mix and
    /// any other transmitter only to an open-circuit mix: by pressure inference within that
    /// group, then the group's remaining mixes in the order the profile first breathes them,
    /// then in list order (a single transmitter and a single mix in a group are matched at
    /// once). The oxygen transmitter takes no mix; an unclaimed mix (a bailout without a
    /// transmitter) becomes a gas-only tank.
    private static func shearwaterCCRMixForTank(
        _ dcTanks: [DiveData.Tank], dcGasMixes: [GasMix], profile: [ProfileSample], profileGasMixOrder: [Int]
    ) -> [Int: Int] {
        let diluentMixes = dcGasMixes.indices.filter { dcGasMixes[$0].usage == .diluent }
        let openCircuitMixes = dcGasMixes.indices.filter { dcGasMixes[$0].usage != .diluent }
        let diluentTanks = dcTanks.indices.filter { dcTanks[$0].usage == .diluent }
        let otherTanks = dcTanks.indices.filter { dcTanks[$0].usage != .diluent && dcTanks[$0].usage != .oxygen }

        var mixForTank: [Int: Int] = [:]
        for (tanks, mixes) in [(diluentTanks, diluentMixes), (otherTanks, openCircuitMixes)]
        where !tanks.isEmpty && !mixes.isEmpty {
            var group: [Int: Int] = [:]
            if tanks.count > 1 || mixes.count > 1,
               let inferred = inferShearwaterGasMixToTank(
                   profile: profile, tankCount: dcTanks.count, gasMixCount: dcGasMixes.count,
                   minMappings: 1, tankIndices: tanks, mixIndices: Set(mixes)) {
                for (mix, tank) in inferred { group[tank] = mix }
            }
            var remaining: [Int] = []
            for mix in profileGasMixOrder.filter(mixes.contains) + mixes
            where !remaining.contains(mix) && !group.values.contains(mix) {
                remaining.append(mix)
            }
            for (tank, mix) in zip(tanks.filter { group[$0] == nil }, remaining) { group[tank] = mix }
            mixForTank.merge(group) { first, _ in first }
        }
        return mixForTank
    }

    /// Builds the tank list from the tanks the dive computer reports (DC_FIELD_TANK), plus a
    /// gas-only tank for every gas mix no tank claims, and the gas-mix index → tank-array index
    /// map used to remap the profile's currentGas and derive usage times. `oxygenSupplyTanks`
    /// holds the indices of a flagged Shearwater CCR's oxygen transmitters and of a Halcyon
    /// Symbios CCR's oxygen supply, given pure oxygen because the
    /// computer reports no gas for them (`merge` keeps a user's near-pure value).
    ///
    /// Shared by the first download (`makeDive`) and the re-download merge
    /// (`merge`) so both assign gases to tanks identically: a re-download must not
    /// fall back to "tank N = mix N" where the first download used pressure inference.
    static func buildTanksFromComputerTanks(
        _ dcTanks: [DiveData.Tank],
        diveData: DiveData,
        deviceFamily: DeviceFamily?,
        filterUnusedTanks: Bool
    ) -> (tanks: [TankData], gasMixToTankIndex: [Int: Int], oxygenSupplyTanks: Set<Int>) {
        let dcGasMixes = diveData.gasMixes ?? []
        let profileGasMixOrder = Self.orderedGasMixIndices(from: diveData)
        var linkedTanks: [TankData] = []
        var oxygenSupplyTanks: Set<Int> = []
        var gasMixToTankIndex: [Int: Int] = [:]

        // For Shearwater AI dives: derive gas-mix→tank assignment from pressure data.
        // The DC always reports DC_GASMIX_UNKNOWN, so "tank N = mix N" (tier 2) is
        // unreliable when AI transmitter slot order ≠ gas configuration slot order.
        // minMappings=1: even a single confirmed mapping is useful — if exactly one
        // (mix, tank) pair remains undetermined after inference, it is forced by
        // elimination (the only remaining slot must be the only remaining mix).
        let pressureGuidedMixForTank: [Int: Int]  // [tankIndex → mixIndex]
        let flaggedCCR = Self.isFlaggedShearwaterCCR(dcTanks, deviceFamily: deviceFamily)
        if flaggedCCR {
            // Shearwater CCR: gases follow the transmitter flags (see shearwaterCCRMixForTank).
            pressureGuidedMixForTank = Self.shearwaterCCRMixForTank(
                dcTanks, dcGasMixes: dcGasMixes, profile: diveData.profile, profileGasMixOrder: profileGasMixOrder)
            for (tankIdx, mixIdx) in pressureGuidedMixForTank { gasMixToTankIndex[mixIdx] = tankIdx }
        } else if deviceFamily == .shearwaterPetrel, dcGasMixes.count > 1,
           var pgMap = Self.inferShearwaterGasMixToTank(
               profile: diveData.profile,
               tankCount: dcTanks.count,
               gasMixCount: dcGasMixes.count,
               minMappings: 1) {
            // If exactly one mix→tank pair is still undetermined, it is forced by
            // elimination: the sole remaining tank slot can only hold the sole
            // remaining mix. This handles dives where only one gas is ever breathed.
            let unmappedMixes = Set(dcGasMixes.indices).subtracting(pgMap.keys)
            let unassignedTanks = Set(0..<dcTanks.count).subtracting(pgMap.values)
            if unmappedMixes.count == 1, unassignedTanks.count == 1,
               let lastMix = unmappedMixes.first, let lastTank = unassignedTanks.first {
                pgMap[lastMix] = lastTank
            }
            pressureGuidedMixForTank = Dictionary(uniqueKeysWithValues: pgMap.map { ($0.value, $0.key) })
            for (mixIdx, tankIdx) in pgMap { gasMixToTankIndex[mixIdx] = tankIdx }
        } else {
            pressureGuidedMixForTank = [:]
        }

        for (index, tank) in dcTanks.enumerated() {
            let o2: Double
            let he: Double
            var resolvedMixIdx: Int? = nil

            if flaggedCCR && tank.usage == .oxygen {
                // The rebreather's oxygen supply: Shearwater lists no mix for it. Owner decision
                // (DECISIONS.md L10): the computer's oxygen flag is taken as pure oxygen.
                // No profile sample or usage window points at it (not in gasMixToTankIndex).
                o2 = 1.0
                he = 0.0
                oxygenSupplyTanks.insert(index)
            } else if let mixIdx = pressureGuidedMixForTank[index], mixIdx < dcGasMixes.count {
                // Pressure-guided: use the gas mix whose pressure matched this tank.
                // gasMixToTankIndex was already pre-populated above.
                o2 = dcGasMixes[mixIdx].oxygen
                he = dcGasMixes[mixIdx].helium
            } else if flaggedCCR {
                // No mix of this transmitter's group is left: no gas data, never another
                // group's gas (a diluent or bailout on the wrong transmitter).
                DiveComputerLog.shared.log("Tank \(index): no gas mix of its kind; defaulting to 21% O2", level: .warning)
                o2 = 0.21
                he = 0.0
            } else if Self.isSymbiosOxygenSupply(tank, dcGasMixes: dcGasMixes, deviceFamily: deviceFamily) {
                // A Halcyon Symbios CCR's oxygen supply (its rebreather record, flagged oxygen):
                // the gas table has no oxygen slot. Owner decision (DECISIONS.md L10, 2026-12-18):
                // pure oxygen, as for Shearwater, never another gas: a reported 100 % gas is an
                // open-circuit bottle and keeps its own tank. No profile sample points at it.
                o2 = 1.0
                he = 0.0
                oxygenSupplyTanks.insert(index)
            } else {
                let result = Self.resolveGasMix(
                    mixIndex: tank.gasMix,
                    tankIndex: index,
                    tankCount: dcTanks.count,
                    tankUsage: tank.usage,
                    dcGasMixes: dcGasMixes,
                    profileGasMixOrder: profileGasMixOrder,
                    deviceFamily: deviceFamily,
                    headerGasMix: diveData.gasMix
                )
                o2 = result.o2
                he = result.he
                resolvedMixIdx = result.resolvedMixIdx
                if let resolved = resolvedMixIdx, gasMixToTankIndex[resolved] == nil {
                    gasMixToTankIndex[resolved] = index
                }
            }

            // When the dive computer header reports no begin/end pressure (pressure pod scenario),
            // derive start and end pressure from the first/last non-zero profile sample.
            let profilePressures = (tank.beginPressure <= 0 || tank.endPressure <= 0)
                ? Self.pressureRangeFromProfile(diveData.profile, tankIndex: index)
                : (start: nil, end: nil)
            let startPressure = Self.resolvedPressure(header: tank.beginPressure, fallback: profilePressures.start)
            let endPressure   = Self.resolvedPressure(header: tank.endPressure,   fallback: profilePressures.end)
            linkedTanks.append(TankData(
                o2: o2, he: he,
                volume: tank.volume > 0 ? tank.volume : nil,
                startPressure: startPressure,
                endPressure: endPressure,
                workingPressure: tank.workingPressure > 0 ? tank.workingPressure : nil,
                tankType: Self.tankType(for: tank, dcGasMixes: dcGasMixes)
            ))
        }

        // Add TankData for gas mixes not yet claimed by any AI tank.
        // Handles dives with fewer AI transmitters than gas mixes — e.g. one AI back-gas
        // plus N non-AI stage/deco bottles. Non-AI tanks carry gas mix data only;
        // they have no pressure data because there is no transmitter for them.
        let needsFilter = filterUnusedTanks && (deviceFamily.map { Self.familiesNeedingSwiftTankFilter.contains($0) } ?? true)
        let usedMixIndicesForSupplement = needsFilter ? Self.usedGasMixIndices(from: diveData) : nil
        for mixIdx in dcGasMixes.indices {
            guard gasMixToTankIndex[mixIdx] == nil else { continue }
            if let used = usedMixIndicesForSupplement, !used.contains(mixIdx) { continue }
            let tankIdx = linkedTanks.count
            gasMixToTankIndex[mixIdx] = tankIdx
            linkedTanks.append(TankData(o2: dcGasMixes[mixIdx].oxygen, he: dcGasMixes[mixIdx].helium,
                                        tankType: Self.tankType(forUsage: dcGasMixes[mixIdx].usage)))
        }

        return (linkedTanks, gasMixToTankIndex, oxygenSupplyTanks)
    }

    /// The stored tank each rebuilt tank keeps its id and user details from on a re-download.
    /// When the stored dive has as many tanks as the rebuild, every tank pairs by position (the
    /// same download gives the same tanks, so a gas the user edited keeps its details). When the
    /// count differs — "Filter unused tanks" toggled between downloads, or a CCR bailout an
    /// earlier version put on the O₂ transmitter now getting its own tank — transmitter slots
    /// (index < `transmitterCount`) still pair by position and a gas-only tank pairs by its gas
    /// (O₂ and He percentages) among the stored tanks after the transmitter slots, each used
    /// once and in order, so a gas the rebuild adds or drops does not move another tank's
    /// details; any gas-only tank still unpaired takes the next leftover stored one in order (a
    /// gas the user edited). The stored dive records no transmitter count, so the new download's
    /// is used; extra stored tanks are dropped.
    private static func storedTanks(for built: [TankData], existing: [TankData], transmitterCount: Int) -> [TankData?] {
        if existing.count == built.count { return existing.map { $0 } }
        var paired = [TankData?](repeating: nil, count: built.count)
        let slots = min(transmitterCount, built.count)
        for index in 0..<min(slots, existing.count) { paired[index] = existing[index] }
        guard slots < built.count else { return paired }
        var spare = Array(existing.dropFirst(slots))
        for index in slots..<built.count {
            if let match = spare.firstIndex(where: {
                $0.o2Percentage == built[index].o2Percentage && $0.hePercentage == built[index].hePercentage
            }) {
                paired[index] = spare.remove(at: match)
            }
        }
        var leftovers = spare.makeIterator()
        for index in slots..<built.count where paired[index] == nil { paired[index] = leftovers.next() }
        return paired
    }

    // MARK: - Convert to BlueDive Dive

    /// When a downloaded dive ended, for the next dive of the same download's surface interval:
    /// its start plus the computer's dive time when it reports one, else the last sample's time
    /// (CLAUDE.md "Dive Duration", surface intervals within one Bluetooth download).
    static func endTime(of downloaded: DiveData) -> Date {
        downloaded.datetime.addingTimeInterval(downloaded.reportedDivetime ?? downloaded.divetime)
    }

    /// The stored surface interval of a downloaded dive starting at `start`, after a previous
    /// dive ending at `previousEnd` ("0h 00m" without one), and whether the dive is repetitive
    /// (less than 24 hours after it). Shared by `makeDive` and by saving a download's new dives
    /// for a diver afterwards (`BluetoothBatchSequencing`), so both store the same value.
    static func surfaceInterval(from previousEnd: Date?, to start: Date) -> (text: String, isRepetitive: Bool) {
        guard let previousEnd else { return ("0h 00m", false) }
        let intervalSeconds = start.timeIntervalSince(previousEnd)
        // Int(exactly:), never Int(_:), which traps on a non-finite or huge value.
        guard intervalSeconds > 0, let totalMinutes = Int(exactly: (intervalSeconds / 60).rounded(.towardZero)) else {
            return ("0h 00m", false)
        }
        let days    = totalMinutes / 1440
        let hours   = (totalMinutes % 1440) / 60
        let minutes = totalMinutes % 60
        let text = days > 0
            ? "\(days)d \(hours)h \(String(format: "%02d", minutes))m"
            : "\(hours)h \(String(format: "%02d", minutes))m"
        // A dive is repetitive if the surface interval is less than 24 hours (1440 minutes)
        return (text, totalMinutes < 1440)
    }

    /// A new logbook dive from a downloaded dive.
    static func makeDive(from downloaded: DiveData, diveNumber: Int, previousDiveEndTime: Date?, diverName: String,
                         context: DiveImportContext) -> Dive {
        let diveData = gasMixReferencesByPosition(downloaded)
        // Convert the dive profile, merging event-only points into time-based points.
        // currentGas is remapped from gas-mix index to tank-array index after gasMixToTankIndex
        // is built (see below), so rawProfileSamples is an intermediate variable.
        let rawProfileSamples = Self.consolidateProfilePoints(diveData.profile)

        // Average depth recorded by the computer, or the time-weighted profile average
        // when the computer does not report one (resolved by DiveComputerKit's DiveParser)
        let averageDepth: Double = diveData.avgDepth

        // Extract min/max temperatures from the profile
        let profileTemperatures = diveData.profile.compactMap { $0.temperature }
        let minTemperature: Double? = diveData.minTemperature.flatMap { $0.isFinite ? $0 : nil } ?? profileTemperatures.min() ?? (diveData.temperature.isFinite ? diveData.temperature : nil)
        let maxTemperature: Double? = diveData.maxTemperature.flatMap { $0.isFinite ? $0 : nil } ?? profileTemperatures.max()

        // Build tanks with inline gas data from the dive computer.
        // Also build gasMixToTankIndex: maps gas-mix index (as reported by DC_SAMPLE_GASMIX /
        // currentGas in profile) to the corresponding position in linkedTanks.
        let dcGasMixes = diveData.gasMixes ?? []
        var linkedTanks: [TankData] = []
        var gasMixToTankIndex: [Int: Int] = [:]
        let profileGasMixOrder = Self.orderedGasMixIndices(from: diveData)

        if let dcTanks = diveData.tanks, !dcTanks.isEmpty {
            (linkedTanks, gasMixToTankIndex, _) = Self.buildTanksFromComputerTanks(
                dcTanks,
                diveData: diveData,
                deviceFamily: context.deviceFamily,
                filterUnusedTanks: context.filterUnusedTanks
            )
        } else if !diveData.tankPressure.isEmpty {
            let o2Fraction = Double(diveData.gasMix ?? 21) / 100.0
            let startP = diveData.tankPressure.first(where: { $0 > 0 })
            let endP   = diveData.tankPressure.last(where:  { $0 > 0 })
            linkedTanks.append(TankData(o2: o2Fraction, he: 0.0, startPressure: startP, endPressure: endP))
            gasMixToTankIndex[0] = 0
        } else if !dcGasMixes.isEmpty {
            let needsFilter = context.filterUnusedTanks && (context.deviceFamily.map { Self.familiesNeedingSwiftTankFilter.contains($0) } ?? true)
            let usedMixes = needsFilter ? Self.usedGasMixIndices(from: diveData) : nil
            var tankIdx = 0
            linkedTanks = dcGasMixes.enumerated().compactMap { (index, mix) in
                if let used = usedMixes {
                    guard used.contains(index) else { return nil }
                }
                gasMixToTankIndex[index] = tankIdx
                tankIdx += 1
                return TankData(o2: mix.oxygen, he: mix.helium, tankType: Self.tankType(forUsage: mix.usage))
            }
        } else {
            let o2Fraction = Double(diveData.gasMix ?? 21) / 100.0
            linkedTanks.append(TankData(o2: o2Fraction, he: 0.0))
            gasMixToTankIndex[0] = 0
        }

        // Remap profile currentGas from gas-mix index to tank-array index now that
        // gasMixToTankIndex is fully built.
        let profileSamples = Self.remapProfileCurrentGas(rawProfileSamples, using: gasMixToTankIndex)

        // Dive mode; none reported gives no dive type (never a default such as "Reef").
        let diveType: String?
        switch diveData.diveMode {
        case .freedive?:          diveType = "Freediving"
        case .gauge?:             diveType = "Gauge"
        case .openCircuit?:       diveType = "Open Circuit"
        case .closedCircuit?:     diveType = "Rebreather"
        case .semiClosedCircuit?: diveType = "Semi-Rebreather"
        case nil:                 diveType = nil
        }

        // Decompression model
        let decompressionAlgorithm: String?
        if let decoModel = diveData.decoModel {
            decompressionAlgorithm = decoModel.description
        } else {
            decompressionAlgorithm = nil
        }

        // Mandatory decompression dive?
        // DC_DECO_DECOSTOP = 2: only mandatory decompression stops count
        // diveData.decoStop is always non-nil when the computer reports deco samples,
        // even for NDL dives (type 0), so we must check the type field.
        let isDecompressionDive = (diveData.decoStop?.type == 2)
            || diveData.profile.contains { $0.decoStop != nil }
            || diveData.profile.contains { $0.events.contains(.decoStop) }

        // Water type from salinity (g/cm³): ~1.0 = Fresh, ~1.025 = Salt
        let siteWaterType: String? = diveData.salinity.map { waterType(forSalinity: $0) }

        // Location GPS
        let latitude: Double?
        let longitude: Double?
        let altitude: Double?
        if let location = diveData.location,
           (-90...90).contains(location.latitude),
           (-180...180).contains(location.longitude),
           !(location.latitude == 0 && location.longitude == 0) {
            latitude = location.latitude
            longitude = location.longitude
            altitude = location.altitude
        } else {
            latitude = nil
            longitude = nil
            altitude = nil
        }

        // CNS: use top-level value, or last profile sample with CNS data
        let cnsValue: Double? = diveData.cns ?? diveData.profile.last(where: { $0.cns != nil })?.cns

        // Calculate surface interval from previous dive end time
        let (surfaceIntervalString, isRepetitiveDive) = surfaceInterval(from: previousDiveEndTime, to: diveData.datetime)

        // Create the dive
        let dive = Dive(
            diveNumber: diveNumber,
            timestamp: diveData.datetime,
            location: "",
            siteName: "",
            diveTypes: diveType,
            computerName: context.catalogComputerName ?? context.connectedDeviceName
                ?? NSLocalizedString("Dive Computer", bundle: Bundle.forAppLanguage(), value: "Dive Computer",
                                     comment: "Fallback name for an unknown Bluetooth dive computer"),
            computerSerialNumber: context.computerSerial,
            surfaceInterval: surfaceIntervalString,
            diverName: diverName,
            buddies: "",
            rating: 0,
            isRepetitiveDive: isRepetitiveDive,
            maxDepth: diveData.maxDepth,
            averageDepth: averageDepth,
            waterTemperature: diveData.temperature.isFinite ? diveData.temperature : nil,
            minTemperature: minTemperature,
            // Only a surface temperature the computer reports: DiveComputerKit's surfaceTemperature
            // falls back to the first profile sample's (water) temperature, which is not an air
            // reading. Left empty otherwise, for Open-Meteo or the user to fill. (DiveComputerKit
            // sets measuredSurfaceTemperature only to a finite value.)
            airTemperature: diveData.measuredSurfaceTemperature,
            maxTemperature: maxTemperature,
            decompressionAlgorithm: decompressionAlgorithm,
            cnsPercentage: cnsValue,
            isDecompressionDive: isDecompressionDive,
            notes: "",
            importDistanceUnit: "meters",
            importTemperatureUnit: "°c",
            importPressureUnit: "bar",
            importVolumeUnit: "liters",
            importWeightUnit: context.importWeightUnit,
            sourceImport: "Bluetooth",
            siteWaterType: siteWaterType,
            siteAltitude: altitude,
            siteLatitude: latitude,
            siteLongitude: longitude,
            surfacePressure: diveData.atmospheric,
            importUTCOffsetSeconds: Dive.importOffset(of: context.timeZone, at: diveData.datetime),
            importTimeZoneIdentifier: context.timeZone.identifier,
            profileSamples: profileSamples
        )

        let initialGasMixIndex = profileGasMixOrder.first
        dive.tanks = Self.applyGasSwitchUsageTimes(
            to: linkedTanks,
            gasMixToTankIndex: gasMixToTankIndex,
            initialGasMixIndex: initialGasMixIndex,
            profileSamples: profileSamples,
            switchesToUnknownGasEndUsage: diveData.gasMixFieldIndices != nil
        )
        dive.rawDiveComputerData = diveData.rawData
        dive.fingerprintData = diveData.fingerprint
        dive.decoStops = Self.extractDecoStops(from: diveData)
        Self.applyDuration(from: diveData, to: dive)

        if let exitLoc = diveData.exitLocation,
           (-90...90).contains(exitLoc.latitude),
           (-180...180).contains(exitLoc.longitude),
           !(exitLoc.latitude == 0 && exitLoc.longitude == 0) {
            dive.exitLatitude = exitLoc.latitude
            dive.exitLongitude = exitLoc.longitude
        }

        return dive
    }

    /// Fills the new dive's tanks from the tank templates set to Match on Bluetooth import
    /// (`DiveImportContext.tankTemplates`): each tank whose gas mix matches a single template
    /// (`TankTemplateMatch`) gets the size, working pressure, material and format it lacks. Only
    /// for new dives: a re-download (`merge`) never runs it, so it changes nothing. Returns the
    /// number of tanks filled. A tank that several templates match is left as reported and only
    /// noted in the BLE diagnostic log (owner decision 2026-12-17: nothing on screen).
    /// `diveMode` is the dive mode the computer reported (`templateDiveKind(for:)`): a tank
    /// without a format takes only a template whose format fits it.
    @discardableResult
    static func fillTanksFromTemplates(of dive: Dive, diveMode: DiveData.DiveMode?,
                                       context: DiveImportContext) -> Int {
        guard !context.tankTemplates.isEmpty else { return 0 }
        let diveKind = templateDiveKind(for: diveMode, tanks: dive.tanks)
        var filled = 0
        let tanks = dive.tanks.enumerated().map { index, tank -> TankData in
            let matches = TankTemplateMatch.matchCount(
                for: tank, among: context.tankTemplates,
                oxygenTolerance: context.templateOxygenTolerance,
                heliumTolerance: context.templateHeliumTolerance,
                diveKind: diveKind)
            if matches > 1 {
                DiveComputerLog.shared.log("Tank \(index) (O2 \(tank.o2Percentage)%, He \(tank.hePercentage)%): \(matches) tank templates match — not filled from a template", level: .info)
                return tank
            }
            guard let filledTank = TankTemplateMatch.filling(
                tank, among: context.tankTemplates,
                oxygenTolerance: context.templateOxygenTolerance,
                heliumTolerance: context.templateHeliumTolerance,
                diveKind: diveKind) else { return tank }
            DiveComputerLog.shared.log("Tank \(index) (O2 \(tank.o2Percentage)%, He \(tank.hePercentage)%): empty values filled from a tank template", level: .info)
            filled += 1
            return filledTank
        }
        if filled > 0 { dive.tanks = tanks }
        return filled
    }

    /// The kind of dive a template's format must fit: open circuit or rebreather (closed or
    /// semi-closed circuit) as the computer reports it, a rebreather's split by whether the
    /// computer flagged any of the new dive's tanks as its oxygen or diluent (`tankType(forUsage:)`,
    /// so its unflagged tanks are bailouts). Gauge (also used on a rebreather's backup
    /// computer), freediving and no dive mode give none: every format fits, as before.
    static func templateDiveKind(for diveMode: DiveData.DiveMode?, tanks: [TankData]) -> TankTemplateMatch.DiveKind? {
        switch diveMode {
        case .openCircuit?: return .openCircuit
        case .closedCircuit?, .semiClosedCircuit?:
            let flagged = tanks.contains { tank in
                ["Diluent", "O2"].contains { tank.tankType?.caseInsensitiveCompare($0) == .orderedSame }
            }
            return flagged ? .rebreatherWithFlaggedCylinders : .rebreather
        case .gauge?, .freedive?, nil: return nil
        }
    }

    /// Stores the dive time (seconds in DiveData): the computer's own (DC_FIELD_DIVETIME) with
    /// its seconds when it reports one, else whole minutes rounded from the last profile
    /// sample (30 s rounds up), with no seconds — that is the profile's length, not the
    /// computer's dive time.
    static func applyDuration(from diveData: DiveData, to dive: Dive) {
        if let reported = diveData.reportedDivetime,
           reported.isFinite, let seconds = Int(exactly: reported.rounded()) {
            dive.setDuration(seconds: seconds)
        } else {
            dive.setDuration(minutes: Dive.roundedMinutes(fromSeconds: diveData.divetime))
        }
    }

    /// Extracts all distinct decompression stops from the dive profile samples.
    ///
    /// Each profile sample carries the dive computer's current deco obligation (DC_DECO_DECOSTOP,
    /// or, on the EON Steel family, a deep stop with the computer's ceiling):
    /// the required stop depth and remaining time at that stop, decreasing as the diver serves it.
    /// By collecting unique depths and keeping the peak remaining time per depth (the initial
    /// requirement before the diver begins the stop), we reconstruct all mandatory stops.
    ///
    /// Falls back to the header-level deco stop (the last DC_SAMPLE_DECO seen during parsing)
    /// when no profile samples carry deco stop data.
    static func extractDecoStops(from diveData: DiveData) -> [DecoStop] {
        // Key: stop depth rounded to nearest metre; value: representative depth + peak remaining time.
        var stopsByDepth: [Int: (depth: Double, time: TimeInterval)] = [:]

        for sample in diveData.profile {
            guard let stopDepth = sample.decoStop,
                  let stopTime = sample.decoTime,
                  stopDepth > 0, stopTime > 0,
                  let key = Int(exactly: stopDepth.rounded()) else { continue }

            let t = TimeInterval(stopTime)
            if let existing = stopsByDepth[key] {
                if t > existing.time { stopsByDepth[key] = (depth: stopDepth, time: t) }
            } else {
                stopsByDepth[key] = (depth: stopDepth, time: t)
            }
        }

        if !stopsByDepth.isEmpty {
            // Sort deepest stop first; all profile deco stops are deco obligations (type 2, or an
            // EON Steel deep stop with the computer's ceiling, which is also an obligation).
            return stopsByDepth.values
                .sorted { $0.depth > $1.depth }
                .map { DecoStop(depth: $0.depth, time: $0.time, type: 2) }
        }

        // Fallback: header-level stop is the last DC_SAMPLE_DECO recorded during parsing.
        // Only accept it when it is a mandatory deco stop (type 2) to avoid NDL entries.
        return diveData.decoStop.flatMap { stop in
            stop.type == 2 ? [DecoStop(depth: stop.depth, time: stop.time, type: stop.type)] : []
        } ?? []
    }

    // MARK: - Merge

    /// Merges dive computer data into an existing dive.
    /// Only fields originating from the computer are updated.
    /// User-modified fields (notes, rating, buddies, etc.) are preserved.
    static func merge(_ downloaded: DiveData, into dive: Dive, context: DiveImportContext) {
        let diveData = gasMixReferencesByPosition(downloaded)
        // Clock offset: a re-download never changes `timestamp`, so the dive keeps the offset
        // it was stored with. A dive saved without one gets this device's only when the
        // computer's clock time, read here, gives exactly the stored timestamp: then it was
        // stored with the same offset (a fact, not an estimate).
        if dive.importUTCOffsetSeconds == nil, diveData.datetime == dive.timestamp {
            dive.setImportTimeZone(offsetSeconds: Dive.importOffset(of: context.timeZone, at: diveData.datetime),
                                  identifier: context.timeZone.identifier)
        }
        // Dive statistics
        dive.maxDepth = diveData.maxDepth
        dive.averageDepth = diveData.avgDepth
        Self.applyDuration(from: diveData, to: dive)

        // Temperatures
        let profileTemperatures = diveData.profile.compactMap { $0.temperature }
        dive.waterTemperature = diveData.temperature.isFinite ? diveData.temperature : nil
        dive.minTemperature = diveData.minTemperature.flatMap { $0.isFinite ? $0 : nil } ?? profileTemperatures.min() ?? (diveData.temperature.isFinite ? diveData.temperature : nil)
        dive.maxTemperature = diveData.maxTemperature.flatMap { $0.isFinite ? $0 : nil } ?? profileTemperatures.max()
        // Only a surface temperature the computer reports (not DiveComputerKit's first-sample
        // fallback), and only into an empty field: it must not overwrite a value fetched from
        // Open-Meteo or entered by the user on an earlier import or edit.
        // DiveComputerKit sets measuredSurfaceTemperature only to a finite value.
        if dive.airTemperature == nil, let surfaceTemp = diveData.measuredSurfaceTemperature {
            dive.airTemperature = surfaceTemp
        }

        // Build tanks with inline gas data from the dive computer.
        // Preserve user-set fields (volume, workingPressure, tankType, tankMaterial) that dive
        // computers typically do not provide, and each tank's id: in every branch the tank at
        // the same position keeps both, so a re-download changes no tank identity. Usage times are derived from the fresh profile by
        // applyGasSwitchUsageTimes below and are intentionally not carried forward here.
        // Also build gasMixToTankIndex: maps gas-mix index (currentGas) to tank array position.
        let dcGasMixes = diveData.gasMixes ?? []
        let existingTanks = dive.tanks
        var mergeMixToTankIndex: [Int: Int] = [:]
        let profileGasMixOrder = Self.orderedGasMixIndices(from: diveData)

        if let dcTanks = diveData.tanks, !dcTanks.isEmpty {
            // Same gas-to-tank assignment as the first download (Shearwater pressure inference
            // included), so a re-download keeps each gas on its transmitter.
            let built = Self.buildTanksFromComputerTanks(
                dcTanks,
                diveData: diveData,
                deviceFamily: context.deviceFamily,
                filterUnusedTanks: context.filterUnusedTanks
            )
            mergeMixToTankIndex = built.gasMixToTankIndex
            // Preserve the identity and user-set fields of the stored tank each rebuilt tank pairs
            // with (`storedTanks`: by position when the tank count is unchanged, else transmitter
            // slots by position and gas-only tanks by gas).
            let pairedStored = Self.storedTanks(for: built.tanks, existing: existingTanks, transmitterCount: dcTanks.count)
            dive.tanks = built.tanks.enumerated().map { (index, tank) in
                let existing = pairedStored[index]
                // A CCR's oxygen supply (Shearwater, Halcyon Symbios): the computer reports no gas for it, so a
                // near-pure oxygen the user set (e.g. 99.5 %) is kept; any other stored gas (such
                // as a bailout gas an earlier version put there) becomes pure oxygen.
                let keepsUserOxygen = built.oxygenSupplyTanks.contains(index) && (existing?.o2 ?? 0) >= 0.99
                return TankData(
                    id: existing?.id ?? tank.id,
                    o2: keepsUserOxygen ? existing?.o2 ?? tank.o2 : tank.o2,
                    he: keepsUserOxygen ? existing?.he ?? tank.he : tank.he,
                    volume: tank.volume ?? existing?.volume,
                    startPressure: tank.startPressure,
                    endPressure: tank.endPressure,
                    workingPressure: tank.workingPressure ?? existing?.workingPressure,
                    tankMaterial: existing?.tankMaterial,
                    // The format the user set wins; else the computer's diluent/O₂ flag.
                    tankType: existing?.tankType ?? tank.tankType
                )
            }
        } else if !diveData.tankPressure.isEmpty {
            // Fallback: create a TankData from tank pressure samples
            let o2Fraction = Double(diveData.gasMix ?? 21) / 100.0
            let startP = diveData.tankPressure.first(where: { $0 > 0 })
            let endP   = diveData.tankPressure.last(where:  { $0 > 0 })
            let existing = existingTanks.first
            dive.tanks = [TankData(id: existing?.id ?? UUID(),
                                   o2: o2Fraction, he: 0.0,
                                   volume: existing?.volume,
                                   startPressure: startP, endPressure: endP,
                                   workingPressure: existing?.workingPressure,
                                   tankMaterial: existing?.tankMaterial, tankType: existing?.tankType)]
            mergeMixToTankIndex[0] = 0
        } else if !dcGasMixes.isEmpty {
            // No tank data but we have gas mixes — store them as tanks with gas only
            let needsFilter = context.filterUnusedTanks && (context.deviceFamily.map { Self.familiesNeedingSwiftTankFilter.contains($0) } ?? true)
            let usedMixes = needsFilter ? Self.usedGasMixIndices(from: diveData) : nil
            // One gas-only tank per (filtered) mix, in mix order; each keeps the id and user-set
            // fields of the stored tank it pairs with (`storedTanks`: by position when the tank
            // count is unchanged, else by gas, so toggling "Filter unused tanks" between two
            // downloads keeps every tank's details with its own gas).
            let keptMixes = dcGasMixes.enumerated().filter { usedMixes?.contains($0.offset) ?? true }
            for (tankIdx, kept) in keptMixes.enumerated() { mergeMixToTankIndex[kept.offset] = tankIdx }
            let built = keptMixes.map { TankData(o2: $0.element.oxygen, he: $0.element.helium) }
            let pairedStored = Self.storedTanks(for: built, existing: existingTanks, transmitterCount: 0)
            dive.tanks = zip(keptMixes, pairedStored).map { kept, existing in
                TankData(id: existing?.id ?? UUID(),
                         o2: kept.element.oxygen, he: kept.element.helium,
                         volume: existing?.volume, workingPressure: existing?.workingPressure,
                         tankMaterial: existing?.tankMaterial,
                         tankType: existing?.tankType ?? Self.tankType(forUsage: kept.element.usage))
            }
        } else if let gasMix = diveData.gasMix, gasMix != 21 {
            // Single non-Air gas from dive computer
            let existing = existingTanks.first
            dive.tanks = [TankData(id: existing?.id ?? UUID(),
                                   o2: Double(gasMix) / 100.0, he: 0.0,
                                   volume: existing?.volume, workingPressure: existing?.workingPressure,
                                   tankMaterial: existing?.tankMaterial, tankType: existing?.tankType)]
            mergeMixToTankIndex[0] = 0
        }

        // Decompression
        if let decoModel = diveData.decoModel {
            dive.decompressionAlgorithm = decoModel.description
        }
        dive.cnsPercentage = diveData.cns ?? diveData.profile.last(where: { $0.cns != nil })?.cns
        // DC_DECO_DECOSTOP = 2: only mandatory decompression stops count
        let hadDecoObligation = (diveData.decoStop?.type == 2)
            || diveData.profile.contains { $0.decoStop != nil }
            || diveData.profile.contains { $0.events.contains(.decoStop) }
        dive.isDecompressionDive = hadDecoObligation

        // Dive profile (always update with fresh data, merge event-only points)
        // currentGas is remapped from gas-mix index to tank-array index before storage.
        dive.profileSamples = Self.remapProfileCurrentGas(
            Self.consolidateProfilePoints(diveData.profile),
            using: mergeMixToTankIndex)
        let mergeInitialGasMixIndex = profileGasMixOrder.first
        dive.tanks = Self.applyGasSwitchUsageTimes(
            to: dive.tanks,
            gasMixToTankIndex: mergeMixToTankIndex,
            initialGasMixIndex: mergeInitialGasMixIndex,
            profileSamples: dive.profileSamples,
            switchesToUnknownGasEndUsage: diveData.gasMixFieldIndices != nil
        )

        // Computer name — prefer full brand+model name from supportedModels lookup
        // (else the connected name; with neither, the existing name is kept)
        if let name = context.catalogComputerName {
            dive.computerName = name
        } else if let name = context.connectedDeviceName {
            dive.computerName = name
        }

        // Raw dive computer data
        dive.rawDiveComputerData = diveData.rawData
        dive.fingerprintData = diveData.fingerprint

        // Water type from salinity (g/cm³): ~1.0 = Fresh, ~1.025 = Salt
        if let sal = diveData.salinity {
            dive.siteWaterType = waterType(forSalinity: sal)
        }

        // Surface pressure, only when the computer reports one: a value from an earlier import
        // is kept when this computer records none.
        if let pressure = Dive.validatedSurfacePressure(diveData.atmospheric) {
            dive.surfacePressure = pressure
        }

        // Decompression stops
        dive.decoStops = Self.extractDecoStops(from: diveData)

        if let entryLoc = diveData.location,
           (-90...90).contains(entryLoc.latitude),
           (-180...180).contains(entryLoc.longitude),
           !(entryLoc.latitude == 0 && entryLoc.longitude == 0) {
            dive.siteLatitude = entryLoc.latitude
            dive.siteLongitude = entryLoc.longitude
        }
        if let exitLoc = diveData.exitLocation,
           (-90...90).contains(exitLoc.latitude),
           (-180...180).contains(exitLoc.longitude),
           !(exitLoc.latitude == 0 && exitLoc.longitude == 0) {
            dive.exitLatitude = exitLoc.latitude
            dive.exitLongitude = exitLoc.longitude
        }

        // Override source import to reflect the Bluetooth re-download
        dive.sourceImport = "Bluetooth"

    }

    // MARK: - Gas-mix references

    /// `DiveData.Tank.gasMix` of a tank whose gas mix exists but could not be read.
    static let unreadableGasMix = -2

    /// `diveData` with its gas-mix references (profile `currentGas`, tank `gasMix`, `gasMix`)
    /// turned into positions in `gasMixes`, which every lookup in this file uses. They differ
    /// only when a mix could not be read (`gasMixFieldIndices` is set): a reference to that
    /// mix then becomes unknown instead of reaching the next mix's gas (a tank on it gets
    /// `unreadableGasMix`). Otherwise `diveData` is returned unchanged.
    static func gasMixReferencesByPosition(_ diveData: DiveData) -> DiveData {
        guard let fieldIndices = diveData.gasMixFieldIndices else { return diveData }
        var position: [Int: Int] = [:]
        for (index, fieldIndex) in fieldIndices.enumerated() { position[fieldIndex] = index }
        let unknown = Int(UInt32.max)   // DC_GASMIX_UNKNOWN, as DiveData.Tank.gasMix reports it
        var data = diveData
        data.profile = data.profile.map { sample in
            var sample = sample
            sample.currentGas = sample.currentGas.flatMap { position[$0] }
            return sample
        }
        data.tanks = data.tanks?.map { tank in
            var tank = tank
            // A tank on the unreadable mix is marked, so no other mix's gas is inferred for it.
            if tank.gasMix != unknown { tank.gasMix = position[tank.gasMix] ?? Self.unreadableGasMix }
            return tank
        }
        data.gasMix = data.gasMix.flatMap { position[$0] }
        return data
    }
}
