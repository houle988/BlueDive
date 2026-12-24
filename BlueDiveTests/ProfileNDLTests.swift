import Foundation
import Testing
@testable import BlueDive

/// When a dive's profile counts as having an NDL to show on the chart (`hasNDLReading`).
struct ProfileNDLTests {

    private func profile(_ ndls: [Double?]) -> [DiveProfilePoint] {
        ndls.enumerated().map { DiveProfilePoint(time: Double($0.offset), depth: 10, ndl: $0.element) }
    }

    @Test func aDiveWithoutNDLHasNone() {
        #expect(!profile([nil, nil, nil]).hasNDLReading)
        #expect(![DiveProfilePoint]().hasNDLReading)
    }

    @Test func anNDLOfZeroForTheWholeDiveIsNoNDL() {
        // MacDive's XML export writes 0 on every sample for a computer that records no NDL.
        #expect(!profile([0, 0, 0]).hasNDLReading)
        #expect(!profile([0, nil, 0]).hasNDLReading)
    }

    @Test func aZeroAmongReadingsIsKept() {
        // 0 while a deco stop is owed, between real readings.
        #expect(profile([99, 12, 0, 0, 5]).hasNDLReading)
        #expect(profile([0, 0, 30]).hasNDLReading)
    }

    @Test func theNoLimitMarkerIsNotAReading() {
        #expect(!profile([ndlSentinel, 0, ndlSentinel]).hasNDLReading)
        #expect(profile([ndlSentinel, 45]).hasNDLReading)
    }
}
