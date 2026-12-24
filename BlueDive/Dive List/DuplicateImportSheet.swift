import SwiftUI

// MARK: - Duplicate Import Models

struct DuplicateImportMatch: Identifiable {
    let id = UUID()
    let parsedIndex: Int
    let incomingDate: Date?
    /// The file's clock offset for `incomingDate` (`BlueDiveGlobalData.importUTCOffsetSeconds`).
    var incomingImportOffset: Int? = nil
    let incomingSiteName: String
    let incomingMaxDepth: Double
    let incomingDuration: Int        // minutes
    let incomingDistanceUnit: String // "meters" or "feet"
    let existing: Dive
    let reason: DuplicateMatchReason
}

enum DuplicateMatchReason: Sendable {
    /// BlueDive SwiftData UUID matched via <id> tag (Path A).
    case sameRecord
    /// BlueDive SwiftData UUID matched via legacy <identifier> fallback — old exports without <id> tag.
    case sameRecordLegacy
    /// Dive computer serial + libdcswift fingerprint both matched (Path B).
    case sameComputerAndFingerprint
    /// Dive computer identifier matched and both device serials confirmed equal (Path C).
    case sameComputerDiveID
    /// Dive computer identifier matched; profile (depth + duration) corroborated it; serial unconfirmed on one side (Path D).
    case sameIdentifierAndProfile
    /// Heuristic: date, depth, and duration all within tolerance; no identifier available.
    case sameDateAndProfile

    var label: String {
        let bundle = Bundle.forAppLanguage()
        switch self {
        case .sameRecord:
            return NSLocalizedString("BlueDive ID", bundle: bundle, value: "BlueDive ID", comment: "Duplicate match reason: BlueDive SwiftData UUID matched via <id> tag")
        case .sameRecordLegacy:
            return NSLocalizedString("Same logbook record (Legacy)", bundle: bundle, value: "Same logbook record (Legacy)", comment: "Duplicate match reason: BlueDive UUID matched via legacy identifier field in old export format")
        case .sameComputerAndFingerprint:
            return NSLocalizedString("Same dive computer & fingerprint", bundle: bundle, value: "Same dive computer & fingerprint", comment: "Duplicate match reason: dive computer serial and dive fingerprint both matched")
        case .sameComputerDiveID:
            return NSLocalizedString("Same dive ID & serial", bundle: bundle, value: "Same dive ID & serial", comment: "Duplicate match reason: dive identifier matched and both device serials confirmed equal")
        case .sameIdentifierAndProfile:
            return NSLocalizedString("Same dive ID & profile", bundle: bundle, value: "Same dive ID & profile", comment: "Duplicate match reason: dive identifier matched and depth/duration profile corroborated it")
        case .sameDateAndProfile:
            return NSLocalizedString("Same date, depth and duration", bundle: bundle, value: "Same date, depth and duration", comment: "Duplicate match reason: heuristic match on date, depth and duration")
        }
    }

    var icon: String {
        switch self {
        case .sameRecord:                 return "doc.badge.checkmark"
        case .sameRecordLegacy:           return "clock.badge.checkmark"
        case .sameComputerAndFingerprint: return "wave.3.right.circle"
        case .sameComputerDiveID:         return "barcode.viewfinder"
        case .sameIdentifierAndProfile:   return "number.square"
        case .sameDateAndProfile:         return "calendar.badge.clock"
        }
    }
}

// MARK: - Match Confidence

extension DuplicateMatchReason {
    enum Confidence { case high, medium, low }

    var confidence: Confidence {
        switch self {
        case .sameRecord, .sameRecordLegacy, .sameComputerAndFingerprint: return .high
        case .sameComputerDiveID, .sameIdentifierAndProfile:              return .medium
        case .sameDateAndProfile:                                          return .low
        }
    }

    var tintColor: Color {
        switch confidence {
        case .high:   return .green
        case .medium: return .orange
        case .low:    return .red
        }
    }
}

extension DuplicateMatchReason.Confidence {
    /// Spoken alternative to the colour-only confidence cue (green/orange/red) on duplicate-match rows.
    var accessibilityLabel: String {
        let bundle = Bundle.forAppLanguage()
        switch self {
        case .high:
            return NSLocalizedString("High confidence match", bundle: bundle, value: "High confidence match", comment: "Accessibility label describing the confidence level of a detected duplicate dive")
        case .medium:
            return NSLocalizedString("Medium confidence match", bundle: bundle, value: "Medium confidence match", comment: "Accessibility label describing the confidence level of a detected duplicate dive")
        case .low:
            return NSLocalizedString("Low confidence match", bundle: bundle, value: "Low confidence match", comment: "Accessibility label describing the confidence level of a detected duplicate dive")
        }
    }
}

// MARK: - Duplicate Import Sheet

struct DuplicateImportSheet: View {

    let totalCount: Int
    let duplicates: [DuplicateImportMatch]
    let parsedDives: [BlueDiveGlobalData]
    let fileName: String

    var onSkipDuplicates: () -> Void
    var onImportAll: () -> Void
    var onCancel: () -> Void

    @Environment(\.locale) private var locale
    @State private var showAllDuplicates = false
    @State private var activeFilter: FilterMode = .duplicates

    private enum FilterMode { case duplicates, new }

    private let collapsedRowLimit = 5

    private var uniqueCount: Int { totalCount - duplicates.count }

    private var newDives: [BlueDiveGlobalData] {
        let dupIndices = Set(duplicates.map(\.parsedIndex))
        return parsedDives.indices.filter { !dupIndices.contains($0) }.map { parsedDives[$0] }
    }

    private var visibleDuplicates: [DuplicateImportMatch] {
        if showAllDuplicates || duplicates.count <= collapsedRowLimit {
            return duplicates
        }
        return Array(duplicates.prefix(collapsedRowLimit))
    }

    private var hiddenDuplicateCount: Int {
        max(0, duplicates.count - collapsedRowLimit)
    }

    var body: some View {
        // The standard close button in a toolbar, as in Settings and About; it cancels
        // like the Cancel button at the bottom of the sheet.
        NavigationStack {
            sheetContent
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        closeToolbarButton(action: onCancel)
                            .keyboardShortcut(.escape, modifiers: [])
                    }
                }
        }
    }

    private var sheetContent: some View {
        ZStack {
            AppBackground().ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    headerCard
                    summaryCard
                    diveList
                    actionButtons
                }
                .padding(.horizontal)
                .padding(.vertical, 24)
            }
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: 48, height: 48)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: NSLocalizedString("Duplicates Detected", bundle: .forAppLanguage(), comment: "Header title for the duplicate import sheet"))
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Text(verbatim: NSLocalizedString("Some dives in this file are already in your logbook.", bundle: .forAppLanguage(), comment: "Subtitle explaining that duplicate dives were found in the imported file"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))
    }

    // MARK: - Summary

    private var summaryCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                summaryStat(
                    icon: "doc.fill",
                    color: .cyan,
                    value: Double(totalCount).localizedString(decimals: 0),
                    label: NSLocalizedString("In file", bundle: .forAppLanguage(), comment: "Stat tile: total dives in the imported file")
                )
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { activeFilter = .duplicates }
                } label: {
                    summaryStat(
                        icon: "exclamationmark.triangle.fill",
                        color: .orange,
                        value: Double(duplicates.count).localizedString(decimals: 0),
                        label: NSLocalizedString("Duplicates", bundle: .forAppLanguage(), comment: "Stat tile: number of duplicate dives detected"),
                        isSelected: activeFilter == .duplicates
                    )
                }
                .buttonStyle(.plain)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { activeFilter = .new }
                } label: {
                    summaryStat(
                        icon: "sparkles",
                        color: .green,
                        value: Double(uniqueCount).localizedString(decimals: 0),
                        label: NSLocalizedString("New", bundle: .forAppLanguage(), comment: "Stat tile: number of new dives that are not duplicates"),
                        isSelected: activeFilter == .new
                    )
                }
                .buttonStyle(.plain)
            }
            if !fileName.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(fileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        )
    }

    private func summaryStat(icon: String, color: Color, value: String, label: String, isSelected: Bool = false) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(verbatim: value)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
            }
            Text(verbatim: label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(color.opacity(isSelected ? 0.20 : 0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(isSelected ? color.opacity(0.7) : Color.clear, lineWidth: 1.5)
                )
        )
    }

    // MARK: - Duplicates List

    private var duplicatesList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(verbatim: NSLocalizedString("Already in your logbook", bundle: .forAppLanguage(), comment: "Section header for the list of duplicate dives"))
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                Spacer()
                Text(verbatim: "\(duplicates.count)")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.18)))
            }
            .padding(.horizontal, 4)

            LazyVStack(spacing: 8) {
                ForEach(visibleDuplicates) { match in
                    duplicateRow(match: match)
                }
            }

            if duplicates.count > collapsedRowLimit {
                expandCollapseButton
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        )
    }

    @ViewBuilder
    private var expandCollapseButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                showAllDuplicates.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showAllDuplicates ? "chevron.up" : "chevron.down")
                    .font(.caption.bold())
                    .accessibilityHidden(true)
                if showAllDuplicates {
                    Text(verbatim: NSLocalizedString("Show Less", bundle: .forAppLanguage(), comment: "Button to collapse the expanded duplicate list"))
                } else {
                    Text(verbatim: String(
                        format: NSLocalizedString(
                            "See All (%lld more)",
                            bundle: .forAppLanguage(),
                            comment: "Button to expand the duplicate list, with the count of additional hidden duplicates."
                        ),
                        hiddenDuplicateCount
                    ))
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.3), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func duplicateRow(match: DuplicateImportMatch) -> some View {
        let existing = match.existing
        let depthUnit = (match.incomingDistanceUnit == "feet" ? DepthUnit.feet : DepthUnit.meters).symbol
        let depthString = match.incomingMaxDepth.localizedString(decimals: 1) + " \(depthUnit)"
        let durationString: String = {
            let fmt = NSLocalizedString("%lld min", bundle: .forAppLanguage(), comment: "Duration in minutes")
            return String(format: fmt, match.incomingDuration)
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: match.reason.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(match.reason.tintColor)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.incomingSiteName.isEmpty
                         ? existing.siteName
                         : match.incomingSiteName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(verbatim: (match.incomingDate ?? existing.timestamp)
                            .formatted(.dateTime.day().month().year().hour().minute().locale(locale)
                                .inTimeZone(match.incomingDate == nil ? existing.importTimeZone
                                            : WallClock.zone(offsetSeconds: match.incomingImportOffset) ?? .autoupdatingCurrent)))
                        Text(verbatim: "•")
                        Text(verbatim: depthString)
                        Text(verbatim: "•")
                        Text(verbatim: durationString)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer()
                if let diveNumber = existing.diveNumber {
                    Text(verbatim: "#" + Double(diveNumber).localizedString(decimals: 0))
                        .font(.system(.caption, design: .monospaced).bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.18))
                        .foregroundStyle(Color.readableCyan)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            HStack(spacing: 6) {
                Image(systemName: match.reason.icon)
                    .font(.caption2)
                    .foregroundStyle(match.reason.tintColor.opacity(0.8))
                    .accessibilityLabel(Text(verbatim: match.reason.confidence.accessibilityLabel))
                Text(verbatim: match.reason.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 30)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(match.reason.tintColor.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(match.reason.tintColor.opacity(0.25), lineWidth: 1))
        )
    }

    // MARK: - List Switcher

    @ViewBuilder
    private var diveList: some View {
        if activeFilter == .duplicates {
            duplicatesList
        } else {
            newDivesList
        }
    }

    // MARK: - New Dives List

    private var newDivesList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(verbatim: NSLocalizedString("New dives to import", bundle: .forAppLanguage(), comment: "Section header for the list of new dives that are not yet in the logbook"))
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                Spacer()
                Text(verbatim: Double(uniqueCount).localizedString(decimals: 0))
                    .font(.caption.bold())
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
            }
            .padding(.horizontal, 4)

            if newDives.isEmpty {
                Text(verbatim: NSLocalizedString("No new dives in this file.", bundle: .forAppLanguage(), comment: "Empty state when all dives in the file are already in the logbook"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding()
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(newDives.indices, id: \.self) { i in
                        newDiveRow(newDives[i])
                    }
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.primary.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        )
    }

    private func newDiveRow(_ dive: BlueDiveGlobalData) -> some View {
        let depthUnit = (dive.distanceFormat == "feet" ? DepthUnit.feet : DepthUnit.meters).symbol
        let depthString = dive.maxDepth.localizedString(decimals: 1) + " \(depthUnit)"
        // Same rounding as the stored minutes (30 s rounds up).
        let durationMin = Dive.roundedMinutes(fromSeconds: dive.duration)
        let durationString: String = {
            let fmt = NSLocalizedString("%lld min", bundle: .forAppLanguage(), comment: "Duration in minutes")
            return String(format: fmt, durationMin)
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.green)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: dive.site?.name.isEmpty == false ? dive.site!.name : NSLocalizedString("Unknown site", bundle: .forAppLanguage(), comment: "Fallback site name when an imported dive has no site name"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        if let date = dive.date {
                            // The file's clock time, in its offset when it records one.
                            Text(verbatim: date.formatted(.dateTime.day().month().year().hour().minute().locale(locale)
                                .inTimeZone(WallClock.zone(offsetSeconds: dive.importUTCOffsetSeconds) ?? .autoupdatingCurrent)))
                        }
                        Text(verbatim: "•")
                        Text(verbatim: depthString)
                        Text(verbatim: "•")
                        Text(verbatim: durationString)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.green.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.green.opacity(0.25), lineWidth: 1))
        )
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button(action: onSkipDuplicates) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .accessibilityHidden(true)
                    Text(verbatim: uniqueCount > 0
                         ? NSLocalizedString("Skip Duplicates and Import the Rest", bundle: .forAppLanguage(), comment: "Button: skip duplicate dives and import only new ones")
                         : NSLocalizedString("Skip — Nothing New to Import", bundle: .forAppLanguage(), comment: "Button: skip when all dives in the file are duplicates"))
                        .fontWeight(.bold)
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.green))
            }
            .buttonStyle(.plain)
            .disabled(uniqueCount == 0)
            .opacity(uniqueCount == 0 ? 0.55 : 1)

            Button(action: onImportAll) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down.on.square.fill")
                        .accessibilityHidden(true)
                    Text(verbatim: NSLocalizedString("Import All Anyway", bundle: .forAppLanguage(), comment: "Button: import all dives including duplicates")).fontWeight(.bold)
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange))
            }
            .buttonStyle(.plain)

            Button(action: onCancel) {
                Text(verbatim: NSLocalizedString("Cancel", bundle: .forAppLanguage(), comment: "Button to cancel the duplicate import review"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.primary.opacity(0.07))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }
}
