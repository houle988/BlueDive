import Foundation
import Testing
import CLibDiveComputer
@testable import DiveComputerKit

/// `DiveClockTime` and the clock-only parse, with made-up values.
struct ClockTimeTests {

    @Test func keepsTheComponentsAndTheReportedOffset() {
        let clock = DiveClockTime(dc_datetime_t(year: 2025, month: 3, day: 10, hour: 10, minute: 4,
                                                second: 30, timezone: -14_400))
        #expect(clock.components == DateComponents(year: 2025, month: 3, day: 10, hour: 10, minute: 4, second: 30))
        #expect(clock.reportedUTCOffsetSeconds == -14_400)
    }

    @Test func noTimeZoneGivesNoOffset() {
        let clock = DiveClockTime(dc_datetime_t(year: 2025, month: 3, day: 10, hour: 10, minute: 0,
                                                second: 0, timezone: DiveClockTime.noTimeZone))
        #expect(clock.reportedUTCOffsetSeconds == nil)
    }

    @Test func emptyDataIsNotAClockTime() {
        #expect(throws: ParseError.self) {
            try DiveParser.clockTime(family: .shearwaterPetrel, modelID: 0, data: Data())
        }
    }

    /// An EON Steel dive file without the download's timestamp prefix carries no clock time:
    /// flagged, and never parsed into a date read from the file's own bytes.
    @Test func anEonSteelFileWithoutItsPrefixHasNoClock() {
        let bare = Data("SBEM".utf8) + Data(repeating: 0, count: 60)
        #expect(DiveParser.clockMissingFromData(family: .suuntoEonSteel, data: bare))
        #expect(throws: ParseError.self) {
            try DiveParser.clockTime(family: .suuntoEonSteel, modelID: 0, data: bare)
        }
        #expect(!DiveParser.clockMissingFromData(family: .shearwaterPetrel, data: bare))
    }

    /// With the prefix (a DiveComputerKit download), the clock time is the prefix's.
    @Test func anEonSteelDownloadReadsItsPrefix() throws {
        var prefixed = Data()
        withUnsafeBytes(of: UInt32(1_741_600_800).littleEndian) { prefixed.append(contentsOf: $0) }  // 2025-03-10 10:00:00
        prefixed += Data("SBEM".utf8) + Data(repeating: 0, count: 60)
        #expect(!DiveParser.clockMissingFromData(family: .suuntoEonSteel, data: prefixed))
        let clock = try DiveParser.clockTime(family: .suuntoEonSteel, modelID: 0, data: prefixed)
        #expect(clock.components == DateComponents(year: 2025, month: 3, day: 10, hour: 10, minute: 0, second: 0))
        #expect(clock.reportedUTCOffsetSeconds == nil)
    }

    @Test func onlyHostZoneFamiliesAreFlagged() {
        let flagged = DeviceFamily.allCases.filter(DiveParser.clockMayBeReadInHostZone)
        #expect(Set(flagged) == [.uwatecSmart, .halcyonSymbios, .diveSystem])
    }
}

/// Shearwater's download compression, with streams built in code.
struct ShearwaterDownloadTests {

    /// The compressed form libdivecomputer's download undoes: each 32-byte block XOR'ed with
    /// the previous plain block, then runs of zero bytes and literal bytes as 9-bit values,
    /// ended by a 0.
    private func compressed(_ plain: [UInt8]) -> Data {
        var xored = plain
        if plain.count > 32 { for i in 32..<plain.count { xored[i] = plain[i] ^ plain[i - 32] } }
        var values: [Int] = []
        var i = 0
        while i < xored.count {
            if xored[i] == 0 {
                var run = 0
                while i < xored.count, xored[i] == 0, run < 255 { run += 1; i += 1 }
                values.append(run)
            } else {
                values.append(0x100 | Int(xored[i]))
                i += 1
            }
        }
        values.append(0)
        var bits: [Bool] = []
        for value in values { for bit in (0..<9).reversed() { bits.append(value >> bit & 1 == 1) } }
        // Whole 9-byte blocks (72 bits = 8 values), as the computer sends its packets: the
        // values after the end marker are 0.
        while bits.count % 72 != 0 { bits.append(false) }
        var out: [UInt8] = []
        for start in stride(from: 0, to: bits.count, by: 8) {
            out.append(bits[start..<start + 8].reduce(0) { $0 << 1 | ($1 ? 1 : 0) })
        }
        return Data(out)
    }

    @Test func aCompressedStreamDecompressesToTheDive() throws {
        var plain: [UInt8] = (0..<200).map { UInt8(($0 * 37) & 0xFF) }
        for i in 40..<90 { plain[i] = 0 }           // a run of zero bytes
        plain[120] = 0
        let result = try #require(ShearwaterDownload.decompressed(compressed(plain)))
        #expect([UInt8](result) == plain)
    }

    @Test func aStreamThatIsNotWhole9BitValuesIsRefused() throws {
        let plain: [UInt8] = (0..<100).map { UInt8(($0 * 11) & 0xFF) }
        let stream = compressed(plain)
        #expect(stream.count % 9 == 0)
        // One byte more (e.g. padding added when stored): not a complete download.
        #expect(ShearwaterDownload.decompressed(stream + Data([0])) == nil)
        #expect(ShearwaterDownload.decompressed(stream.dropLast()) == nil)
    }

    @Test func anEmptyStreamIsNothing() {
        #expect(ShearwaterDownload.decompressed(Data()) == nil)
        #expect(ShearwaterDownload.decompressed(Data([0, 0])) == nil)
    }
}
