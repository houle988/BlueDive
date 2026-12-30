import Foundation

/// Maps an advertised BLE name to a (family, model), in four steps; the first that
/// succeeds wins (Docs/BEHAVIOURAL_SPEC.md §4.3). A name of a device known not to be a dive
/// computer is never resolved (`isExcludedName`, `DECISIONS.md` L22), before any step.
///
/// 1. Oceanic / Pelagic: two printable ASCII characters (the model code) followed only
///    by digits, e.g. "FH020399" → 0x4648 (i300C), when that code is a catalog model.
/// 2. Cressi: "<model in canonical lowercase hex>_<hex digits>", e.g. "6_1A2B" → Raffaello.
/// 3. A case-insensitive prefix table, mostly Mares (and Seac's "Tablet").
/// 4. libdivecomputer: a pattern table naming a descriptor by vendor/product, then the
///    first BLE descriptor whose filter accepts the name. Only families BlueDive
///    supports are returned (the descriptor's model need not be in the catalog).
///    A Halcyon Symbios name then gets its model from the name (`halcyonModel`):
///    libdivecomputer's Halcyon filter accepts every Symbios name for each of its
///    descriptors, so the first one (the HUD) would be returned for a Handset too.
enum BLENameResolver {

    static func resolve(_ name: String) -> (family: DeviceFamily, modelID: UInt32)? {
        if isExcludedName(name) { return nil }
        if let model = oceanicModel(name) ?? cressiModel(name) ?? prefixModel(name) {
            return (model.family, model.modelID)
        }
        if let descriptor = libraryDescriptor(forName: name), let family = descriptor.family {
            if family == .halcyonSymbios, let model = halcyonModel(name) {
                return (family, model)
            }
            return (family, descriptor.model)
        }
        return nil
    }

    /// Which step lists `name`, for the BLE diagnostic log (`ScanListingLog`): e.g.
    /// "pattern 'S1' (prefix)", "prefix table 'Smart'", "libdivecomputer filter (Halcyon
    /// Symbios HUD), Symbios model from the name". Nil exactly when `resolve` gives nil.
    /// Describes `resolve` and never changes it.
    static func matchedRule(_ name: String) -> String? {
        matchedRuleAndModel(name)?.rule
    }

    /// `matchedRule` with the (family, model) `resolve` gives, resolved once.
    static func matchedRuleAndModel(_ name: String) -> (rule: String, family: DeviceFamily, modelID: UInt32)? {
        guard let resolved = resolve(name) else { return nil }
        let rule: String
        if oceanicModel(name) != nil {
            rule = "Oceanic/Pelagic model code"
        } else if cressiModel(name) != nil {
            rule = "Cressi model code"
        } else if let entry = prefixTable.first(where: { name.lowercased().hasPrefix($0.prefix.lowercased()) }),
                  DeviceCatalog.model(family: entry.family, modelID: entry.modelID) != nil {
            rule = "prefix table '\(entry.prefix)'"
        } else if let entry = patternTable.first(where: { matches(name, $0.pattern, $0.match) }),
                  DescriptorLookup.first(vendor: entry.vendor, product: entry.product) != nil {
            rule = "pattern '\(entry.pattern)' (\(entry.match == .prefix ? "prefix" : "substring"))"
        } else if let descriptor = DescriptorLookup.firstBLEMatch(forAdvertisedName: name) {
            let filter = "libdivecomputer filter (\(descriptor.vendor) \(descriptor.product))"
            rule = descriptor.family == .halcyonSymbios && halcyonModel(name) != nil
                ? filter + ", Symbios model from the name" : filter
        } else {
            return nil
        }
        return (rule, resolved.family, resolved.modelID)
    }

    // MARK: - Not a dive computer (L22)

    /// A device known not to be a dive computer whose advertised name a rule below would list.
    struct ExcludedName: Sendable {
        /// What the device is, for the reader of this table.
        let device: String
        /// Whether an advertised name is this device's (`Regex` is not `Sendable`, so the
        /// pattern lives in the closure).
        let matches: @Sendable (String) -> Bool
    }

    /// Names never resolved, checked before every step (libdivecomputer's own filter
    /// included). Add an entry only when a real BLE diagnostic log (L20) shows such a device
    /// listed, matching the whole name (case-sensitive) as narrowly as its name allows, and
    /// a test that the dive computer names its rule matches still resolve.
    static let excludedNames: [ExcludedName] = [
        // "S", its model number, a space, 4 hexadecimal characters, a space and "LE", e.g.
        // "S19 xxxx LE" (a reported case). Its model number, S19 (and other Sonos model
        // numbers starting with S1), starts with "S1", which the Oceans S1 prefix rule
        // (libdivecomputer `dc_filter_oceans`, also Subsurface's name table) would
        // otherwise list as an S1.
        ExcludedName(device: "Sonos speaker") { $0.wholeMatch(of: /S[0-9]{1,3} [0-9A-Fa-f]{4} LE/) != nil },
    ]

    /// Whether `name` belongs to a device of `excludedNames`.
    static func isExcludedName(_ name: String) -> Bool {
        excludedNames.contains { $0.matches(name) }
    }

    // MARK: - Step 1: Oceanic / Pelagic

    static func oceanicModel(_ name: String) -> ComputerModel? {
        let scalars = Array(name.unicodeScalars)
        guard scalars.count >= 2,
              scalars[0...1].allSatisfy({ (0x20...0x7E).contains($0.value) }),
              scalars.dropFirst(2).allSatisfy({ (0x30...0x39).contains($0.value) })
        else { return nil }
        let code = scalars[0].value << 8 | scalars[1].value
        return DeviceCatalog.supportedModels.first {
            ($0.family == .oceanicAtom2 || $0.family == .pelagicI330R) && $0.modelID == code
        }
    }

    // MARK: - Step 2: Cressi

    static func cressiModel(_ name: String) -> ComputerModel? {
        guard let underscore = name.firstIndex(of: "_") else { return nil }
        let head = name[..<underscore].lowercased()
        let tail = name[name.index(after: underscore)...]
        guard let model = UInt32(head, radix: 16),
              String(model, radix: 16) == head,
              tail.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit })
        else { return nil }
        return DeviceCatalog.model(family: .cressiGoa, modelID: model)
    }

    // MARK: - Step 3: prefix table

    /// Case-insensitive, anchored; most specific first.
    static let prefixTable: [(prefix: String, family: DeviceFamily, modelID: UInt32)] = [
        ("Mares Genius", .maresIconHD, 0x1C),
        ("Sirius L", .maresIconHD, 0x33),
        ("Sirius", .maresIconHD, 0x2F),
        ("Quad Ci", .maresIconHD, 0x31),
        ("Quad Air", .maresIconHD, 0x23),
        ("Quad2", .maresIconHD, 0x32),
        ("Puck Pro U", .maresIconHD, 0x35),
        ("Puck Pro", .maresIconHD, 0x18),
        ("Puck4", .maresIconHD, 0x35),
        ("Puck Lite", .maresIconHD, 0x35),
        ("Puck Air", .maresIconHD, 0x2D),
        ("Puck", .maresIconHD, 0x18),
        ("Smart Air", .maresIconHD, 0x24),
        ("Smart Apnea", .maresIconHD, 0x010010),
        ("Smart", .maresIconHD, 0x000010),
        ("Mares bluelink pro", .maresIconHD, 0x000010),
        ("Tablet", .seacScreen, 0x10)
    ]

    static func prefixModel(_ name: String) -> ComputerModel? {
        let lowered = name.lowercased()
        guard let entry = prefixTable.first(where: { lowered.hasPrefix($0.prefix.lowercased()) }) else {
            return nil
        }
        return DeviceCatalog.model(family: entry.family, modelID: entry.modelID)
    }

    // MARK: - Step 4: libdivecomputer

    /// The Symbios model a name advertises, with libdivecomputer's own rule
    /// (`dc_match_halcyon`, models in catalog order): "H" and the model on two digits,
    /// ignoring case (e.g. "H07…" → Handset), else a name of at least 10 digits whose 5th
    /// and 6th digits are the model (e.g. "1234075678" → Handset). Nil when no catalog
    /// model matches.
    static func halcyonModel(_ name: String) -> UInt32? {
        let bytes = Array(name.utf8)
        let isDigit: (UInt8) -> Bool = { (0x30...0x39).contains($0) }
        let allDigits = bytes.count >= 10 && bytes.allSatisfy(isDigit)
        for model in DeviceCatalog.supportedModels where model.family == .halcyonSymbios {
            guard model.modelID < 100 else { continue }
            let code = Array(String(format: "%02u", model.modelID).utf8)
            if bytes.count >= 3, bytes[0] | 0x20 == UInt8(ascii: "h"), Array(bytes[1...2]) == code {
                return model.modelID
            }
            if allDigits, Array(bytes[4...5]) == code {
                return model.modelID
            }
        }
        return nil
    }

    enum PatternMatch { case prefix, substring }

    /// Pattern → descriptor (vendor, product); case-sensitive; first match wins.
    static let patternTable: [(pattern: String, match: PatternMatch, vendor: String, product: String)] = [
        // Shearwater ("Petrel" covers both Petrel generations)
        ("Predator", .substring, "Shearwater", "Predator"),
        ("Perdix 2", .substring, "Shearwater", "Perdix 2"),
        ("Perdix 3", .substring, "Shearwater", "Perdix 3"),
        ("Petrel 3", .substring, "Shearwater", "Petrel 3"),
        ("Petrel", .substring, "Shearwater", "Petrel 2"),
        ("Perdix", .substring, "Shearwater", "Perdix"),
        ("Teric", .substring, "Shearwater", "Teric"),
        ("Peregrine TX", .substring, "Shearwater", "Peregrine TX"),
        ("Peregrine", .substring, "Shearwater", "Peregrine"),
        ("NERD 2", .substring, "Shearwater", "Nerd 2"),
        ("NERD", .prefix, "Shearwater", "Nerd"),
        ("Tern SC", .prefix, "Shearwater", "Tern"),
        ("Tern", .prefix, "Shearwater", "Tern"),
        // Suunto
        ("EON Steel", .substring, "Suunto", "EON Steel"),
        ("Suunto D5", .substring, "Suunto", "D5"),
        ("EON Core", .substring, "Suunto", "EON Core"),
        // Scubapro
        ("G2 HUD", .prefix, "Scubapro", "G2 HUD"),
        ("HUD", .prefix, "Scubapro", "G2 HUD"),
        ("G2", .prefix, "Scubapro", "G2"),
        ("G3", .prefix, "Scubapro", "G3"),
        ("Aladin A1", .prefix, "Scubapro", "Aladin A1"),
        ("Aladin A2", .prefix, "Scubapro", "Aladin A2"),
        ("Aladin", .substring, "Scubapro", "Aladin Sport Matrix"),
        ("A1", .prefix, "Scubapro", "Aladin A1"),
        ("A2", .prefix, "Scubapro", "Aladin A2"),
        ("Luna 2.0 AI", .substring, "Scubapro", "Luna 2.0 AI"),
        ("Luna 2.0", .substring, "Scubapro", "Luna 2.0"),
        // Mares
        ("Mares Genius", .substring, "Mares", "Genius"),
        ("Sirius L", .prefix, "Mares", "Sirius L"),
        ("Sirius", .prefix, "Mares", "Sirius"),
        ("Quad Ci", .substring, "Mares", "Quad Ci"),
        ("Puck4", .substring, "Mares", "Puck 4"),
        // Cressi (real names are "<hex>_<hex>", handled by step 2)
        ("CARESIO_", .prefix, "Cressi", "Cartesio"),
        ("GOA_", .prefix, "Cressi", "Goa"),
        ("Leonardo", .substring, "Cressi", "Leonardo 2.0"),
        ("Donatello", .substring, "Cressi", "Donatello"),
        ("Michelangelo", .substring, "Cressi", "Michelangelo"),
        ("Neon", .prefix, "Cressi", "Neon"),
        ("Nepto", .prefix, "Cressi", "Nepto"),
        // Heinrichs Weikamp
        ("OSTC 3", .substring, "Heinrichs Weikamp", "OSTC Plus"),
        ("OSTC s#", .substring, "Heinrichs Weikamp", "OSTC Sport"),
        ("OSTC s ", .substring, "Heinrichs Weikamp", "OSTC Sport"),
        ("OSTC 4-", .substring, "Heinrichs Weikamp", "OSTC 4"),
        ("OSTC 2-", .substring, "Heinrichs Weikamp", "OSTC 2N"),
        ("OSTC + ", .substring, "Heinrichs Weikamp", "OSTC 2"),
        ("OSTC", .substring, "Heinrichs Weikamp", "OSTC 2"),
        // Others
        ("COSMIQ", .substring, "Deepblu", "Cosmiq+"),
        ("S1", .prefix, "Oceans", "S1"),
        ("McLean Extreme", .substring, "McLean", "Extreme"),
        ("DiveComputer", .substring, "Tecdiving", "DiveComputer.eu"),
        ("DS", .prefix, "Ratio", "iX3M 2021 GPS Easy"),
        ("IX5M", .prefix, "Ratio", "iX3M 2021 GPS Easy"),
        ("RATIO-", .prefix, "Ratio", "iX3M 2021 GPS Easy")
    ]

    /// The libdivecomputer descriptor for an advertised name (any family, any transport
    /// for the pattern table; BLE only for the filter fallback), or nil.
    static func libraryDescriptor(forName name: String) -> LibraryDescriptor? {
        if let entry = patternTable.first(where: { matches(name, $0.pattern, $0.match) }),
           let descriptor = DescriptorLookup.first(vendor: entry.vendor, product: entry.product) {
            return descriptor
        }
        return DescriptorLookup.firstBLEMatch(forAdvertisedName: name)
    }

    private static func matches(_ name: String, _ pattern: String, _ match: PatternMatch) -> Bool {
        switch match {
        case .prefix: return name.utf8.starts(with: pattern.utf8)
        case .substring: return name.range(of: pattern, options: .literal) != nil
        }
    }
}
