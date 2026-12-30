import Foundation

/// GATT service and characteristic selection rules (Docs/BEHAVIOURAL_SPEC.md §3.7),
/// on plain values so they can be tested without CoreBluetooth.
enum BLECharacteristicSelector {

    struct Characteristic: Equatable, Sendable {
        let uuid: String
        let canWriteWithoutResponse: Bool
        let canWrite: Bool
        let canNotify: Bool
        let canIndicate: Bool
    }

    /// The data service: the first known serial service, except that a vendor-specific
    /// known service replaces a generic module service, the Nordic UART (Cressi advertises
    /// both, and libdivecomputer needs the vendor one) or Microchip's Transparent UART
    /// (L21). Firmware-update services are skipped.
    static func preferredService(among services: [String]) -> String? {
        var chosen: String?
        for uuid in services where !BLEServiceCatalog.isExcluded(uuid) && BLEServiceCatalog.isKnown(uuid) {
            if chosen == nil {
                chosen = uuid
            } else if let current = chosen, BLEServiceCatalog.isGenericModuleService(current),
                      !BLEServiceCatalog.isGenericModuleService(uuid) {
                chosen = uuid
            }
        }
        return chosen
    }

    /// Two passes over the preferred service's characteristics: first the first
    /// write-without-response and the first notify; then, for any slot still empty, the
    /// first write (with response) and the first indicate. A single overwrite loop would let
    /// a later characteristic replace the data pair (Pelagic: 6606AB42… for commands,
    /// A60B8E5C-…-9764… for replies; the service also has read-only characteristics).
    /// Characteristics listed in `notReadFrom` / `notWrittenTo` are skipped for that slot.
    static func select(_ characteristics: [Characteristic]) -> (write: String?, notify: String?) {
        let writable = characteristics.filter { !notWrittenTo.contains(BLEServiceCatalog.normalized($0.uuid)) }
        let readable = characteristics.filter { !notReadFrom.contains(BLEServiceCatalog.normalized($0.uuid)) }
        var write = writable.first(where: \.canWriteWithoutResponse)?.uuid
        var notify = readable.first(where: \.canNotify)?.uuid
        if write == nil { write = writable.first(where: \.canWrite)?.uuid }
        if notify == nil { notify = readable.first(where: \.canIndicate)?.uuid }
        return (write, notify)
    }

    /// Characteristics not to use for data in one direction. Halcyon Symbios
    /// exposes two characteristics with the same properties (read, write, indicate):
    /// commands go to …0101 and replies come as indications on …0201. Without these
    /// tables both slots took …0101 and the first reply never arrived (a reported case).
    /// Lowercased 128-bit UUID strings.
    /// The Telit Terminal I/O and u-blox credit characteristics carry flow control, never data.
    /// Microchip's Transparent UART gives both its data characteristics write without
    /// response, so the direction is pinned as for Halcyon, and its other characteristics
    /// (control point, Air Patch, connection parameters) are never data (DECISIONS L21,
    /// from the libdivecomputer BLE wiki and Microchip's service definition; not
    /// device-tested).
    static let notReadFrom: Set<String> = [
        "00000101-8c3b-4f2c-a59e-8c08224f3253", // Halcyon Symbios (device receives)
        terminalIOCreditsRX,
        terminalIOCreditsTX,
        ubloxCredits,
        microchipRX,
        microchipControlPoint,
        microchipAirPatch,
        microchipConnectionParameter
    ]
    static let notWrittenTo: Set<String> = [
        "00000201-8c3b-4f2c-a59e-8c08224f3253", // Halcyon Symbios (device transmits)
        terminalIOCreditsRX,
        terminalIOCreditsTX,
        ubloxCredits,
        microchipTX,
        microchipControlPoint,
        microchipAirPatch,
        microchipConnectionParameter
    ]

    // MARK: - u-blox serial port service (Heinrichs Weikamp, service 2456E1B9-…D701)

    /// Credits (write, write without response, notify): flow control, never data. The
    /// traced OSTC does not expose it and works without a credit handshake (none is added).
    static let ubloxCredits = "2456e1b9-26e2-8f83-e744-f34f01e9d704"

    // MARK: - Microchip Transparent UART (Ratio / DiveSystem, McLean Extreme)

    /// Transparent RX: commands (write, write without response).
    static let microchipRX = "49535343-8841-43f4-a8d4-ecbe34729bb3"
    /// Transparent TX: replies (notify); its write properties are never used for data.
    static let microchipTX = "49535343-1e4d-4bd9-ba61-23c647249616"
    /// Transparent Control Point (newer modules; write and notify): never data.
    static let microchipControlPoint = "49535343-4c8a-39b3-2f49-511cff073b7e"
    /// Air Patch (older ISSC modules, IS187x / BM77 / BM78; write and notify): never data.
    static let microchipAirPatch = "49535343-aca3-481c-91ec-d85e28a60318"
    /// Connection parameters (Microchip modules): never data.
    static let microchipConnectionParameter = "49535343-6daa-4d02-abf6-19569aca69fe"

    // MARK: - Telit Terminal I/O (Heinrichs Weikamp, service FEFB)

    /// UART Data RX: commands (write without response).
    static let terminalIODataRX = "00000001-0000-1000-8000-008025000000"
    /// UART Data TX: replies (notify).
    static let terminalIODataTX = "00000002-0000-1000-8000-008025000000"
    /// UART Credits RX: the app's credit grants (write with response).
    static let terminalIOCreditsRX = "00000003-0000-1000-8000-008025000000"
    /// UART Credits TX: the module's credits (indicate).
    static let terminalIOCreditsTX = "00000004-0000-1000-8000-008025000000"

    /// The credit characteristics, as reported, when the service has the whole Telit
    /// Terminal I/O layout (all four UART characteristics); nil for any other layout, so the
    /// credit handshake runs on Telit modules only (not the u-blox OSTCs, which work without).
    static func terminalIOCredits(among uuids: [String]) -> (grant: String, indicate: String)? {
        let byNormalized = Dictionary(uuids.map { (BLEServiceCatalog.normalized($0), $0) }, uniquingKeysWith: { a, _ in a })
        guard byNormalized[terminalIODataRX] != nil, byNormalized[terminalIODataTX] != nil,
              let grant = byNormalized[terminalIOCreditsRX],
              let indicate = byNormalized[terminalIOCreditsTX] else { return nil }
        return (grant, indicate)
    }
}
