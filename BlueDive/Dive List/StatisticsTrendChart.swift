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
    case weeks, months, years

    var id: String { rawValue }

    /// The calendar component one period spans.
    var component: Calendar.Component {
        switch self {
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

    /// The months (month starts in `calendar`) that overlap `interval`: 12 for a Gregorian,
    /// Buddhist or Japanese year; 12 or 13 for a lunar or lunisolar year (Islamic, Hebrew…),
    /// whose year starts mid-month.
    static func months(covering interval: DateInterval, calendar: Calendar) -> [Date] {
        guard var month = calendar.date(from: calendar.dateComponents([.year, .month], from: interval.start)) else { return [] }
        var result: [Date] = []
        while month < interval.end && result.count < 14 {
            result.append(month)
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }
        return result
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

/// Statistics → 12-Week / 12-Month / 12-Year Trends: the weekly, monthly or yearly average of
/// one CSV metric at a time over the dives Statistics shows (diver and filters applied).
/// Months: the selected year or the last 12 months up to today. Weeks and years: the 12 ending
/// with the latest dive shown, so a season or a course that is over still fills the chart.
/// The picker picks the period, the chips the metric.
struct StatisticsTrendChart: View {
    /// The dives Statistics shows (diver and filter sheet applied).
    let dives: [Dive]
    /// The year filter, nil when none is set.
    let year: Int?
    /// "Not this year": the chart then shows the last 12 months, and offers years.
    let yearNegate: Bool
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

    /// A year filter leaves a single year to show: years are then not offered.
    private var offersYears: Bool { year == nil || yearNegate }

    /// The period shown: the one picked, except years while a year filter is set, which show
    /// months instead (the picked period is kept for when the filter is cleared).
    private var selectedPeriod: TrendPeriod {
        let period = TrendPeriod(rawValue: selectedPeriodRaw) ?? .months
        return period == .years && !offersYears ? .months : period
    }

    private var periodBinding: Binding<TrendPeriod> {
        Binding(get: { selectedPeriod }, set: { selectedPeriodRaw = $0.rawValue })
    }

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

    /// The end of period `index` (the next period's start).
    private func periodEnd(_ index: Int) -> Date? {
        guard periods.indices.contains(index) else { return nil }
        return calendar.date(byAdding: loadedPeriod.component, value: 1, to: periods[index])
    }

    /// The middle of period `index`, where its point is drawn.
    private func periodCenter(_ index: Int) -> Date? {
        guard let end = periodEnd(index) else { return nil }
        return periods[index].addingTimeInterval(end.timeIntervalSince(periods[index]) / 2)
    }

    /// The tooltip and VoiceOver title of period `index`: "November 2026", or
    /// "Week of 3 November 2026".
    private func periodTitle(_ index: Int) -> String {
        guard periods.indices.contains(index) else { return "" }
        switch loadedPeriod {
        case .months:
            return periods[index].formatted(dateStyle.month(.wide).year())
        case .weeks:
            return String(
                format: NSLocalizedString("Week of %@", bundle: Bundle.forAppLanguage(), value: "Week of %@", comment: "Trends chart: a week, by the date it begins (e.g. Week of 3 November 2026)"),
                periods[index].formatted(dateStyle.day().month(.wide).year())
            )
        case .years:
            return periods[index].formatted(dateStyle.year())
        }
    }

    /// The x-axis label format: the week's first day, the month, or the year.
    private var axisLabelStyle: Date.FormatStyle {
        switch loadedPeriod {
        case .weeks:  return dateStyle.day().month(.abbreviated)
        case .months: return dateStyle.month(.abbreviated)
        case .years:  return dateStyle.year()
        }
    }

    /// The periods labelled on the x axis: every one, except weeks and years in a narrow window
    /// (iPhone), where 12 such labels do not fit: every other one, ending with the last one.
    private var labelledPeriodIndices: [Int] {
        guard loadedPeriod != .months && !wideWindow.isActive else { return Array(periods.indices) }
        return periods.indices.filter { (periods.count - 1 - $0) % 2 == 0 }
    }

    // MARK: Units & formatting

    private func unitSymbol(_ unit: TrendUnit) -> String {
        switch unit {
        case .depth:       return prefs.depthUnit.symbol
        case .time:
            return NSLocalizedString("unit.time.minutes", bundle: .forAppLanguage(), value: "min", comment: "Duration unit symbol: minutes (12-Week / 12-Month / 12-Year Trends chart)")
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
            // The range beside the title when both fit on one line, else below it, so the
            // title never wraps (French "Tendances sur 12 semaines" on iPhone). The title's slot
            // is as wide as the longest of the three, so switching periods keeps the layout.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    titleLabel
                        .fixedSize()
                    Spacer(minLength: 8)
                    rangeLabel
                        .fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    titleLabel
                    rangeLabel
                }
            }
            // Every point is an average of the dives that have the value (a Max Depth point is
            // the average of the dives' maximum depths, not the period's deepest dive).
            Group {
                switch selectedPeriod {
                case .weeks:  Text("Weekly average of each dive's value")
                case .months: Text("Monthly average of each dive's value")
                case .years:  Text("Yearly average of each dive's value")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Picker("Period", selection: periodBinding) {
                Text("Weeks").tag(TrendPeriod.weeks)
                Text("Months").tag(TrendPeriod.months)
                if offersYears {
                    Text("Years").tag(TrendPeriod.years)
                }
            }
            .fullWidthSegmentedPicker()
            .padding(.top, 8)
        }
        .padding(.horizontal, 4)
    }

    /// The chart icon and the selected period's title, in a slot as wide as the longest title.
    private var titleLabel: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "chart.xyaxis.line")
                .foregroundStyle(.cyan)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                ForEach(TrendPeriod.allCases) { period in
                    title(for: period)
                        .opacity(period == selectedPeriod ? 1 : 0)
                        .accessibilityHidden(period != selectedPeriod)
                }
            }
            .font(.headline)
        }
    }

    private func title(for period: TrendPeriod) -> Text {
        switch period {
        case .weeks:  return Text("12-Week Trends")
        case .months: return Text("12-Month Trends")
        case .years:  return Text("12-Year Trends")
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
        if hasLoaded, loadedPeriod == selectedPeriod, let first = periods.first, let last = periods.last {
            switch loadedPeriod {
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
        "\(refreshID)|\(selectedPeriod.rawValue)|\(gasValuesVersion)|\(gasValues == nil)|\(year ?? -1)|\(yearNegate)|\(prefs.depthUnit.rawValue)|\(prefs.temperatureUnit.rawValue)|\(prefs.pressureUnit.rawValue)"
    }

    /// Reads the values of the dives in the 12 periods on the MainActor (yielding every 100
    /// dives), with the RMV and SAC Statistics already calculated, then builds the averages per
    /// period off it.
    private func load() async {
        // The RMV and SAC are still being calculated (a new selection): wait for them, as the
        // tiles do, rather than decoding every profile on the main thread.
        guard let gasByDive = gasValues else {
            hasLoaded = false
            return
        }
        let calendar = Self.makeChartCalendar()
        let period = selectedPeriod
        // The latest dive by its start, then its clock day (`calendarDate` never orders dives).
        let latest = dives.lazy
            .filter { !$0.isDeleted && $0.modelContext != nil }
            .max(by: { $0.timestamp < $1.timestamp })?
            .calendarDate
        let chartPeriods: [Date]
        switch period {
        case .months:
            if year != nil && !yearNegate {
                // The year filter compares years in the system calendar (`DiverFilter`), which
                // may not be Gregorian (Buddhist 2569, Japanese Reiwa 8…): take that year's span
                // from the selected dives in the same calendar, then the Gregorian months it covers.
                guard let latest, let yearInterval = Calendar.current.dateInterval(of: .year, for: latest) else {
                    periods = []
                    loadedPeriod = period
                    values = []
                    hasLoaded = true
                    return
                }
                chartPeriods = TrendBuilder.months(covering: yearInterval, calendar: calendar)
            } else {
                chartPeriods = TrendBuilder.lastTwelveMonths(now: Date(), calendar: calendar)
            }
        case .weeks, .years:
            // The 12 ending with the latest dive shown, so a season, a course or a break from
            // diving never leaves the chart empty.
            chartPeriods = TrendBuilder.twelvePeriods(period, endingWith: TrendBuilder.lastPeriodDate(latestDive: latest, now: Date()), calendar: calendar)
        }
        guard let start = chartPeriods.first,
              let end = chartPeriods.last.flatMap({ calendar.date(byAdding: period.component, value: 1, to: $0) }) else {
            // No periods (the calendar returned none): the empty state, never an endless spinner.
            periods = []
            loadedPeriod = period
            values = []
            hasLoaded = true
            return
        }
        let pressureUnit = prefs.pressureUnit
        // A dive missing from `gasByDive` (rare: added since, or one the reader could not
        // read) has its RMV and SAC calculated here, on the main thread, as the tiles do.
        // Periods hold the dive computer's clock times (`calendarDate`), as the Calendar does.
        let inPeriod = dives.filter { !$0.isDeleted && $0.modelContext != nil && $0.calendarDate >= start && $0.calendarDate < end }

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
        loadedPeriod = period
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
        VStack(alignment: .leading, spacing: 4) {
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
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4]))
                    .foregroundStyle(Color.primary.opacity(0.1))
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
