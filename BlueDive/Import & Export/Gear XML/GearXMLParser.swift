import Foundation

// MARK: - GearXMLParser

/// Parses XML files produced by GearXMLExporter.
/// The root element is `<blueDiveGearExport>` and contains
/// `<gears>`, `<gearGroups>`, and `<tankTemplates>` sections.
/// Accumulates `<serviceRecord>` child elements during XML parsing.
/// Shared by `GearXMLParser` and `BlueDiveXMLParser` to avoid duplicating the logic.
struct ServiceRecordXMLAccumulator {
    var records: [ServiceRecord] = []
    private var id: String?
    private var date: Date?
    private var description: String?
    private var cost: Double?
    private var isLegacy = false

    /// Resets in-progress temp vars for the next `<serviceRecord>` element.
    /// Does NOT clear `records` — reinitialise the struct itself to start a new gear.
    mutating func reset() {
        id = nil; date = nil; description = nil; cost = nil; isLegacy = false
    }

    /// Processes one `</elementName>` close event.
    /// Returns `true` when `</serviceRecord>` is reached and a complete record was appended.
    @discardableResult
    mutating func consume(_ elementName: String, text: String, dateFormatter: DateFormatter) -> Bool {
        switch elementName {
        case "id":          id = text.nilIfEmpty
        case "date":        date = dateFormatter.date(from: text)
        case "description": description = text
        case "cost":
            // Reject non-finite values (e.g. "inf", "nan") — JSONEncoder throws on them.
            if let v = Double(text), v.isFinite { cost = v }
        case "isLegacy":    isLegacy = (text.lowercased() == "true")
        case "serviceRecord":
            records.append(ServiceRecord(
                id: UUID(uuidString: id ?? "") ?? UUID(),
                date: date ?? .distantPast,
                description: description ?? "",
                cost: cost,
                // A missing or unparseable date means the date is unknown — treat as legacy
                // so the record gets the "Legacy Note" badge and never anchors lastServiceDate.
                isLegacy: isLegacy || date == nil
            ))
            return true
        default: break
        }
        return false
    }

    /// Encodes accumulated records to a JSON string suitable for storage in `serviceHistory`.
    /// Returns nil when there are no records or encoding fails.
    func encodedJSON() -> String? {
        guard !records.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }
}

final class GearXMLParser: NSObject, XMLParserDelegate {

    // MARK: - Parsed Result Types

    struct ParsedGear {
        var id: UUID
        var name: String
        var category: String
        var manufacturer: String?
        var model: String?
        var serialNumber: String?
        var datePurchased: Date
        var purchasePrice: Double?
        var currency: String?
        var purchasedFrom: String?
        var lastServiceDate: Date?
        var nextServiceDue: Date?
        var serviceHistory: String?
        var gearNotes: String?
        var weightContribution: Double
        var weightContributionUnit: String?
        var isInactive: Bool
        var diverName: String
        /// True when `id` was read from the file (false for a generated UUID, e.g. CSV). Two
        /// items of one file with their own different ids are distinct records, so the import
        /// does not merge them by name or serial.
        var idFromFile: Bool = false
    }

    struct ParsedGearGroup {
        var id: UUID
        var name: String
        var gearIDs: [UUID]
    }

    struct ParsedTankTemplate {
        var id: UUID
        var name: String
        var volume: Double?
        var workingPressure: Double?
        var volumeUnit: String
        var pressureUnit: String
        var material: String?
        var format: String?
        var manufacturer: String?
        var model: String?
        /// Gas mix as fractions; nil when the template has none (or the file predates it).
        var o2: Double? = nil
        var he: Double? = nil
        /// Off and nil when the file predates them.
        var matchOnBluetoothImport: Bool = false
        var diverName: String? = nil
    }

    struct GearParseResult {
        let gearItems: [ParsedGear]
        let gearGroups: [ParsedGearGroup]
        let tankTemplates: [ParsedTankTemplate]

        var isEmpty: Bool { gearItems.isEmpty && gearGroups.isEmpty && tankTemplates.isEmpty }
    }

    private(set) var gearItems: [ParsedGear] = []
    private(set) var gearGroups: [ParsedGearGroup] = []
    private(set) var tankTemplates: [ParsedTankTemplate] = []

    // MARK: - Parser Context

    private var currentText = ""
    private var isValidDocument = false
    private var isInGear = false
    private var isInGearGroup = false
    private var isInGearIDs = false
    private var isInTankTemplate = false
    private var isInMetadata = false
    private var isInServiceRecords = false
    private var isInServiceRecord = false

    // MARK: - Temporary State — Gear

    private var tempID: String?
    private var tempName: String?
    private var tempCategory: String?
    private var tempManufacturer: String?
    private var tempModel: String?
    private var tempSerialNumber: String?
    private var tempDatePurchased: Date?
    private var tempPurchasePrice: String?
    private var tempCurrency: String?
    private var tempPurchasedFrom: String?
    private var tempLastServiceDate: Date?
    private var tempNextServiceDue: Date?
    private var tempServiceHistory: String?
    private var tempStructuredServiceHistory: String?
    private var tempGearNotes: String?
    private var tempWeightContribution: String?
    private var tempWeightContributionUnit: String?
    private var tempIsInactive: String?
    private var tempDiverName: String?

    // MARK: - Temporary State — Service Record

    private var serviceRecordAccumulator = ServiceRecordXMLAccumulator()

    // MARK: - Temporary State — Gear Group

    private var tempGroupID: String?
    private var tempGroupName: String?
    private var tempGroupGearIDs: [UUID] = []

    // MARK: - Temporary State — Tank Template

    private var tempTemplateID: String?
    private var tempTemplateName: String?
    private var tempTemplateVolume: String?
    private var tempTemplateWorkingPressure: String?
    private var tempTemplateVolumeUnit: String?
    private var tempTemplatePressureUnit: String?
    private var tempTemplateMaterial: String?
    private var tempTemplateFormat: String?
    private var tempTemplateManufacturer: String?
    private var tempTemplateModel: String?
    private var tempTemplateO2: String?
    private var tempTemplateHe: String?
    private var tempTemplateMatchOnBluetoothImport: String?
    private var tempTemplateDiverName: String?

    // MARK: - Date Formatter

    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        return formatter
    }()

    // MARK: - Public API

    func parse(data: Data) -> GearParseResult? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse(), isValidDocument else { return nil }
        return GearParseResult(gearItems: gearItems, gearGroups: gearGroups, tankTemplates: tankTemplates)
    }

    // MARK: - XMLParserDelegate — Element Start

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentText = ""

        switch elementName {
        case "blueDiveGearExport":
            isValidDocument = true
        case "gear":
            isInGear = true
            resetGearTemp()
        case "gearGroup":
            isInGearGroup = true
            resetGroupTemp()
        case "gearIDs":
            isInGearIDs = true
        case "tankTemplate":
            isInTankTemplate = true
            resetTemplateTemp()
        case "metadata":
            isInMetadata = true
        case "serviceRecords":
            if isInGear {
                isInServiceRecords = true
                serviceRecordAccumulator = ServiceRecordXMLAccumulator()
            }
        case "serviceRecord":
            if isInServiceRecords {
                isInServiceRecord = true
                serviceRecordAccumulator.reset()
            }
        default:
            break
        }
    }

    // MARK: - XMLParserDelegate — Characters

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    // MARK: - XMLParserDelegate — Element End

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if isInMetadata {
            if elementName == "metadata" { isInMetadata = false }
            currentText = ""
            return
        }

        if isInGear {
            parseGearElement(elementName, text: text)
        } else if isInGearGroup {
            parseGearGroupElement(elementName, text: text)
        } else if isInTankTemplate {
            parseTankTemplateElement(elementName, text: text)
        }

        currentText = ""
    }

    // MARK: - Gear Element Parsing

    private func parseGearElement(_ elementName: String, text: String) {
        // Route service-record child elements to a dedicated function so shared element
        // names (id, date, description) never collide with gear-level fields regardless
        // of switch case order.
        if isInServiceRecord {
            if elementName == "serviceRecords" {
                // Malformed XML: </serviceRecords> arrived while a <serviceRecord> was still
                // open (no closing </serviceRecord> tag). Discard the incomplete in-progress
                // record and close both contexts so the valid records already accumulated
                // are still saved.
                serviceRecordAccumulator.reset()
                tempStructuredServiceHistory = serviceRecordAccumulator.encodedJSON()
                isInServiceRecords = false
                isInServiceRecord = false
                return
            }
            parseServiceRecordChildElement(elementName, text: text)
            return
        }
        switch elementName {
        case "serviceRecords":
            // encodedJSON() returns nil when empty, so no separate isEmpty guard needed.
            tempStructuredServiceHistory = serviceRecordAccumulator.encodedJSON()
            isInServiceRecords = false
            isInServiceRecord = false
        case "id":                   tempID = text.nilIfEmpty
        case "name":                 tempName = text.nilIfEmpty
        case "category":             tempCategory = text.nilIfEmpty
        case "manufacturer":         tempManufacturer = text.nilIfEmpty
        case "model":                tempModel = text.nilIfEmpty
        case "serialNumber":         tempSerialNumber = text.nilIfEmpty
        case "datePurchased":        tempDatePurchased = dateFormatter.date(from: text)
        case "purchasePrice":        tempPurchasePrice = text.nilIfEmpty
        case "currency":             tempCurrency = text.nilIfEmpty
        case "purchasedFrom":        tempPurchasedFrom = text.nilIfEmpty
        case "lastServiceDate":      tempLastServiceDate = dateFormatter.date(from: text)
        case "nextServiceDue":       tempNextServiceDue = dateFormatter.date(from: text)
        case "serviceHistory":       tempServiceHistory = text.nilIfEmpty
        case "gearNotes":            tempGearNotes = text.nilIfEmpty
        case "weightContribution":   tempWeightContribution = text.nilIfEmpty
        case "weightContributionUnit": tempWeightContributionUnit = text.nilIfEmpty
        case "isInactive":           tempIsInactive = text.nilIfEmpty
        case "diverName":            tempDiverName = text.nilIfEmpty
        case "gear":
            let rawCategory = tempCategory ?? ""
            // Prefer exportKey lookup so renamed display strings don't break import; fall back to the stored string.
            let resolvedCategory = GearCategory(exportKeyOrRawValue: rawCategory)?.rawValue ?? rawCategory
            let parsed = ParsedGear(
                // Missing/invalid <id> gets a new UUID — dedup by UUID won't match items from other devices
                // that exported the same gear independently with a different UUID.
                id: UUID(uuidString: tempID ?? "") ?? UUID(),
                name: tempName ?? "",
                category: resolvedCategory,
                manufacturer: tempManufacturer,
                model: tempModel,
                serialNumber: tempSerialNumber,
                datePurchased: tempDatePurchased ?? Date(),
                purchasePrice: tempPurchasePrice.flatMap(Double.init),
                currency: tempCurrency,
                purchasedFrom: tempPurchasedFrom,
                lastServiceDate: tempLastServiceDate,
                nextServiceDue: tempNextServiceDue,
                serviceHistory: tempStructuredServiceHistory ?? tempServiceHistory,
                gearNotes: tempGearNotes,
                // 0.0 matches the model's documented default; a missing <weightContribution> tag means no weight data.
                weightContribution: tempWeightContribution.flatMap(Double.init) ?? 0.0,
                weightContributionUnit: tempWeightContributionUnit,
                isInactive: tempIsInactive == "true",
                diverName: tempDiverName ?? "",
                idFromFile: UUID(uuidString: tempID ?? "") != nil
            )
            gearItems.append(parsed)
            isInGear = false
        default:
            break
        }
    }

    // MARK: - Service Record Child Element Parsing

    private func parseServiceRecordChildElement(_ elementName: String, text: String) {
        if serviceRecordAccumulator.consume(elementName, text: text, dateFormatter: dateFormatter) {
            isInServiceRecord = false
        }
    }

    // MARK: - Gear Group Element Parsing

    private func parseGearGroupElement(_ elementName: String, text: String) {
        switch elementName {
        case "id":
            if !isInGearIDs { tempGroupID = text.nilIfEmpty }
        case "name":
            tempGroupName = text.nilIfEmpty
        case "gearIDs":
            isInGearIDs = false
        case "gearID":
            if let uuid = UUID(uuidString: text) {
                tempGroupGearIDs.append(uuid)
            }
        case "gearGroup":
            let parsed = ParsedGearGroup(
                // Missing/invalid <id> gets a new UUID — dedup by UUID won't match groups from other devices
                // that exported independently with a different UUID.
                id: UUID(uuidString: tempGroupID ?? "") ?? UUID(),
                name: tempGroupName ?? "",
                gearIDs: tempGroupGearIDs
            )
            gearGroups.append(parsed)
            isInGearGroup = false
        default:
            break
        }
    }

    // MARK: - Tank Template Element Parsing

    private func parseTankTemplateElement(_ elementName: String, text: String) {
        switch elementName {
        case "id":              tempTemplateID = text.nilIfEmpty
        case "name":            tempTemplateName = text.nilIfEmpty
        case "volume":          tempTemplateVolume = text.nilIfEmpty
        case "workingPressure": tempTemplateWorkingPressure = text.nilIfEmpty
        case "volumeUnit":      tempTemplateVolumeUnit = text.nilIfEmpty
        case "pressureUnit":    tempTemplatePressureUnit = text.nilIfEmpty
        case "material":        tempTemplateMaterial = text.nilIfEmpty
        case "format":          tempTemplateFormat = text.nilIfEmpty
        case "manufacturer":    tempTemplateManufacturer = text.nilIfEmpty
        case "model":           tempTemplateModel = text.nilIfEmpty
        case "o2":              tempTemplateO2 = text.nilIfEmpty
        case "he":              tempTemplateHe = text.nilIfEmpty
        case "matchOnBluetoothImport": tempTemplateMatchOnBluetoothImport = text.nilIfEmpty
        case "diverName":       tempTemplateDiverName = text.nilIfEmpty
        case "tankTemplate":
            // An invalid mix is dropped (both values), never adjusted. A missing <he> reads as
            // He 0, but an <he> that cannot be read drops the mix: it is not taken as 0.
            let parsedHe = tempTemplateHe.map(Double.init)
            let mix = parsedHe == .some(nil) ? nil
                : TankTemplate.validatedGasMix(o2: tempTemplateO2.flatMap(Double.init),
                                               he: parsedHe ?? nil)
            let parsed = ParsedTankTemplate(
                // Missing/invalid <id> gets a new UUID — dedup by UUID won't match templates from other devices
                // that exported independently with a different UUID.
                id: UUID(uuidString: tempTemplateID ?? "") ?? UUID(),
                name: tempTemplateName ?? "",
                volume: tempTemplateVolume.flatMap(Double.init),
                workingPressure: tempTemplateWorkingPressure.flatMap(Double.init),
                volumeUnit: tempTemplateVolumeUnit ?? "liters",
                pressureUnit: tempTemplatePressureUnit ?? "bar",
                material: tempTemplateMaterial,
                format: tempTemplateFormat,
                manufacturer: tempTemplateManufacturer,
                model: tempTemplateModel,
                o2: mix?.o2,
                he: mix?.he,
                // As the editors save it: only a template with a gas mix they can show (whole
                // percentages, `TankTemplate.matchCandidate`) can match.
                matchOnBluetoothImport: mix.flatMap(TankTemplate.shownPercentages(of:)) != nil
                    && tempTemplateMatchOnBluetoothImport?.lowercased() == "true",
                diverName: tempTemplateDiverName
            )
            tankTemplates.append(parsed)
            isInTankTemplate = false
        default:
            break
        }
    }

    // MARK: - Reset

    private func resetGearTemp() {
        tempID = nil
        tempName = nil
        tempCategory = nil
        tempManufacturer = nil
        tempModel = nil
        tempSerialNumber = nil
        tempDatePurchased = nil
        tempPurchasePrice = nil
        tempCurrency = nil
        tempPurchasedFrom = nil
        tempLastServiceDate = nil
        tempNextServiceDue = nil
        tempServiceHistory = nil
        tempStructuredServiceHistory = nil
        tempGearNotes = nil
        tempWeightContribution = nil
        tempWeightContributionUnit = nil
        tempIsInactive = nil
        tempDiverName = nil
        serviceRecordAccumulator = ServiceRecordXMLAccumulator()
        isInServiceRecords = false
        isInServiceRecord = false
    }

    private func resetGroupTemp() {
        tempGroupID = nil
        tempGroupName = nil
        tempGroupGearIDs = []
        isInGearIDs = false
    }

    private func resetTemplateTemp() {
        tempTemplateID = nil
        tempTemplateName = nil
        tempTemplateVolume = nil
        tempTemplateWorkingPressure = nil
        tempTemplateVolumeUnit = nil
        tempTemplatePressureUnit = nil
        tempTemplateMaterial = nil
        tempTemplateFormat = nil
        tempTemplateManufacturer = nil
        tempTemplateModel = nil
        tempTemplateO2 = nil
        tempTemplateHe = nil
        tempTemplateMatchOnBluetoothImport = nil
        tempTemplateDiverName = nil
    }
}

// MARK: - String Helper

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
