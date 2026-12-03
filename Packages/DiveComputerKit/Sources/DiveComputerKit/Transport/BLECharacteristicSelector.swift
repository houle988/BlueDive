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
    /// known service replaces the generic Nordic UART one (Cressi advertises both, and
    /// libdivecomputer needs the vendor one). Firmware-update services are skipped.
    static func preferredService(among services: [String]) -> String? {
        var chosen: String?
        for uuid in services where !BLEServiceCatalog.isExcluded(uuid) && BLEServiceCatalog.isKnown(uuid) {
            if chosen == nil {
                chosen = uuid
            } else if let current = chosen, BLEServiceCatalog.isNordicUART(current), !BLEServiceCatalog.isNordicUART(uuid) {
                chosen = uuid
            }
        }
        return chosen
    }

    /// Two passes over the preferred service's characteristics: first the first
    /// write-without-response and the first notify; then, for any slot still empty, the
    /// first write (with response) and the first indicate. A single overwrite loop would
    /// pick Aqualung's authentication-nonce characteristic and miss every reply.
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
    /// The Telit Terminal I/O credit characteristics carry flow control, never data.
    static let notReadFrom: Set<String> = [
        "00000101-8c3b-4f2c-a59e-8c08224f3253", // Halcyon Symbios (device receives)
        terminalIOCreditsRX,
        terminalIOCreditsTX
    ]
    static let notWrittenTo: Set<String> = [
        "00000201-8c3b-4f2c-a59e-8c08224f3253", // Halcyon Symbios (device transmits)
        terminalIOCreditsRX,
        terminalIOCreditsTX
    ]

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
