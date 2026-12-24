import SwiftUI

// MARK: - Full-width switch toggle

extension View {
    /// iOS-style switch toggle on macOS: label on the leading edge, switch on the trailing
    /// edge, filling the available width. On macOS a Toggle outside a Form is otherwise a
    /// checkbox (or, with `.switch`, a label and switch sized to their content), which
    /// shrinks the card it sits in. On iOS the view is returned unchanged (the iOS default
    /// toggle style is already the switch).
    func fullWidthSwitch() -> some View {
        #if os(macOS)
        self.toggleStyle(FullWidthSwitchToggleStyle())
        #else
        self
        #endif
    }

    /// A switch without its label, for a row that draws the Toggle's title itself beside other
    /// controls (Apply Tank Templates' tank rows: name, template menu, switch), where
    /// `fullWidthSwitch()` would draw the title a second time. The Toggle keeps its label for
    /// VoiceOver. On iOS the default style is already the switch: only the label is hidden.
    func labelHiddenSwitch() -> some View {
        #if os(macOS)
        self.toggleStyle(.switch).labelsHidden()
        #else
        self.labelsHidden()
        #endif
    }

    /// Same as `fullWidthSwitch()`, for a Toggle that sets an explicit style on iOS:
    /// `style` is applied on iOS only, exactly as before.
    func fullWidthSwitch<S: ToggleStyle>(iOS style: S) -> some View {
        #if os(macOS)
        self.toggleStyle(FullWidthSwitchToggleStyle())
        #else
        self.toggleStyle(style)
        #endif
    }
}

#if os(macOS)
private struct FullWidthSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            // Visual copy of the label; hidden from VoiceOver, which reads the switch's own label.
            configuration.label
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}
#endif

// MARK: - Toolbar menus

extension View {
    /// Hides the ⌄ pull-down indicator macOS draws on a toolbar `Menu`, so icon menus look
    /// like their iOS counterparts. On iOS the view is returned unchanged (iOS toolbar menus
    /// have no indicator).
    func toolbarMenuIndicatorHiddenOnMac() -> some View {
        #if os(macOS)
        self.menuIndicator(.hidden)
        #else
        self
        #endif
    }

    /// Sizes an icon label in a sheet's utility items on macOS, where those items sit in the
    /// sheet's bottom bar: a 24 pt icon frame plus the padding of the bezel that
    /// `sheetToolbarControlOnMac()` draws around the control, so the whole bezel is clickable
    /// and every item has the same size. The system's bezels cannot give one look — each hugs its
    /// label (a short glyph such as `line.3.horizontal.decrease` gets a shorter button) and a
    /// `Menu`'s bezel is lighter than a `Button`'s, even with the same button style. Pass `false`
    /// when the label is not in a sheet (main window), which leaves it as it is. On iOS the view
    /// is returned unchanged.
    func sheetToolbarIconOnMac(_ isInSheet: Bool = true) -> some View {
        #if os(macOS)
        self
            .frame(width: isInSheet ? 24 : nil, height: isInSheet ? 24 : nil)
            .padding(.horizontal, isInSheet ? 12 : 0)
            .padding(.vertical, isInSheet ? 3 : 0)
            .contentShape(Rectangle())
        #else
        self
        #endif
    }

    /// Gives a sheet's utility `Button` or `Menu` one look on macOS: it removes the system bezel
    /// (plain style; menus drawn as buttons, without the ⌄ indicator) and draws the app's own
    /// around the control, at the size of the label `sheetToolbarIconOnMac()` frames (24 pt icon
    /// + 12/3 pt padding). The fixed frame gives every item the same size (a menu and a button
    /// otherwise report slightly different ones); the bezel is drawn here, outside the control,
    /// because a menu shifts its label down inside its pop-up cell. Pair it with
    /// `sheetToolbarIconOnMac()` on the label. On iOS the view is returned unchanged.
    func sheetToolbarControlOnMac() -> some View {
        #if os(macOS)
        self
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .frame(width: 48, height: 30)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            // The bar aligns its items by text baseline, which each label puts elsewhere (the
            // bottom of its glyph, the initials' text), leaving a staircase of half-point steps:
            // give every item the same baseline, its centre.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
            .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] }
        #else
        self
        #endif
    }
}

// MARK: - Close button on pushed sheet pages

extension View {
    /// Adds the standard close button (and Escape) to a page pushed inside a sheet's
    /// NavigationStack on macOS, so the whole sheet can be closed without going back to the
    /// root page first. Pass the dismiss action of the view that presents the stack's root:
    /// inside a pushed page, `@Environment(\.dismiss)` only pops the page. On iOS the view
    /// is returned unchanged, since the sheet can be swiped down from any page.
    ///
    /// On macOS it also sets `\.sheetDismiss` (and so `\.isPushedInSheet`): a page shown both
    /// in the main window and inside a sheet (e.g. `DiveDetailView`, `SpeciesDetailView`)
    /// places its utility items with `.sheetPrimaryAction` instead of `.primaryAction` in a
    /// sheet, and gives the pages it pushes the same close button with
    /// `.closeSheetButtonOnMac(sheetDismiss)`.
    func closeSheetButtonOnMac(action: @escaping () -> Void) -> some View {
        #if os(macOS)
        self
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton(action: action)
                        .keyboardShortcut(.escape, modifiers: [])
                }
            }
            .environment(\.sheetDismiss, SheetDismissAction(action: action))
        #else
        self
        #endif
    }

    /// `closeSheetButtonOnMac(action:)` for a page that pushes further pages: pass its
    /// `@Environment(\.sheetDismiss)` — the sheet's close action when it is itself inside a
    /// sheet, nil in the main window (nothing is added). On iOS the view is returned unchanged.
    @ViewBuilder
    func closeSheetButtonOnMac(_ sheetDismiss: SheetDismissAction?) -> some View {
        #if os(macOS)
        if let sheetDismiss {
            closeSheetButtonOnMac(action: sheetDismiss.action)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// Closes the sheet a page is pushed in (see `closeSheetButtonOnMac`).
struct SheetDismissAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

private struct SheetDismissKey: EnvironmentKey {
    static let defaultValue: SheetDismissAction? = nil
}

/// Shows the Dives tab's list (after a screen set its filter), e.g. "View Dives with This
/// Critter". Set by MainTabView on the Marine Life tab; nil elsewhere (the button is hidden).
struct ShowDiveListAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

private struct ShowDiveListKey: EnvironmentKey {
    static let defaultValue: ShowDiveListAction? = nil
}

extension EnvironmentValues {
    /// The close action of the sheet a page is pushed in, on macOS (set by
    /// `closeSheetButtonOnMac`); nil in the main window, and always nil on iOS (a sheet is
    /// swiped down there). The one "where am I presented" value for dual-use pages.
    var sheetDismiss: SheetDismissAction? {
        get { self[SheetDismissKey.self] }
        set { self[SheetDismissKey.self] = newValue }
    }

    /// True for a page pushed inside a sheet's NavigationStack on macOS. In a sheet, macOS
    /// draws a `.primaryAction` toolbar item as the sheet's accent-filled default button, so
    /// such a page uses `.sheetPrimaryAction` for its utility items. Always false on iOS.
    var isPushedInSheet: Bool { sheetDismiss != nil }

    /// See `ShowDiveListAction`.
    var showDiveList: ShowDiveListAction? {
        get { self[ShowDiveListKey.self] }
        set { self[ShowDiveListKey.self] = newValue }
    }
}

// MARK: - Grouped form style

extension View {
    /// Applies `.formStyle(.grouped)` on macOS, whose default is the two-column style.
    /// On iOS the view is returned unchanged (grouped is already the iOS default).
    func groupedFormStyleOnMac() -> some View {
        #if os(macOS)
        self.formStyle(.grouped)
        #else
        self
        #endif
    }
}

// MARK: - Full-width menu picker

/// Menu picker row for custom card layouts (not inside a `Form`): on macOS the label
/// sits on the leading edge and the pop-up button on the trailing edge, filling the
/// width. A plain macOS Picker outside a Form draws its label and pop-up side by side
/// at their natural size, centred in the card. On iOS this returns the plain `Picker`
/// itself (a function, not a wrapper view, so the iOS view tree is unchanged).
@ViewBuilder
func fullWidthPicker<SelectionValue: Hashable, Content: View>(
    _ title: LocalizedStringKey,
    selection: Binding<SelectionValue>,
    @ViewBuilder content: () -> Content
) -> some View {
    #if os(macOS)
    HStack {
        // Visual copy of the label; hidden from VoiceOver, which reads the Picker's own label.
        Text(title)
            .accessibilityHidden(true)
        Spacer(minLength: 8)
        Picker(title, selection: selection, content: content)
            .labelsHidden()
            .fixedSize()
    }
    #else
    Picker(title, selection: selection, content: content)
    #endif
}

/// A `Menu` that acts as a whole `List`/`Form` row (e.g. "Change Image" with its image
/// sources), drawn like a `listRowButton()` row: accent-coloured label, full width, no ⌄
/// indicator. On macOS a Form `Menu` draws its label through the system control, which
/// ignores a colour or button style set from outside (the label shows grey), so the label
/// is coloured itself, as `SightingQuantityMenu` does. On iOS this returns the plain `Menu`
/// itself (a function, not a wrapper view, so the iOS view tree is unchanged).
@ViewBuilder
func listRowMenu<Content: View, MenuLabel: View>(
    @ViewBuilder content: () -> Content,
    @ViewBuilder label: () -> MenuLabel
) -> some View {
    #if os(macOS)
    Menu(content: content) {
        ListRowMenuLabel(label: label())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    #else
    Menu(content: content, label: label)
    #endif
}

#if os(macOS)
/// `listRowMenu`'s label on macOS: accent-coloured, full width, dimmed while disabled as
/// `ListRowButtonStyle` is (a label coloured itself does not dim by itself).
private struct ListRowMenuLabel<Label: View>: View {
    let label: Label
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}
#endif

// MARK: - List row separator

/// Lists whose rows are drawn as iOS-style cards (`listRowBackground(_:macFirst:macLast:)`).
enum CardList {
    /// Side inset of a row drawn on the list background (a header, an empty state, a button):
    /// 16 pt on iOS; 0 on macOS, where the list itself is inset by `MacListCard.margin`
    /// (`macCardListMargins()`), so the row lines up with the cards.
    static var clearRowSideInset: CGFloat {
        #if os(macOS)
        0
        #else
        16
        #endif
    }
}

#if os(macOS)
/// Geometry of the iOS-style row card drawn on macOS by `listRowBackground(_:macFirst:macLast:)`.
/// macOS has no inset-grouped list style: every list style draws rows edge to edge. The list is
/// inset by `margin` instead (`macCardListMargins()`) and each row is its card, so a swiped
/// row's content is clipped at the card's edge, as on iOS.
enum MacListCard {
    /// Distance from the window's edges to the list, so to the cards.
    static let margin: CGFloat = 16
    static let cornerRadius: CGFloat = 16

    /// Row insets that keep the content inside the card (also the separator line's inset).
    /// Vertical insets are ignored on macOS.
    static let rowInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
}

extension View {
    /// Insets a main-window list whose rows are cards by `MacListCard.margin` (macOS). Apply it
    /// to the List before `pinnedColumnHeader`, so the header bar keeps the full width.
    func macCardListMargins() -> some View {
        padding(.horizontal, MacListCard.margin)
    }
}
#endif

extension View {
    /// Sets the row background. On macOS it also draws what the iOS `.sidebar` list style
    /// draws there: the rows of a section as one card, with rounded top corners on the first
    /// row and rounded bottom corners on the last row, and a separator line between rows. The
    /// macOS list styles draw rows edge to edge and no row separators (and the list style has
    /// the final say, so `.listRowSeparator(.visible)` can't force them); the line is drawn in
    /// the row background so it sits on the row's real bottom edge. The row content gets
    /// `MacListCard.rowInsets` so it stays inside the card, and the List needs
    /// `macCardListMargins()` so the cards are inset from the window's edges.
    /// Pass `macFirst`/`macLast` for the first/last row of a section (no separator under the
    /// last row, as iOS does). On iOS this is exactly `.listRowBackground(background)`.
    func listRowBackground<Background: View>(_ background: Background, macFirst isFirst: Bool, macLast isLast: Bool) -> some View {
        #if os(macOS)
        let radius = MacListCard.cornerRadius
        return self
            .listRowInsets(MacListCard.rowInsets)
            .listRowBackground(
                background
                    .overlay(alignment: .bottom) {
                        if !isLast {
                            Divider()
                                .padding(.leading, MacListCard.rowInsets.leading)
                                .padding(.trailing, MacListCard.rowInsets.trailing)
                        }
                    }
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: isFirst ? radius : 0,
                        bottomLeadingRadius: isLast ? radius : 0,
                        bottomTrailingRadius: isLast ? radius : 0,
                        topTrailingRadius: isFirst ? radius : 0,
                        style: .continuous
                    ))
            )
        #else
        self.listRowBackground(background)
        #endif
    }
}

// MARK: - Grouped list

/// Sectioned list for sheets that looks like the iOS inset-grouped `List` on both
/// platforms. macOS has no inset-grouped list style — a `List` there renders as a
/// sidebar-like list without row cards — so on macOS the same content is shown in a
/// grouped `Form`, matching the other sheets. On iOS this returns the plain `List`
/// itself (a function, not a wrapper view, so the iOS view tree is unchanged).
@ViewBuilder
func groupedList<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    #if os(macOS)
    Form(content: content)
        .formStyle(.grouped)
    #else
    List(content: content)
    #endif
}

// MARK: - Form text field
//
// Text field for Form rows that looks like iOS on both platforms: the title is shown as
// grey placeholder text inside the field. In a macOS grouped Form a plain `TextField`'s
// title becomes a separate leading label and the value is pushed to the trailing edge,
// so on macOS the label is hidden and the title is passed as the prompt. On iOS each
// overload returns exactly the original `TextField` call (functions, not a wrapper view,
// so modifiers such as `.focused` still apply to the TextField itself).

@ViewBuilder
func formTextField(_ titleKey: LocalizedStringKey, text: Binding<String>) -> some View {
    #if os(macOS)
    TextField(titleKey, text: text, prompt: Text(titleKey))
        .labelsHidden()
    #else
    TextField(titleKey, text: text)
    #endif
}

@ViewBuilder
func formTextField(_ titleKey: LocalizedStringKey, text: Binding<String>, axis: Axis) -> some View {
    #if os(macOS)
    TextField(titleKey, text: text, prompt: Text(titleKey), axis: axis)
        .labelsHidden()
    #else
    TextField(titleKey, text: text, axis: axis)
    #endif
}

@ViewBuilder
func formTextField(verbatim title: String, text: Binding<String>) -> some View {
    #if os(macOS)
    TextField(title, text: text, prompt: Text(verbatim: title))
        .labelsHidden()
    #else
    TextField(title, text: text)
    #endif
}

// MARK: - Principal items in the main window

extension ToolbarItemPlacement {
    /// Use instead of `.principal` for toolbar items in views shown in the main window
    /// (tab roots and views pushed from them). iOS: `.principal` (centre of the
    /// navigation bar). macOS: the tab bar already occupies the centre of the window
    /// toolbar, and a `.principal` item would sit beside it and push the tabs aside,
    /// so the item goes to the trailing action area instead.
    static var principalOutsideTabBar: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .principal
        #endif
    }
}

// MARK: - Toolbar in a side strip (iPhone Duo)
//
// On some devices and postures (the iPhone Duo folded, or unfolded in landscape) iOS 27 moves
// the status bar, the navigation bar's items and the tab bar into a vertical strip on the
// trailing edge. The strip holds about four items; the rest go to a system overflow menu
// beside ours. No API reports the strip, but it reserves a safe-area inset on its side
// (measured: 84 pt trailing, 0 leading), while every other layout has symmetric side insets
// (an iPhone in landscape: 62 / 62). The tab roots' `MainWindowToolbar` reads
// `\.toolbarInSideStrip` and then puts the toolbar in one row of the top bar.

extension EnvironmentValues {
    /// Whether the main window's toolbar is drawn in a side strip; set by
    /// `detectsToolbarSideStrip()` on `MainTabView`. Always false on macOS.
    @Entry var toolbarInSideStrip: Bool = false
    /// The width of the main window's content beside the strip, less the bar's leading margin;
    /// 0 when there is no strip. Sizes `MainWindowToolbar`'s side-strip row.
    @Entry var toolbarSideStripWidth: CGFloat = 0
}

extension View {
    /// Sets `\.toolbarInSideStrip` and `\.toolbarSideStripWidth` for this view's content from
    /// its safe area. iOS only; on macOS it returns the view unchanged.
    func detectsToolbarSideStrip() -> some View {
        #if os(iOS)
        modifier(ToolbarSideStripDetector())
        #else
        self
        #endif
    }

    /// The navigation bar of a tab root for `MainWindowToolbar`: an inline title, so no empty
    /// large-title band appears above the search field under the one-row toolbar (tab roots have
    /// an empty title, so it looks the same outside the strip), and while the toolbar is in a
    /// side strip a bar that never minimizes on scroll, since the row holds the tab's only
    /// controls. Only values change with the strip, never the view's structure, so folding or
    /// rotating rebuilds nothing. iOS only; on macOS it returns the view unchanged.
    func sideStripNavigationBar() -> some View {
        #if os(iOS)
        modifier(SideStripNavigationBar())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct SideStripNavigationBar: ViewModifier {
    @Environment(\.toolbarInSideStrip) private var inSideStrip

    // The `#available` branch is fixed per OS, so the strip only changes a value. Never an
    // explicit `.automatic` title mode: it is not the same as none (it shows an empty large-title
    // band on Equipment and Marine Life, measured).
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 27.0, *) {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbarMinimizationBehavior(inSideStrip ? .never : .automatic, for: .navigationBar)
        } else {
            content.navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif

#if os(iOS)
extension EdgeInsets {
    /// Whether these safe-area insets are those of a window beside a toolbar side strip:
    /// asymmetric side insets, a strip on one edge and nothing on the other.
    nonisolated var isToolbarSideStrip: Bool { abs(trailing - leading) >= 40 }
}

private struct ToolbarSideStripDetector: ViewModifier {
    /// The content width beside the strip, or 0 when there is none.
    @State private var stripContentWidth: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .environment(\.toolbarInSideStrip, stripContentWidth > 0)
            // Less the bar's 20 pt leading margin: the row lines up with the search field.
            .environment(\.toolbarSideStripWidth, max(stripContentWidth - 20, 0))
            .background {
                GeometryReader { proxy in
                    let insets = proxy.safeAreaInsets
                    let isStrip = insets.isToolbarSideStrip
                    Color.clear
                        .onChange(of: isStrip ? proxy.size.width : 0, initial: true) { _, width in
                            stripContentWidth = width
                        }
                }
            }
    }
}
#endif

// MARK: - Toolbar items in sheets
//
// In a sheet, macOS renders `.primaryAction` and `.confirmationAction` items as the
// sheet's default button: accent-filled, at the bottom, triggered by Return.

extension ToolbarItemPlacement {
    /// Use instead of `.primaryAction` for utility items (filter, add, refresh, menus)
    /// in a view presented as a sheet. iOS: `.primaryAction` (trailing edge of the
    /// navigation bar). macOS: `.automatic`, so the item is an ordinary toolbar button
    /// rather than the sheet's accent-filled default button.
    static var sheetPrimaryAction: ToolbarItemPlacement {
        #if os(macOS)
        .automatic
        #else
        .primaryAction
        #endif
    }
}

extension View {
    /// Label colour for a `.confirmationAction` button. iOS draws the button as
    /// coloured text; macOS draws it accent-filled, where a coloured label would be
    /// unreadable, so the colour is applied on iOS only.
    func confirmationActionForeground<S: ShapeStyle>(_ style: S) -> some View {
        #if os(macOS)
        self
        #else
        self.foregroundStyle(style)
        #endif
    }
}

// MARK: - Button styles matching iOS defaults
//
// On iOS an unstyled Button is borderless (tinted label, no background) and, inside a
// List/Form, becomes a full-width tappable row. On macOS an unstyled Button is a bordered
// push button (grey capsule sized to its label) everywhere, including inside Lists.
// These helpers give macOS the iOS look; on iOS they return the view unchanged.

extension View {
    /// Use on a `Button` that acts as a whole `List`/`Form` row (a navigation-style row,
    /// a picker choice, or a text action row such as "Connect as New Device").
    /// A colour set on the label takes precedence. On macOS a colour set on the Button itself
    /// is lost (the style redraws the label in the default colour), so a custom colour goes on
    /// the label: unconditionally, or inside `#if os(macOS)` to keep the iOS code unchanged
    /// (see "Fetch Weather" and "Copy Site Information" in the edit sheets). An action row
    /// in the accent colour, as iOS draws it, puts `accentLabelOnMac()` on its label.
    func listRowButton() -> some View {
        #if os(macOS)
        self.buttonStyle(ListRowButtonStyle())
            .foregroundStyle(.tint)
        #else
        self
        #endif
    }

    /// macOS: a `listRowButton()` label in the accent colour, as iOS draws an action row.
    /// The macOS style draws an uncoloured label in the primary colour (observed: white in a
    /// dark sheet), so the colour goes on the label. On iOS the view is unchanged.
    func accentLabelOnMac() -> some View {
        #if os(macOS)
        self.foregroundStyle(Color.accentColor)
        #else
        self
        #endif
    }

    /// macOS: a tooltip, only when `text` is set. On iOS the view is unchanged: `help(_:)` there
    /// also sets the accessibility hint, which would repeat a label VoiceOver already reads.
    @ViewBuilder
    func helpOnMac(_ text: Text?) -> some View {
        #if os(macOS)
        if let text { self.help(text) } else { self }
        #else
        self
        #endif
    }

    /// Use on a `Button` placed in an ordinary layout (cards, headers, bottom bars,
    /// icon buttons, inline links) that relies on the iOS default borderless look.
    func borderlessButton() -> some View {
        #if os(macOS)
        self.buttonStyle(.borderless)
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Full-width, chrome-free row button: accent-coloured by default, red for
/// destructive buttons, dimmed while pressed or disabled — as on iOS.
private struct ListRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.foreground))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.4 : (configuration.isPressed ? 0.6 : 1))
    }
}
#endif

// MARK: - Full-width segmented picker

extension View {
    /// Segmented picker that fills the available width, as on iOS.
    /// On macOS a segmented control sizes to its segments and shows its label,
    /// so the label is hidden and the picker is given the full width.
    /// Do not use for deliberately compact pickers (inline toggles, toolbar items).
    func fullWidthSegmentedPicker() -> some View {
        #if os(macOS)
        self.pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
        #else
        self.pickerStyle(.segmented)
        #endif
    }
}

// MARK: - macOS shims for iOS-only SwiftUI APIs
//
// BlueDive shares one SwiftUI codebase between iOS/iPadOS and native macOS.
// The shims below give iOS-only modifiers and toolbar placements a macOS
// equivalent so call sites stay identical on both platforms, instead of
// wrapping every use in `#if os(iOS)`.

#if os(macOS)
/// Stand-in for `NavigationBarItem`, which is unavailable on macOS.
/// Only used as the parameter type of the `navigationBarTitleDisplayMode(_:)` shim below.
enum NavigationBarItem {
    enum TitleDisplayMode { case automatic, inline, large }
}

extension View {
    /// No-op on macOS: windows and sheets have no navigation bar title display mode.
    func navigationBarTitleDisplayMode(_ displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        self
    }
}

extension ToolbarItemPlacement {
    /// macOS has no bottom bar; items placed there appear in the window toolbar instead.
    static var bottomBar: ToolbarItemPlacement { .automatic }

    /// Leading edge of the macOS window toolbar.
    static var topBarLeading: ToolbarItemPlacement { .navigation }

    /// Trailing edge of the macOS window toolbar.
    static var topBarTrailing: ToolbarItemPlacement { .automatic }
}

/// UIKit semantic colours referenced by shared views as `Color(.name)`,
/// mapped to their closest AppKit equivalents.
extension NSColor {
    static var systemGroupedBackground: NSColor { .windowBackgroundColor }
}
#endif

// MARK: - Main-window list search

extension View {
    /// The search field of a main-window tab (Dives, Equipment, Marine Life), the same on
    /// every tab: on iOS and iPadOS always shown below the navigation bar (the default
    /// placement hides it until pulled down on iPhone and collapses it to a button on iPad);
    /// on macOS the toolbar field, always shown.
    func mainListSearchable(text: Binding<String>, prompt: Text) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        #else
        searchable(text: text, prompt: prompt)
        #endif
    }
}

// MARK: - Standard sheet presentation

extension View {
    /// The presentation every `.sheet` uses: page sizing, the large detent and a drag
    /// indicator. On macOS it also applies the in-app language: there each sheet is hosted in
    /// its own window whose root resets `\.locale` to the system language, so the override set
    /// on the main window (`LanguageOverrideModifier` in `BlueDiveApp`) doesn't reach sheets,
    /// including sheets presented from another sheet. On iOS sheets inherit the override and
    /// this is exactly the three presentation modifiers.
    ///
    /// `halfHeight` is for a short action sheet (the dive list's Options): on iPhone it opens at
    /// the medium detent and can be pulled up to large; on macOS it keeps the page's width and
    /// fits its height to the content (macOS has no detents). iPad shows a page sheet either way
    /// (detents apply only at compact width).
    @ViewBuilder
    func standardSheetPresentation(dragIndicator: Visibility = .visible, halfHeight: Bool = false) -> some View {
        #if os(macOS)
        let localized = self.modifier(AppLanguageSheetLocale())
            // A sheet window inherits custom environment values: its root starts outside any
            // pushed-in-sheet context (`sheetDismiss` of the page that presented it) and
            // without the Marine Life tab's `showDiveList`.
            .environment(\.sheetDismiss, nil)
            .environment(\.showDiveList, nil)
        if halfHeight {
            localized
                .presentationSizing(.page.fitted(horizontal: false, vertical: true))
                .presentationDetents([.large])
                .presentationDragIndicator(dragIndicator)
        } else {
            localized
                .presentationSizing(.page)
                .presentationDetents([.large])
                .presentationDragIndicator(dragIndicator)
        }
        #else
        self.presentationSizing(.page)
            .presentationDetents(halfHeight ? [.medium, .large] : [.large])
            .presentationDragIndicator(dragIndicator)
        #endif
    }
}

#if os(macOS)
private struct AppLanguageSheetLocale: ViewModifier {
    // Observed, so an open sheet follows a language change made in Settings.
    @State private var prefs = UserPreferences.shared

    func body(content: Content) -> some View {
        content.modifier(LanguageOverrideModifier(locale: prefs.languageMode.locale))
    }
}
#endif


// MARK: - Side-by-Side Cards (macOS wide-window layouts)

extension View {
    /// macOS: lets a card stretch to the height of its neighbour in a side-by-side
    /// layout (the pair's HStack uses `.fixedSize(horizontal: false, vertical: true)`).
    /// Apply before the card's inner `.padding()`. iOS: returns the view unchanged, unless
    /// `iPadSideBySide` (an iPad wide-window layout that puts the cards side by side, e.g. the
    /// Gas tab's with `DiveDetailView.usesTwoColumnCards`), where it stretches as on macOS.
    @ViewBuilder
    func fillsAvailableHeightOnMac(iPadSideBySide: Bool = false) -> some View {
        #if os(macOS)
        frame(maxHeight: .infinity, alignment: .topLeading)
        #else
        if iPadSideBySide {
            frame(maxHeight: .infinity, alignment: .topLeading)
        } else {
            self
        }
        #endif
    }

    /// Horizontal card padding. iOS: the standard `.padding(.horizontal)`. macOS: the
    /// standard padding on the outer edge (`side`) and `inner` on the inner edge. Pass half
    /// the screen's vertical card spacing as `inner` (10 for the Gas tab's 20 pt stack, 12
    /// for Statistics' 24 pt stack) so the gap between two side-by-side cards matches the
    /// gap between the cards above and below them. `sideBySide: false` (a macOS fallback that
    /// stacks the same card full width) gives the standard padding on both sides.
    /// `iPadSideBySide` (iOS): an iPad wide-window layout that puts the cards side by side, as
    /// in `fillsAvailableHeightOnMac(iPadSideBySide:)`, gets the macOS padding.
    @ViewBuilder
    func sideBySideCardPadding(_ side: HorizontalEdge, inner: CGFloat = 10, sideBySide: Bool = true,
                               iPadSideBySide: Bool = false) -> some View {
        #if os(macOS)
        if sideBySide {
            padding(side == .leading ? .leading : .trailing)
                .padding(side == .leading ? .trailing : .leading, inner)
        } else {
            padding(.horizontal)
        }
        #else
        if iPadSideBySide {
            padding(side == .leading ? .leading : .trailing)
                .padding(side == .leading ? .trailing : .leading, inner)
        } else {
            padding(.horizontal)
        }
        #endif
    }
}

// MARK: - Wrapping Chip Layout

/// Lays out chips left to right and wraps onto a new line when the next chip would not
/// fit the proposed width (macOS filter sheet, the dive profile legend's per-sensor and
/// per-tank entries, and the dive chart's line chips, centred and balanced, on both
/// platforms). Lines are separated by `spacing`, like the chips within a line.
struct WrappingChipLayout: Layout {
    var spacing: CGFloat
    /// Whether the layout takes the whole proposed width (the default), or only its widest line,
    /// so a parent can centre it (the dive profile's stacked legend on macOS and iPad).
    var fillsProposedWidth = true
    /// Whether each line is centred in the layout's width (the dive profile's stacked legend on
    /// macOS and iPad), rather than starting at its leading edge (the default).
    var centersLines = false
    /// Whether the lines are evened out: as few lines as the width allows, each as close to the
    /// same width as the chips permit (e.g. 4 + 4 rather than 7 + 1; the dive chart's chips).
    /// Off by default (greedy lines).
    var balancesLines = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = lines(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        // Fill a finite proposed width; with no width limit (nil or infinite proposal),
        // report the widest line instead of an infinite size.
        let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        guard fillsProposedWidth else { return CGSize(width: min(width, proposedWidth ?? width), height: height) }
        return CGSize(width: proposedWidth ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in lines(maxWidth: bounds.width, subviews: subviews) {
            var x = centersLines ? bounds.minX + max(bounds.width - row.width, 0) / 2 : bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// The lines for `maxWidth`: greedy, or with `balancesLines` the narrowest width that still
    /// gives as few lines (found by halving the interval between the widest chip and `maxWidth`),
    /// so the chips spread evenly over those lines.
    private func lines(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        // Each chip's ideal size, measured once: it does not depend on the trial widths below.
        let idealSizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let greedy = arrangeRows(maxWidth: maxWidth, subviews: subviews, idealSizes: idealSizes)
        guard balancesLines, greedy.count > 1, maxWidth.isFinite else { return greedy }
        let widestChip = greedy.flatMap(\.sizes).map(\.width).max() ?? 0
        var low = widestChip
        var high = maxWidth
        var best = greedy
        // Half a point is finer than any visible difference.
        while high - low > 0.5 {
            let middle = (low + high) / 2
            let candidate = arrangeRows(maxWidth: middle, subviews: subviews, idealSizes: idealSizes)
            if candidate.count <= greedy.count {
                best = candidate
                high = middle
            } else {
                low = middle
            }
        }
        return best
    }

    /// Greedy line breaking: each chip at its ideal size. A chip wider than the whole line
    /// is measured again at the line width, so its label wraps inside the chip (and the line
    /// gets that taller height) instead of overlapping the next line.
    private func arrangeRows(maxWidth: CGFloat, subviews: Subviews, idealSizes: [CGSize]) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            var size = idealSizes[index]
            if size.width > maxWidth {
                size = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
                size.width = min(size.width, maxWidth)
            }
            let neededWidth = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && neededWidth > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
            current.sizes.append(size)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

#if os(macOS)
/// macOS wide-window density layouts: shows `wide` when the available width is at least
/// `minWidth`, otherwise `narrow` (the iOS arrangement of the same content). It switches on
/// the proposed width rather than with `ViewThatFits`, which measures each text on one line,
/// so a long site name would flip a layout that actually fits. Used only inside
/// `#if os(macOS)` branches; iOS keeps its own layout untouched.
struct WidthAdaptiveLayout<Wide: View, Narrow: View>: View {
    let minWidth: CGFloat
    @ViewBuilder let wide: Wide
    @ViewBuilder let narrow: Narrow
    /// nil until first measured: assume wide, the usual Mac sheet width (~700 pt).
    @State private var width: CGFloat?

    var body: some View {
        Group {
            if (width ?? .infinity) >= minWidth {
                wide
            } else {
                narrow
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// macOS wide-window density layouts: places its subviews side by side, each taking its
/// share of the offered width (`weights`, e.g. `[3, 2]` for ⅗ and ⅖), all as tall as the
/// tallest. It sizes to the width it is offered — a scroll view's content area, without a
/// permanent scroller — never to its content: `containerRelativeFrame` uses the scroll
/// view's full width, so with permanent scroll bars the row was a scroller wider than its
/// space and the sheet window grew without end to fit it.
struct ProportionalHStack: Layout {
    let weights: [CGFloat]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // An unspecified or infinite width (a probe for the ideal or largest size) gives the
        // subviews' ideal widths, never an infinite size.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width }
        let height = subviews.indices.reduce(0) { tallest, index in
            max(tallest, subviews[index].sizeThatFits(ProposedViewSize(width: share(index, of: width, count: subviews.count), height: nil)).height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for index in subviews.indices {
            let width = share(index, of: bounds.width, count: subviews.count)
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width
        }
    }

    /// The subview's share of `width`; a subview without a weight gets none.
    private func share(_ index: Int, of width: CGFloat, count: Int) -> CGFloat {
        let total = weights.prefix(count).reduce(0, +)
        guard index < weights.count, total > 0 else { return 0 }
        return width * weights[index] / total
    }
}
#endif

// MARK: - One-Line List Rows (wide-window layouts)

/// Whether a view uses the wide-window layouts (one-line rows with a column header, the chart's
/// one-line legend, the dive list's profile preview; not the chart's chips, which flow in
/// `WrappingChipLayout` everywhere): always on macOS; on iPad
/// in a wide window (regular width) at a text size below the accessibility sizes, where the
/// one-line rows' fixed columns would cut the text off. iPhone, and iPad in Slide Over, a narrow
/// Split View or a narrow window, keep the stacked layouts. Declare it once in a view
/// (`private var wideWindow = WideWindowLayout()`) and read `isActive`.
struct WideWindowLayout: DynamicProperty {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    var isActive: Bool {
        #if os(macOS)
        true
        #else
        Self.isSupportedOnDevice && horizontalSizeClass == .regular
            && !dynamicTypeSize.isAccessibilitySize
        #endif
    }

    /// Whether this device can show the wide-window layouts at all: macOS and iPad, never
    /// iPhone. Constant while the app runs, so a branch on it never changes a view's shape.
    static var isSupportedOnDevice: Bool {
        #if os(macOS)
        true
        #else
        UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }
}

#if os(iOS)
extension View {
    /// `pinnedColumnHeader` on iPad only: iPhone never shows the column labels, so its lists
    /// keep exactly their view tree (no empty header bar). The device type never changes while
    /// the app runs, so the view tree never switches.
    @ViewBuilder
    func pinnedColumnHeaderOnIPad<Header: View>(
        _ layout: OneLineRowsLayout,
        isShown: Bool,
        @ViewBuilder header: () -> Header
    ) -> some View {
        if WideWindowLayout.isSupportedOnDevice {
            pinnedColumnHeader(layout, isShown: isShown, header: header)
                .environment(layout)
        } else {
            self
        }
    }
}
#endif

/// Whether a list's rows show their one-line (column) version (wide-window layouts, see
/// `WideWindowLayout`: the Dives, Equipment, Documents and Marine Life lists on macOS and on
/// iPad in a wide window). Owned by the list's view in `@State` and put in the List's
/// environment; each row writes it from the version `ViewThatFits` shows, so the list shows its column header — pinned above the list (`pinnedColumnHeader`) or as a row
/// (`columnHeaderRow`) — only with one-line rows (no empty header in the stacked layout).
/// Rows only write it, never read it in `body`, so a change redraws the header, not the rows. A stable
/// reference rather than a Binding, which would change on every parent redraw.
@Observable final class OneLineRowsLayout {
    var isOneLine = true

    /// Width the List gives a one-line row, reported by the rows (0 until one is laid out), so
    /// a column header pinned above the List (outside its rows) can take exactly the rows' width.
    /// A width rather than a position: a row slides sideways while it is swiped, its width does not.
    var rowContentWidth: CGFloat = 0

    /// Natural width of every one-line row and column header (Dives, Equipment, Documents,
    /// Marine Life): the widest one-line row, the Dives row (`DiveListColumns`: 1 012 pt).
    /// `ViewThatFits` switches a row to its stacked version when the List gives it less than its
    /// natural width, so the same value makes all the lists switch at the same window width, as
    /// long as their rows get the same width: use the `.sidebar` list style (16 pt row insets each
    /// side on macOS). A `.plain` list gives its rows 15 pt more (measured), so its rows
    /// would switch at a narrower window. Raise it if a one-line row gets wider than this.
    static let rowWidth: CGFloat = 1012
}

/// Content of a column header row: `labels` (one VoiceOver header element) with an invisible
/// fallback, so the labels never overflow during the moment between the rows switching to
/// stacked and the header row being removed.
struct ColumnHeaderRowContent<Labels: View>: View {
    @ViewBuilder let labels: Labels

    var body: some View {
        ViewThatFits(in: .horizontal) {
            labels
                .oneLineRowWidth()
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            Color.clear
                .frame(height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// A column header pinned above a list (macOS, and iPad in a wide window), so its labels stay
/// visible while the list scrolls. Shown only while `isShown` and the rows are one-line, at the width the List gives
/// those rows (`OneLineRowsLayout.rowContentWidth`), centred as the rows are between their equal
/// side insets. Its own view, so a layout change redraws only it.
struct PinnedColumnHeader<Header: View>: View {
    let layout: OneLineRowsLayout
    let isShown: Bool
    let header: Header

    var body: some View {
        if isShown, layout.isOneLine, layout.rowContentWidth > 0 {
            // At most the rows' width, not exactly: with no row on screen (every section
            // collapsed) the width is not updated, and a narrower window must still hide the
            // labels (`ColumnHeaderRowContent`'s fallback) instead of overflowing.
            header
                .frame(maxWidth: layout.rowContentWidth)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
        }
    }
}

extension View {
    /// Pins a column header to the top of a list (see `PinnedColumnHeader`): a bar with the
    /// system scroll edge effect on iOS 26+ and macOS 26+, a safe-area inset over the bar material before.
    /// The list's one-line rows report their width with `reportsRowContentWidth(to:)`.
    @ViewBuilder
    func pinnedColumnHeader<Header: View>(
        _ layout: OneLineRowsLayout,
        isShown: Bool = true,
        @ViewBuilder header: () -> Header
    ) -> some View {
        let pinned = PinnedColumnHeader(layout: layout, isShown: isShown, header: header())
        if #available(iOS 26.0, macOS 26.0, *) {
            safeAreaBar(edge: .top, spacing: 0) {
                pinned
            }
        } else {
            safeAreaInset(edge: .top, spacing: 0) {
                pinned
                    .background(.bar)
            }
        }
    }

    /// Shows a column header as a plain List row: no row background or separator. A row, not a
    /// section header, so it has exactly the rows' width and insets (a sidebar section header is
    /// wider and shrinks on hover for its disclosure chevron, which shifts the labels). On macOS
    /// it has the card rows' insets (`MacListCard.rowInsets`); on iPad the list's own row insets,
    /// as the rows. Either way its labels stay over their columns.
    @ViewBuilder
    func columnHeaderRow() -> some View {
        #if os(macOS)
        self
            .listRowInsets(MacListCard.rowInsets)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        #else
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        #endif
    }

    /// Gives a one-line row (or its column header) the shared natural width
    /// `OneLineRowsLayout.rowWidth`, so every list switches to stacked rows at the same window
    /// width; the row still fills the width the List gives it. `columnsWidth` (a row's columns
    /// plus spacing) is checked in debug builds: a row wider than `rowWidth` would switch later
    /// than the other lists.
    func oneLineRowWidth(columnsWidth: CGFloat = 0) -> some View {
        assert(columnsWidth <= OneLineRowsLayout.rowWidth,
               "One-line row is \(columnsWidth) pt wide: raise OneLineRowsLayout.rowWidth so all lists switch together")
        return frame(idealWidth: OneLineRowsLayout.rowWidth, maxWidth: .infinity, alignment: .leading)
    }

    /// Style of one column label in a header row.
    func columnHeaderLabel() -> some View {
        self
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .lineLimit(1)
    }

    /// Reports to the list's `OneLineRowsLayout` (nil outside such a list) which version of a
    /// row appeared. Writes only when the value changes.
    func reportsOneLine(_ isOneLine: Bool, to layout: OneLineRowsLayout?) -> some View {
        onAppear {
            guard let layout, layout.isOneLine != isOneLine else { return }
            layout.isOneLine = isOneLine
        }
    }

    /// Reports a one-line row's laid-out width to the list's `OneLineRowsLayout` (nil outside
    /// such a list), for its pinned column header. Writes only when the value changes.
    func reportsRowContentWidth(to layout: OneLineRowsLayout?) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            guard let layout, layout.rowContentWidth != width else { return }
            layout.rowContentWidth = width
        }
    }
}
