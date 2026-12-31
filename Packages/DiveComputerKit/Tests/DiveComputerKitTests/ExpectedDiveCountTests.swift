import Testing
@testable import DiveComputerKit

/// The dive count read from the progress values (Docs/DECISIONS.md L23). The event
/// sequences follow `shearwater_petrel.c`, `halcyon_symbios.c`, `cressi_goa.c` and
/// `deepblu_cosmiq.c` as vendored.
struct ExpectedDiveCountTests {

    /// Shearwater: worst-case maximum per manifest page, adjusted once the manifest is read,
    /// then the first dive's download (compressed, so it ends below a whole step).
    @Test func shearwaterAfterTwoManifestPages() {
        let step: UInt32 = 10_000
        let recordCount: UInt32 = 128
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        // Page 1 (full, 2 deleted dives): worst case 1 + 128.
        count.record(current: 0, maximum: step * (1 + recordCount))
        count.record(current: step / 2, maximum: step * (1 + recordCount))
        count.record(current: step, maximum: step * (1 + recordCount))
        // Page 2: worst case grows by 1 + 128 after the first page's adjustment (−2).
        let pageTwoMaximum = step * (2 * (1 + recordCount) - 2)
        count.record(current: step, maximum: pageTwoMaximum)
        count.record(current: 2 * step, maximum: pageTwoMaximum)
        // Manifest read: 2 pages + 84 dives to download.
        let final = step * (2 + 84)
        count.record(current: 2 * step, maximum: final)
        // First dive: download start, blocks, end (compressed: below a whole step).
        count.record(current: 2 * step, maximum: final)
        count.record(current: 2 * step + 4_000, maximum: final)
        count.record(current: 2 * step + 7_300, maximum: final)
        #expect(count.count(for: .shearwaterPetrel) == 84)
    }

    /// An uncompressed first dive ends exactly on the next step: the count is unchanged.
    @Test func shearwaterDiveEndingOnAStep() {
        let step: UInt32 = 10_000
        var count = ExpectedDiveCount()
        count.record(current: step, maximum: step * 129)
        count.record(current: step, maximum: step * (1 + 43))
        count.record(current: step + step / 2, maximum: step * (1 + 43))
        count.record(current: 2 * step, maximum: step * (1 + 43))
        #expect(count.count(for: .shearwaterPetrel) == 43)
    }

    /// Halcyon Symbios: unknown maximum while the logbook downloads, then (n + 1) steps.
    @Test func halcyonAfterLogbook() {
        let step: UInt32 = 1_000
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        count.record(current: 500, maximum: UInt32.max)
        count.record(current: step, maximum: UInt32.max)
        count.record(current: step, maximum: step * (12 + 1))
        count.record(current: step + 400, maximum: step * (12 + 1))
        count.record(current: 2 * step, maximum: step * (12 + 1))
        #expect(count.count(for: .halcyonSymbios) == 12)
    }

    /// Cressi Goa: unknown maximum while the logbook downloads, then (count + 1) steps.
    @Test func cressiAfterLogbook() {
        let step: UInt32 = 1_000
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        count.record(current: 600, maximum: UInt32.max)
        count.record(current: step, maximum: UInt32.max)
        count.record(current: step, maximum: step * (7 + 1))
        count.record(current: step + 300, maximum: step * (7 + 1))
        count.record(current: 2 * step, maximum: step * (7 + 1))
        #expect(count.count(for: .cressiGoa) == 7)
    }

    /// Deepblu Cosmiq, some dives already downloaded: (all + 1) steps during the header pass,
    /// then (new + 1) steps.
    @Test func deepbluWithKnownDives() {
        let step: UInt32 = 1_000
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        count.record(current: 0, maximum: step * (20 + 1))
        count.record(current: 50, maximum: step * (20 + 1))
        count.record(current: step, maximum: step * (5 + 1))
        count.record(current: step + 500, maximum: step * (5 + 1))
        count.record(current: 2 * step, maximum: step * (5 + 1))
        #expect(count.count(for: .deepbluCosmiq) == 5)
    }

    /// Deepblu Cosmiq, every dive new: the header pass announces the final maximum from
    /// position 0, which must not add a dive.
    @Test func deepbluEveryDiveNew() {
        let step: UInt32 = 1_000
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        count.record(current: 0, maximum: step * (20 + 1))
        count.record(current: 500, maximum: step * (20 + 1))
        count.record(current: step, maximum: step * (20 + 1))
        count.record(current: step, maximum: step * (20 + 1))
        count.record(current: 2 * step, maximum: step * (20 + 1))
        #expect(count.count(for: .deepbluCosmiq) == 20)
    }

    /// Values that do not divide exactly give no count, never an estimate.
    @Test func remainderGivesNoCount() {
        var count = ExpectedDiveCount()
        count.record(current: 1_234, maximum: 50_000)
        #expect(count.count(for: .shearwaterPetrel) == nil)
        var oneStep = ExpectedDiveCount()
        oneStep.record(current: 1_000, maximum: 7_500)
        #expect(oneStep.count(for: .cressiGoa) == nil)
    }

    @Test func unknownMaximumGivesNoCount() {
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: UInt32.max)
        #expect(count.count(for: .halcyonSymbios) == nil)
        #expect(ExpectedDiveCount().count(for: .shearwaterPetrel) == nil)
    }

    /// Families whose progress counts bytes or files are never counted.
    @Test func otherFamiliesGiveNoCount() {
        var count = ExpectedDiveCount()
        count.record(current: 0, maximum: 30_000)
        #expect(count.count(for: .suuntoEonSteel) == nil)
        #expect(count.count(for: .oceanicAtom2) == nil)
        #expect(ExpectedDiveCount.rule(for: .suuntoEonSteel) == nil)
    }
}
