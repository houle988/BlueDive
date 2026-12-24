import Foundation
import Testing
import SwiftData
import DiveComputerKit
@testable import BlueDive

/// The Bluetooth sync results' Dive Computer card (issue #162): whether a downloaded computer is in
/// Equipment, the serial it is added with, and saving a download's new dives for a diver. All
/// serials, names and dives are made up.
@MainActor
struct SyncedComputerCardTests {

    // MARK: - Equipment status

    @Test func computerWithoutAnEquipmentMatchIsNotInEquipment() {
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d", computers: []) == .notInEquipment)
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d",
                                        computers: [("99999999", "Ann"), (nil, "Bob")]) == .notInEquipment)
    }

    @Test func matchWithoutDiverIsToldApartFromNoMatch() {
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d", computers: [("1A2B3C4D", "")]) == .noDiver)
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d", computers: [("1a2b3c4d", " ")]) == .noDiver)
    }

    @Test func matchWithDiverGivesTheDiver() {
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d", computers: [(" 1A2B3C4D ", " Ann ")]) == .diver("Ann"))
        // An item without a diver beside one with a diver: the diver, as resolveGearDiverName gives.
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d",
                                        computers: [("1a2b3c4d", ""), ("1a2b3c4d", "Ann")]) == .diver("Ann"))
    }

    @Test func conflictingDiversAreToldApartFromNoDiver() {
        #expect(equipmentComputerStatus(forSerial: "1a2b3c4d",
                                        computers: [("1a2b3c4d", "Ann"), ("1A2B3C4D", "Bob")]) == .conflictingDivers)
    }

    // MARK: - Serial added to Equipment

    /// The serial is added in the form the computer shows; it must match the stored form.
    @Test(arguments: [
        ("00003039", DeviceFamily.oceanicAtom2),      // shown 012345
        ("000f4240", DeviceFamily.oceanicAtom2),      // beyond 6 digits: shown as stored, 000F4240
        ("075bcd15", DeviceFamily.uwatecSmart),       // shown 123456789
        ("00bc614e", DeviceFamily.uwatecSmart),       // shown 12345678
        ("89abcdef", DeviceFamily.halcyonSymbios),    // shown 2309737967
        ("499602d2", DeviceFamily.suuntoEonSteel),    // shown 1234567890
        ("1a2b3c4d", DeviceFamily.shearwaterPetrel),  // shown 1A2B3C4D
        ("12345678", DeviceFamily.shearwaterPetrel),  // hexadecimal made of digits
    ])
    func displayedSerialMatchesTheStoredSerial(stored: String, family: DeviceFamily) {
        let added = DiveComputerSerial.displayText(stored, family: family)
        #expect(equipmentComputerStatus(forSerial: stored, computers: [(added, "Ann")]) == .diver("Ann"))
    }

    /// A MacDive file writes a Scubapro serial in decimal: the decimal form added here matches it.
    @Test func decimalSerialAlsoMatchesAFileImportsDecimalSerial() {
        let added = DiveComputerSerial.displayText("00bc614e", family: .uwatecSmart)
        #expect(added == "12345678")
        #expect(equipmentComputerStatus(forSerial: "12345678", computers: [(added, "Ann")]) == .diver("Ann"))
    }

    @Test func addedComputerIsFoundByTheImportsDiverLookup() throws {
        let context = try makeContext()
        context.insert(Gear(name: "Test Computer", category: GearCategory.computer.rawValue,
                            serialNumber: DiveComputerSerial.displayText("075bcd15", family: .uwatecSmart),
                            diverName: "Ann"))
        try context.save()
        #expect(resolveGearDiverName(forSerial: "075bcd15", in: context) == "Ann")
    }

    // MARK: - Manufacturer and model added to Equipment

    /// The model chosen in Search Devices (here Tern TX, which shares Tern's model number) gives
    /// Equipment's manufacturer and model, not the first model with that number.
    @Test func chosenModelGivesManufacturerAndModel() {
        let record = DeviceFingerprint(serial: "1a2b3c4d", computerName: "Shearwater Tern TX",
                                       fingerprintData: Data(), family: .shearwaterPetrel, model: 12)
        #expect(record.catalogModel?.manufacturer == "Shearwater")
        #expect(record.catalogModel?.productName == "Tern TX")
    }

    /// Models sharing a number that the record's name does not tell apart give nothing, so
    /// Equipment's manufacturer and model stay empty rather than guessed.
    @Test func ambiguousModelGivesNoManufacturerOrModel() {
        let record = DeviceFingerprint(serial: "1a2b3c4d", computerName: "Tern 1A2B",
                                       fingerprintData: Data(), family: .shearwaterPetrel, model: 12)
        #expect(record.catalogModel == nil)
    }

    // MARK: - Model chosen for the dives' name

    private static let tern = DeviceCatalog.model(named: "Shearwater Tern")
    private static let ternTX = DeviceCatalog.model(named: "Shearwater Tern TX")

    /// This session's model override wins over the known device's record.
    @Test func overrideBeatsTheRecordedModel() throws {
        let override = try #require(Self.ternTX)
        let recorded = try #require(Self.tern)
        let chosen = DeviceFingerprint.chosenModel(
            override: override, recorded: recorded, storedFamily: .shearwaterPetrel, storedModelID: 12)
        #expect(chosen?.name == "Shearwater Tern TX")
    }

    /// A Tern TX recorded on the known device names the dives "Tern TX", not the first model
    /// sharing its number ("Tern"); likewise a G2 Console.
    @Test func recordedModelNamesSiblingModels() throws {
        let ternTX = try #require(Self.ternTX)
        #expect(DeviceFingerprint.chosenModel(
            override: nil, recorded: ternTX, storedFamily: ternTX.family, storedModelID: ternTX.modelID)?.name
            == "Shearwater Tern TX")
        let console = try #require(DeviceCatalog.model(named: "Scubapro G2 Console"))
        #expect(DeviceFingerprint.chosenModel(
            override: nil, recorded: console, storedFamily: console.family, storedModelID: console.modelID)?.name
            == "Scubapro G2 Console")
    }

    /// A record of another model number or family (left by another computer) is not used.
    @Test func recordOfAnotherModelIsIgnored() throws {
        let ternTX = try #require(Self.ternTX)
        #expect(DeviceFingerprint.chosenModel(
            override: nil, recorded: ternTX, storedFamily: ternTX.family, storedModelID: ternTX.modelID + 1) == nil)
        #expect(DeviceFingerprint.chosenModel(
            override: nil, recorded: ternTX, storedFamily: .uwatecSmart, storedModelID: ternTX.modelID) == nil)
    }

    /// An override the computer contradicted (it reported another model number of its family)
    /// is not used; the record, when it matches, is.
    @Test func overrideOfAnotherModelIsIgnored() throws {
        let ternTX = try #require(Self.ternTX)
        let tern = try #require(Self.tern)
        #expect(DeviceFingerprint.chosenModel(
            override: ternTX, recorded: nil, storedFamily: ternTX.family, storedModelID: ternTX.modelID + 1) == nil)
        #expect(DeviceFingerprint.chosenModel(
            override: ternTX, recorded: tern, storedFamily: .uwatecSmart, storedModelID: ternTX.modelID) == nil)
    }

    /// Nothing chosen or recorded: nil, so the import keeps naming the dives as before.
    @Test func nothingKnownGivesNoChoice() {
        #expect(DeviceFingerprint.chosenModel(
            override: nil, recorded: nil, storedFamily: .shearwaterPetrel, storedModelID: 12) == nil)
    }

    // MARK: - Saving the new dives for a diver

    @Test func newDivesTakeTheDiversNextNumbersAndSurfaceInterval() throws {
        let context = try makeContext()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let hour: TimeInterval = 3600
        // Ann's last dive ends 3 h before the download's first dive; Bob dived 1 h before it.
        context.insert(dive(number: 1, diver: "Ann", at: start - 30 * hour))
        context.insert(dive(number: 2, diver: "Ann", at: start - 3 * hour - 40 * 60))  // ends at start - 3 h
        context.insert(dive(number: 7, diver: "Bob", at: start - 1 * hour - 40 * 60))  // ends at start - 1 h
        // The download, saved without a diver, its first surface interval measured from Bob's dive.
        let first = dive(number: 1, diver: "", at: start, surfaceInterval: "1h 00m", repetitive: true)
        let second = dive(number: 2, diver: "", at: start + 2 * hour, surfaceInterval: "1h 20m", repetitive: true)
        context.insert(first)
        context.insert(second)
        try context.save()

        BluetoothBatchSequencing.assign([second, first], toDiver: " Ann ",
                                        firstOfDownload: first.persistentModelID, in: context)

        #expect(first.diverName == "Ann" && second.diverName == "Ann")
        #expect(first.diveNumber == 3 && second.diveNumber == 4)
        // Measured again from Ann's own dive; the second one's, from the download, is kept.
        #expect(first.surfaceInterval == "3h 00m" && first.isRepetitiveDive)
        #expect(second.surfaceInterval == "1h 20m")
    }

    @Test func firstDiveOfDownloadNotNewKeepsItsSurfaceInterval() throws {
        let context = try makeContext()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(dive(number: 4, diver: "Ann", at: start - 86_400 * 3))
        let new = dive(number: 1, diver: "", at: start, surfaceInterval: "0h 45m", repetitive: true)
        context.insert(new)
        try context.save()

        BluetoothBatchSequencing.assign([new], toDiver: "Ann", firstOfDownload: nil, in: context)

        #expect(new.diveNumber == 5)
        #expect(new.surfaceInterval == "0h 45m" && new.isRepetitiveDive)
    }

    @Test func diverWithoutDivesStartsAtOneWithNoSurfaceInterval() throws {
        let context = try makeContext()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let new = dive(number: 12, diver: "", at: start, surfaceInterval: "2h 00m", repetitive: true)
        context.insert(new)
        try context.save()

        BluetoothBatchSequencing.assign([new], toDiver: "Ann", firstOfDownload: new.persistentModelID, in: context)

        #expect(new.diveNumber == 1)
        #expect(new.surfaceInterval == "0h 00m" && !new.isRepetitiveDive)
    }

    /// A failed save puts back exactly what `assign` wrote, leaving other dives' edits alone.
    @Test func assignedValuesAreRestoredAfterAFailedSave() throws {
        let context = try makeContext()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(dive(number: 6, diver: "Ann", at: start - 86_400))
        let new = dive(number: 1, diver: "", at: start, surfaceInterval: "1h 10m", repetitive: true)
        let other = dive(number: 9, diver: "Bob", at: start - 3600)
        context.insert(new)
        context.insert(other)
        try context.save()
        other.siteName = "Unsaved edit"

        let previous = BluetoothBatchSequencing.AssignedValues([new])
        BluetoothBatchSequencing.assign([new], toDiver: "Ann", firstOfDownload: new.persistentModelID, in: context)
        #expect(new.diverName == "Ann" && new.diveNumber == 7)
        previous.restore()

        #expect(new.diverName == "" && new.diveNumber == 1)
        #expect(new.surfaceInterval == "1h 10m" && new.isRepetitiveDive)
        #expect(other.siteName == "Unsaved edit")
    }

    @Test func surfaceIntervalMatchesTheImports() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DiveImportMapper.surfaceInterval(from: nil, to: start) == ("0h 00m", false))
        #expect(DiveImportMapper.surfaceInterval(from: start + 60, to: start) == ("0h 00m", false))
        #expect(DiveImportMapper.surfaceInterval(from: start - 3 * 3600 - 5 * 60, to: start) == ("3h 05m", true))
        #expect(DiveImportMapper.surfaceInterval(from: start - 86_400 - 3600, to: start) == ("1d 1h 00m", false))
    }

    // MARK: - Helpers

    /// Kept for the test's lifetime: a context does not keep its container alive.
    private let container: ModelContainer

    init() throws {
        container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                          cloudKitDatabase: .none))
    }

    private func makeContext() throws -> ModelContext {
        container.mainContext
    }

    private func dive(number: Int, diver: String, at timestamp: Date,
                      surfaceInterval: String = "0h 00m", repetitive: Bool = false) -> Dive {
        // 40 minutes long.
        Dive(diveNumber: number, timestamp: timestamp, surfaceInterval: surfaceInterval,
             diverName: diver, isRepetitiveDive: repetitive, duration: 40)
    }
}
