import SwiftUI
import SwiftData
import Charts

// MARK: - Trend Metric

/// A metric of the Trends chart: the per-dive values of the Statistics CSV export
/// (`StatisticsCSVRow`), in the user's display units.
nonisolated enum TrendMetric: String, CaseIterable, Identifiable, Sendable {
    case rmv, sac, maxDepth, averageDepth, duration, waterTemperature

    var id: String { rawValue }

    var unit: TrendUnit {
        switch self {
        case .maxDepth, .averageDepth: return .depth
        case .duration:                return .time
        case .waterTemperature:        return .temperature
        case .rmv:                     return .rmv
        case .sac:                     return .sac
        }
    }

    var color: Color {
        switch self {
        case .rmv:              return .teal
        case .sac:              return .mint
        case .maxDepth:         return .blue
        case .averageDepth:     return .indigo
        case .duration:         return .green
        case .waterTemperature: return .orange
        }
    }

    var icon: String {
        switch self {
        case .rmv:              return "lungs.fill"
        case .sac:              return "gauge.with.dots.needle.bottom.50percent"
        case .maxDepth:         return "arrow.down.to.line"
        case .averageDepth:     return "arrow.down"
        case .duration:         return "clock.fill"
        case .waterTemperature: return "thermometer.medium"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .rmv:              return "RMV"
        case .sac:              return "SAC"
        case .maxDepth:         return "Max Depth"
        case .averageDepth:     return "Average Depth"
        case .duration:         return "Duration"
        case .waterTemperature: return "Water Temperature"
        }
    }

    /// The chip label used when the row has no room for `label` (existing dive-chart keys).
    var shortLabel: LocalizedStringKey? {
        switch self {
        case .averageDepth:     return "Avg. Depth"
        case .waterTemperature: return "Temp."
        case .rmv, .sac, .maxDepth, .duration: return nil
        }
    }

    /// The dive's value for this metric in the chart, nil when the dive does not have one.
    /// A non-finite value (an imported "nan" or "inf") is left out too: it would make the
    /// month's average, and the axis, unusable. The CSV still writes the stored value.
    func value(in row: StatisticsCSVRow) -> Double? {
        let value: Double?
        switch self {
        case .rmv:              value = row.rmv
        case .sac:              value = row.sac
        // A max depth or duration of 0 is a dive without that value (as average depth, RMV and
        // SAC): left out of the chart's averages. The CSV still writes the stored 0.
        case .maxDepth:         value = row.maxDepth > 0 ? row.maxDepth : nil
        case .averageDepth:     value = row.averageDepth
        case .duration:         value = row.durationMinutes > 0 ? Double(row.durationMinutes) : nil
        case .waterTemperature: value = row.waterTemperature
        }
        guard let value, value.isFinite else { return nil }
        return value
    }
}

/// The unit a metric is shown in.
nonisolated enum TrendUnit: Sendable, Hashable {
    case depth, time, temperature, rmv, sac

    /// Every value of this unit is ≥ 0, so the axis never goes below 0.
    var isNonNegative: Bool { self != .temperature }

    /// The axis always starts at 0 (depth), so a point's height is proportional to its value:
    /// 100 m reads twice as deep as 50 m even when every month is a deep dive.
    var axisStartsAtZero: Bool { self == .depth }
}

// MARK: - Periods

/// The length of one point of the Trends chart.
nonisolated enum TrendPeriod: String, CaseIterable, Identifiable, Sendable {
    /// Days are offered only for a date range (the filter sheet's), never for the 12 periods.
    case days, weeks, months, years

    var id: String { rawValue }

    /// The periods of the 12-period chart (no date range).
    static let twelvePeriodCases: [TrendPeriod] = [.weeks, .months, .years]

    /// The calendar component one period spans.
    var component: Calendar.Component {
        switch self {
        case .days:   return .day
        case .weeks:  return .weekOfYear
        case .months: return .month
        case .years:  return .year
        }
    }
}

/// One metric's average over the dives of one period (week, month or year) that have a value for it.
nonisolated struct TrendPeriodValue: Sendable, Identifiable, Equatable {
    let metric: TrendMetric
    /// Index of the period in the chart's periods.
    let periodIndex: Int
    /// First instant of the period.
    let periodStart: Date
    let average: Double
    /// Number of dives averaged.
    let count: Int
    /// An RMV period that includes a dive whose RMV was not calculated from bar and litres.
    let includesEstimated: Bool

    var id: String { "\(metric.rawValue)-\(periodIndex)" }
}

nonisolated enum TrendBuilder {
    /// The index of the period containing `date`: the last start at or before it, nil before
    /// the first start or from `end` on.
    static func periodIndex(of date: Date, starts: [Date], end: Date) -> Int? {
        guard date < end else { return nil }
        return starts.lastIndex { $0 <= date }
    }

    /// The averages of every metric per period, over the consecutive periods beginning at
    /// `starts` and ending at `end`. Periods without a value for a metric have no entry.
    static func periodValues(rows: [StatisticsCSVRow], starts: [Date], end: Date) -> [TrendPeriodValue] {
        guard !starts.isEmpty else { return [] }
        let metrics = TrendMetric.allCases
        var sums = [TrendMetric: [Double]]()
        var counts = [TrendMetric: [Int]]()
        var estimated = [Bool](repeating: false, count: starts.count)
        for metric in metrics {
            sums[metric] = [Double](repeating: 0, count: starts.count)
            counts[metric] = [Int](repeating: 0, count: starts.count)
        }
        for row in rows {
            guard let index = periodIndex(of: row.calendarDate ?? row.timestamp, starts: starts, end: end) else { continue }
            for metric in metrics {
                guard let value = metric.value(in: row) else { continue }
                sums[metric]?[index] += value
                counts[metric]?[index] += 1
                if metric == .rmv && row.rmvIsEstimated { estimated[index] = true }
            }
        }

        var result: [TrendPeriodValue] = []
        for metric in metrics {
            guard let metricSums = sums[metric], let metricCounts = counts[metric] else { continue }
            for index in starts.indices {
                let count = metricCounts[index]
                guard count > 0 else { continue }
                // Finite values can still add up past Double's range (absurd stored values):
                // such a period gets no point rather than an infinite one.
                let average = metricSums[index] / Double(count)
                guard average.isFinite else { continue }
                result.append(TrendPeriodValue(
                    metric: metric,
                    periodIndex: index,
                    periodStart: starts[index],
                    average: average,
                    count: count,
                    includesEstimated: metric == .rmv && estimated[index]
                ))
            }
        }
        return result
    }

    /// The 12 months up to the current one (month starts in `calendar`).
    static func lastTwelveMonths(now: Date, calendar: Calendar) -> [Date] {
        guard let currentMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)),
              let start = calendar.date(byAdding: .month, value: -11, to: currentMonth) else { return [] }
        return (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
    }

    /// The date the weeks and years end with: the latest dive, never after `now` (a dive dated
    /// in the future by a wrong computer clock would otherwise push the chart into empty
    /// periods), and `now` when there are no dives.
    static func lastPeriodDate(latestDive: Date?, now: Date) -> Date {
        guard let latestDive else { return now }
        return min(latestDive, now)
    }

    /// The starts of the 12 periods ending with the one containing `date`, in `calendar`
    /// (whose `firstWeekday` sets the day a week begins).
    static func twelvePeriods(_ period: TrendPeriod, endingWith date: Date, calendar: Calendar) -> [Date] {
        let component = period.component
        guard let last = calendar.dateInterval(of: component, for: date)?.start,
              let start = calendar.date(byAdding: component, value: -11, to: last) else { return [] }
        return (0..<12).compactMap { calendar.date(byAdding: component, value: $0, to: start) }
    }

    // MARK: Date range

    /// Most points a date range's chart shows per grouping (days, weeks and months; years have
    /// no limit, as the span never goes before the first dive's year).
    static let maximumDays = 31
    static let minimumWeekDays = 14
    static let maximumWeekDays = 371
    static let maximumMonths = 60

    /// The span a date range's chart covers, from the start of its first day to the end of its
    /// last: the range's From, never before the start of the first dive's year in
    /// `yearCalendar` (the system calendar the Date menu's years are in: a whole year shows all
    /// its months, and an early From adds no empty years), else the first dive's clock day; to
    /// the range's To, else the latest dive's clock day, never after today or the latest dive's
    /// day, whichever is later (a dive dated in the future by a wrong clock still shows). Nil
    /// when no dive is selected or nothing is left. `firstDiveDay` and `lastDiveDay` are the
    /// earliest and latest clock days (`calendarDate`) of the dives, the bounds the chart groups
    /// them in. Never before 1900 nor after 2100 (`DiveDateRange.earliestDay`, `latestEnd`).
    static func rangeSpan(range: DiveDateRange, firstDiveDay: Date?, lastDiveDay: Date?, today: Date, calendar: Calendar, yearCalendar: Calendar) -> DateInterval? {
        guard let firstDiveDay, let lastDiveDay else { return nil }
        let firstDay = calendar.startOfDay(for: firstDiveDay)
        var start = firstDay
        if let from = range.fromDay(in: calendar) {
            let firstYearStart = yearCalendar.dateInterval(of: .year, for: firstDiveDay)?.start ?? firstDay
            start = max(calendar.startOfDay(for: from), firstYearStart)
        }
        let latestDay = calendar.startOfDay(for: lastDiveDay)
        let lastDay = range.toDay(in: calendar).map { calendar.startOfDay(for: $0) } ?? latestDay
        let limit = max(calendar.startOfDay(for: today), latestDay)
        guard let dayAfter = calendar.date(byAdding: .day, value: 1, to: min(lastDay, limit)) else { return nil }
        // Dives are not older than 1900 nor later than 2100: a dive with a broken date (year 1,
        // year 9999) never stretches the chart over centuries.
        start = max(start, DiveDateRange.earliestDay(in: calendar))
        let end = min(dayAfter, DiveDateRange.latestEnd(in: calendar))
        guard start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// The starts of the periods covering `span` in `calendar` (weeks begin on its
    /// `firstWeekday`): natural periods, the first one starting at the span's start when it
    /// begins mid-period. The last one ends at `span.end`.
    static func periods(_ period: TrendPeriod, covering span: DateInterval, calendar: Calendar) -> [Date] {
        let component = period.component
        guard var next = calendar.dateInterval(of: component, for: span.start)?.end else { return [] }
        var result = [span.start]
        // Bounded: a span the offered groupings allow never needs more (`rangeSpan` keeps to
        // 1900–2100, so even years stay far below).
        while next < span.end && result.count < 1_000 {
            result.append(next)
            guard let following = calendar.date(byAdding: component, value: 1, to: next) else { break }
            next = following
        }
        return result
    }

    /// The groupings offered for `span`, so the chart stays readable: days up to 31 days,
    /// weeks from 14 to 371 days, months from 2 months to 60 of them, years from 2 years.
    /// Every span offers at least one.
    static func offeredPeriods(for span: DateInterval, calendar: Calendar) -> [TrendPeriod] {
        let days = calendar.dateComponents([.day], from: span.start, to: span.end).day ?? 0
        var offered: [TrendPeriod] = []
        if days <= maximumDays { offered.append(.days) }
        if days >= minimumWeekDays && days <= maximumWeekDays { offered.append(.weeks) }
        if let twoMonths = calendar.date(byAdding: .month, value: 2, to: span.start), twoMonths <= span.end,
           periods(.months, covering: span, calendar: calendar).count <= maximumMonths {
            offered.append(.months)
        }
        if let twoYears = calendar.date(byAdding: .year, value: 2, to: span.start), twoYears <= span.end {
            offered.append(.years)
        }
        return offered
    }

    /// `preferred` when offered, else the offered grouping closest to it (the larger one when
    /// two are as close). Nil when nothing is offered.
    static func closestPeriod(to preferred: TrendPeriod, in offered: [TrendPeriod]) -> TrendPeriod? {
        if offered.contains(preferred) { return preferred }
        let order = TrendPeriod.allCases
        guard let target = order.firstIndex(of: preferred) else { return offered.last }
        return offered.min { a, b in
            let da = abs((order.firstIndex(of: a) ?? 0) - target)
            let db = abs((order.firstIndex(of: b) ?? 0) - target)
            return da == db ? (order.firstIndex(of: a) ?? 0) > (order.firstIndex(of: b) ?? 0) : da < db
        }
    }
}

// MARK: - Axis Scale

/// A y-axis range of equal, round steps (1, 2, 2.5 or 5 × a power of ten): 4 to 6 intervals,
/// whichever covers the values most tightly (3.8–40.5 m gives 0–50 in 5 steps of 10, not
/// 0–80 in 4 steps of 20).
nonisolated struct TrendAxisScale: Sendable, Equatable {
    let lower: Double
    let step: Double
    let intervals: Int

    var upper: Double { lower + step * Double(intervals) }
    var span: Double { upper - lower }
    var ticks: [Double] { (0...intervals).map { lower + step * Double($0) } }

    /// Decimals needed to show every tick exactly.
    var decimals: Int { Self.decimalsNeeded(for: step) }

    private static func decimalsNeeded(for step: Double) -> Int {
        var decimals = 0
        while decimals < 6 {
            let scaled = step * pow(10, Double(decimals))
            if abs(scaled - scaled.rounded()) < 1e-6 { break }
            decimals += 1
        }
        return decimals
    }

    init(lower: Double, step: Double, intervals: Int) {
        self.lower = lower
        self.step = step
        self.intervals = intervals
    }

    /// - Parameter maxDecimals: the metric's precision; no step is finer than it, so ticks
    ///   never need more decimals than the values (27.9–28.0 °C gets steps of 0.1, not 0.025).
    init(values: [Double], nonNegative: Bool, startsAtZero: Bool = false, maxDecimals: Int = 4) {
        let values = values.filter(\.isFinite)
        var low = values.min() ?? 0
        var high = values.max() ?? 1
        // A range beyond Double's limits (absurd stored values): a plain 0–1 scale, never an
        // infinite or NaN one, which would make the chart's domain invalid.
        guard (high - low).isFinite, (abs(high) + abs(low)).isFinite else {
            self.init(lower: 0, step: 0.25, intervals: 4)
            return
        }
        if high - low < 1e-9 {
            let pad = max(abs(low) * 0.1, 1)
            low -= pad
            high += pad
        }
        // A 5 % margin, so the highest and lowest points never sit on the plot's edge.
        let margin = (high - low) * 0.05
        low -= margin
        high += margin
        if nonNegative { low = max(low, 0) }
        if startsAtZero { low = min(low, 0) }
        // The tightest of the 4-, 5- and 6-interval scales; on a tie, the fewer intervals.
        var best = Self.roundScale(low: low, high: high, intervals: 4, maxDecimals: maxDecimals)
        for intervals in 5...6 {
            let candidate = Self.roundScale(low: low, high: high, intervals: intervals, maxDecimals: maxDecimals)
            if candidate.span < best.span - 1e-9 { best = candidate }
        }
        self = best.lower.isFinite && best.upper.isFinite && best.upper > best.lower
            ? best
            : TrendAxisScale(lower: 0, step: 0.25, intervals: 4)
    }

    /// The smallest round step that covers `low…high` in `intervals` steps, starting at a
    /// multiple of the step, and needing at most `maxDecimals` decimals.
    private static func roundScale(low: Double, high: Double, intervals: Int, maxDecimals: Int) -> TrendAxisScale {
        let raw = (high - low) / Double(intervals)
        let magnitude = max(pow(10, floor(log10(raw))), pow(10, -Double(maxDecimals)))
        for shift in 0..<3 {
            for multiplier in [1.0, 2.0, 2.5, 5.0] {
                let step = multiplier * magnitude * pow(10, Double(shift))
                // 2.5 × 10ⁿ needs one decimal more than the others: skip it past the precision.
                guard decimalsNeeded(for: step) <= maxDecimals else { continue }
                let lower = floor(low / step) * step
                if lower + step * Double(intervals) >= high - 1e-9 {
                    return TrendAxisScale(lower: lower, step: step, intervals: intervals)
                }
            }
        }
        return TrendAxisScale(lower: low, step: raw, intervals: intervals)
    }
}

// MARK: - Trends Chart

/// Statistics → Trends: the daily, weekly, monthly or yearly average of one CSV metric at a
/// time over the dives Statistics shows (diver and filters applied). Without a date range (the
/// filter sheet's Date row): the last 12 months up to today, or the 12 weeks or years ending
/// with the latest dive shown, so a season or a course that is over still fills the chart.
/// With one: the range's periods, in the groupings that keep it readable
/// (`TrendBuilder.offeredPeriods`). The picker picks the period, the chips the metric.
struct StatisticsTrendChart: View {
    /// The dives Statistics shows (diver and filter sheet applied).
    let dives: [Dive]
    /// The filter sheet's date range: when set, the chart covers it (`TrendBuilder.rangeSpan`)
    /// instead of the last 12 periods, grouped as the readable groupings allow.
    let dateRange: DiveDateRange
    /// Changes whenever Statistics recomputes (filters, edits, iCloud changes).
    let refreshID: Int
    /// Each dive's RMV and SAC, calculated off the main thread for the Statistics tiles; nil
    /// until they are (the chart waits for them rather than decoding every profile here).
    let gasValues: [PersistentIdentifier: DiveGasReader.Value]?
    /// Changes whenever `gasValues` is replaced.
    let gasValuesVersion: Int

    @State private var prefs = UserPreferences.shared
    @Environment(\.locale) private var locale
    @AppStorage("statisticsTrendMetric") private var selectedMetricRaw: String = TrendMetric.rmv.rawValue
    @AppStorage("statisticsTrendPeriod") private var selectedPeriodRaw: String = TrendPeriod.months.rawValue
    private var wideWindow = WideWindowLayout()

    /// The starts of the chart's periods (weeks, months or years).
    @State private var periods: [Date] = []
    /// The period `periods` and `values` were built for: the picker changes before they reload.
    @State private var loadedPeriod: TrendPeriod = .months
    /// The end of the last period (the chart's end): with a date range the last period stops
    /// at the range's end, so it is kept rather than derived from the last start.
    @State private var periodsEnd: Date? = nil
    /// The groupings offered for the loaded date range.
    @State private var rangeOffered: [TrendPeriod] = []
    /// The date range `periods` were built for (empty for the last 12 periods): the header
    /// hides its days until a changed range is loaded.
    @State private var loadedRange = DiveDateRange()
    /// Whether `periods` cover a date range (rather than the last 12 periods).
    private var loadedInRange: Bool { loadedRange.isActive }
    @State private var values: [TrendPeriodValue] = []
    @State private var hasLoaded = false
    /// The calendar `periods` were built in (`makeChartCalendar`), kept with them so the
    /// periods' ends, centres and labels use it rather than building one on each use.
    @State private var calendar = Self.placeholderCalendar

    // MARK: Metric selection

    private var selectedMetric: TrendMetric { TrendMetric(rawValue: selectedMetricRaw) ?? .rmv }

    private var availableMetrics: Set<TrendMetric> { Set(values.map(\.metric)) }

    /// The selected metric's values per period.
    private var metricValues: [TrendPeriodValue] { values.filter { $0.metric == selectedMetric } }

    /// The period picked (saved), whatever the chart can show.
    private var pickedPeriod: TrendPeriod { TrendPeriod(rawValue: selectedPeriodRaw) ?? .months }

    /// Whether the chart covers the filter sheet's date range.
    private var isRangeMode: Bool { dateRange.isActive }

    /// The period of the 12-period chart: the one picked, except days (picked for a date
    /// range), which show weeks. The picked period is kept for when a range is set again.
    private var selectedPeriod: TrendPeriod {
        pickedPeriod == .days ? .weeks : pickedPeriod
    }

    private var periodBinding: Binding<TrendPeriod> {
        Binding(get: { selectedPeriod }, set: { selectedPeriodRaw = $0.rawValue })
    }

    /// With a date range the picker shows the closest offered grouping to the one picked (so
    /// a tap shows at once, before the chart reloads) and saves a new pick.
    private var rangePeriodBinding: Binding<TrendPeriod> {
        Binding(
            get: { TrendBuilder.closestPeriod(to: pickedPeriod, in: rangeOffered) ?? loadedPeriod },
            set: { selectedPeriodRaw = $0.rawValue }
        )
    }

    /// The period the header describes: the loaded grouping with a date range, else the
    /// 12-period chart's.
    private var displayedPeriod: TrendPeriod { isRangeMode ? loadedPeriod : selectedPeriod }

    /// One metric at a time: turning a chip on selects it; the selected chip stays on.
    private func binding(for metric: TrendMetric) -> Binding<Bool> {
        Binding(
            get: { selectedMetric == metric },
            set: { isOn in
                guard isOn else { return }
                selectedMetricRaw = metric.rawValue
            }
        )
    }

    // MARK: Calendar

    /// The calendar of the periods: Gregorian in local time, as the averages are bucketed
    /// (`TrendBuilder`), so points, cursor and labels use the same periods whatever the system
    /// calendar (Hebrew, Islamic, Persian…). Weeks begin on the region's first day of the week
    /// (Sunday in en-CA, Monday in fr-CA or de).
    /// The calendar before the first load sets the real one: built once, not on every redraw
    /// of Statistics (which re-creates this view and evaluates the state's initial value).
    private static let placeholderCalendar = Calendar(identifier: .gregorian)

    private static func makeChartCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        calendar.firstWeekday = Calendar.current.firstWeekday
        calendar.minimumDaysInFirstWeek = Calendar.current.minimumDaysInFirstWeek
        return calendar
    }

    /// Dates in the in-app language, for the chart's Gregorian periods.
    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: TimeZone.current)
    }

    /// The end of period `index`: the next period's start, or the chart's end for the last one
    /// (a date range's last period stops at the range's end).
    private func periodEnd(_ index: Int) -> Date? {
        guard periods.indices.contains(index) else { return nil }
        if periods.indices.contains(index + 1) { return periods[index + 1] }
        return periodsEnd ?? calendar.date(byAdding: loadedPeriod.component, value: 1, to: periods[index])
    }

    /// "1 – 7 Mar 2026": the days from `first` to `last` in the locale's interval format, or
    /// one day when they are the same (or `last` is unknown).
    private func dayRangeText(from first: Date, to last: Date?) -> String {
        guard let last, last > first else {
            return first.formatted(dateStyle.day().month(.abbreviated).year())
        }
        let style = Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: TimeZone.current)
        return (first..<last).formatted(style)
    }

    /// Whether a date range cuts period `index` (it does not span its whole month or year).
    private func isCutPeriod(_ index: Int) -> Bool {
        guard let end = periodEnd(index),
              let whole = calendar.dateInterval(of: loadedPeriod.component, for: periods[index]) else { return false }
        return whole.start != periods[index] || whole.end != end
    }

    /// The last day of period `index` (the day before its end).
    private func periodLastDay(_ index: Int) -> Date? {
        periodEnd(index).flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }
    }

    /// The middle of period `index`, where its point is drawn.
    private func periodCenter(_ index: Int) -> Date? {
        guard let end = periodEnd(index) else { return nil }
        return periods[index].addingTimeInterval(end.timeIntervalSince(periods[index]) / 2)
    }

    /// The tooltip and VoiceOver title of period `index`: "November 2026", or
    /// "Week of 3 November 2026"; with a date range, a week's days ("1 – 7 Mar 2026", as its
    /// first or last week may be cut short), the days of a month or year the range cuts, and a
    /// day ("Tuesday 3 November 2026").
    private func periodTitle(_ index: Int) -> String {
        guard periods.indices.contains(index) else { return "" }
        if loadedInRange, loadedPeriod == .months || loadedPeriod == .years, isCutPeriod(index) {
            return dayRangeText(from: periods[index], to: periodLastDay(index))
        }
        switch loadedPeriod {
        case .days:
            return periods[index].formatted(dateStyle.weekday(.wide).day().month(.wide).year())
        case .months:
            return periods[index].formatted(dateStyle.month(.wide).year())
        case .weeks where loadedInRange:
            return dayRangeText(from: periods[index], to: periodLastDay(index))
        case .weeks:
            return String(
                format: NSLocalizedString("Week of %@", bundle: Bundle.forAppLanguage(), value: "Week of %@", comment: "Trends chart: a week, by the date it begins (e.g. Week of 3 November 2026)"),
                periods[index].formatted(dateStyle.day().month(.wide).year())
            )
        case .years:
            return periods[index].formatted(dateStyle.year())
        }
    }

    /// The x-axis label format: the day, the week's first day, the month, or the year; with a
    /// two-digit year when a date range's days, weeks or months cross a year.
    private var axisLabelStyle: Date.FormatStyle {
        let crossesYear = loadedInRange && periods.first.flatMap { first in
            periods.last.map { calendar.component(.year, from: first) != calendar.component(.year, from: $0) }
        } == true
        switch loadedPeriod {
        case .days, .weeks:
            return crossesYear ? dateStyle.day().month(.abbreviated).year(.twoDigits) : dateStyle.day().month(.abbreviated)
        case .months:
            return crossesYear ? dateStyle.month(.abbreviated).year(.twoDigits) : dateStyle.month(.abbreviated)
        case .years:
            return dateStyle.year()
        }
    }

    /// The periods labelled on the x axis. 12 periods: every one, except weeks and years in a
    /// narrow window (iPhone), where 12 such labels do not fit: every other one. A date range:
    /// at most 12 labels (6 in a narrow window), evenly spaced. Always ending with the last one.
    private var labelledPeriodIndices: [Int] {
        if loadedInRange {
            let maxLabels = wideWindow.isActive ? 12 : 6
            let stride = max(1, (periods.count + maxLabels - 1) / maxLabels)
            return periods.indices.filter { (periods.count - 1 - $0) % stride == 0 }
        }
        guard loadedPeriod != .months && !wideWindow.isActive else { return Array(periods.indices) }
        return periods.indices.filter { (periods.count - 1 - $0) % 2 == 0 }
    }

    // MARK: Units & formatting

    private func unitSymbol(_ unit: TrendUnit) -> String {
        switch unit {
        case .depth:       return prefs.depthUnit.symbol
        case .time:
            return NSLocalizedString("unit.time.minutes", bundle: .forAppLanguage(), value: "min", comment: "Duration unit symbol: minutes (Statistics trends chart)")
        case .temperature: return prefs.temperatureUnit.symbol
        case .rmv:
            return prefs.pressureUnit == .psi
                ? NSLocalizedString("unit.volume.rmv.cu_ft_per_min", bundle: .forAppLanguage(), value: "cu ft/min", comment: "RMV unit: cubic feet per minute")
                : NSLocalizedString("unit.volume.rmv.l_per_min", bundle: .forAppLanguage(), value: "L/min", comment: "RMV unit: litres per minute")
        case .sac:         return prefs.pressureUnit.symbol + "/min"
        }
    }

    private func decimals(_ unit: TrendUnit) -> Int {
        switch unit {
        case .depth, .temperature: return 1
        case .time:                return 0
        case .rmv:                 return prefs.pressureUnit == .psi ? 3 : 2
        case .sac:                 return 2
        }
    }

    /// `value` formatted with exactly `decimals` decimals; when the result has no non-zero
    /// digit (any digit system), 0 is formatted instead, so a label never reads "−0" or "−0,0"
    /// (a month averaging −0.03 °C) whatever the formatter's rounding. A value still negative
    /// once formatted (−1,9) keeps its sign.
    private func localizedNumber(_ value: Double, decimals: Int) -> String {
        let text = value.localizedString(decimals: decimals, minDecimals: decimals)
        guard !text.contains(where: { ($0.wholeNumberValue ?? 0) != 0 }) else { return text }
        return Double(0).localizedString(decimals: decimals, minDecimals: decimals)
    }

    private func formatted(_ value: Double, unit: TrendUnit) -> String {
        let number = localizedNumber(value, decimals: decimals(unit))
        return unit == .temperature ? number + unitSymbol(unit) : number + " " + unitSymbol(unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if !hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
            } else if values.isEmpty {
                Text("No dives in this period.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
            } else {
                metricChips

                let metricValues = metricValues
                if metricValues.isEmpty {
                    Text("No values for this metric in this period.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                } else {
                    let scale = TrendAxisScale(values: metricValues.map(\.average), nonNegative: selectedMetric.unit.isNonNegative, startsAtZero: selectedMetric.unit.axisStartsAtZero, maxDecimals: decimals(selectedMetric.unit))
                    if let content = plotContent(metricValues, scale: scale) {
                        TrendChartPlot(content: content)
                    }

                    if selectedMetric == .rmv && metricValues.contains(where: \.includesEstimated) {
                        EstimatedRMVFootnote()
                    }
                }
            }

            // The 12 periods are not the only ones: a date range (the filter sheet's Date
            // row) shows any other span, which the chart alone does not reveal.
            if !isRangeMode {
                Label {
                    Text("For other dates, set the Date in the filters.", comment: "Footnote under the Statistics trends chart: the filter sheet's Date row (a year or custom dates) shows the trends of any other period than the last 12 weeks, months or years.")
                } icon: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.platformSecondaryBackground)
        )
        .padding(.horizontal)
        .task(id: taskKey) {
            await load()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The range always below the title, so every period (and every language) has the
            // same layout: beside it, a short range (years) moved up while a longer one stayed
            // below.
            titleLabel
            rangeLabel
            // Every point is an average of the dives that have the value (a Max Depth point is
            // the average of the dives' maximum depths, not the period's deepest dive).
            Group {
                switch displayedPeriod {
                case .days:   Text("Daily average of each dive's value")
                case .weeks:  Text("Weekly average of each dive's value")
                case .months: Text("Monthly average of each dive's value")
                case .years:  Text("Yearly average of each dive's value")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if isRangeMode {
                // Only the groupings that keep the range readable (`offeredPeriods`); none
                // until the range is loaded, or when it holds no dives.
                if hasLoaded, loadedInRange, !rangeOffered.isEmpty {
                    Picker("Period", selection: rangePeriodBinding) {
                        ForEach(rangeOffered) { period in
                            periodLabel(period).tag(period)
                        }
                    }
                    .fullWidthSegmentedPicker()
                    .padding(.top, 8)
                }
            } else {
                Picker("Period", selection: periodBinding) {
                    ForEach(TrendPeriod.twelvePeriodCases) { period in
                        periodLabel(period).tag(period)
                    }
                }
                .fullWidthSegmentedPicker()
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 4)
    }

    private func periodLabel(_ period: TrendPeriod) -> Text {
        switch period {
        case .days:   return Text("Days")
        case .weeks:  return Text("Weeks")
        case .months: return Text("Months")
        case .years:  return Text("Years")
        }
    }

    /// The chart icon and the selected period's title, in a slot as wide as the longest title.
    private var titleLabel: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "chart.xyaxis.line")
                .foregroundStyle(.cyan)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if isRangeMode {
                    ForEach(TrendPeriod.allCases) { period in
                        rangeTitle(for: period)
                            .opacity(period == displayedPeriod ? 1 : 0)
                            .accessibilityHidden(period != displayedPeriod)
                    }
                } else {
                    ForEach(TrendPeriod.twelvePeriodCases) { period in
                        title(for: period)
                            .opacity(period == selectedPeriod ? 1 : 0)
                            .accessibilityHidden(period != selectedPeriod)
                    }
                }
            }
            .font(.headline)
        }
    }

    /// The 12-period chart's titles (days are never shown there).
    private func title(for period: TrendPeriod) -> Text {
        switch period {
        case .days, .weeks: return Text("12-Week Trends")
        case .months:       return Text("12-Month Trends")
        case .years:        return Text("12-Year Trends")
        }
    }

    /// A date range's titles.
    private func rangeTitle(for period: TrendPeriod) -> Text {
        switch period {
        case .days:   return Text("Daily Trends")
        case .weeks:  return Text("Weekly Trends")
        case .months: return Text("Monthly Trends")
        case .years:  return Text("Yearly Trends")
        }
    }

    private var rangeLabel: some View {
        periodRange
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// The chart's span: first to last month or year, or the first week's first day to the
    /// last week's last day.
    @ViewBuilder
    private var periodRange: some View {
        // Hidden while loading or right after a period switch: the periods are still the
        // previous ones until the new load ends.
        if isRangeMode {
            // A date range: its first and last days, which may cut the first and last periods.
            if hasLoaded, loadedInRange, loadedRange == dateRange, let first = periods.first, let lastDay = periodLastDay(periods.count - 1) {
                Text(verbatim: dayRangeText(from: first, to: lastDay))
            }
        } else if hasLoaded, !loadedInRange, loadedPeriod == selectedPeriod, let first = periods.first, let last = periods.last {
            switch loadedPeriod {
            case .days:
                EmptyView()
            case .months:
                HStack(spacing: 0) {
                    Text(first, format: dateStyle.month(.abbreviated).year())
                    Text(verbatim: " – ")
                    Text(last, format: dateStyle.month(.abbreviated).year())
                }
            case .weeks:
                if let lastDay = calendar.date(byAdding: .day, value: 6, to: last) {
                    HStack(spacing: 0) {
                        Text(first, format: dateStyle.day().month(.abbreviated).year())
                        Text(verbatim: " – ")
                        Text(lastDay, format: dateStyle.day().month(.abbreviated).year())
                    }
                }
            case .years:
                HStack(spacing: 0) {
                    Text(first, format: dateStyle.year())
                    Text(verbatim: " – ")
                    Text(last, format: dateStyle.year())
                }
            }
        }
    }

    /// Laid out as the chips above a dive's profile: two centred rows of three (gas, then
    /// depth and temperature); on macOS one row when the card is wide enough for every chip
    /// at its full label.
    private var metricChips: some View {
        VStack(spacing: 12) {
            #if os(macOS)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    chips(Self.firstChipRow)
                    chips(Self.secondChipRow)
                }
                VStack(spacing: 12) {
                    HStack(spacing: 12) { chips(Self.firstChipRow) }
                    HStack(spacing: 12) { chips(Self.secondChipRow) }
                }
            }
            #else
            HStack(spacing: 12) { chips(Self.firstChipRow) }
            HStack(spacing: 12) { chips(Self.secondChipRow) }
            #endif
        }
        .frame(maxWidth: .infinity)
    }

    private static let firstChipRow: [TrendMetric] = [.rmv, .sac, .duration]
    private static let secondChipRow: [TrendMetric] = [.maxDepth, .averageDepth, .waterTemperature]

    private func chips(_ metrics: [TrendMetric]) -> some View {
        let available = availableMetrics
        return ForEach(metrics) { metric in
            ToggleButton(
                isOn: binding(for: metric),
                icon: metric.icon,
                label: metric.label,
                shortLabel: metric.shortLabel,
                color: metric.color,
                textColor: textColor(for: metric),
                isAvailable: available.contains(metric)
            )
            .accessibilityAddTraits(selectedMetric == metric ? .isSelected : [])
        }
    }

    /// The chip label colour: the metric's colour in dark mode, a deeper shade in light mode
    /// so it stays readable on the chip's light tint (as the dive chart's chips).
    private func textColor(for metric: TrendMetric) -> Color {
        switch metric {
        case .rmv:              return Color.readableOnTint(darkMode: .teal, lightMode: (red: 0.0, green: 0.40, blue: 0.42))
        case .sac:              return Color.readableOnTint(darkMode: .mint, lightMode: (red: 0.0, green: 0.42, blue: 0.36))
        case .maxDepth:         return Color.readableOnTint(darkMode: .blue, lightMode: (red: 0.0, green: 0.30, blue: 0.70))
        case .averageDepth:     return Color.readableIndigo
        case .duration:         return Color.readableGreen
        case .waterTemperature: return Color.readableOrange
        }
    }

    /// Everything the plot shows, formatted once per redraw of this view (a load, a metric,
    /// unit or language change), never while the cursor moves.
    private func plotContent(_ metricValues: [TrendPeriodValue], scale: TrendAxisScale) -> TrendPlotContent? {
        let metric = selectedMetric
        guard let end = periodEnd(periods.count - 1) else { return nil }
        let centers = periods.indices.map { periodCenter($0) ?? periods[$0] }
        var valueLabels: [Int: String] = [:]
        for value in metricValues {
            valueLabels[value.periodIndex] = formatted(value.average, unit: metric.unit)
        }
        return TrendPlotContent(
            period: loadedPeriod,
            metric: metric,
            starts: periods,
            end: end,
            centers: centers,
            titles: periods.indices.map { periodTitle($0) },
            labelCenters: labelledPeriodIndices.map { centers[$0] },
            labelStyle: axisLabelStyle,
            points: metricValues,
            valueLabels: valueLabels,
            scale: scale,
            tickLabels: scale.ticks.map { localizedNumber($0, decimals: scale.decimals) },
            unitSymbol: unitSymbol(metric.unit)
        )
    }

    // MARK: Loading

    private var taskKey: String {
        // With a date range the saved pick (not `selectedPeriod`) decides the grouping, and the
        // range's days decide the periods.
        let periodKey = isRangeMode
            ? "range:\(pickedPeriod.rawValue):\(String(describing: dateRange))"
            : selectedPeriod.rawValue
        return "\(refreshID)|\(periodKey)|\(gasValuesVersion)|\(gasValues == nil)|\(prefs.depthUnit.rawValue)|\(prefs.temperatureUnit.rawValue)|\(prefs.pressureUnit.rawValue)"
    }

    /// Shows the empty state ("No dives in this period."), never an endless spinner.
    private func showNoPeriods(_ period: TrendPeriod, inRange: Bool) {
        periods = []
        periodsEnd = nil
        loadedPeriod = period
        loadedRange = inRange ? dateRange : DiveDateRange()
        rangeOffered = []
        values = []
        hasLoaded = true
    }

    /// Reads the values of the dives in the chart's periods (the last 12, or those of the date
    /// range) on the MainActor (yielding every 100 dives), with the RMV and SAC Statistics
    /// already calculated, then builds the averages per period off it.
    private func load() async {
        // The RMV and SAC are still being calculated (a new selection): wait for them, as the
        // tiles do, rather than decoding every profile on the main thread.
        guard let gasByDive = gasValues else {
            hasLoaded = false
            return
        }
        let calendar = Self.makeChartCalendar()
        let inRange = isRangeMode
        // In one pass: the latest dive by its start, then its clock day (`calendarDate` never
        // orders dives), which the 12 periods end with; and for a date range the first and last
        // clock days of the dives, the bounds of the days the chart groups them in (by start, a
        // dive in another offset could fall on a clock day outside them and be left out).
        // Each live dive's clock day is worked out here once, and reused to pick the dives of
        // the periods below.
        var latestDive: Dive?
        var firstClockDay: Date?
        var lastClockDay: Date?
        var liveDives: [(dive: Dive, day: Date)] = []
        liveDives.reserveCapacity(dives.count)
        for dive in dives where !dive.isDeleted && dive.modelContext != nil {
            let day = dive.calendarDate
            liveDives.append((dive, day))
            if latestDive.map({ dive.timestamp > $0.timestamp }) ?? true { latestDive = dive }
            if firstClockDay.map({ day < $0 }) ?? true { firstClockDay = day }
            if lastClockDay.map({ day > $0 }) ?? true { lastClockDay = day }
        }
        let latest = latestDive?.calendarDate
        let period: TrendPeriod
        let chartPeriods: [Date]
        let end: Date
        var offered: [TrendPeriod] = []
        if inRange {
            // The Date menu's years are in the system calendar, as `DiveSummary.year`.
            guard let span = TrendBuilder.rangeSpan(range: dateRange, firstDiveDay: firstClockDay, lastDiveDay: lastClockDay, today: Date(), calendar: calendar, yearCalendar: Calendar.current) else {
                showNoPeriods(pickedPeriod, inRange: true)
                return
            }
            offered = TrendBuilder.offeredPeriods(for: span, calendar: calendar)
            guard let closest = TrendBuilder.closestPeriod(to: pickedPeriod, in: offered) else {
                showNoPeriods(pickedPeriod, inRange: true)
                return
            }
            period = closest
            chartPeriods = TrendBuilder.periods(period, covering: span, calendar: calendar)
            end = span.end
        } else {
            period = selectedPeriod
            switch period {
            case .months:
                chartPeriods = TrendBuilder.lastTwelveMonths(now: Date(), calendar: calendar)
            case .days, .weeks, .years:
                // The 12 ending with the latest dive shown, so a season, a course or a break from
                // diving never leaves the chart empty. (`selectedPeriod` is never days.)
                chartPeriods = TrendBuilder.twelvePeriods(period, endingWith: TrendBuilder.lastPeriodDate(latestDive: latest, now: Date()), calendar: calendar)
            }
            guard let last = chartPeriods.last,
                  let lastEnd = calendar.date(byAdding: period.component, value: 1, to: last) else {
                // No periods (the calendar returned none).
                showNoPeriods(period, inRange: false)
                return
            }
            end = lastEnd
        }
        guard let start = chartPeriods.first else {
            showNoPeriods(period, inRange: inRange)
            return
        }
        let pressureUnit = prefs.pressureUnit
        // A dive missing from `gasByDive` (rare: added since, or one the reader could not
        // read) has its RMV and SAC calculated here, on the main thread, as the tiles do.
        // Periods hold the dive computer's clock times (`calendarDate`), as the Calendar does.
        let inPeriod = liveDives.filter { $0.day >= start && $0.day < end }.map(\.dive)

        var rows: [StatisticsCSVRow] = []
        rows.reserveCapacity(inPeriod.count)
        for (index, dive) in inPeriod.enumerated() {
            if index % 100 == 99 {
                await Task.yield()
                if Task.isCancelled { return }
            }
            // Re-checked after every yield: iCloud can delete a dive meanwhile.
            guard !dive.isDeleted, dive.modelContext != nil else { continue }
            rows.append(StatisticsCSVRow.read(from: dive, pressureUnit: pressureUnit, gas: gasByDive[dive.persistentModelID]))
        }
        let builtRows = rows
        let built = await Task.detached(priority: .userInitiated) {
            TrendBuilder.periodValues(rows: builtRows, starts: chartPeriods, end: end)
        }.value
        if Task.isCancelled { return }
        self.calendar = calendar
        periods = chartPeriods
        periodsEnd = end
        loadedPeriod = period
        loadedRange = inRange ? dateRange : DiveDateRange()
        rangeOffered = offered
        values = built
        hasLoaded = true
    }
}

// MARK: - Plot

/// What the trends plot shows, already formatted. Equatable, so a cursor move (state of
/// `TrendChartPlot` only) never rebuilds the chart's marks and axes.
struct TrendPlotContent: Equatable {
    let period: TrendPeriod
    let metric: TrendMetric
    /// The periods' starts, and the end of the last one.
    let starts: [Date]
    let end: Date
    /// Per period: the centre its point is drawn at, and its tooltip and VoiceOver title.
    let centers: [Date]
    let titles: [String]
    /// The centres labelled on the x axis, and their format.
    let labelCenters: [Date]
    let labelStyle: Date.FormatStyle
    /// The selected metric's values, and each one's formatted value by period index.
    let points: [TrendPeriodValue]
    let valueLabels: [Int: String]
    let scale: TrendAxisScale
    /// One per `scale.ticks`.
    let tickLabels: [String]
    let unitSymbol: String
}

/// The plot with its cursor line and tooltip, as the dive profile: the cursor's period is
/// this view's own state, and the marks and axes are a separate equatable layer, so dragging
/// redraws only the cursor and the tooltip.
private struct TrendChartPlot: View {
    let content: TrendPlotContent

    @State private var selectedIndex: Int? = nil

    var body: some View {
        // The top value label is centred on the plot's top line and rises above it: leave it
        // room under the unit.
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: content.unitSymbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(content.metric.color)

            TrendPlotLayer(content: content)
                .equatable()
                // A cursor line and a dark tooltip card at the top of the plot, following the
                // finger (or the pointer on Mac) and snapped to the period under it.
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let plotAnchor = proxy.plotFrame {
                            overlay(frame: geometry[plotAnchor], proxy: proxy)
                        }
                    }
                }
                #if os(macOS)
                // The Mac sheet is tall: grow the chart with the sheet's visible height (35 %),
                // never below the iOS height or above 380 pt — as Recent Activity.
                .containerRelativeFrame(.vertical) { height, _ in
                    min(max(height * 0.35, 220), 380)
                }
                #else
                .frame(height: 220)
                #endif
        }
        // New periods, metric or values: the cursor's period may no longer mean the same.
        .onChange(of: content) { _, _ in
            selectedIndex = nil
        }
    }

    private func overlay(frame: CGRect, proxy: ChartProxy) -> some View {
        ZStack(alignment: .topLeading) {
            if let index = selectedIndex, let x = centerX(index, proxy: proxy) {
                Rectangle()
                    .fill(Color.primary.opacity(0.5))
                    .frame(width: 1.5, height: frame.height)
                    .offset(x: frame.minX + x, y: frame.minY)
            }

            // Touch zone — the plot area only (local coordinates = plot coordinates).
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: frame.width, height: frame.height)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            selectedIndex = periodIndex(atPlotX: drag.location.x, plotWidth: frame.width, proxy: proxy)
                        }
                        .onEnded { _ in
                            withAnimation(.easeOut(duration: 0.2)) {
                                selectedIndex = nil
                            }
                        }
                )
                #if os(macOS)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        selectedIndex = periodIndex(atPlotX: location.x, plotWidth: frame.width, proxy: proxy)
                    case .ended:
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedIndex = nil
                        }
                    }
                }
                #endif
                .offset(x: frame.minX, y: frame.minY)

            if let index = selectedIndex, let x = centerX(index, proxy: proxy) {
                tooltip(periodIndex: index)
                    .offset(
                        x: tooltipOffsetX(screenX: frame.minX + x, plotOriginX: frame.minX, plotWidth: frame.width),
                        y: frame.minY + 8
                    )
                    .allowsHitTesting(false)
            }
        }
    }

    /// The period under `x` (plot coordinates, clamped to the plot), nil when there are no periods.
    private func periodIndex(atPlotX x: CGFloat, plotWidth: CGFloat, proxy: ChartProxy) -> Int? {
        let clampedX = min(max(x, 0), plotWidth)
        guard let date: Date = proxy.value(atX: clampedX), !content.starts.isEmpty else { return nil }
        return TrendBuilder.periodIndex(of: date, starts: content.starts, end: .distantFuture) ?? 0
    }

    /// The x of a period's centre (plot coordinates), where its point is drawn.
    private func centerX(_ index: Int, proxy: ChartProxy) -> CGFloat? {
        guard content.centers.indices.contains(index) else { return nil }
        return proxy.position(forX: content.centers[index])
    }

    private static let tooltipWidth: CGFloat = 200

    /// Keeps the tooltip card within the plot area horizontally (as the dive profile).
    private func tooltipOffsetX(screenX: CGFloat, plotOriginX: CGFloat, plotWidth: CGFloat) -> CGFloat {
        let padding: CGFloat = 8
        let x = screenX - Self.tooltipWidth / 2
        let minX = plotOriginX + padding
        let maxX = max(minX, plotOriginX + plotWidth - Self.tooltipWidth - padding)
        return min(max(x, minX), maxX)
    }

    /// The dive profile's tooltip card: period header, then the value and the number of dives.
    private func tooltip(periodIndex: Int) -> some View {
        let metric = content.metric
        let entry = content.points.first { $0.periodIndex == periodIndex }
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: content.titles.indices.contains(periodIndex) ? content.titles[periodIndex] : "")
                .font(.system(.caption2, design: .monospaced))
                .fontWeight(.bold)
                .foregroundStyle(.white.opacity(0.6))

            Divider().background(Color.white.opacity(0.25))

            if let entry {
                TooltipRow(
                    icon: metric.icon,
                    color: metric.color,
                    label: (content.valueLabels[periodIndex] ?? "") + (entry.includesEstimated ? " *" : "")
                )
                TooltipRow(
                    icon: "number",
                    color: .secondary,
                    label: String.localizedStringWithFormat(
                        NSLocalizedString("%lld dives", bundle: Bundle.forAppLanguage(), value: "%lld dives", comment: "Number of dives"),
                        entry.count
                    )
                )
            } else {
                Group {
                    switch content.period {
                    case .days:   Text("No dives on this day.")
                    case .weeks:  Text("No dives in this week.")
                    case .months: Text("No dives in this month.")
                    case .years:  Text("No dives in this year.")
                    }
                }
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.medium)
                .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: Self.tooltipWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.black.opacity(0.75))
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
        )
    }
}

/// The trends plot's marks and axes: rebuilt only when its content changes (`.equatable()`).
private struct TrendPlotLayer: View, Equatable {
    let content: TrendPlotContent

    /// The dive chart's grid (`UnifiedDiveChartFixed`): solid 0.5 pt lines in the primary
    /// colour at 20 %, visible on dark and light backgrounds, and no ticks (a short tick
    /// beside a number reads as a minus sign).
    private static let gridLineStyle = Color.primary.opacity(0.2)

    var body: some View {
        let metric = content.metric
        let scale = content.scale
        Chart {
            ForEach(content.points) { value in
                // Points only: a period without data simply has no point. Placed at the
                // period's centre (not `unit: .month`, which bins by the system calendar).
                PointMark(
                    x: .value("Period", content.centers.indices.contains(value.periodIndex) ? content.centers[value.periodIndex] : value.periodStart),
                    y: .value("Value", value.average)
                )
                .foregroundStyle(metric.color)
                .symbolSize(60)
                .accessibilityLabel(Text(verbatim: content.titles.indices.contains(value.periodIndex) ? content.titles[value.periodIndex] : ""))
                .accessibilityValue(Text(verbatim: content.valueLabels[value.periodIndex] ?? ""))
            }
        }
        .chartYScale(domain: scale.lower...scale.upper)
        .chartXScale(domain: (content.starts.first ?? content.end)...content.end)
        .chartYAxis {
            AxisMarks(position: .leading, values: scale.ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Self.gridLineStyle)
                AxisValueLabel {
                    if content.tickLabels.indices.contains(value.index) {
                        Text(verbatim: content.tickLabels[value.index])
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: content.labelCenters) { value in
                // A vertical line at each labelled period, as the value lines.
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Self.gridLineStyle)
                // Centred under the period's point and the tooltip's cursor line (the
                // ticks are at period centres). Swift Charts starts a label at its tick
                // and rejects `anchor: .top`, so with no extra spacing
                // `CenteredOnAxisValue` shifts it back by half its width.
                AxisValueLabel(horizontalSpacing: 0) {
                    if let date = value.as(Date.self) {
                        CenteredOnAxisValue {
                            Text(date, format: content.labelStyle)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .chartPlotStyle { plotArea in
            plotArea
                .background(Color.primary.opacity(0.02))
                .cornerRadius(8)
        }
    }
}
