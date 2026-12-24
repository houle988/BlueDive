import Foundation
import Testing
@testable import BlueDive

/// `TrendBuilder`'s periods: the weeks and months of Statistics → Trends, and how dives are
/// averaged per period. All dates and values are made up.
struct TrendPeriodTests {

    /// A Gregorian calendar in a fixed time zone whose weeks begin on `firstWeekday`
    /// (1 = Sunday, 2 = Monday), as the chart's calendar takes it from the region.
    private func calendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        calendar.firstWeekday = firstWeekday
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    private func row(at timestamp: Date, maxDepth: Double = 0, rmv: Double? = nil, rmvIsEstimated: Bool = false) -> StatisticsCSVRow {
        StatisticsCSVRow(
            timestamp: timestamp, diveNumber: nil, diver: "", site: "", location: "", country: "",
            maxDepth: maxDepth, averageDepth: nil, durationMinutes: 0, durationSeconds: nil,
            waterTemperature: nil, rmv: rmv, sac: nil, rmvIsEstimated: rmvIsEstimated
        )
    }

    // MARK: Weeks

    @Test func twelveWeeksBeginOnTheRegionsFirstWeekday() {
        // Wednesday 2 December 2026.
        let sunday = calendar(firstWeekday: 1)
        let monday = calendar(firstWeekday: 2)
        let sundayWeeks = TrendBuilder.twelvePeriods(.weeks, endingWith: date(2026, 12, 2, hour: 15, in: sunday), calendar: sunday)
        let mondayWeeks = TrendBuilder.twelvePeriods(.weeks, endingWith: date(2026, 12, 2, hour: 15, in: monday), calendar: monday)

        #expect(sundayWeeks.count == 12)
        #expect(mondayWeeks.count == 12)
        #expect(sundayWeeks.last == date(2026, 11, 29, in: sunday))
        #expect(mondayWeeks.last == date(2026, 11, 30, in: monday))
        #expect(sundayWeeks.first == date(2026, 9, 13, in: sunday))
        #expect(mondayWeeks.first == date(2026, 9, 14, in: monday))
        #expect(sundayWeeks.allSatisfy { sunday.component(.weekday, from: $0) == 1 })
        #expect(mondayWeeks.allSatisfy { monday.component(.weekday, from: $0) == 2 })
    }

    @Test func twelveWeeksCrossTheYearAndDaylightSavingChanges() {
        let monday = calendar(firstWeekday: 2)
        // Friday 8 January 2027: the weeks reach back to 19 October 2026, across the end of
        // daylight saving time (Sunday 1 November 2026 in Toronto) and New Year.
        let weeks = TrendBuilder.twelvePeriods(.weeks, endingWith: date(2027, 1, 8, in: monday), calendar: monday)
        #expect(weeks.count == 12)
        #expect(weeks.first == date(2026, 10, 19, in: monday))
        #expect(weeks.last == date(2027, 1, 4, in: monday))
        #expect(monday.timeZone.isDaylightSavingTime(for: weeks[1]))
        #expect(!monday.timeZone.isDaylightSavingTime(for: weeks[2]))
        // Every week starts at midnight, one calendar week after the previous one.
        for (previous, next) in zip(weeks, weeks.dropFirst()) {
            #expect(monday.date(byAdding: .weekOfYear, value: 1, to: previous) == next)
            #expect(monday.component(.hour, from: next) == 0)
        }
    }

    @Test func diveAtAWeekBoundaryBelongsToTheWeekItStarts() throws {
        let monday = calendar(firstWeekday: 2)
        let weeks = TrendBuilder.twelvePeriods(.weeks, endingWith: date(2026, 12, 2, in: monday), calendar: monday)
        let end = try #require(weeks.last.flatMap { monday.date(byAdding: .weekOfYear, value: 1, to: $0) })
        let boundary = date(2026, 11, 30, in: monday)

        #expect(TrendBuilder.periodIndex(of: boundary, starts: weeks, end: end) == 11)
        #expect(TrendBuilder.periodIndex(of: boundary.addingTimeInterval(-1), starts: weeks, end: end) == 10)
        // Outside the chart's weeks: no index.
        #expect(TrendBuilder.periodIndex(of: end, starts: weeks, end: end) == nil)
        #expect(TrendBuilder.periodIndex(of: weeks[0].addingTimeInterval(-1), starts: weeks, end: end) == nil)
    }

    @Test func weeklyAveragesLeaveEmptyWeeksWithoutAPoint() throws {
        let monday = calendar(firstWeekday: 2)
        let weeks = TrendBuilder.twelvePeriods(.weeks, endingWith: date(2026, 12, 2, in: monday), calendar: monday)
        let end = try #require(weeks.last.flatMap { monday.date(byAdding: .weekOfYear, value: 1, to: $0) })
        let rows = [
            // Week 11 (from Monday 30 November): two dives.
            row(at: date(2026, 11, 30, hour: 9, in: monday), maxDepth: 20, rmv: 14),
            row(at: date(2026, 12, 2, hour: 14, in: monday), maxDepth: 30, rmv: 16, rmvIsEstimated: true),
            // Week 10: one dive on its Sunday evening.
            row(at: date(2026, 11, 29, hour: 21, in: monday), maxDepth: 12),
            // Before the chart's weeks: left out.
            row(at: date(2026, 8, 1, in: monday), maxDepth: 40),
        ]
        let values = TrendBuilder.periodValues(rows: rows, starts: weeks, end: end)

        let depths = values.filter { $0.metric == .maxDepth }.sorted { $0.periodIndex < $1.periodIndex }
        #expect(depths.map(\.periodIndex) == [10, 11])
        #expect(depths.map(\.average) == [12, 25])
        #expect(depths.map(\.count) == [1, 2])
        #expect(depths.last?.periodStart == weeks[11])

        let rmv = values.filter { $0.metric == .rmv }
        #expect(rmv.count == 1)
        #expect(rmv.first?.average == 15)
        #expect(rmv.first?.includesEstimated == true)
    }

    @Test func weeksAndYearsNeverEndAfterToday() {
        let gregorian = calendar(firstWeekday: 1)
        let now = date(2026, 11, 30, hour: 12, in: gregorian)
        let past = date(2026, 10, 3, in: gregorian)
        // A dive dated in the future (a wrong computer clock) does not move the chart.
        #expect(TrendBuilder.lastPeriodDate(latestDive: date(2031, 5, 1, in: gregorian), now: now) == now)
        #expect(TrendBuilder.lastPeriodDate(latestDive: past, now: now) == past)
        #expect(TrendBuilder.lastPeriodDate(latestDive: nil, now: now) == now)
    }

    // MARK: Years

    @Test func twelveYearsEndWithTheYearOfTheGivenDate() throws {
        let gregorian = calendar(firstWeekday: 1)
        let years = TrendBuilder.twelvePeriods(.years, endingWith: date(2024, 7, 14, hour: 10, in: gregorian), calendar: gregorian)
        #expect(years.count == 12)
        #expect(years.first == date(2013, 1, 1, in: gregorian))
        #expect(years.last == date(2024, 1, 1, in: gregorian))
        let end = try #require(years.last.flatMap { gregorian.date(byAdding: .year, value: 1, to: $0) })
        #expect(end == date(2025, 1, 1, in: gregorian))

        let rows = [
            row(at: date(2013, 1, 1, in: gregorian), maxDepth: 18),
            row(at: date(2024, 12, 31, hour: 23, in: gregorian), maxDepth: 30),
            row(at: date(2024, 3, 2, in: gregorian), maxDepth: 20),
            // After the chart's years: left out.
            row(at: date(2025, 1, 1, in: gregorian), maxDepth: 40),
        ]
        let depths = TrendBuilder.periodValues(rows: rows, starts: years, end: end)
            .filter { $0.metric == .maxDepth }
            .sorted { $0.periodIndex < $1.periodIndex }
        #expect(depths.map(\.periodIndex) == [0, 11])
        #expect(depths.map(\.average) == [18, 25])
        #expect(depths.map(\.count) == [1, 2])
    }

    // MARK: Gas values

    /// The chart reads each dive's RMV and SAC from the values Statistics already calculated,
    /// never from the dive's own calculation (made-up dive: 10 m for 50 min, 12 L tank,
    /// 200 → 50 bar, so 18 L/min calculated).
    @MainActor
    @Test func rowTakesTheGivenRMVAndSAC() {
        let samples = [BlueDive.DiveProfilePoint(time: 0, depth: 10), BlueDive.DiveProfilePoint(time: 50, depth: 10)]
        let dive = Dive(duration: 50, profileSamples: samples)
        dive.tanks = [TankData(volume: 12, startPressure: 200, endPressure: 50)]
        #expect(abs(dive.calculatedRMV - 18) < 0.001)

        // Without values, the row calculates them.
        let calculated = StatisticsCSVRow.read(from: dive, pressureUnit: .bar)
        #expect(abs((calculated.rmv ?? 0) - 18) < 0.001)

        let given = DiveGasReader.Value(rmv: 15, sac: 1.2, rmvIsNative: true)
        let row = StatisticsCSVRow.read(from: dive, pressureUnit: .bar, gas: given)
        #expect(row.rmv == 15)
        #expect(row.sac == 1.2)
        #expect(row.rmvIsEstimated == false)

        // A given 0 (no RMV) wins over the dive's calculated 18 L/min.
        let none = StatisticsCSVRow.read(from: dive, pressureUnit: .bar, gas: DiveGasReader.Value(rmv: 0, sac: 0, rmvIsNative: false))
        #expect(none.rmv == nil && none.sac == nil)
        #expect(none.rmvIsEstimated == true)
    }

    // MARK: Months

    @Test func monthlyAveragesAreUnchanged() throws {
        let gregorian = calendar(firstWeekday: 1)
        let months = TrendBuilder.lastTwelveMonths(now: date(2026, 11, 30, hour: 12, in: gregorian), calendar: gregorian)
        #expect(months.count == 12)
        #expect(months.first == date(2025, 12, 1, in: gregorian))
        let end = try #require(months.last.flatMap { gregorian.date(byAdding: .month, value: 1, to: $0) })
        #expect(end == date(2026, 12, 1, in: gregorian))

        let rows = [
            row(at: date(2025, 12, 1, in: gregorian), maxDepth: 10),
            row(at: date(2025, 12, 31, hour: 23, in: gregorian), maxDepth: 20),
            row(at: date(2026, 11, 30, hour: 23, in: gregorian), maxDepth: 18),
        ]
        let depths = TrendBuilder.periodValues(rows: rows, starts: months, end: end)
            .filter { $0.metric == .maxDepth }
            .sorted { $0.periodIndex < $1.periodIndex }
        #expect(depths.map(\.periodIndex) == [0, 11])
        #expect(depths.map(\.average) == [15, 18])
    }

    // MARK: Clock days (import time zone)

    /// 23:30 on 30 November on a dive computer at UTC−10:00 is 09:30 UTC on 1 December: the dive
    /// counts in November, its clock day, in the device's calendar whatever the device's zone.
    @MainActor
    @Test func aDiveCountsInThePeriodOfItsClockDay() throws {
        var device = Calendar(identifier: .gregorian)
        device.timeZone = .current
        let months = [date(2026, 11, 1, in: device), date(2026, 12, 1, in: device)]
        let end = date(2027, 1, 1, in: device)
        let start = WallClock.utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 30))
        let dive = Dive(timestamp: try #require(start), duration: 45, importUTCOffsetSeconds: -36_000)
        dive.maxDepth = 20
        let row = StatisticsCSVRow.read(from: dive, pressureUnit: .bar)
        let depths = TrendBuilder.periodValues(rows: [row], starts: months, end: end).filter { $0.metric == .maxDepth }
        #expect(depths.map(\.periodIndex) == [0])
    }

    // MARK: Date range

    private func span(_ from: Date, _ lastDay: Date, in calendar: Calendar) throws -> DateInterval {
        DateInterval(start: from, end: try #require(calendar.date(byAdding: .day, value: 1, to: lastDay)))
    }

    /// The tester's examples: one week → days; four weeks → days or weeks; a year → weeks or
    /// months; three years → months or years; twelve years → years.
    @Test func offeredGroupingsFollowTheRangeLength() throws {
        let cal = calendar(firstWeekday: 2)
        let start = date(2026, 3, 1, in: cal)
        func offered(lastDay: Date) throws -> [TrendPeriod] {
            TrendBuilder.offeredPeriods(for: try span(start, lastDay, in: cal), calendar: cal)
        }
        #expect(try offered(lastDay: start) == [.days])
        #expect(try offered(lastDay: date(2026, 3, 7, in: cal)) == [.days])
        #expect(try offered(lastDay: date(2026, 3, 28, in: cal)) == [.days, .weeks])
        #expect(try offered(lastDay: date(2026, 4, 30, in: cal)) == [.weeks, .months])
        #expect(try offered(lastDay: date(2027, 2, 28, in: cal)) == [.weeks, .months])
        #expect(try offered(lastDay: date(2028, 2, 29, in: cal)) == [.months, .years])
        #expect(try offered(lastDay: date(2038, 2, 28, in: cal)) == [.years])
    }

    /// Every range length offers at least one grouping, and none gives more than 60 points.
    @Test func everyRangeOffersAReadableGrouping() throws {
        let cal = calendar(firstWeekday: 1)
        let start = date(2020, 1, 15, in: cal)
        for days in [1, 13, 14, 31, 32, 45, 58, 59, 61, 200, 371, 372, 500, 730, 731, 1_800, 1_900, 4_000] {
            let lastDay = try #require(cal.date(byAdding: .day, value: days - 1, to: start))
            let range = try span(start, lastDay, in: cal)
            let offered = TrendBuilder.offeredPeriods(for: range, calendar: cal)
            #expect(!offered.isEmpty, "\(days) days")
            for period in offered where period != .years {
                #expect(TrendBuilder.periods(period, covering: range, calendar: cal).count <= 60, "\(days) days by \(period)")
            }
        }
    }

    /// A range starting and ending mid-week: the first week starts on the range's first day,
    /// the last one ends with its last day, and the weeks between begin on the region's first
    /// weekday, across a daylight-saving change (8 March 2026 in Toronto).
    @Test func rangeWeeksAreCutAtBothEnds() throws {
        let monday = calendar(firstWeekday: 2)
        // Wednesday 4 March to Wednesday 25 March 2026.
        let range = try span(date(2026, 3, 4, in: monday), date(2026, 3, 25, in: monday), in: monday)
        let weeks = TrendBuilder.periods(.weeks, covering: range, calendar: monday)
        #expect(weeks == [
            date(2026, 3, 4, in: monday), date(2026, 3, 9, in: monday),
            date(2026, 3, 16, in: monday), date(2026, 3, 23, in: monday)
        ])
        // A dive on the last day counts; one the next day does not.
        let rows = [
            row(at: date(2026, 3, 25, hour: 23, in: monday), maxDepth: 20),
            row(at: date(2026, 3, 26, hour: 1, in: monday), maxDepth: 40)
        ]
        let depths = TrendBuilder.periodValues(rows: rows, starts: weeks, end: range.end).filter { $0.metric == .maxDepth }
        #expect(depths.map(\.periodIndex) == [3])
        #expect(depths.first?.average == 20)
    }

    /// Weeks follow the region's first weekday: a Sunday region starts the second week a day
    /// earlier than a Monday one.
    @Test func rangeWeeksBeginOnTheRegionsFirstWeekday() throws {
        let sunday = calendar(firstWeekday: 1)
        let monday = calendar(firstWeekday: 2)
        let sundayWeeks = TrendBuilder.periods(.weeks, covering: try span(date(2026, 3, 4, in: sunday), date(2026, 3, 20, in: sunday), in: sunday), calendar: sunday)
        let mondayWeeks = TrendBuilder.periods(.weeks, covering: try span(date(2026, 3, 4, in: monday), date(2026, 3, 20, in: monday), in: monday), calendar: monday)
        #expect(sundayWeeks.dropFirst().first == date(2026, 3, 8, in: sunday))
        #expect(mondayWeeks.dropFirst().first == date(2026, 3, 9, in: monday))
    }

    /// Months and days of a range: the first month starts on the range's first day.
    @Test func rangeMonthsAndDays() throws {
        let cal = calendar(firstWeekday: 1)
        let months = TrendBuilder.periods(.months, covering: try span(date(2026, 3, 15, in: cal), date(2026, 6, 10, in: cal), in: cal), calendar: cal)
        #expect(months == [date(2026, 3, 15, in: cal), date(2026, 4, 1, in: cal), date(2026, 5, 1, in: cal), date(2026, 6, 1, in: cal)])
        let days = TrendBuilder.periods(.days, covering: try span(date(2026, 3, 7, in: cal), date(2026, 3, 9, in: cal), in: cal), calendar: cal)
        #expect(days == [date(2026, 3, 7, in: cal), date(2026, 3, 8, in: cal), date(2026, 3, 9, in: cal)])
    }

    /// The span: From never before the start of the first dive's year, To (else the latest
    /// dive) never after today; no dive gives no span.
    @Test func rangeSpanIsLimitedByTheFirstDivesYearAndToday() throws {
        let cal = calendar(firstWeekday: 1)
        let firstDive = date(2024, 5, 10, hour: 9, in: cal)
        let lastDive = date(2026, 7, 2, hour: 14, in: cal)
        let today = date(2026, 12, 4, hour: 10, in: cal)
        func span(_ range: DiveDateRange) -> DateInterval? {
            TrendBuilder.rangeSpan(range: range, firstDiveDay: firstDive, lastDiveDay: lastDive, today: today, calendar: cal, yearCalendar: cal)
        }

        let early = DiveDateRange(fromDay: date(1990, 1, 1, in: cal), toDay: nil, calendar: cal)
        #expect(span(early) == DateInterval(start: date(2024, 1, 1, in: cal), end: date(2026, 7, 3, in: cal)))

        // A whole year keeps its months before the year's first dive.
        let year2024 = try #require(DiveDateRange.year(2024, calendar: cal))
        #expect(span(year2024) == DateInterval(start: date(2024, 1, 1, in: cal), end: date(2025, 1, 1, in: cal)))

        let future = DiveDateRange(fromDay: date(2026, 6, 1, in: cal), toDay: date(2027, 6, 1, in: cal), calendar: cal)
        #expect(span(future) == DateInterval(start: date(2026, 6, 1, in: cal), end: date(2026, 12, 5, in: cal)))

        let afterToday = DiveDateRange(fromDay: date(2027, 1, 1, in: cal), toDay: nil, calendar: cal)
        #expect(span(afterToday) == nil)

        // Dives dated after today (a wrong dive computer clock) still show, up to the latest one.
        let futureDive = date(2027, 3, 10, hour: 9, in: cal)
        let ahead = TrendBuilder.rangeSpan(range: afterToday, firstDiveDay: firstDive, lastDiveDay: futureDive, today: today, calendar: cal, yearCalendar: cal)
        #expect(ahead == DateInterval(start: date(2027, 1, 1, in: cal), end: date(2027, 3, 11, in: cal)))

        #expect(TrendBuilder.rangeSpan(range: early, firstDiveDay: nil, lastDiveDay: nil, today: today, calendar: cal, yearCalendar: cal) == nil)

        // A dive with a broken date (year 1) never stretches the chart before 1900.
        let broken = date(1, 1, 1, in: cal)
        let untilJune = DiveDateRange(fromDay: nil, toDay: date(2026, 6, 30, in: cal), calendar: cal)
        let floored = TrendBuilder.rangeSpan(range: untilJune, firstDiveDay: broken, lastDiveDay: lastDive, today: today, calendar: cal, yearCalendar: cal)
        #expect(floored?.start == date(1900, 1, 1, in: cal))

        // Nor after 2100 (a dive dated in year 9999).
        let farFuture = date(9999, 6, 1, in: cal)
        let sinceJune = DiveDateRange(fromDay: date(2026, 6, 1, in: cal), toDay: nil, calendar: cal)
        let capped = TrendBuilder.rangeSpan(range: sinceJune, firstDiveDay: firstDive, lastDiveDay: farFuture, today: today, calendar: cal, yearCalendar: cal)
        #expect(capped?.end == date(2101, 1, 1, in: cal))
    }

    /// A grouping the range does not offer gives the closest one, the larger when two are as close.
    @Test func closestOfferedGrouping() {
        #expect(TrendBuilder.closestPeriod(to: .months, in: [.days, .weeks]) == .weeks)
        #expect(TrendBuilder.closestPeriod(to: .days, in: [.weeks, .months]) == .weeks)
        #expect(TrendBuilder.closestPeriod(to: .weeks, in: [.days, .months]) == .months)
        #expect(TrendBuilder.closestPeriod(to: .weeks, in: [.weeks, .months]) == .weeks)
        #expect(TrendBuilder.closestPeriod(to: .years, in: []) == nil)
    }
}
