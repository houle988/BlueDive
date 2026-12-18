import Foundation
import DiveComputerKit
import Testing
@testable import BlueDive

/// Tank templates set to Match on Bluetooth import: a new dive's tank gets the values it lacks
/// from the one template whose gas mix matches (`TankTemplateMatch`), among the templates for
/// every diver and the download's diver. All values are made up.
@MainActor
struct BluetoothTankTemplateTests {

    private func candidates(_ templates: [TankTemplate]) -> [TankTemplateMatch.Candidate] {
        templates.compactMap { $0.matchCandidate(volumeUnit: .liters, pressureUnit: .bar) }
    }

    private func al80EAN32() -> TankTemplate {
        TankTemplate(name: "AL80 EAN32", volume: 11.1, workingPressure: 207, material: "Aluminium",
                     format: "Single tank", o2: 0.32, he: 0, matchOnBluetoothImport: true)
    }

    private func context(_ templates: [TankTemplate]) -> DiveImportContext {
        DiveImportContext(deviceFamily: .shearwaterPetrel, catalogComputerName: nil, connectedDeviceName: nil,
                          computerSerial: "00001234", filterUnusedTanks: false, importWeightUnit: "kg",
                          tankTemplates: candidates(templates),
                          templateOxygenTolerance: 2, templateHeliumTolerance: 5)
    }

    private func newDive(tanks: [TankData], context: DiveImportContext) -> Dive {
        let data = DiveData(number: 1, datetime: Date(timeIntervalSince1970: 1_800_000_000),
                            maxDepth: 18, avgDepth: 11, divetime: 2400, temperature: 12)
        let dive = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil,
                                             diverName: "", context: context)
        dive.tanks = tanks
        return dive
    }

    @Test func aTankWithoutSizeIsFilledAndKeepsTheComputersValues() {
        let reported = TankData(o2: 0.31, startPressure: 200, endPressure: 70, usageStartTime: 0)
        let dive = newDive(tanks: [reported], context: context([al80EAN32()]))
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, context: context([al80EAN32()])) == 1)
        let tank = dive.tanks[0]
        #expect(tank.id == reported.id)
        #expect(tank.volume == 11.1)
        #expect(tank.workingPressure == 207)
        #expect(tank.tankMaterial == "Aluminium")
        #expect(tank.tankType == "Single tank")
        // The computer's gas and pressures are kept.
        #expect(tank.o2 == 0.31)
        #expect(tank.startPressure == 200)
        #expect(tank.endPressure == 70)
        #expect(tank.usageStartTime == 0)
    }

    @Test func aReportedValueIsKeptAndOnlyTheMissingOnesAreFilled() {
        let reported = TankData(o2: 0.32, volume: 11.1, workingPressure: 207, tankType: "Single tank")
        let filled = TankTemplateMatch.filling(reported, among: candidates([al80EAN32()]),
                                               oxygenTolerance: 2, heliumTolerance: 5)
        #expect(filled?.volume == 11.1)
        #expect(filled?.tankMaterial == "Aluminium")
        #expect(filled?.tankType == "Single tank")
    }

    @Test func nothingIsFilledWhenTheTemplateContradictsTheTank() {
        let twelveLitres = TankData(o2: 0.32, volume: 12)
        #expect(TankTemplateMatch.filling(twelveLitres, among: candidates([al80EAN32()]),
                                          oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func nothingIsFilledWhenSeveralTemplatesMatchOrNoneHasTheMix() {
        let other = TankTemplate(name: "HP100 EAN32", volume: 12.9, workingPressure: 237, o2: 0.32)
        let tank = TankData(o2: 0.32)
        #expect(TankTemplateMatch.filling(tank, among: candidates([al80EAN32(), other]),
                                          oxygenTolerance: 2, heliumTolerance: 5) == nil)
        #expect(TankTemplateMatch.matchCount(for: tank, among: candidates([al80EAN32(), other]),
                                             oxygenTolerance: 2, heliumTolerance: 5) == 2)
        // A reported size settles the tie.
        #expect(TankTemplateMatch.filling(TankData(o2: 0.32, volume: 11.1),
                                          among: candidates([al80EAN32(), other]),
                                          oxygenTolerance: 2, heliumTolerance: 5)?.tankMaterial == "Aluminium")
        let dive = newDive(tanks: [tank], context: context([al80EAN32(), other]))
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, context: context([al80EAN32(), other])) == 0)
        #expect(dive.tanks[0].volume == nil)
        let noMix = TankTemplate(name: "AL80", volume: 11.1, workingPressure: 207)
        #expect(candidates([noMix]).isEmpty)
        #expect(TankTemplateMatch.filling(TankData(o2: 0.50), among: candidates([al80EAN32()]),
                                          oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func nothingIsFilledWhenTheTankHasEverything() {
        let complete = TankData(o2: 0.32, volume: 11.1, workingPressure: 207,
                                tankMaterial: "aluminium", tankType: "Single tank")
        #expect(TankTemplateMatch.filling(complete, among: candidates([al80EAN32()]),
                                          oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func aCubicFeetTemplateIsFilledInLitres() {
        let al80 = TankTemplate(name: "AL80", volume: 80, workingPressure: 3000,
                                volumeUnit: "cubic feet", pressureUnit: "psi", o2: 0.32)
        let filled = TankTemplateMatch.filling(TankData(o2: 0.32), among: candidates([al80]),
                                               oxygenTolerance: 2, heliumTolerance: 5)
        let wpBar = PressureUnit.bar.convert(3000, from: .psi)
        #expect(filled?.workingPressure == wpBar)
        #expect(filled?.volume == (80 * 28.3168) / wpBar)
    }

    @Test func noTemplateFillsNothing() {
        var none = context([al80EAN32()])
        none.tankTemplates = []
        let dive = newDive(tanks: [TankData(o2: 0.32)], context: none)
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, context: none) == 0)
        #expect(dive.tanks[0].volume == nil)
    }

    @Test func onlyTemplatesSetToMatchAreUsed() {
        let off = TankTemplate(name: "AL80 EAN32", volume: 11.1, workingPressure: 207, o2: 0.32)
        #expect(TankTemplateMatch.importCandidates(from: [off], diverName: nil).isEmpty)
        #expect(TankTemplateMatch.importCandidates(from: [al80EAN32()], diverName: nil).count == 1)
        // A template without a gas mix never matches, even set to match.
        let noMix = TankTemplate(name: "AL80", volume: 11.1, workingPressure: 207, matchOnBluetoothImport: true)
        #expect(TankTemplateMatch.importCandidates(from: [noMix], diverName: nil).isEmpty)
        // Not set to match: it does not make a tie with one that is.
        let tied = TankTemplateMatch.importCandidates(from: [al80EAN32(), off], diverName: nil)
        #expect(TankTemplateMatch.filling(TankData(o2: 0.32), among: tied,
                                          oxygenTolerance: 2, heliumTolerance: 5)?.volume == 11.1)
    }

    @Test func aDiversTemplateFillsOnlyThatDiversDives() {
        let everyone = al80EAN32()
        let alex = TankTemplate(name: "HP100 EAN36", volume: 12.9, workingPressure: 237, o2: 0.36,
                                matchOnBluetoothImport: true, diverName: "Alex Diver")
        let forAlex = TankTemplateMatch.importCandidates(from: [everyone, alex], diverName: " Alex Diver ")
        #expect(forAlex.count == 2)
        // Compared as Equipment's diver filter does: surrounding spaces only, not case.
        #expect(TankTemplateMatch.importCandidates(from: [everyone, alex], diverName: "alex diver").count == 1)
        #expect(TankTemplateMatch.importCandidates(from: [everyone, alex], diverName: "Sam Diver").count == 1)
        // A dive without a diver gets only the templates for every diver.
        #expect(TankTemplateMatch.importCandidates(from: [everyone, alex], diverName: "").count == 1)
        #expect(TankTemplateMatch.importCandidates(from: [everyone, alex], diverName: nil).count == 1)
        // An empty or blank diver is for every diver.
        let blank = TankTemplate(name: "AL80 EAN32", volume: 11.1, workingPressure: 207, o2: 0.32,
                                 matchOnBluetoothImport: true, diverName: "  ")
        #expect(TankTemplateMatch.importCandidates(from: [blank], diverName: "Sam Diver").count == 1)
    }
}
