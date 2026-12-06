import SwiftUI
import Charts
import SwiftData
import PhotosUI
import MapKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

// MARK: - Dive Tab Categories

enum DiveTab: String, CaseIterable, Identifiable {
    case menu        = "Overview"
    case siteDetails = "Site Details"
    case conditions  = "Conditions"
    case gaz         = "Gas"
    case decoOxygen  = "Deco & Oxygen"
    case equipment   = "Equipment"
    case photos      = "Photos"
    case marineLife  = "Marine Life"
    case notes       = "Notes"
    case samples     = "Samples"
    case xmlExport   = "XML Export"
    case uddfExport  = "UDDF Export"

    var id: String { rawValue }

    var localizedName: LocalizedStringKey {
        switch self {
        case .menu:        return "Overview"
        case .siteDetails: return "Site Details"
        case .conditions:  return "Conditions"
        case .gaz:         return "Gas"
        case .decoOxygen:  return "Deco & O₂"
        case .equipment:   return "Equipment"
        case .marineLife:  return "Marine Life"
        case .notes:       return "Notes"
        case .photos:      return "Photos"
        case .samples:     return "Samples"
        case .xmlExport:   return "XML Export"
        case .uddfExport:  return "UDDF Export"
        }
    }

    /// Tabs visible in the tab bar (export tabs hidden)
    static var visibleCases: [DiveTab] {
        allCases.filter { $0 != .xmlExport && $0 != .uddfExport }
    }

    var icon: String {
        switch self {
        case .menu:        return "chart.xyaxis.line"
        case .siteDetails: return "mappin.and.ellipse.circle"
        case .conditions:  return "cloud.sun"
        case .gaz:         return "bubbles.and.sparkles"
        case .decoOxygen:  return "lungs"
        case .equipment:   return "wrench.and.screwdriver"
        case .marineLife:  return "fish"
        case .notes:       return "note.text"
        case .photos:      return "photo.on.rectangle"
        case .samples:     return "waveform.path.ecg"
        case .xmlExport:   return "doc.text.magnifyingglass"
        case .uddfExport:  return "doc.badge.gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .menu:        return .cyan
        case .siteDetails: return .blue
        case .conditions:  return .yellow
        case .gaz:         return .green
        case .decoOxygen:  return .mint
        case .equipment:   return .purple
        case .marineLife:  return .orange
        case .notes:       return .brown
        case .photos:      return .pink
        case .samples:     return .teal
        case .xmlExport:   return .indigo
        case .uddfExport:  return .teal
        }
    }
}

// MARK: - DiveDetailView

struct DiveDetailView: View {
    @State var dive: Dive
    let sortedDives: [Dive]
    let isSlidePreview: Bool
    @Environment(\.modelContext) var modelContext
    @Environment(\.locale) var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(DiveStore.self) var store

    @State var showEditSheet = false
    /// The overview editor opened from the "Time zone missing" line (whatever tab is shown).
    @State private var showTimeZoneEditor = false
    /// Hides the Overview's "Notes have moved" banner for good once its X is tapped.
    @AppStorage("notesMovedBannerDismissed") var isNotesMovedBannerDismissed = false
    /// Hides the Overview's "Equipment has moved" banner for good once its X is tapped.
    @AppStorage("equipmentMovedBannerDismissed") var isEquipmentMovedBannerDismissed = false
    /// Hides the Gas tab's "Deco & O₂ have moved" banner for good once its X is tapped.
    @AppStorage("decoOxygenMovedBannerDismissed") var isDecoOxygenMovedBannerDismissed = false
    /// Whether the Deco & O₂ tab's "How These Are Calculated" notes are shown; closed again on each
    /// dive change.
    @State var showsExposureNotes = false
    /// Set with a tab change that must show the new tab from its top (the Overview's "has moved"
    /// banners sit at the bottom of a long page); the tab bar keeps the offset.
    @State var scrollsToTopOnTabChange = false
    @State var showAddFish = false
    @State var selectedPhotos: [PhotosPickerItem] = []
    @State var prefs = UserPreferences.shared
    @State var selectedTab: DiveTab = .menu
    /// Tab bar scroll state: whether tiles are hidden past each edge, and which tiles are
    /// fully on screen (the arrows scroll to the first hidden tile in their direction).
    @State private var tabBarHiddenLeading = false
    @State private var tabBarHiddenTrailing = false
    @State private var fullyVisibleTabs: Set<DiveTab> = []
    @State var selectedGearForDetail: Gear?
    /// Equipment tab categories the user collapsed, for the dive shown (reset for each dive).
    @State var collapsedGearSections: Set<String> = []
    @State var isEditingPhotos = false
    /// The photo (`DivePhotoEntry.id`) the Remove alert is about. An id, not a position: an
    /// import still running can add photos that sort ahead of it while the alert is open.
    @State var photoIDToDelete: String?
    @State var showDeletePhotoAlert = false
    @State var showPhotosPicker = false
    @State var showFileImporter = false
    @State var showFileImportError = false
    @State var photoImportResult: PhotoImporter.Result?
    /// A summary with problems (failed saves, unreadable files) waiting for the species review
    /// sheet to close: an alert cannot be shown while the sheet is presented.
    @State var pendingPhotoImportResult: PhotoImporter.Result?
    /// Dive whose photos are being imported (the import keeps running if the user moves to another dive).
    @State var importingPhotosDiveID: PersistentIdentifier?
    /// Another photo task holds the dive: the import waits for it.
    @State var photoImportWaiting = false
    /// Files the import could not decide on (they may already be in BlueDive), with the
    /// first pass's counts and the dive it imported into, waiting for the user's choices.
    @State var reimportQuestions: [PhotoImporter.ReimportQuestion] = []
    @State var reimportFirstPass: PhotoImporter.Result?
    @State var reimportDiveID: PersistentIdentifier?
    /// Held by a photo import's tasks, which may finish after this view is gone.
    @State var photoImportSession = PhotoImportSession()
    @State var showConvertLegacyPhotosAlert = false
    /// Species found in the IPTC text of photos just imported, waiting for confirmation.
    @State var speciesProposals: [SpeciesPhotoProposal] = []
    @State var isEditingMarineLife = false
    @State var fishToDelete: MarineSight?
    @State var showDeleteFishAlert = false
    @State var fishToEdit: MarineSight?
    /// Catalogue species opened from a sighting in the Marine Life grid, shown in a sheet.
    @State var shownSpecies: Species?
    @State var selectedPhotoForPreview: IdentifiablePhotoData?
    @State var selectedTankIndex: Int = 0
    @State var exposureMemo = OxygenExposureMemo()
    @State var exposureCache = OxygenExposureCache()
    @State var showTankToolsSheet = false
    @State var showRemoveTankConfirmation = false
    @State var showFullScreenSiteMap = false
    @State private var dragOffset: CGFloat = 0
    @State private var pendingDive: Dive? = nil
    // Side the incoming preview enters from when navigateTo starts with dragOffset still 0
    // (previous/next buttons, VoiceOver actions). A swipe never needs it: the preview only
    // appears once dragOffset is already non-zero, and its sign gives the side.
    @State private var pendingEntersFromTrailing: Bool = false
    @State var viewWidth: CGFloat = 400
    /// Wide-window layouts (macOS; iPad at regular width): see `WideWindowLayout`.
    var wideWindow = WideWindowLayout()

    /// Whether the detail cards use their two-column layouts (Dive Information, Site Details,
    /// Conditions, the tank and pressure cards side by side, the deco stops column): on macOS,
    /// whose window is never narrower than 900 pt; on iPad in a wide window
    /// (`WideWindowLayout`) when the dive page is at least as wide. Narrower, they keep the
    /// single iOS column, so long values never wrap in two cramped columns.
    var usesTwoColumnCards: Bool {
        #if os(macOS)
        true
        #else
        wideWindow.isActive && viewWidth >= Self.twoColumnCardsMinWidth
        #endif
    }

    /// Narrowest dive page that shows the two-column detail cards on iPad: the Mac window's
    /// minimum width.
    static let twoColumnCardsMinWidth: CGFloat = 900

    /// Height rule of the dive's profile charts (Overview and Samples tabs): on the same wide
    /// page as the two-column cards, the chart follows the window's height (`wideDetail`);
    /// otherwise it keeps the iOS height (`detail`, 300 pt).
    var detailChartHeightRule: ChartHeightRule {
        usesTwoColumnCards ? .wideDetail : .detail
    }
    @State private var scrollLocked: Bool = false
    @State private var unlockToken: UUID = UUID()
    @State private var isNavigating: Bool = false
    @State private var cachedDiveNumber: Int = 0
    @State private var cachedCurrentIndex: Int? = nil
    @State var profileSamplesLoaded = false
    /// When false, the Samples tab table shows only the first `samplesPreviewLimit` rows.
    @State var showAllSamples = false
    /// Natural widths of the Samples table header titles, measured in the current language.
    @State var sampleHeaderWidths: [SampleColumn: CGFloat] = [:]
    @Environment(\.layoutDirection) private var layoutDirection
    /// True when pushed inside a sheet on macOS (Statistics, Trips, Marine Life, Calendar).
    @Environment(\.isPushedInSheet) private var isPushedInSheet

    // Swipe navigation tuning
    private static let swipeCommitDuration: Double = 0.28
    private static let swipeSpringResponse: Double = 0.35
    private static let swipeSpringDamping: Double = 0.85
    private static let swipeEdgeThreshold: CGFloat = 20
    private static let swipeCommitDistanceRatio: CGFloat = 0.3     // Fraction of view width to trigger commit
    private static let swipeCommitPredictedRatio: CGFloat = 0.5    // Fraction for predicted-end commit
    private static let swipeRubberBandFactor: CGFloat = 0.15       // Resistance when no neighbour dive
    private static let swipeRejectionHapticThreshold: CGFloat = 8  // Minimum drag to play rejection haptic
    private static let swipeRejectionHapticIntensity: CGFloat = 0.35

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var hapticGenerator: UIImpactFeedbackGenerator = {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.prepare()
        return g
    }()
    #endif

    init(dive: Dive, sortedDives: [Dive] = [], isSlidePreview: Bool = false, initialTab: DiveTab = .menu, diveNumber: Int = 0) {
        self._dive = State(initialValue: dive)
        self.sortedDives = sortedDives
        self.isSlidePreview = isSlidePreview
        // A tab hidden in Settings → Dive Profile → Dive Detail Tabs (e.g. Marine Life opening
        // a dive on its sightings) opens on the Overview instead.
        self._selectedTab = State(initialValue: UserPreferences.shared.isDiveTabShown(initialTab) ? initialTab : .menu)
        self._cachedDiveNumber = State(initialValue: diveNumber)
    }

    // Export state
    #if os(iOS)
    @State var showFileExporter = false
    @State var exportDocument: ExportableFileDocument?
    @State var exportFileName: String = ""
    @State var exportContentType: UTType = .xml
    #endif

    // MARK: - Computed Properties

    private var previousDiveInList: Dive? {
        guard let idx = cachedCurrentIndex, idx > 0 else { return nil }
        return sortedDives[idx - 1]
    }

    private var nextDiveInList: Dive? {
        guard let idx = cachedCurrentIndex, idx + 1 < sortedDives.count else { return nil }
        return sortedDives[idx + 1]
    }

    var diveNumber: Int { cachedDiveNumber }

    private func pendingDiveNumber(for d: Dive) -> Int {
        // Relative position in the sorted list — used only as a fallback in the swipe preview title.
        let idx = sortedDives.firstIndex(of: d) ?? 0
        return sortedDives.count - idx
    }

    /// True when the detail view is configured to support swipe-based dive navigation.
    private var swipeNavigationEnabled: Bool {
        !isSlidePreview && !sortedDives.isEmpty
    }

    private func refreshCaches(for d: Dive) {
        cachedCurrentIndex = sortedDives.isEmpty ? nil : sortedDives.firstIndex(of: d)
    }

    @ViewBuilder
    private func diveTitleLabel(number: Int, siteName: String) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: "#" + Double(number).localizedString(decimals: 0))
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.bold)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.cyan.opacity(0.2))
                .foregroundStyle(Color.readableCyan)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                // Never wraps: a long site name is shortened instead.
                .fixedSize()
            Text(siteName)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Dive %@, %@", bundle: Bundle.forAppLanguage(), comment: "VoiceOver label for a dive entry. First argument is the dive number (e.g. 1140), second is the site name."), Double(number).localizedString(decimals: 0), siteName)))
    }

    var locationText: Text {
        if let country = dive.siteCountry, !country.isEmpty {
            // If both location and country exist, combine them
            if !dive.location.isEmpty && dive.location != "Inconnu" && dive.location != NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), comment: "") {
                return Text(verbatim: "\(dive.location), \(country)")
            }
            // If only country exists
            return Text(verbatim: country)
        }
        // If only location exists
        if !dive.location.isEmpty && dive.location != "Inconnu" && dive.location != NSLocalizedString("Unknown", bundle: Bundle.forAppLanguage(), comment: "") {
            return Text(verbatim: dive.location)
        }
        // Fallback
        return Text("Unknown location")
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // Incoming dive preview — slides in from the side during navigation
                if let pending = pendingDive {
                    DiveSlidingPreview(dive: pending, diveNumber: pending.diveNumber ?? pendingDiveNumber(for: pending), initialTab: selectedTab)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .offset(x: (dragOffset < 0 || (dragOffset == 0 && pendingEntersFromTrailing))
                            ? dragOffset + geo.size.width
                            : dragOffset - geo.size.width)
                }

                // Current dive content
                VStack(spacing: 0) {
                    // The photo import's dialogs hang on the tab bar, which is always shown, so
                    // an import finishing while another tab is open still presents them.
                    photoImportDialogs(diveTabBar)

                    // The dive's number, site and date, shown on every tab (not scrolled).
                    diveHeaderStrip

                    ScrollViewReader { proxy in
                        ScrollView {
                            // No spacing: the first card sits the strip's 8 pt padding below it
                            // (each tab spaces its own cards).
                            VStack(spacing: 0) {
                                Color.clear.frame(height: 0).id("diveTop")
                                switch selectedTab {
                                case .menu:        menuTabContent
                                case .siteDetails: siteDetailsTabContent
                                case .conditions:  conditionsTabContent
                                case .gaz:         gazTabContent
                                case .decoOxygen:  decoOxygenTabContent
                                case .equipment:   equipmentSection
                                case .marineLife:  marineSightingsSection
                                case .notes:       notesTabContent
                                case .photos:      photosSection
                                case .samples:     samplesTabContent
                                case .xmlExport:   xmlExportTabContent
                                case .uddfExport:  uddfExportTabContent
                                }
                            }
                            .padding(.bottom, 30)
                            .animation(.easeInOut(duration: 0.25), value: selectedTab)
                        }
                        .scrollDisabled(scrollLocked)
                        .onChange(of: dive) { _, _ in
                            showAllSamples = false
                            showsExposureNotes = false
                            proxy.scrollTo("diveTop", anchor: .top)
                        }
                        // Leave a tab hidden in Settings → Dive Profile → Dive Detail Tabs
                        // while it is shown, once its edit sheet (chosen by the selected tab)
                        // is closed, so an editor open in this window is never swapped.
                        .onChange(of: !prefs.isDiveTabShown(selectedTab) && !showEditSheet) { _, mustLeave in
                            if mustLeave { selectedTab = .menu }
                        }
                        // Leave photo and marine life edit mode with their tab.
                        .onChange(of: selectedTab) { _, _ in
                            isEditingPhotos = false
                            isEditingMarineLife = false
                            if scrollsToTopOnTabChange {
                                scrollsToTopOnTabChange = false
                                proxy.scrollTo("diveTop", anchor: .top)
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .background(AppBackground())
                .offset(x: dragOffset)
            }
            .clipped()
            .onAppear {
                viewWidth = geo.size.width
                refreshCaches(for: dive)
            }
            .onChange(of: geo.size.width) { viewWidth = geo.size.width }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    guard !sortedDives.isEmpty, !isNavigating else { return }
                    // Only activate from screen edges to avoid conflicting with internal horizontal scrolling
                    let edgeThreshold = Self.swipeEdgeThreshold
                    guard dragOffset != 0 ||
                          value.startLocation.x < edgeThreshold ||
                          value.startLocation.x > viewWidth - edgeThreshold
                    else { return }
                    let h = value.translation.width
                    let v = value.translation.height
                    guard abs(h) > abs(v) || dragOffset != 0 else { return }
                    if !scrollLocked { scrollLocked = true }
                    // Treat a leftward visual drag as "next" regardless of layout direction.
                    let goingNext = layoutDirection == .rightToLeft ? (h > 0) : (h < 0)
                    let target = goingNext ? nextDiveInList : previousDiveInList
                    pendingDive = target
                    let rawOffset = target != nil ? h : h * Self.swipeRubberBandFactor
                    dragOffset = max(-viewWidth, min(viewWidth, rawOffset))
                }
                .onEnded { value in
                    guard !sortedDives.isEmpty, dragOffset != 0 else {
                        dragOffset = 0; pendingDive = nil; scrollLocked = false; return
                    }
                    let predicted = value.predictedEndTranslation.width
                    let threshold = viewWidth * Self.swipeCommitDistanceRatio
                    let predictedThreshold = viewWidth * Self.swipeCommitPredictedRatio
                    let visualNext = (dragOffset < -threshold || predicted < -predictedThreshold)
                    let visualPrev = (dragOffset > threshold || predicted > predictedThreshold)
                    let goNext = layoutDirection == .rightToLeft ? visualPrev : visualNext
                    let goPrev = layoutDirection == .rightToLeft ? visualNext : visualPrev
                    if goNext, let next = nextDiveInList {
                        navigateTo(next, forward: true)
                    } else if goPrev, let prev = previousDiveInList {
                        navigateTo(prev, forward: false)
                    } else {
                        #if os(iOS)
                        // Subtle feedback when the swipe doesn't commit.
                        if abs(dragOffset) > Self.swipeRejectionHapticThreshold {
                            let g = UIImpactFeedbackGenerator(style: .rigid)
                            g.impactOccurred(intensity: Self.swipeRejectionHapticIntensity)
                        }
                        #endif
                        withAnimation(.spring(response: Self.swipeSpringResponse, dampingFraction: Self.swipeSpringDamping)) {
                            dragOffset = 0
                            pendingDive = nil
                        }
                        // Keep scroll locked until the spring settles so the ScrollView
                        // doesn't apply any residual vertical movement on release.
                        let token = UUID()
                        unlockToken = token
                        DispatchQueue.main.asyncAfter(deadline: .now() + Self.swipeSpringResponse + 0.05) {
                            if unlockToken == token, dragOffset == 0, pendingDive == nil {
                                scrollLocked = false
                            }
                        }
                    }
                }
        )
        .modifier(NavTitleIfNotPreview(title: dive.siteName, isSlidePreview: isSlidePreview,
                                       hasPrincipalDate: showsDateInNavigationBar))
        .background(AppBackground().ignoresSafeArea())
        #if os(iOS)
        // Disable the system interactive back-swipe so our own edge swipe can
        // navigate to the previous dive instead of popping to the list.
        // Providing a custom leading back button keeps the standard back
        // affordance while SwiftUI suppresses the swipe gesture.
        .navigationBarBackButtonHidden(swipeNavigationEnabled)
        #endif

        .toolbar {
            if !isSlidePreview {
                #if os(iOS)
                if swipeNavigationEnabled {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.cyan)
                                .padding(8)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text("Back"))
                    }
                }
                #endif
                #if os(macOS)
                // One ToolbarItemGroup per cluster so macOS shares a glass capsule, as the iOS
                // navigation bar does; separate items (especially menus) get separate capsules.
                // In a sheet, macOS draws a .primaryAction item as the sheet's accent-filled
                // default button at the bottom (cyan icons on a cyan fill), so a dive pushed
                // inside a sheet uses .sheetPrimaryAction for both groups instead.
                if !sortedDives.isEmpty {
                    ToolbarItemGroup(placement: isPushedInSheet ? .sheetPrimaryAction : .principalOutsideTabBar) {
                        previousDiveButton
                        nextDiveButton
                    }
                    // Both groups sit in the trailing area (.principalOutsideTabBar is
                    // .primaryAction on macOS), where macOS would merge them into one capsule;
                    // a fixed spacer keeps previous/next and Export/Edit as distinct groups.
                    // (Pre-26 toolbars have no Liquid Glass merging, so no spacer is needed there.)
                    if #available(iOS 26.0, macOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: isPushedInSheet ? .sheetPrimaryAction : .primaryAction)
                    }
                }
                ToolbarItemGroup(placement: isPushedInSheet ? .sheetPrimaryAction : .primaryAction) {
                    exportDiveMenu
                        .toolbarMenuIndicatorHiddenOnMac()
                    editDiveButton
                }
                #else
                if showsDateInNavigationBar {
                    // The date follows the page when swiping, like the header strip below it.
                    ToolbarItem(placement: .principal) {
                        ZStack {
                            diveDateText(dive.timestamp, in: dive.importTimeZone, inNavigationBar: true)
                                .offset(x: dragOffset)
                            if let pending = pendingDive {
                                diveDateText(pending.timestamp, in: pending.importTimeZone, inNavigationBar: true)
                                    .offset(x: dragOffset < 0
                                            ? dragOffset + viewWidth
                                            : dragOffset - viewWidth)
                            }
                        }
                        // One element read as the current dive's date (not the hidden title,
                        // nor the incoming dive's date during a swipe).
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: dive.timestamp.formatted(diveDateFormat.inTimeZone(dive.importTimeZone))))
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    exportDiveMenu
                }

                ToolbarItem(placement: .primaryAction) {
                    editDiveButton
                }
                #endif
            }
        }
        .sheet(isPresented: $showEditSheet) {
            editSheetForCurrentTab
                .standardSheetPresentation()
        }
        .sheet(isPresented: $showTimeZoneEditor) {
            // The overview editor holds the Import Time Zone row (under Date & Time).
            EditMenuStatsView(dive: dive)
                .standardSheetPresentation()
        }
        .sheet(isPresented: $showAddFish) {
            DiveMarineLifeSheet(dive: dive)
                .standardSheetPresentation()
        }
        // No marine life left (removed here or from the Marine Life sheet): edit mode ends, so
        // the next sightings do not appear with remove badges.
        .onChange(of: (dive.seenFish ?? []).isEmpty) { _, isEmpty in
            if isEmpty { isEditingMarineLife = false }
        }
        // A sighting not in the catalogue: linked to a species (catalogue sightings open
        // their species page and change their quantity from their tile).
        .sheet(item: $fishToEdit) { fish in
            LinkSightingSheet(fish: fish)
                .standardSheetPresentation()
        }
        .sheet(item: $shownSpecies) { species in
            SpeciesSheet(species: species, numberMap: speciesPageNumberMap, showDiveList: nil)
                .standardSheetPresentation()
        }
        .sheet(item: $selectedGearForDetail) { gear in
            GearServiceView(gear: gear)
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
        .onChange(of: dive) { oldValue, newValue in
            guard oldValue != newValue else { return }
            cachedDiveNumber = newValue.diveNumber ?? pendingDiveNumber(for: newValue)
            refreshCaches(for: newValue)
            // Reset per-dive UI state when navigating to a different dive
            selectedTankIndex = 0
            showTankToolsSheet = false
            showRemoveTankConfirmation = false
            showEditSheet = false
            showTimeZoneEditor = false
            showAddFish = false
            showFullScreenSiteMap = false
            selectedPhotos = []
            showPhotosPicker = false
            showFileImporter = false
            showFileImportError = false
            photoImportResult = nil
            pendingPhotoImportResult = nil
            showConvertLegacyPhotosAlert = false
            speciesProposals = []
            isEditingPhotos = false
            isEditingMarineLife = false
            selectedGearForDetail = nil
            collapsedGearSections = []
            // Also clear transient targets so they can't point to the previous dive's items.
            selectedPhotoForPreview = nil
            photoIDToDelete = nil
            fishToDelete = nil
            fishToEdit = nil
            showDeletePhotoAlert = false
            showDeleteFishAlert = false
            #if os(iOS)
            showFileExporter = false
            // Announce the newly-focused dive for VoiceOver users.
            let number = newValue.diveNumber ?? cachedDiveNumber
            let announcement = String(format: NSLocalizedString("Dive %@, %@", bundle: Bundle.forAppLanguage(), comment: "VoiceOver screen-change announcement when navigating to a dive. First argument is the dive number (e.g. 1140), second is the site name."), Double(number).localizedString(decimals: 0), newValue.siteName)
            UIAccessibility.post(notification: .screenChanged, argument: announcement)
            #endif
        }
        .onAppear { photoImportSession.isShown = true }
        .onDisappear {
            // Invalidate any pending async reset so it can't fire after the view leaves.
            unlockToken = UUID()
            photoImportSession.isShown = false
        }
        #if os(iOS)
        .accessibilityAction(named: Text("Previous dive")) {
            if let prev = previousDiveInList { navigateTo(prev, forward: false) }
        }
        .accessibilityAction(named: Text("Next dive")) {
            if let next = nextDiveInList { navigateTo(next, forward: true) }
        }
        #endif
    }

    // MARK: - Dive Navigation

    private func navigateTo(_ targetDive: Dive, forward: Bool) {
        // Prevent overlapping navigations from rapid chevron taps.
        guard !isNavigating else { return }
        isNavigating = true
        // Visual direction: "forward" means the incoming dive comes from the trailing edge.
        let rtl = layoutDirection == .rightToLeft
        let visualForward = rtl ? !forward : forward
        // Set before pendingDive so the preview is first placed on the correct side while
        // dragOffset is still 0; otherwise "next" starts on the left and slides across the
        // outgoing dive instead of in from the right.
        pendingEntersFromTrailing = visualForward
        pendingDive = targetDive
        let targetOffset: CGFloat = visualForward ? -viewWidth : viewWidth
        #if os(iOS)
        hapticGenerator.impactOccurred()
        hapticGenerator.prepare() // ready for the next commit
        #endif
        let token = UUID()
        unlockToken = token
        withAnimation(.easeOut(duration: Self.swipeCommitDuration)) {
            dragOffset = targetOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.swipeCommitDuration) {
            guard unlockToken == token else { isNavigating = false; return }
            dive = targetDive
            dragOffset = 0
            pendingDive = nil
            scrollLocked = false
            isNavigating = false
        }
    }

    #if os(macOS)
    // Previous / next dive buttons (macOS replaces the iOS swipe-between-dives gesture).
    // Both share one ToolbarItemGroup, so macOS draws them in one capsule.
    private var previousDiveButton: some View {
        Button {
            if let prev = previousDiveInList { navigateTo(prev, forward: false) }
        } label: {
            Image(systemName: "chevron.left")
                .foregroundStyle(previousDiveInList != nil ? Color.cyan : Color.secondary.opacity(0.3))
        }
        .disabled(previousDiveInList == nil)
        .help("Previous dive")
        .accessibilityLabel(Text("Previous dive"))
    }

    private var nextDiveButton: some View {
        Button {
            if let next = nextDiveInList { navigateTo(next, forward: true) }
        } label: {
            Image(systemName: "chevron.right")
                .foregroundStyle(nextDiveInList != nil ? Color.cyan : Color.secondary.opacity(0.3))
        }
        .disabled(nextDiveInList == nil)
        .help("Next dive")
        .accessibilityLabel(Text("Next dive"))
    }
    #endif

    /// Dive number and site under the tab bar, with the date on the right when it is not in
    /// the navigation bar (see `showsDateInNavigationBar`). Part of the page content, so it
    /// slides with the dive when swiping or using previous/next (the slide preview draws its own).
    private var diveHeaderStrip: some View {
        // At least 16 pt between the site name and the date, so a long name keeps its room.
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                diveTitleLabel(number: dive.diveNumber ?? diveNumber, siteName: dive.siteName)
                Spacer(minLength: 0)
                if !showsDateInNavigationBar {
                    diveDateText(dive.timestamp, in: dive.importTimeZone)
                }
            }
            // Read as one element: "Dive 123, Site" (and the date when the strip shows it).
            .accessibilityElement(children: .combine)
            // iOS hands a touch that lands on nothing tappable to the nearest tappable view
            // within about 15 pt (tested): a tap on the site name opened the editor of the
            // "Time zone missing" line just below. While that line is shown, the row takes (and
            // ignores) taps itself; other dives keep the row exactly as before.
            .modifier(TapGuard(isActive: dive.importUTCOffsetSeconds == nil))

            // A dive saved before BlueDive recorded import time zones (`MissingTimeZoneMark`):
            // tapping it opens the overview editor, whose Import Time Zone row records it.
            if dive.importUTCOffsetSeconds == nil {
                Button {
                    showTimeZoneEditor = true
                } label: {
                    // The orange clock of the dive list's mark; the text in the site name's colour.
                    Label {
                        Text("Time zone missing")
                            .foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: "clock.badge.questionmark")
                            .foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .contentShape(Rectangle())
                }
                .borderlessButton()
                .accessibilityHint(Text("Opens the dive editor to set its import time zone."))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var diveDateFormat: Date.FormatStyle {
        .dateTime.day().month(.abbreviated).year().hour().minute().locale(locale)
    }

    /// The dive's date, in the header strip or (iPhone) the navigation bar, read in the dive's
    /// clock time zone (`Dive.importTimeZone`).
    @ViewBuilder
    private func diveDateText(_ date: Date, in zone: TimeZone, inNavigationBar: Bool = false) -> some View {
        if inNavigationBar {
            // Large text on a small iPhone: the numeric date when the long one would reach the
            // buttons. Both keep their natural width, so the bar can centre them when they fit.
            ViewThatFits(in: .horizontal) {
                dateLabel(Text(verbatim: date.formatted(diveDateFormat.inTimeZone(zone))))
                dateLabel(Text(verbatim: date.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(locale).inTimeZone(zone))))
            }
        } else {
            // A narrow width shortens the site name, never the date.
            dateLabel(Text(verbatim: date.formatted(diveDateFormat.inTimeZone(zone))))
        }
    }

    private func dateLabel(_ text: Text) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    /// True on iPhone in any orientation (compact width in portrait, compact height in
    /// landscape) and in a narrow iPad Split View, where the navigation bar's title area is
    /// free: the date moves there and the strip's whole width goes to the site name. A
    /// full-screen iPad (its tab bar is in the navigation bar) and the Mac keep it in the strip.
    private var showsDateInNavigationBar: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact || verticalSizeClass == .compact
        #else
        return false
        #endif
    }

    // Export / Edit toolbar controls, shared by the iOS and macOS toolbar layouts.

    private var exportDiveMenu: some View {
        // Export menu
        Menu {
            Button {
                exportToXML()
            } label: {
                Label("Export Dive to XML", systemImage: "doc.text")
            }
            Button {
                exportToUDDF()
            } label: {
                Label("Export Dive to UDDF", systemImage: "doc.badge.gearshape")
            }
            Button {
                exportToPDF()
            } label: {
                Label("Export Dive to PDF", systemImage: "doc.richtext")
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("Export Dive"))
    }

    private var editDiveButton: some View {
        // Edit button
        Button {
            showEditSheet = true
        } label: {
            Image(systemName: "pencil")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("Edit Dive"))
    }

    // MARK: - Tab Bar

    private var diveTabBar: some View {
        // Scrollable tab bar, the selected tab marked in its colour.
        let tabs = prefs.shownDiveTabs
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedTab = tab
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 18))
                                    .foregroundStyle(selectedTab == tab ? tab.color : .secondary)
                                Text(tab.localizedName)
                                    .font(.caption2)
                                    .fontWeight(selectedTab == tab ? .semibold : .regular)
                                    .foregroundStyle(selectedTab == tab ? tab.color : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 20)
                            .contentShape(Rectangle())
                            .background(
                                selectedTab == tab
                                    ? tab.color.opacity(0.12)
                                    : Color.clear
                            )
                            .animation(.easeInOut(duration: 0.2), value: selectedTab)
                            .overlay(
                                Rectangle()
                                    .fill(selectedTab == tab ? tab.color : Color.clear)
                                    .frame(height: 2),
                                alignment: .bottom
                            )
                        }
                        .buttonStyle(.plain)
                        .id(tab)
                        .onScrollVisibilityChange(threshold: 0.95) { isVisible in
                            if isVisible {
                                fullyVisibleTabs.insert(tab)
                            } else {
                                fullyVisibleTabs.remove(tab)
                            }
                        }
                    }
                }
            }
            // Tiles hidden past an edge: the bar is wider than an iPhone screen.
            .onScrollGeometryChange(for: [Bool].self) { geometry in
                // The visible part of the content, in content coordinates (insets included).
                let visible = geometry.visibleRect
                return [visible.minX > 1, visible.maxX < geometry.contentSize.width - 1]
            } action: { _, hidden in
                withAnimation(.easeInOut(duration: 0.2)) {
                    tabBarHiddenLeading = hidden[0]
                    tabBarHiddenTrailing = hidden[1]
                }
            }
            // Fade the tiles under each arrow so the bar reads as continuing past the edge.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: tabBarHiddenLeading ? 36 : 0)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: tabBarHiddenTrailing ? 36 : 0)
                }
            }
            .overlay(alignment: .leading) {
                if tabBarHiddenLeading {
                    tabBarScrollArrow(systemName: "chevron.left") {
                        // The last tile before the first fully visible one — or the first tile
                        // itself when only its edge is cut off (it still counts as visible).
                        guard let first = tabs.firstIndex(where: fullyVisibleTabs.contains) else { return }
                        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(tabs[max(first - 1, 0)], anchor: .center) }
                    }
                    .accessibilityLabel(Text("Scroll tabs left"))
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .trailing) {
                if tabBarHiddenTrailing {
                    tabBarScrollArrow(systemName: "chevron.right") {
                        // The first tile after the last fully visible one — or the last tile
                        // itself when only its edge is cut off (it still counts as visible).
                        guard let last = tabs.lastIndex(where: fullyVisibleTabs.contains) else { return }
                        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(tabs[min(last + 1, tabs.count - 1)], anchor: .center) }
                    }
                    .accessibilityLabel(Text("Scroll tabs right"))
                    .transition(.opacity)
                }
            }
            // Keep the selected tab in view: the bar is wider than an iPhone screen, and a dive
            // can open on a later tab (e.g. Marine Life, from a species).
            .onAppear { proxy.scrollTo(selectedTab, anchor: .center) }
            .onChange(of: selectedTab) { _, tab in
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(tab, anchor: .center) }
            }
        }
        .background(Color.primary.opacity(0.05))
    }

    /// A translucent edge arrow shown when more tab tiles are hidden in its direction.
    private func tabBarScrollArrow(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                // A full-height translucent strip, the same height as the tab bar.
                .frame(width: 28)
                .frame(maxHeight: .infinity)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
        }
        .borderlessButton()
    }

    // MARK: - Edit Sheet Router

    @ViewBuilder
    private var editSheetForCurrentTab: some View {
        switch selectedTab {
        case .menu:
            EditMenuStatsView(dive: dive)
        case .siteDetails:
            EditSiteDetailsView(dive: dive)
        case .conditions:
            EditConditionsView(dive: dive)
        case .gaz:
            EditGazView(dive: dive, tankIndex: selectedTankIndex)
        case .decoOxygen:
            // Deco data come from the dive computer; CNS and OTU are calculated from the profile.
            noEditAvailableView(title: DiveTab.decoOxygen.localizedName,
                                message: "Deco and oxygen values come from your dive computer or are calculated from the profile.")
        case .equipment:
            EditEquipmentView(dive: dive)
        case .marineLife:
            // Marine life is added and removed with its card's own buttons.
            noEditAvailableView(title: DiveTab.marineLife.localizedName,
                                message: "Add or remove marine life with the buttons on its card.")
        case .notes:
            EditNotesView(dive: dive)
        case .photos:
            // Photos are added and removed with their card's own buttons.
            noEditAvailableView(title: DiveTab.photos.localizedName,
                                message: "Add or remove photos with the buttons on their card.")
        case .samples:
            // Samples come from a dive computer — no manual editing
            noEditAvailableView(title: DiveTab.samples.localizedName,
                                message: "Samples come from your dive computer and cannot be manually edited.")
        case .xmlExport:
            noEditAvailableView(title: DiveTab.xmlExport.localizedName,
                                message: "The XML export is automatically generated from internal data and cannot be edited.")
        case .uddfExport:
            noEditAvailableView(title: DiveTab.uddfExport.localizedName,
                                message: "The UDDF export is automatically generated from internal data and cannot be edited.")
        }
    }

    @ViewBuilder
    private func noEditAvailableView(title: LocalizedStringKey, message: LocalizedStringKey) -> some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "lock.circle")
                    .font(.system(size: 50))
                    .foregroundStyle(.secondary)
                Text("Editing Not Available")
                    .font(.headline).foregroundStyle(.primary)
                Text(message)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle(Text(title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { showEditSheet = false }
                }
            }
        }
    }
}

// Applies navigationTitle + navigation-bar display mode only when the view is NOT
// rendered as a slide preview. This prevents the preview (nested DiveDetailView
// during swipe) from overriding the host's navigation title — which would make
// the title briefly disappear and shift the content vertically.
private struct NavTitleIfNotPreview: ViewModifier {
    let title: String
    let isSlidePreview: Bool
    /// The navigation bar shows the dive's date in a `.principal` item, which replaces the
    /// title by itself. Removing the title would also remove that item.
    let hasPrincipalDate: Bool

    func body(content: Content) -> some View {
        if isSlidePreview {
            content
        } else {
            // The title still names the page (e.g. the back-button menu), but is not drawn:
            // the dive is identified by the header strip under the tab bar.
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(removing: hasPrincipalDate ? nil : .title)
        }
    }
}

/// State of a dive's photo import that must outlive `DiveDetailView`: the import's tasks hold
/// it, and can still tell after an `await` whether the screen is shown and whether the
/// re-import decision sheet has closed. Not observed by any view.
@MainActor
final class PhotoImportSession {
    /// The dive screen is on screen.
    var isShown = true
    /// The re-import decision sheet is presented (until its dismissal has finished).
    var decisionSheetOpen = false
    /// The finished import's summary, waiting for the decision sheet to close.
    var pendingSummary: (result: PhotoImporter.Result, diveID: PersistentIdentifier)?
}

/// Takes and ignores taps on a view, so iOS does not hand them to a nearby tappable view; when
/// inactive the view is unchanged. VoiceOver still reads the view as text, with no action.
private struct TapGuard: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        if isActive {
            content
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityRemoveTraits(.isButton)
                .accessibilityRespondsToUserInteraction(false)
        } else {
            content
        }
    }
}
