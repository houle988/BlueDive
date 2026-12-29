import Foundation
import Testing
@testable import BlueDive

/// The duplicate heuristic's start difference (`DuplicateImportTiming`): stored moments, or the
/// clock times both dives show when both have a recorded import offset. All values are made up.
struct DuplicateImportTimingTests {

    /// 10:00 on a made-up day, read at UTC−5 (stored 15:00 UTC).
    private let firstImport = Date(timeIntervalSince1970: 1_800_000_000)
    private let minusFive = -5 * 3_600
    private let plusOne = 3_600

    @Test func sameMomentIsZero() {
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: minusFive,
                                                      incomingDate: firstImport, incomingOffset: minusFive) == 0)
    }

    @Test func sameClockTimeReadInAnotherZoneIsZero() {
        // The same 10:00 read at UTC+1 is stored 6 hours earlier.
        let reimport = firstImport.addingTimeInterval(-6 * 3_600)
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: minusFive,
                                                      incomingDate: reimport, incomingOffset: plusOne) == 0)
    }

    @Test func withoutAnOffsetOnlyTheMomentCounts() {
        let reimport = firstImport.addingTimeInterval(-6 * 3_600)
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: nil,
                                                      incomingDate: reimport, incomingOffset: plusOne) == 6 * 3_600)
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: minusFive,
                                                      incomingDate: reimport, incomingOffset: nil) == 6 * 3_600)
    }

    @Test func buddyDiveSevenSecondsLaterInAnotherZoneKeepsItsDifference() {
        let buddy = firstImport.addingTimeInterval(-6 * 3_600 + 7)
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: minusFive,
                                                      incomingDate: buddy, incomingOffset: plusOne) == 7)
    }

    @Test func differentClockAndMomentStayFarApart() {
        // Another dive two hours later, read in another zone: neither comparison is close.
        let other = firstImport.addingTimeInterval(2 * 3_600)
        #expect(DuplicateImportTiming.startDifference(existingTimestamp: firstImport, existingOffset: minusFive,
                                                      incomingDate: other, incomingOffset: plusOne) == 2 * 3_600)
    }

    // MARK: - Shared identity for a dive matched only by its clock time

    private func shares(diver: (String, String) = ("", ""), serial: (String, String) = ("", ""),
                        site: (String, String) = ("", "")) -> Bool {
        DuplicateImportTiming.sharesIdentity(incomingDiverName: diver.0, existingDiverName: diver.1,
                                             incomingSerial: serial.0, existingSerial: serial.1,
                                             incomingSiteName: site.0, existingSiteName: site.1)
    }

    @Test func sameDiverSerialOrSiteIsSharedIdentity() {
        #expect(shares(diver: ("Diver A", "diver a")))
        #expect(shares(serial: ("0001e240", "0001e240")))
        #expect(shares(site: ("Reef Point", "Réef point")))
    }

    @Test func buddyDivesWithoutDetailsShareNoIdentity() {
        // Nothing missing on one side is taken as shared: two buddies' files without a diver
        // name, serial or site name are not matched by their clock time alone.
        #expect(!shares())
        #expect(!shares(diver: ("Diver A", ""), serial: ("", "0001e240"), site: ("Reef Point", "")))
        #expect(!shares(diver: ("Diver A", "Diver B"), site: ("Reef Point", "North Wall")))
    }
}
