import SwiftUI

// MARK: - Dive Row View

/// The mark after a dive's start time when its import time zone is not recorded (a dive saved
/// before BlueDive recorded it, read in this device's zone; Review Older Dive Times records it).
enum MissingTimeZoneMark {
    /// A small orange clock with a question mark, read by VoiceOver as "Time zone missing".
    static var text: Text {
        Text(Image(systemName: "clock.badge.questionmark"))
            .foregroundStyle(.orange)
            .accessibilityLabel(Text("Time zone missing"))
    }

    /// The formatted start time, followed by the mark when the zone is not recorded. One Text,
    /// so the mark moves and truncates with the date.
    static func date(_ formatted: String, recorded: Bool) -> Text {
        recorded ? Text(verbatim: formatted) : Text(verbatim: formatted + " ") + text
    }
}

struct DiveRowView: View {
    let summary: DiveSummary
    let diveNumber: Int   // fallback when diveNumber is nil
    /// The "›" of a row that opens a page (the main dive list), drawn after the stacked row only:
    /// a one-line row has none, so its columns stay under the header. iOS only: macOS rows,
    /// like its lists, draw no chevron, so it is ignored there.
    var showsChevron = false
    /// The main dive list's selection on iPad (nil elsewhere): while its profile preview is
    /// shown, a first tap only selects a row, so only the selected row (which a tap opens)
    /// shows the "›".
    var chevronSelection: DiveListSelection? = nil
    private let prefs = UserPreferences.shared
    @Environment(\.locale) private var locale
    @Environment(OneLineRowsLayout.self) private var oneLineLayout: OneLineRowsLayout?
    /// Wide-window layouts (macOS; iPad at regular width): see `WideWindowLayout`.
    private var wideWindow = WideWindowLayout()

    /// Whether the one-line row is tried before the stacked one: on macOS, and on iPad in a
    /// wide window (regular width). iPhone, and iPad in a narrow window, keep the stacked row.
    private var usesOneLineRows: Bool {
        wideWindow.isActive
    }

    var body: some View {
        #if os(macOS)
        // The Mac window is wide: one line with every value in a fixed-width column so the
        // rows line up, falling back to the stacked iOS row when the window is too narrow.
        // Each version tells the main dive list which one is shown, so its column header row is
        // only there with one-line rows (`OneLineRowsLayout`; nil in other lists).
        ViewThatFits(in: .horizontal) {
            wideRow
                .reportsOneLine(true, to: oneLineLayout)
                .reportsRowContentWidth(to: oneLineLayout)
            stackedRow
                // macOS ignores a List row's vertical insets: without this the stacked row
                // touches the separators (iOS pads every row itself).
                .padding(.vertical, 8)
                .reportsOneLine(false, to: oneLineLayout)
        }
        .accessibilityElement(children: .combine)
        #else
        if usesOneLineRows {
            // As on macOS: one line in columns when the row is wide enough, else the stacked row.
            ViewThatFits(in: .horizontal) {
                wideRow
                    .reportsOneLine(true, to: oneLineLayout)
                    .reportsRowContentWidth(to: oneLineLayout)
                stackedRowWithChevron
                    .reportsOneLine(false, to: oneLineLayout)
            }
            .accessibilityElement(children: .combine)
        } else {
            stackedRowWithChevron
                .accessibilityElement(children: .combine)
        }
        #endif
    }

    #if os(iOS)
    /// The stacked row, with the "›" when the row opens a page (`showsChevron`).
    @ViewBuilder
    private var stackedRowWithChevron: some View {
        if showsChevron {
            HStack(spacing: 8) {
                stackedRow
                DiveRowChevron(selection: chevronSelection, summaryID: summary.id)
            }
        } else {
            stackedRow
        }
    }
    #endif

    /// Number, flag and badges (centred), then site / duration + surface interval / location /
    /// date / gas stacked, depth trailing.
    private var stackedRow: some View {
        HStack(alignment: .top, spacing: 15) {
            // Centred like the depth, so it stays balanced whatever the number of text lines.
            diveIcon
                .frame(maxHeight: .infinity, alignment: .center)
            VStack(alignment: .leading, spacing: 4) {
                diveTitle(lineLimit: 2)
                diveDetails
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            depthInfo
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One line (macOS, wide iPad): number, flag, site + location, date, duration, surface interval,
    /// gas, depth and badges, each in its own fixed-width column (`DiveListColumns`, shared
    /// with `DiveListColumnHeader` so the labels stay over their values).
    private var wideRow: some View {
        HStack(spacing: DiveListColumns.spacing) {
            numberBadge
                // One line: a number with a grouping separator ("#10,000") at the largest text
                // sizes shrinks a little to fit the fixed column instead of wrapping. The
                // stacked row (iPhone) keeps its own layout.
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: DiveListColumns.number, alignment: .leading)

            flagCircle(diameter: DiveListColumns.flag, fontSize: 18)

            VStack(alignment: .leading, spacing: 2) {
                diveTitle(lineLimit: 1)
                locationLine
                    .lineLimit(1)
            }
            .frame(minWidth: DiveListColumns.site, idealWidth: DiveListColumns.site,
                   maxWidth: .infinity, alignment: .leading)

            dateText
                .lineLimit(1)
                .frame(width: DiveListColumns.date, alignment: .leading)

            durationBadge
                .frame(width: DiveListColumns.duration, alignment: .leading)

            // ZStack, not Group: a Group's frame applies to its children, so with no surface
            // interval the column would vanish and shift the columns before it.
            ZStack {
                if hasSurfaceInterval {
                    surfaceIntervalBadge
                }
            }
            .frame(width: DiveListColumns.surfaceInterval, alignment: .leading)

            gasText
                .frame(width: DiveListColumns.gas, alignment: .leading)

            depthInfo
                .monospacedDigit()
                .frame(width: DiveListColumns.depth, alignment: .trailing)

            mediaBadges
                .fixedSize()
                .frame(width: DiveListColumns.media, alignment: .leading)
        }
        // Breathing room between the dense one-line rows.
        .padding(.vertical, 8)
        .oneLineRowWidth(columnsWidth: DiveListColumns.rowWidth)
    }

    private var diveIcon: some View {
        VStack(spacing: 4) {
            numberBadge
            flagCircle(diameter: 44, fontSize: 24)
            mediaBadges
        }
    }

    private var numberBadge: some View {
        Text(verbatim: "#" + Double(summary.diveNumber ?? diveNumber).localizedString(decimals: 0))
            .font(.system(.caption, design: .monospaced))
            .fontWeight(.bold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.cyan.opacity(0.2))
            .foregroundStyle(Color.readableCyan)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func flagCircle(diameter: CGFloat, fontSize: CGFloat) -> some View {
        let resolved = resolvedFlag
        return ZStack {
            Circle()
                .fill(resolved.color.opacity(0.15))
                .frame(width: diameter, height: diameter)

            Text(resolved.flag)
                .font(.system(size: fontSize))
                .accessibilityHidden(true)
        }
    }

    private var mediaBadges: some View {
        HStack(spacing: 4) {
            if summary.hasFish {
                Image(systemName: "fish.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.teal)
                    .accessibilityLabel(Text("Has marine life sightings"))
            }
            if summary.hasPhotos {
                Image(systemName: "camera.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .accessibilityLabel(Text("Has photos"))
            }
        }
    }
    
    /// Returns the emoji flag and accent colour for the dive's country
    private var resolvedFlag: (flag: String, color: Color) {
        CountryLookup.resolve(summary.siteCountry)
    }

    private func diveTitle(lineLimit: Int) -> some View {
        Text(summary.siteName)
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(lineLimit)
    }

    private var diveDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Duration + surface interval badges
            HStack(spacing: 6) {
                durationBadge

                if hasSurfaceInterval {
                    surfaceIntervalBadge
                }
            }
            
            // Location and Country
            locationLine
            
            dateText

            // Gases used, under the date
            if !summary.gasNames.isEmpty {
                gasText
            }
        }
    }

    /// Gases used on the dive, e.g. "Trimix + Nitrox" (empty when the dive has no tanks).
    private var gasText: some View {
        Text(verbatim: summary.displayGasNames)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var hasSurfaceInterval: Bool {
        !summary.surfaceInterval.isEmpty && summary.surfaceInterval != "0h 00m"
    }

    private var durationBadge: some View {
        Text(summary.shortFormattedDuration)
            .font(.system(.caption2, design: .monospaced))
            .fontWeight(.semibold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.green.opacity(0.2))
            .foregroundStyle(Color.readableGreen)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var surfaceIntervalBadge: some View {
        Text(summary.displaySurfaceInterval)
            .font(.system(.caption2, design: .monospaced))
            .fontWeight(.semibold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.2))
            .foregroundStyle(Color.readableOrange)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var locationLine: some View {
        HStack(spacing: 4) {
            if summary.hasGPSCoordinates {
                Image(systemName: "location.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Has GPS coordinates"))
            }

            locationText
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var dateText: some View {
        MissingTimeZoneMark.date(summary.formattedStart(locale: locale), recorded: summary.importUTCOffsetSeconds != nil)
            .font(.caption)
            .foregroundStyle(.gray)
            .helpOnMac(summary.importUTCOffsetSeconds == nil ? Text("Time zone missing") : nil)
    }
    
    private var locationText: Text {
        if let country = summary.siteCountry, !country.isEmpty {
            // If both location and country exist, combine them
            if !summary.location.isEmpty && summary.location != "Inconnu" && summary.location != NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), comment: "") {
                return Text(verbatim: "\(summary.location), \(country)")
            }
            // If only country exists
            return Text(verbatim: country)
        }
        // If only location exists
        if !summary.location.isEmpty && summary.location != "Inconnu" && summary.location != NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), comment: "") {
            return Text(verbatim: summary.location)
        }
        // Fallback
        return Text("Unknown location")
    }
    
    private var depthInfo: some View {
        let depthValue = summary.displayMaxDepth
        let depthSymbol = prefs.depthUnit.symbol
        return Text(verbatim: depthValue.localizedString(decimals: 1) + depthSymbol)
            .fontWeight(.bold)
            .foregroundStyle(.primary)
    }
}

// MARK: - Dive List Columns (macOS, wide iPad)

/// Column widths of the one-line dive row (macOS, wide iPad), shared by `DiveRowView` and
/// `DiveListColumnHeader` so the header labels stay aligned with the values.
enum DiveListColumns {
    static let spacing: CGFloat = 12
    static let number: CGFloat = 76
    static let media: CGFloat = 48
    static let flag: CGFloat = 32
    /// Minimum (and ideal) width of the flexible site column.
    static let site: CGFloat = 180
    static let date: CGFloat = 170
    static let duration: CGFloat = 70
    static let surfaceInterval: CGFloat = 120
    static let gas: CGFloat = 120
    static let depth: CGFloat = 100

    /// Width of the one-line row: every column plus the spacing between them (1 012 pt).
    static let rowWidth: CGFloat = number + flag + site + date + duration + surfaceInterval
        + gas + depth + media + spacing * 8
}

/// Column labels over the one-line dive rows (macOS, wide iPad), pinned above the list with
/// `pinnedColumnHeader`, which shows them only while the rows are one-line (`OneLineRowsLayout`).
struct DiveListColumnHeader: View {
    var body: some View {
        ColumnHeaderRowContent { labels }
    }

    private var labels: some View {
        HStack(spacing: DiveListColumns.spacing) {
            label(Text("Dive #"), alignment: .leading)
                .frame(width: DiveListColumns.number, alignment: .leading)
            // Wider than the flag; centred, it extends into the spacing on either side.
            label(Text("Country"), alignment: .center)
                .fixedSize()
                .frame(width: DiveListColumns.flag, alignment: .center)

            label(Text("Site"), alignment: .leading)
                .frame(minWidth: DiveListColumns.site, idealWidth: DiveListColumns.site,
                       maxWidth: .infinity, alignment: .leading)
            label(Text("Date"), alignment: .leading)
                .frame(width: DiveListColumns.date, alignment: .leading)
            label(Text("Duration"), alignment: .leading)
                .frame(width: DiveListColumns.duration, alignment: .leading)
            label(Text("Surface Interval"), alignment: .leading)
                .frame(width: DiveListColumns.surfaceInterval, alignment: .leading)
            label(Text("Gas"), alignment: .leading)
                .frame(width: DiveListColumns.gas, alignment: .leading)
            label(Text("Max Depth"), alignment: .trailing)
                .frame(width: DiveListColumns.depth, alignment: .trailing)
            Color.clear.frame(width: DiveListColumns.media, height: 0)
        }
    }

    private func label(_ text: Text, alignment: TextAlignment) -> some View {
        text
            .columnHeaderLabel()
            .multilineTextAlignment(alignment)
    }
}

// MARK: - Stat Mini Box

struct StatMiniBox: View {
    let title: LocalizedStringKey
    let value: String
    let icon: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.system(size: 8))
                .fontWeight(.bold)
                .foregroundStyle(color)
            
            Text(value)
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

#if os(iOS)
/// The "›" after a stacked dive row. Hidden (its space kept, so the row's texts never move)
/// while the profile preview is shown, except on the selected row: a tap there opens the dive,
/// elsewhere it only selects. Its own view, reading the selection itself, so a selection change
/// redraws the chevrons, not the rows.
private struct DiveRowChevron: View {
    let selection: DiveListSelection?
    let summaryID: UUID

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(true)
    }

    private var isShown: Bool {
        guard let selection, selection.isPreviewShown else { return true }
        return selection.diveID == summaryID
    }
}
#endif
