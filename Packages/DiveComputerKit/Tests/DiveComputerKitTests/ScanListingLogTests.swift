import Foundation
import Testing
@testable import DiveComputerKit

/// The `[BLE SCAN] Listed:` diagnostic lines (`ScanListingLog`, `DECISIONS.md` L20) and the
/// name rule they report (`BLENameResolver.matchedRule`). Made-up identifiers, names and values.
@Suite struct ScanListingLogTests {

    private let id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    // MARK: - Matched rule

    @Test func ruleNamesTheStepThatListsTheName() {
        #expect(BLENameResolver.matchedRule("S1123") == "pattern 'S1' (prefix)")
        #expect(BLENameResolver.matchedRule("Smart Thing") == "prefix table 'Smart'")
        #expect(BLENameResolver.matchedRule("FH020399") == "Oceanic/Pelagic model code")
        #expect(BLENameResolver.matchedRule("6_1A2B") == "Cressi model code")
        #expect(BLENameResolver.matchedRule("Perdix 2 1234") == "pattern 'Perdix 2' (substring)")
        #expect(BLENameResolver.matchedRule("1234075678")
                == "libdivecomputer filter (Halcyon Symbios HUD), Symbios model from the name")
        #expect(BLENameResolver.matchedRule("Speaker") == nil)
    }

    /// For every sample name: a rule exactly when the name resolves, the step named is the
    /// first of `resolve`'s steps that gives a model, and the model is `resolve`'s.
    @Test(arguments: LegacyCatalog.shared.resolutions)
    func ruleNamesTheStepResolveUses(_ sample: LegacyCatalog.Resolution) {
        let name = sample.name
        let resolved = BLENameResolver.resolve(name)
        let matched = BLENameResolver.matchedRuleAndModel(name)
        #expect((matched != nil) == (resolved != nil), "\(name)")
        guard let matched, let resolved else { return }
        #expect(matched.family == resolved.family && matched.modelID == resolved.modelID, "\(name)")
        let expectedStep: String
        if BLENameResolver.oceanicModel(name) != nil {
            expectedStep = "Oceanic/Pelagic model code"
        } else if BLENameResolver.cressiModel(name) != nil {
            expectedStep = "Cressi model code"
        } else if BLENameResolver.prefixModel(name) != nil {
            expectedStep = "prefix table"
        } else if let entry = BLENameResolver.patternTable.first(where: {
                      $0.match == .prefix ? name.utf8.starts(with: $0.pattern.utf8) : name.range(of: $0.pattern, options: .literal) != nil }),
                  DescriptorLookup.first(vendor: entry.vendor, product: entry.product) != nil {
            expectedStep = "pattern '\(entry.pattern)'"
        } else {
            expectedStep = "libdivecomputer filter"
        }
        #expect(matched.rule.hasPrefix(expectedStep), "\(name): \(matched.rule)")
    }

    @Test func ruleLineGivesTheModel() {
        #expect(ScanListingLog.rule(for: "S1123") == "pattern 'S1' (prefix) → Oceans S1")
        #expect(ScanListingLog.rule(for: "Speaker") == "none for this name (listed by the app's filter, e.g. a stored identifier, or under another name)")
    }

    // MARK: - Which line

    @Test func firstPacketGetsTheListedLineThenOnlyAddedServices() {
        var tracker = ScanLogTracker()
        #expect(tracker.entry(for: id, services: ["a"]) == .listed)
        #expect(tracker.entry(for: id, services: ["a"]) == nil)
        #expect(tracker.entry(for: id, services: ["b", "a", "c", "b"]) == .addedServices(["b", "c"]))
        #expect(tracker.entry(for: id, services: ["c", "b"]) == nil)
        #expect(tracker.entry(for: id, services: []) == nil)
    }

    @Test func eachDeviceIsTrackedOnItsOwn() {
        var tracker = ScanLogTracker()
        let other = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        #expect(tracker.entry(for: id, services: ["a"]) == .listed)
        #expect(tracker.entry(for: other, services: ["a"]) == .listed)
    }

    /// A new scan (or a cleared list) logs devices still listed from before again.
    @Test func resetLogsEveryDeviceAgain() {
        var tracker = ScanLogTracker()
        #expect(tracker.entry(for: id, services: ["a"]) == .listed)
        tracker.reset()
        #expect(tracker.entry(for: id, services: ["a"]) == .listed)
    }

    // MARK: - Lines

    @Test func listedLineWithEverything() {
        let advertisement = ScanAdvertisement(localName: "S1abc", serviceUUIDs: ["0000180a-0000-1000-8000-00805f9b34fb",
                                                                                 "6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
                                              manufacturerCompanyID: 0x004C, manufacturerDataLength: 9,
                                              isConnectable: true, rssi: -61)
        let line = ScanListingLog.listedLine(id: id, listedName: "S1abc", gapName: "S1abc", advertisement: advertisement)
        #expect(line == "[BLE SCAN] Listed: S1abc 00000000-0000-4000-8000-000000000001, GAP name 'S1abc'"
                + ", advertised name 'S1abc', RSSI -61, connectable yes"
                + ", services 0000180a-0000-1000-8000-00805f9b34fb 6e400001-b5a3-f393-e0a9-e50e24dcca9e (dive computer service)"
                + ", manufacturer data company 0x004C, 9 bytes, rule pattern 'S1' (prefix) → Oceans S1")
    }

    @Test func listedLineWithNothing() {
        let line = ScanListingLog.listedLine(id: id, listedName: "S1", gapName: nil,
                                             advertisement: ScanAdvertisement(rssi: -90))
        #expect(line == "[BLE SCAN] Listed: S1 00000000-0000-4000-8000-000000000001, GAP name none"
                + ", advertised name none, RSSI -90, connectable unknown, services none"
                + ", manufacturer data none, rule pattern 'S1' (prefix) → Oceans S1")
    }

    @Test func addedServicesLine() {
        #expect(ScanListingLog.addedServicesLine(id: id, services: ["0000fefb-0000-1000-8000-00805f9b34fb"])
                == "[BLE SCAN] 00000000-0000-4000-8000-000000000001 also advertises: "
                + "0000fefb-0000-1000-8000-00805f9b34fb (dive computer service)")
    }

    @Test func manufacturerCompanyID() {
        #expect(ScanAdvertisement.companyID(of: Data([0x4C, 0x00, 0x02])) == 0x004C)
        #expect(ScanAdvertisement.companyID(of: Data([0x01])) == nil)
    }
}
