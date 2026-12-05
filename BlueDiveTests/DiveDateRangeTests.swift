import Foundation
import Testing
@testable import BlueDive

/// The filter sheet's Date range (`DiveDateRange`): which clock days it keeps. All dates are
/// made up.
struct DiveDateRangeTests {

    private var toronto: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        toronto.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    @Test func emptyRangeKeepsEveryDay() {
        let range = DiveDateRange()
        #expect(!range.isActive)
        #expect(range.contains(calendarDate: .distantPast, in: toronto))
        #expect(range.contains(calendarDate: .distantFuture, in: toronto))
    }

    /// Both days are kept whole, whatever time of day the date picker gave.
    @Test func bothDaysAreIncluded() {
        let range = DiveDateRange(fromDay: date(2026, 3, 1, hour: 15), toDay: date(2026, 6, 15, hour: 9), calendar: toronto)
        #expect(range.isActive)
        #expect(range.fromDay(in: toronto) == date(2026, 3, 1))
        #expect(range.toDay(in: toronto) == date(2026, 6, 15))
        #expect(!range.contains(calendarDate: date(2026, 2, 28, hour: 23, minute: 59), in: toronto))
        #expect(range.contains(calendarDate: date(2026, 3, 1, hour: 0, minute: 1), in: toronto))
        #expect(range.contains(calendarDate: date(2026, 6, 15, hour: 23, minute: 59), in: toronto))
        #expect(!range.contains(calendarDate: date(2026, 6, 16), in: toronto))
    }

    @Test func openEnds() {
        let since = DiveDateRange(fromDay: date(2026, 3, 1), toDay: nil, calendar: toronto)
        #expect(since.contains(calendarDate: date(2040, 1, 1), in: toronto))
        #expect(!since.contains(calendarDate: date(2026, 2, 28, hour: 12), in: toronto))
        let until = DiveDateRange(fromDay: nil, toDay: date(2026, 3, 1), calendar: toronto)
        #expect(until.contains(calendarDate: date(1990, 1, 1), in: toronto))
        #expect(until.contains(calendarDate: date(2026, 3, 1, hour: 22), in: toronto))
        #expect(!until.contains(calendarDate: date(2026, 3, 2), in: toronto))
    }

    /// One day, across the night clocks go forward (8 March 2026 in Toronto, a 23-hour day).
    @Test func singleDayAcrossADaylightSavingChange() {
        let range = DiveDateRange(fromDay: date(2026, 3, 8, hour: 12), toDay: date(2026, 3, 8, hour: 12), calendar: toronto)
        #expect(range.contains(calendarDate: date(2026, 3, 8, hour: 23, minute: 30), in: toronto))
        #expect(!range.contains(calendarDate: date(2026, 3, 9), in: toronto))
        #expect(!range.contains(calendarDate: date(2026, 3, 7, hour: 23, minute: 30), in: toronto))
    }

    /// A year preset covers its first to its last day, and only such a range reads back as that
    /// year (the Date menu shows "Custom" for any other).
    @Test func yearPresetsReadBack() throws {
        let year = try #require(DiveDateRange.year(2024, calendar: toronto))
        #expect(year.fromDay(in: toronto) == date(2024, 1, 1))
        #expect(year.toDay(in: toronto) == date(2024, 12, 31))
        #expect(year.contains(calendarDate: date(2024, 12, 31, hour: 23, minute: 59), in: toronto))
        #expect(!year.contains(calendarDate: date(2025, 1, 1), in: toronto))
        #expect(year.wholeYear(calendar: toronto) == 2024)
        #expect(DiveDateRange(fromDay: date(2024, 1, 1), toDay: date(2024, 12, 30), calendar: toronto).wholeYear(calendar: toronto) == nil)
        #expect(DiveDateRange(fromDay: date(2024, 1, 1), toDay: nil, calendar: toronto).wholeYear(calendar: toronto) == nil)
        #expect(DiveDateRange().wholeYear(calendar: toronto) == nil)
    }

    /// Japanese years carry no era in the year list: 30 is Heisei 30 (2018), not Reiwa 30 (2048);
    /// 8 is Reiwa 8 (2026), the latest era where it has begun.
    @Test func yearPresetsTakeTheLatestEraThatHasBegun() throws {
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = toronto.timeZone
        let now = date(2026, 12, 4, hour: 12)
        let heisei30 = try #require(DiveDateRange.year(30, calendar: japanese, now: now))
        #expect(heisei30.fromDay(in: toronto) == date(2018, 1, 1))
        #expect(heisei30.toDay(in: toronto) == date(2018, 12, 31))
        #expect(heisei30.wholeYear(calendar: japanese) == 30)
        let reiwa8 = try #require(DiveDateRange.year(8, calendar: japanese, now: now))
        #expect(reiwa8.fromDay(in: toronto) == date(2026, 1, 1))
        // A Gregorian year after today (a wrong dive computer clock) stays that year.
        let future = try #require(DiveDateRange.year(2027, calendar: toronto, now: now))
        #expect(future.fromDay(in: toronto) == date(2027, 1, 1))
    }

    /// A range keeps its days when the device changes zone: 2025 set in Toronto still starts on
    /// 1 January in Vancouver, and is still read as the year 2025.
    @Test func aRangeKeepsItsDaysAcrossAZoneChange() throws {
        let range = try #require(DiveDateRange.year(2025, calendar: toronto))
        var vancouver = Calendar(identifier: .gregorian)
        vancouver.timeZone = TimeZone(identifier: "America/Vancouver") ?? .current
        let newYear = vancouver.date(from: DateComponents(year: 2025, month: 1, day: 1)) ?? .distantPast
        #expect(range.fromDay(in: vancouver) == newYear)
        #expect(range.wholeYear(calendar: vancouver) == 2025)
        // 23:00 on 31 December 2024 in Vancouver is not in 2025.
        #expect(!range.contains(calendarDate: newYear.addingTimeInterval(-3600), in: vancouver))
        #expect(range.contains(calendarDate: newYear, in: vancouver))
    }

    /// Picking the same day at another time of day gives an equal range (no needless refilter).
    @Test func sameDaysAreEqual() {
        let a = DiveDateRange(fromDay: date(2026, 3, 1, hour: 8), toDay: date(2026, 3, 5, hour: 8), calendar: toronto)
        let b = DiveDateRange(fromDay: date(2026, 3, 1, hour: 20), toDay: date(2026, 3, 5, hour: 1), calendar: toronto)
        #expect(a == b)
    }
}
