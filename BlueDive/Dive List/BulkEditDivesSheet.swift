import SwiftUI
import SwiftData
import CoreLocation

/// Edit Multiple Dives (Dives tab → … menu): pick dives among those the list shows (its diver,
/// search and filters apply; page 1 has its own search, as Merge Dives, through the shared
/// `DivePicker` pieces), then the fields to change on all of them. Each field starts as
/// "keep each dive's value" and is written only when turned on (`BulkDiveEdit`).
struct BulkEditDivesSheet: View {
    @Environment(DiveStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var selection: Set<UUID> = []
    @State private var showFields = false
    @State private var fieldValues = BulkFieldValues()
    /// The selection as it was when Next was tapped: page 2 edits exactly these dives, even if
    /// the list changes meanwhile (a sync, a deletion).
    @State private var confirmedIDs: [UUID] = []
    @State private var searchText = ""
    @State private var searchCache = DivePickerSearchCache<DiveSummary>()

    /// `initialDiveID` is selected when the sheet opens (the dive list's Options → Edit
    /// Multiple Dives).
    init(initialDiveID: UUID? = nil) {
        _selection = State(initialValue: initialDiveID.map { [$0] } ?? [])
    }

    /// The dives the list shows, in its order.
    private var summaries: [DiveSummary] { store.cachedFilteredSummaries }

    /// The listed dives the search matches. Dives it hides stay selected.
    private var shownSummaries: [DiveSummary] {
        searchCache.shown(summaries, query: searchText.trimmingCharacters(in: .whitespaces)) { search, summary in
            DivePicker.matches(search, siteName: summary.siteName, location: summary.location,
                               country: summary.siteCountry, diveNumber: summary.diveNumber)
        }
    }

    /// The selected dives still listed, in list order, including those the search hides.
    private var selectedIDs: [UUID] {
        summaries.lazy.filter { selection.contains($0.id) }.map(\.id)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground().ignoresSafeArea()

                if summaries.isEmpty {
                    ContentUnavailableView("No matching dives", systemImage: "magnifyingglass")
                        #if os(macOS)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        #endif
                } else {
                    ScrollView {
                        // Searched once per redraw, for both cards.
                        let shown = shownSummaries
                        VStack(spacing: 20) {
                            selectionCard(shown: shown)
                            divesCard(shown: shown)
                        }
                        .padding()
                    }
                }
            }
            // Shorter than the menu item ("Edit Multiple Dives"): that title is cut off between
            // Cancel and Next in longer languages, even as a large title (French "Modifier
            // plusieurs plongées").
            .navigationTitle("Edit Dives")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") {
                        confirmedIDs = selectedIDs
                        showFields = true
                    }
                    .disabled(selectedIDs.isEmpty)
                }
            }
            .navigationDestination(isPresented: $showFields) {
                BulkEditFieldsPage(diveIDs: confirmedIDs, values: $fieldValues) { dismiss() }
            }
        }
    }

    private func selectionCard(shown: [DiveSummary]) -> some View {
        let selectedCount = selectedIDs.count
        // Selected dives the search hides: Next edits them too, so the card says how many.
        let hiddenCount = selectedCount - shown.lazy.filter { selection.contains($0.id) }.count
        return DivePickerCard(title: "Selection", systemImage: "checkmark.circle") {
            // Aligned on the first line, so the button stays level with the count when the
            // hidden-by-the-search line appears under it.
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                // One button, so both labels fit on one line in every language: Select None once
                // every dive shown is selected, else Select All. Both act on the dives the search
                // shows.
                if !shown.isEmpty && shown.allSatisfy({ selection.contains($0.id) }) {
                    Button("Select None") {
                        selection.subtract(shown.map(\.id))
                    }
                    .buttonStyle(.borderless)
                } else {
                    Button("Select All") {
                        selection.formUnion(shown.map(\.id))
                    }
                    .buttonStyle(.borderless)
                    .disabled(shown.isEmpty)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: DivePicker.diveCountText(selectedCount))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if hiddenCount > 0 {
                        Text(verbatim: Self.hiddenCountText(hiddenCount))
                            .font(.caption)
                            .foregroundStyle(Color.readableOrange)
                    }
                }
            }
            .padding(.horizontal, 4)

            Text("The dives shown in the list. Use the list's diver and filters to narrow them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    /// "1 hidden by the search", "12 hidden by the search" (with the region's thousands separator).
    static func hiddenCountText(_ count: Int) -> String {
        if count == 1 {
            return NSLocalizedString("1 hidden by the search", bundle: .forAppLanguage(), value: "1 hidden by the search",
                                     comment: "Edit Multiple Dives: one selected dive the search field hides (it is still edited)")
        }
        return String(format: NSLocalizedString("%@ hidden by the search", bundle: .forAppLanguage(), value: "%@ hidden by the search",
                                                comment: "Edit Multiple Dives: number of selected dives the search field hides (they are still edited)"),
                      Double(count).localizedString(decimals: 0))
    }

    private func divesCard(shown: [DiveSummary]) -> some View {
        DivePickerCard(title: "Dives", systemImage: "list.bullet",
                       caption: DivePicker.diveCountText(shown.count)) {
            // Also while text is typed, so a search can still be cleared if the list shrinks.
            if summaries.count > 5 || !searchText.isEmpty {
                DivePickerSearchField(text: $searchText)
            }

            if shown.isEmpty {
                DivePickerNoMatches()
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(shown) { summary in
                        diveRow(summary)
                    }
                }
            }
        }
    }

    private func diveRow(_ summary: DiveSummary) -> some View {
        let isSelected = selection.contains(summary.id)
        return DivePickerRow(
            country: summary.siteCountry,
            diveNumber: summary.diveNumber,
            siteName: summary.siteName,
            place: DivePicker.place(location: summary.location, country: summary.siteCountry),
            start: summary.formattedStart(locale: locale),
            duration: summary.shortFormattedDuration,
            marker: .flag,
            isSelected: isSelected
        ) {
            withAnimation(.easeInOut(duration: 0.2)) {
                if isSelected {
                    selection.remove(summary.id)
                } else {
                    selection.insert(summary.id)
                }
            }
        }
    }
}

// MARK: - Field Values

/// One field of Edit Multiple Dives: whether it is changed, and its new value.
struct BulkField<Value> {
    var isOn = false
    var value: Value
}

/// A name list field's editor state.
struct BulkListField {
    var isOn = false
    var mode: BulkListMode = .add
    var names: [String] = []
    var newName = ""

    /// Nil while off. An Add with no names changes nothing, so it is not counted.
    var change: BulkListChange? {
        guard isOn else { return nil }
        return BulkListChange(mode: mode, names: names)
    }

    var isEmptyAdd: Bool { isOn && mode == .add && names.isEmpty }

    /// Text typed but not added: Apply waits, so it is never silently dropped.
    var hasPendingName: Bool { isOn && !newName.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Whether a GPS or measured field sets a value or clears it.
enum BulkValueAction: Hashable { case set, clear }

/// A GPS field's editor state (entry or exit).
struct BulkCoordinateField {
    var isOn = false
    var action: BulkValueAction = .set
    var latitudeText = ""
    var longitudeText = ""
    /// Exact values behind the text a map pick, a current location or a copied site wrote, so
    /// they are saved at full precision rather than as their "%.6f" text.
    var prefilledLatitude = PrefilledDouble(value: nil, text: "")
    var prefilledLongitude = PrefilledDouble(value: nil, text: "")
    var onlyDivesWithout = true

    var latitude: Double? { prefilledLatitude.resolve(latitudeText) }
    var longitude: Double? { prefilledLongitude.resolve(longitudeText) }

    /// The valid coordinate typed or picked, else nil.
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude,
              NearbySiteFinder.isValidCoordinate(latitude, longitude) else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// On, set, and without a valid coordinate: Apply stays disabled.
    var isInvalid: Bool { isOn && action == .set && coordinate == nil }

    mutating func setExact(latitude: Double, longitude: Double) {
        prefilledLatitude = .coordinate(latitude)
        prefilledLongitude = .coordinate(longitude)
        latitudeText = prefilledLatitude.text
        longitudeText = prefilledLongitude.text
    }

    var change: BulkCoordinateChange? {
        guard isOn else { return nil }
        switch action {
        case .clear:
            return BulkCoordinateChange(action: .clear, onlyDivesWithout: false)
        case .set:
            guard let coordinate else { return nil }
            return BulkCoordinateChange(action: .set(latitude: coordinate.latitude, longitude: coordinate.longitude),
                                        onlyDivesWithout: onlyDivesWithout)
        }
    }
}

/// A measured value's editor state (altitude, weight, air temperature), typed in the unit the
/// selected dives store it in. Offered only when they all use the same unit (`mixedUnits` is
/// empty); a dive's units never change once it is created, so the value is stored as typed.
struct BulkNumberField<Unit: Equatable> {
    var isOn = false
    var action: BulkValueAction = .set
    var text = ""
    /// The exact value behind the text a copied site wrote (see `PrefilledDouble`).
    var prefilled = PrefilledDouble(value: nil, text: "")
    var unit: Unit
    /// Weights cannot be negative; altitudes and temperatures can.
    var allowsNegative = true
    /// The symbols of the units the selected dives use, when they differ: the field is then
    /// unavailable.
    var mixedUnits: [String] = []

    /// Takes the selected dives' unit when they share one; otherwise turns the field off and
    /// unavailable. With no dive, the user's preferred unit stays. Run each time the field page
    /// opens: when the selection changed to dives in another unit, a value typed in the previous
    /// unit is dropped (the field is turned off) rather than stored in the new one.
    mutating func configure(units: [Unit], symbol: (Unit) -> String) {
        var distinct: [Unit] = []
        for unit in units where !distinct.contains(unit) { distinct.append(unit) }
        if distinct.count == 1 {
            if distinct[0] != unit {
                unit = distinct[0]
                reset()
            }
            mixedUnits = []
        } else if distinct.count > 1 {
            mixedUnits = distinct.map(symbol)
            reset()
        }
    }

    private mutating func reset() {
        isOn = false
        action = .set
        text = ""
        prefilled = PrefilledDouble(value: nil, text: "")
    }

    var value: Double? { prefilled.resolve(text) }

    /// On, set, and without a valid number: Apply stays disabled.
    var isInvalid: Bool {
        guard isOn && action == .set else { return false }
        guard let value else { return true }
        return !allowsNegative && value < 0
    }

    var change: BulkMeasureChange? {
        guard isOn else { return nil }
        switch action {
        case .clear: return .clear
        case .set:   return value.map { .set($0) }
        }
    }
}

/// The field values of Edit Multiple Dives' second page, kept by the sheet so they are not
/// lost when the user goes back to change the selection.
struct BulkFieldValues {
    var diver = BulkField(value: "")
    /// Nil until a star or No Rating is chosen: turning the field on never clears ratings by itself.
    var rating = BulkField<Int?>(value: nil)
    var weight = BulkNumberField(unit: UserPreferences.shared.weightUnit, allowsNegative: false)
    var entryType = BulkField(value: "")
    var diveCenter = BulkField(value: "")
    var guide = BulkField(value: "")
    var captain = BulkField(value: "")
    var boat = BulkField(value: "")
    var buddies = BulkListField()
    var diveTypes = BulkListField()
    var tags = BulkListField()
    var siteName = BulkField(value: "")
    var country = BulkField(value: "")
    var location = BulkField(value: "")
    var difficulty = BulkField<String?>(value: nil)
    var waterType = BulkField<String?>(value: nil)
    var bodyOfWater = BulkField(value: "")
    var altitude = BulkNumberField(unit: UserPreferences.shared.depthUnit)
    var entryGPS = BulkCoordinateField()
    var exitGPS = BulkCoordinateField()
    var weather = BulkField<String?>(value: nil)
    var wind = BulkField<String?>(value: nil)
    var windDirection = BulkField<String?>(value: nil)
    var surface = BulkField<String?>(value: nil)
    var current = BulkField<String?>(value: nil)
    var visibility = BulkField(value: "")
    var airTemperature = BulkNumberField(unit: UserPreferences.shared.temperatureUnit)
    var gearIsOn = false
    var gearMode: BulkListMode = .add
    var selectedGearIDs: Set<PersistentIdentifier> = []
    /// What the last Copy Site Information filled, by field, as the field's text then: the
    /// next copy turns such a field off when its site has no value for it (so two sites are never
    /// mixed), unless the user changed it since.
    var copiedSiteFields: [CopiedSiteField: String] = [:]

    /// The edit Apply writes. A field whose switch is off contributes nothing (each dive keeps
    /// its own value for it), whatever was entered before it was turned off. `checkedGear` is
    /// the checked active gear the page lists.
    func makeEdit(checkedGear: [Gear]) -> BulkDiveEdit {
        var edit = BulkDiveEdit()
        edit.diverName = text(diver)
        edit.rating = rating.isOn ? rating.value : nil
        edit.weights = weight.change
        edit.entryType = text(entryType)
        edit.diveOperator = text(diveCenter)
        edit.diveMaster = text(guide)
        edit.skipper = text(captain)
        edit.boat = text(boat)
        edit.buddies = buddies.change
        edit.diveTypes = diveTypes.change
        edit.tags = tags.change
        edit.siteName = text(siteName)
        edit.location = text(location)
        edit.siteCountry = text(country)
        edit.siteBodyOfWater = text(bodyOfWater)
        edit.siteWaterType = choice(waterType)
        edit.siteDifficulty = choice(difficulty)
        edit.siteAltitude = altitude.change
        edit.entryCoordinates = entryGPS.change
        edit.exitCoordinates = exitGPS.change
        edit.weather = choice(weather)
        edit.surfaceConditions = choice(surface)
        edit.wind = choice(wind)
        edit.windDirection = choice(windDirection)
        edit.current = choice(current)
        edit.visibility = text(visibility)
        edit.airTemperature = airTemperature.change
        if gearIsOn {
            edit.gear = BulkGearChange(mode: gearMode, gear: checkedGear)
        }
        return edit
    }

    /// A text field's value: nil while off; trimmed, "" clearing it.
    private func text(_ field: BulkField<String>) -> String? {
        field.isOn ? field.value.trimmingCharacters(in: .whitespaces) : nil
    }

    /// A choice field's value: nil while off (or with nothing chosen, which keeps Apply
    /// disabled); "" for Clear.
    private func choice(_ field: BulkField<String?>) -> String? {
        field.isOn ? field.value : nil
    }
}

// MARK: - Fields Page

/// The second page: the fields to change, in sections named after the dive page's tabs.
private struct BulkEditFieldsPage: View {
    let diveIDs: [UUID]
    /// The field values, kept by the sheet so they survive going back to change the selection.
    @Binding var values: BulkFieldValues
    let closeSheet: () -> Void

    @Environment(DiveStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Query private var allGear: [Gear]
    @Query(sort: \GearGroup.name) private var gearGroups: [GearGroup]

    private var diver: BulkField<String> { get { values.diver } nonmutating set { values.diver = newValue } }
    private var rating: BulkField<Int?> { get { values.rating } nonmutating set { values.rating = newValue } }
    private var weight: BulkNumberField<WeightUnit> { get { values.weight } nonmutating set { values.weight = newValue } }
    private var entryType: BulkField<String> { get { values.entryType } nonmutating set { values.entryType = newValue } }
    private var diveCenter: BulkField<String> { get { values.diveCenter } nonmutating set { values.diveCenter = newValue } }
    private var guide: BulkField<String> { get { values.guide } nonmutating set { values.guide = newValue } }
    private var captain: BulkField<String> { get { values.captain } nonmutating set { values.captain = newValue } }
    private var boat: BulkField<String> { get { values.boat } nonmutating set { values.boat = newValue } }
    private var buddies: BulkListField { get { values.buddies } nonmutating set { values.buddies = newValue } }
    private var diveTypes: BulkListField { get { values.diveTypes } nonmutating set { values.diveTypes = newValue } }
    private var tags: BulkListField { get { values.tags } nonmutating set { values.tags = newValue } }
    private var siteName: BulkField<String> { get { values.siteName } nonmutating set { values.siteName = newValue } }
    private var country: BulkField<String> { get { values.country } nonmutating set { values.country = newValue } }
    private var location: BulkField<String> { get { values.location } nonmutating set { values.location = newValue } }
    private var difficulty: BulkField<String?> { get { values.difficulty } nonmutating set { values.difficulty = newValue } }
    private var waterType: BulkField<String?> { get { values.waterType } nonmutating set { values.waterType = newValue } }
    private var bodyOfWater: BulkField<String> { get { values.bodyOfWater } nonmutating set { values.bodyOfWater = newValue } }
    private var altitude: BulkNumberField<DepthUnit> { get { values.altitude } nonmutating set { values.altitude = newValue } }
    private var entryGPS: BulkCoordinateField { get { values.entryGPS } nonmutating set { values.entryGPS = newValue } }
    private var exitGPS: BulkCoordinateField { get { values.exitGPS } nonmutating set { values.exitGPS = newValue } }
    private var weather: BulkField<String?> { get { values.weather } nonmutating set { values.weather = newValue } }
    private var wind: BulkField<String?> { get { values.wind } nonmutating set { values.wind = newValue } }
    private var windDirection: BulkField<String?> { get { values.windDirection } nonmutating set { values.windDirection = newValue } }
    private var surface: BulkField<String?> { get { values.surface } nonmutating set { values.surface = newValue } }
    private var current: BulkField<String?> { get { values.current } nonmutating set { values.current = newValue } }
    private var visibility: BulkField<String> { get { values.visibility } nonmutating set { values.visibility = newValue } }
    private var airTemperature: BulkNumberField<TemperatureUnit> { get { values.airTemperature } nonmutating set { values.airTemperature = newValue } }
    private var gearIsOn: Bool { get { values.gearIsOn } nonmutating set { values.gearIsOn = newValue } }
    private var gearMode: BulkListMode { get { values.gearMode } nonmutating set { values.gearMode = newValue } }
    private var selectedGearIDs: Set<PersistentIdentifier> { get { values.selectedGearIDs } nonmutating set { values.selectedGearIDs = newValue } }
    private var copiedSiteFields: [CopiedSiteField: String] { get { values.copiedSiteFields } nonmutating set { values.copiedSiteFields = newValue } }

    @AppStorage("autoSequenceEnabled") private var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled

    // Copy from Existing Site
    @State private var siteIndex = SiteIndex()
    @State private var selectedSite: DiveSummary?
    @State private var copyGPSCoordinates = UserPreferences.shared.initialCopySiteGPSCoordinates
    /// Whether this page is still shown: a run finishing after it closed must not dismiss a
    /// sheet opened since.
    @State private var isShown = false

    @State private var fieldSuggestions = DiveFieldSuggestions()
    /// The buddy, dive type and tag suggestions, built when the page opens and when the dives
    /// change, not on every keystroke.
    @State private var buddySuggestions: [String] = []
    @State private var diveTypeSuggestions: [String] = []
    @State private var tagSuggestions: [String] = []
    /// The gear group chosen in the Equipment field's picker.
    @State private var selectedGroupID: PersistentIdentifier?
    /// Set while the dives are checked (before the confirmation) or updated, with the progress.
    @State private var progress: BulkProgress?

    // GPS actions
    private enum GPSTarget: Identifiable {
        case entry, exit
        var id: Self { self }
    }
    @State private var mapTarget: GPSTarget?
    @State private var locatingTarget: GPSTarget?
    @State private var currentLocationTask: Task<Void, Never>?
    @State private var currentLocationFailure: CurrentLocationFetcher.Failure?

    /// The counted edit waiting for confirmation: Apply writes exactly this edit.
    @State private var pendingApply: PendingApply?
    @State private var showNoChange = false

    var body: some View {
        ZStack {
            AppBackground().ignoresSafeArea()

            Form {
                if !hasLiveDive {
                    Section {
                        Text("The selected dives no longer exist.")
                            .foregroundStyle(.red)
                    }
                }
                overviewSection
                copyFromSiteSection
                siteSection
                conditionsSection
                equipmentSection
            }
            .groupedFormStyleOnMac()
            .scrollContentBackground(.hidden)
            .keepsSuggestionsAboveKeyboard()
            // Scrolling to another field ends text editing, so a focused field no longer pulls
            // the form back to it when a menu opens or a switch is turned on.
            .scrollDismissesKeyboard(.immediately)

            if let progress {
                progressCard(progress)
            }
        }
        .navigationTitle(Text(verbatim: DivePicker.diveCountText(diveIDs.count)))
        // The dives are being checked or written: no going back or swiping the sheet away.
        .navigationBarBackButtonHidden(progress != nil)
        .interactiveDismissDisabled(progress != nil)
        // macOS's close button (and its Escape shortcut) is disabled during a run too, by the
        // .disabled below, which reaches the toolbar items declared here.
        .closeSheetButtonOnMac { closeSheet() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { confirmApply() }
                    .disabled(!hasChanges || hasInvalidField || progress != nil || locatingTarget != nil
                              || !hasLiveDive)
            }
        }
        .onAppear {
            configureUnits()
            rebuildNameSuggestions(store.cachedSummaries)
            siteIndex = SiteIndex(summaries: store.cachedSummaries, excluding: UUID())
            fieldSuggestions = DiveFieldSuggestions(
                dives: store.liveDives,
                fields: [\.siteName, \.location],
                optionalFields: [\.siteCountry, \.siteBodyOfWater, \.diveOperator, \.diveMaster,
                                 \.skipper, \.boat, \.entryType, \.visibility])
        }
        .onChange(of: store.cachedSummaries) { _, newSummaries in
            rebuildNameSuggestions(newSummaries)
            siteIndex = SiteIndex(summaries: newSummaries, excluding: UUID())
            if selectedSite != nil && liveSelectedSite == nil { selectedSite = nil }
        }
        .onAppear { isShown = true }
        .onDisappear {
            isShown = false
            currentLocationTask?.cancel()
        }
        .disabled(progress != nil)
        .sheet(item: $mapTarget) { target in
            coordinatePicker(for: target)
                .standardSheetPresentation()
        }
        .alert("Edit Dives?", isPresented: Binding(
            get: { pendingApply != nil },
            set: { if !$0 { pendingApply = nil } }
        ), presenting: pendingApply) { pending in
            Button("Cancel", role: .cancel) {}
            Button("Apply") { apply(pending.edit) }
        } message: { pending in
            Text(verbatim: confirmationMessage(changing: pending.count, of: pending.total))
        }
        .alert("No Changes", isPresented: $showNoChange) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("None of the selected dives would change.")
        }
        .alert("Location Unavailable", isPresented: Binding(
            get: { currentLocationFailure != nil },
            set: { if !$0 { currentLocationFailure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            if currentLocationFailure == .denied {
                Text("BlueDive doesn't have access to your location. Allow it in Privacy & Security → Location Services.")
            } else {
                Text("Your current position couldn't be determined accurately enough. Try again outdoors, or pick the position on the map.")
            }
        }
    }

    // MARK: Field rows

    /// A field's switch, then its editor while it is on.
    @ViewBuilder
    private func fieldToggle<Editor: View>(_ title: LocalizedStringKey, icon: String, color: Color,
                                           isOn: Binding<Bool>,
                                           @ViewBuilder editor: () -> Editor) -> some View {
        Toggle(isOn: isOn.animation()) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 24)
                Text(title)
            }
        }
        .fullWidthSwitch()
        if isOn.wrappedValue {
            editor()
        }
    }

    private func textField(_ title: LocalizedStringKey, icon: String, color: Color,
                           field: Binding<BulkField<String>>, suggestions: [String]) -> some View {
        fieldToggle(title, icon: icon, color: color, isOn: field.isOn) {
            AutocompleteMenuTextField(label: title, text: field.value, icon: "pencil",
                                      color: .secondary, suggestions: suggestions)
        }
    }

    /// A choice field's rows. It starts with nothing chosen (Apply stays disabled), so turning it
    /// on never clears the dives' values by itself: clearing them is the explicit Clear choice.
    @ViewBuilder
    private func optionPicker(_ title: LocalizedStringKey, icon: String, color: Color,
                              field: Binding<BulkField<String?>>, options: [String],
                              optionLabel: @escaping (String) -> String) -> some View {
        fieldToggle(title, icon: icon, color: color, isOn: field.isOn) {
            Picker("New Value", selection: field.value) {
                choiceBaseOptions
                ForEach(options, id: \.self) { option in
                    Text(verbatim: optionLabel(option)).tag(Optional(option))
                }
            }
            choicePrompt(field.wrappedValue)
        }
    }

    /// The first two options of every choice field: nothing chosen yet, and Clear.
    @ViewBuilder
    private var choiceBaseOptions: some View {
        Text("Choose…").tag(String?.none)
        Text("Clear").tag(Optional(""))
    }

    /// Shown while a choice field is on with nothing chosen (Apply stays disabled meanwhile).
    @ViewBuilder
    private func choicePrompt(_ field: BulkField<String?>) -> some View {
        if field.value == nil {
            fieldCaption(Text("Choose a value, or Clear."), isError: true)
        }
    }

    // MARK: Overview

    /// The Overview tab, grouped as Edit Overview groups it: Diver, Operator, Buddies, Weight,
    /// Type & Rating, Tags (its date, time and manual-dive cards have no bulk field). Only cards
    /// grouping several fields show the editor's header: a single field's card would repeat the
    /// name its switch row already shows (on screen and for VoiceOver).
    @ViewBuilder
    private var overviewSection: some View {
        Section {
            fieldToggle("Diver", icon: "person", color: .cyan, isOn: $values.diver.isOn) {
                AutocompleteMenuTextField(label: "Diver", text: $values.diver.value, icon: "pencil",
                                          color: .secondary, suggestions: store.cachedUniqueDivers)
            }
        } header: {
            VStack(alignment: .leading, spacing: 14) {
                Text("Turn on a field to change it on every selected dive. Fields left off keep each dive's own value. A text field turned on and left empty is cleared; numbers and GPS coordinates use Clear.")
                    .font(.footnote)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
                tabTitle(.menu)
            }
        } footer: {
            if diver.isOn && autoSequenceEnabled {
                Text("Dive numbers and surface intervals are recalculated for the new diver and for the divers the dives are moved from. Dives without a diver are numbered as one group.")
            }
        }
        Section {
            textField("Dive Center", icon: "building.2", color: .blue, field: $values.diveCenter,
                      suggestions: fieldSuggestions[\Dive.diveOperator])
            textField("Guide/Instructor", icon: "person.badge.shield.checkmark", color: .teal, field: $values.guide,
                      suggestions: fieldSuggestions[\Dive.diveMaster])
            textField("Captain", icon: "person.fill.turn.right", color: .indigo, field: $values.captain,
                      suggestions: fieldSuggestions[\Dive.skipper])
            textField("Boat", icon: "ferry", color: .mint, field: $values.boat,
                      suggestions: fieldSuggestions[\Dive.boat])
            textField("Entry Type", icon: "arrow.down.to.line.circle", color: .yellow, field: $values.entryType,
                      suggestions: fieldSuggestions[\Dive.entryType])
        } header: {
            cardHeader("Operator", icon: "building.2", color: .teal)
        }
        Section {
            listRows(title: "Buddies", icon: "person.2", color: .green, field: $values.buddies,
                     placeholder: "Add a buddy", suggestions: buddySuggestions)
        } footer: {
            listFooter(buddies)
        }
        Section {
            numberRows("Weight (\(weight.unit.symbol))", plainTitle: "Weights", icon: "scalemass", color: .gray, field: $values.weight)
        }
        Section {
            listRows(title: "Dive Types", icon: "list.bullet", color: .purple, field: $values.diveTypes,
                     placeholder: "Add a dive type", suggestions: diveTypeSuggestions, refusesNoneType: true)
            fieldToggle("Rating", icon: "star", color: .yellow, isOn: $values.rating.isOn) {
                ratingEditor
                if rating.value == nil {
                    fieldCaption(Text("Tap a star, or choose No Rating."), isError: true)
                } else if rating.value == 0 {
                    fieldCaption(Text("No stars clears the rating on the selected dives."))
                }
            }
        } header: {
            cardHeader("Type & Rating", icon: "star", color: .yellow)
        } footer: {
            listFooter(diveTypes)
        }
        Section {
            listRows(title: "Tags", icon: "tag", color: .pink, field: $values.tags,
                     placeholder: "Add a tag", suggestions: tagSuggestions)
        } footer: {
            listFooter(tags)
        }
    }

    /// A tab's title over its first card: larger than the cards' own headers and underlined,
    /// so the two levels read apart.
    private func tabTitle(_ tab: DiveTab) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: tab.icon)
                    .accessibilityHidden(true)
                Text(tab.localizedName)
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(tab.color)
            .textCase(nil)
            Rectangle()
                .fill(tab.color.opacity(0.5))
                .frame(height: 1)
                .accessibilityHidden(true)
        }
        // More space above a tab than between its cards, so the tabs read apart.
        .padding(.top, 28)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// A card's header, as in the tab's edit sheet; under the tab's title (`tab`) on the tab's
    /// first card.
    @ViewBuilder
    private func cardHeader(_ title: LocalizedStringKey, icon: String, color: Color,
                            tab: DiveTab? = nil) -> some View {
        if let tab {
            VStack(alignment: .leading, spacing: 14) {
                tabTitle(tab)
                MenuSectionHeader(title: title, icon: icon, color: color)
            }
        } else {
            MenuSectionHeader(title: title, icon: icon, color: color)
        }
    }

    /// The note under a name list's card while the field is on.
    @ViewBuilder
    private func listFooter(_ field: BulkListField) -> some View {
        if field.isOn {
            if field.mode == .add {
                Text("Adds these names to each dive. Names already on a dive are kept.")
            } else {
                Text("Replaces each dive's names with these. Leave it empty to clear them.")
            }
        }
    }

    /// A field's note, as a row of its own under the field's editor (red for a problem that
    /// keeps Apply disabled).
    private func fieldCaption(_ text: Text, isError: Bool = false) -> some View {
        text
            .font(.caption)
            .foregroundStyle(isError ? Color.red : Color.secondary)
    }

    /// Two Form rows: the stars, then No Rating (in its own row so a tap on the stars never
    /// reaches the button, as a List row may give its taps to a bordered button).
    @ViewBuilder
    private var ratingEditor: some View {
        let stars = rating.value ?? 0
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: star <= stars ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(star <= stars ? .yellow : .secondary)
                    // A 44 pt target per star.
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        rating.value = star == stars ? 0 : star
                    }
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("%lld star", bundle: .forAppLanguage(), value: "%lld star", comment: "Star rating button label; tapping it sets the dive rating to this many stars"), star)))
                    .accessibilityAddTraits(star <= stars ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction {
                        rating.value = star == stars ? 0 : star
                    }
            }
        }
        .frame(maxWidth: .infinity)
        // An explicit choice that clears the rating on the selected dives: drawn as a button,
        // filled once chosen, so it never reads as the current value.
        Group {
            if rating.value == 0 {
                Button("No Rating") {}
                    .buttonStyle(.borderedProminent)
                    .accessibilityAddTraits(.isSelected)
            } else {
                Button("No Rating") { rating.value = 0 }
                    .buttonStyle(.bordered)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity)
        // The separator starts at the row's leading edge, not at the centred button.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    // MARK: Lists

    /// Rebuilds the buddy, dive type and tag suggestions from the store's summaries.
    private func rebuildNameSuggestions(_ summaries: [DiveSummary]) {
        buddySuggestions = uniqueNames(summaries.flatMap { DiveNameList.split($0.buddies) })
        diveTypeSuggestions = uniqueNames(summaries.flatMap(\.diveTypes)).filter { !DiveNameList.isNoneType($0) }
        tagSuggestions = uniqueNames(summaries.flatMap(\.tags))
    }

    /// Unique regardless of case (first spelling kept), sorted.
    private func uniqueNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// A name list field's rows: its switch, then (while on) Add / Replace, the names editor and
    /// the prompt for text typed but not added (its note is the card's footer).
    @ViewBuilder
    private func listRows(title: LocalizedStringKey, icon: String, color: Color,
                          field: Binding<BulkListField>, placeholder: LocalizedStringKey,
                          suggestions: [String], refusesNoneType: Bool = false) -> some View {
        fieldToggle(title, icon: icon, color: color, isOn: field.isOn) {
            Picker("Mode", selection: field.mode) {
                Text("Add").tag(BulkListMode.add)
                Text("Replace").tag(BulkListMode.replace)
            }
            .fullWidthSegmentedPicker()
            BulkNameListEditor(names: field.names, newName: field.newName, placeholder: placeholder,
                               color: color, suggestions: suggestions, refusesNoneType: refusesNoneType)
            if field.wrappedValue.hasPendingName {
                fieldCaption(Text("Tap Add, or clear the text."), isError: true)
            }
        }
    }

    // MARK: Site Details

    private var liveSelectedSite: Dive? {
        selectedSite.flatMap { store.liveDive(id: $0.id) }
    }

    @ViewBuilder
    private var copyFromSiteSection: some View {
        if !siteIndex.all.isEmpty {
            Section {
                SiteSearchField(selection: $selectedSite,
                                recents: Array(siteIndex.byDate.lazy.filter { store.liveDive(id: $0.id) != nil }.prefix(3)),
                                allSites: siteIndex.all,
                                isLive: { store.liveDive(id: $0) != nil })
                // Recorded as Settings' Last Used choice, as in Edit Site Details.
                Toggle(isOn: Binding(
                    get: { copyGPSCoordinates },
                    set: { newValue in
                        copyGPSCoordinates = newValue
                        UserPreferences.shared.copySiteGPSLastChoice = newValue
                    })) {
                    HStack(spacing: 12) {
                        Image(systemName: "location.circle")
                            .foregroundStyle(.green)
                            .frame(width: 24)
                        Text("Include GPS Coordinates (Entry & Exit)")
                    }
                }
                .tint(.green)
                .fullWidthSwitch()
                Button {
                    if let source = liveSelectedSite {
                        applySite(from: source)
                    } else {
                        selectedSite = nil
                    }
                } label: {
                    HStack {
                        Image(systemName: "doc.on.doc")
                        Text("Copy Site Information")
                    }
                    #if os(macOS)
                    .foregroundStyle(.orange)
                    #endif
                }
                .disabled(liveSelectedSite == nil)
                // iOS does not dim an explicit colour while disabled: grey until a site is chosen.
                .foregroundStyle(liveSelectedSite == nil ? Color.secondary : Color.orange)
                .listRowButton()
            } header: {
                cardHeader("Copy from Existing Site", icon: "doc.on.doc", color: .orange, tab: .siteDetails)
            } footer: {
                Text("Turns on the site fields below and fills them with the chosen site's values. Fields the site has no value for are left as they are.")
            }
        }
    }

    /// Fills the site fields (and, when included, the altitude and GPS fields) from a site.
    /// Only the fields the site has a value for are turned on: an empty one would clear it on
    /// every selected dive. A field the previous copy filled, still as that copy left it, is turned
    /// off when this site has no value for it, so two sites are never mixed; a field the user
    /// turned on or changed is left as it is.
    private func applySite(from source: Dive) {
        withAnimation {
            let previous = copiedSiteFields
            var filled: [CopiedSiteField: String] = [:]
            /// Whether the previous copy filled `key` and the field still shows what it copied.
            func untouchedCopy(_ key: CopiedSiteField) -> Bool {
                previous[key] != nil && previous[key] == copiedText(of: key)
            }

            func copied(_ text: String?, into field: inout BulkField<String>, as key: CopiedSiteField) {
                let value = (text ?? "").trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    field = BulkField(isOn: true, value: value)
                } else if untouchedCopy(key) {
                    field = BulkField(value: "")
                }
            }
            copied(source.siteName, into: &values.siteName, as: .siteName)
            copied(source.location, into: &values.location, as: .location)
            copied(source.siteCountry, into: &values.country, as: .country)
            copied(source.siteBodyOfWater, into: &values.bodyOfWater, as: .bodyOfWater)
            func copiedChoice(_ text: String?, into field: inout BulkField<String?>, as key: CopiedSiteField) {
                let value = (text ?? "").trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    field = BulkField(isOn: true, value: value)
                } else if untouchedCopy(key) {
                    field = BulkField(value: nil)
                }
            }
            copiedChoice(source.siteWaterType, into: &values.waterType, as: .waterType)
            copiedChoice(source.siteDifficulty, into: &values.difficulty, as: .difficulty)

            var hasAltitude = false, hasEntry = false, hasExit = false
            if copyGPSCoordinates {
                // In the selected dives' unit: exact when the site uses it too, else converted as
                // Edit Site Details converts a copied altitude. Skipped while the dives' units differ.
                if let value = source.siteAltitude, altitude.mixedUnits.isEmpty {
                    let sourceUnit: DepthUnit = source.importDistanceUnit == "feet" ? .feet : .meters
                    let converted: Double
                    switch (sourceUnit, altitude.unit) {
                    case (.meters, .feet): converted = value * DepthUnit.metersToFeetFactor
                    case (.feet, .meters): converted = value / DepthUnit.metersToFeetFactor
                    default:               converted = value
                    }
                    altitude.isOn = true
                    altitude.action = .set
                    altitude.prefilled = .decimals(converted, 0)
                    altitude.text = altitude.prefilled.text
                    hasAltitude = true
                }
                if let latitude = source.siteLatitude, let longitude = source.siteLongitude,
                   NearbySiteFinder.isValidCoordinate(latitude, longitude) {
                    entryGPS.isOn = true
                    entryGPS.action = .set
                    entryGPS.setExact(latitude: latitude, longitude: longitude)
                    hasEntry = true
                }
                if let latitude = source.exitLatitude, let longitude = source.exitLongitude,
                   NearbySiteFinder.isValidCoordinate(latitude, longitude) {
                    exitGPS.isOn = true
                    exitGPS.action = .set
                    exitGPS.setExact(latitude: latitude, longitude: longitude)
                    hasExit = true
                }
            }
            if !hasAltitude && untouchedCopy(.altitude) {
                altitude.isOn = false
                altitude.text = ""
                altitude.prefilled = PrefilledDouble(value: nil, text: "")
            }
            if !hasEntry && untouchedCopy(.entryGPS) { entryGPS = BulkCoordinateField() }
            if !hasExit && untouchedCopy(.exitGPS) { exitGPS = BulkCoordinateField() }

            // Recorded as the fields show them now, to recognise them unchanged at the next copy.
            let copiedKeys: [(CopiedSiteField, Bool)] = [
                (.siteName, !source.siteName.trimmingCharacters(in: .whitespaces).isEmpty),
                (.location, !source.location.trimmingCharacters(in: .whitespaces).isEmpty),
                (.country, !(source.siteCountry ?? "").trimmingCharacters(in: .whitespaces).isEmpty),
                (.bodyOfWater, !(source.siteBodyOfWater ?? "").trimmingCharacters(in: .whitespaces).isEmpty),
                (.waterType, !(source.siteWaterType ?? "").trimmingCharacters(in: .whitespaces).isEmpty),
                (.difficulty, !(source.siteDifficulty ?? "").trimmingCharacters(in: .whitespaces).isEmpty),
                (.altitude, hasAltitude), (.entryGPS, hasEntry), (.exitGPS, hasExit)
            ]
            for (key, wasCopied) in copiedKeys where wasCopied {
                filled[key] = copiedText(of: key)
            }
            copiedSiteFields = filled
        }
    }

    /// A field's current content as one string, to tell whether it changed since a copy (nil
    /// while the field is off).
    private func copiedText(of key: CopiedSiteField) -> String? {
        switch key {
        case .siteName:    return siteName.isOn ? siteName.value : nil
        case .location:    return location.isOn ? location.value : nil
        case .country:     return country.isOn ? country.value : nil
        case .bodyOfWater: return bodyOfWater.isOn ? bodyOfWater.value : nil
        case .waterType:   return waterType.isOn ? waterType.value ?? "" : nil
        case .difficulty:  return difficulty.isOn ? difficulty.value ?? "" : nil
        case .altitude:    return altitude.isOn ? "\(altitude.action)|\(altitude.text)" : nil
        case .entryGPS:    return entryGPS.isOn ? "\(entryGPS.action)|\(entryGPS.latitudeText)|\(entryGPS.longitudeText)" : nil
        case .exitGPS:     return exitGPS.isOn ? "\(exitGPS.action)|\(exitGPS.latitudeText)|\(exitGPS.longitudeText)" : nil
        }
    }

    /// The Site Details tab after its copy card, grouped as Edit Site Details groups it:
    /// Location, Water, GPS Coordinates (Entry) with the altitude, GPS Coordinates (Exit). The
    /// GPS cards show no header: their switch rows already name them.
    @ViewBuilder
    private var siteSection: some View {
        Section {
            textField("Site Name", icon: "location", color: .cyan, field: $values.siteName,
                      suggestions: fieldSuggestions[\Dive.siteName])
            textField("Country", icon: "flag", color: .blue, field: $values.country,
                      suggestions: fieldSuggestions[\Dive.siteCountry])
            textField("Location", icon: "mappin.and.ellipse", color: .orange, field: $values.location,
                      suggestions: fieldSuggestions[\Dive.location])
            fieldToggle("Difficulty", icon: "star", color: .purple, isOn: $values.difficulty.isOn) {
                Picker("New Value", selection: $values.difficulty.value) {
                    choiceBaseOptions
                    ForEach(EditSiteDetailsView.difficultyScale, id: \.level) { item in
                        Text("\(item.level) — \(EditSiteDetailsView.difficultyText(item.label))").tag(Optional(String(item.level)))
                    }
                    // A value kept from another app, shown as is.
                    if let value = difficulty.value, !value.isEmpty,
                       !EditSiteDetailsView.difficultyScale.contains(where: { String($0.level) == value }) {
                        Text(verbatim: value).tag(Optional(value))
                    }
                }
                choicePrompt(difficulty)
            }
        } header: {
            // The tab's title goes here when there is no copy card (no site to copy from).
            cardHeader("Location", icon: "mappin.and.ellipse", color: .blue,
                       tab: siteIndex.all.isEmpty ? .siteDetails : nil)
        }
        Section {
            fieldToggle("Water Type", icon: "drop", color: .blue, isOn: $values.waterType.isOn) {
                Picker("New Value", selection: $values.waterType.value) {
                    choiceBaseOptions
                    Text("Freshwater").tag(Optional("Freshwater"))
                    Text("Saltwater").tag(Optional("Saltwater"))
                    Text("Brackish water (EN13319)").tag(Optional("EN13319"))
                    // A value kept from another app, shown as is.
                    if let value = waterType.value, !["", "Freshwater", "Saltwater", "EN13319"].contains(value) {
                        Text(verbatim: value).tag(Optional(value))
                    }
                }
                choicePrompt(waterType)
            }
            textField("Body of Water", icon: "water.waves", color: .teal, field: $values.bodyOfWater,
                      suggestions: fieldSuggestions[\Dive.siteBodyOfWater])
        } header: {
            cardHeader("Water", icon: "drop", color: .teal)
        }
        Section {
            coordinateRows(.entry)
            numberRows("Altitude (\(altitude.unit.symbol))", plainTitle: "Altitude", icon: "mountain.2", color: .brown, field: $values.altitude)
        } footer: {
            coordinateFooter(entryGPS)
        }
        Section {
            coordinateRows(.exit)
        } footer: {
            coordinateFooter(exitGPS)
        }
    }

    /// A measured value's switch, Set / Clear, and its number field. `title` includes the unit;
    /// `plainTitle` (without it) labels the field while the selected dives use different units,
    /// when it is shown greyed out with the units they use.
    @ViewBuilder
    private func numberRows<Unit: Equatable>(_ title: LocalizedStringKey, plainTitle: LocalizedStringKey,
                                             icon: String, color: Color,
                                             field: Binding<BulkNumberField<Unit>>) -> some View {
        if !field.wrappedValue.mixedUnits.isEmpty {
            Toggle(isOn: .constant(false)) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plainTitle)
                        Text(verbatim: mixedUnitsText(field.wrappedValue.mixedUnits))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .fullWidthSwitch()
            .disabled(true)
        } else {
            numberEditorRows(title, icon: icon, color: color, field: field)
        }
    }

    /// "The selected dives use different units (m and ft)."
    private func mixedUnitsText(_ symbols: [String]) -> String {
        String(format: NSLocalizedString(
            "The selected dives use different units (%@).",
            bundle: .forAppLanguage(),
            value: "The selected dives use different units (%@).",
            comment: "Edit Multiple Dives: under a greyed-out field (weight, altitude, air temperature) the selected dives store in different units; the units, e.g. kg and lb"),
               symbols.formatted(.list(type: .and).locale(locale)))
    }

    @ViewBuilder
    private func numberEditorRows<Unit: Equatable>(_ title: LocalizedStringKey, icon: String, color: Color,
                                                   field: Binding<BulkNumberField<Unit>>) -> some View {
        fieldToggle(title, icon: icon, color: color, isOn: field.isOn) {
            Picker("Mode", selection: field.action) {
                Text("Set").tag(BulkValueAction.set)
                Text("Clear").tag(BulkValueAction.clear)
            }
            .fullWidthSegmentedPicker()
            if field.wrappedValue.action == .set {
                HStack(spacing: 12) {
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    formTextField(title, text: field.text)
                        .platformKeyboardType(.decimalPad)
                        .foregroundStyle(.primary)
                    if field.wrappedValue.allowsNegative {
                        signToggleButton(for: field.text, prefilled: field.prefilled, color: color)
                    }
                    if !field.wrappedValue.text.isEmpty {
                        Button {
                            field.wrappedValue.text = ""
                        } label: {
                            ClearButtonGlyph()
                        }
                        .buttonStyle(.plain)
                    }
                }
                // Apply stays disabled meanwhile: say why.
                if field.wrappedValue.isInvalid {
                    if field.wrappedValue.text.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Enter a value, or choose Clear.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if field.wrappedValue.value == nil {
                        Text("Enter a valid number.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else {
                        Text("Enter a number of zero or more.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    /// Literal keys per target, so Xcode extracts both.
    private func coordinateTitle(_ target: GPSTarget) -> LocalizedStringKey {
        switch target {
        case .entry: return "GPS Coordinates (Entry)"
        case .exit:  return "GPS Coordinates (Exit)"
        }
    }

    private func coordinateBinding(_ target: GPSTarget) -> Binding<BulkCoordinateField> {
        target == .entry ? $values.entryGPS : $values.exitGPS
    }

    /// A GPS field's rows: its switch, then (while on) Set / Clear, the ways to give the
    /// coordinates, the fields and what keeps Apply disabled (its note is the card's footer).
    @ViewBuilder
    private func coordinateRows(_ target: GPSTarget) -> some View {
        let field = coordinateBinding(target)
        fieldToggle(coordinateTitle(target), icon: "location.circle", color: .green, isOn: field.isOn) {
                Picker("Mode", selection: field.action) {
                    Text("Set").tag(BulkValueAction.set)
                    Text("Clear").tag(BulkValueAction.clear)
                }
                .fullWidthSegmentedPicker()
                if field.wrappedValue.action == .set {
                    gpsActionRow("Pick on Map", icon: "mappin.and.ellipse") { mapTarget = target }
                    gpsActionRow("Use Current Location", icon: "location", enabled: locatingTarget == nil,
                                 isBusy: locatingTarget == target) { fetchCurrentLocation(for: target) }
                    if target == .exit {
                        // Only from coordinates the entry field will actually set (not hidden ones
                        // left in a field turned off or switched to Clear).
                        gpsActionRow("Same as Entry", icon: "arrow.turn.right.up",
                                     enabled: entryGPS.isOn && entryGPS.action == .set
                                        && entryGPS.coordinate != nil) {
                            exitGPS.prefilledLatitude = PrefilledDouble(value: entryGPS.latitude, text: entryGPS.latitudeText)
                            exitGPS.prefilledLongitude = PrefilledDouble(value: entryGPS.longitude, text: entryGPS.longitudeText)
                            exitGPS.latitudeText = entryGPS.latitudeText
                            exitGPS.longitudeText = entryGPS.longitudeText
                        }
                    }
                    coordinateRow("Latitude", icon: "arrow.up.arrow.down",
                                  text: field.latitudeText, prefilled: field.prefilledLatitude)
                    coordinateRow("Longitude", icon: "arrow.left.arrow.right",
                                  text: field.longitudeText, prefilled: field.prefilledLongitude)
                    Toggle(isOn: field.onlyDivesWithout) {
                        Text("Only Dives Without Coordinates")
                    }
                    .fullWidthSwitch()
                    if field.wrappedValue.isInvalid {
                        fieldCaption(coordinateProblem(field.wrappedValue), isError: true)
                    }
                }
            }
    }

    /// The note under a GPS card while its field sets coordinates.
    @ViewBuilder
    private func coordinateFooter(_ field: BulkCoordinateField) -> some View {
        if field.isOn && field.action == .set {
            if field.onlyDivesWithout {
                Text("Dives that already have these coordinates, for example from their dive computer, keep them.")
            } else {
                Text("Replaces these coordinates on every selected dive, including those recorded by a dive computer.")
            }
        }
    }

    /// Why a GPS field turned on with Set cannot be applied (Apply stays disabled meanwhile).
    private func coordinateProblem(_ field: BulkCoordinateField) -> Text {
        let isBlank = { (text: String) in text.trimmingCharacters(in: .whitespaces).isEmpty }
        if isBlank(field.latitudeText) || isBlank(field.longitudeText) {
            return Text("Enter a value, or choose Clear.")
        }
        guard let latitude = field.latitude, let longitude = field.longitude else {
            return Text("Enter a valid number.")
        }
        if latitude == 0 && longitude == 0 {
            return Text("0, 0 marks a missing position. Enter the dive site's coordinates.")
        }
        return Text("Latitude must be between −90 and 90, and longitude between −180 and 180.")
    }

    private func coordinateRow(_ title: LocalizedStringKey, icon: String, text: Binding<String>,
                               prefilled: Binding<PrefilledDouble>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.green)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(.primary)
            formTextField(title, text: text)
                .platformKeyboardType(.decimalPad)
                .foregroundStyle(.primary)
            signToggleButton(for: text, prefilled: prefilled, color: .green)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    ClearButtonGlyph()
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A full-width GPS action row, as in Edit Site Details.
    private func gpsActionRow(_ title: LocalizedStringKey, icon: String, enabled: Bool = true,
                              isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(enabled ? .blue : .secondary)
                    .frame(width: 24)
                Text(title)
                    .foregroundStyle(enabled ? .blue : .secondary)
                Spacer()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityValue(isBusy ? Text("Locating…") : Text(verbatim: ""))
    }

    /// The entry or exit picker, fixed for the presentation (it does not change while closing).
    @ViewBuilder
    private func coordinatePicker(for target: GPSTarget) -> some View {
        switch target {
        case .entry:
            CoordinatePickerView(
                navigationTitle: "Set Entry Coordinates",
                existingCoordinate: entryGPS.coordinate,
                pinIcon: "arrow.down",
                pinColor: .green,
                secondaryCoordinate: exitGPS.coordinate,
                secondaryIcon: "arrow.up",
                secondaryLabel: "Exit",
                secondaryColor: .orange
            ) { coordinate in
                entryGPS.setExact(latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
        case .exit:
            CoordinatePickerView(
                navigationTitle: "Set Exit Coordinates",
                existingCoordinate: exitGPS.coordinate,
                pinIcon: "arrow.up",
                pinColor: .orange,
                secondaryCoordinate: entryGPS.coordinate,
                secondaryIcon: "arrow.down",
                secondaryLabel: "Entry",
                secondaryColor: .green
            ) { coordinate in
                exitGPS.setExact(latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
        }
    }

    private func fetchCurrentLocation(for target: GPSTarget) {
        guard locatingTarget == nil else { return }
        locatingTarget = target
        currentLocationTask = Task {
            defer {
                locatingTarget = nil
                currentLocationTask = nil
            }
            do {
                let coordinate = try await CurrentLocationFetcher.fetch()
                switch target {
                case .entry: entryGPS.setExact(latitude: coordinate.latitude, longitude: coordinate.longitude)
                case .exit:  exitGPS.setExact(latitude: coordinate.latitude, longitude: coordinate.longitude)
                }
            } catch is CancellationError {
                // The page closed during the lookup: nothing to fill or report.
            } catch let failure as CurrentLocationFetcher.Failure {
                currentLocationFailure = failure
            } catch {
                currentLocationFailure = .unavailable
            }
        }
    }

    // MARK: Conditions

    /// The Conditions tab, grouped as Edit Conditions groups it: Temperatures (air), Weather & Sea,
    /// Visibility (its online weather and tide cards have no bulk field). Only Weather & Sea,
    /// which groups several fields, shows the editor's header.
    @ViewBuilder
    private var conditionsSection: some View {
        Section {
            numberRows("Air Temp. (\(airTemperature.unit.symbol))", plainTitle: "Air Temp.", icon: "thermometer.medium", color: .orange,
                       field: $values.airTemperature)
        } header: {
            tabTitle(.conditions)
        }
        Section {
            optionPicker("Weather", icon: "cloud.sun", color: .blue, field: $values.weather,
                         options: DiveConditionOptions.weather) { DiveConditionOptions.localizedWeather($0) }
            optionPicker("Wind", icon: "wind", color: .blue, field: $values.wind,
                         options: DiveConditionOptions.wind) { DiveConditionOptions.localizedWind($0) }
            optionPicker("Wind Direction", icon: "location.north", color: .blue, field: $values.windDirection,
                         options: DiveConditionOptions.windDirection) { DiveConditionOptions.localizedWindDirection($0) }
            optionPicker("Surface", icon: "water.waves", color: .blue, field: $values.surface,
                         options: DiveConditionOptions.surface) { DiveConditionOptions.localizedSurface($0) }
            optionPicker("Current", icon: "arrow.right.arrow.left", color: .blue, field: $values.current,
                         options: DiveConditionOptions.current) { DiveConditionOptions.localizedCurrent($0) }
        } header: {
            cardHeader("Weather & Sea", icon: "cloud.sun", color: .blue)
        }
        Section {
            textField("Visibility", icon: "eye", color: .green, field: $values.visibility,
                      suggestions: fieldSuggestions[\Dive.visibility])
        }
    }

    // MARK: Equipment

    /// The checked items among the listed (active) gear: only what the user can see is applied.
    private var checkedGear: [Gear] {
        allGear.filter {
            !$0.isDeleted && $0.modelContext != nil && !$0.isInactive
                && selectedGearIDs.contains($0.persistentModelID)
        }
    }

    /// Active gear, by category, as Edit Equipment offers it.
    private var gearSections: [(key: String, items: [Gear])] {
        let active = allGear
            .filter { !$0.isDeleted && $0.modelContext != nil && !$0.isInactive }
            .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
        return gearCategorySections(active, locale: locale)
    }

    /// The Equipment tab: the field's card, then (while on) Edit Equipment's Quick Add card for
    /// gear groups and the gear by category, or an empty state when there is no active gear.
    /// Quick Add follows the field's switch here (Edit Equipment shows it first): it only acts
    /// while the field is on.
    @ViewBuilder
    private var equipmentSection: some View {
        Section {
            fieldToggle("Equipment Used", icon: "wrench.and.screwdriver", color: DiveTab.equipment.color,
                        isOn: $values.gearIsOn) {
                Picker("Mode", selection: $values.gearMode) {
                    Text("Add").tag(BulkListMode.add)
                    Text("Replace").tag(BulkListMode.replace)
                }
                .fullWidthSegmentedPicker()
            }
        } header: {
            tabTitle(.equipment)
        } footer: {
            if gearIsOn {
                if gearMode == .add {
                    Text("Adds the checked items to each dive. Items already on a dive are kept.")
                } else {
                    Text("Replaces each dive's equipment with the checked items. Inactive items already on a dive are kept. Check none to clear the others.")
                }
            }
        }
        if gearIsOn {
            if !gearGroups.isEmpty {
                Section {
                    // As Edit Equipment's Quick Add: a group is chosen, then checked with the button.
                    Picker("Gear Group", selection: $selectedGroupID) {
                        Text("Select a gear group...").tag(PersistentIdentifier?.none)
                        ForEach(gearGroups) { group in
                            Text(verbatim: "\(group.name) (\(Double(group.gearCount).localizedString(decimals: 0)))")
                                .tag(Optional(group.persistentModelID))
                        }
                    }
                    .tint(DiveTab.equipment.color)
                    Button {
                        if let group = selectedGroup { checkActiveItems(of: group) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "tray.2")
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text("Apply Gear Group")
                        }
                        // Inside the label: on macOS the row button style colours the label with
                        // the accent colour otherwise.
                        .foregroundStyle(selectedGroup != nil ? DiveTab.equipment.color : Color.secondary)
                    }
                    .disabled(selectedGroup == nil)
                    .listRowButton()
                } header: {
                    cardHeader("Quick Add", icon: "bolt", color: DiveTab.equipment.color)
                } footer: {
                    Text("Checks the group's active items below.")
                }
            }
            if gearSections.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No Equipment Available")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text("You have no active equipment. Add it in the Equipment tab first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(gearSections, id: \.key) { section in
                    Section {
                        ForEach(section.items) { gear in
                            gearRow(gear)
                        }
                    } header: {
                        GearCategorySectionTitle(key: section.key)
                    }
                }
            }
        }
    }

    /// The gear group chosen in the picker, nil when none is (or it was deleted meanwhile).
    private var selectedGroup: GearGroup? {
        guard let id = selectedGroupID else { return nil }
        return gearGroups.first { $0.persistentModelID == id }
    }

    /// Checks the group's active items: inactive gear is not listed here, so it could not be
    /// seen or unchecked.
    private func checkActiveItems(of group: GearGroup) {
        for item in activeItems(of: group) {
            selectedGearIDs.insert(item.persistentModelID)
        }
    }

    /// A group's items that can be checked here: live and active. (The picker shows the group's
    /// full count, as Edit Equipment does; its footer says only active items are checked.)
    private func activeItems(of group: GearGroup) -> [Gear] {
        guard !group.isDeleted, group.modelContext != nil else { return [] }
        return (group.gear ?? []).filter { !$0.isDeleted && $0.modelContext != nil && !$0.isInactive }
    }

    private func gearRow(_ gear: Gear) -> some View {
        let id = gear.persistentModelID
        let isSelected = selectedGearIDs.contains(id)
        return Button {
            if isSelected {
                selectedGearIDs.remove(id)
            } else {
                selectedGearIDs.insert(id)
            }
        } label: {
            HStack(spacing: 12) {
                GearRow(gear: gear, allowsOneLine: false)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? DiveTab.equipment.color : Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .listRowButton()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Apply

    private var hasInvalidField: Bool {
        entryGPS.isInvalid || exitGPS.isInvalid || altitude.isInvalid || weight.isInvalid
            || airTemperature.isInvalid
            || buddies.hasPendingName || diveTypes.hasPendingName || tags.hasPendingName
            || (rating.isOn && rating.value == nil)
            || hasUnchosenChoice
    }

    private var hasChanges: Bool {
        let edit = makeEdit()
        let anyText = [edit.diverName, edit.entryType, edit.diveOperator, edit.diveMaster, edit.skipper, edit.boat,
                       edit.siteName, edit.location, edit.siteCountry, edit.siteBodyOfWater,
                       edit.siteWaterType, edit.siteDifficulty, edit.weather, edit.surfaceConditions,
                       edit.wind, edit.windDirection, edit.current, edit.visibility]
            .contains { $0 != nil }
        let anyList = [buddies, diveTypes, tags].contains { $0.isOn && !$0.isEmptyAdd }
        let anyGear = gearIsOn && !(gearMode == .add && checkedGear.isEmpty)
        return anyText || anyList || anyGear || edit.rating != nil
            || entryGPS.isOn || exitGPS.isOn || altitude.isOn || weight.isOn || airTemperature.isOn
    }


    /// The choice fields turned on with nothing chosen yet.
    private var hasUnchosenChoice: Bool {
        [difficulty, waterType, weather, wind, windDirection, surface, current]
            .contains { $0.isOn && $0.value == nil }
    }

    private func makeEdit() -> BulkDiveEdit {
        values.makeEdit(checkedGear: checkedGear)
    }

    /// Gives each measured field the unit the selected dives store it in, or makes it
    /// unavailable when they use different units, so a typed value is stored as typed.
    private func configureUnits() {
        let dives = liveDives
        altitude.configure(units: dives.map { $0.importDistanceUnit == "feet" ? DepthUnit.feet : .meters },
                           symbol: \.symbol)
        weight.configure(units: dives.map(\.storedWeightUnit), symbol: \.symbol)
        airTemperature.configure(units: dives.map(\.storedTemperatureUnit), symbol: \.symbol)
    }

    /// The selected dives that can still be read (a dive deleted meanwhile is skipped).
    private var liveDives: [Dive] {
        diveIDs.compactMap { store.liveDive(id: $0) }
    }

    /// Worded for one dive, every selected dive, or some of them, so each language can agree
    /// the verb with the number.
    private func confirmationMessage(changing count: Int, of total: Int) -> String {
        let formattedTotal = Double(total).localizedString(decimals: 0)
        if count == total && total == 1 {
            return NSLocalizedString("The selected dive will be changed. This cannot be undone.",
                                     bundle: .forAppLanguage(),
                                     value: "The selected dive will be changed. This cannot be undone.",
                                     comment: "Edit Multiple Dives confirmation when one dive is selected and changes")
        } else if count == total {
            return String(format: NSLocalizedString("All %@ selected dives will be changed. This cannot be undone.",
                                                    bundle: .forAppLanguage(),
                                                    value: "All %@ selected dives will be changed. This cannot be undone.",
                                                    comment: "Edit Multiple Dives confirmation when every selected dive changes; the number of dives (formatted)"),
                          formattedTotal)
        } else if count == 1 {
            return String(format: NSLocalizedString("One of the %@ selected dives will be changed. This cannot be undone.",
                                                    bundle: .forAppLanguage(),
                                                    value: "One of the %@ selected dives will be changed. This cannot be undone.",
                                                    comment: "Edit Multiple Dives confirmation when only one of the selected dives changes; the number selected (formatted)"),
                          formattedTotal)
        } else {
            return String(format: NSLocalizedString(
                "%1$@ of the %2$@ selected dives will be changed. This cannot be undone.",
                bundle: .forAppLanguage(),
                value: "%1$@ of the %2$@ selected dives will be changed. This cannot be undone.",
                comment: "Edit Multiple Dives confirmation: how many of the selected dives the edit changes, then how many are selected (formatted numbers)"),
                Double(count).localizedString(decimals: 0), formattedTotal)
        }
    }

    /// Dives checked or updated between two progress updates (and saves, when updating).
    private static let batchSize = 100

    /// Whether a selected dive can still be edited (not deleted meanwhile).
    private var hasLiveDive: Bool {
        diveIDs.contains { store.liveDive(id: $0) != nil }
    }

    /// Counts the dives the edit changes, in batches so the progress shows, then asks to confirm.
    private func confirmApply() {
        let edit = makeEdit()
        let ids = diveIDs
        // Read before the first await: the page may be rebuilt during the run.
        let store = store
        progress = BulkProgress(phase: .checking, done: 0, total: ids.count)
        Task {
            var count = 0
            var total = 0
            for (index, id) in ids.enumerated() {
                // Resolved one at a time: a dive deleted meanwhile (another device) is skipped.
                if let dive = store.liveDive(id: id) {
                    total += 1
                    if edit.apply(to: dive, dryRun: true) { count += 1 }
                }
                if (index + 1).isMultiple(of: Self.batchSize) {
                    progress?.done = index + 1
                    // Lets the progress draw between batches.
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            progress = nil
            if count == 0 {
                showNoChange = true
            } else {
                pendingApply = PendingApply(count: count, total: total, edit: edit)
            }
        }
    }

    /// Writes the confirmed edit in batches, saving after each, with the progress shown; then
    /// rebuilds the list once and, when the diver changed, renumbers the divers involved.
    private func apply(_ edit: BulkDiveEdit) {
        let ids = diveIDs
        // Read before the first await: the page may be rebuilt during the run.
        let store = store
        let context = modelContext
        let autoSequence = autoSequenceEnabled
        let close = closeSheet
        progress = BulkProgress(phase: .updating, done: 0, total: ids.count)
        Task {
            /// The divers dives were moved away from, whose numbering changes too.
            var formerDivers = Set<String>()
            for (index, id) in ids.enumerated() {
                if let dive = store.liveDive(id: id) {
                    let originalDiver = dive.diverName
                    if edit.apply(to: dive), dive.diverName != originalDiver {
                        formerDivers.insert(originalDiver)
                    }
                }
                if (index + 1).isMultiple(of: Self.batchSize) {
                    try? context.save()
                    progress?.done = index + 1
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            try? context.save()
            // One rebuild for the batch: the diver and site fields change list rows, grouping and
            // filter membership.
            store.commitListRebuild()
            // As Move Dive: each pass renumbers the new diver's dives and a former diver's, and
            // recalculates their surface intervals, when Auto Sequence is on.
            // (A former diver is never the new one: a dive is listed only when its name changed.)
            if autoSequence, let newDiver = edit.diverName {
                let formers = formerDivers.sorted()
                if let first = formers.first {
                    store.recalcSequencesInBackground(container: context.container,
                                                      newDiverName: newDiver, originalDiverName: first)
                    for former in formers.dropFirst() {
                        store.recalcSequencesInBackground(container: context.container,
                                                          newDiverName: former, originalDiverName: former)
                    }
                }
            }
            progress = nil
            if isShown { close() }
        }
    }

    /// The progress card shown over the page while the dives are checked or updated.
    private func progressCard(_ progress: BulkProgress) -> some View {
        let done = Double(progress.done).localizedString(decimals: 0)
        let total = Double(progress.total).localizedString(decimals: 0)
        let label: String
        switch progress.phase {
        case .checking:
            label = String(format: NSLocalizedString("Checking %1$@ of %2$@ dives…", bundle: .forAppLanguage(),
                                                     value: "Checking %1$@ of %2$@ dives…",
                                                     comment: "Edit Multiple Dives progress while counting the dives the edit changes: dives checked, then dives selected (formatted numbers)"),
                           done, total)
        case .updating:
            label = String(format: NSLocalizedString("Updating %1$@ of %2$@ dives…", bundle: .forAppLanguage(),
                                                     value: "Updating %1$@ of %2$@ dives…",
                                                     comment: "Edit Multiple Dives progress while writing the edit: dives processed, then dives selected (formatted numbers)"),
                           done, total)
        }
        return VStack(spacing: 12) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
            Text(verbatim: label)
                .font(.subheadline)
                .monospacedDigit()
        }
        .padding(20)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding()
        .accessibilityElement(children: .combine)
    }
}

/// A counted edit waiting for the user's confirmation.
private struct PendingApply {
    let count: Int
    /// The selected dives still present when counted (one deleted since Next is not counted).
    let total: Int
    let edit: BulkDiveEdit
}

/// A field Copy Site Information can fill.
nonisolated enum CopiedSiteField: Hashable {
    case siteName, location, country, bodyOfWater, waterType, difficulty, altitude, entryGPS, exitGPS
}

/// The progress of checking or updating the selected dives.
private struct BulkProgress {
    enum Phase { case checking, updating }
    var phase: Phase
    var done: Int
    var total: Int
}

// MARK: - Name List Editor

/// The names a list field sets or adds: chips with a remove button, a text field with
/// suggestions from the logbook, and an Add button.
private struct BulkNameListEditor: View {
    @Binding var names: [String]
    @Binding var newName: String
    let placeholder: LocalizedStringKey
    let color: Color
    let suggestions: [String]
    /// Dive types: the dive editor's "None" placeholder is never added, as in the dive editor.
    var refusesNoneType = false

    @FocusState private var isFocused: Bool
    /// Identifies this field for `keepsSuggestionsAboveKeyboard`.
    @State private var scrollID = UUID()

    private var filteredSuggestions: [String] {
        guard !newName.isEmpty else { return [] }
        return suggestions.filter { name in
            name.localizedCaseInsensitiveContains(newName) && name.lowercased() != newName.lowercased()
                && !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
        }
    }

    private func add(_ name: String) {
        if refusesNoneType && DiveNameList.isNoneType(name) {
            newName = ""
            return
        }
        withAnimation {
            names = DiveNameList.adding([name], to: names)
            newName = ""
        }
    }

    var body: some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(names.chunked(into: 3), id: \.self) { chunk in
                    HStack(spacing: 8) {
                        ForEach(chunk, id: \.self) { name in
                            HStack(spacing: 6) {
                                Text(verbatim: name)
                                    .font(.subheadline)
                                Button {
                                    withAnimation { names.removeAll { $0 == name } }
                                } label: {
                                    TapTargetInset(top: 10, leading: 6, bottom: 10, trailing: 16) {
                                        Image(systemName: "xmark.circle")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Remove %@", bundle: .forAppLanguage(), value: "Remove %@", comment: "Accessibility label for a button that removes a filter chip, naming the specific value it removes"), name)))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(color.opacity(0.15))
                            .foregroundStyle(color)
                            .cornerRadius(16)
                        }
                    }
                }
            }
        }
        let matches = filteredSuggestions
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .foregroundStyle(color)
                formTextField(placeholder, text: $newName)
                    .autocorrectionDisabled()
                    .foregroundStyle(.primary)
                    .focused($isFocused)
                    .onSubmit { add(newName) }
                if !newName.isEmpty {
                    Button {
                        newName = ""
                    } label: {
                        ClearButtonGlyph()
                    }
                    .buttonStyle(.plain)
                }
                Button("Add") { add(newName) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(newName.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : color)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !matches.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(matches.prefix(5), id: \.self) { suggestion in
                        Button {
                            add(suggestion)
                        } label: {
                            Text(verbatim: suggestion)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(Color.primary.opacity(0.05))
                        .cornerRadius(4)
                    }
                }
                .padding(.leading, 28)
                .padding(.top, 4)
            }
        }
        .revealsSuggestionsAboveKeyboard(id: scrollID, isFocused: isFocused,
                                         showsSuggestions: !matches.isEmpty, text: newName)
    }
}
