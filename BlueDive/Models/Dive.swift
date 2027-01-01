import Foundation
import SwiftData

// MARK: - Profile Event

/// Events that can occur at a dive profile point, as reported by the dive computer
enum DiveProfileEvent: Codable, Hashable, Sendable {
    case ascent              // Ascent rate warning
    case violation           // Deco violation
    case decoStop            // Deco stop required
    case gasChange           // Gas change
    case bookmark            // User bookmark/marker
    case safetyStop(Bool)    // Safety stop (mandatory?)
    case ceiling             // Ceiling violation
    case po2                 // PPO2 warning
    case deepStop            // Deep stop
    
    /// Short label for display in the samples table (not localized — raw dive computer data)
    var label: String {
        switch self {
        case .ascent: "Ascent"
        case .violation: "Violation"
        case .decoStop: "Deco"
        case .gasChange: "Gas Chg"
        case .bookmark: "Bookmark"
        case .safetyStop(let mandatory):
            mandatory ? "Safety (M)" : "Safety"
        case .ceiling: "Ceiling"
        case .po2: "PPO₂"
        case .deepStop: "Deep Stop"
        }
    }

    static let ppo2HypoxicThreshold: Double = 0.18
    static let ppo2WarnThreshold: Double = 1.4
    static let ppo2DangerThreshold: Double = 1.6
}

// MARK: - Profile Point

/// Structure to store dive profile points (Depth/Time)
/// Conforms to Codable for serialization and Hashable for comparisons
struct DiveProfilePoint: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let time: Double  // Time in minutes
    let depth: Double // Depth in importDistanceUnit (feet or meters, as imported)
    let temperature: Double? // Temperature in Celsius
    let tankPressure: Double? // Tank pressure in bar (single / primary tank)
    let tankPressures: [Int: Double]? // Per-tank pressure readings {tankIndex: bar}
    let ndl: Double? // No Decompression Limit in minutes
    let ceilingDepth: Double? // Reported decompression ceiling in importDistanceUnit (feet or meters, as imported); nil when no mandatory obligation
    let ceilingTime: Double? // Reported time remaining required at the current ceiling, in minutes; nil when no mandatory obligation
    let cns: Double? // CNS oxygen-toxicity load reported by the dive computer at this sample, as a percentage 0-100; nil when the source does not report it per sample
    let ppo2: Double? // Oxygen partial pressure in bar (voted/representative)
    let sensorPPO2: [Int: Double]? // Per-O2-sensor PPO2 {sensorIndex: bar}; nil for non-CCR/legacy
    let events: [DiveProfileEvent] // Events at this profile point
    let currentGas: Int? // Active tank index at this point (index into Dive.tanks)
    let setpoint: Double? // CCR setpoint in bar in effect at this point, as reported by the dive computer; nil for OC/legacy
    let tts: Double? // Time to surface reported by the dive computer at this sample, in minutes; nil when not reported
    let rbt: Double? // Remaining bottom time reported by the dive computer at this sample, in minutes; nil when not reported
    let heartRate: Double? // Heart rate reported at this sample (a heart rate belt or sensor), in beats per minute; nil when not reported at this sample

    init(id: UUID = UUID(), time: Double, depth: Double, temperature: Double? = nil, tankPressure: Double? = nil, tankPressures: [Int: Double]? = nil, ndl: Double? = nil, ceilingDepth: Double? = nil, ceilingTime: Double? = nil, cns: Double? = nil, ppo2: Double? = nil, sensorPPO2: [Int: Double]? = nil, events: [DiveProfileEvent] = [], currentGas: Int? = nil, setpoint: Double? = nil, tts: Double? = nil, rbt: Double? = nil, heartRate: Double? = nil) {
        self.id = id
        self.time = time
        self.depth = depth
        self.temperature = temperature
        self.tankPressure = tankPressure
        self.tankPressures = tankPressures
        self.ndl = ndl
        self.ceilingDepth = ceilingDepth
        self.ceilingTime = ceilingTime
        self.cns = cns
        self.ppo2 = ppo2
        self.sensorPPO2 = sensorPPO2
        self.events = events
        self.currentGas = currentGas
        // Stored only when valid (see `validSetpoint(_:)`): 0 is no setpoint, and a non-finite
        // value would make the whole profile fail to encode.
        self.setpoint = Self.validSetpoint(setpoint)
        self.tts = Self.validTTS(tts)
        self.rbt = Self.validRBT(rbt)
        self.heartRate = Self.validHeartRate(heartRate)
    }

    // Custom decoder so that profiles serialized before the events field was added
    // can still be read — events defaults to [] when the key is absent.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        time = try container.decode(Double.self, forKey: .time)
        depth = try container.decode(Double.self, forKey: .depth)
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
        let storedPressure = try container.decodeIfPresent(Double.self, forKey: .tankPressure)
        let perTank = try container.decodeIfPresent([Int: Double].self, forKey: .tankPressures)
        tankPressures = perTank
        // Derive tankPressure from per-tank dict (tank 0 / lowest index) when available
        tankPressure = perTank.flatMap { $0[0] ?? $0.min(by: { $0.key < $1.key })?.value } ?? storedPressure
        ndl = try container.decodeIfPresent(Double.self, forKey: .ndl)
        ceilingDepth = try container.decodeIfPresent(Double.self, forKey: .ceilingDepth)
        ceilingTime = try container.decodeIfPresent(Double.self, forKey: .ceilingTime)
        cns = try container.decodeIfPresent(Double.self, forKey: .cns)
        ppo2 = try container.decodeIfPresent(Double.self, forKey: .ppo2)
        sensorPPO2 = try container.decodeIfPresent([Int: Double].self, forKey: .sensorPPO2)
        events = (try? container.decode([DiveProfileEvent].self, forKey: .events)) ?? []
        currentGas = try container.decodeIfPresent(Int.self, forKey: .currentGas)
        setpoint = Self.validSetpoint(try container.decodeIfPresent(Double.self, forKey: .setpoint))
        // Absent from profiles stored before TTS and RBT were kept.
        tts = Self.validTTS(try container.decodeIfPresent(Double.self, forKey: .tts))
        rbt = Self.validRBT(try container.decodeIfPresent(Double.self, forKey: .rbt))
        // Absent from profiles stored before heart rate was kept.
        heartRate = Self.validHeartRate(try container.decodeIfPresent(Double.self, forKey: .heartRate))
    }
}

extension DiveProfilePoint {
    /// A CCR setpoint as BlueDive stores and shows it: a reported setpoint of 0, or a
    /// non-finite value, is no setpoint (libdivecomputer backends such as Divesoft omit 0,
    /// Subsurface writes po2='0.0 bar' when none is in effect), never a real one. Both
    /// initializers store `setpoint` through this rule, so a stored setpoint is always valid;
    /// importers call it directly only where the rule decides what they do next (a value
    /// that ends a forward-filled or held setpoint).
    static func validSetpoint(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    /// A time to surface as BlueDive stores it: 0 or less, or non-finite, is no TTS.
    /// libdivecomputer has no "not reported" value for it — the backends of computers that
    /// do not compute one write 0 — so a 0 never means a real reading.
    static func validTTS(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    /// A remaining bottom time as BlueDive stores it: 0 is a real reading (no time left),
    /// only negative or non-finite values are dropped. Sources that have no "not reported"
    /// value decide before this: the Subsurface importer reads a written 0 as none (Subsurface
    /// zeroes each sample's RBT), and DiveComputerKit drops the Uwatec backend's default 99s.
    static func validRBT(_ value: Double?) -> Double? {
        guard let value, value >= 0, value.isFinite else { return nil }
        return value
    }

    /// The highest heart rate stored, in beats per minute.
    static let maximumHeartRate: Double = 250

    /// A heart rate as BlueDive stores it: above 0 and at most `maximumHeartRate` bpm.
    /// 0 is no reading (Uwatec and Sporasub computers record 0 when no belt is paired), and
    /// anything above the limit is not a human heart rate.
    static func validHeartRate(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0, value <= maximumHeartRate else { return nil }
        return value
    }

    /// Whole minutes a stored TTS or RBT is shown as (Samples tab, chart tooltip): rounded up,
    /// as dive computers show TTS, so a time reported in seconds (Garmin, Subsurface) is never
    /// shown as 0 or as less than reported (37 s → 1, 61 s → 2). Whole minutes (Shearwater and
    /// the other libdivecomputer backends) are unchanged. Display only: the stored value keeps
    /// its seconds.
    static func displayedMinutes(_ minutes: Double) -> Double {
        minutes.rounded(.up)
    }
}

// MARK: - Heart Rate

/// One heart rate reading of the profile: only what the chart and its tooltip need.
nonisolated struct HeartRateReading: Identifiable, Sendable, Equatable {
    /// The sample's id.
    let id: UUID
    /// Minutes from the start of the dive.
    let time: Double
    /// Beats per minute.
    let value: Double
}

/// The heart rate line of a dive (`Dive.heartRateTrace(of:)`), built once per profile and shared
/// by the chart line and its tooltip, so both show the same readings.
nonisolated struct HeartRateTrace: Sendable {
    /// The readings, in runs the chart joins with a line; a run of one reading is drawn as a dot.
    let runs: [[HeartRateReading]]
    /// Half the dive's usual sample interval (minutes): how far from a lone reading (a dot) the
    /// tooltip still shows it, since the cursor rarely lands exactly on its time.
    let loneReadingReach: Double
    /// Lowest to highest reading (bpm); nil when the dive has none.
    let range: ClosedRange<Double>?

    static let empty = HeartRateTrace(runs: [], loneReadingReach: 0, range: nil)

    /// The heart rate the chart shows at `time` (minutes): the latest reading at or before
    /// `time` within the run that spans it, or a lone reading within `loneReadingReach` of it;
    /// nil before the first reading, after the last, and in a gap between runs.
    func value(at time: Double) -> Double? {
        for run in runs {
            guard let first = run.first, let last = run.last else { continue }
            if run.count == 1 {
                if abs(time - first.time) <= loneReadingReach { return first.value }
                continue
            }
            guard first.time <= time, time <= last.time else { continue }
            // Binary search for the last reading at or before `time` (runs are in time order).
            var low = 0
            var high = run.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if run[middle].time <= time { low = middle } else { high = middle - 1 }
            }
            return run[low].value
        }
        return nil
    }
}

/// Heart rate figures computed from the readings the dive computer reported (never estimated).
nonisolated struct HeartRateSummary: Equatable, Sendable {
    let minimum: Double
    let average: Double
    let maximum: Double
}

extension Dive {
    /// The dive's usual time between two samples (the median), in minutes; nil with fewer than
    /// two samples at different times.
    nonisolated static func medianSampleInterval(of samples: [DiveProfilePoint]) -> Double? {
        var intervals: [Double] = []
        intervals.reserveCapacity(samples.count)
        for (previous, next) in zip(samples, samples.dropFirst()) where next.time > previous.time {
            intervals.append(next.time - previous.time)
        }
        guard !intervals.isEmpty else { return nil }
        intervals.sort()
        return intervals[intervals.count / 2]
    }

    /// The heart rate line of the dive (`HeartRateTrace`): the readings, split into runs a chart
    /// joins with a line. A run ends where more than 1 minute, or 3 times the dive's usual
    /// sample interval when that is longer (computers that log every 30 s or more), passes between two
    /// readings (a strap that stopped reporting, the surface interval inside a merged dive), so
    /// no line is drawn across a stretch where nothing was recorded; readings closer together
    /// stay joined, even with samples without a reading between them.
    nonisolated static func heartRateTrace(of samples: [DiveProfilePoint]) -> HeartRateTrace {
        // The median sample interval, computed once for the gap and the lone-reading reach.
        let median = medianSampleInterval(of: samples) ?? 0
        let gap = max(1, 3 * median)
        var runs: [[HeartRateReading]] = []
        var current: [HeartRateReading] = []
        for sample in samples {
            guard let value = sample.heartRate else { continue }
            if let last = current.last, sample.time - last.time > gap {
                runs.append(current)
                current = []
            }
            current.append(HeartRateReading(id: sample.id, time: sample.time, value: value))
        }
        if !current.isEmpty { runs.append(current) }
        let values = runs.joined().map(\.value)
        let range = values.min().flatMap { low in values.max().map { low...$0 } }
        return HeartRateTrace(runs: runs, loneReadingReach: median / 2, range: range)
    }

    /// Lowest, average and highest heart rate among the samples that reported one, in bpm; nil
    /// when no sample reported a heart rate. The average is the plain mean of the recorded
    /// readings, not weighted by time (owner decision 2026-12-05): it is what the computer
    /// recorded, checkable against the Samples tab, and equals the time average for the
    /// regular sampling most computers use.
    nonisolated static func heartRateSummary(of samples: [DiveProfilePoint]) -> HeartRateSummary? {
        var lowest = Double.greatestFiniteMagnitude
        var highest = -Double.greatestFiniteMagnitude
        var total = 0.0
        var count = 0
        for sample in samples {
            guard let value = sample.heartRate else { continue }
            lowest = min(lowest, value)
            highest = max(highest, value)
            total += value
            count += 1
        }
        guard count > 0 else { return nil }
        return HeartRateSummary(minimum: lowest, average: total / Double(count), maximum: highest)
    }
}

// MARK: - Tank Data

/// Represents a gas tank with its gas mix
struct TankData: Identifiable, Sendable {
    let id: UUID
    let o2: Double               // O₂ fraction (0.0–1.0), default 0.21 (Air)
    let he: Double               // He fraction (0.0–1.0), default 0.0
    let volume: Double?          // Volume in litres
    let startPressure: Double?   // Starting pressure in bar
    let endPressure: Double?     // Ending pressure in bar
    let workingPressure: Double? // Working pressure in bar (optional)
    let tankMaterial: String?    // Tank material (Steel, Aluminum, etc.)
    let tankType: String?        // Configuration type (Single, Double, Sidemount)
    let usageStartTime: Double?  // Seconds into the dive when this tank started being used
    let usageEndTime: Double?    // Seconds into the dive when this tank stopped being used

    // Computed gas properties
    var n2: Double { max(0, 1.0 - o2 - he) }
    var o2Percentage: Int { Int((o2 * 100).rounded()) }
    var hePercentage: Int { Int((he * 100).rounded()) }

    /// The number of cylinders the tank stands for: 2 for a twinset (two manifolded cylinders,
    /// "Twinset" or an older "double" value), else 1. `volume` is one cylinder's, so the gas
    /// used, RMV and SAC multiply it by this count. Sidemount cylinders are separate tanks.
    var cylinderCount: Double {
        let type = tankType?.lowercased() ?? ""
        return type.contains("twin") || type.contains("double") ? 2 : 1
    }

    /// A drysuit inflation bottle: its gas (e.g. argon) is not breathed, so it is not listed as
    /// one of the dive's gases (list row, gas filters, Overview tiles).
    var isDrysuit: Bool {
        tankType?.caseInsensitiveCompare("Drysuit") == .orderedSame
    }

    /// True for a tank whose pressure drop does not measure the diver's breathing, so it is
    /// left out of every RMV/SAC calculation: a drysuit inflation bottle ("Drysuit"), whose gas
    /// feeds the suit, and a closed-circuit rebreather's diluent ("Diluent") and oxygen ("O2")
    /// cylinders, whose gas is breathed again on the loop. A bailout tank keeps its own format.
    /// "CCR" is what the Garmin FIT import stored for a diluent before "Diluent" existed.
    var isExcludedFromRMV: Bool {
        guard let type = tankType else { return false }
        return ["Drysuit", "Diluent", "O2", "CCR"].contains { type.caseInsensitiveCompare($0) == .orderedSame }
    }

    /// True for a closed-circuit rebreather's oxygen ("O2") or diluent ("Diluent") cylinder
    /// ("CCR": a diluent from an older Garmin FIT import): its pressure drop measures the gas it
    /// fed the loop, shown as Gas Used and Consumption Rate instead of RMV/SAC.
    var isRebreatherSupply: Bool {
        guard let type = tankType else { return false }
        return ["Diluent", "O2", "CCR"].contains { type.caseInsensitiveCompare($0) == .orderedSame }
    }

    var gasName: String {
        if hePercentage > 0 {
            if 100 - o2Percentage - hePercentage <= 0 { return "Heliox" }
            return "Trimix"
        }
        // 98–99 % is how divers often enter an oxygen fill (allowing for a little air in it).
        if o2Percentage >= 98 { return "Oxygen" }
        if o2Percentage > 21 { return "Nitrox" }
        if o2Percentage < 21 { return "Hypoxic" }
        return "Air"
    }

    func gasDisplayName() -> String {
        Self.gasDisplayName(o2Percentage: o2Percentage, hePercentage: hePercentage)
    }

    /// The name of a mix from its whole O₂ and He percentages ("Nitrox 32 %", "Trimix 21/35"),
    /// shared by the tank's own name and the Edit Gas mix picker.
    static func gasDisplayName(o2Percentage: Int, hePercentage: Int) -> String {
        if hePercentage > 0 {
            if 100 - o2Percentage - hePercentage <= 0 {
                return String(format: NSLocalizedString("Heliox %d/%d", bundle: .forAppLanguage(), comment: "Heliox gas mix label showing oxygen/helium percentages e.g. Heliox 21/79"), o2Percentage, hePercentage)
            }
            return String(format: NSLocalizedString("Trimix %d/%d", bundle: .forAppLanguage(), comment: "Trimix gas mix label showing oxygen/helium percentages e.g. Trimix 21/35"), o2Percentage, hePercentage)
        } else if o2Percentage >= 100 {
            return NSLocalizedString("Oxygen", bundle: .forAppLanguage(), value: "Oxygen", comment: "Gas type: oxygen (98% O2 or more), e.g. a CCR oxygen supply or an O2 deco gas")
        } else if o2Percentage >= 98 {
            // Oxygen as entered below 100 %: the percentage stays visible.
            let pct = (Double(o2Percentage) / 100.0).formatted(.percent.locale(.current))
            return String(format: NSLocalizedString("Oxygen (%@)", bundle: .forAppLanguage(), value: "Oxygen (%@)", comment: "Oxygen gas label for a 98% or 99% oxygen fill, %@ is the pre-formatted oxygen percentage e.g. Oxygen (98%)"), pct)
        } else if o2Percentage > 21 {
            let pct = (Double(o2Percentage) / 100.0).formatted(.percent.locale(.current))
            return String(format: NSLocalizedString("Nitrox %@", bundle: .forAppLanguage(), comment: "Nitrox gas mix label, %@ is the pre-formatted oxygen percentage e.g. Nitrox 32%"), pct)
        } else if o2Percentage < 21 {
            return NSLocalizedString("Hypoxic", bundle: .forAppLanguage(), comment: "Gas type: oxygen below 21%")
        }
        return NSLocalizedString("Air", bundle: .forAppLanguage(), comment: "Air gas type label")
    }

    init(id: UUID = UUID(), o2: Double = 0.21, he: Double = 0.0,
         volume: Double? = nil, startPressure: Double? = nil, endPressure: Double? = nil,
         workingPressure: Double? = nil, tankMaterial: String? = nil, tankType: String? = nil,
         usageStartTime: Double? = nil, usageEndTime: Double? = nil) {
        self.id = id
        self.o2 = o2
        self.he = he
        self.volume = volume
        self.startPressure = startPressure
        self.endPressure = endPressure
        self.workingPressure = workingPressure
        self.tankMaterial = tankMaterial
        self.tankType = tankType
        self.usageStartTime = usageStartTime
        self.usageEndTime = usageEndTime
    }
}

// MARK: - TankData Codable

extension TankData: Codable {
    enum CodingKeys: String, CodingKey {
        case id, o2, he, volume, startPressure, endPressure
        case workingPressure, tankMaterial, tankType
        case usageStartTime, usageEndTime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        o2 = try container.decodeIfPresent(Double.self, forKey: .o2) ?? 0.21
        he = try container.decodeIfPresent(Double.self, forKey: .he) ?? 0.0
        volume = try container.decodeIfPresent(Double.self, forKey: .volume)
        startPressure = try container.decodeIfPresent(Double.self, forKey: .startPressure)
        endPressure = try container.decodeIfPresent(Double.self, forKey: .endPressure)
        workingPressure = try container.decodeIfPresent(Double.self, forKey: .workingPressure)
        tankMaterial = try container.decodeIfPresent(String.self, forKey: .tankMaterial)
        tankType = try container.decodeIfPresent(String.self, forKey: .tankType)
        usageStartTime = try container.decodeIfPresent(Double.self, forKey: .usageStartTime)
        usageEndTime = try container.decodeIfPresent(Double.self, forKey: .usageEndTime)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(o2, forKey: .o2)
        try container.encode(he, forKey: .he)
        try container.encodeIfPresent(volume, forKey: .volume)
        try container.encodeIfPresent(startPressure, forKey: .startPressure)
        try container.encodeIfPresent(endPressure, forKey: .endPressure)
        try container.encodeIfPresent(workingPressure, forKey: .workingPressure)
        try container.encodeIfPresent(tankMaterial, forKey: .tankMaterial)
        try container.encodeIfPresent(tankType, forKey: .tankType)
        try container.encodeIfPresent(usageStartTime, forKey: .usageStartTime)
        try container.encodeIfPresent(usageEndTime, forKey: .usageEndTime)
    }
}

// MARK: - Dive Sample

/// Represents a measurement point during a dive
struct DiveSample: Identifiable, Sendable {
    let id = UUID()
    let time: Double // in minutes
    let depth: Double // in meters
    let temperature: Double? // in Celsius
    let tankPressure: Double? // in bar
    let ndl: Double? // No Decompression Limit in minutes
    let ppo2: Double? // O₂ partial pressure in bar (calculated)
}

// MARK: - Deco Stop

/// A decompression stop planned/required by the dive computer
struct DecoStop: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let depth: Double      // depth in meters
    let time: TimeInterval // duration in seconds
    let type: Int          // DC_DECO_NDL=0, SAFETYSTOP=1, DECOSTOP=2, DEEPSTOP=3

    init(id: UUID = UUID(), depth: Double, time: TimeInterval, type: Int) {
        self.id = id
        self.depth = depth
        self.time = time
        self.type = type
    }
}

// MARK: - Marine Sight

@Model
final class MarineSight {
    var id: UUID = UUID()
    var name: String = ""
    var count: Int = 1
    
    // Inverse relationship to Dive
    var dive: Dive?

    /// Catalogue species this sighting is linked to. Optional: sightings created before the
    /// species catalogue (or imported as free text) keep only `name`, which is never rewritten.
    var species: Species?

    init(id: UUID = UUID(), name: String, count: Int = 1) {
        self.id = id
        self.name = name
        self.count = count
    }
}

// MARK: - Sighting Quantity

/// REEF.org-style abundance categories stored as sentinel Int values in MarineSight.count.
/// Single=1, Few=2 (2–10), Many=11 (11–100), Abundant=101 (>100).
/// Existing exact counts fall naturally into the correct bucket on read.
enum SightingQuantity: Int, CaseIterable {
    case single   = 1
    case few      = 2
    case many     = 11
    case abundant = 101

    var label: String {
        switch self {
        case .single:   return NSLocalizedString("Single", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity: exactly one seen")
        case .few:      return NSLocalizedString("Few", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity: 2 to 10 seen")
        case .many:     return NSLocalizedString("Many", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity: 11 to 100 seen")
        case .abundant: return NSLocalizedString("Abundant", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity: more than 100 seen")
        }
    }

    var rangeDescription: String {
        switch self {
        case .single:   return NSLocalizedString("sighting_range_1", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity range: exactly 1")
        case .few:      return NSLocalizedString("sighting_range_2_10", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity range: 2 to 10")
        case .many:     return NSLocalizedString("sighting_range_11_100", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity range: 11 to 100")
        case .abundant: return NSLocalizedString("sighting_range_100_plus", bundle: Bundle.forAppLanguage(), comment: "Marine life quantity range: more than 100")
        }
    }

    static func from(count: Int) -> SightingQuantity {
        switch count {
        case ..<2:     return .single   // covers 0, negatives, and exactly 1
        case 2...10:   return .few
        case 11...100: return .many
        default:       return .abundant
        }
    }
}

// MARK: - Dive Model

@Model
final class Dive {
    // MARK: Identifiers
    
    var id: UUID = UUID()
    var diveNumber: Int? // Dive number in logbook
    var identifier: String? // Unique computer identifier (e.g., "20251004185216-1A2B3C4D")
    
    // MARK: Metadata
    
    var timestamp: Date = Date.now
    /// The UTC offset, in seconds east of UTC, that turns `timestamp` back into the clock time
    /// the dive computer (or the imported file) recorded: `timestamp` is that clock time read
    /// in the importing device's time zone, and this is the offset it was read with. Nil for
    /// dives saved before it existed, which are read in the device's current time zone as
    /// before; never back-filled or estimated. It is not the dive site's time zone. Only
    /// display text and calendar days use it; every comparison between dives stays on
    /// `timestamp`. Stored through `validatedImportOffset(_:)`; read through `importTimeZone`.
    var importUTCOffsetSeconds: Int?
    /// The time zone `importUTCOffsetSeconds` was taken from (e.g. "Europe/Zurich"), to show the
    /// choice again in the editor (and carried by BlueDive XML), and to give an edited start its
    /// offset in that zone (`applyEditedStart`). The offset is the one source of truth for
    /// reading `timestamp`; this is ignored when the offset is nil.
    var importTimeZoneIdentifier: String?
    var location: String = ""
    var siteName: String = ""
    var diveTypes: String? // Multiple types comma-separated (Night, Wreck, etc.)
    
    /// The primary dive type, or nil when no types are set.
    var primaryDiveType: String? {
        diveTypes?
            .split(separator: ",")
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
            .trimmingCharacters(in: .whitespaces)
    }
    var tags: String? // Tags separated by commas
    
    // MARK: Equipment & Computer
    
    var computerName: String = ""
    var computerSerialNumber: String? // Computer serial number
    var surfaceInterval: String = "0h 00m"
    var diverName: String = "" // Primary diver name
    var buddies: String = ""   // Buddy names (comma-separated)
    var rating: Int = 0
    
    // MARK: Dive Logistics
    
    var isRepetitiveDive: Bool = false // Repetitive dive
    var weights: Double? // Weight (in kg)
    
    // MARK: Conditions
    
    var weather: String? // Weather conditions (Sunny, Cloudy, Rainy, etc.)
    var surfaceConditions: String? // Surface state (Calm, Choppy, Waves, etc.)
    var current: String? // Current (None, Weak, Moderate, Strong)
    var wind: String? // Wind (Calm, Light, Moderate, Fresh, Strong, Gale — Beaufort-based)
    var windDirection: String? // Wind direction (N, NE, E, SE, S, SW, W, NW)
    var visibility: String? // Visibility (free text or numerical value in meters)
    var entryType: String? // Entry type (Shore, Boat, Zodiac, etc.)
    
    // MARK: Operator
    
    var diveOperator: String? // Dive center name
    var diveMaster: String? // Guide/instructor name
    var skipper: String? // Boat captain
    var boat: String? // Boat name
    
    // MARK: Dive Statistics
    
    var maxDepth: Double = 0.0
    var averageDepth: Double = 0.0
    var duration: Int = 0 // in minutes
    /// Dive time in seconds as recorded by the dive computer or the imported file, nil when
    /// none was provided (manual dives, dives saved before this field existed). Never filled
    /// from `duration`. Written only through `setDuration(seconds:)`, `setDuration(minutes:)`
    /// and `setImportedDuration(...)`; read through `consistentDurationSeconds` and the helpers
    /// built on it, which ignore it once it no longer matches `duration`.
    var durationSeconds: Int?

    // MARK: Temperatures
    
    var waterTemperature: Double?
    var minTemperature: Double?
    var airTemperature: Double? // Air temperature
    var maxTemperature: Double? // Maximum water temperature

    // MARK: Surface Pressure

    /// The surface (atmospheric) pressure recorded by the dive computer or an imported file, in
    /// bar, exactly as reported: always bar, whatever `importPressureUnit` is (that unit is for
    /// tank pressures). Nil when none was recorded; never estimated from the altitude, which
    /// `PPO2Setup` uses only in its calculation when this is nil. Stored through
    /// `validatedSurfacePressure(_:)`; shown with `formattedSurfacePressure`.
    var surfacePressure: Double?

    // MARK: Tide

    /// The tide height at the dive start as the user entered it from a local tide table: above
    /// that table's chart datum, in the dive's `importDistanceUnit` (metres or feet, like depth
    /// and altitude). Nil when none is known; never fetched, calculated or estimated. Stored
    /// through `validatedTideHeight(_:inFeet:)`; shown with `formattedTideHeight`.
    var tideHeight: Double?
    /// The tide's phase at the dive start: low, rising, high or falling
    /// (`DiveConditionOptions.tideState` values), as picked by the user.
    var tideState: String?

    // MARK: Gas & Cylinder — stored in TankData array
    
    // MARK: Advanced Gas & Decompression
    
    var decompressionAlgorithm: String? // Decompression algorithm (e.g., "Bühlmann ZH-L16C", "VPM-B")
    var cnsPercentage: Double? // CNS percentage (Central Nervous System Oxygen Toxicity)
    var isDecompressionDive: Bool = false // Dive with mandatory decompression stops
    
    // MARK: Import Unit Metadata

    /// The distance unit in which `maxDepth`, `averageDepth`, `siteAltitude`, and
    /// profile sample depths were originally stored at import time.
    /// Valid values: `"meters"` (default) or `"feet"`.
    /// **Never change this after import; never use it to mutate stored values.**
    var importDistanceUnit: String = "meters"

    /// The temperature unit in which `waterTemperature`, `minTemperature`,
    /// `airTemperature`, `maxTemperature`, and profile sample temperatures were
    /// originally stored at import time.
    /// Valid values: `"°c"` (default), `"°f"`, `"°k"` — mirrors the
    /// `ImportFormatOptions.temperatureFormat` strings.
    /// **Never change this after import; never use it to mutate stored values.**
    var importTemperatureUnit: String = "°c"

    /// The pressure unit in which `TankData.startPressure`, `TankData.endPressure`,
    /// `TankData.workingPressure`, and profile sample `tankPressure` values were
    /// originally stored at import time.
    /// Valid values: `"bar"` (default), `"psi"`, `"pa"` — mirrors the
    /// `ImportFormatOptions.pressureFormat` strings.
    /// **Never change this after import; never use it to mutate stored values.**
    var importPressureUnit: String = "bar"

    /// The volume unit in which `TankData.volume` was
    /// originally stored at import time.
    /// Valid values: `"liters"` (default), `"cubic feet"` — mirrors the
    /// `ImportFormatOptions.volumeFormat` strings.
    /// **Never change this after import; never use it to mutate stored values.**
    var importVolumeUnit: String = "liters"

    /// The weight unit in which `weights` was originally stored at import time.
    /// Valid values: `"kg"` (default), `"lb"` — mirrors the
    /// `ImportFormatOptions.weightFormat` strings.
    /// **Never change this after import; never use it to mutate stored values.**
    var importWeightUnit: String = "kg"

    // MARK: Import Source
    
    /// Identifies which import source created this dive.
    /// Valid values: "Bluetooth", "MacDive", "BlueDive", or nil for manually created dives.
    var sourceImport: String?
    
    // MARK: Additional Data
    
    var notes: String = ""
    
    // MARK: Site Details
    
    var siteCountry: String?         // Country (e.g., "Canada")
    var siteBodyOfWater: String?     // Body of water type (e.g., "River", "Ocean", "Lake")
    var siteDifficulty: String?      // Difficulty (Beginner, Intermediate, Advanced, Expert)
    var siteWaterType: String?       // Water type (Fresh, Salt, Brackish)
    var siteAltitude: Double?        // Altitude in meters
    var siteLatitude: Double?        // GPS latitude (entry point)
    var siteLongitude: Double?       // GPS longitude (entry point)
    var exitLatitude: Double?        // GPS latitude (exit point, e.g. Shearwater GPS)
    var exitLongitude: Double?       // GPS longitude (exit point, e.g. Shearwater GPS)
    
    /// Photos de la plongée (stockées comme Data)
    @Attribute(.externalStorage)
    var photosData: [Data]?
    
    /// Profil de plongée (points de temps/profondeur)
    /// Stocké comme Data encodé pour éviter les problèmes de persistance avec les arrays de structs
    @Attribute(.externalStorage)
    private var profileData: Data?
    
    /// Bouteilles (tankdata UDDF)
    @Attribute(.externalStorage)
    private var tanksData: Data?
    
    /// Decompression stops from the dive computer (JSON-encoded [DecoStop])
    var decoStopsData: Data?

    /// Raw binary dive data from the dive computer
    @Attribute(.externalStorage)
    var rawDiveComputerData: Data?

    /// Fingerprint bytes identifying this dive on the computer.
    /// Stored here so the fingerprint syncs via iCloud and survives app reinstalls,
    /// replacing reliance on UserDefaults as the sole persistent store.
    /// Only the most-recent dive for a given device serial carries a non-nil value.
    var fingerprintData: Data?
    
    // MARK: Relationships
    
    @Relationship(deleteRule: .cascade, inverse: \MarineSight.dive)
    var seenFish: [MarineSight]? = []

    /// Photos stored one record per image (original bytes, thumbnail, capture metadata).
    /// The legacy `photosData` array is kept untouched until the user converts it.
    @Relationship(deleteRule: .cascade, inverse: \DivePhoto.dive)
    var photos: [DivePhoto]? = []

    @Relationship(deleteRule: .nullify)
    var usedGear: [Gear]? = []

    // MARK: - JSON Decode Caches
    // @Transient properties are not persisted, and they are ordinary instance properties:
    // they survive a merge that reloads the object's persistent attributes (e.g. an iCloud
    // import merged into the main context), so the cache key must detect a changed blob.
    //   nil  → not yet decoded (@Transient initial) → always decode
    //   -1   → decoded when Data was nil → return []
    //   else → key of the Data that was decoded → return cached if the key is unchanged
    // Tanks and deco stops are small and key on a hash of every byte (contentKey), so a
    // same-length change (e.g. EAN32 → EAN36) re-decodes. The profile blob is large and read
    // on every chart redraw, so it keeps the Data it was decoded from and compares with `==`:
    // SwiftData returns the same storage on every read until the object is refreshed, so the
    // comparison is an identity check (~0 µs); after a merge it is one memcmp (~18 µs/MB), and
    // the cache is kept only when the bytes are identical. A same-length rewrite (Tank Tools
    // swap or move every sample's readings under new ids) is detected, which a byte-count key
    // is not; hashing every byte would cost ~0.5 ms/MB per read. It keeps one blob alive per
    // decoded dive until its next read (a re-fetch hands new storage), beside the decoded
    // samples it already keeps. Not used by any list summary.

    @Transient private var _cachedProfileSamples: [DiveProfilePoint] = []
    @Transient private var _profileCacheKey: Int? = nil
    /// The `profileData` the cache was decoded from (shares storage with the stored value, so
    /// comparing it is an identity check; see `profileSamples`).
    @Transient private var _profileCacheData: Data? = nil

    @Transient private var _cachedTanks: [TankData] = []
    @Transient private var _tanksCacheKey: Int? = nil

    @Transient private var _cachedDecoStops: [DecoStop] = []
    @Transient private var _decoStopsCacheKey: Int? = nil

    // MARK: Computed Properties

    /// Accès au profil de plongée
    var profileSamples: [DiveProfilePoint] {
        get {
            let data = profileData
            let currentKey = data?.count ?? -1
            if let k = _profileCacheKey, k == currentKey, data == _profileCacheData {
                // Same bytes. Re-point at the current storage so the next comparison is the
                // identity fast path again when a merge delivered identical bytes.
                _profileCacheData = data
                return _cachedProfileSamples
            }
            guard let data else {
                _cachedProfileSamples = []; _profileCacheKey = -1; _profileCacheData = nil; return []
            }
            let decoded = (try? JSONDecoder().decode([DiveProfilePoint].self, from: data)) ?? []
            _cachedProfileSamples = decoded
            _profileCacheKey = data.count
            _profileCacheData = data
            return decoded
        }
        set {
            _profileCacheKey = nil
            let encoded = try? JSONEncoder().encode(newValue)
            profileData = encoded
            _cachedProfileSamples = newValue
            _profileCacheKey = encoded?.count ?? -1
            _profileCacheData = encoded
        }
    }

    /// Accès aux bouteilles
    var tanks: [TankData] {
        get {
            let currentKey = Self.contentKey(tanksData)
            if let k = _tanksCacheKey, k == currentKey { return _cachedTanks }
            guard let data = tanksData else {
                _cachedTanks = []; _tanksCacheKey = -1; return []
            }
            let decoded = (try? JSONDecoder().decode([TankData].self, from: data)) ?? []
            _cachedTanks = decoded
            _tanksCacheKey = currentKey
            return decoded
        }
        set {
            _tanksCacheKey = nil
            let encoded = try? JSONEncoder().encode(newValue)
            tanksData = encoded
            _cachedTanks = newValue
            _tanksCacheKey = Self.contentKey(encoded)
        }
    }

    /// Cache key over every byte of a small JSON blob (-1 for nil). Not `Data.hashValue`, which
    /// hashes every byte on current OS versions and is unspecified on others.
    private static func contentKey(_ data: Data?) -> Int {
        guard let data else { return -1 }
        var hasher = Hasher()
        hasher.combine(data.count)
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        return hasher.finalize()
    }

    /// Arrêts de décompression
    var decoStops: [DecoStop] {
        get {
            let currentKey = Self.contentKey(decoStopsData)
            if let k = _decoStopsCacheKey, k == currentKey { return _cachedDecoStops }
            guard let data = decoStopsData else {
                _cachedDecoStops = []; _decoStopsCacheKey = -1; return []
            }
            let decoded = (try? JSONDecoder().decode([DecoStop].self, from: data)) ?? []
            _cachedDecoStops = decoded
            _decoStopsCacheKey = currentKey
            return decoded
        }
        set {
            _decoStopsCacheKey = nil
            let encoded = try? JSONEncoder().encode(newValue)
            decoStopsData = encoded
            _cachedDecoStops = newValue
            _decoStopsCacheKey = Self.contentKey(encoded)
        }
    }
    
    // MARK: - GPS Helpers

    var hasGPSCoordinates: Bool {
        func validPair(_ lat: Double?, _ lon: Double?) -> Bool {
            guard let lat, let lon else { return false }
            return !(lat == 0 && lon == 0)
        }
        return validPair(siteLatitude, siteLongitude) || validPair(exitLatitude, exitLongitude)
    }

    // MARK: - Computed Gas & Cylinder Properties (from TankData)
    
    /// Gas type derived from the primary tank's gas mix.
    var gasType: String {
        tanks.first?.gasName ?? "Air"
    }
    
    /// Oxygen percentage from the primary tank's gas mix.
    var oxygenPercentage: Int {
        tanks.first?.o2Percentage ?? 21
    }
    
    /// Helium percentage from the primary tank's gas mix.
    var heliumPercentage: Int? {
        guard let tank = tanks.first else { return nil }
        return tank.hePercentage > 0 ? tank.hePercentage : nil
    }
    
    /// Whether the primary tank is a double/twin configuration.
    var isDoubleTank: Bool {
        guard let tt = tanks.first?.tankType?.lowercased() else { return false }
        return tt.contains("double") || tt.contains("twin")
    }
    
    // MARK: - Unit-Aware Display Helpers

    /// Converts a raw depth/altitude value that was stored in `importDistanceUnit`
    /// to the unit currently preferred by the user (`UserPreferences.shared.depthUnit`).
    ///
    /// **Rule:** All values in the database are stored as-imported (metres or feet).
    /// This method is the single place that performs the read-time conversion;
    /// nothing else should multiply by 3.28084 directly.
    ///
    /// - Parameter rawValue: A depth or altitude value as stored in the database.
    /// - Returns: The value expressed in the user's current display unit.
    func displayDepth(_ rawValue: Double) -> Double {
        let storedInFeet = importDistanceUnit == "feet"
        let displayInFeet = UserPreferences.shared.depthUnit == .feet

        switch (storedInFeet, displayInFeet) {
        case (false, false): return rawValue                  // m  → m
        case (false, true):  return rawValue * 3.28084        // m  → ft
        case (true,  true):  return rawValue                  // ft → ft
        case (true,  false): return rawValue / 3.28084        // ft → m
        }
    }

    /// The display-ready maximum depth, respecting both the stored unit and the user preference.
    var displayMaxDepth: Double { displayDepth(maxDepth) }

    /// The display-ready average depth, respecting both the stored unit and the user preference.
    var displayAverageDepth: Double { displayDepth(averageDepth) }

    /// The display-ready site altitude, respecting both the stored unit and the user preference.
    var displaySiteAltitude: Double? {
        guard let alt = siteAltitude else { return nil }
        return displayDepth(alt)
    }

    // MARK: - Temperature Display Helpers

    /// The `TemperatureUnit` in which temperature values were stored at import time.
    /// Derived from `importTemperatureUnit`; falls back to `.celsius` for manually
    /// entered dives (the default for all pre-existing records).
    var storedTemperatureUnit: TemperatureUnit {
        TemperatureUnit.from(importFormat: importTemperatureUnit)
    }

    /// Converts a raw temperature value **as stored in the database** to the value
    /// expressed in the user's currently preferred display unit.
    ///
    /// **Rule:** This is the single read-time conversion point for all temperature
    /// fields (`waterTemperature`, `minTemperature`, `airTemperature`,
    /// `maxTemperature`, and profile sample temperatures).
    /// **Never** pre-convert at import time; **never** store the result back.
    ///
    /// - Parameter rawValue: A temperature value exactly as stored in the database.
    /// - Returns: The value in `UserPreferences.shared.temperatureUnit`.
    func displayTemperature(_ rawValue: Double) -> Double {
        UserPreferences.shared.temperatureUnit.convert(rawValue, from: storedTemperatureUnit)
    }


    // MARK: Convenience display properties for common temperature fields

    /// Surface / water temperature converted to the user's display unit.
    var displayWaterTemperature: Double?     { waterTemperature.map { displayTemperature($0) } }

    /// Minimum (bottom) temperature converted to the user's display unit.
    var displayMinTemperature: Double?       { minTemperature.map { displayTemperature($0) } }

    /// Air temperature converted to the user's display unit (nil if not recorded).
    var displayAirTemperature: Double?      { airTemperature.map { displayTemperature($0) } }

    /// Maximum water temperature converted to the user's display unit (nil if not recorded).
    var displayMaxTemperature: Double?      { maxTemperature.map { displayTemperature($0) } }

    /// Converts a raw profile-sample temperature to the user's display unit.
    /// Profile samples are stored in the same unit as `importTemperatureUnit`.
    func displayProfileTemperature(_ rawTemp: Double) -> Double {
        displayTemperature(rawTemp)
    }

    // MARK: - Pressure Display Helpers

    /// The `PressureUnit` in which all pressure values were stored at import time.
    /// Derived from `importPressureUnit`; falls back to `.bar` for manually
    /// entered dives (the default for all pre-existing records).
    var storedPressureUnit: PressureUnit {
        PressureUnit.from(importFormat: importPressureUnit)
    }

    /// Converts a raw pressure value **as stored in the database** to the value
    /// expressed in the user's currently preferred display unit.
    ///
    /// **Rule:** This is the single read-time conversion point for all pressure
    /// fields (`TankData.startPressure`, `TankData.endPressure`,
    /// `TankData.workingPressure`, and profile sample `tankPressure` values).
    /// **Never** pre-convert at import time; **never** store the result back.
    ///
    /// - Parameter rawValue: A pressure value exactly as stored in the database.
    /// - Returns: The value in `UserPreferences.shared.pressureUnit`.
    func displayPressure(_ rawValue: Double) -> Double {
        UserPreferences.shared.pressureUnit.convert(rawValue, from: storedPressureUnit)
    }

    /// Formats a raw stored pressure for display, appending the correct symbol.
    ///
    /// - Parameters:
    ///   - rawValue: The value **exactly as stored in the database** (no pre-conversion).
    ///   - decimals: Number of decimal places (default 0).
    func formattedPressure(_ rawValue: Double, decimals: Int = 0) -> String {
        UserPreferences.shared.pressureUnit.formatted(rawValue, from: storedPressureUnit, decimals: decimals)
    }

    // MARK: Convenience display properties for common pressure fields

    /// Start / fill pressure converted to the user's display unit.
    var displayStartPressure: Double? { tanks.first?.startPressure.map { displayPressure($0) } }

    /// End pressure converted to the user's display unit.
    var displayEndPressure: Double?   { tanks.first?.endPressure.map { displayPressure($0) } }

    /// Converts a raw profile-sample tank pressure to the user's display unit.
    /// Profile samples are stored in the same unit as `importPressureUnit`.
    func displayProfilePressure(_ rawPressure: Double) -> Double {
        displayPressure(rawPressure)
    }

    // MARK: - Volume Display Helpers

    /// The `VolumeUnit` in which `cylinderSize` and `TankData.volume` were stored
    /// at import time.  Derived from `importVolumeUnit`; falls back to `.liters`
    /// for manually entered dives (the default for all pre-existing records).
    var storedVolumeUnit: VolumeUnit {
        VolumeUnit.from(importFormat: importVolumeUnit)
    }

    /// The weight unit in which `weights` was originally stored
    /// at import time.  Derived from `importWeightUnit`; falls back to `.kilograms`
    /// for manually entered dives (the default for all pre-existing records).
    var storedWeightUnit: WeightUnit {
        WeightUnit.from(importFormat: importWeightUnit)
    }

    /// Returns the **water volume in litres** for a given raw stored volume value.
    ///
    /// In US/imperial files (`importVolumeUnit == "cubic feet"`), MacDive exports
    /// `tankSize` as the **gas capacity at working pressure** (e.g. a "100 cu ft"
    /// tank), NOT the geometric water volume.  Converting that directly to litres
    /// via `1 ft³ = 28.3168 L` gives the wrong result (~2831 L instead of ~13 L).
    ///
    /// The correct water volume in litres is:
    ///   `waterVol_L = tankSize_cuft × 28.3168 / workingPressure_bar`
    ///
    /// When `workingPressure` is unavailable we fall back to a reasonable default
    /// (3000 PSI = 206.84 bar) so the formula remains usable.
    ///
    /// When the stored unit is litres the value is already the water volume.
    ///
    /// - Parameters:
    ///   - rawVolume: The volume exactly as stored in the database.
    ///   - workingPressureRaw: The working pressure exactly as stored (same
    ///     `importPressureUnit`), if available.  Used only when
    ///     `storedVolumeUnit == .cubicFeet`.
    func waterVolumeLiters(rawVolume: Double, workingPressureRaw: Double?) -> Double {
        switch storedVolumeUnit {
        case .liters:
            return rawVolume
        case .cubicFeet:
            // Convert the gas-capacity (cu ft) to water volume (litres).
            // Formula: waterVol_L = gasCap_cuft × 28.3168 / WP_bar
            let wpBar: Double
            if let wpRaw = workingPressureRaw, wpRaw > 0 {
                wpBar = PressureUnit.bar.convert(wpRaw, from: storedPressureUnit)
            } else {
                // Fallback: 3000 PSI is the most common US tank working pressure.
                wpBar = PressureUnit.bar.convert(3000, from: .psi)
            }
            guard wpBar > 0 else { return rawVolume * 28.3168 }
            return (rawVolume * 28.3168) / wpBar
        }
    }

    /// Converts a raw volume value **as stored in the database** to the value
    /// expressed in the user's currently preferred display unit.
    ///
    /// For cubic-feet imports the stored value is a gas capacity; this method
    /// converts it to water-volume litres first (using `workingPressureRaw`),
    /// then to the user's display unit.
    ///
    /// **Rule:** This is the single read-time conversion point for all volume
    /// fields (`TankData.volume`).
    /// **Never** pre-convert at import time; **never** store the result back.
    ///
    /// - Parameters:
    ///   - rawValue: A volume value exactly as stored in the database.
    ///   - workingPressureRaw: The working pressure exactly as stored, if available.
    func displayVolume(_ rawValue: Double, workingPressureRaw: Double? = nil) -> Double {
        switch UserPreferences.shared.volumeUnit {
        case .liters:
            // Need true water volume in litres.
            return waterVolumeLiters(rawVolume: rawValue, workingPressureRaw: workingPressureRaw)
        case .cubicFeet:
            // For cu ft display: if stored in cu ft, show as-is (gas capacity).
            // If stored in litres, convert to gas capacity in cu ft using working pressure.
            // Formula: gasCap_cuft = waterVol_L × WP_bar / 28.3168
            // (inverse of waterVolumeLiters)
            switch storedVolumeUnit {
            case .cubicFeet: return rawValue
            case .liters:
                let wpBar: Double
                if let wpRaw = workingPressureRaw, wpRaw > 0 {
                    wpBar = PressureUnit.bar.convert(wpRaw, from: storedPressureUnit)
                } else {
                    wpBar = PressureUnit.bar.convert(3000, from: .psi)
                }
                guard wpBar > 0 else { return rawValue / 28.3168 }
                return (rawValue * wpBar) / 28.3168
            }
        }
    }

    /// Formats a number using the user's locale decimal separator (e.g. "12,5" in French CA).
    private func formatLocalizedNumber(_ value: Double, minDecimals: Int = 0, maxDecimals: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale.current
        formatter.minimumFractionDigits = minDecimals
        formatter.maximumFractionDigits = maxDecimals
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Formats a raw stored volume for display, appending the correct symbol.
    ///
    /// - Parameters:
    ///   - rawValue: The value **exactly as stored in the database** (no pre-conversion).
    ///   - workingPressureRaw: The working pressure as stored, if available.
    ///   - decimals: Number of decimal places (default 1).
    func formattedVolume(_ rawValue: Double, workingPressureRaw: Double? = nil, decimals: Int = 1) -> String {
        let display = displayVolume(rawValue, workingPressureRaw: workingPressureRaw)
        let symbol  = UserPreferences.shared.volumeUnit.symbol
        return formatLocalizedNumber(display, minDecimals: 0, maxDecimals: decimals) + " \(symbol)"
    }


    /// A tank's volume in the user's display unit. A twinset's volume is stored per cylinder (as
    /// RMV/SAC use it), so its pair's total follows in parentheses, e.g. "12.9 L (25.8 L)".
    func formattedTankVolume(_ tank: TankData) -> String? {
        guard let volume = tank.volume else { return nil }
        let single = formattedVolume(volume, workingPressureRaw: tank.workingPressure)
        guard tank.cylinderCount > 1 else { return single }
        return "\(single) (\(formattedVolume(volume * tank.cylinderCount, workingPressureRaw: tank.workingPressure)))"
    }

    /// The cylinder size as a formatted string in the user's display unit.
    var formattedCylinderSize: String? {
        guard let size = tanks.first?.volume else { return nil }
        let wp = tanks.first?.workingPressure
        return formattedVolume(size, workingPressureRaw: wp)
    }

    // MARK: - Profile Helpers

    /// Converts a profile sample depth to the user's current display unit,
    /// using this dive's `importDistanceUnit` as the source.
    func displayProfileDepth(_ rawDepth: Double) -> Double {
        displayDepth(rawDepth)
    }

    /// Profondeur moyenne pondérée par le temps (règle des trapèzes),
    /// calculée depuis les échantillons du profil UDDF quand ils sont disponibles.
    /// Chaque segment [i-1 → i] contribue proportionnellement à son intervalle de temps réel,
    /// ce qui correspond à la méthode utilisée par MacDive et les logiciels de plongée professionnels.
    /// Revient à `averageDepth` (moyenne arithmétique du parser) si le profil est absent.
    var timeWeightedAverageDepth: Double {
        timeWeightedAverageDepth(using: profileSamples)
    }

    /// Time-weighted average depth using pre-decoded samples (avoids redundant JSON decoding).
    func timeWeightedAverageDepth(using samples: [DiveProfilePoint]) -> Double {
        guard samples.count >= 2 else { return averageDepth }

        var weightedSum = 0.0
        var totalTime = 0.0

        for i in 1..<samples.count {
            let dt = samples[i].time - samples[i - 1].time
            guard dt > 0 else { continue }
            let midDepth = (samples[i].depth + samples[i - 1].depth) / 2.0
            weightedSum += midDepth * dt
            totalTime += dt
        }

        guard totalTime > 0 else { return averageDepth }
        return weightedSum / totalTime
    }

    /// Time-weighted average depth for a specific time window (in minutes).
    /// Falls back to `timeWeightedAverageDepth` when the window covers the full dive.
    func timeWeightedAverageDepth(from startMin: Double, to endMin: Double) -> Double {
        timeWeightedAverageDepth(from: startMin, to: endMin, using: profileSamples)
    }

    /// Time-weighted average depth for a window using pre-decoded samples.
    func timeWeightedAverageDepth(from startMin: Double, to endMin: Double, using samples: [DiveProfilePoint]) -> Double {
        guard samples.count >= 2 else { return averageDepth }

        var weightedSum = 0.0
        var totalTime = 0.0

        for i in 1..<samples.count {
            let t0 = samples[i - 1].time
            let t1 = samples[i].time
            // Clip segment to the requested window
            let segStart = max(t0, startMin)
            let segEnd = min(t1, endMin)
            let dt = segEnd - segStart
            guard dt > 0 else { continue }

            // Interpolate depths at segment boundaries
            let segDuration = t1 - t0
            guard segDuration > 0 else { continue }
            let d0 = samples[i - 1].depth
            let d1 = samples[i].depth
            let depthAtSegStart = d0 + (d1 - d0) * ((segStart - t0) / segDuration)
            let depthAtSegEnd = d0 + (d1 - d0) * ((segEnd - t0) / segDuration)
            let midDepth = (depthAtSegStart + depthAtSegEnd) / 2.0
            weightedSum += midDepth * dt
            totalTime += dt
        }

        guard totalTime > 0 else { return averageDepth }
        return weightedSum / totalTime
    }

    /// Combined RMV across all tanks (L/min at the surface).
    /// Delegates to `combinedRMV` which uses per-tank `tankType` multipliers.
    var calculatedRMV: Double { combinedRMV }

    /// Combined SAC across all tanks (bar/min).
    /// Delegates to `combinedSAC` which uses per-tank `tankType` multipliers.
    var calculatedSAC: Double { combinedSAC }

    // MARK: - Per-tank RMV / SAC

    /// RMV for a specific tank (L/min at the surface).
    /// Uses the tank's usage time window when available for accurate per-tank calculation.
    func calculatedRMV(forTankAt index: Int) -> Double {
        // A dive under 30 s has duration 0 but may still carry its computer time.
        guard duration > 0 || consistentDurationSeconds != nil,
              index >= 0, index < tanks.count else { return 0.0 }
        let tank = tanks[index]
        // A drysuit or CCR diluent/O₂ tank has no RMV/SAC.
        guard !tank.isExcludedFromRMV else { return 0.0 }

        let samples = profileSamples
        let hasSamples = (samples.last?.time ?? 0) > 0

        // Manual dive (no samples): only supported for a single breathing tank
        if !hasSamples && tanks.filter({ !$0.isExcludedFromRMV }).count > 1 { return 0.0 }

        // The dive's end in minutes: the last sample, else the computer/file time, else the
        // stored duration (manual dive).
        let diveMinutes = gasDurationMinutes(using: samples)

        let hasUsageTimes = tank.usageStartTime != nil || tank.usageEndTime != nil

        let divisor: Double
        let effectiveAvgDepth: Double

        if hasUsageTimes, hasSamples {
            let lastTimeMin = samples.last!.time              // minutes
            let usageStartMin = (tank.usageStartTime ?? 0) / 60.0 // seconds → minutes
            // usageEndTime=0 means "no end recorded" (same as nil); fall back to the dive end
            let usageEndRaw = tank.usageEndTime ?? 0
            let usageEndMin = usageEndRaw > 0 ? usageEndRaw / 60.0 : lastTimeMin
            let durationMin = usageEndMin - usageStartMin
            guard durationMin > 0 else { return 0.0 }
            divisor = durationMin
            effectiveAvgDepth = timeWeightedAverageDepth(from: usageStartMin, to: usageEndMin)
        } else {
            // Match combined calculatedRMV: divide by the dive time (minutes).
            divisor = diveMinutes
            effectiveAvgDepth = timeWeightedAverageDepth
        }
        guard divisor > 0, effectiveAvgDepth > 0 else { return 0.0 }

        let effectiveAvgDepthMeters = importDistanceUnit == "feet"
            ? effectiveAvgDepth / 3.28084
            : effectiveAvgDepth
        let avgAtmosphere = (effectiveAvgDepthMeters / 10.0) + 1.0
        guard let volume = tank.volume,
              let pStart = tank.startPressure,
              let pEnd = tank.endPressure,
              volume > 0, pStart > pEnd else { return 0.0 }

        let pStartBar = PressureUnit.bar.convert(pStart, from: storedPressureUnit)
        let pEndBar   = PressureUnit.bar.convert(pEnd,   from: storedPressureUnit)
        let consumedBar = pStartBar - pEndBar
        let volumeLiters = waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure)
        let totalLiters = consumedBar * volumeLiters * tank.cylinderCount
        let rmv = totalLiters / divisor / avgAtmosphere
        return rmv > 0 && rmv < 100 ? rmv : 0.0
    }

    /// SAC for a specific tank (bar/min).
    func calculatedSAC(forTankAt index: Int) -> Double {
        let rmv = calculatedRMV(forTankAt: index)
        guard rmv > 0, index >= 0, index < tanks.count else { return 0.0 }
        let tank = tanks[index]
        guard let volume = tank.volume, volume > 0 else { return 0.0 }
        // The RMV counts both cylinders of a twinset, so its SAC (the pair's pressure drop per
        // minute at the surface) divides by the pair's volume.
        let volumeLiters = waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure) * tank.cylinderCount
        let sac = rmv / volumeLiters
        return sac > 0 && sac < 20 ? sac : 0.0
    }

    /// Formatted RMV for a specific tank.
    func formattedRMV(forTankAt index: Int) -> String {
        let rmvLiters = calculatedRMV(forTankAt: index)
        guard rmvLiters > 0 else { return "—" }
        return formatRMV(rmvLiters, pressureUnit: UserPreferences.shared.pressureUnit, isEstimated: !isRMVInNativeUnits)
    }

    /// Formatted SAC for a specific tank.
    func formattedSAC(forTankAt index: Int) -> String {
        let sac = calculatedSAC(forTankAt: index)
        guard sac > 0 else { return "—" }
        let displaySac = UserPreferences.shared.pressureUnit.convertFromBar(sac)
        let unit = UserPreferences.shared.pressureUnit.symbol
        return formatLocalizedNumber(displaySac, minDecimals: 2, maxDecimals: 2) + " \(unit)/min"
    }

    // MARK: - Rebreather oxygen / diluent consumption

    /// The gas a rebreather's oxygen or diluent cylinder (`TankData.isRebreatherSupply`) gave
    /// over the dive, in litres at surface pressure: its pressure drop × its water volume. No
    /// depth correction: on a rebreather the gas fed to the loop is not the volume breathed. 0
    /// for another tank, or when its size or pressures are missing.
    func rebreatherGasUsedLiters(forTankAt index: Int) -> Double {
        guard tanks.indices.contains(index) else { return 0 }
        let tank = tanks[index]
        guard tank.isRebreatherSupply,
              let volume = tank.volume,
              let pStart = tank.startPressure,
              let pEnd = tank.endPressure,
              volume > 0, pStart > pEnd else { return 0 }
        let consumedBar = PressureUnit.bar.convert(pStart, from: storedPressureUnit)
            - PressureUnit.bar.convert(pEnd, from: storedPressureUnit)
        let liters = consumedBar * waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure)
        return liters.isFinite && liters > 0 ? liters : 0
    }

    /// `rebreatherGasUsedLiters` per minute (L/min at surface pressure), over the tank's usage
    /// window when it has one and the dive has a profile (as the per-tank RMV), else over the
    /// dive (`gasDurationMinutes`). 0 when either is unknown.
    func rebreatherConsumptionRate(forTankAt index: Int) -> Double {
        let liters = rebreatherGasUsedLiters(forTankAt: index)
        guard liters > 0 else { return 0 }
        let tank = tanks[index]
        let samples = profileSamples
        let minutes: Double
        if tank.usageStartTime != nil || tank.usageEndTime != nil,
           let lastTime = samples.last?.time, lastTime > 0 {
            let start = (tank.usageStartTime ?? 0) / 60.0
            // usageEndTime 0 means no end recorded (as nil): the dive's end.
            let endRaw = tank.usageEndTime ?? 0
            let end = endRaw > 0 ? endRaw / 60.0 : lastTime
            minutes = end - start
        } else {
            minutes = gasDurationMinutes(using: samples)
        }
        guard minutes > 0 else { return 0 }
        let rate = liters / minutes
        return rate.isFinite ? rate : 0
    }

    /// `rebreatherGasUsedLiters` for display: litres, or cubic feet when the pressure unit is
    /// psi (as `formatRMV`), with the RMV's " *" when the dive is not in bar and litres.
    func formattedRebreatherGasUsed(forTankAt index: Int) -> String {
        let liters = rebreatherGasUsedLiters(forTankAt: index)
        guard liters > 0 else { return "—" }
        let value = UserPreferences.shared.pressureUnit != .psi
            ? liters.localizedString(decimals: 0) + " " + VolumeUnit.liters.symbol
            : (liters / 28.3168).localizedString(decimals: 1, minDecimals: 1) + " " + VolumeUnit.cubicFeet.symbol
        return isRMVInNativeUnits ? value : value + " *"
    }

    /// `rebreatherConsumptionRate` for display, in the RMV's units (`formatRMV`).
    func formattedRebreatherConsumptionRate(forTankAt index: Int) -> String {
        let rate = rebreatherConsumptionRate(forTankAt: index)
        guard rate > 0 else { return "—" }
        return formatRMV(rate, pressureUnit: UserPreferences.shared.pressureUnit, isEstimated: !isRMVInNativeUnits)
    }

    /// Combined RMV across all tanks.
    ///
    /// Formula: Σ(consumedGas_i / avgAtm_i) / actualDiveTime
    ///
    /// Dividing by actual dive time (not the sum of tank usage durations) correctly handles
    /// all configurations:
    /// - Sidemount (simultaneous): both tanks contribute additively → sum of per-tank RMVs.
    /// - Sequential: each tank contributes proportionally to its usage fraction → weighted rate.
    /// - Mixed (sidemount + stage): sidemount tanks add fully, stage contributes proportionally.
    ///
    /// Multi-tank non-sidemount dives without usage times are suppressed via combinedRMVNeedsUsageTime.
    var combinedRMV: Double {
        // A dive under 30 s has duration 0 but may still carry its computer time.
        guard duration > 0 || consistentDurationSeconds != nil else { return 0.0 }

        // Decode profileSamples and tanks exactly once for the entire calculation.
        let samples = profileSamples
        // Drysuit and CCR diluent/O₂ tanks never count in the combined RMV.
        let tankList = tanks.filter { !$0.isExcludedFromRMV }
        let hasSamples = (samples.last?.time ?? 0) > 0

        // Manual dive (no samples): only supported for single tank
        if !hasSamples && tankList.count > 1 { return 0.0 }

        // The last sample, else the computer/file time, else the stored duration.
        let durationMinutes = gasDurationMinutes(using: samples)

        // Non-sidemount multi-tank without usage times: cannot determine when each tank
        // was in use, so combined RMV cannot be computed accurately.
        if combinedRMVNeedsUsageTime(for: tankList) { return 0.0 }

        // Check if any tank has explicit usage times
        let anyUsageTimes = tankList.contains { $0.usageStartTime != nil || $0.usageEndTime != nil }

        if anyUsageTimes {
            // Accumulate Σ(consumedGas_i / avgAtm_i) — the surface-equivalent litres contributed
            // by each tank over its usage period. Dividing by actualDiveTime (not totalUsageMinutes)
            // ensures simultaneous tanks (sidemount) add rather than average.
            var surfaceGasSum = 0.0
            var anyContribution = false

            for tank in tankList {
                guard let volume = tank.volume,
                      let pStart = tank.startPressure,
                      let pEnd = tank.endPressure,
                      volume > 0, pStart > pEnd else { continue }

                let usageStartMin = (tank.usageStartTime ?? 0) / 60.0         // seconds → minutes
                // usageEndTime=0 means "no end recorded" (same as nil); fall back to dive end
                let usageEndRaw = tank.usageEndTime ?? 0
                let usageEndMin = usageEndRaw > 0 ? usageEndRaw / 60.0 : durationMinutes
                let durationMin = usageEndMin - usageStartMin
                guard durationMin > 0 else { continue }

                let effectiveAvgDepth: Double
                if tank.usageStartTime != nil || tank.usageEndTime != nil {
                    effectiveAvgDepth = timeWeightedAverageDepth(from: usageStartMin, to: usageEndMin, using: samples)
                } else {
                    effectiveAvgDepth = timeWeightedAverageDepth(using: samples)
                }
                guard effectiveAvgDepth > 0 else { continue }

                let effectiveAvgDepthMeters = importDistanceUnit == "feet"
                    ? effectiveAvgDepth / 3.28084
                    : effectiveAvgDepth
                let avgAtmosphere = (effectiveAvgDepthMeters / 10.0) + 1.0

                let pStartBar = PressureUnit.bar.convert(pStart, from: storedPressureUnit)
                let pEndBar   = PressureUnit.bar.convert(pEnd,   from: storedPressureUnit)
                let consumedBar = pStartBar - pEndBar
                let volumeLiters = waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure)
                let tankSurfaceGas = consumedBar * volumeLiters * tank.cylinderCount / avgAtmosphere

                surfaceGasSum += tankSurfaceGas
                anyContribution = true
            }

            guard anyContribution else { return 0.0 }
            let rmv = surfaceGasSum / durationMinutes
            return rmv > 0 && rmv < 100 ? rmv : 0.0
        } else {
            // Original behaviour: total gas / full dive duration (minutes)
            let effectiveAvgDepth = timeWeightedAverageDepth(using: samples)
            guard effectiveAvgDepth > 0 else { return 0.0 }

            let effectiveAvgDepthMeters = importDistanceUnit == "feet"
                ? effectiveAvgDepth / 3.28084
                : effectiveAvgDepth
            let avgAtmosphere = (effectiveAvgDepthMeters / 10.0) + 1.0

            var totalLiters = 0.0
            for tank in tankList {
                guard let volume = tank.volume,
                      let pStart = tank.startPressure,
                      let pEnd = tank.endPressure,
                      volume > 0, pStart > pEnd else { continue }

                let pStartBar = PressureUnit.bar.convert(pStart, from: storedPressureUnit)
                let pEndBar   = PressureUnit.bar.convert(pEnd,   from: storedPressureUnit)
                let consumedBar = pStartBar - pEndBar
                let volumeLiters = waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure)
                totalLiters += consumedBar * volumeLiters * tank.cylinderCount
            }

            guard totalLiters > 0 else { return 0.0 }
            let rmv = totalLiters / durationMinutes / avgAtmosphere
            return rmv > 0 && rmv < 100 ? rmv : 0.0
        }
    }

    /// Formatted combined RMV across all tanks.
    var formattedCombinedRMV: String {
        let rmvLiters = combinedRMV
        guard rmvLiters > 0 else { return "—" }
        return formatRMV(rmvLiters, pressureUnit: UserPreferences.shared.pressureUnit, isEstimated: !isRMVInNativeUnits)
    }

    /// True when combined RMV cannot be computed accurately because there are multiple
    /// non-sidemount tanks and at least one is missing full usage time data.
    /// Sidemount tanks are exempt — they are breathed simultaneously and do not require usage times.
    var combinedRMVNeedsUsageTime: Bool {
        combinedRMVNeedsUsageTime(for: tanks)
    }

    /// Check using pre-decoded tanks (avoids redundant JSON decoding).
    private func combinedRMVNeedsUsageTime(for tankList: [TankData]) -> Bool {
        let validTanks = tankList.filter { !$0.isExcludedFromRMV && ($0.volume ?? 0) > 0 && $0.startPressure != nil && $0.endPressure != nil }
        guard validTanks.count > 1 else { return false }
        if validTanks.allSatisfy({ $0.tankType?.lowercased().contains("sidemount") == true }) { return false }
        return validTanks.contains { $0.usageStartTime == nil || $0.usageEndTime == nil }
    }

    /// True when there are multiple tanks with volume but at least one is missing full usage time data,
    /// making an accurate combined SAC impossible to compute.
    /// Sidemount-only tanks are exempt — they are breathed simultaneously for the full dive.
    var combinedSACNeedsUsageTime: Bool {
        let validTanks = tanks.filter { !$0.isExcludedFromRMV && ($0.volume ?? 0) > 0 && $0.startPressure != nil && $0.endPressure != nil }
        guard validTanks.count > 1 else { return false }
        if validTanks.allSatisfy({ $0.tankType?.lowercased().contains("sidemount") == true }) { return false }
        return validTanks.contains { $0.usageStartTime == nil || $0.usageEndTime == nil }
    }

    /// Combined SAC: combinedRMV divided by the usage-time-weighted average tank volume, a
    /// twinset counting as its pair's volume (`cylinderCount`), as in the RMV.
    /// For a single tank, usage time is not required.
    /// For multiple tanks, all tanks must have usage time recorded — returns 0 otherwise.
    var combinedSAC: Double {
        let rmv = combinedRMV
        guard rmv > 0 else { return 0.0 }
        let validTanks = tanks.filter { !$0.isExcludedFromRMV && ($0.volume ?? 0) > 0 }
        guard !validTanks.isEmpty else { return 0.0 }

        let tanksWithTime = validTanks.filter { $0.usageStartTime != nil && $0.usageEndTime != nil }
        let avgVolumeLiters: Double

        if tanksWithTime.count == validTanks.count {
            // All tanks have usage times: use time-weighted average volume.
            // Treat (0, 0) usage windows as full-dive duration — they mean "no times recorded".
            // Only decode profileSamples when at least one tank actually has a zero window.
            let hasZeroWindow = tanksWithTime.contains { ($0.usageEndTime! - $0.usageStartTime!) <= 0 }
            let diveSeconds: Double = hasZeroWindow ? gasDurationMinutes(using: profileSamples) * 60.0 : 0
            let effectiveDuration: (TankData) -> Double = { tank in
                let raw = tank.usageEndTime! - tank.usageStartTime!
                return raw > 0 ? raw : diveSeconds
            }
            let totalWeight = tanksWithTime.reduce(0.0) { $0 + effectiveDuration($1) }
            if totalWeight > 0 {
                avgVolumeLiters = tanksWithTime.reduce(0.0) { sum, tank in
                    let vol = waterVolumeLiters(rawVolume: tank.volume!, workingPressureRaw: tank.workingPressure) * tank.cylinderCount
                    return sum + vol * (effectiveDuration(tank) / totalWeight)
                }
            } else {
                // All usage durations are zero — use simple average as last resort.
                let total = validTanks.reduce(0.0) { $0 + waterVolumeLiters(rawVolume: $1.volume!, workingPressureRaw: $1.workingPressure) * $1.cylinderCount }
                avgVolumeLiters = total / Double(validTanks.count)
            }
        } else if validTanks.count == 1 {
            // Single tank: usage time not needed.
            avgVolumeLiters = waterVolumeLiters(rawVolume: validTanks[0].volume!, workingPressureRaw: validTanks[0].workingPressure) * validTanks[0].cylinderCount
        } else if validTanks.allSatisfy({ $0.tankType?.lowercased().contains("sidemount") == true }) {
            // All-sidemount without usage times: assume full dive usage → simple average volume.
            let total = validTanks.reduce(0.0) { $0 + waterVolumeLiters(rawVolume: $1.volume!, workingPressureRaw: $1.workingPressure) }
            avgVolumeLiters = total / Double(validTanks.count)
        } else {
            // Multiple tanks with incomplete usage times: cannot compute an accurate SAC.
            return 0.0
        }

        let sac = rmv / avgVolumeLiters
        return sac > 0 && sac < 20 ? sac : 0.0
    }

    /// Formatted combined SAC across all tanks.
    var formattedCombinedSAC: String {
        let sac = combinedSAC
        guard sac > 0 else { return "—" }
        let displaySac = UserPreferences.shared.pressureUnit.convertFromBar(sac)
        let unit = UserPreferences.shared.pressureUnit.symbol
        return formatLocalizedNumber(displaySac, minDecimals: 2, maxDecimals: 2) + " \(unit)/min"
    }

    /// SAC expressed in the user's preferred pressure unit per minute.
    ///
    /// `calculatedSAC` always returns bar/min (the canonical internal unit).
    /// This property converts that to the user's display pressure unit before
    /// formatting, so the result reads as `psi/min` when the user prefers PSI.
    ///
    /// Returns `nil` when SAC cannot be computed.
    var displaySAC: Double? {
        let sac = calculatedSAC
        guard sac > 0 else { return nil }
        // SAC is bar/min internally; convert bar → display pressure unit.
        return UserPreferences.shared.pressureUnit.convertFromBar(sac)
    }

    /// Formatted SAC string with the correct pressure-per-minute unit label,
    /// respecting the user's display pressure preference (bar/min or psi/min).
    ///
    /// Returns `"—"` when SAC cannot be computed.
    var formattedSAC: String {
        guard let sac = displaySAC else { return "—" }
        let unit = UserPreferences.shared.pressureUnit.symbol
        return sac.localizedString(decimals: 2) + " \(unit)/min"
    }

    /// `true` when both pressure and volume are stored in units that allow a
    /// direct bar × litre RMV calculation without needing working-pressure
    /// inference (i.e. the import was fully metric: bar + litres).
    var isRMVInNativeUnits: Bool {
        storedPressureUnit == .bar && storedVolumeUnit == .liters
    }

    /// Formatted RMV string.
    ///
    /// When the user's preferred pressure unit is PSI, RMV is expressed in
    /// **cu ft/min** (cubic feet per minute at the surface), since that is the
    /// natural companion to PSI-based diving.  The working pressure is already
    /// factored into `calculatedRMV` via `waterVolumeLiters`, so no additional
    /// conversion is needed — only the final display unit changes.
    ///
    /// In all other cases (bar / Pa) the value is shown in **L/min**.
    ///
    /// When the import was not in bar + litres, a `*` suffix is appended to
    /// indicate that working-pressure inference was required.
    ///
    /// Returns `"—"` when RMV cannot be computed.
    var formattedRMV: String {
        let rmvLiters = calculatedRMV
        guard rmvLiters > 0 else { return "—" }
        return formatRMV(rmvLiters, pressureUnit: UserPreferences.shared.pressureUnit, isEstimated: !isRMVInNativeUnits)
    }

    /// Footnote explaining the `*` suffix on `formattedRMV`.
    /// `nil` when no footnote is needed (import was already bar + litres).
    var rmvFootnote: String? {
        guard !isRMVInNativeUnits else { return nil }
        let bundle = Bundle.forAppLanguage()
        let displayPreference = UserPreferences.shared.pressureUnit
        if displayPreference == .psi {
            let fmt = NSLocalizedString("* RMV derived from %@ + %@ using stored working pressure for cu ft → L conversion", bundle: bundle, comment: "")
            return String(format: fmt, storedPressureUnit.symbol, storedVolumeUnit.symbol)
        }
        let fmt = NSLocalizedString("* RMV calculated from %@ + %@ — only natively available in bar/L", bundle: bundle, comment: "")
        return String(format: fmt, storedPressureUnit.symbol, storedVolumeUnit.symbol)
    }
    
    /// Localized surface interval for display.
    /// The database stores English abbreviations (e.g. "1d 2h 30m").
    /// This property adapts the abbreviations for the current app language: the day in
    /// French ("d" → "j") and Italian ("d" → "g"), the hour in Dutch ("h" → "u") and
    /// Norwegian ("h" → "t"), and the minute in Spanish and Italian ("m" → "min").
    var displaySurfaceInterval: String {
        let locale = UserPreferences.shared.languageMode.locale ?? Locale.current
        // Display only: the stored string keeps the "2d 3h 05m" form it was imported with.
        switch locale.language.languageCode?.identifier {
        case "fr":
            return surfaceInterval.replacingOccurrences(
                of: #"(\d+)d "#,
                with: "$1j ",
                options: .regularExpression
            )
        case "nl":
            // Dutch "u" (uur) for hours, matching shortFormattedDuration; "d" (dag) stays.
            return surfaceInterval.replacingOccurrences(
                of: #"(\d+)h\b"#,
                with: "$1u",
                options: .regularExpression
            )
        case "nb":
            // Norwegian "t" (time) for hours, matching shortFormattedDuration; "d" (døgn) stays.
            return surfaceInterval.replacingOccurrences(
                of: #"(\d+)h\b"#,
                with: "$1t",
                options: .regularExpression
            )
        case "es":
            // Spanish "min" for minutes ("m" is metres), matching shortFormattedDuration.
            return surfaceInterval.replacingOccurrences(
                of: #"(\d+)m\b"#,
                with: "$1min",
                options: .regularExpression
            )
        case "it":
            // Italian "g" for days and "min" for minutes, matching shortFormattedDuration.
            let withItalianDays = surfaceInterval.replacingOccurrences(
                of: #"(\d+)d\b"#,
                with: "$1g",
                options: .regularExpression
            )
            return withItalianDays.replacingOccurrences(
                of: #"(\d+)m\b"#,
                with: "$1min",
                options: .regularExpression
            )
        default:
            return surfaceInterval
        }
    }

    // MARK: Initialization
    
    init(
        id: UUID = UUID(),
        diveNumber: Int? = nil,
        identifier: String? = nil,
        timestamp: Date = .now,
        location: String = NSLocalizedString("Unknown", bundle: .forAppLanguage(), comment: ""),
        siteName: String = NSLocalizedString("Dive site", bundle: .forAppLanguage(), comment: ""),
        diveTypes: String? = nil,
        tags: String? = nil,
        computerName: String = "Shearwater Perdix 2",
        computerSerialNumber: String? = nil,
        surfaceInterval: String = "0h 00m",
        diverName: String = NSLocalizedString("Diver", bundle: .forAppLanguage(), comment: ""),
        buddies: String = "",
        rating: Int = 0,
        isRepetitiveDive: Bool = false,
        weights: Double? = nil,
        weather: String? = nil,
        surfaceConditions: String? = nil,
        current: String? = nil,
        wind: String? = nil,
        windDirection: String? = nil,
        visibility: String? = nil,
        entryType: String? = nil,
        diveOperator: String? = nil,
        diveMaster: String? = nil,
        skipper: String? = nil,
        boat: String? = nil,
        maxDepth: Double = 0.0,
        averageDepth: Double = 0.0,
        duration: Int = 0,
        waterTemperature: Double? = nil,
        minTemperature: Double? = nil,
        airTemperature: Double? = nil,
        maxTemperature: Double? = nil,
        decompressionAlgorithm: String? = nil,
        cnsPercentage: Double? = nil,
        isDecompressionDive: Bool = false,
        notes: String = "",
        importDistanceUnit: String = "meters",
        importTemperatureUnit: String = "°c",
        importPressureUnit: String = "bar",
        importVolumeUnit: String = "liters",
        importWeightUnit: String = "kg",
        sourceImport: String? = nil,
        siteCountry: String? = nil,
        siteBodyOfWater: String? = nil,
        siteDifficulty: String? = nil,
        siteWaterType: String? = nil,
        siteAltitude: Double? = nil,
        siteLatitude: Double? = nil,
        siteLongitude: Double? = nil,
        surfacePressure: Double? = nil,
        tideHeight: Double? = nil,
        tideState: String? = nil,
        importUTCOffsetSeconds: Int? = nil,
        importTimeZoneIdentifier: String? = nil,
        profileSamples: [DiveProfilePoint] = [],
        decoStops: [DecoStop] = []
    ) {
        self.id = id
        self.diveNumber = diveNumber
        self.identifier = identifier
        self.timestamp = timestamp
        self.location = location
        self.siteName = siteName
        self.diveTypes = diveTypes
        self.tags = tags
        self.computerName = computerName
        self.computerSerialNumber = computerSerialNumber
        self.surfaceInterval = surfaceInterval
        self.diverName = diverName
        self.buddies = buddies
        self.rating = rating
        self.isRepetitiveDive = isRepetitiveDive
        self.weights = weights
        self.weather = weather
        self.surfaceConditions = surfaceConditions
        self.current = current
        self.wind = wind
        self.windDirection = windDirection
        self.visibility = visibility
        self.entryType = entryType
        self.diveOperator = diveOperator
        self.diveMaster = diveMaster
        self.skipper = skipper
        self.boat = boat
        self.maxDepth = maxDepth
        self.averageDepth = averageDepth
        self.duration = duration
        self.waterTemperature = waterTemperature
        self.minTemperature = minTemperature
        self.airTemperature = airTemperature
        self.maxTemperature = maxTemperature
        self.decompressionAlgorithm = decompressionAlgorithm
        self.cnsPercentage = cnsPercentage
        self.isDecompressionDive = isDecompressionDive
        self.notes = notes
        self.importDistanceUnit = importDistanceUnit
        self.importTemperatureUnit = importTemperatureUnit
        self.importPressureUnit = importPressureUnit
        self.importVolumeUnit = importVolumeUnit
        self.importWeightUnit = importWeightUnit
        self.sourceImport = sourceImport
        self.siteCountry = siteCountry
        self.siteBodyOfWater = siteBodyOfWater
        self.siteDifficulty = siteDifficulty
        self.siteWaterType = siteWaterType
        self.siteAltitude = siteAltitude
        self.siteLatitude = siteLatitude
        self.siteLongitude = siteLongitude
        self.surfacePressure = Self.validatedSurfacePressure(surfacePressure)
        self.tideHeight = Self.validatedTideHeight(tideHeight, inFeet: importDistanceUnit == "feet")
        self.tideState = tideState
        self.importUTCOffsetSeconds = Self.validatedImportOffset(importUTCOffsetSeconds)
        let zoneID = importTimeZoneIdentifier?.trimmingCharacters(in: .whitespaces) ?? ""
        self.importTimeZoneIdentifier = self.importUTCOffsetSeconds == nil || zoneID.isEmpty ? nil : zoneID
        self.photosData = []
        self.seenFish = []
        self.usedGear = []
        
        // Encoder le profil
        self.profileData = try? JSONEncoder().encode(profileSamples)
        self.decoStopsData = try? JSONEncoder().encode(decoStops)
    }
}

// MARK: - Extensions

// MARK: Recorded Gradient Factors

extension Dive {
    /// The GF Low/High written in a decompression algorithm text, e.g. "Bühlmann GF 30/70"
    /// (Bluetooth), "Bühlmann ZH-L16C GF 40/85" (Garmin FIT), "Buehlmann GF 40/85" (UDDF) or
    /// "ZHL-16C GF 30 / 85" (MacDive, BlueDive XML): the first "GF low/high" match, ignoring
    /// case, with the values as written ("GF 0/0", which a computer reporting zeros gives,
    /// included). The one reader of the GFs in `decompressionAlgorithm`; each caller applies
    /// its own rule to the values (the chart's GF High line, the UDDF export's 1–100 range).
    nonisolated static func gradientFactors(in algorithm: String) -> (low: Int, high: Int)? {
        guard let match = algorithm.firstMatch(of: #/(?i)GF\s*(\d+)\s*/\s*(\d+)/#),
              let low = Int(match.output.1), let high = Int(match.output.2) else { return nil }
        return (low, high)
    }

    /// The algorithm text without its "GF low/high" part ("Bühlmann GF 30/70" → "Bühlmann"),
    /// for a display that shows the GFs on their own; the text itself when nothing else is left.
    nonisolated static func algorithmRemovingGradientFactors(_ algorithm: String) -> String {
        let cleaned = algorithm.replacing(#/(?i)\s*GF\s*\d+\s*/\s*\d+/#, with: "")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? algorithm : cleaned
    }

    /// The GF Low/High recorded for this dive in `decompressionAlgorithm`, as written.
    var recordedGradientFactors: (low: Int, high: Int)? {
        decompressionAlgorithm.flatMap(Dive.gradientFactors(in:))
    }

    /// The GF High recorded for this dive, in whole percent; nil without one, or when it is 0
    /// (a computer that reports no GFs writes "GF 0/0"). The dive chart's GF High line.
    var recordedGFHigh: Int? {
        guard let high = recordedGradientFactors?.high, high > 0 else { return nil }
        return high
    }
}

extension Dive {
    /// Key path of the private `tanksData` attribute (`gasType` is derived from it), so
    /// DiveStore can recognise a gas change in persistent-history `updatedAttributes`.
    static var tanksDataKeyPath: PartialKeyPath<Dive> { \Dive.tanksData }

    // MARK: Duration
    //
    // `duration` (whole minutes) is always set and drives the dive list, sorting, totals and
    // the widget; older app versions read only it. `durationSeconds` is the dive computer's
    // or the imported file's own dive time, when one was provided. Every writer goes through
    // `setDuration(seconds:)`, `setDuration(minutes:)` or `setImportedDuration(...)`, so the
    // two fields never disagree.

    /// Accepted surface pressures in bar, the same range as DiveComputerKit's
    /// `DiveParser.validAtmosphericRange`: about 6 000 m of altitude up to the strongest
    /// sea-level highs. A value outside it (e.g. 0 in a file) is a placeholder, not a reading.
    static let validSurfacePressure: ClosedRange<Double> = 0.4...1.2

    /// `value` when it is a plausible surface pressure (finite, within `validSurfacePressure`),
    /// else nil. Used by every path that stores `surfacePressure` from a computer or a file.
    static func validatedSurfacePressure(_ value: Double?) -> Double? {
        guard let value, value.isFinite, validSurfacePressure.contains(value) else { return nil }
        return value
    }

    /// The recorded surface pressure for display, in bar with 3 decimals in the OS region's
    /// format (e.g. "1.013 bar"), or nil when none was recorded.
    var formattedSurfacePressure: String? {
        surfacePressure.map { $0.localizedString(decimals: 3, minDecimals: 3) + " bar" }
    }

    /// Accepted clock offsets: real time zones are whole quarter hours within ±14 h of UTC.
    nonisolated static let validImportOffsetSeconds: ClosedRange<Int> = -14 * 3600...14 * 3600

    /// `value` when it is a plausible UTC offset (within `validImportOffsetSeconds`, a whole
    /// quarter hour), else nil. Used by every path that stores `importUTCOffsetSeconds`.
    nonisolated static func validatedImportOffset(_ value: Int?) -> Int? {
        guard let value, validImportOffsetSeconds.contains(value), value % 900 == 0 else { return nil }
        return value
    }

    /// Stores the offset `timestamp` was stored with and the zone it came from, validated as in
    /// `init` (an identifier is kept only with a valid offset). Every writer after `init` uses it.
    func setImportTimeZone(offsetSeconds: Int?, identifier: String?) {
        importUTCOffsetSeconds = Self.validatedImportOffset(offsetSeconds)
        let zoneID = identifier?.trimmingCharacters(in: .whitespaces) ?? ""
        importTimeZoneIdentifier = importUTCOffsetSeconds == nil || zoneID.isEmpty ? nil : zoneID
    }

    /// The offset a timestamp stored on a device in `zone` was stored with: the zone's offset at
    /// that moment (`Date` → clock time is unique, unlike the reverse).
    nonisolated static func importOffset(of zone: TimeZone, at timestamp: Date) -> Int? {
        validatedImportOffset(zone.secondsFromGMT(for: timestamp))
    }

    /// A zone the diver picks as the dive's Import Time Zone, with the start the editor shows
    /// (`pickedStart`, shown with `shownOffset`, nil = the device's zone): the offset to record
    /// and the start to save with `applyEditedStart` afterwards. An unchanged start keeps
    /// `timestamp` and takes the zone's offset at it, so picking a zone never moves the dive; an
    /// edited start takes the zone's offset at the edited clock time (a date moved across the
    /// zone's daylight-saving change gets that date's offset) and that clock time read with it.
    /// Nil when the zone's offset cannot be stored.
    func importZoneChoice(_ zone: TimeZone, pickedStart: Date,
                          shownOffset: Int?) -> (offsetSeconds: Int, start: Date)? {
        let minuteFields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        let picked = WallClock.components(ofStored: pickedStart, offsetSeconds: shownOffset)
        let current = WallClock.components(ofStored: timestamp, offsetSeconds: shownOffset)
        if minuteFields.allSatisfy({ picked.value(for: $0) == current.value(for: $0) }) {
            return Self.importOffset(of: zone, at: timestamp).map { ($0, timestamp) }
        }
        var minute = picked
        minute.second = 0
        guard let stored = WallClock.storedDateAndOffset(from: minute, in: zone),
              let offset = Self.validatedImportOffset(stored.offsetSeconds) else { return nil }
        return (offset, stored.date)
    }

    /// Camera-clock corrections that keep each photo at its place on the profile when
    /// `offsetSeconds` replaces the dive's offset, its start unchanged
    /// (`PhotoTiming.correctionsKeepingPositions`). Empty when nothing would move.
    func photoCorrections(forImportOffset offsetSeconds: Int?) -> [UUID: Double] {
        photoCorrections(forImportOffset: offsetSeconds, startShift: 0)
    }

    /// The same when the start also moves by `startShift` seconds (a clock correction in Review
    /// Older Dive Times): the corrections that keep each photo at its place on the profile.
    func photoCorrections(forImportOffset offsetSeconds: Int?, startShift: TimeInterval) -> [UUID: Double] {
        guard offsetSeconds != importUTCOffsetSeconds || startShift != 0 else { return [:] }
        return PhotoTiming.correctionsKeepingPositions(of: storedCaptures,
                                                       from: (timestamp, importUTCOffsetSeconds),
                                                       to: (timestamp.addingTimeInterval(startShift), offsetSeconds))
    }

    /// The corrections that keep each photo where it was on the profile when the dive started at
    /// `oldStart` with `oldOffset`, now that its start and offset are the current ones.
    func photoCorrections(keepingPositionsFromStart oldStart: Date, offset oldOffset: Int?) -> [UUID: Double] {
        PhotoTiming.correctionsKeepingPositions(of: storedCaptures, from: (oldStart, oldOffset),
                                                to: (timestamp, importUTCOffsetSeconds))
    }

    private var storedCaptures: [PhotoTiming.StoredCapture] {
        (self.photos ?? []).compactMap { photo in
            photo.captureDate.map {
                PhotoTiming.StoredCapture(id: photo.id, captureDate: $0, captureOffset: photo.importUTCOffsetSeconds)
            }
        }
    }

    /// Adds camera-clock corrections (seconds, by photo) to the photos'.
    func addPhotoClockCorrections(_ corrections: [UUID: Double]) {
        guard !corrections.isEmpty else { return }
        for photo in photos ?? [] {
            if let correction = corrections[photo.id] { photo.clockAdjustmentSeconds += correction }
        }
    }

    /// Records a zone the diver picked (`setImportTimeZone`) and adds the accepted
    /// `photoCorrections` (from `photoCorrections(forImportOffset:)`, computed before) to the
    /// photos' camera-clock corrections. `timestamp` is unchanged.
    func applyImportTimeZone(offsetSeconds: Int, identifier: String?, photoCorrections: [UUID: Double] = [:]) {
        setImportTimeZone(offsetSeconds: offsetSeconds, identifier: identifier)
        addPhotoClockCorrections(photoCorrections)
    }

    /// Review Older Dive Times' record step for one dive: records its zone, then moves its start
    /// by `clockCorrection` (seconds, a Dive Computer Clock correction) in that zone, as the
    /// editor's start-time edit does (`applyEditedStart`). With `movePhotos` (Move Photos with
    /// the Dive), each photo then keeps its place on the profile across both changes: the
    /// corrections are computed from the start and offset before, to the ones saved. Returns
    /// whether the start moved.
    @discardableResult
    func recordReviewedZone(offsetSeconds: Int, identifier: String?, clockCorrection: Int?, movePhotos: Bool) -> Bool {
        let previous = (start: timestamp, offset: importUTCOffsetSeconds)
        applyImportTimeZone(offsetSeconds: offsetSeconds, identifier: identifier)
        var moved = false
        if let clockCorrection {
            moved = applyEditedStart(timestamp.addingTimeInterval(Double(clockCorrection)))
        }
        if movePhotos {
            addPhotoClockCorrections(photoCorrections(keepingPositionsFromStart: previous.start, offset: previous.offset))
        }
        return moved
    }

    /// Applies a start time picked in the editor, whose picker shows the clock time in
    /// `importTimeZone`: the picked day, hour and minute in that zone, with the stored seconds
    /// kept (the picker has none). The dive keeps its zone — the user corrects the clock time,
    /// not the zone:
    /// - a dive with a recorded zone (`importTimeZoneIdentifier`) keeps its offset while it is
    ///   still the zone's at the edited time (in the hour repeated when clocks go back, the
    ///   occurrence the dive is in), else takes the zone's offset at the edited clock time, so a
    ///   date moved across its daylight-saving change gets that date's offset and stays in order
    ///   with that date's other dives (except a time typed inside the hour skipped when clocks go
    ///   forward, which does not exist: it reads back as typed, at the later offset);
    /// - a dive with an offset only (a UDDF `±HH:MM` time) keeps it;
    /// - a dive without one records the device's, the zone the time was picked in.
    /// An unchanged start changes nothing, the offset included. Returns whether `timestamp`
    /// changed (to the second); the offset alone can change when it no longer matched the zone.
    @discardableResult
    func applyEditedStart(_ picked: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = importTimeZone
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: picked)
        components.second = calendar.component(.second, from: timestamp)
        guard let rebuilt = calendar.date(from: components),
              floor(rebuilt.timeIntervalSinceReferenceDate) != floor(timestamp.timeIntervalSinceReferenceDate)
        else { return false }
        if let current = importUTCOffsetSeconds, let zoneID = importTimeZoneIdentifier,
           let zone = TimeZone(identifier: zoneID),
           zone.secondsFromGMT(for: rebuilt) != current,
           let stored = WallClock.storedDateAndOffset(from: components, in: zone),
           let offset = Self.validatedImportOffset(stored.offsetSeconds) {
            let moved = floor(stored.date.timeIntervalSinceReferenceDate) != floor(timestamp.timeIntervalSinceReferenceDate)
            timestamp = stored.date
            setImportTimeZone(offsetSeconds: offset, identifier: zoneID)
            return moved
        }
        timestamp = rebuilt
        if importUTCOffsetSeconds == nil {
            setImportTimeZone(offsetSeconds: Self.importOffset(of: .current, at: rebuilt),
                             identifier: TimeZone.current.identifier)
        }
        return true
    }

    /// The time zone the dive's clock time is read in: the fixed offset `timestamp` was
    /// stored with, or the device's current time zone for a dive without one (as before).
    var importTimeZone: TimeZone {
        WallClock.zone(offsetSeconds: importUTCOffsetSeconds) ?? .autoupdatingCurrent
    }

    /// The dive's clock time as a date in the device's zone, for grouping by day, month and year
    /// (`WallClock.calendarDate`); `timestamp` itself for a dive without an offset. Never for
    /// comparing dives.
    var calendarDate: Date {
        WallClock.calendarDate(of: timestamp, offsetSeconds: importUTCOffsetSeconds)
    }

    /// The clock time the dive computer (or the imported file) recorded at the dive start.
    var clockComponents: DateComponents {
        WallClock.components(ofStored: timestamp, offsetSeconds: importUTCOffsetSeconds)
    }

    /// Accepted tide heights above chart datum, per stored unit. Tide tables are referenced to
    /// a low-water datum, so values are rarely below zero (a little at very low spring tides);
    /// the largest tidal ranges on Earth (Bay of Fundy) reach about 16 m above it. −5…20 m
    /// (−15…65 ft) leaves a margin. A value outside it (or not finite) is not a reading.
    static let validTideHeightMeters: ClosedRange<Double> = -5...20
    static let validTideHeightFeet: ClosedRange<Double> = -15...65

    /// `value` when it is a plausible tide height in metres or feet (finite, within
    /// `validTideHeightMeters` / `validTideHeightFeet`), else nil. Used by every path that
    /// stores `tideHeight` (the editor, file import through `init`), with the dive's unit.
    static func validatedTideHeight(_ value: Double?, inFeet: Bool) -> Double? {
        guard let value, value.isFinite,
              (inFeet ? validTideHeightFeet : validTideHeightMeters).contains(value) else { return nil }
        return value
    }

    /// The tide height for display in the user's depth unit (converted from the dive's stored
    /// unit by `displayDepth`) with two decimals in the OS region's format, as a tide table
    /// shows it (e.g. "2.10 m", "−0.30 m"), or nil when none is known.
    var formattedTideHeight: String? {
        guard let tideHeight else { return nil }
        let unit = UserPreferences.shared.depthUnit
        let value = displayDepth(tideHeight)
        let magnitude = abs(value).localizedString(decimals: 2, minDecimals: 2)
        // A value that rounds to zero shows no sign.
        let negative = value < 0 && magnitude != 0.0.localizedString(decimals: 2, minDecimals: 2)
        return (negative ? "−" : "") + magnitude + " " + unit.symbol
    }

    /// Accepted dive times in seconds: below the value that would round to 3600 minutes
    /// (60 hours, which the legacy "≥ 3600 is seconds" rule would misread). Anything else is
    /// garbage (MacDive files can hold e.g. 1159792640) and stores no duration.
    nonisolated static let validDurationSeconds = 0..<(3600 * 60 - 30)

    /// Stores a dive time recorded by the dive computer or an imported file, and the minutes
    /// rounded from it (`roundedMinutes`). Zero or a value outside `validDurationSeconds`
    /// stores no duration.
    func setDuration(seconds: Int) {
        guard seconds > 0, Self.validDurationSeconds.contains(seconds) else {
            durationSeconds = nil
            duration = 0
            return
        }
        durationSeconds = seconds
        duration = Self.roundedMinutes(fromSeconds: seconds)
    }

    /// Stores whole minutes (typed by the user or calculated) and clears any computer time,
    /// which would no longer match them.
    func setDuration(minutes: Int) {
        durationSeconds = nil
        duration = minutes
    }

    /// Stores the dive time of a dive imported from a file. `fileSeconds` is the file's dive
    /// time (MacDive, UDDF, Subsurface, Garmin FIT, BlueDive XML `<duration>`). A BlueDive XML
    /// file carries the computer's time separately (`exportedSeconds`, `<durationSeconds>`),
    /// written only when the exported dive had one, so its `<duration>` alone sets minutes
    /// only: a dive without a computer time never gains one through an export and re-import,
    /// and files exported before `<durationSeconds>` existed give minutes only.
    /// `exportedSeconds` is ignored when it does not round to the same minutes as `<duration>`.
    func setImportedDuration(fileSeconds: Int, exportedSeconds: Int?, isBlueDiveXML: Bool) {
        guard isBlueDiveXML else {
            setDuration(seconds: fileSeconds)
            return
        }
        let minutes = Self.roundedMinutes(fromSeconds: fileSeconds)
        if let exportedSeconds, exportedSeconds > 0,
           Self.roundedMinutes(fromSeconds: exportedSeconds) == minutes {
            setDuration(seconds: exportedSeconds)
        } else {
            setDuration(minutes: minutes)
        }
    }

    /// `durationSeconds` while it still rounds to `duration`, else nil. It no longer does when
    /// the minutes were changed without it, e.g. by an older app version on another device.
    var consistentDurationSeconds: Int? {
        guard let durationSeconds, durationSeconds > 0,
              Self.validDurationSeconds.contains(durationSeconds),
              Self.roundedMinutes(fromSeconds: durationSeconds) == duration else { return nil }
        return durationSeconds
    }

    /// Dive time in seconds from the stored fields: the computer/file time, else the minutes.
    /// Used for exports and the chart's time axis.
    var resolvedDurationSeconds: Int {
        if let consistentDurationSeconds { return consistentDurationSeconds }
        // Heuristic: if duration >= 3600 it was stored in seconds (some importers), otherwise minutes.
        return (duration >= 3600) ? duration : (duration * 60)
    }

    /// Length of the recorded profile (last sample) in seconds, else `resolvedDurationSeconds`.
    /// Used for photo matching: the profile also covers photos taken at the surface.
    var profileDurationSeconds: Int {
        if let last = profileSamples.last?.time, last > 0,
           let seconds = Int(exactly: (last * 60).rounded()) {
            return seconds
        }
        return resolvedDurationSeconds
    }

    /// Dive time in minutes for the gas calculations (SAC/RMV): the profile's last sample, else
    /// the computer/file time, else `duration`. The profile comes first because the average
    /// depth and the tank usage windows are on the profile's clock, which can differ from the
    /// computer's dive time (e.g. Shearwater starts and ends its dive time a few seconds inside
    /// the profile and keeps logging at the surface after it); dividing by the computer's time
    /// would mix the two. A dive with a profile gives the same value as before `durationSeconds`
    /// existed. Takes the already-decoded samples so the profile is decoded once per calculation.
    func gasDurationMinutes(using samples: [DiveProfilePoint]) -> Double {
        if let lastTime = samples.last?.time, lastTime > 0 { return lastTime }
        if let consistentDurationSeconds { return Double(consistentDurationSeconds) / 60.0 }
        return Double(duration)
    }

    /// Orders dives by `duration` (minutes), then within the same minute by
    /// `resolvedDurationSeconds`, so a longest/shortest pick shows the true extreme.
    static func isShorterDuration(_ lhs: Dive, _ rhs: Dive) -> Bool {
        if lhs.duration != rhs.duration { return lhs.duration < rhs.duration }
        return lhs.resolvedDurationSeconds < rhs.resolvedDurationSeconds
    }

    /// Whole minutes from seconds, rounded to the nearest minute: 30 s and more rounds up
    /// (42:29 → 42, 42:30 → 43). Used to store `duration` from a computer's or file's dive
    /// time. A value outside `validDurationSeconds` (negative, or reaching 3600 minutes) gives
    /// 0, no duration, and Int arithmetic stays safe.
    nonisolated static func roundedMinutes(fromSeconds seconds: Int) -> Int {
        guard validDurationSeconds.contains(seconds) else { return 0 }
        return (seconds + 30) / 60
    }

    /// `roundedMinutes(fromSeconds:)` for a `TimeInterval` (LibDCSwift dive times); 0 when the
    /// value is not finite or out of Int's range.
    static func roundedMinutes(fromSeconds seconds: TimeInterval) -> Int {
        guard seconds.isFinite, let whole = Int(exactly: seconds.rounded()) else { return 0 }
        return roundedMinutes(fromSeconds: whole)
    }

    /// True when the dive has a recorded profile, whose length `formattedProfileTime` shows.
    var hasProfileTime: Bool {
        (profileSamples.last?.time ?? 0) > 0
    }

    /// Length of the recorded profile (last sample) in hours, minutes and seconds, else the
    /// stored minutes. Shown as "Profile Time", not as the duration: many computers keep
    /// logging at the surface after the dive, so it can be longer than `duration`.
    var formattedProfileTime: String {
        Self.formattedHoursMinutesSeconds(profileDurationSeconds)
    }

    /// The dive's duration for the detail card: the computer/file time with its seconds when
    /// known (e.g. "1h 08m 34s"), else the stored minutes as in the dive list ("1h 09m").
    /// Never the profile's length, which is shown separately as "Profile Time".
    var formattedDuration: String {
        if let consistentDurationSeconds {
            return Self.formattedHoursMinutesSeconds(consistentDurationSeconds)
        }
        return shortFormattedDuration
    }

    /// Seconds as hours, zero-padded minutes and seconds ("1h 05m 30s", "42m 05s", "45s").
    private static func formattedHoursMinutesSeconds(_ totalSeconds: Int) -> String {
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        // Translatable so Dutch gets "u" (uur), like shortFormattedDuration.
        if h > 0 {
            return String(format: NSLocalizedString("%dh %02dm %02ds", bundle: .forAppLanguage(), value: "%dh %02dm %02ds", comment: "Dive duration: hours, zero-padded minutes and seconds, e.g. 1h 05m 30s"), h, m, s)
        } else if m > 0 {
            return String(format: NSLocalizedString("%dm %02ds", bundle: .forAppLanguage(), value: "%dm %02ds", comment: "Dive duration under an hour: minutes and zero-padded seconds, e.g. 42m 05s"), m, s)
        } else {
            return String(format: NSLocalizedString("%ds", bundle: .forAppLanguage(), value: "%ds", comment: "Dive duration under a minute: seconds, e.g. 45s"), s)
        }
    }

    /// Durée compacte pour les vignettes et listes — ex: "1h 36m" ou "0h 42m"
    var shortFormattedDuration: String {
        // Avoid decoding profileData (external-storage blob) per list row.
        // The heuristic: if duration >= 3600 it was stored in seconds, otherwise minutes.
        // Seconds are omitted because duration: Int stores whole minutes only.
        // Format always includes hours to match the surface interval label (e.g. "0h 42m").
        let totalSeconds = (duration >= 3600) ? duration : (duration * 60)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        // Translatable so Dutch gets "u" (uur); same letters as displaySurfaceInterval.
        return String(format: NSLocalizedString("%dh %02dm", bundle: .forAppLanguage(), value: "%dh %02dm", comment: "Compact dive duration: hours and zero-padded minutes, e.g. 0h 42m"), h, m)
    }

    /// Consommation d'air totale en litres
    var totalAirConsumption: Double {
        var totalLiters = 0.0
        for tank in tanks {
            guard let sp = tank.startPressure,
                  let ep = tank.endPressure,
                  let volume = tank.volume,
                  volume > 0, sp > ep else { continue }
            let startBar     = PressureUnit.bar.convert(sp, from: storedPressureUnit)
            let endBar       = PressureUnit.bar.convert(ep, from: storedPressureUnit)
            let consumedBar  = startBar - endBar
            let volumeLiters = waterVolumeLiters(rawVolume: volume, workingPressureRaw: tank.workingPressure)
            totalLiters += consumedBar * volumeLiters * tank.cylinderCount
        }
        return totalLiters
    }

    // Returns a map of dive ID → new surfaceInterval string so callers can patch
    // DiveStore's summary caches directly, bypassing the main-context merge delay.
    @discardableResult
    static func recalculateSurfaceIntervals(in context: ModelContext, diverName diverFilter: String? = nil) -> [UUID: String] {
        let allDives = (try? context.fetch(FetchDescriptor<Dive>())) ?? []
        let grouped = Dictionary(grouping: allDives) { $0.diverName }
        var result: [UUID: String] = [:]
        for (diver, diverDives) in grouped {
            if let diverFilter, diver != diverFilter { continue }
            if diverFilter == nil, diver.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let sorted = diverDives.sorted { $0.timestamp < $1.timestamp }
            for (index, dive) in sorted.enumerated() {
                if index == 0 {
                    dive.surfaceInterval = "0h 00m"
                    dive.isRepetitiveDive = false
                    result[dive.id] = "0h 00m"
                } else {
                    let prev = sorted[index - 1]
                    // Previous dive's end: its computer/file time, else its minutes (as before).
                    let prevEnd = prev.timestamp.addingTimeInterval(TimeInterval(prev.consistentDurationSeconds ?? prev.duration * 60))
                    let gap = dive.timestamp.timeIntervalSince(prevEnd)
                    guard gap > 0 else {
                        dive.surfaceInterval = "0h 00m"
                        dive.isRepetitiveDive = true
                        result[dive.id] = "0h 00m"
                        continue
                    }
                    let totalMinutes = Int(gap / 60)
                    let days = totalMinutes / (24 * 60)
                    let hours = (totalMinutes % (24 * 60)) / 60
                    let minutes = totalMinutes % 60
                    let si: String
                    if days > 0 {
                        si = String(format: "%dd %dh %02dm", days, hours, minutes)
                    } else {
                        si = String(format: "%dh %02dm", hours, minutes)
                    }
                    dive.surfaceInterval = si
                    dive.isRepetitiveDive = totalMinutes < 1440
                    result[dive.id] = si
                }
            }
        }
        try? context.save()
        return result
    }

    // MARK: - Renumber Dives

    // Returns a map of dive ID → new diveNumber so callers can patch DiveStore's
    // summary caches directly, bypassing the main-context merge delay.
    @discardableResult
    static func renumberDives(in context: ModelContext, diverName diverFilter: String? = nil) -> [UUID: Int] {
        let allDives = (try? context.fetch(FetchDescriptor<Dive>())) ?? []
        let grouped = Dictionary(grouping: allDives) { $0.diverName }
        var result: [UUID: Int] = [:]
        for (diver, diverDives) in grouped {
            if let diverFilter, diver != diverFilter { continue }
            if diverFilter == nil, diver.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let sorted = diverDives.sorted { $0.timestamp < $1.timestamp }
            for (index, dive) in sorted.enumerated() {
                dive.diveNumber = index + 1
                result[dive.id] = index + 1
            }
        }
        try? context.save()
        return result
    }
}
