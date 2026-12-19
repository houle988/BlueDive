import Foundation
import Testing
@testable import BlueDive

/// The GF Low/High read from `Dive.decompressionAlgorithm` (`Dive.gradientFactors(in:)`,
/// `recordedGFHigh`), used by the dive chart's GF High line, the Gas tab, the PDF and the UDDF
/// export. All values are made up.
@MainActor
struct RecordedGradientFactorsTests {

    @Test func readsEverySourceFormat() throws {
        #expect(try #require(Dive.gradientFactors(in: "Bühlmann GF 30/70")) == (30, 70))
        #expect(try #require(Dive.gradientFactors(in: "Bühlmann ZH-L16C GF 40/85")) == (40, 85))
        #expect(try #require(Dive.gradientFactors(in: "Buehlmann GF 40/85")) == (40, 85))
        #expect(try #require(Dive.gradientFactors(in: "ZHL-16C gf 35 / 80")) == (35, 80))
        #expect(try #require(Dive.gradientFactors(in: "GF45/90")) == (45, 90))
    }

    @Test func noGradientFactors() {
        #expect(Dive.gradientFactors(in: "Bühlmann") == nil)
        #expect(Dive.gradientFactors(in: "VPM (2)") == nil)
        #expect(Dive.gradientFactors(in: "") == nil)
    }

    @Test func gfHighLineNeedsANonZeroHigh() throws {
        let dive = Dive(timestamp: Date())
        #expect(dive.recordedGFHigh == nil)
        dive.decompressionAlgorithm = "Bühlmann GF 0/0"
        #expect(try #require(dive.recordedGradientFactors) == (0, 0))
        #expect(dive.recordedGFHigh == nil)
        dive.decompressionAlgorithm = "Bühlmann GF 30/85"
        #expect(dive.recordedGFHigh == 85)
    }

    @Test func removesTheGradientFactorsFromTheAlgorithmText() {
        #expect(Dive.algorithmRemovingGradientFactors("Bühlmann ZH-L16C GF 40/85") == "Bühlmann ZH-L16C")
        #expect(Dive.algorithmRemovingGradientFactors("GF 40/85") == "GF 40/85")
        #expect(Dive.algorithmRemovingGradientFactors("VPM (2)") == "VPM (2)")
    }
}
