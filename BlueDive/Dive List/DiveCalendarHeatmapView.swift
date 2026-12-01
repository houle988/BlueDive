import SwiftUI
import SwiftData

// MARK: - Dive Calendar Heatmap View

struct DiveCalendarHeatmapView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(DiveStore.self) private var store

    @State private var selectedYear: Int = Calendar(identifier: .gregorian).component(.year, from: .now)
    @State private var selectedDay: Date? = nil
    @State private var selectedDayDives: [Dive] = []
    @State private var showDaySheet = false

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = locale
        return cal
    }
    private let monthColumns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        return (Array(symbols[1...]) + [symbols[0]]).map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    // Cached statistics — computed once in .task / recomputeYearStats, not on every render
    @State private var cachedAvailableYears: [Int] = []
    @State private var cachedDivesByDay: [Date: [Dive]] = [:]
    @State private var cachedCurrentStreak: Int = 0
    @State private var cachedYearDiveCount: Int = 0
    @State private var cachedYearDiveMinutes: Int = 0
    @State private var cachedYearUniqueSites: Int = 0
    @State private var cachedMonthDiveCounts: [Int: Int] = [:]
    @State private var statsReady = false
    @State private var statsVersion: Int = 0
    @AppStorage(DiverFilter.storageKey) private var selectedDiver: String = ""

    private var filteredDives: [Dive] { DiverFilter.apply(selectedDiver, to: store.liveDives) }

    private func recomputeAllStats(_ dives: [Dive]) {
        // Build divesByDay once
        cachedDivesByDay = Dictionary(grouping: dives) { dive in
            // The day of the dive computer's clock time (`calendarDate`).
            calendar.startOfDay(for: dive.calendarDate)
        }

        cachedAvailableYears = Set(dives.map { calendar.component(.year, from: $0.calendarDate) }).sorted(by: >)

        // Current streak
        let days = Set(cachedDivesByDay.keys).sorted().reversed()
        var streak = 0
        var expected = calendar.startOfDay(for: .now)
        for day in days {
            if day == expected {
                streak += 1
                expected = calendar.date(byAdding: .day, value: -1, to: expected)!
            } else if day < expected {
                break
            }
        }
        cachedCurrentStreak = streak

        recomputeYearStats(dives)
        statsReady = true
    }

    private func recomputeYearStats(_ dives: [Dive]) {
        cachedYearDiveCount = cachedDivesByDay
            .filter { calendar.component(.year, from: $0.key) == selectedYear }
            .values.map(\.count).reduce(0, +)

        cachedYearDiveMinutes = dives
            .filter { calendar.component(.year, from: $0.calendarDate) == selectedYear }
            .map(\.duration).reduce(0, +)

        // Same site rule as Statistics, Diver Profile and the trips (`siteNameKey`).
        cachedYearUniqueSites = uniqueSiteCount(
            dives.filter { calendar.component(.year, from: $0.calendarDate) == selectedYear }
                 .map(\.siteName)
        )

        var monthCounts: [Int: Int] = [:]
        for month in 1...12 {
            monthCounts[month] = dives.filter {
                calendar.component(.year, from: $0.calendarDate) == selectedYear &&
                calendar.component(.month, from: $0.calendarDate) == month
            }.count
        }
        cachedMonthDiveCounts = monthCounts
    }

    // Days in a given month of the selected year
    private func daysInMonth(_ month: Int) -> [Date] {
        guard let start = calendar.date(from: DateComponents(year: selectedYear, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: start)
        else { return [] }

        return range.compactMap { day in
            calendar.date(from: DateComponents(year: selectedYear, month: month, day: day))
        }
    }

    // Leading empty slots for a month (Mon=0 ... Sun=6)
    private func leadingEmptyDays(for month: Int) -> Int {
        guard let first = calendar.date(from: DateComponents(year: selectedYear, month: month, day: 1)) else { return 0 }
        let weekday = calendar.component(.weekday, from: first)
        return (weekday + 5) % 7
    }

    // Month names — standalone form for use as standalone headers, pinned to Gregorian to match the grid calendar
    private var allMonthNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar(identifier: .gregorian)
        return formatter.standaloneMonthSymbols.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.dives.isEmpty && !selectedDiver.isEmpty && filteredDives.isEmpty {
                    NoEntriesForDiverView(
                        title: DiverFilter.noDivesTitle(for: selectedDiver),
                        description: DiverFilter.noDivesDescription(for: selectedDiver)
                    )
                } else if !statsReady {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 20) {
                            yearSelector
                            #if os(macOS)
                            // The Mac sheet is wide: summary and legend share one line (falling
                            // back to the stacked iOS layout), and the months sit side by side,
                            // as many per row as fit at a readable width (usually two).
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 20) {
                                    yearSummary
                                        .frame(maxWidth: .infinity)
                                    legend
                                        .frame(maxWidth: .infinity)
                                }
                                VStack(spacing: 20) {
                                    yearSummary
                                    legend
                                }
                            }

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                                monthSections
                            }
                            #else
                            yearSummary
                            legend

                            monthSections
                            #endif

                            Spacer(minLength: 40)
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Calendar")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .background(AppBackground().ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
                DiverFilterToolbar.sheetItem(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver)
            }
            .task(id: "\(store.dives.count):\(selectedDiver):\(statsVersion):\(store.liveDives.reduce(into: 0) { $0 += Int($1.timestamp.timeIntervalSinceReferenceDate) })") {
                recomputeAllStats(filteredDives)
            }
            .onChange(of: store.cachedSummaries) { _, _ in
                statsVersion += 1
            }
            .diverFilterReset(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver)
            .onChange(of: selectedYear) {
                recomputeYearStats(filteredDives)
            }
            .sheet(isPresented: $showDaySheet, onDismiss: {
                selectedDay = nil
                selectedDayDives = []
            }) {
                if let day = selectedDay {
                    DayDivesSheetView(day: day, dives: selectedDayDives, diverFilter: selectedDiver)
                        .standardSheetPresentation()
                }
            }
        }
    }

    // MARK: - Year Selector

    private var yearSelector: some View {
        HStack(spacing: 16) {
            Button {
                if let prev = cachedAvailableYears.first(where: { $0 < selectedYear }) {
                    withAnimation(.spring(response: 0.3)) { selectedYear = prev; selectedDay = nil; selectedDayDives = [] }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(cachedAvailableYears.contains(where: { $0 < selectedYear }) ? .cyan : .secondary)
                    .padding(8)
                    .contentShape(Rectangle())
                    // padding(8) around a 16 × 21 pt glyph only reaches 32 × 37 pt. The row has
                    // 16 pt spacing to the (non-interactive) year label and 16 pt of scroll-view
                    // padding leading, and the next chevron is a full year label away, so 8 pt
                    // horizontally / 4 pt vertically is free. 48 × 45 pt.
                    .tapTargetInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
            }
            .accessibilityLabel(Text("Previous Year"))
            .borderlessButton()

            Text(String(selectedYear))
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(.primary)
                .frame(minWidth: 80)

            Button {
                if let next = cachedAvailableYears.last(where: { $0 > selectedYear }) {
                    withAnimation(.spring(response: 0.3)) { selectedYear = next; selectedDay = nil; selectedDayDives = [] }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(cachedAvailableYears.contains(where: { $0 > selectedYear }) ? .cyan : .secondary)
                    .padding(8)
                    .contentShape(Rectangle())
                    // Mirror of the previous-year chevron: 16 pt to the year label leading and an
                    // empty Spacer trailing, so 8 pt each way stays clear of the streak chip.
                    // 48 × 45 pt.
                    .tapTargetInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
            }
            .accessibilityLabel(Text("Next Year"))
            .borderlessButton()

            Spacer()

            if cachedCurrentStreak > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(.orange)
                    Text(verbatim: cachedCurrentStreak == 1
                        ? NSLocalizedString("1 day", bundle: .forAppLanguage(), value: "1 day", comment: "Singular day count (days since the last maintenance service, current dive streak)")
                        : String(format: NSLocalizedString("%@ days", bundle: .forAppLanguage(), value: "%@ days", comment: "Plural day count (days since the last maintenance service, current dive streak), pre-formatted with locale grouping separator"), Double(cachedCurrentStreak).localizedString(decimals: 0)))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.orange.opacity(0.15)))
            }
        }
    }

    // MARK: - Year Summary

    private var yearSummary: some View {
        HStack(spacing: 0) {
            CalHeatStat(
                value: Double(cachedYearDiveCount).localizedString(decimals: 0),
                label: "Dives",
                icon: "bubbles.and.sparkles",
                color: .cyan
            )
            Divider().frame(height: 36).background(Color.primary.opacity(0.1))
            CalHeatStat(
                value: formattedMinutes(cachedYearDiveMinutes, locale: locale),
                label: "Time",
                icon: "clock.fill",
                color: .green
            )
            Divider().frame(height: 36).background(Color.primary.opacity(0.1))
            CalHeatStat(
                value: Double(cachedYearUniqueSites).localizedString(decimals: 0),
                label: "Sites",
                icon: "mappin.circle.fill",
                color: .orange
            )
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.platformSecondaryBackground))
    }

    // MARK: - Legend

    private var legend: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("Less")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(heatColor(level: level, maxLevel: 4))
                        .frame(width: 16, height: 16)
                }

                Text("More")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(.cyan, lineWidth: 1.5)
                        .frame(width: 16, height: 16)
                    Text("Today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                ForEach(1..<5, id: \.self) { count in
                    HStack(spacing: 3) {
                        HStack(spacing: 2) {
                            ForEach(0..<count, id: \.self) { _ in
                                Circle()
                                    .fill(Color.primary.opacity(0.9))
                                    .frame(width: 4, height: 4)
                            }
                        }
                        Text("\(count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.9))
                        .frame(width: 18, height: 4)
                    Text("5+")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
        }
    }

    // MARK: - Month Section

    /// Month-by-month calendar grids, January to December (months with no days are skipped).
    @ViewBuilder
    private var monthSections: some View {
        let weekdays = weekdaySymbols
        let monthNames = allMonthNames
        ForEach(1...12, id: \.self) { month in
            let days = daysInMonth(month)
            let monthDiveCount = cachedMonthDiveCounts[month] ?? 0

            if !days.isEmpty {
                monthSection(month: month, days: days, diveCount: monthDiveCount, weekdays: weekdays, monthName: monthNames[month - 1])
            }
        }
    }

    private func monthSection(month: Int, days: [Date], diveCount: Int, weekdays: [String], monthName: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Month header
            HStack(alignment: .firstTextBaseline) {
                Text(monthName)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(.primary)

                if diveCount > 0 {
                    let label = diveCount == 1
                        ? NSLocalizedString("1 dive", bundle: .forAppLanguage(), comment: "Single dive count in calendar heatmap month header")
                        : String(format: NSLocalizedString("%lld dives", bundle: .forAppLanguage(), comment: "Multiple dives count in calendar heatmap month header"), diveCount)
                    Text(verbatim: label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.cyan.opacity(0.15)))
                }

                Spacer()
            }
            .padding(.horizontal, 4)

            // Weekday header row
            LazyVGrid(columns: monthColumns, spacing: 2) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(index >= 5 ? Color.cyan.opacity(0.5) : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                }
            }

            // Day grid
            let offset = leadingEmptyDays(for: month)
            // 20 m in the display unit, read once per month rather than in every cell.
            let shallowDepthLimit = UserPreferences.shared.depthUnit.convert(20)

            LazyVGrid(columns: monthColumns, spacing: 2) {
                // Leading blank cells
                ForEach(0..<offset, id: \.self) { _ in
                    Color.clear
                        .frame(height: 36)
                }

                // Day cells
                ForEach(days, id: \.self) { day in
                    let divesOnDay = cachedDivesByDay[day] ?? []
                    let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
                    let isToday = calendar.isDateInToday(day)
                    let dayNumber = calendar.component(.day, from: day)

                    CalendarDayCell(
                        dayNumber: dayNumber,
                        divesCount: divesOnDay.count,
                        // Compared in the display unit: raw maxDepth is in each dive's own
                        // imported unit (metres or feet).
                        isShallow: (divesOnDay.map(\.displayMaxDepth).max() ?? 0) < shallowDepthLimit,
                        isSelected: isSelected,
                        isToday: isToday
                    )
                    .onTapGesture {
                        if !divesOnDay.isEmpty {
                            selectedDay = day
                            selectedDayDives = divesOnDay
                            showDaySheet = true
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(Text(day, format: .dateTime.day().month().year().locale(locale)))
                    .accessibilityValue(divesOnDay.isEmpty ? Text(verbatim: "") : Text(verbatim: String(format: NSLocalizedString("%lld dive", bundle: .forAppLanguage(), comment: "Number of dives logged on a calendar day, read by VoiceOver"), divesOnDay.count)))
                    .accessibilityAddTraits(divesOnDay.isEmpty ? [] : .isButton)
                    // onTapGesture isn't reliably fired by VoiceOver's activate
                    // gesture; this makes double-tap open the day's dives.
                    .accessibilityAction {
                        if !divesOnDay.isEmpty {
                            selectedDay = day
                            selectedDayDives = divesOnDay
                            showDaySheet = true
                        }
                    }
                }

                #if os(macOS)
                // Months sit side by side on the Mac: pad every month to six week rows
                // (42 cells) so all month cards have the same height and line up.
                ForEach(0..<max(0, 42 - offset - days.count), id: \.self) { _ in
                    Color.clear
                        .frame(height: 36)
                        .accessibilityHidden(true)
                }
                #endif
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.platformSecondaryBackground)
        )
    }

    // MARK: - Helpers

    private func heatColor(level: Int, maxLevel: Int) -> Color {
        switch level {
        case 0: return Color(.systemFill)
        case 1: return Color.blue.opacity(0.3)
        case 2: return Color.blue.opacity(0.55)
        case 3: return Color.cyan.opacity(0.75)
        default: return Color.cyan
        }
    }
}

// MARK: - Day Dives Sheet

struct DayDivesSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(DiveStore.self) private var store

    let day: Date
    let dives: [Dive]
    let diverFilter: String

    private var numberMap: [PersistentIdentifier: Int] {
        let numbering = diverFilter.isEmpty
            ? store.liveDives
            : store.liveDives.filter { $0.diverName == diverFilter }
        let total = numbering.count
        return Dictionary(uniqueKeysWithValues: numbering.enumerated().map {
            ($0.element.persistentModelID, total - $0.offset)
        })
    }

    private var formattedDay: String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "EEEEddMMMMyyyy", options: 0, locale: locale)
        return formatter.string(from: day)
    }

    var body: some View {
        // Built once per redraw, not once per row: it numbers every dive of the logbook.
        let numbers = numberMap
        NavigationStack {
            List {
                ForEach(dives) { dive in
                    NavigationLink(destination: DiveDetailView(dive: dive, diveNumber: numbers[dive.persistentModelID] ?? 0).closeSheetButtonOnMac { dismiss() }) {
                        DiveRowView(
                            summary: DiveSummary(from: dive, hasFish: !(dive.seenFish?.isEmpty ?? true), hasPhotos: store.cachedDivesWithPhotos.contains(dive.id)),
                            diveNumber: numbers[dive.persistentModelID] ?? 0
                        )
                    }
                    .listRowBackground(Color.primary.opacity(0.07))
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground().ignoresSafeArea())
            #if os(iOS)
            .listStyle(.plain)
            #endif
            .navigationTitle(formattedDay)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
            }
        }
    }
}

// MARK: - Calendar Day Cell

struct CalendarDayCell: View {
    let dayNumber: Int
    let divesCount: Int
    /// The day's deepest dive is shallower than 20 m (65.6 ft).
    let isShallow: Bool
    let isSelected: Bool
    let isToday: Bool

    private var fillColor: Color {
        if divesCount == 0 { return Color.clear }
        if divesCount == 1 && isShallow { return Color.blue.opacity(0.35) }
        if divesCount == 1 { return Color.blue.opacity(0.6) }
        if divesCount == 2 { return Color.cyan.opacity(0.7) }
        return Color.cyan
    }

    private var textColor: Color {
        if isToday { return .cyan }
        if divesCount > 0 { return .white }
        return .secondary
    }

    var body: some View {
        ZStack {
            // Background fill for dive days
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)

            // Today ring
            if isToday {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.cyan, lineWidth: 1.5)
            }

            // Selection ring
            if isSelected {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.white, lineWidth: 2)
            }

            // Day number + dive indicator
            VStack(spacing: 1) {
                Text("\(dayNumber)")
                    .font(.system(size: 13, weight: divesCount > 0 || isToday ? .bold : .regular, design: .rounded))
                    .foregroundStyle(textColor)

                if divesCount >= 5 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.9))
                        .frame(width: 18, height: 4)
                } else if divesCount > 0 {
                    HStack(spacing: 2) {
                        ForEach(0..<min(divesCount, 4), id: \.self) { _ in
                            Circle()
                                .fill(Color.primary.opacity(0.9))
                                .frame(width: 4, height: 4)
                        }
                    }
                }
            }
        }
        .frame(height: 36)
        .scaleEffect(isSelected ? 1.08 : 1.0)
        .animation(.spring(response: 0.25), value: isSelected)
    }
}

// MARK: - Calendar Stat Cell

struct CalHeatStat: View {
    let value: String
    let label: LocalizedStringKey
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title3).foregroundStyle(color)
            Text(value)
                .font(.system(.body, design: .rounded).weight(.black))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
