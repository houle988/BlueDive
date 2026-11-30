import Testing
@testable import BlueDive

/// CNS of merged dives (`Dive.mergedCNSPercentage`): a computer that carries the residual load
/// into the next dive is not counted twice; one that resets it is added; no 100 % cap.
@MainActor
struct MergedCNSTests {

    @Test func carriedLoadKeepsTheHigherValue() {
        #expect(Dive.mergedCNSPercentage(earlier: 40, later: 55, laterStartsWithCarriedLoad: true) == 55)
        #expect(Dive.mergedCNSPercentage(earlier: 60, later: 45, laterStartsWithCarriedLoad: true) == 60)
    }

    @Test func resetCounterAddsBothLoads() {
        #expect(Dive.mergedCNSPercentage(earlier: 40, later: 30, laterStartsWithCarriedLoad: false) == 70)
    }

    @Test func totalIsNotCappedAtOneHundred() {
        #expect(Dive.mergedCNSPercentage(earlier: 70, later: 50, laterStartsWithCarriedLoad: false) == 120)
    }

    @Test func missingValueKeepsTheOther() {
        #expect(Dive.mergedCNSPercentage(earlier: nil, later: 30, laterStartsWithCarriedLoad: false) == 30)
        #expect(Dive.mergedCNSPercentage(earlier: 25, later: nil, laterStartsWithCarriedLoad: true) == 25)
        #expect(Dive.mergedCNSPercentage(earlier: nil, later: nil, laterStartsWithCarriedLoad: false) == nil)
    }
}
