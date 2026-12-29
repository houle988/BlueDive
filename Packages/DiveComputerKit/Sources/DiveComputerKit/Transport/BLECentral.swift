import Foundation
@preconcurrency import CoreBluetooth

/// Bluetooth availability.
public enum BluetoothState: Sendable, Equatable {
    case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn

    init(_ state: CBManagerState) {
        switch state {
        case .resetting: self = .resetting
        case .unsupported: self = .unsupported
        case .unauthorized: self = .unauthorized
        case .poweredOff: self = .poweredOff
        case .poweredOn: self = .poweredOn
        default: self = .unknown
        }
    }
}

/// A dive computer seen while scanning (a Sendable snapshot; `CBPeripheral` never
/// leaves the transport layer).
public struct DiscoveredDevice: Identifiable, Hashable, Sendable {
    /// CoreBluetooth peripheral identifier (stable per device and phone/Mac).
    public let id: UUID
    /// The advertised name; nil for a known peripheral whose name CoreBluetooth has not cached.
    public let name: String?
    public let lastSeen: Date
}

/// Owns the `CBCentralManager`. Every CoreBluetooth call and delegate callback runs on
/// `queue` (never the main queue), so the blocking session thread can wait for
/// callbacks without risking a deadlock.
final class BLECentral: NSObject, CBCentralManagerDelegate, @unchecked Sendable {

    let queue = DispatchQueue(label: "app.bluedive.ble", qos: .userInitiated)
    private var central: CBCentralManager!

    // State below is only touched on `queue`.
    private var state: CBManagerState = .unknown
    private var wantsScan: Bool?                 // pending scan (onlyKnownServices) until powered on
    private var discovered = DiscoveryTable<CBPeripheral>()
    private var links: [UUID: BLEPeripheralLink] = [:]
    /// Services already logged for each listed device since the scan started (diagnostic log
    /// only, L20); a listed device without an entry gets its full `Listed:` line.
    private var scanLog = ScanLogTracker()

    /// Decides which named peripherals are listed (set by the manager; called on `queue`).
    /// Only touched on `queue` (set through `setDiscoveryFilter`).
    private var discoveryFilter: @Sendable (UUID, String) -> Bool = { _, name in
        DeviceCatalog.resolve(advertisedName: name) != nil
    }
    var onStateChange: (@Sendable (BluetoothState) -> Void)?
    var onDiscoveredChange: (@Sendable ([DiscoveredDevice]) -> Void)?
    var onScanningChange: (@Sendable (Bool) -> Void)?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func setDiscoveryFilter(_ filter: @escaping @Sendable (UUID, String) -> Bool) {
        queue.async { [self] in discoveryFilter = filter }
    }

    // MARK: - Scanning

    func startScanning(onlyKnownServices: Bool) {
        queue.async { [self] in
            guard state == .poweredOn else { wantsScan = onlyKnownServices; return }
            scan(onlyKnownServices: onlyKnownServices)
        }
    }

    func stopScanning() {
        queue.async { [self] in
            wantsScan = nil
            if central.isScanning { central.stopScan() }
            onScanningChange?(false)
        }
    }

    func clearDiscovered() {
        queue.async { [self] in
            discovered.removeAll()
            scanLog.reset()
            onDiscoveredChange?([])
        }
    }

    private func scan(onlyKnownServices: Bool) {
        // A new scan logs every listed device again, also those still listed from an earlier
        // scan (the list is kept until cleared), so each diagnostic log describes them.
        scanLog.reset()
        central.scanForPeripherals(withServices: onlyKnownServices ? BLEServiceCatalog.knownServiceUUIDs : nil,
                                   options: nil)
        onScanningChange?(true)
        listConnectedPeripherals()
    }

    /// Lists the dive computers already connected to this phone or Mac, by another app or by
    /// the system (e.g. a bonded watch). A connected peripheral does not advertise, so the scan
    /// alone never sees it. Once per scan: a device connected later appears after a rescan.
    /// Only matches peripherals whose services the system has already discovered.
    private func listConnectedPeripherals() {
        let connected = central.retrieveConnectedPeripherals(withServices: BLEServiceCatalog.knownServiceUUIDs)
        var added = false
        for peripheral in connected {
            // No advertisement here: the name is the peripheral's GAP name.
            guard discovered.register(id: peripheral.identifier, name: peripheral.name, entry: peripheral,
                                      accepts: discoveryFilter) else { continue }
            added = true
            DiveComputerLog.shared.log("[BLE SCAN] Already connected to the system: \(peripheral.name ?? "no name") " +
                                       "\(peripheral.identifier.uuidString), state \(Self.describe(peripheral.state))" +
                                       ", rule \(ScanListingLog.rule(for: peripheral.name ?? ""))", level: .info)
        }
        if added { onDiscoveredChange?(discovered.sortedDevices) }
    }

    // MARK: - Peripherals

    /// A discovered peripheral, else one CoreBluetooth already knows (connected or paired
    /// before), as a snapshot.
    func knownDevice(id: UUID) -> DiscoveredDevice? {
        queue.sync {
            if let device = discovered.device(for: id) {
                DiveComputerLog.shared.log("[BLE CONNECT] \(id.uuidString) found in this scan", level: .info)
                return device
            }
            guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else {
                DiveComputerLog.shared.log("[BLE CONNECT] \(id.uuidString) not known to the system", level: .info)
                return nil
            }
            DiveComputerLog.shared.log("[BLE CONNECT] \(id.uuidString) retrieved from the system: " +
                                       "\(peripheral.name ?? "no name"), state \(Self.describe(peripheral.state))", level: .info)
            return DiscoveredDevice(id: id, name: peripheral.name, lastSeen: Date())
        }
    }

    /// A new link for this peripheral, registered for connection callbacks.
    func makeLink(id: UUID, advertisedName: String?) -> BLEPeripheralLink? {
        queue.sync {
            guard let peripheral = discovered.entry(for: id)
                    ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return nil }
            let name = advertisedName ?? discovered.device(for: id)?.name ?? peripheral.name ?? ""
            let link = BLEPeripheralLink(central: self, peripheral: peripheral, advertisedName: name)
            links[id] = link
            return link
        }
    }

    var bluetoothState: BluetoothState { queue.sync { BluetoothState(state) } }

    // Called on `queue` by the link.
    func connect(_ peripheral: CBPeripheral) { central.connect(peripheral, options: nil) }
    /// Whether Bluetooth is on (call on `queue`).
    var isPoweredOn: Bool { state == .poweredOn }
    func cancelConnection(_ peripheral: CBPeripheral) { central.cancelPeripheralConnection(peripheral) }
    func unregister(_ id: UUID) { queue.async { [self] in links[id] = nil } }

    static func describe(_ state: CBPeripheralState) -> String {
        switch state {
        case .disconnected: return "disconnected"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .disconnecting: return "disconnecting"
        @unknown default: return "unknown (\(state.rawValue))"
        }
    }

    // MARK: - CBCentralManagerDelegate (on `queue`)

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        state = central.state
        DiveComputerLog.shared.log("Bluetooth state: \(BluetoothState(central.state))", level: .info)
        onStateChange?(BluetoothState(central.state))
        if central.state == .poweredOn, let onlyKnown = wantsScan {
            wantsScan = nil
            scan(onlyKnownServices: onlyKnown)
        } else if central.state != .poweredOn {
            onScanningChange?(false)
            for link in links.values { link.markDisconnected(error: nil) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let listedName = peripheral.name ?? advertised
        let isNew = discovered.register(id: peripheral.identifier, name: listedName, entry: peripheral,
                                        accepts: discoveryFilter)
        logScanAdvertisement(of: peripheral, advertisementData: advertisementData, rssi: RSSI)
        if isNew {
            onDiscoveredChange?(discovered.sortedDevices)
        }
    }

    /// Logs what a listed device advertised (`ScanListingLog`, `DECISIONS.md` L20): the whole
    /// packet the first time the device is seen listed since the scan started (also when it was
    /// listed before logging began), then services a later packet adds. Only while BLE diagnostic
    /// logging is on (`isDebugMode`, not the log level, which the app leaves at debug after a
    /// session for the Xcode console); devices the scan does not list are never logged.
    private func logScanAdvertisement(of peripheral: CBPeripheral, advertisementData: [String: Any],
                                      rssi: NSNumber) {
        guard DiveComputerLog.shared.isDebugMode else { return }
        let id = peripheral.identifier
        guard let listed = discovered.device(for: id) else { return }
        let advertisement = Self.scanAdvertisement(advertisementData, rssi: rssi)
        switch scanLog.entry(for: id, services: advertisement.serviceUUIDs) {
        case .listed:
            DiveComputerLog.shared.log(ScanListingLog.listedLine(id: id, listedName: listed.name ?? "no name",
                                                                 gapName: peripheral.name,
                                                                 advertisement: advertisement), level: .info)
        case .addedServices(let added):
            DiveComputerLog.shared.log(ScanListingLog.addedServicesLine(id: id, services: added), level: .info)
        case nil:
            break
        }
    }

    /// The advertisement data as plain values (`ScanAdvertisement`).
    private static func scanAdvertisement(_ data: [String: Any], rssi: NSNumber) -> ScanAdvertisement {
        var services: [String] = []
        for key in [CBAdvertisementDataServiceUUIDsKey, CBAdvertisementDataOverflowServiceUUIDsKey,
                    CBAdvertisementDataSolicitedServiceUUIDsKey] {
            for uuid in (data[key] as? [CBUUID]) ?? [] {
                let text = BLEServiceCatalog.normalized(uuid.uuidString)
                if !services.contains(text) { services.append(text) }
            }
        }
        let manufacturer = data[CBAdvertisementDataManufacturerDataKey] as? Data
        return ScanAdvertisement(localName: data[CBAdvertisementDataLocalNameKey] as? String,
                                 serviceUUIDs: services,
                                 manufacturerCompanyID: manufacturer.flatMap(ScanAdvertisement.companyID(of:)),
                                 manufacturerDataLength: manufacturer?.count,
                                 isConnectable: (data[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue,
                                 rssi: rssi.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        DiveComputerLog.shared.log("[BLE CONNECT] Connected: \(peripheral.identifier.uuidString)", level: .info)
        links[peripheral.identifier]?.handleConnected()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        DiveComputerLog.shared.log("[BLE CONNECT] Failed: \(peripheral.identifier.uuidString): " +
                                   "\(error?.localizedDescription ?? "unknown")", level: .warning)
        links[peripheral.identifier]?.markDisconnected(error: error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        DiveComputerLog.shared.log("[DISCONNECT] \(peripheral.name ?? "no name") \(peripheral.identifier.uuidString)" +
                                   (error.map { ": \($0.localizedDescription)" } ?? ""), level: .info)
        links[peripheral.identifier]?.markDisconnected(error: error)
    }
}
