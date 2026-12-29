import Foundation
import Testing
@testable import BlueDive

/// The duplicate heuristic's exception for a renamed site (`DuplicateImportExactCopy`): only an
/// exact copy of a dive with a profile matches, never a buddy's dive or a log without a profile.
/// All values are made up.
struct DuplicateImportExactCopyTests {

    private func matches(start: TimeInterval = 0,
                         existingDepth: Double = 18.123456,
                         incomingDepth: Double = 18.123456,
                         existingSeconds: Int? = 2_712,
                         incomingSeconds: Int = 2_712,
                         hasProfile: Bool = true) -> Bool {
        DuplicateImportExactCopy.matches(startDifference: start,
                                         existingDepthMeters: existingDepth,
                                         incomingDepthMeters: incomingDepth,
                                         existingDurationSeconds: existingSeconds,
                                         incomingDurationSeconds: incomingSeconds,
                                         existingHasProfile: hasProfile)
    }

    @Test func exactCopyWithProfileMatches() {
        #expect(matches())
    }

    @Test func buddyDiveOneSecondOrTwoCentimetresOffDoesNotMatch() {
        #expect(!matches(start: 1))
        #expect(!matches(start: -1))
        #expect(!matches(incomingDepth: 18.143456))
        #expect(!matches(incomingSeconds: 2_713))
    }

    @Test func logWithoutProfileDoesNotMatch() {
        // Round values a manual log imported from a file can share with a buddy's.
        #expect(!matches(existingDepth: 18, incomingDepth: 18,
                         existingSeconds: 2_700, incomingSeconds: 2_700, hasProfile: false))
    }

    @Test func diveWithoutRecordedSecondsDoesNotMatch() {
        #expect(!matches(existingSeconds: nil))
    }

    @Test func profileIsNotReadWhenAnotherValueDiffers() {
        var profileRead = false
        let result = DuplicateImportExactCopy.matches(startDifference: 0,
                                                      existingDepthMeters: 18,
                                                      incomingDepthMeters: 19,
                                                      existingDurationSeconds: 2_712,
                                                      incomingDurationSeconds: 2_712,
                                                      existingHasProfile: { profileRead = true; return true }())
        #expect(!result)
        #expect(!profileRead)
    }
}
