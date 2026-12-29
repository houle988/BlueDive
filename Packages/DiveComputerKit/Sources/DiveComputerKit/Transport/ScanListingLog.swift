import Foundation

/// What one advertisement packet carried, as plain values (no CoreBluetooth), for the
/// BLE diagnostic log. Built by `BLECentral` from `didDiscover`'s advertisement data.
struct ScanAdvertisement: Sendable, Equatable {
    /// `CBAdvertisementDataLocalNameKey`.
    var localName: String?
    /// Advertised, overflow and solicited service UUIDs, lowercased 128-bit form
    /// (`BLEServiceCatalog.normalized`), in the order received.
    var serviceUUIDs: [String] = []
    /// The Bluetooth SIG company identifier of the manufacturer data (its first two bytes,
    /// little-endian) and the data's length; nil when the packet has none. The data itself
    /// is never logged.
    var manufacturerCompanyID: UInt16?
    var manufacturerDataLength: Int?
    /// `CBAdvertisementDataIsConnectable`; nil when the packet does not say.
    var isConnectable: Bool?
    var rssi: Int

    /// The company identifier of manufacturer data: its first two bytes, little-endian.
    static func companyID(of data: Data) -> UInt16? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data.prefix(2))
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }
}

/// Which `[BLE SCAN]` line a listed device's packet gets (`DECISIONS.md` L20): the whole
/// `Listed:` line the first time the device is seen since the last reset (a scan starting, the
/// list cleared), then only the services a later packet adds, each service once. Confined to
/// `BLECentral`'s queue, like the rest of its state.
struct ScanLogTracker {
    enum Entry: Equatable {
        case listed
        case addedServices([String])
    }

    private var loggedServices: [UUID: Set<String>] = [:]

    mutating func reset() { loggedServices.removeAll() }

    /// The line to write for a packet of a listed device carrying `services`, or nil when it
    /// adds nothing. Services repeated within one packet are reported once.
    mutating func entry(for id: UUID, services: [String]) -> Entry? {
        guard var logged = loggedServices[id] else {
            loggedServices[id] = Set(services)
            return .listed
        }
        let added = services.filter { logged.insert($0).inserted }
        guard !added.isEmpty else { return nil }
        loggedServices[id] = logged
        return .addedServices(added)
    }
}

/// The `[BLE SCAN]` lines describing a device the scan lists (`DECISIONS.md` L20): what it
/// advertised and which name rule listed it, so a tester's diagnostic log shows what a
/// device wrongly listed as a dive computer really is. Written by `BLECentral` only while BLE
/// diagnostic logging is on; devices the scan does not list are never logged.
enum ScanListingLog {

    /// `[BLE SCAN] Listed: <name> <uuid>, GAP name …, advertised name …, RSSI …, connectable …,
    /// services …, manufacturer data …, rule …`.
    static func listedLine(id: UUID, listedName: String, gapName: String?,
                           advertisement: ScanAdvertisement) -> String {
        "[BLE SCAN] Listed: \(listedName) \(id.uuidString)" +
        ", GAP name \(gapName.map { "'\($0)'" } ?? "none")" +
        ", advertised name \(advertisement.localName.map { "'\($0)'" } ?? "none")" +
        ", RSSI \(advertisement.rssi)" +
        ", connectable \(advertisement.isConnectable.map { $0 ? "yes" : "no" } ?? "unknown")" +
        ", services \(describe(advertisement.serviceUUIDs))" +
        ", manufacturer data \(describeManufacturer(advertisement))" +
        ", rule \(rule(for: listedName))"
    }

    /// `[BLE SCAN] <uuid> also advertises: …`, for services a later packet of a listed
    /// device adds (the name and the services can come in different packets).
    static func addedServicesLine(id: UUID, services: [String]) -> String {
        "[BLE SCAN] \(id.uuidString) also advertises: \(describe(services))"
    }

    /// The name rule that lists this name and the model it gives, or why none applies.
    static func rule(for name: String) -> String {
        guard let matched = BLENameResolver.matchedRuleAndModel(name) else {
            return "none for this name (listed by the app's filter, e.g. a stored identifier, or under another name)"
        }
        let model = DeviceCatalog.model(family: matched.family, modelID: matched.modelID)?.name
            ?? "\(matched.family.rawValue) model \(matched.modelID)"
        return "\(matched.rule) → \(model)"
    }

    private static func describe(_ services: [String]) -> String {
        guard !services.isEmpty else { return "none" }
        return services.map { BLEServiceCatalog.isKnown($0) ? "\($0) (dive computer service)" : $0 }
            .joined(separator: " ")
    }

    private static func describeManufacturer(_ advertisement: ScanAdvertisement) -> String {
        guard let length = advertisement.manufacturerDataLength else { return "none" }
        guard let company = advertisement.manufacturerCompanyID else { return "\(length) bytes" }
        return String(format: "company 0x%04X, %ld bytes", company, length)
    }
}
