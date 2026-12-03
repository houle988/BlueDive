import Foundation

/// Conversions between a dive's stored `timestamp` and the wall-clock time it stands for.
///
/// Every importer stores the dive computer's wall-clock start read in `TimeZone.current`
/// (FIT's UTC times are first shifted by the watch's offset), so the stored `Date` is not
/// the real instant of the dive: the wall-clock components are what was recorded. Shared by
/// the Garmin FIT importer and the Open-Meteo lookup so both read and write that convention
/// the same way.
enum WallClock {

    /// Gregorian calendar in UTC, for fixed-format dates and for wall-clock arithmetic.
    nonisolated static let utcCalendar: Calendar = calendar(in: TimeZone(secondsFromGMT: 0) ?? .gmt)

    /// Device-zone calendar; follows a change of the device's time zone.
    nonisolated private static let deviceCalendar: Calendar = calendar(in: .autoupdatingCurrent)

    nonisolated private static let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]

    /// The wall-clock components a stored dive timestamp represents.
    static func components(ofStored date: Date) -> DateComponents {
        deviceCalendar.dateComponents(fields, from: date)
    }

    /// The stored timestamp for wall-clock components, as every importer stores it.
    static func storedDate(from components: DateComponents) -> Date? {
        deviceCalendar.date(from: components)
    }

    /// Wall-clock components of `instant` shifted by `offset` seconds, read in UTC — e.g. a
    /// FIT UTC time plus the watch's time-zone offset gives the watch's wall-clock time.
    static func components(of instant: Date, offsetFromUTC offset: TimeInterval) -> DateComponents {
        utcCalendar.dateComponents(fields, from: instant.addingTimeInterval(offset))
    }

    // MARK: Recorded clock offset
    //
    // A dive (or photo) imported by this version also records the offset its timestamp was
    // stored with (`Dive.importUTCOffsetSeconds`). Reading the timestamp with that fixed offset
    // gives back the recorded clock time whatever time zone the device is in later; without
    // one, it is read in the device's current zone, as above.

    /// The fixed-offset time zone for `offsetSeconds` east of UTC, or nil when there is none.
    static func zone(offsetSeconds: Int?) -> TimeZone? {
        offsetSeconds.flatMap { TimeZone(secondsFromGMT: $0) }
    }

    /// The wall-clock components a stored timestamp represents, read with its recorded offset,
    /// or in the device's current zone when it has none.
    static func components(ofStored date: Date, offsetSeconds: Int?) -> DateComponents {
        guard let zone = zone(offsetSeconds: offsetSeconds) else { return components(ofStored: date) }
        return fixedOffsetCalendar(zone).dateComponents(fields, from: date)
    }

    /// The stored timestamp for wall-clock components read with a fixed offset. A fixed offset
    /// has no daylight-saving gap or repeated hour, so every clock time round-trips exactly.
    static func storedDate(from components: DateComponents, offsetSeconds: Int) -> Date? {
        guard let zone = zone(offsetSeconds: offsetSeconds) else { return nil }
        return fixedOffsetCalendar(zone).date(from: components)
    }

    /// The stored timestamp and its offset for wall-clock components recorded on a device in
    /// `timeZone` (an import): the offset is the zone's at that clock time, and the timestamp is
    /// the clock time read with it, so reading it back with the offset gives the components
    /// exactly — also in the hour skipped when clocks go forward, which `storedDate(from:)`
    /// moves past the gap. In the hour repeated when clocks go back the first occurrence's
    /// offset is used, as `storedDate(from:)` does.
    static func storedDateAndOffset(from components: DateComponents,
                                    in timeZone: TimeZone) -> (date: Date, offsetSeconds: Int)? {
        guard let approximate = calendar(in: timeZone).date(from: components) else { return nil }
        let offset = timeZone.secondsFromGMT(for: approximate)
        guard let date = storedDate(from: components, offsetSeconds: offset) else { return nil }
        return (date, offset)
    }

    /// The dive's clock time as a date in the device's current zone, for grouping by calendar
    /// day, month and year (`Dive.calendarDate`): a Bonaire dive at 23:30 on 7 March stays on
    /// 7 March on a device in Zurich, where its real moment is already 8 March. Only for
    /// grouping — never for comparing dives, which uses the stored timestamp. A timestamp
    /// without an offset is returned unchanged (it is already read in the device's zone).
    /// `deviceZone` replaces the device's zone in tests.
    nonisolated static func calendarDate(of timestamp: Date, offsetSeconds: Int?,
                                         deviceZone: TimeZone? = nil) -> Date {
        guard let offsetSeconds else { return timestamp }
        // The clock components (the timestamp read with its offset, i.e. written as if in UTC),
        // rebuilt in the device's zone. `date(from:)` moves a clock time in the hour skipped when
        // clocks go forward past the gap, so it stays on its day even when the gap is at
        // midnight (an offset arithmetic would land on the previous evening).
        let components = utcCalendar.dateComponents(fields, from: timestamp.addingTimeInterval(Double(offsetSeconds)))
        let calendar = deviceZone.map { calendar(in: $0) } ?? deviceCalendar
        return calendar.date(from: components) ?? timestamp
    }

    /// Fixed-offset calendars by offset: the photo matcher reads every dive's start through
    /// them, and a logbook uses only a handful of offsets.
    private static var fixedOffsetCalendars: [Int: Calendar] = [:]

    private static func fixedOffsetCalendar(_ zone: TimeZone) -> Calendar {
        let key = zone.secondsFromGMT()
        if let cached = fixedOffsetCalendars[key] { return cached }
        let created = calendar(in: zone)
        fixedOffsetCalendars[key] = created
        return created
    }

    /// The real instant of wall-clock components in `timeZone`. In the hour repeated when
    /// clocks go back the first occurrence is used; a time in the hour skipped when clocks go
    /// forward is moved past the gap.
    static func instant(of components: DateComponents, in timeZone: TimeZone) -> Date? {
        calendar(in: timeZone).date(from: components)
    }

    /// "+1h", "−1h 30m" (the system's abbreviated style) in the app language, or nil for zero:
    /// a change of a dive's time (the Import Time Zone photo question, the clock correction of
    /// Review Older Dive Times).
    static func signedDuration(_ seconds: Double, locale: Locale) -> String? {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        guard seconds != 0, let text = formatter.string(from: abs(seconds)) else { return nil }
        return (seconds < 0 ? "−" : "+") + text
    }

    nonisolated private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension Date.FormatStyle {
    /// The same style read in `zone` — a dive's clock time zone (`Dive.importTimeZone`,
    /// `DiveSummary.importTimeZone`), so its start shows as the dive computer recorded it.
    /// Format with it (`date.formatted(style)`, shown with `Text(verbatim:)`): a
    /// `Text(date, format:)` reads the date in the view's `\.timeZone` (the device's) instead
    /// (observed: the dive page kept the device's time).
    nonisolated func inTimeZone(_ zone: TimeZone) -> Self {
        var style = self
        style.timeZone = zone
        return style
    }
}
