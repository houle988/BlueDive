import SwiftUI
import SwiftData

/// The Marine Life tab: the species seen on the dives and the species catalogue.
struct MarineLifeView: View {
    @Environment(DiveStore.self) private var store
    /// Shows the Dives tab, after "View dives" set the list's marine life filter.
    @Environment(\.showDiveList) private var showDiveList
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @AppStorage(DiverFilter.storageKey) private var selectedDiver: String = ""
    @Query(sort: \Species.commonName) private var catalogue: [Species]
    @State private var prefs = UserPreferences.shared

    @State private var appeared = false
    @State private var statsReady = false
    /// The tab is shown. A tab stays loaded after its first visit: the statistics are
    /// recomputed only while it is shown (and when it is shown again, if anything changed).
    @State private var isShown = false
    /// Catalogue species opened from the list, shown in a sheet.
    @State private var shownSpecies: Species?
    /// Sightings not in the catalogue, shown in a sheet like a catalogue species.
    @State private var shownUnlinkedSpecies: SpeciesAggregate?
    /// The catalogue species whose row was swiped to delete, until confirmed.
    @State private var speciesToDelete: SpeciesDeletionRequest?
    /// The name not in the catalogue whose row was swiped to delete its sightings, until
    /// confirmed.
    @State private var unlinkedSightingsToDelete: SpeciesCatalog.SightingDeletion?
    /// Whether the species rows show their one-line version (wide window: macOS, iPad at regular
    /// width), reported by the rows; the pinned column header is shown only then. Starts
    /// one-line: the main window opens maximized.
    @State private var speciesListLayout = OneLineRowsLayout()
    /// Wide-window layouts (macOS; iPad at regular width): see `WideWindowLayout`.
    private var wideWindow = WideWindowLayout()

    // Cached aggregates
    @State private var cachedSpecies: [SpeciesAggregate] = []
    /// Distinct names recorded on the dives shown (the selected diver's) that are no
    /// catalogue species.
    @State private var cachedNotInCatalogueCount = 0
    @State private var cachedTotalSpecies: Int = 0
    @State private var cachedTotalSightings: Int = 0
    @State private var cachedDivesWithLife: Int = 0

    @State private var searchText: String = ""
    /// Shows the species in one section per category ("Group by Category" in the filter sheet),
    /// starting as Settings → Appearance & Language says (`initialGroupSpeciesByCategory`), applied
    /// on the first appearance (`didApplyStartGrouping`).
    @State private var groupByCategory = false
    /// The Settings choice was applied. Read in `onAppear`, not as the state's initial value: that
    /// is evaluated in `MainTabView`'s body, which would then observe the setting and be redrawn
    /// whenever it changes in Settings.
    @State private var didApplyStartGrouping = false
    /// Category sections collapsed while grouped (stored category, "" for none), for this
    /// window while it is open.
    @State private var collapsedCategories: Set<String> = []
    /// Stored category value to show only ("" = all categories).
    @State private var categoryFilter: String = ""
    /// Shows the species outside `categoryFilter` instead (those with no category included).
    @State private var categoryNegate = false
    /// Shows only the catalogue species not linked to iNaturalist yet.
    @State private var notLinkedFilter = false
    /// Only species whose scientific name is a former one (`SpeciesAggregate.currentName`).
    @State private var formerNameFilter = false
    /// iNaturalist taxon to show only, as "rank|name" ("" = all), e.g. "family|Nephropidae".
    @State private var taxonFilter: String = ""
    /// Shows the species outside `taxonFilter` instead, including those with no iNaturalist
    /// classification and sightings not linked to the catalogue.
    @State private var taxonNegate = false
    @State private var showAddSpecies = false
    @State private var showFilterSheet = false
    @State private var buildPlan: SpeciesCatalog.BuildPlan?
    @State private var buildResult: (created: Int, linked: Int)?
    @State private var speciesProposals: [SpeciesPhotoProposal] = []
    @State private var showNoSpeciesInPhotos = false
    /// Catalogue export or import asked for in the "…" menu (`speciesCatalogTransfer`).
    @State private var transferRequest: SpeciesTransferRequest?

    /// Bumped after a catalogue action here; with `store.sightingsVersion` (sightings saved,
    /// full rebuilds) it makes the statistics recompute only when something changed.
    @State private var contentVersion = 0
    /// The statistics' inputs: sightingsVersion (any sighting saved — a quantity or
    /// species-link edit leaves the dive summaries unchanged — or a full rebuild),
    /// contentVersion (catalogue actions here), the catalogue, the diver, the language, and the
    /// names shown (`Species.displayName` follows the names language and the iNaturalist names setting).
    private var statsKey: String {
        "\(store.sightingsVersion):\(contentVersion):\(catalogueHash):\(selectedDiver):\(UserPreferences.shared.languageMode.rawValue):\(UserPreferences.shared.taxonomyNameLanguage):\(UserPreferences.shared.useINaturalistCommonNames)"
    }
    /// The inputs the shown statistics were computed for.
    @State private var computedStatsKey = ""
    /// Built once per statistics pass, not on every redraw.
    @State private var cachedNumberMap: [PersistentIdentifier: Int] = [:]
    @State private var cachedSpeciesByID: [PersistentIdentifier: Species] = [:]
    /// Group names per rank and the categories in use, rebuilt when the catalogue changes
    /// (reading a classification decodes JSON, too costly to repeat on every redraw).
    @State private var cachedTaxonNames: [String: [String]] = [:]
    /// The same group names per rank, for the species of each category ("" for none), so the
    /// filter sheet offers only the groups of the species the Category filter keeps.
    @State private var cachedTaxonNamesByCategory: [String: [String: Set<String>]] = [:]
    /// Common name of each group ("Actinopterygii" → "Ray-finned Fishes"), when known.
    @State private var cachedGroupCommonNames: [String: String] = [:]
    @State private var cachedUsedCategories: [String] = []
    /// Catalogue species in the selected taxon (empty when no taxon is selected).
    @State private var cachedTaxonSpeciesIDs: Set<PersistentIdentifier> = []

    struct SpeciesAggregate: Identifiable, Hashable {
        /// "s:<species id>" for a catalogue species, "n:<lowercased name>" for sightings not
        /// yet in the catalogue.
        let id: String
        let name: String         // common name, or the most common spelling of the sightings
        let scientificName: String?
        /// The linked taxon's scientific name when it is not `scientificName` (linked through a
        /// former name, `Species.currentTaxonName`).
        let currentName: String?
        let category: String?
        let speciesID: PersistentIdentifier?
        let entryCount: Int      // total number of sighting records
        let diveCount: Int       // number of distinct dives where seen
        let lastSeen: Date?
        let diveIDs: Set<UUID>
        let quantityCounts: [SightingQuantity: Int]  // times each range was recorded
        /// The species' other names (other, iNaturalist and stored common names) and the names
        /// its sightings were recorded with, for the search.
        let otherNames: [String]
        /// A catalogue species linked to an iNaturalist taxon.
        let isLinked: Bool
    }

    /// The selected diver has no dive. From the dive summaries, not the dives: `store.dives`
    /// can briefly hold a dive another device deleted (until the next debounced
    /// rebuild), and reading a deleted dive crashes.
    private var selectedDiverHasNoDive: Bool {
        !selectedDiver.isEmpty && !store.cachedSummaries.isEmpty
            && !store.cachedSummaries.contains { $0.diverName == selectedDiver }
    }

    /// The diver the catalogue actions (Build Catalogue from Sightings, Find Species in Photos)
    /// work on, as the tab shows it; nil for every diver.
    private var diverScope: String? { selectedDiver.isEmpty ? nil : selectedDiver }

    /// The photos with IPTC text, of the selected diver's dives only when one is selected
    /// (compared as `DiverFilter.apply` does; a photo with no dive is nobody's).
    private var photosWithIPTCInScope: [DivePhoto] {
        let photos = SpeciesPhotoMatcher.photosWithIPTC(in: modelContext)
        guard let diverScope else { return photos }
        return photos.filter { photo in
            guard let dive = photo.dive, !dive.isDeleted, dive.modelContext != nil else { return false }
            return dive.diverName.trimmingCharacters(in: .whitespaces) == diverScope
        }
    }

    /// Changes when a catalogue species is added, removed or renamed, gets other names (its
    /// save links the sightings that use them), or gets iNaturalist
    /// data (a lookup sets `inatFetchedAt`; fetching names in another language changes the
    /// size of the stored names and classification).
    private var catalogueHash: Int {
        catalogue.reduce(0) { h, species in
            (h &* 31) &+ species.id.hashValue &+ species.commonName.hashValue
                &+ (species.scientificName?.hashValue ?? 0) &+ (species.category?.hashValue ?? 0)
                &+ (species.altNames?.hashValue ?? 0)
                &+ (species.inatFetchedAt?.hashValue ?? 0)
                &+ (species.inatCommonNamesData?.count ?? 0) &* 7 &+ (species.taxonomyData?.count ?? 0)
        }
    }

    /// Ranks offered in the taxonomy filter.
    fileprivate static let filterRanks = ["class", "order", "family", "genus"]

    private var taxonFilterParts: (rank: String, name: String)? {
        let parts = taxonFilter.split(separator: "|", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// Catalogue species in the selected taxon.
    private var speciesInTaxon: [Species] {
        cachedTaxonSpeciesIDs.compactMap { liveSpecies($0) }
    }

    /// A row swiped to delete: a catalogue species asks whether its sightings go too; a name
    /// not in the catalogue asks to delete its sightings on the dives its row counts (the
    /// diver filter's). The counts are read now, when the user asks.
    private func requestDeletion(of aggregate: SpeciesAggregate) {
        let diverName = selectedDiver.isEmpty ? nil : selectedDiver
        if let id = aggregate.speciesID {
            // Deleted meanwhile (here or on another device): recompute so the row goes.
            guard let species = liveSpecies(id) else { contentVersion += 1; return }
            speciesToDelete = SpeciesDeletionRequest(species: species, diverName: selectedDiver, in: modelContext)
        } else {
            let sights = SpeciesCatalog.unlinkedSightings(named: aggregate.name, diverName: diverName, in: modelContext)
            // Deleted or linked meanwhile (e.g. on another device): recompute so the row goes.
            guard !sights.isEmpty else { contentVersion += 1; return }
            var request = SpeciesCatalog.deletionSummary(named: aggregate.name, of: sights, diverName: nil)
            request.diverScope = diverName
            unlinkedSightingsToDelete = request
        }
    }

    /// The cached species with `id`, unless it was deleted since the cache was built (here,
    /// in its page, or on another device): reading a deleted SwiftData object is unsafe, and
    /// the caches are rebuilt only when the statistics task runs again.
    private func liveSpecies(_ id: PersistentIdentifier) -> Species? {
        guard let species = cachedSpeciesByID[id], !species.isDeleted, species.modelContext != nil else { return nil }
        return species
    }

    /// Names at `rank` used by the catalogue's iNaturalist classifications, limited to the
    /// species the Category filter keeps (in the category, or outside it while excluding).
    private func taxonNames(rank: String) -> [String] {
        Self.taxonNames(rank: rank, categoryFilter: categoryFilter, categoryNegate: categoryNegate,
                        allNames: cachedTaxonNames, namesByCategory: cachedTaxonNamesByCategory)
    }

    /// `taxonNames(rank:)` from given caches, shared with the filter sheet, which keeps the
    /// caches as they were when it opened.
    fileprivate static func taxonNames(
        rank: String,
        categoryFilter: String,
        categoryNegate: Bool,
        allNames: [String: [String]],
        namesByCategory: [String: [String: Set<String>]]
    ) -> [String] {
        guard !categoryFilter.isEmpty else { return allNames[rank] ?? [] }
        var names = Set<String>()
        for (category, ranks) in namesByCategory where (category == categoryFilter) != categoryNegate {
            names.formUnion(ranks[rank] ?? [])
        }
        return names.sorted()
    }

    /// Rebuilds the taxonomy and category caches from the catalogue.
    private func rebuildCatalogueCaches() {
        var names: [String: Set<String>] = [:]
        var namesByCategory: [String: [String: Set<String>]] = [:]
        var commonNames: [String: String] = [:]
        var byID: [PersistentIdentifier: Species] = [:]
        for species in catalogue {
            byID[species.persistentModelID] = species
            let category = species.category ?? ""
            for rank in species.taxonomy where Self.filterRanks.contains(rank.rank) {
                names[rank.rank, default: []].insert(rank.name)
                namesByCategory[category, default: [:]][rank.rank, default: []].insert(rank.name)
                if commonNames[rank.name] == nil, let common = rank.commonName, !common.isEmpty {
                    commonNames[rank.name] = common
                }
            }
        }
        cachedSpeciesByID = byID
        cachedTaxonNames = names.mapValues { $0.sorted() }
        cachedTaxonNamesByCategory = namesByCategory
        cachedGroupCommonNames = commonNames
        let used = Set(catalogue.compactMap(\.category).filter { !$0.isEmpty })
        cachedUsedCategories = SpeciesCategory.allCases.map(\.storedValue).filter { used.contains($0) }
            + SpeciesCategory.customCategories(in: catalogue)
        rebuildTaxonSelection()
    }

    private func pruneDeletedSpecies() {
        let live = Set(catalogue.map(\.persistentModelID))
        cachedSpeciesByID = cachedSpeciesByID.filter { live.contains($0.key) }
        cachedTaxonSpeciesIDs.formIntersection(live)
        cachedSpecies.removeAll { aggregate in aggregate.speciesID.map { !live.contains($0) } ?? false }
    }

    /// Clears the group filter when no species the Category filter keeps is in that group,
    /// so the two filters never contradict each other (an always-empty list).
    private func clearGroupOutsideCategory() {
        guard let (rank, name) = taxonFilterParts, !taxonNames(rank: rank).contains(name) else { return }
        withAnimation { taxonFilter = "" }
    }

    private func rebuildTaxonSelection() {
        guard let (rank, name) = taxonFilterParts else { cachedTaxonSpeciesIDs = []; return }
        cachedTaxonSpeciesIDs = Set(catalogue.filter { $0.taxonName(rank: rank) == name }.map(\.persistentModelID))
    }

    /// The "not linked" filter applies only while iNaturalist lookups are on (its menu item is
    /// hidden otherwise).
    private var notLinkedFilterActive: Bool { notLinkedFilter && UserPreferences.shared.fetchTaxonomyOnline }

    /// Read once per body pass (`body`): it searches every name of every row.
    private var filteredSpecies: [SpeciesAggregate] {
        let trimmed = searchText.trimmingCharacters(in: .whitespaces)
        let taxonIDs = taxonFilterParts == nil ? nil : cachedTaxonSpeciesIDs
        // Categories whose localized name matches, looked up once per category, not per row.
        // (Every category of the rows, custom ones included.)
        let matchingCategories = trimmed.isEmpty ? [] : Set(cachedSpecies.compactMap(\.category)).filter {
            SpeciesCategory.displayName($0)?.localizedCaseInsensitiveContains(trimmed) ?? false
        }
        return cachedSpecies.filter { aggregate in
            if !categoryFilter.isEmpty {
                let inCategory = aggregate.category == categoryFilter
                if inCategory == categoryNegate { return false }
            }
            if notLinkedFilterActive, aggregate.speciesID == nil || aggregate.isLinked { return false }
            if formerNameFilter, aggregate.currentName == nil { return false }
            if let taxonIDs {
                let inTaxon = aggregate.speciesID.map { taxonIDs.contains($0) } ?? false
                if inTaxon == taxonNegate { return false }
            }
            guard !trimmed.isEmpty else { return true }
            return aggregate.name.localizedCaseInsensitiveContains(trimmed)
                || (aggregate.scientificName?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || (aggregate.currentName?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || aggregate.otherNames.contains { $0.localizedCaseInsensitiveContains(trimmed) }
                || aggregate.category.map { matchingCategories.contains($0) } ?? false
        }
    }

    /// Categories used in the catalogue, for the filter menu.
    private var usedCategories: [String] { cachedUsedCategories }


    /// - Returns: false when the pass was cancelled or superseded (nothing was published).
    private func computeStats() async -> Bool {
        typealias Accumulator = (name: String, scientific: String?, category: String?, speciesID: PersistentIdentifier?,
                                 entryCount: Int, dives: Set<UUID>, last: LatestSighting?, casings: [String: Int],
                                 qtyCounts: [SightingQuantity: Int], otherNames: Set<String>)

        // Dive numbers for the pages pushed from here, once per pass.
        let total = store.dives.count
        cachedNumberMap = Dictionary(store.dives.enumerated().map { ($0.element.persistentModelID, total - $0.offset) },
                                     uniquingKeysWith: { first, _ in first })

        // Every sighting, as plain values read from the store off the main thread, the diver
        // filter applied on the dives as stored (DiveStore.sightingValues / SightingReader).
        // Nil: a newer pass superseded this one.
        let speciesByName = SpeciesNameIndex(catalogue: catalogue).speciesIDsByKey
        guard let values = await store.sightingValues(diverName: selectedDiver.isEmpty ? nil : selectedDiver,
                                                      speciesByName: speciesByName, namesKey: catalogueHash,
                                                      container: modelContext.container),
              !Task.isCancelled else { return false }
        // Display data of each catalogue species, read once (live query results).
        var speciesInfo: [PersistentIdentifier: (id: UUID, name: String, scientific: String?, category: String?,
                                                 otherNames: Set<String>)] = [:]
        var linkedSpecies = Set<PersistentIdentifier>()
        var currentNames: [PersistentIdentifier: String] = [:]
        var pidsByID: [UUID: [PersistentIdentifier]] = [:]
        for species in catalogue {
            if species.inatTaxonID != nil { linkedSpecies.insert(species.persistentModelID) }
            if let current = species.currentTaxonName { currentNames[species.persistentModelID] = current }
            let names = Set([species.commonName] + (species.altNames ?? []) + species.inatCommonNames.values.filter { !$0.isEmpty })
            speciesInfo[species.persistentModelID] = (species.id, species.displayName, species.scientificName,
                                                      species.category, names)
            pidsByID[species.id, default: []].append(species.persistentModelID)
        }
        // Row key of each species: "s:<id>". Two species can share an id (e.g. the same file
        // imported on two devices before they synced); the others then get "s:<id>/2", … so
        // each keeps its own row and can be opened, deleted or merged.
        var keyByPID: [PersistentIdentifier: String] = [:]
        for (id, pids) in pidsByID {
            for (index, pid) in pids.sorted().enumerated() {
                keyByPID[pid] = index == 0 ? "s:\(id.uuidString)" : "s:\(id.uuidString)/\(index + 1)"
            }
        }

        var byKey: [String: Accumulator] = [:]
        var divesWithSightings = Set<PersistentIdentifier>()
        let yieldInterval = 500
        for (idx, value) in values.enumerated() {
            if idx % yieldInterval == yieldInterval - 1 {
                await Task.yield()
                if Task.isCancelled { return false }
            }
            // A linked species the catalogue does not show yet (added on another device, not
            // merged) is looked up by name, as an unlinked sighting is.
            let linked = value.speciesPID.flatMap { speciesInfo[$0] != nil ? $0 : nil }
            if let pid = linked ?? speciesByName[SpeciesCatalog.key(value.name)], let info = speciesInfo[pid] {
                let key = keyByPID[pid] ?? "s:\(info.id.uuidString)"
                var existing = byKey[key] ?? (info.name, info.scientific, info.category, pid, 0, [], nil, [:], [:], info.otherNames)
                existing.otherNames.insert(value.name)
                existing.entryCount += 1
                existing.qtyCounts[SightingQuantity.from(count: value.count), default: 0] += 1
                existing.dives.insert(value.diveID)
                existing.last = LatestSighting.latest(existing.last, value.timestamp, offset: value.importUTCOffsetSeconds)
                byKey[key] = existing
            } else {
                let key = "n:\(value.name.lowercased())"
                var existing = byKey[key] ?? (value.name, nil, nil, nil, 0, [], nil, [:], [:], [])
                existing.entryCount += 1
                existing.qtyCounts[SightingQuantity.from(count: value.count), default: 0] += 1
                existing.dives.insert(value.diveID)
                existing.last = LatestSighting.latest(existing.last, value.timestamp, offset: value.importUTCOffsetSeconds)
                let newCount = existing.casings[value.name, default: 0] + 1
                existing.casings[value.name] = newCount
                // Keep most-frequent casing as display name
                if newCount > (existing.casings[existing.name] ?? 0) {
                    existing.name = value.name
                }
                byKey[key] = existing
            }
            divesWithSightings.insert(value.divePID)
        }

        // Catalogue species not seen on any dive yet (shown when no diver is selected).
        if selectedDiver.isEmpty {
            for (pid, info) in speciesInfo {
                let key = keyByPID[pid] ?? "s:\(info.id.uuidString)"
                guard byKey[key] == nil else { continue }
                byKey[key] = (info.name, info.scientific, info.category, pid, 0, [], nil, [:], [:], info.otherNames)
            }
        }

        let aggregates: [SpeciesAggregate] = byKey.map { key, value in
            SpeciesAggregate(
                id: key,
                name: value.name,
                scientificName: value.scientific,
                currentName: value.speciesID.flatMap { currentNames[$0] },
                category: value.category,
                speciesID: value.speciesID,
                entryCount: value.entryCount,
                diveCount: value.dives.count,
                lastSeen: value.last?.calendarDate,
                diveIDs: value.dives,
                quantityCounts: value.qtyCounts,
                otherNames: value.otherNames.sorted(),
                isLinked: value.speciesID.map { linkedSpecies.contains($0) } ?? false
            )
        }
        .sorted {
            if $0.diveCount != $1.diveCount { return $0.diveCount > $1.diveCount }
            if $0.entryCount != $1.entryCount { return $0.entryCount > $1.entryCount }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        if Task.isCancelled { return false }

        // Names not in the catalogue for the banner, in the dives shown (the selected diver's,
        // as "Add to Catalogue…" converts them), by the same species rule as above.
        var namesNotInCatalogue = Set<String>()
        for (idx, value) in values.enumerated() {
            if idx % yieldInterval == yieldInterval - 1 {
                await Task.yield()
                if Task.isCancelled { return false }
            }
            let linked = value.speciesPID.flatMap { speciesInfo[$0] != nil ? $0 : nil }
            let name = SpeciesCatalog.key(value.name)
            if !name.isEmpty, (linked ?? speciesByName[name]) == nil { namesNotInCatalogue.insert(name) }
        }

        cachedNotInCatalogueCount = namesNotInCatalogue.count
        cachedSpecies = aggregates
        // Species actually seen: catalogue species never recorded on a dive are listed, not counted.
        cachedTotalSpecies = aggregates.filter { $0.entryCount > 0 }.count
        cachedTotalSightings = values.count
        cachedDivesWithLife = divesWithSightings.count
        statsReady = true
        return true
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Group {
                if selectedDiverHasNoDive {
                    NoEntriesForDiverView(
                        title: DiverFilter.noDivesTitle(for: selectedDiver),
                        description: DiverFilter.noDivesDescription(for: selectedDiver)
                    )
                } else if !statsReady {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if cachedSpecies.isEmpty {
                    ContentUnavailableView("No marine life recorded", systemImage: "fish")
                        #if os(macOS)
                        // macOS sizes ContentUnavailableView to its content; fill the tab so the
                        // Group's AppBackground covers the whole window, as on iOS.
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        #endif
                } else {
                    // Filtered once per body pass: it searches every name of every row.
                    let filteredSpecies = filteredSpecies
                    if filteredSpecies.isEmpty {
                        // In place of the list, as the Dives and Equipment tabs' "no results".
                        noMatchesView
                            #if os(macOS)
                            // macOS sizes ContentUnavailableView to its content; fill the tab so the
                            // Group's AppBackground covers the whole window, as on iOS.
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            #endif
                    } else {
                        // Laid out like the Equipment tab: the statistics as a chip row, the
                        // banners, then the species rows (with the Dives and Equipment row
                        // background). A List (not a ScrollView) so species rows get the system
                        // swipe to delete on every version, with touch, trackpad and mouse.
                        List {
                            // On the tab background, without side insets (as Equipment's chip row), so
                            // they line up with the species card.
                            listSectionOnIOS {
                                statsChipRow
                                    .clearListRow()
                                    .listRowInsets(EdgeInsets())

                                if let (rank, name) = taxonFilterParts {
                                    taxonFilterBanner(rank: rank, name: name)
                                        #if os(macOS)
                                        // The chip row's spacing under it too: macOS ignores vertical
                                        // row insets (iOS gets it from bannerRowInsets).
                                        .padding(.bottom, 4)
                                        #endif
                                        .clearListRow()
                                        .listRowInsets(Self.bannerRowInsets)
                                }

                                // Names of sightings not in the catalogue (imported, or recorded before
                                // it), in the dives shown, as "Add to Catalogue…" converts them.
                                if cachedNotInCatalogueCount > 0 {
                                    notInCatalogueBanner(count: cachedNotInCatalogueCount)
                                        #if os(macOS)
                                        .padding(.bottom, 4)
                                        #endif
                                        .clearListRow()
                                        .listRowInsets(Self.bannerRowInsets)
                                }
                            }

                            if groupByCategory {
                                // One collapsible section per category, as the Equipment tab.
                                speciesCategorySections(filteredSpecies)
                            } else {
                                // A section of its own on iOS, so the species rows form one card
                                // with rounded first and last rows, as in the other tabs.
                                listSectionOnIOS {
                                    speciesRowList(filteredSpecies)
                                }
                            }
                        }
                        // The Dives, Equipment and Documents lists' style: the same side insets and
                        // rounded row cards on iOS, and on macOS the one-line rows switch to stacked
                        // at the same window width (`OneLineRowsLayout.rowWidth`).
                        .listStyle(.sidebar)
                        #if os(iOS)
                        // Ungrouped, the species section has no header to fill the standard gap
                        // above it (the Equipment sections have their category header there).
                        // Grouped by category, each section's header sits in this same gap.
                        .listSectionSpacing(8)
                        // Nor does the first section (the chips): no empty header space above it, so
                        // the chips sit under the search field, as the Dives list does.
                        .contentMargins(.top, 0, for: .scrollContent)
                        #endif
                        .scrollContentBackground(.hidden)
                        .environment(\.defaultMinListRowHeight, 0)
                        .contentMargins(.bottom, 30, for: .scrollContent)
                        #if os(macOS)
                        // The rows are cards inset from the window's edges (see `MacListCard`).
                        .macCardListMargins()
                        // Column labels pinned to the top of the list, as in the Dives and
                        // Equipment tabs.
                        .pinnedColumnHeader(speciesListLayout) {
                            MarineLifeColumnHeader()
                        }
                        #else
                        // iPad in a wide window: the same column labels over the one-line rows.
                        .pinnedColumnHeaderOnIPad(speciesListLayout, isShown: wideWindow.isActive) {
                            MarineLifeColumnHeader()
                        }
                        .softTopScrollEdge()
                        #endif
                        .opacity(appeared ? 1.0 : 0.0)
                        .offset(y: appeared ? 0 : 20)
                    }
                }
            }
            // No title, as on the other tab roots (the tab bar names the tab).
            .navigationTitle("")
            .sideStripNavigationBar()
            .mainListSearchable(text: $searchText, prompt: Text("Search marine life…"))
            .toolbar { toolbarContent }
            .background(AppBackground().ignoresSafeArea())
            .onChange(of: taxonFilter) { _, newValue in
                if newValue.isEmpty { taxonNegate = false }
                rebuildTaxonSelection()
            }
            .onChange(of: categoryFilter) { _, newValue in
                if newValue.isEmpty { categoryNegate = false }
                clearGroupOutsideCategory()
            }
            .onChange(of: categoryNegate) { _, _ in clearGroupOutsideCategory() }
            // A search shows its matches in every section: the collapsed ones open when it starts.
            .onChange(of: searchText.trimmingCharacters(in: .whitespaces).isEmpty) { _, isEmpty in
                if !isEmpty { collapsedCategories.removeAll() }
            }
            // A new choice in Settings applies at once.
            .onChange(of: prefs.groupSpeciesByCategoryMode) { _, _ in
                groupByCategory = prefs.initialGroupSpeciesByCategory
            }
            // Species deleted or merged (here or on another device): dropped from the caches
            // at once, before the statistics are recomputed.
            .onChange(of: catalogue.count) { _, _ in pruneDeletedSpecies() }
            .task(id: isShown ? statsKey : "") {
                // Back from a pushed page, or back to the tab, re-runs the task: nothing to do
                // when nothing changed.
                guard isShown, statsKey != computedStatsKey else { return }
                let firstPass = !statsReady
                rebuildCatalogueCaches()
                // The list stays on screen (and keeps its scroll position) while it refreshes;
                // only the first pass shows a spinner and fades the list in.
                guard await computeStats(), !Task.isCancelled else { return }
                computedStatsKey = statsKey
                if firstPass {
                    withAnimation(.easeOut(duration: 0.6)) {
                        appeared = true
                    }
                }
            }
            .diverFilterReset(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver)
            // The row's own data: the sheet stays filled when the statistics are recomputed while
            // it is open (e.g. its sightings are linked to a new species from a pushed dive).
            .sheet(item: $shownUnlinkedSpecies) { aggregate in
                unlinkedSightingsSheet(for: aggregate)
                    .standardSheetPresentation()
            }
            .sheet(item: $shownSpecies) { species in
                // "View Dives with This Critter" closes the sheet, then shows the dive list.
                SpeciesSheet(species: species, numberMap: cachedNumberMap, showDiveList: showDiveList)
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showAddSpecies) {
                EditSpeciesView(species: nil)
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showFilterSheet) {
                MarineLifeFilterSheet(
                    categories: usedCategories,
                    allTaxonNames: cachedTaxonNames,
                    taxonNamesByCategory: cachedTaxonNamesByCategory,
                    groupCommonNames: cachedGroupCommonNames,
                    showsNotLinked: UserPreferences.shared.fetchTaxonomyOnline,
                    // Offered while a species has a former name, or the filter is on (so it
                    // can be turned off).
                    showsFormerName: formerNameFilter || cachedSpecies.contains { $0.currentName != nil },
                    activeFilterCount: activeFilterCount,
                    categoryFilter: $categoryFilter,
                    categoryNegate: $categoryNegate,
                    taxonFilter: $taxonFilter,
                    taxonNegate: $taxonNegate,
                    notLinkedFilter: $notLinkedFilter,
                    formerNameFilter: $formerNameFilter,
                    groupByCategory: groupByCategoryBinding,
                    reset: resetFilters
                )
                .equatable()
                .standardSheetPresentation()
            }
            .sheet(isPresented: Binding(
                get: { !speciesProposals.isEmpty },
                set: { if !$0 { speciesProposals = [] } }
            )) {
                SpeciesPhotoReviewSheet(proposals: speciesProposals)
                    .standardSheetPresentation()
            }
            .alert("No New Species Found", isPresented: $showNoSpeciesInPhotos) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("No photo caption or keyword names a species that is not already linked to the photo.")
            }
            .alert("Build Catalogue from Sightings", isPresented: Binding(
                get: { buildPlan != nil },
                set: { if !$0 { buildPlan = nil } }
            ), presenting: buildPlan) { plan in
                if plan.sightingsToLink > 0 {
                    Button("Build") {
                        // The diver the plan was made for (the confirmed counts).
                        let result = SpeciesCatalog.buildFromSightings(in: modelContext, diverName: plan.diverName)
                        buildResult = (result.created, result.linked)
                        contentVersion += 1
                        // Species created under a scientific name are linked to iNaturalist
                        // in the background when lookups are on (one request per second).
                        INaturalistUpdater.updateInBackground(result.newSpecies, in: modelContext)
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: { plan in
                if plan.sightingsToLink == 0 {
                    Text("Every sighting is already in the catalogue.")
                } else {
                    Text(verbatim: String(format: NSLocalizedString("%@ sightings will be linked to catalogue species, and %@ new species will be created from their names. Sighting names are not changed.", bundle: .forAppLanguage(), value: "%@ sightings will be linked to catalogue species, and %@ new species will be created from their names. Sighting names are not changed.", comment: "Build catalogue confirmation: sightings to link, species to create (locale-formatted numbers)"), Double(plan.sightingsToLink).localizedString(decimals: 0), Double(plan.newSpeciesNames.count).localizedString(decimals: 0)))
                }
            }
            .deleteSpeciesAlert(request: $speciesToDelete) { species, withSightings in
                // Deleted or merged meanwhile (here or on another device): nothing to do.
                guard !species.isDeleted, species.modelContext != nil else { return }
                if withSightings {
                    store.commitBadges(for: SpeciesCatalog.deleteWithSightings(species, in: modelContext))
                } else {
                    SpeciesCatalog.delete(species, in: modelContext)
                }
            }
            .deleteSightingsAlert(request: $unlinkedSightingsToDelete) { request in
                store.commitBadges(for: SpeciesCatalog.deleteUnlinkedSightings(
                    named: request.name, diverName: request.diverScope, in: modelContext))
                contentVersion += 1
            }
            .alert("Catalogue Built", isPresented: Binding(
                get: { buildResult != nil },
                set: { if !$0 { buildResult = nil } }
            )) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(verbatim: String(format: NSLocalizedString("Species created: %@. Sightings linked: %@.", bundle: .forAppLanguage(), value: "Species created: %@. Sightings linked: %@.", comment: "Build catalogue result (locale-formatted numbers)"), Double(buildResult?.created ?? 0).localizedString(decimals: 0), Double(buildResult?.linked ?? 0).localizedString(decimals: 0)))
            }
            .speciesCatalogTransfer(request: $transferRequest) { contentVersion += 1 }
        }
        // The tab's whole stack (pushed pages included): shown until another tab is selected.
        // Coming back recomputes only if something changed meanwhile (statsKey; DiveStore bumps
        // sightingsVersion for sightings added, removed or edited, here or on another device).
        .onAppear {
            isShown = true
            if !didApplyStartGrouping {
                didApplyStartGrouping = true
                groupByCategory = prefs.initialGroupSpeciesByCategory
            }
        }
        .onDisappear { isShown = false }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        MainWindowToolbar(uniqueDivers: store.cachedUniqueDivers, selectedDiver: $selectedDiver) {
            addSpeciesButton
            filterButton
            catalogueMenu
        }
    }

    // Toolbar controls, laid out for each platform by `MainWindowToolbar` above.

    private var addSpeciesButton: some View {
        Button {
            showAddSpecies = true
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(.cyan)
        }
        .accessibilityLabel(Text("Add Species"))
    }

    /// "Group by Category" in the filter sheet: also records the choice, whatever the mode, so
    /// Settings' Last Used starts from it.
    private var groupByCategoryBinding: Binding<Bool> {
        Binding(
            get: { groupByCategory },
            set: { isOn in
                groupByCategory = isOn
                prefs.groupSpeciesByCategoryLastChoice = isOn
            }
        )
    }

    private var catalogueMenu: some View {
        Menu {
            Button {
                buildPlan = SpeciesCatalog.planBuild(in: modelContext, diverName: diverScope)
            } label: {
                Label("Build Catalogue from Sightings", systemImage: "books.vertical")
            }
            Button {
                let proposals = SpeciesPhotoMatcher.proposals(
                    for: photosWithIPTCInScope, catalogue: catalogue)
                if proposals.isEmpty { showNoSpeciesInPhotos = true } else { speciesProposals = proposals }
            } label: {
                Label("Find Species in Photos", systemImage: "text.viewfinder")
            }
            Divider()
            Menu {
                Button("Without Images…") {
                    transferRequest = .export(includeImages: false)
                }
                Button("With Images…") {
                    transferRequest = .export(includeImages: true)
                }
            } label: {
                Label("Export Catalogue", systemImage: "square.and.arrow.up")
            }
            .disabled(catalogue.isEmpty)
            Button {
                transferRequest = .importFile
            } label: {
                Label("Import Catalogue…", systemImage: "square.and.arrow.down")
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.cyan)
        }
        .toolbarMenuIndicatorHiddenOnMac()
        .accessibilityLabel(Text("More"))
    }

    /// Opens the filter sheet; orange with the number of active filters, as in the Dives and
    /// Map tabs, and orange without a number when only Group by Category is on (as a custom sort
    /// in the Dives tab).
    private var filterButton: some View {
        Button(action: { showFilterSheet = true }) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .foregroundStyle(activeFilterCount > 0 || groupByCategory ? .orange : .cyan)

                if activeFilterCount > 0 {
                    Text("\(activeFilterCount)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(3)
                        .background(Color.orange, in: Circle())
                        .offset(x: 6, y: -6)
                }
            }
        }
        .accessibilityLabel(filterButtonAccessibilityLabel)
    }

    /// As the Dives tab's filter button: the filter count first, then the display choice.
    private var filterButtonAccessibilityLabel: Text {
        if activeFilterCount > 0 {
            return Text(verbatim: String(format: NSLocalizedString("%d active filters", bundle: .forAppLanguage(), comment: "Accessibility label for the filter button showing the number of active filters"), activeFilterCount))
        } else if groupByCategory {
            return Text("Grouped by category")
        } else {
            return Text("Filter species")
        }
    }

    /// Category, group, "not linked" and "former name" filters in use.
    private var activeFilterCount: Int {
        (categoryFilter.isEmpty ? 0 : 1) + (taxonFilter.isEmpty ? 0 : 1) + (notLinkedFilterActive ? 1 : 0)
            + (formerNameFilter ? 1 : 0)
    }

    private func resetFilters() {
        categoryFilter = ""
        categoryNegate = false
        taxonFilter = ""
        taxonNegate = false
        notLinkedFilter = false
        formerNameFilter = false
    }

    // MARK: - Statistics

    /// Species, sightings and dives as small capsules, styled like the Equipment tab's
    /// category chips (display only). One sideways-scrolling row, as there.
    private var statsChipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                // Species seen on the dives: catalogue species never recorded are not counted.
                MarineLifeStatChip(
                    label: "Species Seen",
                    icon: "fish.fill",
                    color: .orange,
                    value: Double(cachedTotalSpecies).localizedString(decimals: 0)
                )
                MarineLifeStatChip(
                    label: "Sightings",
                    icon: "eye.fill",
                    color: .cyan,
                    value: Double(cachedTotalSightings).localizedString(decimals: 0)
                )
                MarineLifeStatChip(
                    label: "Dives",
                    icon: "figure.open.water.swim",
                    color: .green,
                    value: Double(cachedDivesWithLife).localizedString(decimals: 0)
                )
            }
            .padding(.horizontal, 4)
        }
        .padding(.vertical, 4)
    }

    /// Banner rows: no side insets, so they line up with the chips and the species card, but
    /// room above and below so the row does not clip the banner's rounded background.
    private static let bannerRowInsets = EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)

    /// A list section on iOS, where `.sidebar` draws each section as a rounded card. On macOS
    /// the rows as they are: a `.sidebar` list draws no section cards there, and a section
    /// break would only add a gap above the species rows.
    @ViewBuilder
    private func listSectionOnIOS<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(iOS)
        Section { content() }
        #else
        content()
        #endif
    }

    // MARK: - Species List

    private func speciesRowList(_ filteredSpecies: [SpeciesAggregate]) -> some View {
        ForEach(Array(filteredSpecies.enumerated()), id: \.element.id) { index, species in
            speciesListRow(index: index, species: species, isFirst: index == 0,
                           isLast: index == filteredSpecies.count - 1)
        }
    }

    /// A category section of the grouped list: its stored category ("" for none) and its
    /// species, each with its place in the whole list (only the first is highlighted).
    private struct CategorySection {
        let key: String
        let rows: [(index: Int, species: SpeciesAggregate)]
    }

    /// The species shown, split by category: the default categories in their usual order, then
    /// the custom ones (`cachedUsedCategories`), then Other and the species and sightings with
    /// none, so the catch-all sections come last. Each section keeps the list's order.
    private func categorySections(_ filteredSpecies: [SpeciesAggregate]) -> [CategorySection] {
        var rowsByKey: [String: [(index: Int, species: SpeciesAggregate)]] = [:]
        for (index, species) in filteredSpecies.enumerated() {
            rowsByKey[species.category ?? "", default: []].append((index, species))
        }
        let order = Dictionary(cachedUsedCategories.enumerated().map { ($1, $0) },
                               uniquingKeysWith: { first, _ in first })
        let other = SpeciesCategory.other.storedValue
        func rank(_ key: String) -> Int {
            if key.isEmpty { return Int.max }
            if key == other { return Int.max - 1 }
            return order[key] ?? Int.max - 2
        }
        return rowsByKey.keys
            .sorted { lhs, rhs in
                // No category last, Other just before it; a category not in the cache (not
                // expected) before those.
                let l = rank(lhs)
                let r = rank(rhs)
                return l != r ? l < r : lhs < rhs
            }
            .map { CategorySection(key: $0, rows: rowsByKey[$0] ?? []) }
    }

    private func speciesCategorySections(_ filteredSpecies: [SpeciesAggregate]) -> some View {
        ForEach(categorySections(filteredSpecies), id: \.key) { section in
            Section(isExpanded: Binding(
                get: { !collapsedCategories.contains(section.key) },
                set: { isExpanded in
                    if isExpanded {
                        collapsedCategories.remove(section.key)
                    } else {
                        collapsedCategories.insert(section.key)
                    }
                }
            )) {
                ForEach(section.rows, id: \.species.id) { row in
                    speciesListRow(index: row.index, species: row.species,
                                   isFirst: row.species.id == section.rows.first?.species.id,
                                   isLast: row.species.id == section.rows.last?.species.id)
                }
            } header: {
                categorySectionHeader(key: section.key, count: section.rows.count)
            }
        }
    }

    /// The category's name (translated for a default category, as typed for a custom one) and
    /// its number of species, in the Equipment tab's section header style. VoiceOver reads
    /// "Fish, 42 species".
    private func categorySectionHeader(key: String, count: Int) -> some View {
        let name = SpeciesCategory.displayName(key)
            ?? NSLocalizedString("No Category", bundle: Bundle.forAppLanguage(), value: "No Category", comment: "Marine Life section of the species with no category, when grouped by category")
        return HStack(spacing: 6) {
            Text(verbatim: name)
            Text(verbatim: Double(count).localizedString(decimals: 0))
                .foregroundStyle(.secondary)
        }
        .font(.headline)
        .foregroundStyle(.cyan)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name + ", " + String(format: NSLocalizedString("%lld species", bundle: Bundle.forAppLanguage(), value: "%lld species", comment: "VoiceOver: number of species in a Marine Life category section"), count)))
        .accessibilityAddTraits(.isHeader)
    }

    /// One species row. Its sheet is built only when the row is opened (a catalogue species,
    /// or sightings not in the catalogue). Swiped to delete: a catalogue species (with or
    /// without its sightings), or the sightings of a name not in the catalogue.
    @ViewBuilder
    private func speciesListRow(index: Int, species: SpeciesAggregate, isFirst: Bool, isLast: Bool) -> some View {
        let row = Button {
            if let id = species.speciesID {
                shownSpecies = liveSpecies(id)
            } else {
                shownUnlinkedSpecies = species
            }
        } label: {
            speciesRow(index: index, species: species)
        }
        .buttonStyle(.plain)
        // Same row background as the Dives and Equipment tabs (one card on macOS).
        .listRowBackground(Color.primary.opacity(0.07), macFirst: isFirst, macLast: isLast)
        #if os(iOS)
        // iOS starts the separator at the row's first Text, after the image: start it at the
        // row's leading edge, as in the Dives list.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        #endif

        row.swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                requestDeletion(of: species)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    /// No species matches the search or the filters: "No matches", with the action that clears
    /// the filters when some are active. Not `ContentUnavailableView.search`, whose text is
    /// SwiftUI's own and follows the system language, not the in-app language.
    private var noMatchesView: some View {
        ContentUnavailableView {
            Label("No matches", systemImage: "magnifyingglass")
        } description: {
            Text("Try other keywords or modify the filters.")
        } actions: {
            if activeFilterCount > 0 {
                Button {
                    withAnimation { resetFilters() }
                } label: {
                    Label("Clear filters", systemImage: "xmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.cyan)
                }
                .borderlessButton()
            }
        }
    }

    /// Names recorded on dives but not in the catalogue, with the action that adds them all
    /// ("Build Catalogue from Sightings", which confirms with its own counts first).
    private func notInCatalogueBanner(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "books.vertical")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            // Plural in the app language; the number grouped for the OS region.
            Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("%lld names are not in the catalogue.", bundle: .forAppLanguage(), value: "%lld names are not in the catalogue.", comment: "Marine Life banner: number of sighting names recorded on dives that are not catalogue species"), count))
                .font(.subheadline)
            Spacer()
            Button("Add to Catalogue…") {
                buildPlan = SpeciesCatalog.planBuild(in: modelContext, diverName: diverScope)
            }
            .font(.caption.weight(.semibold))
            // Explicit on iOS too: the banner sits in a List row, where default-style buttons
            // make the whole row one tap target that fires them.
            .buttonStyle(.borderless)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
    }

    /// The banner's text: "Family: Nephropidae", or "Not Family: Nephropidae" while excluding.
    private func taxonBannerLabel(rank: String, name: String) -> String {
        let group = String(format: NSLocalizedString("%@: %@", bundle: .forAppLanguage(), value: "%@: %@", comment: "A taxonomic rank and its name, e.g. Family: Nephropidae"), INaturalistUpdater.localizedRank(rank), Species.groupLabel(name: name, commonName: cachedGroupCommonNames[name]))
        guard taxonNegate else { return group }
        return String(format: NSLocalizedString("Not %@", bundle: Bundle.forAppLanguage(), value: "Not %@", comment: "Filter value shown when the filter excludes the selected value, e.g. “Not Egypt”"), group)
    }

    /// The active taxonomy filter, with the action that filters the dive log to it.
    private func taxonFilterBanner(rank: String, name: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "leaf.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(verbatim: taxonBannerLabel(rank: rank, name: name))
                .font(.subheadline.weight(.semibold))
            Spacer()
            // Not while excluding: the dive list would be filtered to the group's species,
            // which has no meaning for the species outside it.
            if !taxonNegate {
                Button("View Dives") {
                    viewDivesInTaxon()
                }
                .font(.caption.weight(.semibold))
                // Explicit on iOS too: the banner sits in a List row, where default-style buttons
                // make the whole row one tap target that fires them.
                .buttonStyle(.borderless)
            }
            Button {
                taxonFilter = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Clear"))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.1)))
    }

    /// Filters the dive list to dives where a species of the selected taxon was recorded (by
    /// the names its sightings were recorded with, including unlinked ones under its names)
    /// and shows the dive list.
    private func viewDivesInTaxon() {
        let names = SpeciesCatalog.diveFilterNames(for: speciesInTaxon, in: modelContext)
        guard !names.isEmpty else { return }
        store.filterMarineLifeMode = .any
        store.filterMarineLife = names
        showDiveList?()
    }

    /// The sheet for sightings not in the catalogue, as a catalogue species opens in a sheet.
    private func unlinkedSightingsSheet(for aggregate: SpeciesAggregate) -> some View {
        UnlinkedSightingsSheet(
            name: aggregate.name,
            // By identifier (no dive read), then only dives still in the store.
            dives: aggregate.diveIDs.compactMap { store.diveByID[$0] }
                .filter { !$0.isDeleted && $0.modelContext != nil },
            numberMap: cachedNumberMap,
            onChanged: { contentVersion += 1 }
        )
    }

    // Builds "3× Abundant · 1× Few" with locale-formatted numbers, highest range first.
    private func quantitySummary(for species: SpeciesAggregate) -> String {
        SightingQuantity.allCases.reversed()
            .compactMap { q -> String? in
                guard let n = species.quantityCounts[q], n > 0 else { return nil }
                return "\(Double(n).localizedString(decimals: 0))× \(q.label)"
            }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private func speciesRow(index: Int, species: SpeciesAggregate) -> some View {
        // In a wide window (macOS; iPad at regular width): one line with every value in a
        // fixed-width column so the rows line up, falling back to the stacked row when the
        // window is too narrow. Each version tells the list which one is shown, so its column
        // header is only there with one-line rows (`OneLineRowsLayout`).
        if wideWindow.isActive {
            ViewThatFits(in: .horizontal) {
                wideSpeciesRow(index: index, species: species)
                    .reportsOneLine(true, to: speciesListLayout)
                    .reportsRowContentWidth(to: speciesListLayout)
                stackedSpeciesRow(index: index, species: species)
                    .reportsOneLine(false, to: speciesListLayout)
            }
        } else {
            stackedSpeciesRow(index: index, species: species)
        }
    }

    /// Image, then name / scientific name / dives + last seen / quantities, the dive count trailing.
    private func stackedSpeciesRow(index: Int, species: SpeciesAggregate) -> some View {
        HStack(spacing: 14) {
            speciesImage(index: index, species: species, size: prefs.wideSpeciesImages ? 72 : 44)

            VStack(alignment: .leading, spacing: 3) {
                speciesName(species)

                speciesSubtitle(species)

                HStack(spacing: 6) {
                    Text(verbatim: diveCountText(species))
                    if let last = species.lastSeen {
                        Text(verbatim: "·")
                        lastSeenText(last)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                let summary = quantitySummary(for: species)
                if !summary.isEmpty {
                    quantityText(summary)
                }
            }

            Spacer()

            diveCountBadge(species)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// One line (macOS, wide iPad): image, name, scientific name, last seen, quantities and dive count,
    /// each in its own fixed-width column (`MarineLifeColumns`, shared with
    /// `MarineLifeColumnHeader` so the labels stay over their values).
    private func wideSpeciesRow(index: Int, species: SpeciesAggregate) -> some View {
        HStack(spacing: MarineLifeColumns.spacing) {
            speciesImage(index: index, species: species, size: MarineLifeColumns.image(wide: prefs.wideSpeciesImages))

            speciesName(species)
                .frame(minWidth: MarineLifeColumns.name(wide: prefs.wideSpeciesImages),
                       idealWidth: MarineLifeColumns.name(wide: prefs.wideSpeciesImages),
                       maxWidth: .infinity, alignment: .leading)

            // ZStack, not Group: a Group's frame applies to its children, so an empty value would
            // drop the column and shift the ones before it.
            ZStack { speciesSubtitle(species) }
                .frame(width: MarineLifeColumns.scientificName, alignment: .leading)

            ZStack {
                if let last = species.lastSeen {
                    lastSeenText(last)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: MarineLifeColumns.lastSeen, alignment: .leading)

            ZStack {
                let summary = quantitySummary(for: species)
                if !summary.isEmpty {
                    quantityText(summary)
                }
            }
            .frame(width: MarineLifeColumns.quantities, alignment: .leading)

            // The stacked row's "N dives" text is this column; VoiceOver reads it in full.
            diveCountBadge(species)
                .accessibilityLabel(Text(verbatim: diveCountText(species)))
                .frame(width: MarineLifeColumns.dives, alignment: .trailing)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        // Same natural width as the Dives, Equipment and Documents rows.
        .oneLineRowWidth(columnsWidth: MarineLifeColumns.rowWidth)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // Row parts, shared by the stacked and one-line rows.

    /// The species' featured image, or a fish placeholder (highlighted for the first row), `size`
    /// points wide: 44 in the stacked row and 32 in the one-line row, as the Dives, Equipment and
    /// Documents rows' icons. With Settings → Wide species photos, 3:2 and 72 / 48 points wide
    /// (48 / 32 high), the placeholder then a rounded rectangle of the same size so the rows
    /// line up.
    @ViewBuilder
    private func speciesImage(index: Int, species: SpeciesAggregate, size: CGFloat) -> some View {
        let aspectRatio = prefs.wideSpeciesImages ? SpeciesImageView.wideAspectRatio : 1
        let height = size / aspectRatio
        if let id = species.speciesID, let catalogued = liveSpecies(id),
           catalogued.hasFeaturedImage {
            SpeciesImageView(species: catalogued, size: size, aspectRatio: aspectRatio)
        } else {
            let fill = index == 0
                ? LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                : LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                if prefs.wideSpeciesImages {
                    // The corners of `SpeciesImageView`, so a row without a photo matches one with.
                    RoundedRectangle(cornerRadius: height * 0.2)
                        .fill(fill)
                        .frame(width: size, height: height)
                } else {
                    Circle()
                        .fill(fill)
                        .frame(width: size, height: size)
                }
                Image(systemName: "fish.fill")
                    // 12 pt in a 32 pt circle, the same proportion at any size (of the height).
                    .font(.system(size: (height * 0.375).rounded(), weight: .bold))
                    .foregroundStyle(index == 0 ? .primary : .secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func speciesName(_ species: SpeciesAggregate) -> some View {
        Text(verbatim: species.name)
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(1)
    }

    /// The scientific name (with the linked taxon's current name under it when they differ), or
    /// "Not in the catalogue" for sightings with no catalogue species.
    @ViewBuilder
    private func speciesSubtitle(_ species: SpeciesAggregate) -> some View {
        if let scientific = species.scientificName, !scientific.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: scientific)
                    .italic()
                if let current = species.currentName {
                    Text("Current name: \(Text(verbatim: current).italic())")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if species.speciesID == nil {
            Text("Not in the catalogue")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
        }
    }

    private func diveCountText(_ species: SpeciesAggregate) -> String {
        species.diveCount == 1
            ? NSLocalizedString("1 dive", bundle: .forAppLanguage(), value: "1 dive", comment: "Single dive count")
            : String(format: NSLocalizedString("%@ dives", bundle: .forAppLanguage(), value: "%@ dives", comment: "Plural dive count goal label"), Double(species.diveCount).localizedString(decimals: 0))
    }

    private func lastSeenText(_ date: Date) -> Text {
        Text(date, format: .dateTime.month(.abbreviated).year().locale(locale))
    }

    private func quantityText(_ summary: String) -> some View {
        Text(verbatim: summary)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func diveCountBadge(_ species: SpeciesAggregate) -> some View {
        Text(verbatim: Double(species.diveCount).localizedString(decimals: 0))
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(.orange)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(.orange.opacity(0.15)))
    }
}

// MARK: - Marine Life List Columns (macOS, wide iPad)

/// Column widths of the one-line species row (macOS, wide iPad), shared by `MarineLifeView`'s row and
/// `MarineLifeColumnHeader` so the header labels stay aligned with the values.
enum MarineLifeColumns {
    static let spacing: CGFloat = 12
    static let image: CGFloat = 32
    /// The image's width with Settings → Wide species photos (3:2, 32 pt high).
    static let wideImage: CGFloat = 48
    /// Minimum (and ideal) width of the flexible name column.
    static let name: CGFloat = 200

    static func image(wide: Bool) -> CGFloat { wide ? wideImage : image }
    /// The name column gives up the wide image's extra width, so the row keeps `rowWidth`.
    static func name(wide: Bool) -> CGFloat { wide ? name - (wideImage - image) : name }
    /// Wide enough for "Current name: …" under a scientific name (`speciesSubtitle`).
    static let scientificName: CGFloat = 250
    static let lastSeen: CGFloat = 130
    static let quantities: CGFloat = 240
    static let dives: CGFloat = 90

    /// Width of the one-line row: every column, the spacing between them and the row's
    /// horizontal padding (1010 pt, within `OneLineRowsLayout.rowWidth`).
    static let rowWidth: CGFloat = image + name + scientificName + lastSeen + quantities + dives
        + spacing * 5 + 8
}

/// Column labels over the one-line species rows (macOS, wide iPad), pinned to the top of the list with
/// `pinnedColumnHeader`, which shows them only while the rows are one-line (`OneLineRowsLayout`).
struct MarineLifeColumnHeader: View {
    @State private var prefs = UserPreferences.shared

    var body: some View {
        let wide = prefs.wideSpeciesImages
        ColumnHeaderRowContent {
            HStack(spacing: MarineLifeColumns.spacing) {
                Color.clear.frame(width: MarineLifeColumns.image(wide: wide), height: 0)
                Text("Name").columnHeaderLabel()
                    .frame(minWidth: MarineLifeColumns.name(wide: wide), idealWidth: MarineLifeColumns.name(wide: wide),
                           maxWidth: .infinity, alignment: .leading)
                Text("Scientific Name").columnHeaderLabel()
                    .frame(width: MarineLifeColumns.scientificName, alignment: .leading)
                Text("Last Seen").columnHeaderLabel()
                    .frame(width: MarineLifeColumns.lastSeen, alignment: .leading)
                Text("Quantities").columnHeaderLabel()
                    .frame(width: MarineLifeColumns.quantities, alignment: .leading)
                Text("Dives").columnHeaderLabel()
                    .frame(width: MarineLifeColumns.dives, alignment: .trailing)
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Unlinked Sightings

/// Sightings of a name not yet in the catalogue: the dives they were recorded on, and the
/// action to add the name to the catalogue (which links these sightings without renaming them).
struct UnlinkedSightingsView: View {
    let name: String
    let dives: [Dive]
    let numberMap: [PersistentIdentifier: Int]
    /// The sheet the page is shown in, if any (its dives' pages get its close button).
    @Environment(\.sheetDismiss) private var sheetDismiss
    /// Called after the sightings were linked to a species or deleted (the list must refresh).
    var onChanged: () -> Void = {}
    @Environment(DiveStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @AppStorage(DiverFilter.storageKey) private var selectedDiver: String = ""
    @State private var prefs = UserPreferences.shared
    @State private var showLinkSheet = false
    /// The sightings "Delete Sightings…" removes, counted when tapped, until confirmed.
    @State private var sightingsToDelete: SpeciesCatalog.SightingDeletion?

    /// Re-checked on every redraw: the page stays open in the Marine Life tab, and a dive
    /// deleted on another device must never be read (it would crash).
    private var sortedDives: [Dive] {
        dives.filter { !$0.isDeleted && $0.modelContext != nil }.sorted { $0.timestamp > $1.timestamp }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("These sightings are not in the species catalogue yet. Add the name to the catalogue to give it a profile, photos and statistics; the sightings keep the name they were recorded with.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    let species = SpeciesCatalog.findOrCreate(named: name, in: modelContext)
                    SpeciesCatalog.linkSightings(named: name, to: species, in: modelContext)
                    onChanged()
                    dismiss()
                } label: {
                    Label("Add to Catalogue", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)

                Button {
                    showLinkSheet = true
                } label: {
                    Label("Link to an Existing Species…", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                // The sightings on the dives listed below: the diver filter's diver, or every
                // diver's.
                Button(role: .destructive) {
                    let sights = SpeciesCatalog.unlinkedSightings(named: name, diverName: diverScope, in: modelContext)
                    // Deleted or linked meanwhile (e.g. on another device): close the page and
                    // refresh the list, as after a delete.
                    guard !sights.isEmpty else { onChanged(); dismiss(); return }
                    var request = SpeciesCatalog.deletionSummary(named: name, of: sights, diverName: nil)
                    request.diverScope = diverScope
                    sightingsToDelete = request
                } label: {
                    Label("Delete Sightings…", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                // The app's cyan tint would otherwise win over the destructive role.
                .tint(.red)

                ForEach(sortedDives) { dive in
                    NavigationLink {
                        DiveDetailView(dive: dive, sortedDives: sortedDives, initialTab: .marineLife, diveNumber: numberMap[dive.persistentModelID] ?? 0)
                            .closeSheetButtonOnMac(sheetDismiss)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: dive.timestamp.formatted(.dateTime.day().month().year().hour().minute().locale(locale)
                                    .inTimeZone(dive.importTimeZone)))
                                    .font(.subheadline.weight(.semibold))
                                if !dive.siteName.isEmpty {
                                    Text(verbatim: dive.siteName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(verbatim: "\(dive.displayMaxDepth.localizedString(decimals: 1, minDecimals: 1)) \(prefs.depthUnit.symbol)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.cyan)
                                Text(dive.formattedDuration)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.platformSecondaryBackground.opacity(0.6)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(AppBackground().ignoresSafeArea())
        .navigationTitle(Text(verbatim: name))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLinkSheet) {
            LinkSightingsToSpeciesSheet(name: name) {
                onChanged()
                dismiss()
            }
            .standardSheetPresentation()
        }
        .deleteSightingsAlert(request: $sightingsToDelete) { request in
            store.commitBadges(for: SpeciesCatalog.deleteUnlinkedSightings(named: name, diverName: request.diverScope, in: modelContext))
            onChanged()
            dismiss()
        }
    }

    /// The diver whose sightings the page lists (the diver filter's), nil for every diver.
    private var diverScope: String? { selectedDiver.isEmpty ? nil : selectedDiver }
}

// MARK: - Marine Life Filter Sheet

/// The Marine Life tab's filters, laid out like the Dives tab's filter sheet (a reset button
/// at the top, switch cards, then one card of single-choice rows).
///
/// The menu choices are kept as they were when the sheet opened, and the sheet redraws only
/// when what it shows changes (`==`). An iNaturalist lookup saves a species every second,
/// which redraws the Marine Life tab; redrawing an open menu here would scroll it back to the
/// top, so a long list could not be scrolled while lookups run.
struct MarineLifeFilterSheet: View, Equatable {
    /// Categories used in the catalogue, when the sheet opened.
    @State private var categories: [String]
    /// Group names per rank ("class", "order", "family", "genus"), and per category then rank,
    /// when the sheet opened. The names offered follow the Category filter (`taxonNames`).
    @State private var allTaxonNames: [String: [String]]
    @State private var taxonNamesByCategory: [String: [String: Set<String>]]
    @State private var groupCommonNames: [String: String]
    /// The "not linked" filter is offered only while iNaturalist lookups are on.
    let showsNotLinked: Bool
    /// The "former name" filter is offered only while a species has one (or it is on).
    let showsFormerName: Bool
    let activeFilterCount: Int

    @Binding var categoryFilter: String
    @Binding var categoryNegate: Bool
    @Binding var taxonFilter: String
    @Binding var taxonNegate: Bool
    @Binding var notLinkedFilter: Bool
    @Binding var formerNameFilter: Bool
    /// A display option, not a filter: not counted in `activeFilterCount`, and kept by Reset
    /// (as Sort in the Dives sheet).
    @Binding var groupByCategory: Bool
    let reset: () -> Void

    /// The filter values when the parent built this view, compared by `==` (a binding's own
    /// value cannot be compared reliably between two builds).
    private let shownValues: ShownValues

    private struct ShownValues: Equatable {
        let categoryFilter: String
        let categoryNegate: Bool
        let taxonFilter: String
        let taxonNegate: Bool
        let notLinkedFilter: Bool
        let formerNameFilter: Bool
        let groupByCategory: Bool
    }

    @Environment(\.dismiss) private var dismiss

    init(
        categories: [String],
        allTaxonNames: [String: [String]],
        taxonNamesByCategory: [String: [String: Set<String>]],
        groupCommonNames: [String: String],
        showsNotLinked: Bool,
        showsFormerName: Bool,
        activeFilterCount: Int,
        categoryFilter: Binding<String>,
        categoryNegate: Binding<Bool>,
        taxonFilter: Binding<String>,
        taxonNegate: Binding<Bool>,
        notLinkedFilter: Binding<Bool>,
        formerNameFilter: Binding<Bool>,
        groupByCategory: Binding<Bool>,
        reset: @escaping () -> Void
    ) {
        _categories = State(initialValue: categories)
        _allTaxonNames = State(initialValue: allTaxonNames)
        _taxonNamesByCategory = State(initialValue: taxonNamesByCategory)
        _groupCommonNames = State(initialValue: groupCommonNames)
        self.showsNotLinked = showsNotLinked
        self.showsFormerName = showsFormerName
        self.activeFilterCount = activeFilterCount
        _categoryFilter = categoryFilter
        _categoryNegate = categoryNegate
        _taxonFilter = taxonFilter
        _taxonNegate = taxonNegate
        _notLinkedFilter = notLinkedFilter
        _formerNameFilter = formerNameFilter
        _groupByCategory = groupByCategory
        self.reset = reset
        shownValues = ShownValues(
            categoryFilter: categoryFilter.wrappedValue,
            categoryNegate: categoryNegate.wrappedValue,
            taxonFilter: taxonFilter.wrappedValue,
            taxonNegate: taxonNegate.wrappedValue,
            notLinkedFilter: notLinkedFilter.wrappedValue,
            formerNameFilter: formerNameFilter.wrappedValue,
            groupByCategory: groupByCategory.wrappedValue
        )
    }

    /// Equal while the sheet would show the same thing: the menu choices are kept from the
    /// opening, and `reset` (a new closure on every build of the parent) is not compared.
    static func == (lhs: MarineLifeFilterSheet, rhs: MarineLifeFilterSheet) -> Bool {
        lhs.shownValues == rhs.shownValues
            && lhs.showsNotLinked == rhs.showsNotLinked
            && lhs.showsFormerName == rhs.showsFormerName
            && lhs.activeFilterCount == rhs.activeFilterCount
    }

    /// The categories offered, plus the selected one if no species uses it any more, so a
    /// filter left on an unused value can still be seen and cleared.
    private var categoryChoices: [String] {
        categoryFilter.isEmpty || categories.contains(categoryFilter) ? categories : categories + [categoryFilter]
    }

    /// Group names per rank, in display order, limited to the species the Category filter
    /// keeps, as on the Marine Life tab.
    private var taxonNames: [(rank: String, names: [String])] {
        MarineLifeView.filterRanks.map { rank in
            (rank: rank, names: MarineLifeView.taxonNames(rank: rank, categoryFilter: categoryFilter,
                                                          categoryNegate: categoryNegate,
                                                          allNames: allTaxonNames,
                                                          namesByCategory: taxonNamesByCategory))
        }
    }

    /// The groups offered per rank, plus the selected one if no species is in it any more.
    private var taxonChoices: [(rank: String, names: [String])] {
        let parts = taxonFilter.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return taxonNames.filter { !$0.names.isEmpty } }
        var choices = taxonNames
        if let index = choices.firstIndex(where: { $0.rank == parts[0] }) {
            if !choices[index].names.contains(parts[1]) { choices[index].names.append(parts[1]) }
        } else {
            choices.append((parts[0], [parts[1]]))
        }
        return choices.filter { !$0.names.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    resetSection
                    groupByCategorySection
                    if showsNotLinked {
                        notLinkedSection
                    }
                    if showsFormerName {
                        formerNameSection
                    }
                    if !categoryChoices.isEmpty || !taxonChoices.isEmpty {
                        choiceFiltersCard
                    }
                    // Unlike the Dives sheet, no card is always shown: explain how to get some.
                    if !showsNotLinked && !showsFormerName && categoryChoices.isEmpty && taxonChoices.isEmpty {
                        ContentUnavailableView(
                            "No filters available",
                            systemImage: "line.3.horizontal.decrease",
                            description: Text("Give species a category, or link them to iNaturalist, to filter them here.")
                        )
                        .padding(.top, 40)
                    }
                }
                .padding()
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle(NSLocalizedString("Filters & Display", bundle: Bundle.forAppLanguage(), value: "Filters & Display", comment: "Title of the Marine Life filter sheet, which also holds Group by Category"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton {
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: Sections

    /// The species in one section per category on the tab. First, as Sort in the Dives sheet.
    private var groupByCategorySection: some View {
        Toggle(isOn: $groupByCategory.animation()) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.3.group")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                Text("Group by Category")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 4)
        }
        .fullWidthSwitch()
        .filterCardStyle()
    }

    private var notLinkedSection: some View {
        Toggle(isOn: $notLinkedFilter.animation()) {
            HStack(spacing: 10) {
                Image(systemName: "link.badge.plus")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                Text("Not Linked to iNaturalist")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 4)
        }
        .fullWidthSwitch()
        .filterCardStyle()
    }

    /// Species linked through a former scientific name (shown with "Current name: …").
    private var formerNameSection: some View {
        Toggle(isOn: $formerNameFilter.animation()) {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                Text("Former Scientific Name")
                    .font(.headline)
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 4)
        }
        .fullWidthSwitch()
        .filterCardStyle()
    }

    /// Category, then one row per rank (Class, Order, Family, Genus) in one card, as the
    /// Dives sheet's single-choice filters, each with Include/Exclude once set. Only one group
    /// can be set, so choosing one in a rank replaces a group chosen in another, whose row
    /// returns to "All"; its Include/Exclude mode moves with it.
    private var choiceFiltersCard: some View {
        VStack(spacing: 0) {
            if !categoryChoices.isEmpty {
                FilterChoiceRow(
                    Text("Category"),
                    icon: "square.grid.2x2",
                    value: categoryFilter.isEmpty ? nil : (SpeciesCategory.displayName(categoryFilter) ?? categoryFilter),
                    color: .indigo,
                    selection: $categoryFilter.animation(),
                    negate: $categoryNegate,
                    hasValue: !categoryFilter.isEmpty
                ) {
                    Text(NSLocalizedString("All", bundle: Bundle.forAppLanguage(), comment: "Filter menu option for selecting all items"))
                        .tag("")
                    ForEach(categoryChoices, id: \.self) { category in
                        Text(verbatim: SpeciesCategory.displayName(category) ?? category).tag(category)
                    }
                }
            }

            ForEach(Array(taxonChoices.enumerated()), id: \.element.rank) { index, choice in
                if index > 0 || !categoryChoices.isEmpty {
                    Divider()
                }
                FilterChoiceRow(
                    Text(verbatim: INaturalistUpdater.localizedRank(choice.rank)),
                    icon: "leaf",
                    value: selectedGroup(in: choice.rank).map { Species.groupLabel(name: $0, commonName: groupCommonNames[$0]) },
                    color: .green,
                    selection: groupSelection(for: choice.rank),
                    negate: $taxonNegate,
                    hasValue: selectedGroup(in: choice.rank) != nil
                ) {
                    Text(NSLocalizedString("All", bundle: Bundle.forAppLanguage(), comment: "Filter menu option for selecting all items"))
                        .tag("")
                    ForEach(choice.names, id: \.self) { name in
                        Text(verbatim: Species.groupLabel(name: name, commonName: groupCommonNames[name])).tag(name)
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .filterCardBackground()
    }

    /// The group chosen in `rank` (`taxonFilter` is "rank|name"), or nil.
    private func selectedGroup(in rank: String) -> String? {
        let prefix = "\(rank)|"
        guard taxonFilter.hasPrefix(prefix) else { return nil }
        return String(taxonFilter.dropFirst(prefix.count))
    }

    /// Selection for one rank's row: a name sets the group (replacing any other rank's);
    /// "All" ("") clears it only when this rank holds the group.
    private func groupSelection(for rank: String) -> Binding<String> {
        Binding(
            get: { selectedGroup(in: rank) ?? "" },
            set: { name in
                withAnimation {
                    if !name.isEmpty {
                        taxonFilter = "\(rank)|\(name)"
                    } else if selectedGroup(in: rank) != nil {
                        taxonFilter = ""
                    }
                }
            }
        )
    }

    private var resetSection: some View {
        Group {
            if activeFilterCount > 0 {
                Button(role: .destructive) {
                    withAnimation { reset() }
                } label: {
                    HStack {
                        Image(systemName: "arrow.counterclockwise.circle.fill")
                            .font(.title3)
                        Text(verbatim: resetButtonLabel)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.red.opacity(0.15))
                    .foregroundStyle(.red)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.red.opacity(0.3), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }
    }

    private var resetButtonLabel: String {
        activeFilterCount == 1
            ? NSLocalizedString("Reset 1 filter", bundle: Bundle.forAppLanguage(), comment: "Reset button label when exactly one filter is active.")
            : String(format: NSLocalizedString("Reset %lld filters", bundle: Bundle.forAppLanguage(), comment: "Reset button label showing the number of active filters (plural)."), activeFilterCount)
    }
}

/// Sightings not in the catalogue in a sheet, as `SpeciesSheet` shows a catalogue species. The
/// page is the sheet's first page, so its own dismiss (after "Add to Catalogue" or a link)
/// closes the sheet.
struct UnlinkedSightingsSheet: View {
    let name: String
    let dives: [Dive]
    let numberMap: [PersistentIdentifier: Int]
    var onChanged: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            UnlinkedSightingsView(name: name, dives: dives, numberMap: numberMap, onChanged: onChanged)
                #if os(iOS)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        closeToolbarButton { dismiss() }
                    }
                }
                #endif
                // macOS: the close button (and Escape), and `\.sheetDismiss`, so the dives
                // the page opens get the button too.
                .closeSheetButtonOnMac { dismiss() }
        }
    }
}

private extension View {
    /// iOS 26 / macOS 26: the soft (blurred) scroll edge under the toolbar, as on the other
    /// tabs. The system picks the hard (nearly opaque) edge for a plain-style List. No scroll
    /// edge effect exists before, so the view is returned unchanged.
    @ViewBuilder
    func softTopScrollEdge() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    /// A List row drawn on the tab background: no row background or separator.
    func clearListRow() -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// One statistic (icon, label, value in a pill), styled as a filter chip but not a button:
/// it only shows the number.
private struct MarineLifeStatChip: View {
    let label: LocalizedStringKey
    let icon: String
    let color: Color
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
                .accessibilityHidden(true)

            Text(label)
                .font(.subheadline)

            Text(verbatim: value)
                .font(.caption2)
                .fontWeight(.bold)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.gray.opacity(0.3)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.gray.opacity(0.1)))
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    MarineLifeView()
        .modelContainer(for: Dive.self, inMemory: true)
}

/// A species' latest sighting for Marine Life's "last seen": the one whose dive started last
/// (`timestamp`, never `calendarDate`), with that dive's import offset, which gives the month shown.
struct LatestSighting: Equatable {
    let timestamp: Date
    let importUTCOffsetSeconds: Int?

    /// `current`, or the sighting at `timestamp` when it started later.
    static func latest(_ current: LatestSighting?, _ timestamp: Date, offset: Int?) -> LatestSighting {
        if let current, current.timestamp >= timestamp { return current }
        return LatestSighting(timestamp: timestamp, importUTCOffsetSeconds: offset)
    }

    /// The dive computer's clock day of the sighting (`WallClock.calendarDate`).
    var calendarDate: Date { WallClock.calendarDate(of: timestamp, offsetSeconds: importUTCOffsetSeconds) }
}
