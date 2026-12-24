import SwiftUI
import SwiftData

/// An action chosen in a dive's Options (the dive list's swipe or context menu). The list runs
/// it once the Options sheet has closed, since most of them present another sheet.
enum DiveOption {
    /// One of the dive page's editors (`DiveOption.editableTabs`).
    case edit(DiveTab)
    case move
    case merge
    case bulkEdit
    case export(DiveFileExport)
    case delete

    /// The dive page tabs whose editor can be opened from the dive list: those that need only
    /// the dive. Gas is left out (its editor edits one tank, chosen on the dive page); the other
    /// tabs have no editor.
    static let editableTabs: [DiveTab] = [.menu, .siteDetails, .conditions, .equipment, .notes]
}

/// A dive's Options: the dive's header, large buttons for the common
/// actions, then a list of the others. Opened from the dive list's Options swipe.
struct DiveOptionsSheet: View {
    let dive: Dive
    /// Records the action; the presenter closes the sheet and runs it once the sheet is gone.
    let onSelect: (DiveOption) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(DiveStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// One height for every tile's icon, so the labels line up whatever the symbol's own height
    /// (the trash can is taller than the pencil); scales with the text size.
    @ScaledMetric(relativeTo: .title2) private var tileIconHeight: CGFloat = 28

    /// The three large buttons share one row; at the accessibility text sizes each takes a row
    /// of its own, so their labels are never broken mid-word. In a row they take the height of
    /// the tallest one (`fixedSize` on the stack, `maxHeight: .infinity` on each tile).
    private var tileLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                tileLayout {
                    Menu {
                        ForEach(DiveOption.editableTabs, id: \.self) { tab in
                            Button { select(.edit(tab)) } label: {
                                Label(tab.localizedName, systemImage: tab.icon)
                            }
                        }
                    } label: {
                        tileLabel("Edit", systemImage: "pencil")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    Button { select(.move) } label: {
                        tileLabel("Move", systemImage: "person.fill")
                    }
                    .buttonStyle(.plain)
                    Button { select(.delete) } label: {
                        tileLabel("Delete", systemImage: "trash", color: .red)
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    // Both need two dives, as in the dive list's … menu.
                    if store.dives.count >= 2 {
                        optionRow("Merge with…", systemImage: "arrow.triangle.merge") { select(.merge) }
                        rowDivider
                        optionRow("Edit Multiple Dives", systemImage: "square.and.pencil") { select(.bulkEdit) }
                        rowDivider
                    }
                    optionRow("Export to BlueDive XML", systemImage: "doc.text") { select(.export(.blueDiveXML)) }
                    rowDivider
                    optionRow("Export to UDDF", systemImage: "doc.badge.gearshape") { select(.export(.uddf)) }
                    rowDivider
                    optionRow("Export to PDF", systemImage: "doc.richtext") { select(.export(.pdf)) }
                }
                .background(cardShape.fill(Color.primary.opacity(0.07)))
                .clipShape(cardShape)
            }
            .padding(20)
        }
    }

    private func select(_ option: DiveOption) {
        onSelect(option)
        dismiss()
    }

    // MARK: - Header

    /// The dive as the Merge and Edit Multiple Dives pickers show it, with the close button.
    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            DivePickerRowContent(
                country: dive.siteCountry,
                diveNumber: dive.diveNumber,
                siteName: dive.siteName,
                place: DivePicker.place(location: dive.location, country: dive.siteCountry),
                start: DiveSummary.startText(dive.timestamp, in: dive.importTimeZone, locale: locale),
                // Same "0h 42m" format as the dive list rows.
                duration: dive.shortFormattedDuration,
                marker: .flag
            )
            .accessibilityElement(children: .combine)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.primary.opacity(0.1)))
                    .contentShape(Circle())
            }
            .borderlessButton()
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(Text("Close"))
        }
    }

    // MARK: - Tiles and rows

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
    }

    private func tileLabel(_ title: LocalizedStringKey, systemImage: String, color: Color = .primary) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
                .frame(height: tileIconHeight)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(color)
        .padding(.vertical, 16)
        .padding(.horizontal, 8)
        // Every tile of a row takes the tallest one's height; the content stays at the top, so
        // the icons line up when a label wraps to two lines, and is centred when none does.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(cardShape.fill(Color.primary.opacity(0.07)))
        .contentShape(cardShape)
    }

    private func optionRow(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            // So a label on two lines (large text) keeps a margin from the dividers.
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 16)
    }
}
