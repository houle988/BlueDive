import Foundation
import SwiftData
import Testing
@testable import BlueDive

/// Deleting sightings from Marine Life: a species with its sightings
/// (`SpeciesCatalog.deleteWithSightings`), the unlinked sightings of a name
/// (`SpeciesCatalog.deleteUnlinkedSightings`), and the dive rows' badges afterwards
/// (`DiveStore.commitBadges`).
@MainActor
struct SpeciesSightingDeletionTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func dive(_ diver: String, in context: ModelContext) -> Dive {
        let dive = Dive(diverName: diver)
        context.insert(dive)
        return dive
    }

    @discardableResult
    private func sight(_ name: String, on dive: Dive?, species: Species? = nil, in context: ModelContext) -> MarineSight {
        let sight = MarineSight(name: name)
        context.insert(sight)
        sight.dive = dive
        sight.species = species
        return sight
    }

    private func sightNames(in context: ModelContext) throws -> [String] {
        try context.fetch(FetchDescriptor<MarineSight>()).map(\.name).sorted()
    }

    /// The species, its linked sightings and the unlinked ones recorded under its other names
    /// go, on every diver's dives; another species' sightings and the photos stay.
    @Test func deletingASpeciesWithSightingsRemovesThemEverywhere() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let lobster = Species(commonName: "Test Lobster")
        lobster.altNames = ["Hummer"]
        let crab = Species(commonName: "Test Crab")
        context.insert(lobster)
        context.insert(crab)
        let first = dive("Diver A", in: context)
        let second = dive("Diver B", in: context)
        sight("Test Lobster", on: first, species: lobster, in: context)
        sight("hummer ", on: second, in: context)
        sight("Test Crab", on: first, species: crab, in: context)
        sight("Unrelated", on: second, in: context)
        // On no dive: counted nowhere (not as another diver's) and kept.
        sight("Test Lobster", on: nil, species: lobster, in: context)
        // A blank name: Marine Life never lists it, so it is not counted or deleted either.
        sight("  ", on: first, species: lobster, in: context)
        let photo = DivePhoto()
        context.insert(photo)
        photo.attach(to: first)
        photo.species = [lobster]
        try context.save()

        let summary = SpeciesCatalog.deletionSummary(named: lobster.commonName,
                                                     of: SpeciesCatalog.sightings(of: lobster, in: context),
                                                     diverName: "Diver A")
        #expect(summary.sightings == 2)
        #expect(summary.dives == 2)
        #expect(summary.otherDiversSightings == 1)

        let changed = SpeciesCatalog.deleteWithSightings(lobster, in: context)
        #expect(changed == [first.id, second.id])
        #expect(try sightNames(in: context) == ["  ", "Test Crab", "Test Lobster", "Unrelated"])
        #expect(try context.fetch(FetchDescriptor<Species>()).map(\.commonName) == ["Test Crab"])
        #expect(try context.fetch(FetchDescriptor<DivePhoto>()).count == 1)
        #expect(photo.dive?.id == first.id)
    }

    /// An unlinked name another species is known by first stays with that species.
    @Test func aNameAnotherSpeciesIsKnownByIsKept() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let first = Species(commonName: "Test Grouper")
        first.altNames = ["Mero"]
        let second = Species(commonName: "Mero")
        context.insert(first)
        context.insert(second)
        let d = dive("Diver A", in: context)
        sight("Mero", on: d, in: context)
        try context.save()

        #expect(SpeciesCatalog.sightings(of: first, in: context).isEmpty)
        SpeciesCatalog.deleteWithSightings(first, in: context)
        #expect(try sightNames(in: context) == ["Mero"])
    }

    /// With a diver filter, only that diver's unlinked sightings of the name go; without one,
    /// every diver's. A sighting on no dive is listed nowhere, so it is never deleted.
    @Test func deletingUnlinkedSightingsFollowsTheDiverFilter() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let mine = dive("Diver A", in: context)
        let theirs = dive("Diver B", in: context)
        sight("Keyword", on: mine, in: context)
        sight("KEYWORD", on: theirs, in: context)
        sight("Keyword", on: nil, in: context)
        sight("Keyword two", on: mine, in: context)
        try context.save()

        let changed = SpeciesCatalog.deleteUnlinkedSightings(named: "keyword", diverName: "Diver A", in: context)
        #expect(changed == [mine.id])
        #expect(try sightNames(in: context) == ["KEYWORD", "Keyword", "Keyword two"])

        let rest = SpeciesCatalog.deleteUnlinkedSightings(named: "Keyword", diverName: nil, in: context)
        #expect(rest == [theirs.id])
        #expect(try sightNames(in: context) == ["Keyword", "Keyword two"])
    }

    /// The batch badge refresh clears the deleted names and the fish badge, although no dive
    /// was added or removed (a full rebuild would keep them).
    @Test func commitBadgesClearsTheDeletedNames() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let d = dive("Diver A", in: context)
        let other = dive("Diver A", in: context)
        sight("Keyword", on: d, in: context)
        sight("Keyword", on: other, in: context)
        sight("Kept", on: other, in: context)
        try context.save()
        let sights = try context.fetch(FetchDescriptor<MarineSight>())
        let store = DiveStore(writesWidgetData: false)
        store.rebuildDerivedDiveState(dives: [d, other], allMarineSights: sights, selectedDiver: "")
        #expect(store.cachedSummaries.first { $0.id == d.id }?.hasFish == true)

        let version = store.sightingsVersion
        let changed = SpeciesCatalog.deleteUnlinkedSightings(named: "Keyword", diverName: nil, in: context)
        store.commitBadges(for: changed)

        let row = store.cachedSummaries.first { $0.id == d.id }
        #expect(row?.hasFish == false)
        #expect(row?.seenFishNames.isEmpty == true)
        #expect(store.cachedSummaries.first { $0.id == other.id }?.seenFishNames == ["Kept"])
        #expect(store.cachedFilteredSummaries.first { $0.id == d.id }?.hasFish == false)
        #expect(store.sightingsVersion != version)
    }
}
