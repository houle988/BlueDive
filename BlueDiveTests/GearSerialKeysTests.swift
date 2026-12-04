import Foundation
import Testing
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
}
