import Foundation
import Testing
import SwiftData
@testable import BlueDive

/// `gearComputerSerialKeys`: a dive computer serial typed in Equipment matches the computer's
/// serial as DiveComputerKit reports it (8-digit hexadecimal), whether it was typed in
/// hexadecimal or in decimal. All serials are made up.
struct GearSerialKeysTests {

    @Test func hexadecimalSerialMatchesAsTyped() {
        #expect(gearComputerSerialKeys(" 1A2B3C4D ") == ["1a2b3c4d"])
    }

    @Test func decimalSerialAlsoMatchesItsHexadecimalForm() {
        // 305419896 = 0x12345678
        #expect(gearComputerSerialKeys("305419896") == ["305419896", "12345678"])
        #expect(gearComputerSerialKeys("0000000255") == ["0000000255", "000000ff"])
    }

    @Test func digitsOnlyHexadecimalSerialStillMatchesAsTyped() {
        // "12345678" may be a hexadecimal serial made of digits: kept as typed, plus the hex form of
        // its decimal reading.
        #expect(gearComputerSerialKeys("12345678") == ["12345678", "00bc614e"])
    }

    @Test func tenDigitLabelAlsoMatchesItsFirstEightDigits() {
        // A Scubapro label adds 2 digits to the 8-digit serial: 12345678 = 0x00BC614E.
        #expect(gearComputerSerialKeys("1234567812") == ["1234567812", "49960284", "12345678", "00bc614e"])
        // Beyond 32 bits, only the first 8 digits give a number.
        #expect(gearComputerSerialKeys("7654321099") == ["7654321099", "76543210", "048ff4ea"])
        // Any 10-digit decimal serial (0x89ABCDEF here) also claims its first 8 digits: an accepted
        // trade-off (CLAUDE.md, "Serial numbers").
        #expect(gearComputerSerialKeys("2309737967") == ["2309737967", "89abcdef", "23097379", "01607023"])
    }

    @Test func serialShownInDecimalMatchesWhenTypedInEquipment() {
        // A serial copied from the screen into Equipment matches the stored hexadecimal serial.
        #expect(gearComputerSerialKeys("012345").contains("00003039"))
        #expect(gearComputerSerialKeys("123456789").contains("075bcd15"))
    }

    @Test func placeholderZeroDoesNotMatchAComputerWithoutSerial() {
        // A computer that reports no serial gives 00000000; a gear serial typed "0" must not claim it.
        #expect(gearComputerSerialKeys("0") == ["0"])
        #expect(gearComputerSerialKeys("00") == ["00"])
    }

    @Test func numbersBeyond32BitsAndOtherTextAreKeptAsTyped() {
        #expect(gearComputerSerialKeys("99999999999") == ["99999999999"])
        #expect(gearComputerSerialKeys("SN-1234") == ["sn-1234"])
        #expect(gearComputerSerialKeys("   ").isEmpty)
    }

    @MainActor @Test func tenDigitLabelAssignsTheDiverUnlessAnotherComputerClaimsTheSameSerial() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let context = container.mainContext
        func computer(_ serial: String, diver: String) {
            let gear = Gear(name: "Computer", category: GearCategory.computer.rawValue, serialNumber: serial,
                            diverName: diver)
            context.insert(gear)
        }
        // A downloaded serial 0x00BC614E (12345678) matches the label 1234567812 typed in Equipment.
        computer("1234567812", diver: "Diver A")
        #expect(resolveGearDiverName(forSerial: "00bc614e", in: context) == "Diver A")
        // The accepted trade-off: another computer typed as 12345678 for another diver makes the
        // serial ambiguous, so neither diver is assigned.
        computer("12345678", diver: "Diver B")
        #expect(resolveGearDiverName(forSerial: "00bc614e", in: context) == "")
    }
}
