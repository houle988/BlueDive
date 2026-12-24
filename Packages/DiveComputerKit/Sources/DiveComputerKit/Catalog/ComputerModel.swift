/// A dive computer model BlueDive can download over Bluetooth LE.
///
/// `name` is persisted (`Dive.computerName`, `DeviceFingerprint.computerName`) and
/// used for icon lookup, so names must never change. Several models share one
/// libdivecomputer model number (e.g. Tern / Tern TX); equality and hashing use
/// (family, modelID) only, as the protocol cannot tell them apart.
public struct ComputerModel: Hashable, Identifiable, Sendable {
    public let name: String
    public let family: DeviceFamily
    /// libdivecomputer descriptor model number.
    public let modelID: UInt32

    /// Unique within the catalog (names are unique; model numbers are not).
    public var id: String { name }

    public init(name: String, family: DeviceFamily, modelID: UInt32) {
        self.name = name
        self.family = family
        self.modelID = modelID
    }

    public static func == (lhs: ComputerModel, rhs: ComputerModel) -> Bool {
        lhs.family == rhs.family && lhs.modelID == rhs.modelID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(family)
        hasher.combine(modelID)
    }
}

extension ComputerModel {

    /// The model's manufacturer, as libdivecomputer's device table names it (the vendor of the
    /// BLE descriptor with this family and model number that begins `name`, e.g. "Shearwater").
    /// Nil when no descriptor's vendor begins the name; `CatalogConsistencyTests` checks that
    /// every catalog model has one. Catalog models are looked up once (`catalogVendors`).
    public var manufacturer: String? {
        // A catalog model (same name, family and model number) is read from the cache.
        if DeviceCatalog.model(named: name) == self { return Self.catalogVendors[name] }
        return Self.vendor(of: self)
    }

    /// The vendor of every catalog model with one, by name, from a single walk of the
    /// descriptor table (the BLE descriptors' vendors by family and model number).
    private static let catalogVendors: [String: String] = {
        var vendorsByModel: [DeviceFamily: [UInt32: [String]]] = [:]
        DescriptorLookup.forEach { _, descriptor in
            if descriptor.supportsBLE, let family = descriptor.family {
                vendorsByModel[family, default: [:]][descriptor.model, default: []].append(descriptor.vendor)
            }
            return true
        }
        var vendors: [String: String] = [:]
        for model in DeviceCatalog.supportedModels {
            let candidates = vendorsByModel[model.family]?[model.modelID] ?? []
            if let vendor = candidates.first(where: { model.name.hasPrefix($0 + " ") }) {
                vendors[model.name] = vendor
            }
        }
        return vendors
    }()

    private static func vendor(of model: ComputerModel) -> String? {
        var vendor: String?
        DescriptorLookup.forEach { _, descriptor in
            if descriptor.supportsBLE, descriptor.family == model.family, descriptor.model == model.modelID,
               model.name.hasPrefix(descriptor.vendor + " ") {
                vendor = descriptor.vendor
                return false
            }
            return true
        }
        return vendor
    }

    /// The model's name without its manufacturer ("Tern TX" for "Shearwater Tern TX"), in the
    /// catalog's spelling; nil when the manufacturer is unknown. Taken from `name` rather than
    /// the descriptor's product, which models sharing a model number cannot tell apart.
    public var productName: String? {
        guard let manufacturer else { return nil }
        // The vendor plus its space begins `name` (checked by `manufacturer`).
        let product = String(name.dropFirst(manufacturer.count + 1))
        return product.isEmpty ? nil : product
    }
}
