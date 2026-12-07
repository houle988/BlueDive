import Foundation

/// Calendar grouping of dives by their dive computer's clock day (`Dive.calendarDate`), shared
/// by Statistics and the Calendar heatmap. Only for grouping, never for ordering dives.
enum DivingDays {

    /// The dives grouped by the start of their clock day.
    static func byDay(_ dives: [Dive], calendar: Calendar) -> [Date: [Dive]] {
        Dictionary(grouping: dives) { calendar.startOfDay(for: $0.calendarDate) }
    }

    /// The dives grouped by the year and month of their clock day.
    static func byMonth(_ dives: [Dive], calendar: Calendar) -> [DateComponents: [Dive]] {
        Dictionary(grouping: dives) { calendar.dateComponents([.year, .month], from: $0.calendarDate) }
    }

    /// The years with a dive, newest first.
    static func years(of dives: [Dive], calendar: Calendar) -> [Int] {
        Set(dives.map { calendar.component(.year, from: $0.calendarDate) }).sorted(by: >)
    }

    /// The days with a dive, oldest first.
    static func days(of dives: [Dive], calendar: Calendar) -> [Date] {
        Set(dives.map { calendar.startOfDay(for: $0.calendarDate) }).sorted()
    }

    /// The longest run of consecutive days in `days` (oldest first, as `days(of:calendar:)`).
    static func longestStreak(_ days: [Date], calendar: Calendar) -> Int {
        var longest = days.isEmpty ? 0 : 1
        var current = 1
        for i in days.indices.dropFirst() {
            let diff = calendar.dateComponents([.day], from: days[i - 1], to: days[i]).day ?? 999
            current = diff == 1 ? current + 1 : 1
            longest = max(longest, current)
        }
        return longest
    }

    /// The consecutive days with a dive ending today (0 when there was no dive today).
    static func currentStreak(_ days: Set<Date>, today: Date, calendar: Calendar) -> Int {
        var streak = 0
        var expected = calendar.startOfDay(for: today)
        for day in days.sorted().reversed() {
            if day == expected {
                streak += 1
                guard let previous = calendar.date(byAdding: .day, value: -1, to: expected) else { break }
                expected = previous
            } else if day < expected {
                break
            }
        }
        return streak
    }
}
