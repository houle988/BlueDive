import Foundation
import SwiftData
import Testing
@testable import BlueDive

/// The category a species gets from its iNaturalist link (`INaturalistUpdater.suggestedCategory`
/// and `category(_:previousClassification:newClassification:)`), and a corrected link
/// (`INaturalistUpdater.apply`) replacing the category the previous taxon suggested.
@MainActor
struct SpeciesCategoryLinkTests {
    /// A classification, root first, from (rank, name) pairs.
    private func classification(_ ranks: [(String, String)]) -> [INaturalistService.Rank] {
        ranks.enumerated().map { INaturalistService.Rank(rank: $1.0, name: $1.1, id: $0 + 1) }
    }

    private var anemone: [INaturalistService.Rank] {
        classification([("kingdom", "Animalia"), ("phylum", "Cnidaria"), ("class", "Anthozoa"),
                        ("species", "Metridium senile")])
    }

    /// A sea cucumber: its subclass Actinopoda must not read as a fish.
    private var seaCucumber: [INaturalistService.Rank] {
        classification([("kingdom", "Animalia"), ("phylum", "Echinodermata"), ("class", "Holothuroidea"),
                        ("subclass", "Actinopoda"), ("species", "Psolus fabricii")])
    }

    private var unmatched: [INaturalistService.Rank] {
        classification([("kingdom", "Animalia"), ("phylum", "Bryozoa"), ("species", "Membranipora membranacea")])
    }

    private let cnidarian = SpeciesCategory.cnidarian.storedValue
    private let echinoderm = SpeciesCategory.echinoderm.storedValue

    // MARK: - Suggested category

    @Test func suggestedCategoryFollowsTheClassification() {
        #expect(INaturalistUpdater.suggestedCategory(for: anemone) == .cnidarian)
        #expect(INaturalistUpdater.suggestedCategory(for: seaCucumber) == .echinoderm)
        #expect(INaturalistUpdater.suggestedCategory(for: unmatched) == nil)
        // Sharks and rays before the other cartilaginous fishes.
        let ray = classification([("kingdom", "Animalia"), ("class", "Chondrichthyes"),
                                  ("subclass", "Elasmobranchii"), ("species", "Hypanus americanus")])
        #expect(INaturalistUpdater.suggestedCategory(for: ray) == .sharkRay)
    }

    // MARK: - Category on linking

    @Test func firstLinkFillsOnlyAnEmptyCategory() {
        #expect(INaturalistUpdater.category(nil, previousClassification: nil, newClassification: seaCucumber) == echinoderm)
        #expect(INaturalistUpdater.category("", previousClassification: nil, newClassification: seaCucumber) == echinoderm)
        // A category the user chose before the first link is kept.
        #expect(INaturalistUpdater.category(cnidarian, previousClassification: nil, newClassification: seaCucumber) == cnidarian)
    }

    @Test func correctedLinkReplacesThePreviousTaxonsSuggestion() {
        #expect(INaturalistUpdater.category(cnidarian, previousClassification: anemone,
                                            newClassification: seaCucumber) == echinoderm)
        // The new taxon suggests none: the previous taxon's suggestion is not kept either.
        #expect(INaturalistUpdater.category(cnidarian, previousClassification: anemone,
                                            newClassification: unmatched) == nil)
    }

    @Test func correctedLinkKeepsTheUsersCategory() {
        // A default category other than the previous taxon's suggestion: chosen by the user.
        let mollusc = SpeciesCategory.mollusc.storedValue
        #expect(INaturalistUpdater.category(mollusc, previousClassification: anemone,
                                            newClassification: seaCucumber) == mollusc)
        // A custom category.
        #expect(INaturalistUpdater.category("Nudibranchs", previousClassification: anemone,
                                            newClassification: seaCucumber) == "Nudibranchs")
    }

    // MARK: - Applying a corrected link

    /// A species linked to a wrong taxon, then corrected (a reported case): it takes the
    /// corrected taxon's category, as it takes its scientific name.
    @Test func correctingALinkUpdatesTheCategory() async throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let species = Species(commonName: "Test Species")
        container.mainContext.insert(species)
        try container.mainContext.save()
        let id = species.persistentModelID

        #expect(await INaturalistUpdater.apply(taxon(id: 1, "Metridium senile", anemone),
                                               toSpecies: id, container: container))
        #expect(try stored(id, in: container).category == cnidarian)

        #expect(await INaturalistUpdater.apply(taxon(id: 2, "Psolus fabricii", seaCucumber),
                                               toSpecies: id, container: container))
        let corrected = try stored(id, in: container)
        #expect(corrected.inatTaxonID == 2)
        #expect(corrected.scientificName == "Psolus fabricii")
        #expect(corrected.category == echinoderm)
    }

    /// A taxon without a photo, so applying it downloads nothing.
    private func taxon(id: Int, _ name: String, _ ranks: [INaturalistService.Rank]) -> INaturalistService.Taxon {
        INaturalistService.Taxon(id: id, name: name, rank: "species", localizedCommonName: nil,
                                 englishCommonName: nil, languageCode: "en", classification: ranks,
                                 wikipediaURL: nil, wikipediaSummary: nil, photoURL: nil,
                                 photoAttribution: nil, photoLicense: nil)
    }

    /// The species as saved (`apply` saves in a context of its own).
    private func stored(_ id: PersistentIdentifier, in container: ModelContainer) throws -> Species {
        try #require(ModelContext(container).model(for: id) as? Species)
    }
}
