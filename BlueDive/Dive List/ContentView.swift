import SwiftUI
import SwiftData
import CoreBluetooth
import UniformTypeIdentifiers
import WidgetKit
import os.log
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension UTType {
    static let uddf = UTType(importedAs: "org.uddf.uddf")
    static let garminFIT = UTType(importedAs: "com.garmin.fit")
    static let blueDiveXML = UTType(exportedAs: "app.bluedive.xml")
    static let ssrf = UTType(importedAs: "org.subsurface-divelog.ssrf")
}

// Must match `appGroupSuite` in BlueDiveWidgetExtension.swift.
let widgetAppGroupSuite = "group.app.bluedive.universal"

struct ContentView: View {
    @Environment(\.modelContext) var modelContext
    /// Every dive, newest first (DiveStore's latest delivery from DiveDataFeeder, the only
    /// @Query Dive owner). For actions; the view body reads `store.dives`.
    var dives: [Dive] { store.currentDives }
    @State private var prefs = UserPreferences.shared
    @Environment(DiveStore.self) private var store

    @State var showScannerSheet = false
    /// Driven by BluetoothScannerView's sync state. True while a BLE connection is open and a
    /// retrieval may be in flight, where a swipe-dismiss would tear down and free the device
    /// pointer out from under the background read.
    @State private var isBluetoothSyncTeardownUnsafe = false
    @State var showFileImporter = false
    @State var importError: ImportError?
    @State var showErrorAlert = false
    @State private var showDeleteConfirmation = false
    @State private var diveToDelete: IndexSet?
    @State private var diveToDeleteDirectly: Dive?
    @State private var showDeleteSingleConfirmation = false
    @State private var diveToMove: Dive?
    /// The dive whose Options sheet is shown (swipe → Options).
    @State private var diveForOptions: Dive?
    /// The action chosen in the Options sheet, run once the sheet has closed (most of them
    /// present another sheet, which cannot be presented while this one is closing).
    @State private var pendingDiveOption: (option: DiveOption, dive: Dive)?
    /// The dive editor shown from the dive list (Options → Edit Dive → a tab's editor).
    @State private var diveEditor: DiveEditorTarget?
    /// Merge Dives, open while set: from the … menu (no dive chosen), or from a dive's Options
    /// (Merge with…, that dive as the first). The starting dive travels in the item, so the sheet
    /// is built with it: with `isPresented` and a separate state, the first opening read the
    /// value from before it was set and showed nothing selected.
    @State private var mergeRequest: DiveSheetRequest?
    /// Edit Multiple Dives, open while set (likewise: the … menu, or a dive's Options with that
    /// dive selected).
    @State private var bulkEditRequest: DiveSheetRequest?
    @State var isImporting = false
    @State var importProgressFileName: String = ""
    @State var importProgressCurrent: Int = 0
    @State var importProgressTotal: Int = 0
    @State var isExporting = false
    @State var exportProgressCurrent: Int = 0
    @State var exportProgressTotal: Int = 0
    @State var exportDocument: ExportableFileDocument?
    @State var exportFileName: String = ""
    @State var showFileExporter = false
    @State var exportContentType: UTType = .xml
    @State private var showFingerprintDebug = false
    /// Bundles everything the import-format picker needs in a single optional.
    /// The sheet is driven by this value so SwiftUI always has the data ready
    /// at the moment it constructs the sheet body — avoiding the first-launch
    /// race where `pendingImportData` arrived after `showImportFormatPicker`
    /// was already set to `true`.
    struct PendingImport: Identifiable {
        let id = UUID()
        let url: URL
        let data: Data
        var formatOptions: ImportFormatOptions
        var fileType: ImportFileType = .macDive
    }
    @State var pendingImport: PendingImport?
    /// A fingerprint file opened from Files/Finder/AirDrop/Mail, handed to `.fingerprintImportFlow`.
    @State var pendingFingerprintImport: FingerprintImportRequest?
    @State var importFormatOptions = ImportFormatOptions()

    struct PendingDuplicateImport: Identifiable {
        let id = UUID()
        let parsedDives: [BlueDiveGlobalData]
        let duplicates: [DuplicateImportMatch]
        let fileName: String
        /// Import Species (BlueDive XML), chosen before the duplicates were found.
        let createsSpecies: Bool
        /// Continue Numbering, likewise.
        let continuesNumbering: Bool
    }
    @State var pendingDuplicateImport: PendingDuplicateImport?

    @State private var showProfile = false

    @State private var showDiveTrips = false
    @State private var showCalendarHeatmap = false
    @State private var showPhotoBatchImport = false
    @State private var showDashboard = false
    @State private var showMinimumGasPlanning = false
    @State private var showGasDensityCalculator = false
    @State private var showBestMixCalculator = false
    @State private var isSyncing = false
    @State private var showManualDiveDatePicker = false
    @State private var manualDiveDate = Date.now
    @State private var manualDiveDiverName = ""

    @AppStorage(DiverFilter.storageKey) private var selectedDiver: String = ""
    @AppStorage("showCalculatorsMenu") private var showCalculatorsMenu = false
    @AppStorage("autoSequenceEnabled") private var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled
    @Environment(FileImportCoordinator.self) var importCoordinator
    /// The main tabs this window shows: an XML file for a hidden tab is refused (Settings →
    /// Appearance & Language → Main Tabs).
    @Environment(\.shownMainTabs) var shownMainTabs
    @State private var collapsedDiverSections: Set<String> = []
    /// Whether the dive rows show their one-line version (wide window: macOS, iPad at regular
    /// width), and their width, reported by the rows; the column header pinned above the list is
    /// shown only then, at that width. Starts one-line: the main window opens maximized.
    @State private var diveListLayout = OneLineRowsLayout()
    #if os(macOS)
    /// Keyboard focus of the dive list, for the arrow keys and Return.
    @FocusState private var isDiveListFocused: Bool
    #endif
    /// Wide-window layouts (macOS; iPad at regular width): see `WideWindowLayout`.
    private var wideWindow = WideWindowLayout()
    /// Selected dive (a click or the arrow keys on macOS, a tap on iPad); the profile preview
    /// above the list shows it. An observable object rather than a `UUID?` `@State` so a
    /// selection change redraws only the panel and the row highlights, not this body (the list
    /// reads it only in actions).
    @State private var listSelection = DiveListSelection()

    /// Whether the profile preview is shown above the list: when the setting is on, on macOS and
    /// on iPad in a wide window (`WideWindowLayout`); a narrow iPad window (Slide Over, a narrow
    /// Split View or Stage Manager window) keeps the plain list. iPhone never shows it.
    private var showsProfilePreview: Bool {
        prefs.showDiveListProfilePreview && wideWindow.isActive
    }
    /// Dive opened by `openDive` (a tap on a row on iOS; a double-click or Return on macOS),
    /// pushed through `navigationDestination(item:)`.
    @State private var openedDiveTarget: DiveNavTarget?

    /// Opens the dive's Options sheet.
    private func optionsSwipeButton(for summaryID: UUID) -> some View {
        Button {
            diveForOptions = store.diveByID[summaryID]
        } label: {
            Label("Options", systemImage: "ellipsis")
        }
        .tint(.gray)
    }

    /// The row's context menu: the Options sheet's actions, then Delete. Its content is built
    /// with the row (not when the menu opens), so it reads only the summary: each action looks
    /// the dive up when it is chosen.
    @ViewBuilder
    private func diveContextMenu(for summary: DiveSummary, offersMultiDiveActions: Bool) -> some View {
        let summaryID = summary.id
        Menu {
            ForEach(DiveOption.editableTabs, id: \.self) { tab in
                Button { performDiveOption(.edit(tab), summaryID: summaryID) } label: {
                    Label(tab.localizedName, systemImage: tab.icon)
                }
            }
        } label: {
            Label("Edit Dive", systemImage: "pencil")
        }
        Button { performDiveOption(.move, summaryID: summaryID) } label: {
            Label("Move to Diver", systemImage: "person.fill")
        }
        if offersMultiDiveActions {
            Button { performDiveOption(.merge, summaryID: summaryID) } label: {
                Label("Merge with…", systemImage: "arrow.triangle.merge")
            }
            Button { performDiveOption(.bulkEdit, summaryID: summaryID) } label: {
                Label("Edit Multiple Dives", systemImage: "square.and.pencil")
            }
        }
        Menu {
            Button { performDiveOption(.export(.blueDiveXML), summaryID: summaryID) } label: {
                Label("Export to BlueDive XML", systemImage: "doc.text")
            }
            Button { performDiveOption(.export(.uddf), summaryID: summaryID) } label: {
                Label("Export to UDDF", systemImage: "doc.badge.gearshape")
            }
            Button { performDiveOption(.export(.pdf), summaryID: summaryID) } label: {
                Label("Export to PDF", systemImage: "doc.richtext")
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        Divider()
        Button(role: .destructive) { performDiveOption(.delete, summaryID: summaryID) } label: {
            Label("Delete dive", systemImage: "trash")
        }
    }

    /// Runs an action of the row's context menu on its dive, looked up now.
    private func performDiveOption(_ option: DiveOption, summaryID: UUID) {
        guard let dive = store.diveByID[summaryID] else { return }
        performDiveOption(option, on: dive)
    }

    /// Runs an action of a dive's Options (the sheet, once closed, or the context menu).
    private func performDiveOption(_ option: DiveOption, on dive: Dive) {
        // The dive may have been deleted (here or on another device) while the sheet was open.
        guard !dive.isDeleted, dive.modelContext != nil else { return }
        switch option {
        case .edit(let tab):
            diveEditor = DiveEditorTarget(dive: dive, tab: tab)
        case .move:
            diveToMove = dive
        case .merge:
            mergeRequest = DiveSheetRequest(dive: dive)
        case .bulkEdit:
            bulkEditRequest = DiveSheetRequest(dive: dive)
        case .export(let format):
            exportDive(dive, as: format)
        case .delete:
            diveToDeleteDirectly = dive
            showDeleteSingleConfirmation = true
        }
    }

    /// Exports one dive as the dive page's export menu does.
    private func exportDive(_ dive: Dive, as format: DiveFileExport) {
        guard let data = format.data(for: dive, allDives: dives) else { return }
        let fileName = DiveExportFileName.make(for: dive, extension: format.fileExtension)
        #if os(macOS)
        format.save(data, fileName: fileName)
        #else
        exportDocument = ExportableFileDocument(data: data)
        exportFileName = fileName
        exportContentType = format.contentType
        showFileExporter = true
        #endif
    }

    /// Opens the dive detail view: a tap on a row (iOS), a double-click or Return on the
    /// selected row (macOS).
    private func openDive(_ summaryID: UUID) {
        #if os(iOS)
        // A dive pushed while a sheet is animating closed gets its navigation bar only partly
        // applied (the system back button beside the page's own, and no title), so the push
        // waits for the end of the animation. This is why the rows are buttons: a
        // NavigationLink row is pushed at once, whatever the stack's state says.
        if let coordinator = Self.closingPresentationCoordinator(),
           coordinator.animate(alongsideTransition: nil, completion: { context in
               // A cancelled interactive dismissal leaves the sheet shown: no push behind it.
               if !context.isCancelled { pushDive(summaryID) }
           }) {
            return
        }
        #endif
        pushDive(summaryID)
    }

    /// Pushes the dive, read when the push happens: after waiting for a sheet, the dive may
    /// have been deleted or the grouping changed (Settings) meanwhile.
    private func pushDive(_ summaryID: UUID) {
        guard store.diveByID[summaryID] != nil else { return }
        openedDiveTarget = DiveNavTarget(summaryID: summaryID, isGrouped: store.cachedShowGrouped)
    }

    #if os(iOS)
    /// The transition coordinator of a sheet, or any other presentation (an alert, a
    /// confirmation dialog), animating closed, if any. A tap right after an alert's button
    /// therefore also waits for the alert to go (a fraction of a second). Only the key window
    /// is checked: closing a sheet (its X, or dragging it) makes its window key, so a tap in
    /// that window finds it; a sheet closing in another window (iPad) does not affect this
    /// window's navigation bar, and at worst delays the push until it is gone.
    private static func closingPresentationCoordinator() -> UIViewControllerTransitionCoordinator? {
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var presenting = keyWindow?.rootViewController
        while let presented = presenting?.presentedViewController {
            if let coordinator = presented.transitionCoordinator,
               coordinator.viewController(forKey: .from) === presented {
                return coordinator
            }
            presenting = presented
        }
        return nil
    }
    #endif

    #if os(macOS)
    /// Trailing swipe-to-delete for a dive row. On iOS the List synthesizes this swipe from
    /// `.onDelete`; macOS does not, so it is added explicitly. Uses the same confirmation as
    /// the row's context-menu "Delete dive".
    private func deleteSwipeButton(for summaryID: UUID) -> some View {
        Button(role: .destructive) {
            if let dive = store.diveByID[summaryID] {
                diveToDeleteDirectly = dive
                showDeleteSingleConfirmation = true
            }
        } label: {
            Label("Delete dive", systemImage: "trash")
        }
        // Swipe actions are coloured by their tint; without this macOS uses the app's cyan
        // accent instead of the destructive red iOS applies automatically.
        .tint(.red)
    }

    /// Dives in the order the list shows them (collapsed diver sections skipped), for the
    /// arrow-key navigation.
    private var visibleDiveIDs: [UUID] {
        if store.cachedShowGrouped {
            return store.cachedGroupedSummaries
                .filter { !collapsedDiverSections.contains($0.key) }
                .flatMap { $0.value.map(\.id) }
        }
        return store.cachedFilteredSummaries.map(\.id)
    }

    /// Moves the selection one row up (-1) or down (+1) and scrolls it into view. With no
    /// selection (or one no longer shown), selects the first row.
    private func moveSelection(by offset: Int, proxy: ScrollViewProxy) {
        let ids = visibleDiveIDs
        guard !ids.isEmpty else { return }
        let target: UUID
        if let current = listSelection.diveID, let index = ids.firstIndex(of: current) {
            target = ids[min(max(index + offset, 0), ids.count - 1)]
        } else {
            target = ids[0]
        }
        listSelection.diveID = target
        proxy.scrollTo(target)
    }
    #endif

    /// The dive list. On macOS a row is selected with a click or the arrow keys — the profile
    /// preview above the list shows it, highlighted in cyan — and opened with a double-click or
    /// Return, the standard Mac list behaviour. The selection is kept by the app rather than
    /// `List(selection:)`, whose highlight fills the row with the accent colour and washes out
    /// its coloured chips. With the preview turned off (Settings → Dive Profile, or View →
    /// Show Profile Preview) the list is plain and a click opens the dive, as on iOS.
    /// On iOS this is exactly `List { … }`; the row decides what a tap does (on iPad with the
    /// preview shown it selects: see `tapSelectableDiveRow`).
    @ViewBuilder
    private func diveListContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
        let list = List(content: content)
        if !prefs.showDiveListProfilePreview {
            list
        } else {
            ScrollViewReader { proxy in
                list
                    .focusable()
                    .focusEffectDisabled()
                    .focused($isDiveListFocused)
                    .onKeyPress(.upArrow) {
                        moveSelection(by: -1, proxy: proxy)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        moveSelection(by: 1, proxy: proxy)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        guard let summaryID = listSelection.diveID else { return .ignored }
                        openDive(summaryID)
                        return .handled
                    }
            }
        }
        #else
        List(content: content)
        #endif
    }

    /// The dive rows of one list (or one diver section). Each `ForEach` row has a single shape,
    /// so `List` takes its fast path: it gets the row identities from the summaries' ids
    /// without evaluating every row. A row choosing between two shapes (link or selectable)
    /// would make it evaluate all rows — with their modifiers — on every list update, which
    /// macOS does each time the Dives tab is shown or hidden (about a second at 2 000 dives).
    /// So on macOS the profile-preview setting picks the row kind once for the whole list. On
    /// iOS the device does: iPad always uses the selectable row (which opens on the first tap
    /// while the preview is hidden), so a size-class change never swaps the rows; iPhone uses
    /// the link row.
    @ViewBuilder
    private func diveRows(
        _ summaries: [DiveSummary],
        onDelete: @escaping (IndexSet) -> Void
    ) -> some View {
        // Read once, not per row.
        let diveCount = store.dives.count
        #if os(macOS)
        if prefs.showDiveListProfilePreview {
            diveRowsForEach(summaries, onDelete: onDelete) { summary in
                selectableDiveRow(summary, rowNumber: diveCount - (store.diveIndexLookup[summary.id] ?? 0))
            }
        } else {
            diveRowsForEach(summaries, onDelete: onDelete) { summary in
                linkDiveRow(summary, rowNumber: diveCount - (store.diveIndexLookup[summary.id] ?? 0))
            }
        }
        #else
        if WideWindowLayout.isSupportedOnDevice {
            diveRowsForEach(summaries, onDelete: onDelete) { summary in
                tapSelectableDiveRow(summary, rowNumber: diveCount - (store.diveIndexLookup[summary.id] ?? 0))
            }
        } else {
            diveRowsForEach(summaries, onDelete: onDelete) { summary in
                linkDiveRow(summary, rowNumber: diveCount - (store.diveIndexLookup[summary.id] ?? 0))
            }
        }
        #endif
    }

    /// `ForEach` over dive rows with the row background, swipe actions, context menu and
    /// delete shared by every row kind. `row` must return one view of a single shape.
    private func diveRowsForEach<Row: View>(
        _ summaries: [DiveSummary],
        onDelete: @escaping (IndexSet) -> Void,
        @ViewBuilder row: @escaping (DiveSummary) -> Row
    ) -> some View {
        let firstID = summaries.first?.id
        let lastID = summaries.last?.id
        // Read once, not per row: Merge and Edit Multiple Dives need two dives, as in the … menu.
        let offersMultiDiveActions = store.dives.count >= 2
        return ForEach(summaries) { summary in
            row(summary)
            .listRowBackground(rowBackground(summary.id),
                               macFirst: summary.id == firstID, macLast: summary.id == lastID)
            #if os(iOS)
            // iOS starts the separator at the row's first Text (here the "#123" badge, whose
            // position varies with its width): start it at the row's leading edge instead, as
            // in the Equipment, Marine Life and Documents lists.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            #endif
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                // Options only (Move to Diver is in it): a full swipe opens it.
                optionsSwipeButton(for: summary.id)
            }
            #if os(macOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                deleteSwipeButton(for: summary.id)
            }
            #endif
            .contextMenu {
                diveContextMenu(for: summary, offersMultiDiveActions: offersMultiDiveActions)
            }
        }
        .onDelete(perform: onDelete)
    }

    /// A dive row's background, with the selected row's highlight on macOS and iPad (where the
    /// profile preview can be shown). iPhone has no preview: the plain background, no highlight
    /// to observe. The device type never changes while the app runs, so the row keeps its shape.
    @ViewBuilder
    private func rowBackground(_ summaryID: UUID) -> some View {
        if WideWindowLayout.isSupportedOnDevice {
            Color.primary.opacity(0.07)
                .overlay { DiveRowSelectionHighlight(selection: listSelection, summaryID: summaryID) }
        } else {
            Color.primary.opacity(0.07)
        }
    }

    /// A dive row that opens the dive when clicked or tapped: a plain button, as the rows of
    /// the Equipment, Marine Life and Documents tabs, rather than a NavigationLink, so
    /// `openDive` can delay the push on iOS until a closing sheet is gone.
    private func linkDiveRow(_ summary: DiveSummary, rowNumber: Int) -> some View {
        Button {
            openDive(summary.id)
        } label: {
            // With the chevron an iOS NavigationLink row draws (the row opens a page, not a
            // sheet); macOS ignores it. iPad uses `tapSelectableDiveRow`, with the same chevron.
            DiveRowView(summary: summary, diveNumber: rowNumber, showsChevron: true)
            // The whole row opens the dive, including the gaps between its texts (a plain
            // Button only responds where something is drawn).
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    #if os(macOS)
    /// A dive row with the profile preview on (macOS): a click selects it, a double-click
    /// opens it.
    private func selectableDiveRow(_ summary: DiveSummary, rowNumber: Int) -> some View {
        DiveRowView(summary: summary, diveNumber: rowNumber)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                openDive(summary.id)
            }
            // Simultaneous, so the selection follows the first click at once instead of
            // waiting for the double-click interval to expire.
            .simultaneousGesture(TapGesture().onEnded {
                listSelection.diveID = summary.id
                isDiveListFocused = true
            })
            // The row is no longer a link: expose it to VoiceOver as a button that opens
            // the dive, and mark the selected one.
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                openDive(summary.id)
            }
            .modifier(DiveRowSelectionAccessibility(selection: listSelection, summaryID: summary.id))
    }
    #endif

    #if os(iOS)
    /// A dive row on iPad: while the profile preview is shown, a tap selects it (the preview
    /// shows it) and a tap on the selected row opens it; otherwise a tap opens it, as a link row.
    private func tapSelectableDiveRow(_ summary: DiveSummary, rowNumber: Int) -> some View {
        Button {
            if !listSelection.isPreviewShown || listSelection.diveID == summary.id {
                openDive(summary.id)
            } else {
                listSelection.diveID = summary.id
            }
        } label: {
            DiveRowView(summary: summary, diveNumber: rowNumber, showsChevron: true,
                        chevronSelection: listSelection)
            // The whole row responds, including the gaps between its texts.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // VoiceOver: activating does what a tap does; "Open Dive" opens the dive at once.
        .accessibilityAction(named: Text("Open Dive")) {
            openDive(summary.id)
        }
        .modifier(DiveRowSelectionAccessibility(selection: listSelection, summaryID: summary.id))
    }
    #endif

    /// Dive detail view for a list row.
    @ViewBuilder
    private func diveDetailDestination(_ target: DiveNavTarget) -> some View {
        if let dive = store.diveByID[target.summaryID] {
            let rowNumber = store.dives.count - (store.diveIndexLookup[target.summaryID] ?? 0)
            let sortedDives: [Dive] = target.isGrouped
                ? (store.cachedGroupedDives.first {
                       $0.key == dive.diverName.trimmingCharacters(in: .whitespaces)
                   }?.value ?? [])
                : store.cachedFilteredDives
            DiveDetailView(dive: dive, sortedDives: sortedDives, diveNumber: rowNumber)
        }
    }

    // MARK: - Body
    
    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ZStack {
                AppBackground(opaque: false).ignoresSafeArea()

                VStack(spacing: 0) {
                    if !store.dives.isEmpty && showsProfilePreview {
                        ResizableProfilePreview(selection: listSelection)
                            // Above the list, so the line drawn while dragging the divider down
                            // stays visible over the list's rows.
                            .zIndex(1)
                    }
                    contentSection
                }
            }

            .sideStripNavigationBar()
            .mainListSearchable(text: $store.searchText, prompt: searchPrompt)
            .animation(.easeInOut(duration: 0.3), value: store.searchText)
            .toolbar { toolbarContent }
            .sheet(isPresented: $store.showFilterSheet) {
                DiveFilterSheet(
                    availableYears: store.cachedAvailableYears,
                    availableGasTypes: store.cachedAvailableGasTypes,
                    availableCountries: store.cachedAvailableCountries,
                    availableDiveTypes: store.cachedAvailableDiveTypes,
                    availableTags: store.cachedAvailableTags,
                    availableBuddies: store.cachedAvailableBuddies,
                    availableMarineLife: store.cachedAvailableMarineLife,
                    filterDateRange: $store.filterDateRange,
                    filterGasType: $store.filterGasType,
                    filterGasTypeNegate: $store.filterGasTypeNegate,
                    filterMinDepth: $store.filterMinDepth,
                    filterMaxDepth: $store.filterMaxDepth,
                    filterMinRating: $store.filterMinRating,
                    filterCountry: $store.filterCountry,
                    filterCountryNegate: $store.filterCountryNegate,
                    filterDiveType: $store.filterDiveType,
                    filterDiveTypeNegate: $store.filterDiveTypeNegate,
                    filterTag: $store.filterTag,
                    filterTagNegate: $store.filterTagNegate,
                    filterBuddy: $store.filterBuddy,
                    filterBuddyNegate: $store.filterBuddyNegate,
                    filterMarineLife: $store.filterMarineLife,
                    filterMarineLifeMode: $store.filterMarineLifeMode,
                    sortOrder: $store.sortOrder
                )
                .standardSheetPresentation()
            }
            .sheet(isPresented: $showMinimumGasPlanning) {
                MinimumGasCalculatorView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showGasDensityCalculator) {
                GasDensityCalculatorView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showBestMixCalculator) {
                BestMixCalculatorView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showFingerprintDebug) {
                FingerprintDebugView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showProfile) {
                DiverProfileView()
                    .standardSheetPresentation()
            }

            .sheet(isPresented: $showDiveTrips) {
                DiveTripsView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showCalendarHeatmap) {
                DiveCalendarHeatmapView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showPhotoBatchImport) {
                PhotoBatchImportSheet()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showDashboard) {
                StatisticsView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showScannerSheet) {
                BluetoothScannerView(isTeardownUnsafe: $isBluetoothSyncTeardownUnsafe)
                    .standardSheetPresentation()
                    .interactiveDismissDisabled(isBluetoothSyncTeardownUnsafe)
            }
            // Widget deep-link hooks (bluedive://add/manual | bluedive://add/bluetooth)
            .onReceive(NotificationCenter.default.publisher(for: .addDiveManual)) { _ in
                addManualDive()
            }
            .onReceive(NotificationCenter.default.publisher(for: .addDiveBluetooth)) { _ in
                showScannerSheet = true
            }
            .sheet(item: $mergeRequest) { request in
                MergeDivesSheet(dives: store.cachedFilteredDives, initialDive: request.dive) { diveA, diveB in
                    mergeDives(diveA, with: diveB)
                }
                .standardSheetPresentation()
            }
            .sheet(item: $bulkEditRequest) { request in
                BulkEditDivesSheet(initialDiveID: request.dive?.id)
                    .standardSheetPresentation()
            }
            .sheet(item: $diveToMove) { dive in
                MoveDiverSheet(dive: dive)
                    .standardSheetPresentation()
            }
            .sheet(item: $diveForOptions, onDismiss: {
                if let pending = pendingDiveOption {
                    pendingDiveOption = nil
                    performDiveOption(pending.option, on: pending.dive)
                }
            }) { dive in
                DiveOptionsSheet(dive: dive) { option in
                    pendingDiveOption = (option, dive)
                }
                .standardSheetPresentation(halfHeight: true)
            }
            .sheet(item: $diveEditor) { target in
                target.editor
                    .standardSheetPresentation()
            }
            #if os(iOS)
            .fileExporter(
                isPresented: $showFileExporter,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFileName
            ) { _ in
                exportDocument = nil
            }
            #endif
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.xml, .uddf, .ssrf, .garminFIT, .blueDiveXML],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result: result)
            }
            // Drive the sheet with the optional PendingImport so SwiftUI
            // constructs the sheet body only after all data is available.
            .sheet(item: $pendingImport) { pending in
                ImportFormatPickerView(
                    options: $importFormatOptions,
                    fileData: pending.data,
                    fileType: pending.fileType,
                    fileName: pending.url.lastPathComponent
                ) {
                    let url = pending.url
                    let data = pending.data
                    let type = pending.fileType
                    // Settings → File Import's Last Used: the choice made when Import is tapped
                    // with the switch shown (not when this sheet is cancelled; still recorded if
                    // the import then stops at the duplicates sheet or the file fails to parse).
                    if type.offersContinueNumbering {
                        UserPreferences.shared.continueNumberingLastChoice = importFormatOptions.continueNumbering
                    }
                    importProgressFileName = pending.url.lastPathComponent
                    pendingImport = nil
                    importDiveFile(from: url, preloadedData: data, formats: importFormatOptions, fileType: type)
                } onCancel: {
                    pendingImport = nil
                    importProgressFileName = ""
                }
                .standardSheetPresentation()
            }
            .sheet(item: $pendingDuplicateImport) { pending in
                DuplicateImportSheet(
                    totalCount: pending.parsedDives.count,
                    duplicates: pending.duplicates,
                    parsedDives: pending.parsedDives,
                    fileName: pending.fileName,
                    onSkipDuplicates: {
                        let duplicateIndices = Set(pending.duplicates.map(\.parsedIndex))
                        let indices = pending.parsedDives.indices.filter { !duplicateIndices.contains($0) }
                        let parsed = pending.parsedDives
                        let fileName = pending.fileName
                        let createsSpecies = pending.createsSpecies
                        let continuesNumbering = pending.continuesNumbering
                        pendingDuplicateImport = nil
                        commitParsedDives(parsed, indices: indices, fileName: fileName, createsSpecies: createsSpecies, continuesNumbering: continuesNumbering)
                    },
                    onImportAll: {
                        let parsed = pending.parsedDives
                        let indices = Array(pending.parsedDives.indices)
                        let fileName = pending.fileName
                        let createsSpecies = pending.createsSpecies
                        let continuesNumbering = pending.continuesNumbering
                        pendingDuplicateImport = nil
                        commitParsedDives(parsed, indices: indices, fileName: fileName, createsSpecies: createsSpecies, continuesNumbering: continuesNumbering)
                    },
                    onCancel: {
                        pendingDuplicateImport = nil
                    }
                )
                .standardSheetPresentation()
            }
            .alert("Import error", isPresented: $showErrorAlert, presenting: importError) { _ in
                Button("OK", role: .cancel) { }
            } message: { error in
                Text(error.localizedDescription)
            }
            .fingerprintImportFlow($pendingFingerprintImport)
            .alert("Delete dive?", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) { diveToDelete = nil }
                Button("Delete", role: .destructive) {
                    if let offsets = diveToDelete { confirmDeleteItems(offsets: offsets) }
                    diveToDelete = nil
                }
            } message: {
                Text("This action is irreversible. Its marine life sightings and photos will also be deleted. Your equipment is kept.")
            }
            .sheet(isPresented: $showManualDiveDatePicker) {
                NavigationStack {
                    Form {
                        DatePicker("Date & Time", selection: $manualDiveDate)
                            #if os(macOS)
                            // macOS renders .graphical as a small fixed-size calendar plus an
                            // analogue clock; the compact field opens a calendar popover instead.
                            .datePickerStyle(.compact)
                            #else
                            .datePickerStyle(.graphical)
                            #endif
                        AutocompleteMenuTextField(label: "Diver (optional)", text: $manualDiveDiverName, icon: "person.fill", color: .cyan, suggestions: store.cachedUniqueDivers)
                            .autocorrectionDisabled()
                    }
                    .groupedFormStyleOnMac()
                    .keepsSuggestionsAboveKeyboard()
                    .navigationTitle("New Dive Date")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showManualDiveDatePicker = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add") {
                                showManualDiveDatePicker = false
                                createManualDive(date: manualDiveDate, diverName: manualDiveDiverName)
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
                .standardSheetPresentation()
            }
            .alert("Delete dive?", isPresented: $showDeleteSingleConfirmation, presenting: diveToDeleteDirectly) { dive in
                Button("Cancel", role: .cancel) { diveToDeleteDirectly = nil }
                Button("Delete", role: .destructive) {
                    confirmDeleteSingleDive(dive)
                    diveToDeleteDirectly = nil
                }
            } message: { dive in
                Text("\"\(dive.siteName)\" will be permanently deleted, with its marine life sightings and photos. Your equipment is kept.")
            }
            .navigationDestination(item: $openedDiveTarget) { target in
                diveDetailDestination(target)
            }
        }

        .overlay {
            if isImporting {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 16) {
                        if importProgressTotal > 0 {
                            ProgressView(value: Double(importProgressCurrent), total: Double(importProgressTotal))
                                .progressViewStyle(.linear)
                                .frame(width: 220)
                            Text(String(format: NSLocalizedString("%@ of %@ dives imported", bundle: .forAppLanguage(), comment: "Progress label during dive import showing current and total count"), Double(importProgressCurrent).localizedString(decimals: 0), Double(importProgressTotal).localizedString(decimals: 0)))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .monospacedDigit()
                                .transaction { $0.animation = nil }
                        } else {
                            ProgressView().scaleEffect(1.5)
                            Text("Importing...")
                                .font(.headline)
                                .foregroundStyle(.primary)
                        }
                        if !importProgressFileName.isEmpty {
                            Text(verbatim: importProgressFileName)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .padding(32)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: isImporting)
        .animation(.linear(duration: 0.15), value: importProgressCurrent)
        .exportProgressOverlay(isPresented: isExporting, current: exportProgressCurrent, total: exportProgressTotal)
        .onAppear {
            // DiveStore's caches are built and kept current by DiveDataFeeder (MainTabView).
            // Cold-launch: onOpenURL may fire before this view mounts, so check
            // for a pending file URL that was stashed in the coordinator at launch.
            if let url = importCoordinator.pendingURL {
                importCoordinator.pendingURL = nil
                handleExternalFileURL(url)
            }
        }
        // Dive membership (DiveDataFeeder) and gear/certification/insurance diver names
        // (DiverSourcesFeeder) reach DiveStore through feeders attached in MainTabView, mounted
        // whatever tab is shown, not here. Widget data is rewritten by DiveStore itself when its
        // fingerprint changes (see scheduleAggregation).
        .diverFilterReset(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver)
        .onChange(of: store.cachedUniqueDivers) { _, newDivers in
            collapsedDiverSections.formIntersection(newDivers)
        }
        // Clear the profile preview's selection once its dive is no longer listed (diver
        // filter, search or filter sheet), so the preview never shows a dive the list hides.
        .onChange(of: store.cachedFilteredSummaries) { _, summaries in
            if let selectedID = listSelection.diveID,
               !summaries.contains(where: { $0.id == selectedID }) {
                listSelection.diveID = nil
            }
        }
        // The highlight (and on iPad what a tap does) follows whether the preview is shown (an
        // iPad window narrowed, or the setting); the selection itself is kept, so the preview
        // shows it again when the window widens (iPadOS also switches size class briefly while
        // taking app-switcher snapshots).
        .onChange(of: showsProfilePreview, initial: true) { _, shows in
            listSelection.isPreviewShown = shows
        }
        // Turning the preview off drops the selection: rows then open on the first tap.
        .onChange(of: prefs.showDiveListProfilePreview) { _, isOn in
            if !isOn { listSelection.diveID = nil }
        }
        .background(filterObservers)
        // Warm-launch: handle file URLs that arrive while the app is already running. Re-read
        // the shared coordinator rather than the value handed to this closure: every Dives list
        // (each Mac window, or two during a Main Tabs fade) is told of the same change, and only
        // the first one, which clears it, imports the file.
        .onChange(of: importCoordinator.pendingURL) { _, _ in
            guard let url = importCoordinator.pendingURL else { return }
            importCoordinator.pendingURL = nil
            handleExternalFileURL(url)
        }
    }

    /// Lists the fields the search matches; notes only when Settings → Dive Profile → Search
    /// dive notes is on.
    private var searchPrompt: Text {
        if prefs.searchDiveNotes {
            Text("Site, location, buddy, country, type, tag, dive #, notes…", comment: "Dive list search field prompt when dive notes are searched too.")
        } else {
            Text("Site, location, buddy, country, type, tag, dive #…")
        }
    }

    // Extracted into a separate property to avoid Swift type-checker timeouts
    // caused by excessively long modifier chains in body.
    @ViewBuilder
    private var filterObserversA: some View {
        Color.clear
            .onChange(of: store.searchText) { _, _ in
                store.scheduleSearchRebuild(dives: dives, selectedDiver: selectedDiver)
            }
            .onChange(of: selectedDiver)              { oldDiver, newDiver in
                store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver)
                // An untouched New Dive Date diver follows the filter: the filter can be cleared
                // as stale after the sheet opened (Add Dive shortcut at a cold launch, before the
                // diver list is loaded), or changed in another window.
                if showManualDiveDatePicker && manualDiveDiverName == oldDiver {
                    manualDiveDiverName = newDiver
                }
            }
            .onChange(of: store.filterDateRange)      { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterGasType)        { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterGasTypeNegate)  { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterMinDepth)       { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterMaxDepth)       { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterMinRating)      { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
    }

    @ViewBuilder
    private var filterObserversB: some View {
        Color.clear
            .onChange(of: store.filterCountry)        { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterCountryNegate)  { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterDiveType)       { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterDiveTypeNegate) { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterTag)            { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterTagNegate)      { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterBuddy)          { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterBuddyNegate)    { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterMarineLife)     { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.filterMarineLifeMode) { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
            .onChange(of: store.sortOrder)            { _, _ in store.rebuildFilteredDives(dives: dives, selectedDiver: selectedDiver) }
    }

    @ViewBuilder
    private var modelObservers: some View {
        Color.clear
            .onChange(of: store.showFilterSheet) { _, isShowing in
                if isShowing { store.rebuildFilterOptions() }
            }
    }

    @ViewBuilder
    private var filterObservers: some View {
        filterObserversA
        filterObserversB
        modelObservers
    }

    // MARK: - View Components
    
    @ViewBuilder
    private var contentSection: some View {
        if !store.dives.isEmpty {
            diveList
                .transition(.opacity)
        } else if !isImporting && store.hasCacheBuilt {
            // Only once DiveDataFeeder has built the caches: before, an empty list does not
            // mean an empty logbook (no "Ready?" flash at launch).
            emptyStateView
                .transition(.opacity)
        }
    }
    
    @State private var emptyStateAppeared = false

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()
            
            Image(systemName: "water.waves")
                .font(.system(size: 80))
                .foregroundStyle(.blue.opacity(0.5))
                .scaleEffect(emptyStateAppeared ? 1.0 : 0.5)
                .opacity(emptyStateAppeared ? 1.0 : 0.0)
            
            Text("Ready?")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(.primary)
                .opacity(emptyStateAppeared ? 1.0 : 0.0)
                .offset(y: emptyStateAppeared ? 0 : 10)
            
            Text("Waiting for importing data...")
                .foregroundStyle(.gray)
                .opacity(emptyStateAppeared ? 1.0 : 0.0)
                .offset(y: emptyStateAppeared ? 0 : 10)
            
            Spacer()
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.5)) {
                emptyStateAppeared = true
            }
        }
    }
    
    private struct DiveNavTarget: Hashable {
        let summaryID: UUID
        let isGrouped: Bool
    }

    /// True when the diver filter is the only active constraint on the dive list —
    /// no search text, no filter-sheet criterion. The generic search/filter empty state
    /// below has no affordance for selectedDiver (a separate AppStorage value
    /// store.activeFilterCount doesn't count), so this case gets its own escape hatch instead.
    private var diverFilterIsSoleCause: Bool {
        !selectedDiver.isEmpty && store.appliedSearchText.isEmpty && store.activeFilterCount == 0
    }

    private var noDivesForDiverView: some View {
        NoEntriesForDiverView(
            title: DiverFilter.noDivesTitle(for: selectedDiver),
            description: DiverFilter.noDivesDescription(for: selectedDiver)
        ) {
            Button {
                selectedDiver = ""
            } label: {
                Label("Show All Divers", systemImage: "person.2")
            }
            .borderlessButton()
        }
    }

    private var noResultsView: some View {
        // No results for search / filters
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("No dives found")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
            Text("Try other keywords or modify the filters.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if store.activeFilterCount > 0 {
                Button {
                    store.resetFilters()
                    selectedDiver = ""
                } label: {
                    Group {
                        if !selectedDiver.isEmpty {
                            Label("Clear filters and diver", systemImage: "xmark.circle.fill")
                        } else {
                            Label("Clear filters", systemImage: "xmark.circle.fill")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.cyan)
                }
                .transition(.scale.combined(with: .opacity))
                .borderlessButton()
            }
            Spacer()
        }
    }

    private var diveList: some View {
        let displayedSummaries = store.cachedFilteredSummaries
        return Group {
            if displayedSummaries.isEmpty && store.hasCacheBuilt {
                if diverFilterIsSoleCause {
                    noDivesForDiverView
                        .transition(.opacity)
                } else {
                    noResultsView
                        .transition(.opacity)
                }
            } else {
                let showGrouped = store.cachedShowGrouped
                if showGrouped {
                    let grouped = store.cachedGroupedSummaries
                    diveListContainer {
                        ForEach(grouped, id: \.key) { group in
                            let diver = group.key
                            let sectionSummaries = group.value
                            Section(isExpanded: Binding(
                                get: { !collapsedDiverSections.contains(diver) },
                                set: { isExpanded in
                                    if isExpanded {
                                        collapsedDiverSections.remove(diver)
                                    } else {
                                        collapsedDiverSections.insert(diver)
                                    }
                                }
                            )) {
                                diveRows(sectionSummaries) { offsets in
                                    if let index = offsets.first {
                                        let summary = sectionSummaries[index]
                                        if let dive = store.diveByID[summary.id] {
                                            diveToDeleteDirectly = dive
                                            showDeleteSingleConfirmation = true
                                        }
                                    }
                                }
                            } header: {
                                Text(verbatim: diver.isEmpty
                                     ? NSLocalizedString("Unknown Diver", bundle: Bundle.forAppLanguage(), comment: "Section header in the dive list for dives with no diver name assigned")
                                     : diver)
                                    .font(.headline)
                                    .foregroundStyle(.cyan)
                                    .textCase(nil)
                            }
                        }
                    }
                    // .sidebar is required for Section(isExpanded:) collapse/expand to function
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .refreshable {
                        await forceiCloudSync()
                    }
                    .contentMargins(.top, 0, for: .scrollContent)
                    #if os(macOS)
                    // The rows are cards inset from the window's edges (see `MacListCard`).
                    .macCardListMargins()
                    // Column labels pinned above the list, once for all diver sections.
                    .pinnedColumnHeader(diveListLayout) { DiveListColumnHeader() }
                    .environment(diveListLayout)
                    #else
                    // iPad in a wide window: the same column labels over the one-line rows.
                    .pinnedColumnHeaderOnIPad(diveListLayout, isShown: wideWindow.isActive) { DiveListColumnHeader() }
                    #endif
                } else {
                    diveListContainer {
                        #if os(macOS)
                        diveRows(displayedSummaries, onDelete: deleteItems)
                        #else
                        // One section in the .sidebar style: the rows are the same rounded card,
                        // inset from the edges, as in the list grouped by diver.
                        Section {
                            diveRows(displayedSummaries, onDelete: deleteItems)
                        }
                        #endif
                    }
                    .scrollContentBackground(.hidden)
                    .refreshable {
                        await forceiCloudSync()
                    }
                    #if os(macOS)
                    .listStyle(.plain)
                    #else
                    .listStyle(.sidebar)
                    #endif
                    .contentMargins(.top, 0, for: .scrollContent)
                    #if os(macOS)
                    // The rows are cards inset from the window's edges (see `MacListCard`).
                    .macCardListMargins()
                    // Column labels pinned above the list, so they stay visible while it scrolls.
                    .pinnedColumnHeader(diveListLayout) { DiveListColumnHeader() }
                    .environment(diveListLayout)
                    #else
                    // iPad in a wide window: the same column labels over the one-line rows.
                    .pinnedColumnHeaderOnIPad(diveListLayout, isShown: wideWindow.isActive) { DiveListColumnHeader() }
                    #endif
                }
            }
        }
    }

    // MARK: - Toolbar

    // Sort order is a persisted, durable preference (unlike filters, which are
    // scoped to a single browsing session) — see DiveStore.sortOrder. The filter
    // toolbar button doubles as the entry point to both filters and sort, so it
    // must visually flag a non-default sort even when no filter is active, or a
    // persisted custom sort looks indistinguishable from the default on every launch.
    private var filterToolbarIsActive: Bool {
        store.activeFilterCount > 0 || store.sortOrder != .dateDesc
    }

    private var filterToolbarAccessibilityLabel: Text {
        if store.activeFilterCount > 0 {
            return Text(verbatim: String(format: NSLocalizedString("%d active filters", bundle: .forAppLanguage(), comment: "Accessibility label for the filter button showing the number of active filters"), store.activeFilterCount))
        } else if store.sortOrder != .dateDesc {
            return Text(verbatim: NSLocalizedString("Custom sort applied", bundle: .forAppLanguage(), value: "Custom sort applied", comment: "Accessibility label for the filter button when no filters are active but the sort order differs from the default"))
        } else {
            return Text(verbatim: NSLocalizedString("Filter dives", bundle: .forAppLanguage(), comment: "Accessibility label for the filter button when no filters are active"))
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        MainWindowToolbar(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver) {
            if showCalculatorsMenu {
                calculatorsMenu
            }
        } trailing: {
            // + menu (Add/Import/Bluetooth), Filter and the More menu.
            addDiveMenu
            filterButton
            moreMenu
        }
    }

    // Main-window toolbar controls, laid out for each platform by `MainWindowToolbar` above.

    private var addDiveMenu: some View {
        Menu {
            Button(action: addManualDive) {
                Label("Add a dive (Manual)", systemImage: "plus.circle")
            }
            Button(action: { showScannerSheet = true }) {
                Label("Add a dive (Bluetooth)", systemImage: "antenna.radiowaves.left.and.right")
            }
            Button(action: { showFileImporter = true }) {
                Label("Import", systemImage: "doc.badge.plus")
            }
            if !store.dives.isEmpty {
                Divider()
                Button(action: { showPhotoBatchImport = true }) {
                    Label("Import Photos", systemImage: "photo.badge.plus")
                }
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("Add Dive"))
    }

    private var filterButton: some View {
        Button(action: { store.showFilterSheet = true }) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .foregroundStyle(filterToolbarIsActive ? .orange : .cyan)
                if store.activeFilterCount > 0 {
                    Text("\(store.activeFilterCount)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(3)
                        .background(Color.orange, in: Circle())
                        .offset(x: 6, y: -6)
                }
            }
        }
        .accessibilityLabel(filterToolbarAccessibilityLabel)
    }

    private var moreMenu: some View {
        Menu {
            Button(action: { showProfile = true }) {
                Label("Profile", systemImage: "person.circle.fill")
            }
            Divider()
            Button(action: { showDashboard = true }) {
                Label("Stats", systemImage: "chart.bar.fill")
            }
            Button(action: { showDiveTrips = true }) {
                Label("My Trips", systemImage: "map.fill")
            }
            Button(action: { showCalendarHeatmap = true }) {
                Label("Calendar", systemImage: "calendar")
            }
            if !store.dives.isEmpty {
                Divider()
                Button(action: exportAllDivesToXML) {
                    Label("Export All Dives to XML", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Button(action: exportAllDivesToUDDF) {
                    Label("Export All Dives to UDDF", systemImage: "water.waves")
                }
            }
            if store.dives.count >= 2 {
                Divider()
                Button(action: { mergeRequest = DiveSheetRequest(dive: nil) }) {
                    Label("Merge Dives", systemImage: "arrow.triangle.merge")
                }
                Button(action: { bulkEditRequest = DiveSheetRequest(dive: nil) }) {
                    Label("Edit Multiple Dives", systemImage: "square.and.pencil")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("More"))
    }

    // Tools menu extracted to a property to avoid
    // @State capture issues in toolbar closures on macOS.
    private var calculatorsMenu: some View {
        Menu {
            Button(action: { showMinimumGasPlanning = true }) {
                Label("Minimum Gas", systemImage: "wrench.and.screwdriver.fill")
            }
            Button(action: { showGasDensityCalculator = true }) {
                Label("Gas Density", systemImage: "atom")
            }
            Button(action: { showBestMixCalculator = true }) {
                Label("Best Mix", systemImage: "bubbles.and.sparkles")
            }
        } label: {
            Image(systemName: "wrench.and.screwdriver.fill")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("Calculators"))
    }

    // MARK: - Actions

    private func forceiCloudSync() async {
        guard !isSyncing else { return }
        withAnimation { isSyncing = true }

        do {
            try modelContext.save()
        } catch {
            BlueDiveApp.logger.error("❌ iCloud sync save failed: \(error.localizedDescription)")
        }
        NSUbiquitousKeyValueStore.default.synchronize()

        try? await Task.sleep(for: .seconds(1.5))
        withAnimation { isSyncing = false }
    }
    
    private func deleteItems(offsets: IndexSet) {
        diveToDelete = offsets
        showDeleteConfirmation = true
    }
    
    private func confirmDeleteItems(offsets: IndexSet) {
        // Use store.cachedFilteredDives — IndexSet is relative to the displayed list, not the raw query.
        let displayed = store.cachedFilteredDives
        // Capture affected diver names before deletion so we can re-sequence
        // the remaining dives in each group afterward.
        let affectedDivers = Set(
            offsets
                .filter { $0 < displayed.count }
                .map { displayed[$0].diverName }
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        )
        // Drop the preview's selection before its dive is deleted: the store's dive map is only
        // rebuilt on the next @Query delivery, and reading a deleted Dive in between crashes.
        if let selectedID = listSelection.diveID,
           offsets.contains(where: { $0 < displayed.count && displayed[$0].id == selectedID }) {
            listSelection.diveID = nil
        }
        withAnimation {
            for index in offsets where index < displayed.count {
                modelContext.delete(displayed[index])
            }
            try? modelContext.save()
        }
        // Deletion triggers @Query re-delivery, which rebuilds cachedSummaries.
        // Re-sequencing runs on a background context so it doesn't block the UI;
        // commitSurfaceIntervals/commitDiveNumbers patch the caches on the MainActor
        // after the background work completes.
        if autoSequenceEnabled {
            for diver in affectedDivers {
                store.recalcSequencesInBackground(
                    container: modelContext.container,
                    newDiverName: diver,
                    originalDiverName: diver
                )
            }
        }
    }

    private func confirmDeleteSingleDive(_ dive: Dive) {
        // Capture the diver name before deletion so the remaining dives in that
        // group can be re-sequenced afterward.
        let affectedDiver = dive.diverName
        // Drop the preview's selection before its dive is deleted (see confirmDeleteItems).
        if listSelection.diveID == dive.id {
            listSelection.diveID = nil
        }
        withAnimation {
            modelContext.delete(dive)
            try? modelContext.save()
        }
        if !affectedDiver.trimmingCharacters(in: .whitespaces).isEmpty && autoSequenceEnabled {
            store.recalcSequencesInBackground(
                container: modelContext.container,
                newDiverName: affectedDiver,
                originalDiverName: affectedDiver
            )
        }
    }

    private func addManualDive() {
        manualDiveDate = .now
        // The diver filter's diver (empty for All Divers): the dive is numbered after that
        // diver's dives and stays in the filtered list.
        manualDiveDiverName = selectedDiver
        showManualDiveDatePicker = true
    }

    private func createManualDive(date: Date, diverName: String) {
        let diverName = diverName.trimmingCharacters(in: .whitespaces)
        let targetDiverName = diverName
        var diverDescriptor = FetchDescriptor<Dive>(
            predicate: #Predicate<Dive> { dive in
                dive.diveNumber != nil && dive.diverName == targetDiverName
            },
            sortBy: [SortDescriptor(\Dive.diveNumber, order: .reverse)]
        )
        diverDescriptor.fetchLimit = 1
        let nextNumber = ((try? modelContext.fetch(diverDescriptor).first?.diveNumber) ?? 0) + 1

        // Find the most recent dive for the same diver that ended before the selected date
        let surfaceInterval: String = {
            let previous = dives.first(where: { $0.timestamp < date && $0.diverName == diverName })
            guard let prev = previous else { return "0h 00m" }
            // Previous dive's end: its computer/file time, else its minutes.
            let prevDurationSeconds = TimeInterval(prev.consistentDurationSeconds ?? prev.duration * 60)
            let prevEnd = prev.timestamp.addingTimeInterval(prevDurationSeconds)
            let gap = date.timeIntervalSince(prevEnd)
            guard gap > 0 else { return "0h 00m" }
            let totalMinutes = Int(gap / 60)
            let days = totalMinutes / (24 * 60)
            let hours = (totalMinutes % (24 * 60)) / 60
            let minutes = totalMinutes % 60
            if days > 0 {
                return String(format: "%dd %dh %02dm", days, hours, minutes)
            }
            return String(format: "%dh %02dm", hours, minutes)
        }()

        let prefs = UserPreferences.shared
        let tempFormat: String = {
            switch prefs.temperatureUnit {
            case .celsius:    return "°c"
            case .fahrenheit: return "°f"
            case .kelvin:     return "°k"
            }
        }()
        let weightFormat: String = {
            switch prefs.weightUnit {
            case .kilograms: return "kg"
            case .pounds:    return "lb"
            }
        }()

        let dive = Dive(
            diveNumber: nextNumber,
            timestamp: date,
            location: "",
            siteName: "",
            computerName: "",
            surfaceInterval: surfaceInterval,
            diverName: diverName,
            maxDepth: 0,
            averageDepth: 0,
            duration: 0,
            importDistanceUnit: prefs.depthUnit.rawValue,
            importTemperatureUnit: tempFormat,
            importPressureUnit: prefs.pressureUnit.rawValue,
            importVolumeUnit: prefs.volumeUnit.rawValue,
            importWeightUnit: weightFormat,
            sourceImport: "Manual",
            // The start time was picked in this device's zone.
            importUTCOffsetSeconds: BlueDiveGlobalData.deviceImportOffset(for: date).seconds,
            importTimeZoneIdentifier: BlueDiveGlobalData.deviceImportOffset(for: date).identifier
        )
        withAnimation {
            modelContext.insert(dive)
            try? modelContext.save()
        }
        if autoSequenceEnabled {
            store.recalcSequencesInBackground(
                container: modelContext.container,
                newDiverName: diverName,
                originalDiverName: diverName
            )
        }
    }
}

// MARK: - Dive Selection & Profile Preview (macOS, iPad)

/// Selected dive of the main dive list.
@MainActor @Observable
final class DiveListSelection {
    var diveID: UUID?
    /// Whether the profile preview is shown (set by the list). Only then is the selected row
    /// highlighted; on iPad it also decides what a tap does (select, or open at once), which
    /// rows show the "›" and the VoiceOver selected trait and hints.
    var isPreviewShown = true
}

/// The profile preview above the dive list, with a divider below it that the user drags (or
/// adjusts with VoiceOver) to share the tab's height between the chart and the list; the share
/// is remembered between launches. While dragging, only a line follows the mouse: the chart is
/// redrawn at the new height as soon as the mouse stops and when it is released, as redrawing a
/// long profile on every mouse move lags.
private struct ResizableProfilePreview: View {
    let selection: DiveListSelection
    /// Share of the tab's height the preview takes.
    @AppStorage("diveListPreviewFraction") private var fraction: Double = 0.4
    /// The tab's height (the preview's container), measured for the drag.
    @State private var containerHeight: CGFloat = 0
    /// Where the line is while the divider is dragged (nil when it is not).
    @State private var dragFraction: Double?
    /// The share the pane shows during a drag, set when the mouse pauses; `fraction` is saved
    /// when the drag ends, so UserDefaults is written once per drag.
    @State private var appliedFraction: Double?
    /// The share when the drag began, so the line follows the mouse from a fixed reference.
    @State private var dragStartFraction: Double?
    /// Applies the line's position once the mouse has paused (restarted on every move).
    @State private var pauseTask: Task<Void, Never>?
    /// The height the shown chart needs: its chips and legend (which wrap onto more lines in a
    /// narrower window, and are stacked on iPad) around its smallest plot, plus the panel's
    /// padding; 0 while no chart is shown. Measured by the panel.
    @State private var chartMinimumHeight: CGFloat = 0

    private static let fractionRange = 0.25...0.85
    /// The pane's lowest height while no chart is measured yet (no dive selected): about the
    /// smallest plot with a row of chips and a one-line legend. Once a chart is shown, the
    /// pane never gets lower than that chart needs (`chartMinimumHeight`).
    private static let minPaneHeight: CGFloat = 260
    /// Height left for the dive list (a few rows), whatever the share.
    private static let minListHeight: CGFloat = 150
    private static let dividerHeight: CGFloat = 14
    /// How long the mouse must stay still during a drag before the chart is redrawn at the line:
    /// about 6 frames, short enough to feel immediate, long enough not to mistake the gap
    /// between mouse events during a slow drag for a pause.
    private static let pauseDelay: Duration = .milliseconds(100)
    /// Share VoiceOver's increment and decrement change.
    private static let accessibilityStep = 0.05

    /// The share the pane is drawn at.
    private var paneFraction: Double { appliedFraction ?? fraction }

    /// The preview's height for `share` of a tab `total` points high, kept between the chart's
    /// minimum and what leaves the list its minimum.
    private func paneHeight(in total: CGFloat, share: Double) -> CGFloat {
        // The chart's own need comes first: the legend stays visible, the list gives way.
        let minimum = max(Self.minPaneHeight, chartMinimumHeight)
        let maximum = max(total - Self.minListHeight - Self.dividerHeight, minimum)
        return min(max(total * share, minimum), maximum)
    }

    private func clamped(_ value: Double) -> Double {
        min(max(value, Self.fractionRange.lowerBound), Self.fractionRange.upperBound)
    }

    var body: some View {
        VStack(spacing: 0) {
            DiveProfilePreviewPanel(selection: selection) { chartMinimumHeight = $0 }
                .containerRelativeFrame(.vertical) { height, _ in
                    paneHeight(in: height, share: paneFraction)
                }
                // Safety net while a new chart is being measured: cut at the divider rather than
                // drawn over it.
                .clipped()
            divider
        }
        // The line during a drag, drawn over the preview or the list where the divider will go.
        .overlay(alignment: .top) {
            if let dragFraction, containerHeight > 0 {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
                    .offset(y: paneHeight(in: containerHeight, share: dragFraction) + Self.dividerHeight / 2 - 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        // Measures the tab's height (the same container the pane is sized from), for the drag.
        .background {
            Color.clear
                .containerRelativeFrame(.vertical) { height, _ in height }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
                .accessibilityHidden(true)
        }
        .onDisappear { pauseTask?.cancel() }
    }

    /// The drag handle between the preview and the list.
    private var divider: some View {
        ZStack {
            Rectangle()
                .fill(.bar)
            Capsule()
                .fill(.secondary)
                .frame(width: 36, height: 4)
        }
        .frame(height: Self.dividerHeight)
        #if os(macOS)
        .contentShape(Rectangle())
        .pointerStyle(.rowResize)
        #else
        // A finger needs a taller target than the 14 pt strip: about 44 pt, all of it above the
        // strip (over the chart's bottom padding and the bottom of the chart, which has no touch
        // actions), so a scroll starting on the list still scrolls it.
        .contentShape(ExtendedUpwardShape(extra: 30))
        #endif
        .gesture(
            // Global coordinates: a translation measured in the divider's own coordinates would
            // change under the mouse when the pane is resized at a pause.
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    guard containerHeight > 0 else { return }
                    let start = dragStartFraction ?? paneFraction
                    dragStartFraction = start
                    let share = clamped(start + value.translation.height / containerHeight)
                    dragFraction = share
                    // Redraw the chart at the line once the mouse pauses.
                    pauseTask?.cancel()
                    pauseTask = Task { @MainActor in
                        try? await Task.sleep(for: Self.pauseDelay)
                        guard !Task.isCancelled else { return }
                        appliedFraction = share
                    }
                }
                .onEnded { _ in
                    pauseTask?.cancel()
                    if let dragFraction { fraction = dragFraction }
                    dragFraction = nil
                    appliedFraction = nil
                    dragStartFraction = nil
                }
        )
        // VoiceOver: one adjustable element, its value the preview's share of the tab.
        .accessibilityElement()
        .accessibilityLabel(Text("Preview Height"))
        .accessibilityValue(Text(verbatim: (fraction * 100).localizedString(decimals: 0) + " %"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: fraction = clamped(fraction + Self.accessibilityStep)
            case .decrement: fraction = clamped(fraction - Self.accessibilityStep)
            @unknown default: break
            }
        }
    }
}

/// Profile chart of the selected dive, shown above the main dive list. Empty until a dive
/// is selected.
private struct DiveProfilePreviewPanel: View {
    let selection: DiveListSelection
    /// Told the height the shown chart needs (0 when none is shown), so the pane above the
    /// list never hides its chips or legend.
    let onMinimumHeightChange: (CGFloat) -> Void
    @Environment(DiveStore.self) private var store
    /// The chart's whole height and its plot's height, measured: what is left is its chips and
    /// legend, whose height depends on the dive's lines and the window's width.
    @State private var chartHeight: CGFloat = 0
    @State private var plotHeight: CGFloat = 0

    /// The panel's vertical padding (top and bottom).
    private static let verticalPadding: CGFloat = 10

    /// The height the shown chart needs at its smallest plot, or 0 while none is measured.
    private var minimumHeight: CGFloat {
        guard chartHeight > 0, plotHeight > 0 else { return 0 }
        return (chartHeight - plotHeight) + ChartHeightRule.listPreview.minHeight + 2 * Self.verticalPadding
    }

    var body: some View {
        Group {
            // A dive deleted on another device stays in the store's map until the next @Query
            // delivery; reading it would crash, so it shows as "no selection" until then.
            if let id = selection.diveID, let dive = store.diveByID[id],
               !dive.isDeleted, dive.modelContext != nil {
                if dive.profileSamples.isEmpty {
                    Text("No profile data available")
                        .foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                } else {
                    // Same chart as the dive detail view: chips, every line and the legend.
                    UnifiedDiveChartOptimized(dive: dive, chartHeightRule: .listPreview,
                                              onPlotHeightChange: { plotHeight = $0 })
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chartHeight = $0 }
                        // No chart, nothing to keep room for.
                        .onDisappear {
                            chartHeight = 0
                            plotHeight = 0
                        }
                }
            } else {
                Text("Select a dive to preview its profile")
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 16)
        .padding(.vertical, Self.verticalPadding)
        .onChange(of: minimumHeight, initial: true) { _, height in
            onMinimumHeightChange(height)
        }
    }
}

/// Adds the selected trait to the selected dive row for VoiceOver. A modifier reading the
/// selection itself, so only the rows (not the list body) update when it changes. On iPad, while
/// the preview is shown, it also tells what activating the row does: a first tap selects it
/// (the preview shows it), a second opens it. On macOS activating the row always opens it, so
/// no hint.
private struct DiveRowSelectionAccessibility: ViewModifier {
    let selection: DiveListSelection
    let summaryID: UUID

    func body(content: Content) -> some View {
        #if os(macOS)
        content.accessibilityAddTraits(selection.diveID == summaryID ? .isSelected : [])
        #else
        // One chain whatever the state, so selecting a row never rebuilds it (VoiceOver keeps
        // its focus on the row it just activated). While the preview is hidden, no selected
        // trait (the kept selection has no highlight) and no hint: a tap then opens the dive,
        // as on any link row.
        let isSelected = selection.diveID == summaryID
        content
            .accessibilityAddTraits(isSelected && selection.isPreviewShown ? .isSelected : [])
            .accessibilityHint(!selection.isPreviewShown ? Text(verbatim: "")
                               : isSelected ? Text("Opens the dive.")
                               : Text("Shows the dive's profile above the list."))
        #endif
    }
}

/// Light cyan fill behind the selected dive row (the one the profile preview shows), as Finder
/// marks a selection. A fill rather than an outline: macOS draws its own accent ring around a
/// right-clicked row, and an outline doubled it. Drawn in the row background so it spans the
/// whole row and the coloured chips stay readable; its own view so only the highlights redraw
/// when the selection changes.
private struct DiveRowSelectionHighlight: View {
    let selection: DiveListSelection
    let summaryID: UUID

    var body: some View {
        if selection.isPreviewShown && selection.diveID == summaryID {
            #if os(macOS)
            // Inset and radius match the ring macOS draws around a right-clicked row (measured
            // on screen: about 9 pt from the row's sides, 1 pt from its top and bottom, 8 pt
            // radius), so the ring sits exactly on the fill's edge.
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.cyan.opacity(0.22))
                .padding(.horizontal, 9)
                .padding(.vertical, 1)
            #else
            // The whole row's background: iPad clips it to the card's rounded corners itself.
            Rectangle()
                .fill(Color.cyan.opacity(0.22))
            #endif
        }
    }
}

#if os(iOS)
/// A rectangle extended `extra` points above the view's frame: the divider's touch target.
private struct ExtendedUpwardShape: Shape {
    let extra: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - extra, width: rect.width, height: rect.height + extra))
    }
}
#endif

/// A sheet that may open with a dive already chosen (Merge Dives, Edit Multiple Dives): the
/// dive is part of the presented item, so the sheet is always built with it.
struct DiveSheetRequest: Identifiable {
    let id = UUID()
    let dive: Dive?
}

/// A dive editor opened from the dive list (Options → Edit Dive): the same editors as the dive
/// page's Edit button on that tab.
struct DiveEditorTarget: Identifiable {
    let id = UUID()
    let dive: Dive
    /// One of `DiveOption.editableTabs`.
    let tab: DiveTab

    @ViewBuilder
    var editor: some View {
        switch tab {
        case .menu: EditMenuStatsView(dive: dive)
        case .siteDetails: EditSiteDetailsView(dive: dive)
        case .conditions: EditConditionsView(dive: dive)
        case .equipment: EditEquipmentView(dive: dive)
        case .notes: EditNotesView(dive: dive)
        default:
            // Not in `DiveOption.editableTabs`: a tab added there needs its editor here.
            let _ = assertionFailure("No dive-list editor for the \(tab) tab")
            EditMenuStatsView(dive: dive)
        }
    }
}
