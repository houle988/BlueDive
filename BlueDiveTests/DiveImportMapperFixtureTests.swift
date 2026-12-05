import Foundation
import DiveComputerKit
import SwiftData
import Testing
@testable import BlueDive

/// `DiveImportMapper` on real dives downloaded over Bluetooth.
///
/// Each fixture folder holds a BlueDive XML export with the dives' raw dive-computer bytes
/// (`export.bluedive`) and the computer's Fingerprint XML (`fingerprints.bluedive`, the stored
/// family and model). The raw bytes are only used as real dives: every dive goes through
/// `DiveParser` and `DiveImportMapper.makeDive`, and a re-download merged into it must change
/// nothing. (These exports were made by the former LibDCSwift version; the comparison with that
/// version's output was removed once every user had moved to DiveComputerKit.) The folders are
/// private dive data (Packages/DiveComputerKit/Docs/DECISIONS.md, Q3): set `BLUEDIVE_PARITY_DIR`
/// (with xcodebuild, `TEST_RUNNER_BLUEDIVE_PARITY_DIR`) to the folder that contains them.
@MainActor
@Suite(.enabled(if: MapperFixtures.directory != nil, "Set BLUEDIVE_PARITY_DIR to run the mapper fixture tests"),
       .serialized)
final class DiveImportMapperFixtureTests {

    /// A re-download merged into the dive it created changes nothing, tank IDs included.
    @Test(arguments: MapperFixtures.computers)
    func mergingTheSameDownloadChangesNothing(_ folder: URL) throws {
        let fixture = try MapperFixtures.load(folder)
        for old in fixture.dives {
            let diveData = try fixture.diveData(old)
            let dive = DiveImportMapper.makeDive(from: diveData, diveNumber: 1, previousDiveEndTime: nil,
                                                 diverName: "", context: fixture.context)
            let before = try MapperFixtures.diveElement(BlueDiveXMLExporter.generateXML(for: dive))
            DiveImportMapper.merge(diveData, into: dive, context: fixture.context)
            let after = try MapperFixtures.diveElement(BlueDiveXMLExporter.generateXML(for: dive))
            if let difference = MapperFixtures.firstDifference(before, after) {
                Issue.record("\(folder.lastPathComponent) \(old.value("date") ?? ""): \(difference)")
            }
        }
    }

    /// The fixture folder of a tester's Shearwater CCR dive (O₂ and diluent transmitters, an
    /// open-circuit bailout), exported by the mapper after the Shearwater CCR gas fix.
    nonisolated static let shearwaterCCRFolder = MapperFixtures.directory?.appendingPathComponent("Petrel 3 CCR")

    /// The Shearwater CCR gas fix (Packages/DiveComputerKit/Docs/DECISIONS.md L10) on a real
    /// dive: the oxygen transmitter is pure oxygen, the diluent stays on its transmitter and the
    /// bailout gas gets its own tank. Only the tanks are compared (gas, type, pressures, usage
    /// window; not their IDs), so fields added elsewhere in the export do not break the check.
    @Test(.enabled(if: shearwaterCCRFolder.map {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("export.bluedive").path)
    } ?? false))
    func theShearwaterCCRDiveKeepsItsTanks() throws {
        let fixture = try MapperFixtures.load(try #require(Self.shearwaterCCRFolder))
        func tanks(_ dive: XMLElementTree) -> [String: String] {
            dive.flattened().filter { $0.key.hasPrefix("tanks[") && !$0.key.hasSuffix("/id[1]") }
        }
        for old in fixture.dives {
            let dive = DiveImportMapper.makeDive(from: try fixture.diveData(old), diveNumber: 1,
                                                 previousDiveEndTime: nil, diverName: "", context: fixture.context)
            let produced = try MapperFixtures.diveElement(BlueDiveXMLExporter.generateXML(for: dive))
            #expect(!tanks(old).isEmpty)
            #expect(tanks(produced) == tanks(old))
        }
    }
}

// MARK: - Fixtures

enum MapperFixtures {

    static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["BLUEDIVE_PARITY_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var computers: [URL] {
        guard let directory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.sorted()
            .map { directory.appendingPathComponent($0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("export.bluedive").path) }
    }

    struct Fixture {
        let dives: [XMLElementTree]
        let family: DeviceFamily
        let modelID: UInt32
        let context: DiveImportContext

        func diveData(_ dive: XMLElementTree) throws -> DiveData {
            guard let base64 = dive.value("rawDiveComputerData"),
                  let raw = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
                throw FixtureError.noRawData(dive.value("date") ?? "")
            }
            var data = try DiveParser.parse(family: family, modelID: modelID, data: raw, diveNumber: 1)
            data.rawData = raw
            data.fingerprint = dive.value("fingerprintData").flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            return data
        }
    }

    enum FixtureError: Error { case badFixture(String), noRawData(String) }

    static func load(_ folder: URL) throws -> Fixture {
        let export = try XMLElementTree.parse(Data(contentsOf: folder.appendingPathComponent("export.bluedive")))
        let devices = try XMLElementTree.parse(Data(contentsOf: folder.appendingPathComponent("fingerprints.bluedive")))
        guard let device = devices.descendants("device").first,
              let familyRaw = device.value("familyID"), let family = DeviceFamily(rawValue: familyRaw),
              let modelID = device.value("modelID").flatMap(UInt32.init) else {
            throw FixtureError.badFixture(folder.lastPathComponent)
        }
        let dives = export.descendants("dive").sorted { ($0.value("date") ?? "") < ($1.value("date") ?? "") }
        guard let first = dives.first else { throw FixtureError.badFixture(folder.lastPathComponent) }
        // As the import builds it for a known device: the catalog name for the stored model,
        // the stored serial, the "Filter unused tanks" setting and the weight unit in effect
        // when these dives were downloaded (off; the dives' own import weight unit).
        let context = DiveImportContext(
            deviceFamily: family,
            catalogComputerName: DeviceCatalog.supportedModels.first { $0.family == family && $0.modelID == modelID }?.name,
            connectedDeviceName: nil,
            computerSerial: device.value("serial"),
            filterUnusedTanks: false,
            importWeightUnit: first.value("weightFormat") ?? "kg")
        return Fixture(dives: dives, family: family, modelID: modelID, context: context)
    }

    /// The single `<dive>` of a one-dive export.
    static func diveElement(_ xml: String) throws -> XMLElementTree {
        guard let dive = try XMLElementTree.parse(Data(xml.utf8)).descendants("dive").first else {
            throw FixtureError.badFixture("export without a dive")
        }
        return dive
    }

    /// The first differing value, as "path: expected … got …"; nil when equal.
    static func firstDifference(_ expected: XMLElementTree, _ actual: XMLElementTree) -> String? {
        let a = expected.flattened(), b = actual.flattened()
        for key in Set(a.keys).union(b.keys).sorted() {
            if a[key] != b[key] {
                return "\(key): expected \(a[key].map { "\"\($0.prefix(80))\"" } ?? "nothing"), got \(b[key].map { "\"\($0.prefix(80))\"" } ?? "nothing")"
            }
        }
        return nil
    }
}

// MARK: - A minimal XML tree (Foundation's XMLDocument is macOS-only)

final class XMLElementTree {
    let name: String
    var attributes: [String: String]
    var text = ""
    var children: [XMLElementTree] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Trimmed text of the first direct child named `name`.
    func value(_ name: String) -> String? {
        children.first { $0.name == name }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func descendants(_ name: String) -> [XMLElementTree] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.descendants(name) }
    }

    /// Every leaf text and attribute, keyed by an indexed path ("tanks[1]/tank[1]/o2[1]").
    func flattened() -> [String: String] {
        var result: [String: String] = [:]
        func walk(_ element: XMLElementTree, _ path: String) {
            for (key, value) in element.attributes { result["\(path)@\(key)"] = value }
            if element.children.isEmpty {
                result[path] = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var counts: [String: Int] = [:]
            for child in element.children {
                counts[child.name, default: 0] += 1
                let childPath = path.isEmpty ? "\(child.name)[\(counts[child.name]!)]" : "\(path)/\(child.name)[\(counts[child.name]!)]"
                walk(child, childPath)
            }
        }
        var counts: [String: Int] = [:]
        for child in children {
            counts[child.name, default: 0] += 1
            walk(child, "\(child.name)[\(counts[child.name]!)]")
        }
        for (key, value) in attributes { result["@\(key)"] = value }
        return result
    }

    static func parse(_ data: Data) throws -> XMLElementTree {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw MapperFixtures.FixtureError.badFixture(parser.parserError?.localizedDescription ?? "XML")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLElementTree?
        private var stack: [XMLElementTree] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let element = XMLElementTree(name: elementName, attributes: attributeDict)
            stack.last?.children.append(element)
            if root == nil { root = element }
            stack.append(element)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            stack.removeLast()
        }
    }
}
