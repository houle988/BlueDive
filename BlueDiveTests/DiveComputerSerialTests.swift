import Foundation
import Testing
import DiveComputerKit
@testable import BlueDive

/// `DiveComputerSerial`: a stored serial (DiveComputerKit's 8-digit hexadecimal form) is shown as
/// the computer shows it, decimal only for the families checked against a real computer. All
/// serials are made up.
struct DiveComputerSerialTests {

    @Test func pelagicSerialIsShownInDecimalOnSixDigits() {
        // 0x00003039 = 12345
        #expect(DiveComputerSerial.displayText("00003039", family: .oceanicAtom2) == "012345")
        #expect(DiveComputerSerial.displayText("00003039", family: .pelagicI330R) == "012345")
        // 0x000F423F = 999999, the largest 6-digit serial.
        #expect(DiveComputerSerial.displayText(" 000f423f ", family: .oceanicAtom2) == "999999")
    }

    @Test func pelagicValueBeyondSixDigitsIsShownAsStored() {
        // 0x000F4240 = 1000000: not a serial read from 3 BCD bytes.
        #expect(DiveComputerSerial.displayText("000f4240", family: .oceanicAtom2) == "000F4240")
    }

    @Test func uwatecSerialIsShownInDecimal() {
        // 0x075BCD15 = 123456789
        #expect(DiveComputerSerial.displayText("075bcd15", family: .uwatecSmart) == "123456789")
        #expect(DiveComputerSerial.displayText("075BCD15", family: .uwatecSmart) == "123456789")
    }

    @Test func halcyonSerialIsShownInDecimal() {
        // 0x89ABCDEF = 2309737967: a serial above 2^31 stays positive.
        #expect(DiveComputerSerial.displayText("89abcdef", family: .halcyonSymbios) == "2309737967")
    }

    @Test func suuntoEonSteelSerialIsShownInDecimal() {
        // 0x499602D2 = 1234567890: the 10-digit serial text the computer reports.
        #expect(DiveComputerSerial.displayText("499602d2", family: .suuntoEonSteel) == "1234567890")
    }

    @Test func shearwaterAndUncheckedFamiliesKeepTheStoredSerial() {
        #expect(DiveComputerSerial.displayText("1a2b3c4d", family: .seacScreen) == "1A2B3C4D")
        #expect(DiveComputerSerial.displayText("1a2b3c4d", family: .shearwaterPetrel) == "1A2B3C4D")
        #expect(DiveComputerSerial.displayText("1a2b3c4d", family: nil) == "1A2B3C4D")
    }

    @Test func serialsNotInTheLibraryFormAreShownAsStored() {
        // File imports and serials typed by hand.
        #expect(DiveComputerSerial.displayText("12345", family: .oceanicAtom2) == "12345")
        #expect(DiveComputerSerial.displayText("012345", family: .oceanicAtom2) == "012345")
        #expect(DiveComputerSerial.displayText("sn-12345", family: .uwatecSmart) == "SN-12345")
        #expect(DiveComputerSerial.displayText("123456789", family: .uwatecSmart) == "123456789")
    }

    @Test func placeholderZeroIsShownAsStored() {
        #expect(DiveComputerSerial.displayText("00000000", family: .uwatecSmart) == "00000000")
    }

    @Test func familyComesFromTheCatalogNameIgnoringCaseAndSpaces() throws {
        let model = try #require(DeviceCatalog.supportedModels.first { $0.family == .oceanicAtom2 })
        #expect(DiveComputerSerial.catalogFamily(computerName: "  " + model.name.uppercased() + " ") == .oceanicAtom2)
        #expect(DiveComputerSerial.catalogFamily(computerName: "Not In The Catalog") == nil)
        #expect(DiveComputerSerial.catalogFamily(computerName: "  ") == nil)
    }

    @MainActor @Test func onlyABluetoothDivesSerialIsConverted() throws {
        let model = try #require(DeviceCatalog.supportedModels.first { $0.family == .uwatecSmart })
        let dive = Dive(timestamp: Date(timeIntervalSince1970: 0))
        dive.computerName = model.name
        // A file import keeps an 8-digit decimal serial as written (it would read as hexadecimal).
        dive.computerSerialNumber = "12345678"
        dive.sourceImport = "MacDive"
        #expect(dive.displayComputerSerial() == "12345678")
        // A Bluetooth download's serial is DiveComputerKit's hexadecimal form: 0x075BCD15 = 123456789.
        dive.computerSerialNumber = "075bcd15"
        dive.sourceImport = "Bluetooth"
        #expect(dive.displayComputerSerial() == "123456789")
        // A computer name the catalog does not list: the stored serial.
        dive.computerName = "Not In The Catalog"
        #expect(dive.displayComputerSerial() == "075BCD15")
        dive.computerSerialNumber = "  "
        #expect(dive.displayComputerSerial() == nil)
    }

    @MainActor @Test func aDownloadedPelagicDiveShowsItsSerialInDecimal() throws {
        // End to end: the mapper stores the serial as DiveComputerKit reports it (0x00003039 = 12345)
        // with the computer's catalog name, and the dive shows it as the computer does.
        let model = try #require(DeviceCatalog.supportedModels.first { $0.family == .oceanicAtom2 })
        let context = DiveImportContext(deviceFamily: .oceanicAtom2, catalogComputerName: model.name,
                                        connectedDeviceName: nil, computerSerial: "00003039",
                                        filterUnusedTanks: false, importWeightUnit: "lb")
        let data = DiveData(number: 1, datetime: Date(timeIntervalSince1970: 1_800_000_000),
                            maxDepth: 18, avgDepth: 11, divetime: 2400, temperature: 12)
        let dive = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil,
                                             diverName: "", context: context)
        #expect(dive.computerSerialNumber == "00003039")
        #expect(dive.displayComputerSerial() == "012345")
    }
}
