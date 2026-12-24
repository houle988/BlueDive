import SwiftUI

// MARK: - Dive Picker

/// The pieces shared by the sheets that pick dives from the dive list (Merge Dives, Edit
/// Multiple Dives), so both look and search the same way: titled cards, a search field and a
/// card-style row per dive.
enum DivePicker {
    /// "1 dive", "1,234 dives" (with the region's thousands separator).
    static func diveCountText(_ count: Int) -> String {
        switch count {
        case 0:
            return NSLocalizedString("0 dives", bundle: .forAppLanguage(), value: "0 dives", comment: "Zero dive count.")
        case 1:
            return NSLocalizedString("1 dive", bundle: .forAppLanguage(), value: "1 dive", comment: "Single dive count")
        default:
            return String(format: NSLocalizedString("%@ dives", bundle: .forAppLanguage(), value: "%@ dives", comment: "Plural dive count goal label"),
                          Double(count).localizedString(decimals: 0))
        }
    }

    /// Whether a dive matches the search: its site name, location, country or dive number
    /// (everything its row shows but the date).
    static func matches(_ search: DiveSearch, siteName: String, location: String, country: String?,
                        diveNumber: Int?) -> Bool {
        siteName.localizedCaseInsensitiveContains(search.text)
            || location.localizedCaseInsensitiveContains(search.text)
            || (country?.localizedCaseInsensitiveContains(search.text) ?? false)
            || search.matchesNumber(diveNumber)
    }

    /// The row's place: the location (left out when unknown), then the country.
    static func place(location: String, country: String?) -> String {
        let location = location.trimmingCharacters(in: .whitespaces)
        // The same rule as the dive list rows, the dive page and the PDF, which also leave out
        // "Inconnu" (French for Unknown, a value kept since the app's first version) and the
        // translated "Unknown": neither is a place.
        let isUnknown = location == "Inconnu"
            || location == NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), value: "Unknown", comment: "")
        return [isUnknown ? "" : location, (country ?? "").trimmingCharacters(in: .whitespaces)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

// MARK: - Search Cache

/// Remembers the dives a search matched, so a redraw (e.g. a tap that selects a dive) does not
/// search every dive again: the search runs only when the text or the listed dives change.
/// Kept in `@State`; reading it never triggers a redraw.
///
/// With reference items (Merge Dives' `Dive`s), a dive edited in place, e.g. renamed on another
/// device while the sheet is open, leaves the list unchanged, so the result is kept until the
/// text changes (accepted: the list is open for a short task). Value items (`DiveSummary`) change
/// the list and are searched again.
final class DivePickerSearchCache<Item: Equatable> {
    private var items: [Item] = []
    private var query = ""
    private var result: [Item] = []

    /// The items the trimmed `query` matches (all of them when it is empty).
    func shown(_ items: [Item], query: String, matches: (DiveSearch, Item) -> Bool) -> [Item] {
        guard !query.isEmpty else { return items }
        // Comparing an unchanged list is immediate: arrays sharing their storage compare equal
        // without reading their elements.
        if query == self.query, items == self.items { return result }
        let search = DiveSearch(query)
        result = items.filter { matches(search, $0) }
        self.items = items
        self.query = query
        return result
    }
}

// MARK: - Card

/// A titled card: an icon and a title, an optional trailing caption (e.g. a dive count), then
/// the content.
struct DivePickerCard<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var caption: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(.cyan)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                if let caption {
                    Text(verbatim: caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            content
        }
        .padding()
        // The shadow is the background shape's only, so it is not recomputed from every row as
        // the dives scroll.
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.platformTertiaryBackground)
                .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
        )
    }
}

// MARK: - Search

/// The search field above the dives, with a clear button.
struct DivePickerSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search dives…", text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .platformTextInputAutocapitalization(PlatformTextInputAutocapitalizationType.never)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .borderlessButton()
                .accessibilityLabel(Text("Clear"))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.platformSecondaryBackground)
        )
    }
}

/// Shown in place of the dives when the search matches none.
struct DivePickerNoMatches: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("No matching dives")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

// MARK: - Row

/// One dive: its country's flag (or a slot number) in a circle, its number and site, then its
/// place, then its start and duration (as the dive list rows). A selected row is outlined and checked.
struct DivePickerRow: View {
    let country: String?
    let diveNumber: Int?
    let siteName: String
    /// From `DivePicker.place(location:country:)`.
    let place: String
    /// From `DiveSummary.startText` (the dive list's format, in the dive's clock time).
    let start: String
    let duration: String
    let marker: DivePickerRowContent.Marker
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                DivePickerRowContent(country: country, diveNumber: diveNumber, siteName: siteName,
                                     place: place, start: start, duration: duration,
                                     marker: marker, isSelected: isSelected)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.cyan)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .background(isSelected ? Color.cyan.opacity(0.15) : Color.platformSecondaryBackground)
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.cyan : Color.clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
            // One VoiceOver label per row (number, site, place, start, duration). The button
            // stays the element, so VoiceOver's activate toggles it.
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What a dive picker row shows of its dive (the circle and the text), also the header of a
/// dive's Options sheet, so both describe a dive the same way.
struct DivePickerRowContent: View {
    /// What the circle shows.
    enum Marker {
        case flag
        /// A slot number (Merge Dives' first and second dive).
        case number(Int)
    }

    let country: String?
    let diveNumber: Int?
    let siteName: String
    let place: String
    let start: String
    let duration: String
    let marker: Marker
    var isSelected = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            markerCircle

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let diveNumber {
                        Text(verbatim: "#" + Double(diveNumber).localizedString(decimals: 0))
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.bold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.2))
                            .foregroundStyle(Color.readableCyan)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .layoutPriority(1)
                    }

                    Text(verbatim: siteName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? .cyan : .primary)
                        .lineLimit(1)
                }

                // The place on its own line, then the start and the duration, as the dive
                // list's rows show them.
                Group {
                    if !place.isEmpty {
                        Text(verbatim: place)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: start)
                            // At the accessibility text sizes the start wraps instead of losing
                            // its time.
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        Text(verbatim: "•")
                            .accessibilityHidden(true)
                        Text(verbatim: duration)
                            .layoutPriority(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            // Takes the row's free width, so the place line uses all of it.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var markerCircle: some View {
        let resolved = CountryLookup.resolve(country)
        return ZStack {
            Circle()
                .fill(isSelected ? Color.cyan.opacity(0.15) : resolved.color.opacity(0.15))
                .frame(width: 44, height: 44)
            switch marker {
            case .flag:
                Text(verbatim: resolved.flag)
                    .font(.system(size: 24))
                    // The country is already read in the place text.
                    .accessibilityHidden(true)
            case .number(let number):
                Text(verbatim: Double(number).localizedString(decimals: 0))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.cyan)
            }
        }
    }
}
