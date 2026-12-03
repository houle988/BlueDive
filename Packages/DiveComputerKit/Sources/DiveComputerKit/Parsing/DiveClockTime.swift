import Foundation
import CLibDiveComputer

/// A dive's start as the parser reads it from the raw bytes: the clock time, and the
/// computer's own UTC offset when the parser reports one. `DiveParser.parse` turns the same
/// clock time into `DiveData.datetime` (read in the device's zone) and ignores the offset.
public struct DiveClockTime: Sendable, Equatable {
    public let year: Int
    public let month: Int
    public let day: Int
    public let hour: Int
    public let minute: Int
    public let second: Int
    /// Seconds east of UTC, or nil when the parser reports none (`DC_TIMEZONE_NONE`).
    /// For the families of `DiveParser.clockMayBeReadInHostZone(_:)` it can be the device's
    /// own offset rather than the computer's.
    public let reportedUTCOffsetSeconds: Int?

    /// `DC_TIMEZONE_NONE` (`INT_MIN`), which Swift does not import as a constant.
    static let noTimeZone = Int32.min

    init(_ value: dc_datetime_t) {
        year = Int(value.year)
        month = Int(value.month)
        day = Int(value.day)
        hour = Int(value.hour)
        minute = Int(value.minute)
        second = Int(value.second)
        reportedUTCOffsetSeconds = value.timezone == Self.noTimeZone ? nil : Int(value.timezone)
    }

    /// The clock time's components, with no calendar or time zone.
    public var components: DateComponents {
        DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }
}

extension DiveParser {

    /// The clock time of `data` as a dive of (family, modelID), without reading its samples or
    /// fields: much cheaper than `parse` when only the start is needed.
    public static func clockTime(family: DeviceFamily, modelID: UInt32,
                                 data: Data) throws(ParseError) -> DiveClockTime {
        // A Suunto EON Steel family dive's time is the 4-byte prefix its download adds in front of
        // the dive file ("SBEM" at offset 4); without it the parser reads the file's own bytes as
        // a date and still succeeds (`clockMissingFromData`).
        if family == .suuntoEonSteel, !hasEonSteelPrefix(data) {
            throw .datetimeRetrievalFailed(DCStatus(DC_STATUS_DATAFORMAT))
        }
        var parserPointer: OpaquePointer?
        let created = DescriptorLookup.withDescriptor(family: family.dcFamily, model: modelID) { descriptor in
            data.withUnsafeBytes { buffer in
                dc_parser_new2(&parserPointer, nil, descriptor,
                               buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
            }
        } ?? DC_STATUS_UNSUPPORTED
        guard created == DC_STATUS_SUCCESS, let parser = parserPointer else {
            throw .parserCreationFailed(DCStatus(created))
        }
        defer { dc_parser_destroy(parser) }

        var datetime = dc_datetime_t()
        let status = dc_parser_get_datetime(parser, &datetime)
        guard status == DC_STATUS_SUCCESS else { throw .datetimeRetrievalFailed(DCStatus(status)) }
        return DiveClockTime(datetime)
    }

    /// Whether `data` is a dive whose clock time is not in the bytes at all: a Suunto EON Steel
    /// family dive file stored without the 4-byte timestamp libdivecomputer's download puts in
    /// front of it (the dive's time is the device's file name, `<hex>.LOG`). Other apps (MacDive)
    /// store the bare file, which starts with "SBEM". DiveComputerKit's downloads keep the prefix.
    public static func clockMissingFromData(family: DeviceFamily, data: Data) -> Bool {
        family == .suuntoEonSteel && data.starts(with: eonSteelMagic)
    }

    private static let eonSteelMagic = Data("SBEM".utf8)

    private static func hasEonSteelPrefix(_ data: Data) -> Bool {
        data.count >= 8 && data.dropFirst(4).starts(with: eonSteelMagic)
    }

    /// Families whose parser, for models or firmware without a time zone of their own, reads
    /// the stored ticks in the device's current time zone (`dc_datetime_localtime`) and reports
    /// that zone's offset. For such a dive, a clock time whose reported offset equals the
    /// device's offset at that moment says nothing about where it was first downloaded.
    public static func clockMayBeReadInHostZone(_ family: DeviceFamily) -> Bool {
        switch family {
        case .uwatecSmart, .halcyonSymbios, .diveSystem: return true
        default: return false
        }
    }
}
