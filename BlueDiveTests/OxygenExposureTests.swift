import Foundation
import Testing
@testable import BlueDive

/// NOAA CNS limits (`noaaCNSPercentage`, `NOAAOxygenLimits`), REPEX OTU allowances and the
/// multi-day exposure (`MultiDayOxygenExposure`): 24-hour CNS, OTU of the day and of the days in a row.
@MainActor
struct OxygenExposureTests {

    // MARK: NOAA table

    @Test func limitsMatchTheNOAATableAtEveryRow() {
        for row in NOAAOxygenLimits.table {
            #expect(NOAAOxygenLimits.limit(at: row.ppo2, column: .singleExposure) == row.single)
            #expect(NOAAOxygenLimits.limit(at: row.ppo2, column: .twentyFourHours) == row.daily)
        }
        // Linear between rows.
        #expect(abs(NOAAOxygenLimits.limit(at: 1.15, column: .singleExposure) - 225) < 1e-9)
    }

    @Test func aboveTheTableShearwatersRuleApplies() {
        // NOAA's 1.5 to 1.6 bar segment extended up to 1.65 bar (45 → 7.5 min, 150 → 135 min),
        // then 1 % every 4 s (100 % in 400 s).
        #expect(abs(NOAAOxygenLimits.limit(at: 1.63, column: .singleExposure) - 22.5) < 1e-9)
        #expect(abs(NOAAOxygenLimits.limit(at: 1.63, column: .twentyFourHours) - 141) < 1e-9)
        #expect(abs(NOAAOxygenLimits.limit(at: 1.65, column: .singleExposure) - 7.5) < 1e-9)
        #expect(abs(NOAAOxygenLimits.limit(at: 1.65, column: .twentyFourHours) - 135) < 1e-9)
        #expect(abs(NOAAOxygenLimits.limit(at: 1.8, column: .singleExposure) - 400.0 / 60) < 1e-9)
        #expect(abs(NOAAOxygenLimits.limit(at: 1.8, column: .twentyFourHours) - 400.0 / 60) < 1e-9)
        // 40 s at 1.7 bar: 10 %.
        let cns = noaaCNSPercentage(times: [0, 40.0 / 60], ppo2: [1.7, 1.7], column: .singleExposure)
        #expect(abs((cns ?? 0) - 10) < 1e-9)
    }

    @Test func rampAcrossShearwatersThresholdMatchesFineSteps() throws {
        // 1.5 → 1.8 bar over 2 min: exact pieces on both sides of 1.6 and 1.65 bar.
        let exact = try #require(noaaCNSPercentage(times: [0, 2], ppo2: [1.5, 1.8], column: .singleExposure))
        var approx = 0.0
        let steps = 200_000
        for i in 0..<steps {
            let t = (Double(i) + 0.5) / Double(steps) * 2
            approx += 2 / Double(steps) / NOAAOxygenLimits.limit(at: 1.5 + 0.15 * t, column: .singleExposure)
        }
        #expect(abs(exact - approx * 100) < 1e-3)
    }

    @Test func constantPPO2CNSIsTimeOverLimit() throws {
        // 30 min at 1.4 bar: 30 / 150 = 20 % of the single-exposure limit, 30 / 180 of the 24-hour one.
        let times = (0...30).map(Double.init)
        let ppo2 = times.map { _ in 1.4 }
        let single = try #require(noaaCNSPercentage(times: times, ppo2: ppo2, column: .singleExposure))
        let daily = try #require(noaaCNSPercentage(times: times, ppo2: ppo2, column: .twentyFourHours))
        #expect(abs(single - 20) < 1e-9)
        #expect(abs(daily - 100.0 * 30 / 180) < 1e-9)
    }

    @Test func linearChangeCNSMatchesFineSteps() throws {
        // 0.3 → 1.6 bar over 20 min (sampled every 5 min), across every table row.
        let times = stride(from: 0.0, through: 20, by: 5).map { $0 }
        let ppo2 = times.map { 0.3 + 1.3 * $0 / 20 }
        let exact = try #require(noaaCNSPercentage(times: times, ppo2: ppo2, column: .singleExposure))
        var approx = 0.0
        let steps = 200_000
        for i in 0..<steps {
            let t = (Double(i) + 0.5) / Double(steps) * 20
            let p = 0.3 + 1.3 * t / 20
            if p > 0.5 { approx += 20 / Double(steps) / NOAAOxygenLimits.limit(at: p, column: .singleExposure) }
        }
        #expect(abs(exact - approx * 100) < 1e-4)
    }

    @Test func cnsIgnoresHalfABarAndLongGaps() {
        #expect(noaaCNSPercentage(times: [0, 5, 10], ppo2: [0.21, 0.5, 0.4], column: .singleExposure) == 0)
        // A 60-min gap at 1.4 bar: unknown at depth, left out at the surface (a merged dive).
        #expect(noaaCNSPercentage(times: [0, 60], ppo2: [1.4, 1.4], column: .singleExposure) == nil)
        #expect(noaaCNSPercentage(times: [0, 60], ppo2: [1.4, 1.4], atSurface: [true, true],
                                  column: .singleExposure) == 0)
        // A long gap that stays at or below 0.5 bar counts nothing either way.
        #expect(noaaCNSPercentage(times: [0, 60], ppo2: [0.4, 0.5], column: .singleExposure) == 0)
    }

    @Test func minutesAboveTheTableAreReported() {
        let dive = oxygenDive(start: .now, minutes: 10, ppo2: 1.7)
        let exposure = oxygenExposure(for: dive)
        #expect(abs(exposure.minutesAboveTable - 10) < 1e-9)
        // Above 1.65 bar: 100 % every 400 s, so 10 min is 150 %.
        #expect(abs((exposure.cnsSingleExposure ?? 0) - 150) < 1e-9)
    }

    @Test func diveWithALongGapAtDepthHasNoValue() {
        // A planned profile with a 30-min stretch at 30 m between two samples.
        let dive = Dive()
        dive.tanks = [TankData(o2: 0.32)]
        dive.profileSamples = [DiveProfilePoint(time: 0, depth: 0), DiveProfilePoint(time: 2, depth: 30),
                               DiveProfilePoint(time: 32, depth: 30), DiveProfilePoint(time: 35, depth: 0)]
        let exposure = oxygenExposure(for: dive)
        #expect(exposure.otu == nil)
        #expect(exposure.cnsSingleExposure == nil)
    }

    @Test func mergedDiveSurfaceIntervalIsLeftOut() throws {
        // Two 20-min dives at 1.4 bar (computer ppO₂), 60 min apart at the surface on O₂ (1.0 bar).
        let dive = Dive()
        dive.tanks = [TankData(o2: 1.0)]
        var samples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: 1.4) }
        samples.append(DiveProfilePoint(time: 21, depth: 0, ppo2: 1.0))
        samples.append(DiveProfilePoint(time: 81, depth: 0, ppo2: 1.0))
        samples += (82...102).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: 1.4) }
        dive.profileSamples = samples
        let cns = try #require(oxygenExposure(for: dive).cnsSingleExposure)
        // The first dive's 13.8 % (20 min at 1.4 bar and the ascent) halves over the 60-min surface
        // interval (× 0.63 = 8.7 %), then the second adds 13.8 %: about 22.5 %, not 60 min at 1.0 bar.
        #expect(cns > 22 && cns < 23)
    }

    @Test func mergedDiveCNSFadesOverItsSurfaceInterval() throws {
        // Two 30-min stretches at 1.4 bar (20 % each), 180 min apart at the surface on air: as two
        // separate dives the second ends at 20 × 0.25 + 20 = 25 %; merged, the same.
        // One sample a minute; the first dive surfaces at 30 min, the second starts at 210 min.
        let times = (0...30).map(Double.init) + (210...240).map(Double.init)
        let ppo2 = times.map { _ in 1.4 }
        let atSurface = times.map { $0 == 30 || $0 == 210 }
        let single = try #require(noaaCNSPercentage(times: times, ppo2: ppo2, atSurface: atSurface, column: .singleExposure))
        #expect(abs(single - 25) < 1e-9)
        // The 24-hour column counts both whole: 2 × 30 / 180.
        let daily = try #require(noaaCNSPercentage(times: times, ppo2: ppo2, atSurface: atSurface, column: .twentyFourHours))
        #expect(abs(daily - 100.0 * 60 / 180) < 1e-9)
        // OTU does not fade either.
        let otu = try #require(oxygenToleranceUnits(times: times, ppo2: ppo2, atSurface: atSurface))
        #expect(abs(otu - 60 * pow(1.8, 5.0 / 6.0)) < 1e-9)
    }

    @Test func mergedDiveJoinedBelowTheSurfaceIsCalculated() throws {
        // The later dive's first logged sample is at 2 m: the 60-min gap from the earlier dive's
        // last sample (0 m, O₂ at 1.0 bar) is still the surface interval and is left out.
        let dive = Dive()
        dive.tanks = [TankData(o2: 1.0)]
        var samples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: 1.4) }
        samples.append(DiveProfilePoint(time: 21, depth: 0, ppo2: 1.0))
        samples.append(DiveProfilePoint(time: 81, depth: 2, ppo2: 1.2))
        samples += (82...102).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: 1.4) }
        dive.profileSamples = samples
        let cns = try #require(oxygenExposure(for: dive).cnsSingleExposure)
        // As above: the first dive's CNS fades over the gap, then the second adds its own.
        #expect(cns > 22 && cns < 23)
    }

    @Test func longGapDeeperThanThreeMetresHasNoValue() {
        // A 20-min stretch between samples at 4 m on O₂ is not a surface interval.
        let dive = Dive()
        dive.tanks = [TankData(o2: 1.0)]
        dive.profileSamples = [DiveProfilePoint(time: 0, depth: 4, ppo2: 1.4),
                               DiveProfilePoint(time: 20, depth: 4, ppo2: 1.4)]
        #expect(oxygenExposure(for: dive).cnsSingleExposure == nil)
    }

    // MARK: REPEX

    @Test func repexAllowancesMatchTheTable() {
        let totals: [Int: Double] = [1: 850, 2: 1400, 3: 1860, 4: 2100, 5: 2300, 6: 2520,
                                     7: 2660, 8: 2800, 9: 2970, 10: 3100, 11: 3300, 14: 4200]
        for (days, total) in totals {
            #expect(REPEX.totalAllowance(days: days) == total, "\(days) days")
        }
        #expect(REPEX.singleDayLimit == 850)
        #expect(REPEX.dailyAllowance(days: 20) == 300)
    }

    // MARK: Multi-day

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)) ?? .now
    }

    private func exposure(_ start: Date, minutes: Double, otu: Double?, cns24: Double?) -> OxygenExposure {
        OxygenExposure(diveID: UUID(), start: start, end: start.addingTimeInterval(minutes * 60),
                       otu: otu, cnsSingleExposure: cns24, cns24Hours: cns24, minutesAboveTable: 0)
    }

    @Test func mergedDiveFadesTheCNSCarriedIntoIt() throws {
        // A dive at 07:00 (20 %), then two 30-min stretches at 1.4 bar (20 % each) 180 min apart
        // at the surface, from 10:00. Merged or logged as two dives, they end with the same CNS,
        // and leave the same CNS to a dive after them.
        let earlier = exposure(date(10, 7), minutes: 30, otu: 10, cns24: 20)
        let start = date(10, 10)
        let merged = Dive()
        merged.timestamp = start
        merged.tanks = [TankData(o2: 1.0)]
        merged.profileSamples = ((0...30).map(Double.init) + (210...240).map(Double.init)).map { minute in
            DiveProfilePoint(time: minute, depth: minute == 30 || minute == 210 ? 0 : 6, ppo2: 1.4)
        }
        let mergedExposure = oxygenExposure(for: merged)
        #expect(abs(mergedExposure.cnsSurfaceFade - 0.25) < 1e-9)
        let first = exposure(start, minutes: 30, otu: 10, cns24: 20)
        let second = exposure(start.addingTimeInterval(210 * 60), minutes: 30, otu: 10, cns24: 20)

        let asMerged = MultiDayOxygenExposure(current: mergedExposure, earlier: [earlier], calendar: calendar)
        let asTwoDives = MultiDayOxygenExposure(current: second, earlier: [earlier, first], calendar: calendar)
        let mergedEnd = try #require(asMerged.cnsAtEnd)
        let twoDivesEnd = try #require(asTwoDives.cnsAtEnd)
        // (20 × 0.5^(150/90) + 20) × 0.25 + 20 = 20 × 0.5^(330/90) + 25.
        #expect(abs(mergedEnd - (20 * pow(0.5, 330.0 / 90) + 25)) < 1e-6)
        #expect(abs(mergedEnd - twoDivesEnd) < 1e-6)
        // Shown at its start, faded in the bar.
        #expect(abs((asMerged.cnsAtStart ?? 0) - 20 * pow(0.5, 150.0 / 90)) < 1e-6)
        #expect(abs((asMerged.cnsCarriedAtEnd ?? 0) - 20 * pow(0.5, 330.0 / 90)) < 1e-6)

        // A dive an hour after them is left the same CNS either way.
        let later = exposure(start.addingTimeInterval(300 * 60), minutes: 30, otu: 10, cns24: 20)
        let afterMerged = MultiDayOxygenExposure(current: later, earlier: [earlier, mergedExposure], calendar: calendar)
        let afterTwoDives = MultiDayOxygenExposure(current: later, earlier: [earlier, first, second], calendar: calendar)
        let leftAfterMerged = try #require(afterMerged.cnsAtStart)
        let leftAfterTwoDives = try #require(afterTwoDives.cnsAtStart)
        #expect(abs(leftAfterMerged - leftAfterTwoDives) < 1e-6)
    }

    @Test func diveWithoutASurfaceIntervalKeepsTheCarriedCNS() {
        let dive = Dive()
        dive.tanks = [TankData(o2: 1.0)]
        dive.profileSamples = (0...30).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: 1.4) }
        #expect(oxygenExposure(for: dive).cnsSurfaceFade == 1)
    }

    @Test func twentyFourHourCNSCountsDivesEndingInTheWindow() {
        let current = exposure(date(10, 10), minutes: 60, otu: 50, cns24: 20)
        let earlier = [
            exposure(date(10, 7), minutes: 60, otu: 40, cns24: 15),   // same morning
            exposure(date(9, 12), minutes: 60, otu: 30, cns24: 10),   // ended 9th 13:00, within 24 h of 10th 11:00
            exposure(date(9, 9), minutes: 60, otu: 30, cns24: 10),    // ended 9th 10:00, outside
        ]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.cns24Hours == 45)
        #expect(multi.otuDay == 90)
    }

    @Test func seriesEndsAtADayWithoutADive() {
        let current = exposure(date(12, 10), minutes: 60, otu: 100, cns24: 10)
        let earlier = [
            exposure(date(11, 10), minutes: 60, otu: 200, cns24: 10),
            exposure(date(10, 10), minutes: 60, otu: 300, cns24: 10),
            exposure(date(8, 10), minutes: 60, otu: 400, cns24: 10),  // the 9th has no dive
        ]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.seriesDays == 3)
        #expect(multi.otuSeries == 600)
        #expect(multi.seriesAllowance == 1860)
        #expect(!multi.seriesIsCapped)
    }

    @Test func laterDivesOfTheSameDayDoNotCount() {
        let current = exposure(date(10, 10), minutes: 60, otu: 50, cns24: 20)
        let later = exposure(date(10, 15), minutes: 60, otu: 70, cns24: 30)
        let multi = MultiDayOxygenExposure(current: current, earlier: [later], calendar: calendar)
        #expect(multi.otuDay == 50)
        #expect(multi.cns24Hours == 20)
    }

    @Test func aDiveWithoutPPO2BlanksTheValuesItBelongsTo() {
        let current = exposure(date(10, 10), minutes: 60, otu: 50, cns24: 20)
        let unknown = exposure(date(9, 9), minutes: 60, otu: nil, cns24: nil)   // outside 24 h, in the series
        let multi = MultiDayOxygenExposure(current: current, earlier: [unknown], calendar: calendar)
        #expect(multi.cns24Hours == 20)
        #expect(multi.otuDay == 50)
        #expect(multi.otuSeries == nil)
    }

    @Test func seriesIsCappedAtThirtyDays() {
        let current = exposure(date(31, 10), minutes: 60, otu: 10, cns24: 1)
        let earlier = (1...30).map { exposure(date($0, 10), minutes: 60, otu: 10, cns24: 1) }
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.seriesDays == MultiDayOxygenExposure.maximumSeriesDays)
        #expect(multi.seriesIsCapped)
        #expect(multi.otuSeries == 300)
    }

    @Test func candidatesAreTheEarlierDivesOfTheSeriesDays() {
        let ids = (0..<4).map { _ in UUID() }
        let others = [
            (id: ids[0], timestamp: date(10, 7)),
            (id: ids[1], timestamp: date(9, 10)),
            (id: ids[2], timestamp: date(7, 10)),    // the 8th has no dive
            (id: ids[3], timestamp: date(10, 15)),   // later than the dive
        ]
        let found = MultiDayOxygenExposure.candidateIDs(diveID: UUID(), start: date(10, 10),
                                                        others: others, calendar: calendar)
        #expect(found == [ids[0], ids[1]])
    }

    // MARK: CNS at the start of a dive

    @Test func carriedCNSHalvesEveryNinetyMinutes() throws {
        // 40 % ending at 10:00, next dive at 13:00 (two half-times): 10 % at its start.
        let earlier = exposure(date(10, 9), minutes: 60, otu: 10, cns24: 40)
        let current = exposure(date(10, 13), minutes: 60, otu: 10, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [earlier], calendar: calendar)
        #expect(abs(try #require(multi.cnsAtStart) - 10) < 1e-9)
    }

    @Test func carriedCNSChainsSeveralDives() throws {
        // 40 % ending 08:00, 90 min to the next (→ 20 %), which adds 30 % and ends 10:30;
        // 90 min to the current dive at 12:00 → 25 %.
        let first = exposure(date(10, 7), minutes: 60, otu: 10, cns24: 40)
        let secondStart = date(10, 9).addingTimeInterval(30 * 60)
        let second = exposure(secondStart, minutes: 60, otu: 10, cns24: 30)
        let current = exposure(date(10, 12), minutes: 60, otu: 10, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [second, first], calendar: calendar)
        #expect(abs(try #require(multi.cnsAtStart) - 25) < 1e-9)
    }

    @Test func noEarlierDiveInTheWindowStartsAtZero() {
        let old = exposure(date(8, 10), minutes: 60, otu: 10, cns24: 90)
        let current = exposure(date(10, 12), minutes: 60, otu: 10, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [old], calendar: calendar)
        #expect(multi.cnsAtStart == 0)
    }

    @Test func unknownDiveInTheWindowGivesNoCarriedCNS() {
        let unknown = exposure(date(10, 8), minutes: 60, otu: nil, cns24: nil)
        let current = exposure(date(10, 12), minutes: 60, otu: 10, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [unknown], calendar: calendar)
        #expect(multi.cnsAtStart == nil)
    }

    // MARK: Headline values

    @Test func cnsAtEndAddsTheDiveToWhatWasLeft() throws {
        // 40 % ending at 10:00, the dive at 13:00 (10 % left) adds 20 %.
        let earlier = exposure(date(10, 9), minutes: 60, otu: 10, cns24: 40)
        let current = exposure(date(10, 13), minutes: 60, otu: 10, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [earlier], calendar: calendar)
        #expect(abs(try #require(multi.cnsAtEnd) - 30) < 1e-9)
    }

    @Test func oneDayOfDivingIsJudgedOnTheSingleDayLimit() {
        let earlier = exposure(date(10, 8), minutes: 60, otu: 200, cns24: 10)
        let current = exposure(date(10, 13), minutes: 60, otu: 150, cns24: 10)
        let multi = MultiDayOxygenExposure(current: current, earlier: [earlier], calendar: calendar)
        #expect(multi.isSingleDay)
        #expect(multi.otuAgainstLimit == 350)
        #expect(multi.otuLimit == 850)
    }

    @Test func daysInARowAreJudgedOnTheSeriesTotal() {
        // 3 days at 750, 600 and 500 OTU: 1,850 within REPEX's 1,860, though the first day is
        // above the 620 a day the series averages.
        let current = exposure(date(12, 10), minutes: 60, otu: 500, cns24: 10)
        let earlier = [exposure(date(11, 10), minutes: 60, otu: 600, cns24: 10),
                       exposure(date(10, 10), minutes: 60, otu: 750, cns24: 10)]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(!multi.isSingleDay)
        #expect(multi.otuAgainstLimit == 1850)
        #expect(multi.otuLimit == 1860)
    }

    // MARK: OTU status and tomorrow

    @Test func dayAboveTheAverageIsAWarningNotALimit() {
        // Day 3 of 3 at 700 OTU: the total 1,400 is within 1,860, but 700 is above the 620 average.
        let current = exposure(date(12, 10), minutes: 60, otu: 700, cns24: 10)
        let earlier = [exposure(date(11, 10), minutes: 60, otu: 400, cns24: 10),
                       exposure(date(10, 10), minutes: 60, otu: 300, cns24: 10)]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.dailyAverage == 620)
        #expect(multi.otuStatus == .withinLimit)
        #expect(multi.otuDayStatus == .aboveAverage)
    }

    @Test func seriesAboveItsTotalIsOverTheLimit() {
        let current = exposure(date(11, 10), minutes: 60, otu: 700, cns24: 10)
        let earlier = [exposure(date(10, 10), minutes: 60, otu: 800, cns24: 10)]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        // 1,500 above the 1,400 allowed for 2 days; the day (700) is within its 700 average.
        #expect(multi.otuStatus == .overLimit)
        #expect(multi.otuDayStatus == .withinAverage)
    }

    @Test func dayAboveTheSingleDayLimitIsOverTheLimit() {
        // Day 2 at 900 OTU: the total 1,000 is within 1,400, but no day may take more than 850.
        let current = exposure(date(11, 10), minutes: 60, otu: 900, cns24: 10)
        let earlier = [exposure(date(10, 10), minutes: 60, otu: 100, cns24: 10)]
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.otuStatus == .withinLimit)
        #expect(multi.otuDayStatus == .overSingleDayLimit)
    }

    @Test func oneDayWithinItsLimitIsWithinTheLimit() {
        let current = exposure(date(10, 10), minutes: 60, otu: 400, cns24: 10)
        let multi = MultiDayOxygenExposure(current: current, earlier: [], calendar: calendar)
        #expect(multi.otuStatus == .withinLimit)
        #expect(multi.otuDayStatus == .withinAverage)
    }

    @Test func tomorrowIsTheNextTotalLessWhatWasUsed() {
        // Day 1 at 800: tomorrow up to 1,400 − 800 = 600.
        let first = MultiDayOxygenExposure(current: exposure(date(10, 10), minutes: 60, otu: 800, cns24: 10),
                                           earlier: [], calendar: calendar)
        #expect(first.otuAllowanceTomorrow == 600)
        // One more day in a row: 2 days, 700 a day on average.
        #expect(first.otuAverageTomorrow == 700)
        // Day 1 at 100: 1,300 left, but a day takes at most 850.
        let light = MultiDayOxygenExposure(current: exposure(date(10, 10), minutes: 60, otu: 100, cns24: 10),
                                           earlier: [], calendar: calendar)
        #expect(light.otuAllowanceTomorrow == 850)
        // Days 1–2 at 850 + 800: tomorrow up to 1,860 − 1,650 = 210.
        let twoDays = MultiDayOxygenExposure(current: exposure(date(11, 10), minutes: 60, otu: 800, cns24: 10),
                                             earlier: [exposure(date(10, 10), minutes: 60, otu: 850, cns24: 10)],
                                             calendar: calendar)
        #expect(twoDays.otuAllowanceTomorrow == 210)
        #expect(twoDays.otuAverageTomorrow == 620)
        // Already above the next total (1,000 + 900 > 1,860): 0, never negative.
        let heavy = MultiDayOxygenExposure(current: exposure(date(11, 10), minutes: 60, otu: 900, cns24: 10),
                                           earlier: [exposure(date(10, 10), minutes: 60, otu: 1000, cns24: 10)],
                                           calendar: calendar)
        #expect(heavy.otuAllowanceTomorrow == 0)
    }

    // MARK: Shown values

    @Test func statusesFollowTheValuesAsShown() {
        // 850.4 OTU shows "850 / 850": within the limit, not over it.
        let day = MultiDayOxygenExposure(current: exposure(date(10, 10), minutes: 60, otu: 850.4, cns24: 10),
                                         earlier: [], calendar: calendar)
        #expect(day.otuStatus == .withinLimit)
        #expect(day.otuDayStatus == .withinAverage)
        // 99.96 % shows "100.0%": red, like 100 %.
        #expect(CNSBands.shown(99.96) == 100)
        #expect(CNSBands.shown(49.94) < CNSBands.moderate)
    }

    @Test func nightDiveOutsideTheSeriesIsACandidateForTheTwentyFourHours() {
        // A dive from 23:00 on the 8th, no dive started on the 9th, this dive at 00:30 on the 10th.
        let night = (id: UUID(), timestamp: date(8, 23))
        let start = date(10, 0).addingTimeInterval(30 * 60)
        let found = MultiDayOxygenExposure.candidateIDs(diveID: UUID(), start: start,
                                                        others: [night], calendar: calendar)
        #expect(found == [night.id])
    }

    // MARK: Copies of one dive

    @Test func overlappingCopyIsCountedOnce() {
        // The same morning dive recorded by two computers.
        let copyA = exposure(date(10, 8), minutes: 60, otu: 40, cns24: 15)
        let copyB = exposure(date(10, 8).addingTimeInterval(30), minutes: 60, otu: 42, cns24: 16)
        let current = exposure(date(10, 12), minutes: 60, otu: 50, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [copyA, copyB], calendar: calendar)
        // Walking back from the dive, the later copy is kept and the earlier one skipped.
        #expect(multi.otuDay == 92)
        #expect(multi.cns24Hours == 36)
    }

    @Test func calculableCopyIsPreferred() {
        let unknown = exposure(date(10, 8).addingTimeInterval(30), minutes: 60, otu: nil, cns24: nil)
        let known = exposure(date(10, 8), minutes: 60, otu: 40, cns24: 15)
        let current = exposure(date(10, 12), minutes: 60, otu: 50, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [unknown, known], calendar: calendar)
        #expect(multi.otuDay == 90)
        #expect(multi.cns24Hours == 35)
    }

    @Test func copyOfTheCurrentDiveIsNotCounted() {
        let copy = exposure(date(10, 12).addingTimeInterval(-20), minutes: 60, otu: 48, cns24: 19)
        let current = exposure(date(10, 12), minutes: 60, otu: 50, cns24: 20)
        let multi = MultiDayOxygenExposure(current: current, earlier: [copy], calendar: calendar)
        #expect(multi.otuDay == 50)
        #expect(multi.cnsAtStart == 0)
    }

    // MARK: Gas in use

    @Test func multiTankDiveWithoutGasInUseHasNoValue() {
        // EAN21 and O₂ with no gas recorded: which one was breathed at depth is unknown.
        let dive = Dive()
        dive.tanks = [TankData(o2: 1.0), TankData(o2: 0.21)]
        dive.profileSamples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 30) }
        #expect(oxygenExposure(for: dive).otu == nil)
        #expect(oxygenExposure(for: dive).cnsSingleExposure == nil)
    }

    @Test func tanksOfTheSameMixNeedNoGasInUse() {
        let dive = Dive()
        dive.tanks = [TankData(o2: 0.32), TankData(o2: 0.32)]
        dive.profileSamples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 30) }
        #expect(oxygenExposure(for: dive).otu != nil)
    }

    @Test func recordedGasInUseIsCalculated() {
        let dive = Dive()
        dive.tanks = [TankData(o2: 0.21), TankData(o2: 1.0)]
        dive.profileSamples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 30, currentGas: 0) }
        #expect(oxygenExposure(for: dive).otu != nil)
    }

    // MARK: Series cap

    @Test func exactlyThirtyDaysIsNotCapped() {
        let current = exposure(date(30, 10), minutes: 60, otu: 10, cns24: 1)
        let earlier = (1...29).map { exposure(date($0, 10), minutes: 60, otu: 10, cns24: 1) }
        let multi = MultiDayOxygenExposure(current: current, earlier: earlier, calendar: calendar)
        #expect(multi.seriesDays == 30)
        #expect(!multi.seriesIsCapped)
    }

    @Test func candidatesIncludeOneDiveBeforeAFullSeries() {
        let others = (1...30).map { (id: UUID(), timestamp: date($0, 10)) }
        let found = MultiDayOxygenExposure.candidateIDs(diveID: UUID(), start: date(31, 12),
                                                        others: others, calendar: calendar)
        // Days 2–30 are in the series with day 31; day 1 is the day before it.
        #expect(found.count == 30)
        #expect(found.last == others[0].id)
    }

    // MARK: Helpers

    /// A dive breathing oxygen at a fixed ppO₂ reported by the computer, one sample a minute.
    private func oxygenDive(start: Date, minutes: Int, ppo2: Double) -> Dive {
        let dive = Dive()
        dive.timestamp = start
        dive.tanks = [TankData(o2: 1.0)]
        dive.profileSamples = (0...minutes).map { DiveProfilePoint(time: Double($0), depth: 6, ppo2: ppo2) }
        return dive
    }

    // MARK: Clock days (import time zone)

    /// The earlier dive started 37 h before this one (beyond the 24-hour reach): by its moment it
    /// is on the 8th, two days before; on its dive computer's clock it is the 9th, the day before,
    /// so the series counts it.
    @Test func candidatesFollowTheDiveComputersClockDays() {
        let earlier = UUID()
        let found = MultiDayOxygenExposure.candidateIDs(
            diveID: UUID(), start: date(10, 12), startCalendarDate: date(10, 8),
            others: [(id: earlier, timestamp: date(8, 23), calendarDate: date(9, 3))], calendar: calendar)
        #expect(found == [earlier])
        // Read by moments, the 9th has no dive and the series stops before the 8th.
        let byMoments = MultiDayOxygenExposure.candidateIDs(
            diveID: UUID(), start: date(10, 12), others: [(id: earlier, timestamp: date(8, 23))], calendar: calendar)
        #expect(byMoments.isEmpty)
    }

    @Test func theExposureCountsTheDiveOnItsClockDay() {
        let dive = oxygenDive(start: date(10, 2), minutes: 30, ppo2: 1.4)
        dive.setImportTimeZone(offsetSeconds: -14_400, identifier: nil)
        #expect(oxygenExposure(for: dive).calendarDate == dive.calendarDate)
    }

    /// A zone picked for the dive can move its OTU day: the exposure is calculated again.
    @Test func anOffsetChangeCalculatesTheExposureAgain() {
        let dive = oxygenDive(start: date(10, 2), minutes: 30, ppo2: 1.4)
        let before = OxygenExposureInputs(dive: dive)
        dive.setImportTimeZone(offsetSeconds: 3600, identifier: nil)
        #expect(OxygenExposureInputs(dive: dive) != before)
    }
}
