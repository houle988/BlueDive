import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ImageIO
import QuickLook
#if os(macOS)
import AppKit
#endif

// MARK: - Supporting Views

// MARK: - Dive Sliding Preview (used during swipe-between-dives transition)

struct DiveSlidingPreview: View {
    let dive: Dive
    let diveNumber: Int
    let initialTab: DiveTab

    var body: some View {
        DiveDetailView(dive: dive, sortedDives: [], isSlidePreview: true, initialTab: initialTab, diveNumber: diveNumber)
            .allowsHitTesting(false)
    }
}

struct RatingStarsView: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                Image(systemName: index < rating ? "star.fill" : "star")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
            }
        }
    }
}

/// A sighting in the dive's Marine Life grid, laid out as a photo tile (`PhotoGridTile`): the
/// linked species' image — a fish symbol for a sighting not in the catalogue or a species
/// without an image — with the quantity as a bar at its bottom-leading corner, and the name
/// shown for the sighting below. A tap calls `onOpen` (the dive decides: species page, or the
/// sighting's editor); a long press toggles edit mode, where the remove badge appears.
/// Outside edit mode the quantity is a menu that changes it in place (`onSetQuantity`).
struct SightingGridTile: View {
    let fish: MarineSight
    /// The linked species, if its page can be opened (resolved by the dive, as for the tap).
    let species: Species?
    let isEditing: Bool
    let onOpen: () -> Void
    let onToggleEditing: () -> Void
    let onRemove: () -> Void
    let onSetQuantity: (SightingQuantity) -> Void

    private var quantity: SightingQuantity { SightingQuantity.from(count: fish.count) }

    /// The quantity over the image, 6 pt from its corner: at least half the image's width,
    /// growing with its text up to the image's width less the margins: a menu outside edit
    /// mode (where only the remove badge acts).
    @ViewBuilder
    private func quantityControl(imageWidth: CGFloat) -> some View {
        let minWidth = imageWidth / 2
        let maxWidth = max(minWidth, imageWidth - 12)
        if isEditing {
            // Sized to its content, as the menu sizes it outside edit mode (same bar in both).
            SightingQuantityCapsule(quantity: quantity, minWidth: minWidth, maxWidth: maxWidth, isTall: true)
                .fixedSize()
                .padding(6)
        } else {
            // The 6 pt around the bar, inside the image, is part of the tap target.
            SightingQuantityMenu(quantity: quantity, padding: 6, minWidth: minWidth, maxWidth: maxWidth,
                                 isTall: true, onSet: onSetQuantity)
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 4) {
                Color.clear
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay { SpeciesImageView(species: species, size: nil) }
                    .overlay {
                        // A bar half the image's width (wider when its text needs it), at the
                        // bottom-leading corner.
                        GeometryReader { proxy in
                            quantityControl(imageWidth: proxy.size.width)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(fish.displayName)
                    .font(.subheadline)
                    .fontWeight(.bold)
                    // Two lines reserved, so every tile in a grid row has the same height.
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .onLongPressGesture { onToggleEditing() }
            // One VoiceOver element: the name, then the quantity and its range.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: fish.displayName))
            .accessibilityValue(Text(verbatim: "\(quantity.label), \(quantity.rangeDescription)"))
            .accessibilityHint(species != nil && !isEditing ? Text("Opens species details") : Text(verbatim: ""))
            // In edit mode a linked sighting's tile does nothing (only its remove badge acts).
            .accessibilityAddTraits(isEditing && species != nil ? [] : .isButton)
            .accessibilityAction { onOpen() }
            // Swipe up or down to change the quantity, as the menu does.
            .accessibilityAdjustableAction { direction in
                guard !isEditing else { return }
                let options = SightingQuantity.allCases
                guard let index = options.firstIndex(of: quantity) else { return }
                switch direction {
                case .increment where index < options.count - 1: onSetQuantity(options[index + 1])
                case .decrement where index > 0: onSetQuantity(options[index - 1])
                default: break
                }
            }

            if isEditing {
                Button(action: onRemove) {
                    // Same geometry as the photo badge: 6 pt trailing (half of the 12 pt gap
                    // to the next tile), inward over the tile, and nothing upward. 40 × 34 pt.
                    TapTargetInset(top: 0, leading: 16, bottom: 16, trailing: 6) {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 18))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                    }
                }
                #if os(macOS)
                .buttonStyle(.plain)
                #endif
                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), fish.displayName)))
                .offset(x: 6, y: -6)
                .transition(.scale.combined(with: .opacity))
            }
        }
    }
}

/// A sighting's quantity as a solid capsule ("Few"), readable over an image: compact,
/// sized to its text (list rows), or — a dive's tile — `isTall` (1.5 times the compact height)
/// and at least `minWidth` wide, the text centred. With `maxWidth`, the capsule grows with its
/// text up to that width, then the text shrinks (to 80 %) rather than run past it — the
/// largest accessibility text sizes on a narrow tile.
struct SightingQuantityCapsule: View {
    let quantity: SightingQuantity
    var minWidth: CGFloat?
    var maxWidth: CGFloat?
    var isTall = false
    @Environment(\.colorScheme) private var colorScheme

    // A solid fill that follows the appearance: white with dark text in light mode, near-black
    // with white text in dark mode. Opaque, so every box looks the same whatever image is
    // behind it (a translucent glass took on each photo's colour); a hairline edge keeps it
    // apart from a background of the same tone.
    private var isDark: Bool { colorScheme == .dark }
    private var textColor: Color { isDark ? .white : .black }
    private var fill: Color { isDark ? Color(white: 0.12) : .white }
    private var edge: Color { isDark ? Color.white.opacity(0.2) : Color.black.opacity(0.12) }
    /// Compact: 3 pt above and below the text (about 22 pt high); tall: about 33 pt.
    private var verticalPadding: CGFloat { isTall ? 8.5 : 3 }

    var body: some View {
        Text(quantity.label)
            .font(.caption)
            .fontWeight(.bold)
            .lineLimit(1)
            .minimumScaleFactor(maxWidth == nil ? 1 : 0.8)
            .padding(.horizontal, 7)
            .padding(.vertical, verticalPadding)
            .frame(minWidth: minWidth, maxWidth: maxWidth)
            .foregroundStyle(textColor)
            .background {
                Capsule()
                    .fill(fill)
                    .overlay(Capsule().strokeBorder(edge, lineWidth: 1))
            }
    }
}

/// A sighting's quantity capsule that opens a menu of the four ranges, each with its range on
/// the same line ("Few · 2 to 10", as the ranges read in the sighting editor; one line reads
/// the same on every platform). `padding` around the capsule is part of the tap target.
struct SightingQuantityMenu: View {
    let quantity: SightingQuantity
    var padding: CGFloat = 0
    /// The tile's bar (`SightingQuantityCapsule.minWidth`, `maxWidth`, `isTall`).
    var minWidth: CGFloat?
    var maxWidth: CGFloat?
    var isTall = false
    let onSet: (SightingQuantity) -> Void

    var body: some View {
        Menu {
            Picker("Quantity", selection: Binding(get: { quantity }, set: { onSet($0) })) {
                ForEach(SightingQuantity.allCases, id: \.self) { option in
                    Text(verbatim: "\(option.label) · \(option.rangeDescription)").tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            SightingQuantityCapsule(quantity: quantity, minWidth: minWidth, maxWidth: maxWidth, isTall: isTall)
                .padding(padding)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // The current quantity and its range (a label set by the row replaces the capsule's text).
        .accessibilityValue(Text(verbatim: "\(quantity.label), \(quantity.rangeDescription)"))
    }
}

// MARK: - Detail Card

struct DetailCard: View {
    let title: LocalizedStringKey
    let value: String
    let localizedValue: LocalizedStringKey?
    /// The full sentence behind a short value (e.g. why "— (CCR)"): VoiceOver's hint and the
    /// Mac tooltip. The card keeps the grid's height: nothing is drawn under the value.
    let hint: String?
    let icon: String
    let color: Color

    // Initializer pour String
    init(title: LocalizedStringKey, value: String, hint: String? = nil, icon: String, color: Color) {
        self.title = title
        self.value = value
        self.localizedValue = nil
        self.hint = hint
        self.icon = icon
        self.color = color
    }

    // Initializer pour LocalizedStringKey (respects in-app language override)
    init(title: LocalizedStringKey, localizedValue: LocalizedStringKey, icon: String, color: Color) {
        self.title = title
        self.value = ""
        self.localizedValue = localizedValue
        self.hint = nil
        self.icon = icon
        self.color = color
    }

    // Initializer pour Double avec format
    init(title: LocalizedStringKey, value: Double, specifier: String, unit: String, icon: String, color: Color) {
        self.title = title
        // Parse decimal places from specifier (e.g. "%.1f" → 1) for locale-aware formatting
        let decimals: Int
        if let dotIndex = specifier.firstIndex(of: "."),
           let fIndex = specifier.lastIndex(of: "f"),
           dotIndex < fIndex,
           let d = Int(specifier[specifier.index(after: dotIndex)..<fIndex]) {
            decimals = d
        } else {
            decimals = 1
        }
        self.value = value.localizedString(decimals: decimals) + unit
        self.localizedValue = nil
        self.hint = nil
        self.icon = icon
        self.color = color
    }

    var body: some View {
        if let hint {
            card
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(verbatim: hint))
                .helpOnMac(Text(verbatim: hint))
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading) {
            Label(title, systemImage: icon)
                .font(.system(size: 10))
                .fontWeight(.bold)
                .foregroundStyle(color)
            if let localizedValue {
                Text(localizedValue)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                Text(value)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 15))
    }
}

// MARK: - Dismissible Banner

/// A notice tinted with `color`, with an X that hides it (the caller stores `isDismissed`, e.g.
/// in `@AppStorage` to hide it for good): the dive page's "has moved" banners, the Equipment
/// tab's tank templates and gear groups tip. The content is the banner's own (a button opening
/// a tab, or text with links); the caller adds the outer padding.
struct DismissibleBanner<Content: View>: View {
    let color: Color
    var cornerRadius: CGFloat = 15
    let dismissLabel: Text
    @Binding var isDismissed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack {
            content

            Button {
                withAnimation(.easeInOut(duration: 0.3)) {
                    isDismissed = true
                }
            } label: {
                // A 44 pt tap target (at least: it grows with Dynamic Type). The negative padding
                // keeps it from making the banner taller and keeps the glyph near the trailing edge.
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .borderlessButton()
            .padding(.vertical, -6)
            .padding(.trailing, -10)
            .accessibilityLabel(dismissLabel)
        }
        .padding()
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Dive Gear Row

/// One gear item in a dive's Equipment card: the brand logo or category symbol, the name, its
/// weight and next service date underneath, and the service indicator or "Inactive" trailing.
/// Compact, for the dive page (the main Equipment list's `GearRow` shows the inventory details).
struct DiveGearRow: View {
    let gear: Gear
    @Environment(\.locale) private var locale

    /// "0.54 kg · Service: 12 Mar 2027": the weight in the display unit and the next service date
    /// in the app language, each only when set (empty when neither is).
    private var detailText: String {
        var parts: [String] = []
        if gear.weightContribution > 0 {
            let unit = UserPreferences.shared.weightUnit
            parts.append(unit.formatted(gear.weightContribution,
                                        from: WeightUnit.from(importFormat: gear.weightContributionUnit ?? unit.symbol)))
        }
        if let due = gear.nextServiceDue {
            let date = due.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
            parts.append(String(format: NSLocalizedString("Service: %@", bundle: .forAppLanguage(), value: "Service: %@",
                                                          comment: "A gear item's next service date in a dive's Equipment tab, e.g. Service: 12 Mar 2027"),
                                date))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            GearIconView(manufacturer: gear.manufacturer, category: gear.gearCategory, size: 36)

            // Every row has the height of a two-line name plus a details line (an invisible copy
            // of that layout sizes it, exact at every text size), with the visible text centred in
            // it: a short name or a row without details sits beside the icon, not at the top.
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: " ")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .lineLimit(2, reservesSpace: true)
                    Text(verbatim: " ")
                        .font(.caption)
                        .lineLimit(1, reservesSpace: true)
                }
                .hidden()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(gear.name)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(gear.isInactive ? .secondary : .primary)
                        .lineLimit(2)
                    if !detailText.isEmpty {
                        Text(verbatim: detailText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)

            if gear.isInactive {
                Text("Inactive")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
            } else {
                GearServiceIndicator(gear: gear)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        // The whole row opens the item, not only what is drawn.
        .contentShape(Rectangle())
    }
}

// MARK: - Equipment Info Card

struct EquipmentInfoCard: View {
    let icon: String
    let title: LocalizedStringKey
    let value: String
    let subtitle: LocalizedStringKey
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(color)

                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .lineLimit(2)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(color.opacity(0.15))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(color.opacity(0.3), lineWidth: 1)
        )
    }
}

// MARK: - Format Info Cell

struct FormatInfoCell: View {
    let icon: String
    let label: LocalizedStringKey
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value.uppercased())
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.07)))
    }
}

// MARK: - Modern Form Components (for EditMenuStatsView)

struct MenuSectionHeader: View {
    let title: LocalizedStringKey
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(title)
                .foregroundStyle(color)
        }
        .font(.subheadline)
        .fontWeight(.semibold)
        .textCase(.uppercase)
    }
}

struct MenuTextField: View {
    let label: LocalizedStringKey
    @Binding var text: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 24)
            formTextField(label, text: $text)
                .foregroundStyle(.primary)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .clearButtonTapTarget()
                        .accessibilityLabel(Text("Clear"))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Autocomplete suggestions for the text fields of an edit sheet, built in one pass over the
/// logbook when the sheet opens rather than on every redraw (every keystroke redraws the whole
/// sheet, which would read each field of every dive again). Values are trimmed, de-duplicated
/// regardless of case (the first spelling found is kept) and sorted. A value saved on another
/// device while the sheet is open is suggested from the sheet's next opening.
struct DiveFieldSuggestions {
    private var values: [AnyKeyPath: [String]] = [:]

    init() {}

    /// Skips dives deleted on another device, which `DiveStore.dives` may still briefly hold
    /// (reading their attributes would crash).
    @MainActor
    init(dives: [Dive], fields: [KeyPath<Dive, String>] = [], optionalFields: [KeyPath<Dive, String?>] = []) {
        var seen: [AnyKeyPath: Set<String>] = [:]
        var found: [AnyKeyPath: [String]] = [:]
        func add(_ raw: String?, for field: AnyKeyPath) {
            guard let value = raw?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
                  seen[field, default: []].insert(value.lowercased()).inserted else { return }
            found[field, default: []].append(value)
        }
        for dive in dives where !dive.isDeleted && dive.modelContext != nil {
            for field in fields { add(dive[keyPath: field], for: field) }
            for field in optionalFields { add(dive[keyPath: field], for: field) }
        }
        values = found.mapValues { $0.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    }

    /// The suggestions for one field (empty before the sheet appears or when no dive has a value).
    subscript(_ field: AnyKeyPath) -> [String] { values[field] ?? [] }
}

struct AutocompleteMenuTextField: View {
    let label: LocalizedStringKey
    @Binding var text: String
    let icon: String
    let color: Color
    let suggestions: [String]

    @State private var showSuggestions = false
    @FocusState private var isFocused: Bool
    /// Identifies this field for `keepsSuggestionsAboveKeyboard`.
    @State private var scrollID = UUID()

    private var filtered: [String] {
        guard !text.isEmpty else { return [] }
        return suggestions.filter {
            $0.localizedCaseInsensitiveContains(text) && $0.lowercased() != text.lowercased()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 24)
                formTextField(label, text: $text)
                    .foregroundStyle(.primary)
                    .focused($isFocused)
                    .onChange(of: text) {
                        showSuggestions = isFocused && !filtered.isEmpty
                    }
                    .onChange(of: isFocused) {
                        if isFocused {
                            showSuggestions = !filtered.isEmpty
                        } else {
                            // Delay hiding so button tap can register
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showSuggestions = false
                            }
                        }
                    }
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .clearButtonTapTarget()
                            .accessibilityLabel(Text("Clear"))
                    }
                    .buttonStyle(.plain)
                }
            }
            if showSuggestions && !filtered.isEmpty {
                ForEach(filtered.prefix(4), id: \.self) { suggestion in
                    Button {
                        text = suggestion
                        showSuggestions = false
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(suggestion)
                                .foregroundStyle(.cyan)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                        .padding(.leading, 36)
                        // The whole suggestion responds, not only its text (a plain Button only responds
                        // where something is drawn).
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .revealsSuggestionsAboveKeyboard(id: scrollID, isFocused: isFocused,
                                         showsSuggestions: showSuggestions && !filtered.isEmpty, text: text)
    }
}

// MARK: - Suggestions Above the Keyboard

/// The text field with suggestions that has keyboard focus in a sheet using
/// `keepsSuggestionsAboveKeyboard()`, or that keeps its space there without focus (`keepsSpace`).
struct FocusedSuggestionField: Equatable {
    let id: UUID
    let isFocused: Bool
    /// What the container scrolls to the top: the list row holding the field
    /// (`suggestionScrollTarget()`), else the field itself.
    let scrollTarget: UUID
    /// The field's text while it lists suggestions below it (it changes whenever they may
    /// change), nil while it lists none.
    let revealKey: String?
}

/// Shared by a `keepsSuggestionsAboveKeyboard()` container and the suggestion fields inside it.
@Observable
final class SuggestionFieldFocus {
    fileprivate(set) var field: FocusedSuggestionField?
    /// The container's height: the empty space kept below its content while a field is active.
    fileprivate var containerHeight: CGFloat = 0
    /// When the focused field got focus: the keyboard is still sliding in for a moment.
    @ObservationIgnored fileprivate var focusedSince = ContinuousClock.now

    /// The empty space kept below the container's content.
    fileprivate var spaceBelowContent: CGFloat { field == nil ? 0 : containerHeight }

    fileprivate func update(id: UUID, to value: FocusedSuggestionField?) {
        if let value {
            // A field keeping its space without focus never replaces the one that has focus.
            if !value.isFocused, let field, field.id != id, field.isFocused { return }
            if value.isFocused, field?.id != id || field?.isFocused != true { focusedSince = .now }
            if field != value { field = value }
        } else if field?.id == id {
            // Only the field that has focus clears it (another may have taken focus already).
            field = nil
        }
    }
}

extension View {
    /// iOS: on the scrolling container (`Form`, `List`, `ScrollView`) of a sheet holding text
    /// fields that list suggestions below them. iOS scrolls only a focused field above the
    /// on-screen keyboard, not what appears under it once typing starts, so a field in the lower
    /// half of the sheet listed its suggestions behind the keyboard. Each such field
    /// (`revealsSuggestionsAboveKeyboard`) scrolls to the top of the container whenever its
    /// suggestions appear or change, and when it gets focus with suggestions already listed
    /// (after the keyboard has slid in). While one has focus (or keeps its space, see
    /// `revealsSuggestionsAboveKeyboard`), the container keeps empty space below its content, as
    /// tall as the container, so a field near the end can reach the top and stays there when its
    /// list gets shorter. Nothing scrolls while a field lists no suggestions. macOS has no
    /// on-screen keyboard: unchanged.
    /// - Parameter inScrollView: true on a `ScrollView`, whose content then carries
    ///   `suggestionKeyboardSpace()`. A `Form` or `List` gets the space as a content margin; on a
    ///   `ScrollView` a margin that tall broke its geometry once a field had focus (visible
    ///   height and top inset read as zero), which scrolled the field under the top bar.
    func keepsSuggestionsAboveKeyboard(inScrollView: Bool = false) -> some View {
        #if os(iOS)
        modifier(SuggestionKeyboardScroller(inScrollView: inScrollView))
        #else
        self
        #endif
    }

    /// iOS: on a text field with suggestions (the view holding the field and its suggestions),
    /// inside a `keepsSuggestionsAboveKeyboard()` container. `id` is the field's own, kept in
    /// `@State` (e.g. `UUID()`); `text` is what the suggestions are listed for. Does nothing
    /// outside such a container. In a `List` or `Form`, the field must be the row itself, or the
    /// row holding it (e.g. with a caption) carries `suggestionScrollTarget()`: a list only
    /// scrolls to its rows. `keepsSpace` keeps the container's empty space while the field does
    /// not have focus (e.g. while a search is not empty), so the list does not slide back down
    /// when the keyboard is hidden. macOS: unchanged.
    func revealsSuggestionsAboveKeyboard(id: UUID, isFocused: Bool, showsSuggestions: Bool,
                                         text: String, keepsSpace: Bool = false) -> some View {
        #if os(iOS)
        modifier(SuggestionFieldReporter(id: id, isFocused: isFocused, keepsSpace: keepsSpace,
                                         revealKey: showsSuggestions ? text : nil))
        #else
        self
        #endif
    }

    /// iOS: on a `List` or `Form` row that holds a `revealsSuggestionsAboveKeyboard` field
    /// inside other content (e.g. under a caption), so the container scrolls this row: a list
    /// only scrolls to its rows, not to views nested in them. macOS: unchanged.
    func suggestionScrollTarget() -> some View {
        #if os(iOS)
        modifier(SuggestionScrollTarget())
        #else
        self
        #endif
    }
}

extension View {
    /// iOS: on the content inside a `ScrollView` that carries
    /// `keepsSuggestionsAboveKeyboard(inScrollView: true)`: the empty space below the content
    /// while a field is active, as bottom padding. Nothing on macOS or outside such a container.
    func suggestionKeyboardSpace() -> some View {
        #if os(iOS)
        modifier(SuggestionKeyboardSpace())
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The content side of `suggestionKeyboardSpace`.
private struct SuggestionKeyboardSpace: ViewModifier {
    @Environment(SuggestionFieldFocus.self) private var focus: SuggestionFieldFocus?

    func body(content: Content) -> some View {
        content.padding(.bottom, focus?.spaceBelowContent ?? 0)
    }
}

extension EnvironmentValues {
    /// The row a `suggestionScrollTarget()` gives to the suggestion field inside it.
    @Entry fileprivate var suggestionScrollTargetID: UUID? = nil
}

/// The container side of `keepsSuggestionsAboveKeyboard`.
private struct SuggestionKeyboardScroller: ViewModifier {
    /// How long the keyboard takes to slide in: iOS scrolls the field above it meanwhile.
    private static let keyboardSlideIn = Duration.milliseconds(350)

    let inScrollView: Bool
    @State private var focus = SuggestionFieldFocus()

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                // A `ScrollView` gets the space from `suggestionKeyboardSpace()` instead. The edge is
                // listed only while there is space to keep: a margin of 0 replaces the list's own
                // bottom spacing (20 pt measured on iPad), while no edge leaves it as it is.
                .contentMargins(!inScrollView && focus.spaceBelowContent > 0 ? .bottom : [],
                                focus.spaceBelowContent, for: .scrollContent)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { focus.containerHeight = $0 }
                .task(id: focus.field) {
                    guard let field = focus.field, field.isFocused, field.revealKey != nil else { return }
                    let focusedFor = ContinuousClock.now - focus.focusedSince
                    if focusedFor < Self.keyboardSlideIn {
                        try? await Task.sleep(for: Self.keyboardSlideIn - focusedFor)
                        guard !Task.isCancelled else { return }
                    }
                    withAnimation { proxy.scrollTo(field.scrollTarget, anchor: .top) }
                }
        }
        .environment(focus)
    }
}

/// The field side of `revealsSuggestionsAboveKeyboard`.
private struct SuggestionFieldReporter: ViewModifier {
    let id: UUID
    let isFocused: Bool
    let keepsSpace: Bool
    let revealKey: String?
    @Environment(SuggestionFieldFocus.self) private var focus: SuggestionFieldFocus?
    @Environment(\.suggestionScrollTargetID) private var rowID

    private var state: FocusedSuggestionField? {
        guard isFocused || keepsSpace else { return nil }
        return FocusedSuggestionField(id: id, isFocused: isFocused, scrollTarget: rowID ?? id,
                                      revealKey: revealKey)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: state, initial: true) { _, value in focus?.update(id: id, to: value) }
            // A list row scrolled out of view disappears while its field may keep focus, so
            // disappearing clears nothing (the space would vanish under the user's finger); the
            // row reports its state again when shown, e.g. focus lost while it was out of view.
            // A field removed while focused (a field switched off in Edit Multiple Dives) leaves
            // the space until another field takes focus and loses it, or the sheet closes.
            .onAppear { focus?.update(id: id, to: state) }
            // Last, as on a list row: a list scrolls only to ids on its rows.
            .id(id)
    }
}

/// The row side of `suggestionScrollTarget`.
private struct SuggestionScrollTarget: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .environment(\.suggestionScrollTargetID, id)
            .id(id)
    }
}
#endif

// MARK: - Site Search Field (for Copy from Existing Site)
// Note: shares the same focus/dismiss/clear-button pattern as AutocompleteMenuTextField (below),
// DiverAutocompleteField (DiverFilter.swift), and GearAutocompleteField (AddGearView.swift).
// Any fix to that shared skeleton needs to be applied in all four places (each also reveals its
// suggestions above the keyboard with `revealsSuggestionsAboveKeyboard`).

/// A site suggested in `SiteSearchField`'s Nearby group, with its distance already formatted.
struct NearbySiteSuggestion {
    let site: DiveSummary
    let distance: String
}

/// Shows and searches `DiveSummary` values only (no dive is read while typing); the caller
/// resolves the picked dive (`selection`) with `DiveStore.liveDive(id:)`, as
/// `DiveCopySearchField` does.
struct SiteSearchField: View {
    /// The picked site's summary (a snapshot: the caller resolves its dive before reading it).
    @Binding var selection: DiveSummary?
    /// Sites dived near this dive's coordinates, shown above `recents` while the field is empty.
    var nearby: [NearbySiteSuggestion] = []
    let recents: [DiveSummary]
    let allSites: [DiveSummary]
    /// Whether a dive can still be read (not deleted, not pending a remote deletion): typed
    /// matches failing it are hidden, as `allSites` can hold such a dive until it is rebuilt.
    let isLive: (UUID) -> Bool
    /// Called when a Nearby suggestion is picked (after `selection` is set).
    var onNearbySelected: (() -> Void)? = nil

    @State private var searchText: String = ""
    @State private var showSuggestions: Bool = false
    @FocusState private var isFocused: Bool
    /// Identifies this field for `keepsSuggestionsAboveKeyboard`.
    @State private var scrollID = UUID()

    private var selectedDisplayText: String {
        selection.map(siteLabel) ?? ""
    }

    private var filtered: [DiveSummary] {
        if selection != nil { return [] }
        guard !searchText.isEmpty else { return [] }
        return allSites.filter { site in
            let haystack = [site.siteName, site.location, site.siteCountry ?? ""].joined(separator: " ")
            // Checked only for the matches, not every site.
            return haystack.localizedCaseInsensitiveContains(searchText) && isLive(site.id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: selection == nil ? "magnifyingglass" : "checkmark.circle.fill")
                    .foregroundStyle(.orange)
                    .frame(width: 24)
                formTextField("Search sites…", text: $searchText)
                    .foregroundStyle(.primary)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onChange(of: searchText) {
                        if selection != nil && searchText != selectedDisplayText {
                            selection = nil
                            searchText = ""
                        }
                        showSuggestions = isFocused
                    }
                    .onChange(of: isFocused) {
                        if isFocused {
                            showSuggestions = true
                        } else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                if !isFocused { showSuggestions = false }
                            }
                        }
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        selection = nil
                        showSuggestions = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .clearButtonTapTarget()
                            .accessibilityLabel(Text("Clear"))
                    }
                    .buttonStyle(.plain)
                }
            }

            if showSuggestions {
                if searchText.isEmpty {
                    if !nearby.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Nearby")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            ForEach(nearby, id: \.site.id) { suggestion in
                                siteRow(site: suggestion.site, icon: "location", iconColor: .green,
                                        detail: suggestion.distance) {
                                    onNearbySelected?()
                                }
                                // On the Button, so VoiceOver still reads it as a button.
                                .accessibilityLabel(Text(verbatim: String(
                                    format: NSLocalizedString("%@, %@ away", bundle: Bundle.forAppLanguage(), value: "%@, %@ away", comment: "VoiceOver label of a nearby dive site suggestion: site name, then its distance from this dive (e.g. 120 m)"),
                                    siteLabel(suggestion.site), suggestion.distance)))
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                        .padding(.top, 4)
                    }
                    if !recents.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Recent")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            ForEach(recents, id: \.id) { site in
                                siteRow(site: site, icon: "clock", iconColor: .orange)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                        .padding(.top, 4)
                    }
                } else {
                    // Computed once per redraw: it scans every site and checks each match.
                    let results = filtered
                    if !results.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(results, id: \.id) { site in
                                    siteRow(site: site, icon: "magnifyingglass", iconColor: .secondary)
                                }
                            }
                        }
                        .frame(maxHeight: 260)
                        #if os(iOS)
                        // The sheet's `keepsSuggestionsAboveKeyboard` margin is inherited by nested scroll
                        // views: this list keeps none.
                        .contentMargins(.bottom, 0, for: .scrollContent)
                        #endif
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                        .padding(.top, 4)
                    }
                }
            }
        }
        // Typed results are not checked (that would scan every site a second time per redraw):
        // the field moves to the top while searching, as the species searches do. A picked site
        // lists nothing (its label stays in the field, which keeps focus).
        .revealsSuggestionsAboveKeyboard(id: scrollID, isFocused: isFocused,
                                         showsSuggestions: showSuggestions && selection == nil
                                            && (!searchText.isEmpty || !nearby.isEmpty || !recents.isEmpty),
                                         text: searchText)
    }

    /// "Site — Location", or the site name alone.
    private func siteLabel(_ site: DiveSummary) -> String {
        site.siteName + (site.location.isEmpty ? "" : " — \(site.location)")
    }

    private func siteRow(site: DiveSummary, icon: String, iconColor: Color, detail: String? = nil,
                         onSelect: (() -> Void)? = nil) -> some View {
        let label = siteLabel(site)
        return Button {
            searchText = label
            selection = site
            showSuggestions = false
            onSelect?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(iconColor)
                Text(label)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                if let detail {
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            // The whole suggestion responds, not only its text (a plain Button only responds
            // where something is drawn).
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}



// MARK: - Dive Copy Search Field

/// Picks another dive to copy from, as `SiteSearchField` picks a site: the field shows `recents`
/// while empty and focused, and the `candidates` matching the typed text (site, location,
/// country or dive number) otherwise. Reads only `DiveSummary` values.
struct DiveCopySearchField: View {
    @Binding var selection: DiveSummary?
    let recents: [DiveSummary]
    let candidates: [DiveSummary]

    @Environment(\.locale) private var locale
    @State private var searchText: String = ""
    @State private var showSuggestions: Bool = false
    @FocusState private var isFocused: Bool
    /// Identifies this field for `keepsSuggestionsAboveKeyboard`.
    @State private var scrollID = UUID()

    /// "#153 · Reef · 1 Aug 2026" (the number as the region formats it, the date in the
    /// app language; parts left out when empty).
    private func label(for summary: DiveSummary) -> String {
        var parts: [String] = []
        if let number = summary.diveNumber {
            parts.append("#" + Double(number).localizedString(decimals: 0))
        }
        if !summary.siteName.isEmpty { parts.append(summary.siteName) }
        parts.append(summary.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
            .inTimeZone(summary.importTimeZone)))
        return parts.joined(separator: " · ")
    }

    private var filtered: [DiveSummary] {
        // Trimmed, so a leading or trailing space still finds the dive.
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard selection == nil, !query.isEmpty else { return [] }
        // Read once for all the dives (a dive number typed as shown, e.g. "#1,234").
        let search = DiveSearch(query)
        return candidates.filter { summary in
            let haystack = [summary.siteName, summary.location, summary.siteCountry ?? ""].joined(separator: " ")
            return haystack.localizedCaseInsensitiveContains(query)
                || search.matchesNumber(summary.diveNumber)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: selection == nil ? "magnifyingglass" : "checkmark.circle.fill")
                    .foregroundStyle(DiveTab.equipment.color)
                    .frame(width: 24)
                formTextField("Search dives…", text: $searchText)
                    .foregroundStyle(.primary)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onChange(of: searchText) {
                        // Editing the text of a chosen dive starts a new search.
                        if let chosen = selection, searchText != label(for: chosen) {
                            selection = nil
                            searchText = ""
                        }
                        showSuggestions = isFocused
                    }
                    .onChange(of: isFocused) {
                        if isFocused {
                            showSuggestions = true
                        } else {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                if !isFocused { showSuggestions = false }
                            }
                        }
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        selection = nil
                        showSuggestions = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .clearButtonTapTarget()
                            .accessibilityLabel(Text("Clear"))
                    }
                    .buttonStyle(.plain)
                }
            }

            if showSuggestions {
                if searchText.isEmpty {
                    if !recents.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Recent")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            ForEach(recents) { summary in
                                row(summary, icon: "clock", iconColor: DiveTab.equipment.color)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                        .padding(.top, 4)
                    }
                } else if !filtered.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(filtered) { summary in
                                row(summary, icon: "magnifyingglass", iconColor: .secondary)
                            }
                        }
                    }
                    .frame(maxHeight: 260)
                    #if os(iOS)
                    // The sheet's `keepsSuggestionsAboveKeyboard` margin is inherited by nested scroll
                    // views: this list keeps none.
                    .contentMargins(.bottom, 0, for: .scrollContent)
                    #endif
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                    .padding(.top, 4)
                }
            }
        }
        // Typed results are not checked (that would filter every dive a second time per redraw):
        // the field moves to the top while searching, as the species searches do. A picked dive
        // lists nothing (its label stays in the field, which keeps focus).
        .revealsSuggestionsAboveKeyboard(id: scrollID, isFocused: isFocused,
                                         showsSuggestions: showSuggestions && selection == nil
                                            && (!searchText.isEmpty || !recents.isEmpty),
                                         text: searchText)
    }

    private func row(_ summary: DiveSummary, icon: String, iconColor: Color) -> some View {
        Button {
            searchText = label(for: summary)
            selection = summary
            showSuggestions = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
                Text(verbatim: label(for: summary))
                    .foregroundStyle(DiveTab.equipment.color)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            // The whole suggestion responds, not only its text (a plain Button only responds
            // where something is drawn).
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Array Extension

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

// MARK: - Photo Transferable (for ShareLink export)

struct PhotoTransferable: Transferable {
    let data: Data
    let suggestedName: String
    // Parsed once at init so the three FileRepresentation closures never repeat the CGImageSource lookup.
    let detectedUTType: UTType

    init(data: Data, suggestedName: String) {
        self.data = data
        self.suggestedName = suggestedName
        self.detectedUTType = PhotoTransferable.utType(for: data)
    }

    // Used by the thumbnail task when a CGImageSource is already open,
    // so type detection and thumbnail decode share the same allocation.
    init(data: Data, suggestedName: String, detectedType: UTType) {
        self.data = data
        self.suggestedName = suggestedName
        self.detectedUTType = detectedType
    }

    // Shared helper so savePhotoToDisk() can resolve the UTType without instantiating a full PhotoTransferable.
    // Fast magic-byte check avoids CGImageSource allocation for the two most common formats,
    // falling back to ImageIO only for HEIC, TIFF, GIF, etc.
    static func utType(for data: Data) -> UTType {
        if data.prefix(2) == Data([0xFF, 0xD8]) { return .jpeg }
        if data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) { return .png }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let typeID = CGImageSourceGetType(source) as String?,
              let utType = UTType(typeID) else { return .jpeg }
        return utType
    }

    // Resolves UTType from an already-open CGImageSource so callers can
    // share one source allocation between type detection and thumbnail decode.
    static func utType(fromSource source: CGImageSource) -> UTType {
        guard let typeID = CGImageSourceGetType(source) as String?,
              let utType = UTType(typeID) else { return .jpeg }
        return utType
    }

    var fileExtension: String {
        detectedUTType.preferredFilenameExtension ?? "jpg"
    }

    fileprivate func tempFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(suggestedName).\(fileExtension)")
    }

    private func writeToTempFile() throws -> SentTransferredFile {
        let url = tempFileURL()
        try data.write(to: url, options: .atomic)
        return SentTransferredFile(url)
    }

    static var transferRepresentation: some TransferRepresentation {
        // FileRepresentation preserves the suggested filename regardless of the requested content type.
        // .image is the catch-all. .jpeg and .png are included so receivers that request a
        // concrete subtype still get a named file (DataRepresentation does not carry a filename).
        // All three write the original bytes unchanged — no transcoding is performed, so the
        // file content always matches detectedUTType regardless of which representation was
        // requested. Writes use .atomic so concurrent representation negotiation never produces
        // a partially-written file.
        FileRepresentation(exportedContentType: .image) { try $0.writeToTempFile() }
        FileRepresentation(exportedContentType: .jpeg) { try $0.writeToTempFile() }
        FileRepresentation(exportedContentType: .png)  { try $0.writeToTempFile() }
    }
}

// MARK: - Identifiable Photo Wrapper

struct IdentifiablePhotoData: Identifiable {
    let id = UUID()
    /// Index of the photo to open; the preview loads its bytes itself.
    let index: Int
}

/// One photo in a dive's photo grid: a `DivePhoto` record, or an image still stored in the
/// legacy `Dive.photosData` array (until the user converts it).
struct DivePhotoEntry: Identifiable {
    enum Source {
        case photo(DivePhoto)
        case legacy(Int)
    }
    let id: String
    let source: Source

    var isLegacy: Bool {
        if case .legacy = source { return true }
        return false
    }
}

// MARK: - Photo Preview Sheet

struct PhotoPreviewSheet: View {
    /// One identifier per photo, in display order (the count of photos).
    let photoIDs: [String]
    /// Loads the bytes of the photo at an index. Called only for the photo being shown (and
    /// when it is shared or saved), so a dive with many photos never loads them all at once.
    let photoData: (Int) -> Data
    let initialIndex: Int
    /// A line shown under the photo at an index (e.g. why it is not on the dive profile).
    let photoNote: (Int) -> String?
    /// The photo record at an index, when it can be tagged with species (nil for a legacy
    /// photo, or where tagging is not offered).
    let photoRecord: (Int) -> DivePhoto?
    /// Removes the photo with an id (from `photoIDs`); nil hides the Remove button (e.g. a
    /// species gallery). An id, not an index: an import still running can add photos that
    /// sort ahead of the shown one while the confirmation is open.
    let onDelete: ((String) -> Void)?
    /// Whether the photo at an index can be removed now (the Remove button is disabled otherwise).
    let canDelete: (Int) -> Bool
    /// Whether the photo's original is here. While it is still downloading from iCloud the
    /// viewer shows the thumbnail and Share / Save As are disabled — the thumbnail is never
    /// handed out as the photo — and the page reloads when the original arrives.
    let hasOriginal: (Int) -> Bool
    /// A species whose name under the photo does not open its page: the viewer was opened
    /// from that species' own page, which is then one step back.
    let speciesPageShown: PersistentIdentifier?
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) private var store
    @State private var currentIndex: Int
    /// The species whose page is pushed from the names under the photo.
    @State private var shownSpecies: Species?
    @State private var showDeleteAlert = false
    /// The photo the Remove confirmation is about, taken when the button is tapped.
    @State private var deleteTargetID: String?
    @State private var taggingPhoto: DivePhoto?
    @State private var shareThumbnail: PlatformImage?
    @State private var cachedExportName: String
    @State private var cachedShareItem: PhotoTransferable?
    @State private var sessionTempFileURLs: Set<URL> = []
    @State private var isPreparingShare = false
    /// The photo shown in Quick Look (full screen and zoomable on iOS, a resizable, zoomable
    /// window on macOS): a temporary copy of the original, kept until the next launch (see
    /// `QuickLookCopies`).
    @State private var quickLookURL: URL?
    /// A copy is being written: further taps are ignored until it opens.
    @State private var isOpeningQuickLook = false
    /// The page identity of the photo shown now. Kept in state so a copy finishing its write
    /// is checked against the current photos, not those captured when it was tapped.
    @State private var shownPageID: String?

    init(photoIDs: [String], photoData: @escaping (Int) -> Data, initialIndex: Int,
         photoNote: @escaping (Int) -> String? = { _ in nil },
         photoRecord: @escaping (Int) -> DivePhoto? = { _ in nil },
         canDelete: @escaping (Int) -> Bool = { _ in true },
         hasOriginal: @escaping (Int) -> Bool = { _ in true },
         speciesPageShown: PersistentIdentifier? = nil,
         onDelete: ((String) -> Void)?) {
        self.speciesPageShown = speciesPageShown
        self.canDelete = canDelete
        self.hasOriginal = hasOriginal
        self.photoIDs = photoIDs
        self.photoData = photoData
        self.photoNote = photoNote
        self.photoRecord = photoRecord
        self.initialIndex = initialIndex
        self.onDelete = onDelete
        self._currentIndex = State(initialValue: initialIndex)
        // Seed the export name at construction time so the first body render
        // already has a valid filename — avoids an empty-name SharePreview.
        let exportPrefix = NSLocalizedString("BlueDive Photo", bundle: Bundle.forAppLanguage(), comment: "Prefix for exported photo filenames shown in share sheet and save dialog")
        self._cachedExportName = State(initialValue: "\(exportPrefix) \(PhotoPreviewSheet.exportDateFormatter.string(from: Date()))")
    }

    /// The species on the photo, each opening its page (pushed in this viewer, Back returns
    /// to the photo); the species whose page opened the viewer is shown as plain text.
    @ViewBuilder
    private func speciesLinks(_ species: [Species]) -> some View {
        ForEach(species) { item in
            let label = Label {
                Text(verbatim: item.displayName)
            } icon: {
                Image(systemName: "fish.fill")
                    .foregroundStyle(.orange)
            }
            .font(.caption.weight(.semibold))
            if item.persistentModelID == speciesPageShown {
                label
            } else {
                Button {
                    shownSpecies = item
                } label: {
                    HStack(spacing: 4) {
                        label
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    // A comfortable tap target around the small caption text.
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .borderlessButton()
                .foregroundStyle(.primary)
                .accessibilityHint(Text("Opens species details"))
            }
        }
    }

    /// Dive numbers for the pages pushed from a species page (as Marine Life builds them).
    /// Read only while a species page is shown (when the viewer redraws then).
    private var diveNumberMap: [PersistentIdentifier: Int] {
        let total = store.dives.count
        return Dictionary(store.dives.enumerated().map { ($0.element.persistentModelID, total - $0.offset) },
                          uniquingKeysWith: { first, _ in first })
    }

    // Returns nil when photos is empty so callers never subscript into an empty array,
    // and while the original is still downloading (only the original is exported).
    private var currentPhoto: Data? {
        guard !photoIDs.isEmpty else { return nil }
        let index = min(currentIndex, photoIDs.count - 1)
        guard hasOriginal(index) else { return nil }
        return photoData(index)
    }

    /// Page identity: the photo, whether its original is here, so the page reloads (from the
    /// thumbnail to the original) when the original arrives from iCloud, and the file's hash,
    /// so a photo replaced by a newer version (a re-import) reloads too.
    private func pageID(_ index: Int) -> String {
        "\(photoIDs[index])|\(hasOriginal(index))|\(photoRecord(index)?.contentHash?.hashValue ?? 0)"
    }

    var body: some View {
        NavigationStack {
            Group {
                if photoIDs.isEmpty {
                    AppBackground().ignoresSafeArea()
                } else {
                    // A paging scroll view, on every platform: it opens directly on the tapped
                    // photo (a paging TabView opened between two pages and had to be nudged
                    // into place, which showed as a short slide). Swipe on a touch screen or
                    // trackpad, or use the Previous / Next buttons.
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(photoIDs.indices, id: \.self) { index in
                                PhotoPageView(photoID: pageID(index), load: { photoData(index) }, index: index, total: photoIDs.count,
                                              isCurrent: index == currentIndex,
                                              canOpenQuickLook: hasOriginal(index),
                                              openQuickLook: { openInQuickLook(index) })
                                    .containerRelativeFrame([.horizontal, .vertical])
                                    .id(index)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    // Centre anchor: the current photo changes once the next page fills most
                    // of the screen, not as soon as it peeks in during a swipe that may be
                    // cancelled.
                    .scrollPosition(id: Binding(
                        get: { currentIndex },
                        set: { if let index = $0 { currentIndex = index } }
                    ), anchor: .center)
                }
            }
            .background(AppBackground().ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if !photoIDs.isEmpty {
                    let index = min(currentIndex, photoIDs.count - 1)
                    let species = (photoRecord(index)?.species ?? []).sorted { $0.displayName < $1.displayName }
                    let note = photoNote(index)
                    if !species.isEmpty || note != nil {
                        VStack(spacing: 4) {
                            if !species.isEmpty {
                                // Side by side when they fit, else one per line.
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 16) { speciesLinks(species) }
                                    VStack(spacing: 6) { speciesLinks(species) }
                                }
                            }
                            if let note {
                                Text(verbatim: note)
                                    .font(.caption)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding()
                    }
                }
            }
            .quickLookPreview($quickLookURL)
            .onChange(of: thumbnailTaskID, initial: true) { _, _ in
                shownPageID = photoIDs.isEmpty ? nil : pageID(min(currentIndex, photoIDs.count - 1))
                #if os(macOS)
                // The shown photo changed (paged, removed, replaced) while the macOS Quick Look
                // panel, which does not block the viewer, was open: close it rather than keep
                // showing the previous photo. (On iOS Quick Look covers the viewer, which cannot
                // be paged meanwhile; a sync must not close the photo being looked at.)
                quickLookURL = nil
                #endif
            }
            .sheet(item: $taggingPhoto) { photo in
                PhotoSpeciesTagSheet(photo: photo)
                    .standardSheetPresentation()
            }
            .navigationDestination(item: $shownSpecies) { species in
                SpeciesDetailView(species: species, numberMap: diveNumberMap)
                    .closeSheetButtonOnMac { dismiss() }
                    // No "View Dives with This Critter" here (inherited from the Marine Life tab;
                    // on macOS the sheet root already clears it, on iOS this does).
                    .environment(\.showDiveList, nil)
            }
            .toolbar {
                if photoIDs.count > 1 {
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            // Animated here only: a swipe sets the index itself, mid-swipe.
                            withAnimation { currentIndex -= 1 }
                        } label: {
                            Label("Previous Photo", systemImage: "chevron.left")
                        }
                        .disabled(currentIndex == 0)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Text(verbatim: "\(Double(currentIndex + 1).localizedString(decimals: 0)) / \(Double(photoIDs.count).localizedString(decimals: 0))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            withAnimation { currentIndex += 1 }
                        } label: {
                            Label("Next Photo", systemImage: "chevron.right")
                        }
                        .disabled(currentIndex == photoIDs.count - 1)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
                if !photoIDs.isEmpty, let record = photoRecord(min(currentIndex, photoIDs.count - 1)) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            taggingPhoto = record
                        } label: {
                            Image(systemName: "fish")
                        }
                        .accessibilityLabel(Text("Species on This Photo"))
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    #if os(macOS)
                    // macOS saves the photo straight to disk through a save panel.
                    Button {
                        savePhotoToDisk()
                    } label: {
                        Label("Save As", systemImage: "square.and.arrow.down")
                    }
                    // `hasOriginal` reads the link only; `currentPhoto` would load the original.
                    .disabled(photoIDs.isEmpty || !hasOriginal(min(currentIndex, photoIDs.count - 1)))
                    #else
                    if let shareItem = cachedShareItem {
                        let name = cachedExportName
                        if let thumbnail = shareThumbnail {
                            ShareLink(
                                item: shareItem,
                                preview: SharePreview(name, image: Image(platformImage: thumbnail))
                            ) { shareButtonLabel }
                            .disabled(isPreparingShare)
                        } else {
                            ShareLink(
                                item: shareItem,
                                preview: SharePreview(name)
                            ) { shareButtonLabel }
                            .disabled(isPreparingShare)
                        }
                    } else {
                        // First load: no share item yet — show a disabled placeholder so
                        // the toolbar layout is stable from the first render onward.
                        // Must be a Button (not a bare Label) so SwiftUI applies the
                        // standard dimmed-disabled visual treatment.
                        Button(action: {}) { shareButtonLabel }.disabled(true)
                    }
                    #endif
                }
                if onDelete != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(role: .destructive) {
                            guard !photoIDs.isEmpty else { return }
                            deleteTargetID = photoIDs[min(currentIndex, photoIDs.count - 1)]
                            showDeleteAlert = true
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                        }
                        .disabled(photoIDs.isEmpty || !canDelete(min(currentIndex, photoIDs.count - 1)))
                        .accessibilityLabel(Text("Remove Photo"))
                    }
                }
            }
            .alert("Remove Photo", isPresented: $showDeleteAlert) {
                Button("Remove", role: .destructive) {
                    if let deleteTargetID {
                        onDelete?(deleteTargetID)
                        QuickLookCopies.remove(ownerID: deleteTargetID)
                    }
                    deleteTargetID = nil
                    // onChange(of: photoIDs.count) handles both index clamping and dismissal
                    // when count reaches zero (covers in-app delete AND external iCloud sync).
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Remove this photo from the dive?")
            }
            .task(id: thumbnailTaskID) {
                // Snapshot the export filename once per photo change so the ShareLink
                // item name is stable across body re-renders within the same photo.
                let name = exportFileName
                cachedExportName = name
                // Mark loading so the share button stays visible but disabled while the
                // new photo's share item resolves — avoids the button flashing away on
                // every navigation. The old cachedShareItem is intentionally kept so the
                // toolbar always has something to anchor the button's layout to.
                // shareThumbnail IS cleared so the SharePreview image updates correctly.
                isPreparingShare = true
                shareThumbnail = nil
                guard let data = currentPhoto else {
                    // Nothing to share yet (the original is downloading): no share item, so
                    // the button is the disabled placeholder, never the previous photo.
                    cachedShareItem = nil
                    isPreparingShare = false
                    return
                }
                // Build the share item and thumbnail in one detached pass — the same
                // CGImageSource is reused for type detection and thumbnail decode,
                // so HEIC photos are parsed only once, fully off the main thread (at default
                // QoS through onImageQueue: ImageIO waits on its own default-QoS threads).
                let (thumbnail, shareItem): (PlatformImage?, PhotoTransferable) = await PhotoMetadataReader.onImageQueue {
                    let cfData = data as CFData
                    guard let source = CGImageSourceCreateWithData(cfData, nil) else {
                        // Source creation failed — fall back to magic-byte type detection, no thumbnail.
                        let utType = PhotoTransferable.utType(for: data)
                        return (nil, PhotoTransferable(data: data, suggestedName: name, detectedType: utType))
                    }
                    let detectedType = PhotoTransferable.utType(fromSource: source)
                    let item = PhotoTransferable(data: data, suggestedName: name, detectedType: detectedType)
                    let opts: [CFString: Any] = [
                        kCGImageSourceThumbnailMaxPixelSize: 256,
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true
                    ]
                    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return (nil, item) }
                    #if os(iOS)
                    return (UIImage(cgImage: cgImage), item)
                    #else
                    return (NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)), item)
                    #endif
                }
                guard !Task.isCancelled else { return }
                cachedShareItem = shareItem
                shareThumbnail = thumbnail
                isPreparingShare = false
                // Record the temp path this share item will write to so onDisappear can
                // clean up only this session's files, not files from concurrent sheets.
                // Uses the same tempFileURL() the FileRepresentation closures use so the
                // two path-construction sites cannot silently diverge.
                sessionTempFileURLs.insert(shareItem.tempFileURL())
            }
            .onChange(of: photoIDs.count) { _, newCount in
                if newCount == 0 {
                    // Covers both in-app delete-of-last and external iCloud sync emptying the array.
                    dismiss()
                } else {
                    currentIndex = min(currentIndex, newCount - 1)
                }
            }
            .onDisappear {
                #if os(macOS)
                // The macOS Quick Look panel does not block the viewer: close it with the viewer,
                // so it does not stay over the main window. (Not on iOS, where Quick Look's own
                // full-screen presentation may hide the viewer.)
                quickLookURL = nil
                #endif
                // Remove only the temp files this session predicted (one per photo navigated to).
                // SentTransferredFile(allowAccessingOriginalFile: false) (the default) causes the
                // system to copy the file before returning control, so deleting these paths is safe.
                // A prefix-based sweep is intentionally avoided: it would also remove files written
                // by other concurrently open photo sheets on iPad/Mac multi-window.
                // (Quick Look copies are not listed here: they are kept until the next launch.)
                for url in sessionTempFileURLs {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private static let exportDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    private var thumbnailTaskID: Int {
        guard !photoIDs.isEmpty else { return 0 }
        return pageID(min(currentIndex, photoIDs.count - 1)).hashValue
    }

    private var exportFileName: String {
        let prefix = NSLocalizedString("BlueDive Photo", bundle: Bundle.forAppLanguage(), comment: "Prefix for exported photo filenames shown in share sheet and save dialog")
        return "\(prefix) \(PhotoPreviewSheet.exportDateFormatter.string(from: Date()))"
    }

    /// Opens the photo at an index in Quick Look. Quick Look reads only files, so the original's
    /// bytes are written unchanged to a folder of their own in the temporary directory, once
    /// per photo version (see `QuickLookCopies`). Only the original is shown, never
    /// the thumbnail while it downloads.
    private func openInQuickLook(_ index: Int) {
        // Only the current photo (not a neighbouring page peeking in during a swipe).
        guard !isOpeningQuickLook, quickLookURL == nil, index == currentIndex,
              photoIDs.indices.contains(index), hasOriginal(index) else { return }
        let data = photoData(index)
        guard !data.isEmpty else { return }
        let pageAtTap = pageID(index)
        if let url = QuickLookCopies.copy(for: pageAtTap, byteCount: data.count) {
            quickLookURL = url
            return
        }
        let name = exportFileName
        isOpeningQuickLook = true
        Task {
            // The same type detection and extension as Share and Save As.
            let result = await QuickLookCopies.writeCopy(load: { data }, name: { bytes in
                "\(name).\(PhotoTransferable(data: bytes, suggestedName: name).fileExtension)"
            })
            isOpeningQuickLook = false
            guard case .written(let url, let byteCount) = result else { return }
            QuickLookCopies.record(url, for: pageAtTap, byteCount: byteCount)
            // Not opened if the photo was paged away from, removed or replaced during the write
            // (Quick Look would show another photo than the viewer); the copy is still reused
            // if that photo is opened again. Read from state: this task's `photoIDs` and page
            // closures are those of the tap.
            guard shownPageID == pageAtTap else { return }
            quickLookURL = url
        }
    }

    @ViewBuilder private var shareButtonLabel: some View {
        Label("Save As", systemImage: "square.and.arrow.up")
            .foregroundStyle(.primary)
    }

    #if os(macOS)
    private func savePhotoToDisk() {
        guard let photo = currentPhoto else { return }
        let utType = PhotoTransferable.utType(for: photo)
        let ext = utType.preferredFilenameExtension ?? "jpg"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(exportFileName).\(ext)"
        panel.allowedContentTypes = [utType]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? photo.write(to: url)
        }
    }
    #endif
}

// MARK: - Photo Page View

private struct PhotoPageView: View {
    let photoID: String
    /// Reads the photo's bytes when the page appears (not when it is created).
    let load: () -> Data
    let index: Int
    let total: Int
    /// The photo the viewer shows. Its image is kept when it disappears behind a pushed page
    /// (a species page), so Back shows it at once instead of a spinner (it is still read and
    /// decoded again, when the page reappears).
    let isCurrent: Bool
    /// Whether a tap opens the photo in Quick Look (its original is here).
    let canOpenQuickLook: Bool
    let openQuickLook: () -> Void
    @State private var image: PlatformImage?

    var body: some View {
        Group {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    // Tap or click the photo itself (not the margin around it) to open it in
                    // Quick Look; a swipe still pages through the photos.
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                    .onTapGesture { openQuickLook() }
                    .allowsHitTesting(canOpenQuickLook)
                    .accessibilityAddTraits(canOpenQuickLook ? .isButton : [])
                    .accessibilityHint(canOpenQuickLook ? Text("Opens the photo in Quick Look") : Text(verbatim: ""))
                    // VoiceOver and Full Keyboard Access activate this, not the tap gesture.
                    .accessibilityAction {
                        if canOpenQuickLook { openQuickLook() }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Photo %@ of %@", bundle: .forAppLanguage(), value: "Photo %@ of %@", comment: "Announces the current photo's position while paging through photos (locale-formatted numbers)"), Double(index + 1).localizedString(decimals: 0), Double(total).localizedString(decimals: 0))))
            } else {
                ZStack {
                    AppBackground().ignoresSafeArea()
                    ProgressView()
                }
            }
        }
        .task(id: photoID) {
            let d = load()
            // At default QoS (ImageIO, often a HEIC original); nil: the page scrolled away
            // while waiting for its turn (nothing decoded).
            guard let decoded = await PhotoMetadataReader.onImageQueueUnlessCancelled({
                PlatformImage(data: d)
            }), !Task.isCancelled else { return }
            image = decoded
        }
        // A page scrolled away keeps its state in the viewer's lazy stack: release its
        // full-size image (the task decodes it again when the page comes back). By then the
        // current photo has moved on, so the shown photo is never released this way.
        .onDisappear {
            if !isCurrent { image = nil }
        }
    }
}
