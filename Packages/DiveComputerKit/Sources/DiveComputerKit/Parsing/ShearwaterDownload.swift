import Foundation

/// Shearwater's download compression, undone as libdivecomputer's `shearwater_common`
/// download does before handing a dive to the parser (`shearwater_common_decompress_lre`, then
/// `shearwater_common_decompress_xor`). A dive downloaded by DiveComputerKit is already
/// decompressed; other apps (MacDive) store the compressed stream, which reaches BlueDive
/// through their exports and the MacDive migration script.
public enum ShearwaterDownload {

    /// The decompressed bytes of a compressed Shearwater dive, or nil when `data` does not
    /// decompress to anything. Whether the result is a dive is for the parser to tell.
    ///
    /// The stream is read as 9-bit values: with the 9th bit set, the low 8 bits are a byte;
    /// otherwise the value is a run of that many zero bytes, and 0 ends the stream. Each
    /// 32-byte block is then XOR'ed with the block before it (the first is unchanged).
    ///
    /// As libdivecomputer refuses each received packet whose length is not a whole number of
    /// 9-bit values, a stream whose length is not (a whole number of 9-byte blocks: the packets
    /// put end to end) is refused: it is not a complete download.
    public static func decompressed(_ data: Data) -> Data? {
        guard !data.isEmpty, (data.count * 8) % 9 == 0 else { return nil }
        let bytes = [UInt8](data) + [0, 0]
        let bitCount = data.count * 8
        var output: [UInt8] = []
        output.reserveCapacity(data.count * 2)
        var offset = 0
        while offset + 9 <= bitCount {
            let index = offset / 8
            let shift = 16 - (offset % 8 + 9)
            let value = ((Int(bytes[index]) << 8 | Int(bytes[index + 1])) >> shift) & 0x1FF
            if value & 0x100 != 0 {
                output.append(UInt8(value & 0xFF))
            } else if value == 0 {
                break
            } else {
                output.append(contentsOf: repeatElement(0, count: value))
            }
            offset += 9
        }
        guard !output.isEmpty else { return nil }
        if output.count > 32 {
            for i in 32..<output.count { output[i] ^= output[i - 32] }
        }
        return Data(output)
    }
}
