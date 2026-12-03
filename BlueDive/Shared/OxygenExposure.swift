import Foundation
import SwiftData

// MARK: - Oxygen exposure (CNS and pulmonary O₂ toxicity)

/// Oxygen exposure of recorded dives, calculated from the profile's ppO₂ (`buildPPO2Map`, the
/// PPO₂ the chart plots) with the NOAA Diving Manual's limits:
/// - CNS: the NOAA oxygen exposure limits (single exposure and 24-hour columns), as the
///   percentage of the limit used, the ppO₂ changing linearly between samples. Above the table
///   (1.6 bar), Shearwater's published rule (`NOAAOxygenLimits.limit(at:column:)`). The CNS left
///   from earlier dives at a dive's start uses the dive computers' 90-minute surface half-time
///   (`MultiDayOxygenExposure.cnsAtStart`), a convention rather than a NOAA limit.
/// - Pulmonary: oxygen tolerance units (OTU, Lambertsen's UPTD), with NOAA's REPEX allowances for
///   one day and for several days in a row (Hamilton, 1988).
/// Nothing here is stored: the values are calculated each time they are shown or exported.

/// Longest stretch between two samples, in minutes, that is calculated. No dive computer samples
/// this slowly, so a longer gap is a stretch without data. It is left out when it counts nothing
/// or is spent at the surface (the surface interval inside a merged dive's profile: drawing the
/// ppO₂ across it would count exposure that never happened); any other long gap (at depth, e.g. a
/// sparse planned profile) makes the exposure unknown rather than understated.
nonisolated let oxygenExposureMaximumSampleGap = 10.0

/// Depth, in metres, at or above which a sample counts as at the surface for the gap rule. Dive
/// computers sample every few seconds, so a stretch of more than 10 minutes with both ends this
/// shallow can only be a surface interval (a merged dive's). 3 m, not the surface itself: a merged
/// dive is joined at the earlier dive's last sample and the later dive's first logged one, which
/// many computers record only once below about 1–2 m.
nonisolated let oxygenExposureSurfaceDepth = 3.0

/// No oxygen exposure counts at or below this ppO₂, in bar (CNS and OTU alike).
nonisolated let oxygenExposureThreshold = 0.5

// MARK: NOAA CNS limits

/// The CNS colour bands, in %: below `moderate` green ("Low"), to `high` yellow, to `critical`
/// orange, from `critical` red. BlueDive's bands (NOAA's only limit is 100 %), shared by the gauges,
/// the PDF and the card's notes so they cannot disagree.
nonisolated enum CNSBands {
    static let moderate = 50.0
    static let high = 75.0
    static let critical = 100.0

    /// `cns` as shown (one decimal), which the bands classify, so a value and its colour agree. The
    /// values as shown are rounded half to even, as `localizedString` rounds them (`NumberFormatter`'s
    /// default), here and wherever a status or a part is taken from a shown value.
    static func shown(_ cns: Double) -> Double { (cns * 10).rounded(.toNearestOrEven) / 10 }
}

nonisolated enum NOAAOxygenLimits {
    /// The NOAA oxygen exposure limits: ppO₂ in bar, the single-exposure and 24-hour limits in
    /// minutes (NOAA Diving Manual, 0.6–1.6 bar). The 0.5 bar row is E. C. Baker's extension of
    /// the table down to the threshold (*Oxygen Toxicity Calculations*); between rows the limit is
    /// interpolated linearly, as in Baker's method (whose straight segments give the NOAA values at
    /// the 0.1 bar rows; at 1.55 bar NOAA's 83 min is kept rather than his 82.5).
    /// The NOAA limits are given in atm and are applied here to ppO₂ in bar, as dive computers do:
    /// 1 bar is 0.987 atm, so this counts more exposure (on the safe side): about 2–5 % more CNS up
    /// to 1.5 bar, up to 35 % more at 1.6 bar, where the limit falls steeply (OTU: about 2–4 % more
    /// from 0.7 bar, and more close to 0.5 bar, where the dose itself is tiny).
    static let table: [(ppo2: Double, single: Double, daily: Double)] = [
        (0.50, 900, 900),
        (0.60, 720, 720),
        (0.70, 570, 570),
        (0.80, 450, 450),
        (0.90, 360, 360),
        (1.00, 300, 300),
        (1.10, 240, 270),
        (1.20, 210, 240),
        (1.25, 195, 225),
        (1.30, 180, 210),
        (1.35, 165, 195),
        (1.40, 150, 180),
        (1.45, 135, 180),
        (1.50, 120, 180),
        (1.55, 83, 165),
        (1.60, 45, 150),
    ]

    /// NOAA's highest ppO₂, in bar: the table ends here (the exposure above it is marked, see
    /// `OxygenExposure.minutesAboveTable`).
    static let maximumPPO2 = 1.6

    /// Above the table, Shearwater's published CNS clock rule ("Shearwater and the CNS Oxygen
    /// Clock": "above this we extrapolate the rates… the data point for a PPO2 of 1.65 is not
    /// given in the NOAA manual, but instead has been extrapolated out"; above 1.65, 1 % every
    /// 4 s, i.e. 100 % in 400 s). Up to 1.65 bar Baker's 1.5 to 1.6 bar line of each column (the
    /// table's 1.5 and 1.6 bar rows) is extended: 45 → 7.5 min (single exposure; Shearwater's chart
    /// reads 7.5 min at 1.65 bar), 150 → 135 min (24 hours). NOAA gives no
    /// ordinary limit above 1.6 bar; Shearwater's rule is for the single-exposure clock, and its
    /// use for the 24-hour column is BlueDive's choice (shown in the card's notes).
    static let shearwaterThreshold = 1.65
    static let shearwaterLimitMinutes = 400.0 / 60.0

    /// The limit at `ppo2` between 1.6 and 1.65 bar: the 1.5 to 1.6 bar segment extended.
    private static func extrapolatedLimit(at ppo2: Double, column: Column) -> Double {
        let lastRow = table[table.count - 1]
        let rowBelow = table.first { abs($0.ppo2 - 1.5) < 1e-9 } ?? table[table.count - 2]
        let l1 = column == .singleExposure ? rowBelow.single : rowBelow.daily
        let l2 = column == .singleExposure ? lastRow.single : lastRow.daily
        return l2 + (l2 - l1) / (lastRow.ppo2 - rowBelow.ppo2) * (ppo2 - lastRow.ppo2)
    }

    enum Column: Sendable {
        case singleExposure
        case twentyFourHours
    }

    /// The limit, in minutes, at `ppo2` (above the threshold).
    static func limit(at ppo2: Double, column: Column) -> Double {
        if ppo2 > shearwaterThreshold { return shearwaterLimitMinutes }
        if ppo2 > maximumPPO2 { return extrapolatedLimit(at: ppo2, column: column) }
        let rows = table
        let p = min(ppo2, maximumPPO2)
        var index = 0
        while index < rows.count - 2 && p > rows[index + 1].ppo2 { index += 1 }
        let a = rows[index], b = rows[index + 1]
        let la = column == .singleExposure ? a.single : a.daily
        let lb = column == .singleExposure ? b.single : b.daily
        return la + (lb - la) * (p - a.ppo2) / (b.ppo2 - a.ppo2)
    }

    /// ∫ dp / limit(p) from `low` to `high` (low ≤ high, both at or above the threshold), exact for
    /// the piecewise-linear limit: split at the table's rows and at 1.65 bar, each linear piece
    /// integrates to a logarithm; above 1.65 bar the limit is constant.
    static func inverseLimitIntegral(from low: Double, to high: Double, column: Column) -> Double {
        var total = 0.0
        var p = low
        if high > shearwaterThreshold {
            total += (high - max(low, shearwaterThreshold)) / shearwaterLimitMinutes
        }
        let top = min(high, shearwaterThreshold)
        let breakpoints = table.map(\.ppo2) + [shearwaterThreshold]
        while p < top {
            let next = min(top, breakpoints.first(where: { $0 > p + 1e-12 }) ?? top)
            let l1 = limit(at: p, column: column), l2 = limit(at: next, column: column)
            let slope = (l2 - l1) / (next - p)
            total += abs(slope) < 1e-12 ? (next - p) / l1 : (log(l2) - log(l1)) / slope
            p = next
        }
        return total
    }
}

/// CNS for sample times (minutes) and the ppO₂ (bar) at each sample, as a percentage of the NOAA
/// limits in `column`: Σ time ÷ limit, the ppO₂ linear between samples. Only the time above the
/// threshold counts; a stretch longer than `oxygenExposureMaximumSampleGap` is left out when its
/// ppO₂ stays at or below the threshold or both ends are at the surface (`atSurface`), and makes
/// the result nil otherwise. Across a surface interval the single-exposure CNS built up so far
/// halves every `MultiDayOxygenExposure.cnsSurfaceHalfTimeMinutes`; the 24-hour column does not fade. Nil also when the arrays differ in length, hold fewer than two
/// samples, or a value is not finite.
nonisolated func noaaCNSPercentage(times: [Double], ppo2: [Double], atSurface: [Bool]? = nil,
                                   column: NOAAOxygenLimits.Column) -> Double? {
    guard validExposureInput(times: times, ppo2: ppo2, atSurface: atSurface) else { return nil }
    var total = 0.0
    let known = forEachExposedStretch(times: times, ppo2: ppo2, atSurface: atSurface, onSurfaceGap: { minutes in
        // The single-exposure CNS fades at the surface (`cnsSurfaceHalfTimeMinutes`), as between
        // two separate dives, so a merged dive ends with the same CNS as the two dives would; the
        // 24-hour column counts every exposure of the day whole.
        if column == .singleExposure {
            total *= pow(0.5, minutes / MultiDayOxygenExposure.cnsSurfaceHalfTimeMinutes)
        }
    }) { t, p1, p2 in
        if abs(p2 - p1) < 1e-9 {
            total += t / NOAAOxygenLimits.limit(at: p1, column: column)
        } else {
            let integral = NOAAOxygenLimits.inverseLimitIntegral(from: min(p1, p2), to: max(p1, p2), column: column)
            total += t / abs(p2 - p1) * integral
        }
    }
    return known ? total * 100 : nil
}

/// How much of the CNS carried into a dive is left at its end: 1, except across the surface
/// intervals inside a merged dive, where it halves every `cnsSurfaceHalfTimeMinutes` as the dive's
/// own CNS does in `noaaCNSPercentage`. Only meaningful for a dive whose CNS could be calculated.
nonisolated func cnsSurfaceFade(times: [Double], ppo2: [Double], atSurface: [Bool]?) -> Double {
    guard validExposureInput(times: times, ppo2: ppo2, atSurface: atSurface) else { return 1 }
    var fade = 1.0
    _ = forEachExposedStretch(times: times, ppo2: ppo2, atSurface: atSurface, onSurfaceGap: { minutes in
        fade *= pow(0.5, minutes / MultiDayOxygenExposure.cnsSurfaceHalfTimeMinutes)
    }) { _, _, _ in }
    return fade
}

// MARK: OTU

/// OTU for sample times (minutes) and the ppO₂ (bar) at each sample, the ppO₂ changing linearly
/// between samples. Lambertsen's dose `t × ((ppO₂ − 0.5) / 0.5)^(5/6)` for a constant ppO₂, and
/// E. C. Baker's exact integral (*Oxygen Toxicity Calculations*) for a linear change; only the
/// time above 0.5 bar counts. A stretch longer than `oxygenExposureMaximumSampleGap` is treated as
/// in `noaaCNSPercentage`. Nil when the arrays differ in length, hold fewer than two samples, or a
/// value is not finite.
nonisolated func oxygenToleranceUnits(times: [Double], ppo2: [Double], atSurface: [Bool]? = nil) -> Double? {
    guard validExposureInput(times: times, ppo2: ppo2, atSurface: atSurface) else { return nil }
    let threshold = oxygenExposureThreshold
    var total = 0.0
    let known = forEachExposedStretch(times: times, ppo2: ppo2, atSurface: atSurface, onSurfaceGap: nil) { t, p1, p2 in
        if abs(p2 - p1) < 1e-9 {
            total += t * pow((p1 - threshold) / threshold, 5.0 / 6.0)
        } else {
            let upper = pow((p2 - threshold) / threshold, 11.0 / 6.0)
            let lower = pow((p1 - threshold) / threshold, 11.0 / 6.0)
            total += 3.0 / 11.0 * t / (p2 - p1) * (upper - lower)
        }
    }
    return known ? total : nil
}

/// NOAA's REPEX OTU allowances (Hamilton, 1988; NOAA Diving Manual): the daily allowance falls
/// with the number of days in a row the diver is exposed, and the series' total is that daily
/// allowance times the days.
nonisolated enum REPEX {
    /// Daily allowance for 1 to 10 days in a row; 300 OTU a day from 11 days.
    static let dailyAllowances: [Double] = [850, 700, 620, 525, 460, 420, 380, 350, 330, 310]
    static let longSeriesDailyAllowance = 300.0

    /// The single-day limit (one day of exposure).
    static var singleDayLimit: Double { dailyAllowances[0] }

    static func dailyAllowance(days: Int) -> Double {
        let days = max(1, days)
        return days <= dailyAllowances.count ? dailyAllowances[days - 1] : longSeriesDailyAllowance
    }

    static func totalAllowance(days: Int) -> Double {
        dailyAllowance(days: days) * Double(max(1, days))
    }
}

// MARK: Shared stretch iteration

nonisolated private func validExposureInput(times: [Double], ppo2: [Double], atSurface: [Bool]?) -> Bool {
    times.count == ppo2.count && times.count >= 2 && (atSurface.map { $0.count == times.count } ?? true)
        && !times.contains(where: { !$0.isFinite }) && !ppo2.contains(where: { !$0.isFinite })
}

/// Calls `body` with each stretch's time above the threshold and its ppO₂ at both ends (the end
/// below the threshold moved to the threshold, the ppO₂ being linear in time). A stretch longer
/// than `oxygenExposureMaximumSampleGap` with both ends at the surface is a surface interval: it
/// counts nothing and is passed to `onSurfaceGap` (its minutes). Returns false when such a long
/// stretch has a ppO₂ above the threshold and is not at the surface at both ends: the exposure is
/// then unknown.
nonisolated private func forEachExposedStretch(times: [Double], ppo2: [Double], atSurface: [Bool]?,
                                               onSurfaceGap: ((_ minutes: Double) -> Void)?,
                                               _ body: (_ minutes: Double, _ p1: Double, _ p2: Double) -> Void) -> Bool {
    let threshold = oxygenExposureThreshold
    for i in 1..<times.count {
        let duration = times[i] - times[i - 1]
        var p1 = ppo2[i - 1], p2 = ppo2[i]
        guard duration > 0 else { continue }
        if duration > oxygenExposureMaximumSampleGap {
            // Checked before the ppO₂: a surface interval on air counts nothing but still fades.
            if atSurface?[i - 1] == true && atSurface?[i] == true {
                onSurfaceGap?(duration)
                continue
            }
            if max(p1, p2) <= threshold { continue }
            return false
        }
        guard max(p1, p2) > threshold else { continue }
        var t = duration
        if min(p1, p2) < threshold {
            t = duration * (max(p1, p2) - threshold) / abs(p2 - p1)
            if p1 < threshold { p1 = threshold } else { p2 = threshold }
        }
        body(t, p1, p2)
    }
    return true
}

/// Minutes above NOAA's 1.6 bar (stretches counted as for the exposure).
nonisolated private func minutesAboveNOAATable(times: [Double], ppo2: [Double]) -> Double {
    guard validExposureInput(times: times, ppo2: ppo2, atSurface: nil) else { return 0 }
    let top = NOAAOxygenLimits.maximumPPO2
    var total = 0.0
    for i in 1..<times.count {
        let duration = times[i] - times[i - 1]
        guard duration > 0, duration <= oxygenExposureMaximumSampleGap else { continue }
        let p1 = ppo2[i - 1], p2 = ppo2[i]
        guard max(p1, p2) > top else { continue }
        total += min(p1, p2) >= top ? duration : duration * (max(p1, p2) - top) / abs(p2 - p1)
    }
    return total
}

// MARK: - One dive

/// One dive's oxygen exposure, calculated from its profile. The values are nil when any sample has
/// no ppO₂ (a CCR stretch without a reported ppO₂, a dive without tanks) or the profile has fewer
/// than two samples: a sum that skipped those stretches would understate the exposure.
nonisolated struct OxygenExposure: Sendable, Equatable {
    let diveID: UUID
    let start: Date
    /// The start plus the recorded profile's length (else the stored dive time).
    let end: Date
    let otu: Double?
    /// Percentage of NOAA's single-exposure limits.
    let cnsSingleExposure: Double?
    /// Percentage of NOAA's 24-hour limits.
    let cns24Hours: Double?
    /// Minutes spent above NOAA's 1.6 bar (the CNS of those minutes uses Shearwater's rule, see
    /// `NOAAOxygenLimits`); 0 when the dive stayed within the table.
    let minutesAboveTable: Double
    /// The share of the CNS carried into the dive left at its end (`cnsSurfaceFade`): below 1 only
    /// for a merged dive with a surface interval inside it.
    var cnsSurfaceFade: Double = 1
    /// `Dive.calendarDate` of the start: the calendar day the OTU totals count the dive in, the
    /// dive computer's clock day (nil means `start`, a dive without a clock offset).
    var calendarDate: Date? = nil

    var isCalculable: Bool { otu != nil }

    /// The start's calendar day in `calendar` (the day of the dive computer's clock time).
    func day(in calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendarDate ?? start)
    }
}

/// `dive`'s oxygen exposure. Decodes the dive's profile; called on the main actor for the dive
/// shown and off it by `OxygenExposureReader`.
nonisolated func oxygenExposure(for dive: Dive) -> OxygenExposure {
    let samples = dive.profileSamples
    let start = dive.timestamp
    // The profile's length (its last sample), else the stored dive time.
    let end = start.addingTimeInterval(Double(max(0, dive.profileDurationSeconds)))
    let calendarDate = WallClock.calendarDate(of: start, offsetSeconds: dive.importUTCOffsetSeconds)
    let unknown = OxygenExposure(diveID: dive.id, start: start, end: end, otu: nil,
                                 cnsSingleExposure: nil, cns24Hours: nil, minutesAboveTable: 0,
                                 calendarDate: calendarDate)
    // `buildPPO2Map` assumes the first tank when a multi-tank dive records no gas in use, which
    // is the chart's convention; for the exposure that would be a guess (an O₂ deco tank listed
    // first would be breathed at depth), so such a dive has no value when its tanks hold
    // different O₂ fractions and a sample's ppO₂ would have to come from the gas.
    if gasInUseIsUnknown(samples: samples, tanks: dive.tanks) { return unknown }
    let map = buildPPO2Map(for: dive)
    var ppo2: [Double] = []
    ppo2.reserveCapacity(samples.count)
    for sample in samples {
        guard let value = map[sample.id] else { return unknown }
        ppo2.append(value)
    }
    let times = samples.map(\.time)
    // At the surface for the gap rule (`oxygenExposureMaximumSampleGap`), in the dive's depth unit.
    let depthToMetres = PPO2Setup(dive: dive).depthToMetres
    let atSurface = samples.map { $0.depth * depthToMetres <= oxygenExposureSurfaceDepth }
    let otu = oxygenToleranceUnits(times: times, ppo2: ppo2, atSurface: atSurface)
    let single = noaaCNSPercentage(times: times, ppo2: ppo2, atSurface: atSurface, column: .singleExposure)
    let daily = noaaCNSPercentage(times: times, ppo2: ppo2, atSurface: atSurface, column: .twentyFourHours)
    // Reported only for a dive that could be calculated, so the note about it never stands
    // beside "—" values.
    let minutesAbove = single == nil ? 0 : minutesAboveNOAATable(times: times, ppo2: ppo2)
    return OxygenExposure(diveID: dive.id, start: start, end: end, otu: otu,
                          cnsSingleExposure: single, cns24Hours: daily,
                          minutesAboveTable: minutesAbove,
                          cnsSurfaceFade: cnsSurfaceFade(times: times, ppo2: ppo2, atSurface: atSurface),
                          calendarDate: calendarDate)
}

/// True when a sample's ppO₂ would come from the gas mix (no reported ppO₂, no O₂ cell, no
/// setpoint) of a dive whose tanks hold different O₂ fractions and whose samples never record the
/// gas in use.
nonisolated func gasInUseIsUnknown(samples: [DiveProfilePoint], tanks: [TankData]) -> Bool {
    guard tanks.count > 1, Set(tanks.map(\.o2)).count > 1,
          !samples.contains(where: { $0.currentGas != nil }) else { return false }
    return samples.contains { sample in
        sample.ppo2 == nil && (sample.sensorPPO2?.isEmpty ?? true) && sample.setpoint == nil
    }
}

/// Everything `oxygenExposure(for:)` reads of a dive, to tell when it must be calculated again.
/// The samples are identified as the chart's caches identify them (`ProfileCacheID`): every
/// profile replacement (merge, re-download, Tank Tools, iCloud update) builds samples with new ids.
struct OxygenExposureInputs: Equatable {
    let diveID: UUID
    let start: Date
    /// The clock offset, which decides the calendar day the OTU totals count the dive in.
    let importUTCOffsetSeconds: Int?
    let durationSeconds: Int
    let sampleCount: Int
    let firstSampleID: UUID?
    let lastSampleID: UUID?
    let gasMixes: [Double]
    let surfacePressure: Double?
    let siteAltitude: Double?
    let siteWaterType: String?
    let importDistanceUnit: String

    init(dive: Dive) {
        let samples = dive.profileSamples
        diveID = dive.id
        start = dive.timestamp
        importUTCOffsetSeconds = dive.importUTCOffsetSeconds
        durationSeconds = dive.resolvedDurationSeconds
        sampleCount = samples.count
        firstSampleID = samples.first?.id
        lastSampleID = samples.last?.id
        gasMixes = dive.tanks.flatMap { [$0.o2, $0.he] }
        surfacePressure = dive.surfacePressure
        siteAltitude = dive.siteAltitude
        siteWaterType = dive.siteWaterType
        importDistanceUnit = dive.importDistanceUnit
    }
}

// MARK: - Several dives

/// The exposure of the diver's dives around one dive, as NOAA counts it:
/// - CNS over 24 hours: the dives that ended in the 24 hours before this dive ended (this dive
///   included), each counted whole, against NOAA's 24-hour limits.
/// - OTU for the day: the dives that started on this dive's calendar day, up to this one,
///   against NOAA's single-day limit (850 OTU). REPEX's daily figures for a longer series are the
///   average a day may take, so the series is judged on its total, not day by day.
/// - OTU for the days in a row: the calendar days with a dive, ending on this dive's day (a day
///   without a dive ends the series), at most `maximumSeriesDays`, against the REPEX total.
/// - CNS at the start of the dive: what is left of the earlier dives' CNS (single-exposure
///   limits) that ended in the 24 hours before this dive started, halved every 90 minutes at the
///   surface, as dive computers count it (a convention, not a NOAA limit).
/// An earlier dive that overlaps the next one counted is the same dive recorded by another
/// computer: only one copy counts (the one that can be calculated), as in the tissue model's
/// carry-over (`BuhlmannZHL16C.residual`). A value is nil when one of the dives it counts cannot be
/// calculated (no ppO₂ data).
nonisolated struct MultiDayOxygenExposure: Sendable, Equatable {
    /// The series is counted over at most this many days (REPEX gives 300 OTU a day from day 11).
    static let maximumSeriesDays = 30

    /// Surface half-time of the CNS left from earlier dives, in minutes.
    static let cnsSurfaceHalfTimeMinutes = 90.0
    /// Earlier dives that ended longer ago than this before the dive's start leave no CNS.
    static let cnsCarryOverWindow: TimeInterval = 24 * 3600

    let cns24Hours: Double?
    /// CNS left from earlier dives at this dive's start, in % of the single-exposure limits.
    let cnsAtStart: Double?
    /// What is left of `cnsAtStart` at the end of this dive: the same value, except for a merged
    /// dive, where it fades over the surface intervals inside it (`OxygenExposure.cnsSurfaceFade`).
    let cnsCarriedAtEnd: Double?
    /// CNS at the end of this dive: `cnsCarriedAtEnd` plus this dive's own (single-exposure
    /// limits), as dive computers show it. Nil when either cannot be calculated.
    let cnsAtEnd: Double?
    let otuDay: Double?
    let otuSeries: Double?
    /// Calendar days in a row with a dive, this dive's day included.
    let seriesDays: Int
    /// True when the day before the counted `maximumSeriesDays` also has a dive (the series is
    /// longer than what is counted).
    let seriesIsCapped: Bool
    /// True when a dive counted in the 24 hours went above NOAA's 1.6 bar.
    let exceedsTable: Bool

    var seriesAllowance: Double { REPEX.totalAllowance(days: seriesDays) }

    /// True when this dive's day is the only day of diving (no dive the day before).
    var isSingleDay: Bool { seriesDays == 1 }

    /// The OTU NOAA's limit applies to, and that limit: the day's total against the single-day
    /// limit (850 OTU) for one day of diving; the series' total against the REPEX total for its
    /// days when the diver dived on the days before. Only one of the two limits is ever shown.
    var otuAgainstLimit: Double? { isSingleDay ? otuDay : otuSeries }
    var otuLimit: Double { isSingleDay ? REPEX.singleDayLimit : seriesAllowance }

    /// REPEX's average daily dose for the days in a row (850 OTU for one day). NOAA gives it as an
    /// average over the series: a day may be above it when the other days are lower, so it is a
    /// pace, not a limit (`otuDayStatus`).
    var dailyAverage: Double { REPEX.dailyAllowance(days: seriesDays) }

    /// The OTU against the limit that applies (`otuAgainstLimit` against `otuLimit`).
    enum OTUStatus: Sendable, Equatable {
        case withinLimit
        case overLimit
    }

    /// Within or over the limit that applies: the series total on several days in a row, the
    /// day's total on one day of diving. Nil when the value cannot be calculated.
    var otuStatus: OTUStatus? {
        // On the whole OTU shown, so "850 / 850" never reads "Over limit".
        guard let total = otuAgainstLimit?.rounded(.toNearestOrEven) else { return nil }
        return total > otuLimit ? .overLimit : .withinLimit
    }

    /// The day's OTU against the daily figures.
    enum OTUDayStatus: Sendable, Equatable {
        /// At or below the daily average (the single-day limit on one day of diving).
        case withinAverage
        /// Above the daily average of several days in a row, within the single-day limit: the
        /// series total is being used up faster than the days in a row allow on average.
        case aboveAverage
        /// Above NOAA's single-day limit (850 OTU).
        case overSingleDayLimit
    }

    /// The day's status: over the single-day limit above 850 OTU, else above the average when the
    /// day is above REPEX's average for the days in a row (850 on one day of diving, the same
    /// limit). Nil when the day's OTU cannot be calculated.
    var otuDayStatus: OTUDayStatus? {
        guard let day = otuDay?.rounded(.toNearestOrEven) else { return nil }
        if day > REPEX.singleDayLimit { return .overSingleDayLimit }
        if day > dailyAverage { return .aboveAverage }
        return .withinAverage
    }

    /// REPEX's average daily dose if the diver dives tomorrow too (one more day in a row): the pace
    /// the day's row compares against tomorrow (`otuDayStatus`), next to `otuAllowanceTomorrow`, the
    /// most the series total allows.
    var otuAverageTomorrow: Double { REPEX.dailyAllowance(days: seriesDays + 1) }

    /// The most OTU a dive tomorrow could add after the dives counted so far (up to this one):
    /// the REPEX total for one more day in a row minus the series' OTU, at most the single-day
    /// limit, never below 0. Nil when the series' OTU cannot be calculated. From the series' OTU as
    /// shown (whole OTU), so the allowance is the shown limit minus the shown total.
    var otuAllowanceTomorrow: Double? {
        guard let used = otuSeries?.rounded(.toNearestOrEven) else { return nil }
        let allowance = REPEX.totalAllowance(days: seriesDays + 1) - used
        return min(REPEX.singleDayLimit, max(0, allowance))
    }

    /// `current` with the same diver's `earlier` dives (any superset of the dives that count).
    init(current: OxygenExposure, earlier: [OxygenExposure], calendar: Calendar) {
        let before = Self.withoutOverlappingCopies(
            earlier.filter { $0.diveID != current.diveID && $0.start <= current.start },
            before: current.start)
        let all = before + [current]

        let windowStart = current.end.addingTimeInterval(-24 * 3600)
        let within24Hours = all.filter { $0.end > windowStart }
        cns24Hours = Self.sum(within24Hours.map(\.cns24Hours))
        exceedsTable = within24Hours.contains { $0.minutesAboveTable > 0 }

        let carried = Self.carriedCNS(from: before, until: current.start)
        cnsAtStart = carried
        cnsCarriedAtEnd = carried.map { $0 * current.cnsSurfaceFade }
        cnsAtEnd = cnsCarriedAtEnd.flatMap { left in current.cnsSingleExposure.map { left + $0 } }

        // Calendar days are the dive computer's clock days (`day(in:)`), so the totals do not
        // change with the time zone the logbook is viewed in.
        let today = current.day(in: calendar)
        otuDay = Self.sum(all.filter { $0.day(in: calendar) == today }.map(\.otu))

        let diveDays = Set(all.map { $0.day(in: calendar) })
        let days = Self.seriesDays(endingOn: today, diveDays: diveDays, calendar: calendar)
        seriesDays = days.count
        seriesIsCapped = days.count >= Self.maximumSeriesDays
            && Self.dayBefore(days.last, hasADiveIn: diveDays, calendar: calendar)
        let seriesDaySet = Set(days)
        otuSeries = Self.sum(all.filter { seriesDaySet.contains($0.day(in: calendar)) }.map(\.otu))
    }

    private static func dayBefore(_ day: Date?, hasADiveIn diveDays: Set<Date>, calendar: Calendar) -> Bool {
        guard let day, let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return false }
        return diveDays.contains(calendar.startOfDay(for: previous))
    }

    /// The days in a row with a dive ending on `today` (included), newest first.
    static func seriesDays(endingOn today: Date, diveDays: Set<Date>, calendar: Calendar) -> [Date] {
        var days = [today]
        var day = today
        while days.count < maximumSeriesDays,
              let previous = calendar.date(byAdding: .day, value: -1, to: day),
              diveDays.contains(calendar.startOfDay(for: previous)) {
            day = calendar.startOfDay(for: previous)
            days.append(day)
        }
        return days
    }

    /// `dives` (started before `start`, any order) without the copies of one dive: walking back
    /// from `start`, a dive that ends after the start of the next one kept is the same dive
    /// recorded by another computer, and is skipped, unless it can be calculated and the kept copy
    /// cannot. Oldest first.
    static func withoutOverlappingCopies(_ dives: [OxygenExposure], before start: Date) -> [OxygenExposure] {
        var kept: [OxygenExposure] = []
        var nextStart = start
        for dive in dives.sorted(by: { $0.start > $1.start }) {
            if dive.end > nextStart {
                if let last = kept.last, !last.isCalculable, dive.isCalculable {
                    kept[kept.count - 1] = dive
                    nextStart = dive.start
                }
                continue
            }
            kept.append(dive)
            nextStart = dive.start
        }
        return kept.reversed()
    }

    /// The CNS (single-exposure limits) left at `start` from `dives` (oldest first, no overlapping
    /// copies) that ended within `cnsCarryOverWindow` before it: each dive adds its CNS, and the
    /// total halves every `cnsSurfaceHalfTimeMinutes` between dives. Nil when one of them cannot
    /// be calculated.
    static func carriedCNS(from dives: [OxygenExposure], until start: Date) -> Double? {
        let windowStart = start.addingTimeInterval(-cnsCarryOverWindow)
        var cns = 0.0
        var lastEnd: Date?
        for dive in dives where dive.end > windowStart && dive.end <= start {
            guard let dose = dive.cnsSingleExposure else { return nil }
            if let lastEnd { cns *= decay(from: lastEnd, to: dive.start) }
            // A merged dive's own surface intervals fade what was carried into it.
            cns = cns * dive.cnsSurfaceFade + dose
            lastEnd = dive.end
        }
        if let lastEnd { cns *= decay(from: lastEnd, to: start) }
        return cns
    }

    private static func decay(from end: Date, to start: Date) -> Double {
        let minutes = max(0, start.timeIntervalSince(end)) / 60
        return pow(0.5, minutes / cnsSurfaceHalfTimeMinutes)
    }

    private static func sum(_ values: [Double?]) -> Double? {
        var total = 0.0
        for value in values {
            guard let value else { return nil }
            total += value
        }
        return total
    }

    /// How far before a dive's start an earlier dive may start and still end within the 24-hour
    /// CNS window: 24 hours plus 12 hours for the earlier dive's own length.
    static let twentyFourHourReach: TimeInterval = 36 * 3600

    /// The dives among `others` (the same diver's, as identifiers and starts) that may count for
    /// a dive starting at `start`: those that started before it on the days in a row ending on its
    /// day (plus one dive of the day before a full series). Reads no profile.
    static func candidateIDs(diveID: UUID, start: Date, others: [(id: UUID, timestamp: Date)],
                             calendar: Calendar) -> [UUID] {
        candidateIDs(diveID: diveID, start: start, startCalendarDate: start,
                     others: others.map { (id: $0.id, timestamp: $0.timestamp, calendarDate: $0.timestamp) },
                     calendar: calendar)
    }

    /// The same, with each dive's calendar day taken from its `calendarDate` (the dive
    /// computer's clock day, as `init(current:earlier:calendar:)` counts the days).
    static func candidateIDs(diveID: UUID, start: Date, startCalendarDate: Date,
                             others: [(id: UUID, timestamp: Date, calendarDate: Date)],
                             calendar: Calendar) -> [UUID] {
        // A day either side of the series for the clock days of dives in other zones.
        let earliest = start.addingTimeInterval(-Double(maximumSeriesDays + 2) * 86400)
        let before = others.filter { $0.id != diveID && $0.timestamp <= start && $0.timestamp >= earliest }
        let diveDays = Set(before.map { calendar.startOfDay(for: $0.calendarDate) })
        let series = seriesDays(endingOn: calendar.startOfDay(for: startCalendarDate), diveDays: diveDays, calendar: calendar)
        let days = Set(series)
        let sorted = before.sorted { $0.timestamp > $1.timestamp }
        // The series days, plus any dive that started within `twentyFourHourReach` before this one:
        // a night dive ending after midnight can count in the 24-hour CNS even when the day it
        // started has no other dive (and so is not in the series).
        let reachStart = start.addingTimeInterval(-twentyFourHourReach)
        var ids = sorted.filter {
            days.contains(calendar.startOfDay(for: $0.calendarDate)) || $0.timestamp >= reachStart
        }.map(\.id)
        // When the series fills the counted days, one dive of the day before tells whether it is
        // longer (`seriesIsCapped`); it counts in no total.
        if series.count >= maximumSeriesDays, let last = series.last,
           let previous = calendar.date(byAdding: .day, value: -1, to: last),
           let dive = sorted.first(where: { calendar.startOfDay(for: $0.calendarDate) == calendar.startOfDay(for: previous) }) {
            ids.append(dive.id)
        }
        return ids
    }
}

/// The same diver's listed dives that may count for `dive`'s multi-day exposure
/// (`MultiDayOxygenExposure.candidateIDs`). Reads only `DiveStore`'s summaries.
func oxygenExposureCandidateIDs(for dive: Dive, in store: DiveStore) -> [UUID] {
    // Trimmed like `DiveSummary.diverName`, which it is compared with.
    let diver = dive.diverName.trimmingCharacters(in: .whitespaces)
    let others = store.cachedSummaries
        .filter { $0.diverName == diver }
        .map { (id: $0.id, timestamp: $0.timestamp, calendarDate: $0.calendarDate) }
    return MultiDayOxygenExposure.candidateIDs(diveID: dive.id, start: dive.timestamp,
                                               startCalendarDate: dive.calendarDate,
                                               others: others, calendar: .current)
}

/// Reads the candidate earlier dives' exposure off the main actor, for the Deco & O₂ tab's multi-day
/// values: their profiles are decoded in a fresh `ModelContext` (author `"BlueDive.oxygenExposure"`)
/// and released with it. It reads the store (saved values): the caller calculates on the main actor
/// the dives with unsaved changes and any dive the reader left out (a failed fetch). It has a
/// single, cancellable caller (the Deco & O₂ tab's `OxygenExposureFeeder`), so it is called directly
/// rather than through `DiveStore` (CLAUDE.md, "Store-backed readers"). Whole dives are fetched:
/// the calculation reads their profile, tanks, start, dive time, altitude, water type and depth unit.
nonisolated enum OxygenExposureReader {
    static let author = "BlueDive.oxygenExposure"

    /// The dives `ids` that could be read, or nil when cancelled.
    static func read(container: ModelContainer,
                     ids: [PersistentIdentifier]) -> [PersistentIdentifier: OxygenExposure]? {
        guard !ids.isEmpty else { return [:] }
        var result: [PersistentIdentifier: OxygenExposure] = [:]
        // In batches, each in a fresh context, so a long series never holds every profile at once.
        for batch in stride(from: 0, to: ids.count, by: 50).map({ Array(ids[$0..<min($0 + 50, ids.count)]) }) {
            let read: [PersistentIdentifier: OxygenExposure]? = autoreleasepool {
                let context = ModelContext(container)
                context.author = author
                let descriptor = FetchDescriptor<Dive>(predicate: #Predicate { batch.contains($0.persistentModelID) })
                guard let dives = try? context.fetch(descriptor) else { return [:] }
                var part: [PersistentIdentifier: OxygenExposure] = [:]
                for dive in dives {
                    if Task.isCancelled { return nil }
                    part[dive.persistentModelID] = oxygenExposure(for: dive)
                }
                return part
            }
            guard let read else { return nil }
            result.merge(read) { $1 }
        }
        return result
    }
}
