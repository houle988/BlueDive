import Foundation
import SwiftData
import Testing
@testable import BlueDive

/// The dive numbers a file import assigns (`ImportDiveNumbering`): Continue Numbering on and off,
/// BlueDive XML dives, divers numbered separately, date order; the import's `Dive` construction
/// (`ContentView.makeDive`) storing them; the import's numbering step against a logbook
/// (`ContentView.importNumbering`); and the formats offering the switch. All values are made up.
@MainActor
struct ImportDiveNumberingTests {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func dive(_ index: Int, hours: Double?, number: Int?, diver: String = "Diver A",
                      keeps: Bool) -> ImportDiveNumbering.Candidate {
        ImportDiveNumbering.Candidate(index: index,
                                 date: hours.map { base.addingTimeInterval($0 * 3600) },
                                 fileNumber: number, diverName: diver, keepsFileNumber: keeps)
    }

    @Test func continueNumberingReplacesTheFileNumbers() {
        let dives = [dive(0, hours: 0, number: 37, keeps: false),
                     dive(1, hours: 3, number: 38, keeps: false)]
        let numbers = ImportDiveNumbering.assignedNumbers(for: dives, highestByDiver: ["Diver A": 412])
        #expect(numbers == [0: 413, 1: 414])
    }

    @Test func keepingTheFileNumbersNumbersOnlyDivesWithoutOne() {
        let dives = [dive(0, hours: 0, number: 37, keeps: true),
                     dive(1, hours: 3, number: nil, keeps: true)]
        let numbers = ImportDiveNumbering.assignedNumbers(for: dives, highestByDiver: ["Diver A": 412])
        #expect(numbers == [1: 413])
        #expect(ImportDiveNumbering.diversNeedingNumbers([dives[0]]).isEmpty)
    }

    @Test func blueDiveXMLDivesKeepTheirNumbersAmongContinuedOnes() {
        // A BlueDive XML dive is passed with keepsFileNumber, whatever the switch.
        let dives = [dive(0, hours: 0, number: 5, keeps: true),
                     dive(1, hours: 1, number: 9, keeps: false)]
        let numbers = ImportDiveNumbering.assignedNumbers(for: dives, highestByDiver: ["Diver A": 20])
        #expect(numbers == [1: 21])
    }

    @Test func eachDiverContinuesTheirOwnSequence() {
        let dives = [dive(0, hours: 0, number: 1, diver: "Diver A", keeps: false),
                     dive(1, hours: 1, number: 2, diver: "Diver B", keeps: false),
                     dive(2, hours: 2, number: 3, diver: "Diver A", keeps: false),
                     dive(3, hours: 3, number: 4, diver: "", keeps: false)]
        #expect(ImportDiveNumbering.diversNeedingNumbers(dives) == ["Diver A", "Diver B", ""])
        // Diver B has no numbered dive yet; the unnamed diver is absent from the logbook.
        let numbers = ImportDiveNumbering.assignedNumbers(for: dives, highestByDiver: ["Diver A": 10, "Diver B": 0])
        #expect(numbers == [0: 11, 1: 1, 2: 12, 3: 1])
    }

    @Test func divesAreNumberedInDateOrderWhateverTheFileOrder() {
        // Newest first in the file, two at the same time, one without a date.
        let dives = [dive(0, hours: 5, number: nil, keeps: false),
                     dive(1, hours: nil, number: nil, keeps: false),
                     dive(2, hours: 1, number: nil, keeps: false),
                     dive(3, hours: 1, number: nil, keeps: false),
                     dive(4, hours: 0, number: nil, keeps: false)]
        let numbers = ImportDiveNumbering.assignedNumbers(for: dives, highestByDiver: [:])
        // Same time: file order. No date: last.
        #expect(numbers == [4: 1, 2: 2, 3: 3, 0: 4, 1: 5])
    }

    @Test func aHugeStoredNumberStopsTheNumberingInsteadOfTrapping() {
        // A diver at Int.max gets no number; one at Int.max − 1 gets one, then no more.
        let dives = [dive(0, hours: 0, number: 7, diver: "Diver A", keeps: false),
                     dive(1, hours: 1, number: 8, diver: "Diver B", keeps: false),
                     dive(2, hours: 2, number: 9, diver: "Diver B", keeps: false),
                     dive(3, hours: 3, number: 10, diver: "Diver C", keeps: false)]
        let numbers = ImportDiveNumbering.assignedNumbers(
            for: dives, highestByDiver: ["Diver A": .max, "Diver B": .max - 1, "Diver C": 4])
        #expect(numbers == [1: .max, 3: 5])
    }

    // MARK: The import's Dive construction

    /// A made-up dive #37, as a file from another app or computer would carry it.
    private func numberedDive() -> Dive {
        Dive(diveNumber: 37, timestamp: base)
    }

    @Test func anAssignedNumberReplacesTheFilesNumber() throws {
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: numberedDive())
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(parsed.diveNumber == 37)
        #expect(!parsed.isBlueDiveXMLImport)
        #expect(ContentView.makeDive(from: parsed, assignedDiveNumber: 413).diveNumber == 413)
    }

    @Test func withoutAnAssignedNumberTheFilesNumberIsKept() throws {
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: numberedDive())
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(ContentView.makeDive(from: parsed).diveNumber == 37)
    }

    @Test func aDiveWithoutANumberTakesTheAssignedOne() throws {
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: Dive(timestamp: base))
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(parsed.diveNumber == nil)
        #expect(ContentView.makeDive(from: parsed).diveNumber == nil)
        #expect(ContentView.makeDive(from: parsed, assignedDiveNumber: 5).diveNumber == 5)
    }

    /// The flag `commitParsedDives` reads to keep a BlueDive XML dive's number.
    @Test func aBlueDiveXMLDiveIsMarkedAsSuch() throws {
        let xml = BlueDiveXMLExporter.generateXML(for: numberedDive())
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        #expect(parsed.isBlueDiveXMLImport)
        #expect(parsed.diveNumber == 37)
    }

    // MARK: The formats offering the switch

    /// Apply All (MacDive unit detection) sets the units only: the switches the user set stay.
    @Test func applyAllKeepsTheImportSwitches() {
        var options = ImportFormatOptions()
        options.continueNumbering = false
        options.importGear = false
        options.importSpecies = false
        options.applyUnits(of: DetectedUnitSystem.imperial.formatOptions)
        #expect(options.distanceFormat == "feet")
        #expect(options.temperatureFormat == "°f")
        #expect(options.pressureFormat == "psi")
        #expect(options.volumeFormat == "cubic feet")
        #expect(options.weightFormat == "lb")
        #expect(!options.continueNumbering)
        #expect(!options.importGear)
        #expect(!options.importSpecies)
    }

    @Test func continueNumberingIsOfferedForTheDiveFormatsExceptBlueDiveXML() {
        #expect(ImportFileType.macDive.offersContinueNumbering)
        #expect(ImportFileType.uddf.offersContinueNumbering)
        #expect(ImportFileType.subsurface.offersContinueNumbering)
        #expect(ImportFileType.garminFIT.offersContinueNumbering)
        #expect(!ImportFileType.blueDive.offersContinueNumbering)
        #expect(!ImportFileType.gearCSV.offersContinueNumbering)
    }

    // MARK: The import's numbering step, against a logbook

    /// An in-memory logbook (kept alive by the caller with `withExtendedLifetime`): Diver A's
    /// dives up to #412, Diver B's up to #20, and Diver B's dive computer (serial "SN-B1").
    private func logbook() throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let context = container.mainContext
        for (number, diver) in [(411, "Diver A"), (412, "Diver A"), (20, "Diver B")] {
            context.insert(Dive(diveNumber: number, timestamp: base.addingTimeInterval(-86_400), diverName: diver))
        }
        context.insert(Gear(name: "Test computer", category: GearCategory.computer.rawValue,
                            serialNumber: "SN-B1", diverName: "Diver B"))
        try context.save()
        return container
    }

    /// The dives of a UDDF file made from `dives` (one diver and computer per file).
    private func uddfDives(_ dives: [Dive]) throws -> [BlueDiveGlobalData] {
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: dives)
        return try #require(UDDFXMLParser().parse(data: Data(uddf.utf8)))
    }

    private func numbering(_ parsed: [BlueDiveGlobalData], continues: Bool,
                           in container: ModelContainer) -> (diverNames: [Int: String], numbers: [Int: Int]) {
        ContentView.importNumbering(for: parsed, indices: Array(parsed.indices),
                                    continuesNumbering: continues, in: container.mainContext)
    }

    @Test func continuingNumbersAfterTheDiversHighestDive() throws {
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 37, timestamp: base, diverName: "Diver A")])
        let result = numbering(parsed, continues: true, in: container)
        #expect(result.diverNames == [0: "Diver A"])
        #expect(result.numbers == [0: 413])
        #expect(ContentView.makeDive(from: parsed[0], assignedDiveNumber: result.numbers[0]).diveNumber == 413)
        withExtendedLifetime(container) {}
    }

    @Test func keepingTheFileNumbersLeavesThemUnassigned() throws {
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 37, timestamp: base, diverName: "Diver A")])
        let result = numbering(parsed, continues: false, in: container)
        #expect(result.numbers.isEmpty)
        #expect(ContentView.makeDive(from: parsed[0], assignedDiveNumber: result.numbers[0]).diveNumber == 37)
        withExtendedLifetime(container) {}
    }

    /// No diver name in the file: the dive computer's serial gives the diver, whose sequence
    /// the dive continues.
    @Test func aDiveWithoutADiverTakesItsComputersDiverAndSequence() throws {
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 5, timestamp: base, computerName: "Test computer",
                                         computerSerialNumber: "SN-B1", diverName: "")])
        #expect((parsed[0].diver ?? "").isEmpty)
        let result = numbering(parsed, continues: true, in: container)
        #expect(result.diverNames == [0: "Diver B"])
        #expect(result.numbers == [0: 21])
        withExtendedLifetime(container) {}
    }

    /// Two files' dives in one batch, newest first: each diver continues their own sequence,
    /// in date order.
    @Test func eachDiverContinuesInDateOrderWhateverTheFileOrder() throws {
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 2, timestamp: base.addingTimeInterval(7200), diverName: "Diver A"),
                                    Dive(diveNumber: 1, timestamp: base, diverName: "Diver A")])
            + uddfDives([Dive(diveNumber: 9, timestamp: base.addingTimeInterval(3600), diverName: "Diver B")])
        let result = numbering(parsed, continues: true, in: container)
        #expect(result.numbers == [1: 413, 0: 414, 2: 21])
        withExtendedLifetime(container) {}
    }

    @Test func aDiverNewToTheLogbookStartsAtOne() throws {
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 80, timestamp: base, diverName: "Diver C")])
        #expect(numbering(parsed, continues: true, in: container).numbers == [0: 1])
        withExtendedLifetime(container) {}
    }

    @Test func aBlueDiveXMLDiveKeepsItsNumberWithContinueNumbering() throws {
        let container = try logbook()
        let xml = BlueDiveXMLExporter.generateXML(for: Dive(diveNumber: 37, timestamp: base, diverName: "Diver A"))
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8)))
        let result = numbering(parsed, continues: true, in: container)
        #expect(result.numbers.isEmpty)
        #expect(ContentView.makeDive(from: parsed[0], assignedDiveNumber: result.numbers[0]).diveNumber == 37)
        withExtendedLifetime(container) {}
    }

    @Test func onlyTheSelectedDivesAreNumbered() throws {
        // "Skip Duplicates" passes the indices of the dives to import only.
        let container = try logbook()
        let parsed = try uddfDives([Dive(diveNumber: 1, timestamp: base, diverName: "Diver A"),
                                    Dive(diveNumber: 2, timestamp: base.addingTimeInterval(3600), diverName: "Diver A")])
        let result = ContentView.importNumbering(for: parsed, indices: [1], continuesNumbering: true,
                                                 in: container.mainContext)
        #expect(result.numbers == [1: 413])
        withExtendedLifetime(container) {}
    }
}
