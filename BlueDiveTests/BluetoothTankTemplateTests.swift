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
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, diveMode: nil, context: context([al80EAN32()])) == 1)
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
        // Reported values equal to the template's as Edit Gas shows them (4 decimals, case and
        // surrounding spaces ignored), yet not identical: the tank must keep its own.
        let reported = TankData(o2: 0.32, volume: 11.10001, workingPressure: 207.00002, tankType: " single TANK ")
        let filled = TankTemplateMatch.filling(reported, among: candidates([al80EAN32()]),
                                               oxygenTolerance: 2, heliumTolerance: 5)
        #expect(filled?.volume == 11.10001)
        #expect(filled?.workingPressure == 207.00002)
        #expect(filled?.tankType == " single TANK ")
        #expect(filled?.tankMaterial == "Aluminium")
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
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, diveMode: nil, context: context([al80EAN32(), other])) == 0)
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
        #expect(DiveImportMapper.fillTanksFromTemplates(of: dive, diveMode: nil, context: none) == 0)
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

/// Rebreather dives: a template's format must fit the kind of dive the computer reports, so a
/// rebreather's oxygen or diluent cylinder is never labelled (or sized) as an open-circuit tank,
/// and an open-circuit deco bottle never as a rebreather cylinder. All values are made up.
@MainActor
struct BluetoothTankTemplateRebreatherTests {

    typealias Kind = TankTemplateMatch.DiveKind

    private func template(_ name: String, volume: Double, o2: Double, he: Double = 0,
                          material: String? = "Steel", format: String?) -> TankTemplateMatch.Candidate {
        TankTemplate(name: name, volume: volume, workingPressure: 200, material: material,
                     format: format, o2: o2, he: he, matchOnBluetoothImport: true)
            .matchCandidate(volumeUnit: .liters, pressureUnit: .bar)!
    }

    // Oxygen and diluent templates of both kinds.
    private var ccrOxygen: TankTemplateMatch.Candidate { template("CCR O2 3 L", volume: 3, o2: 1, format: "O2") }
    private var stageOxygen: TankTemplateMatch.Candidate {
        template("Stage O2 5.7 L", volume: 5.7, o2: 1, material: "Aluminium", format: "Stage")
    }
    private var ccrDiluent: TankTemplateMatch.Candidate { template("Diluent air 3 L", volume: 3, o2: 0.21, format: "Diluent") }
    private var singleAir: TankTemplateMatch.Candidate { template("Air 12 L", volume: 12, o2: 0.21, format: "Single tank") }
    private var bailout50: TankTemplateMatch.Candidate {
        template("Bailout EAN50", volume: 5.7, o2: 0.50, material: "Aluminium", format: "Bailout")
    }

    private func fill(_ tank: TankData, _ candidates: [TankTemplateMatch.Candidate], _ kind: Kind?) -> TankData? {
        TankTemplateMatch.filling(tank, among: candidates, oxygenTolerance: 0, heliumTolerance: 0, diveKind: kind)
    }

    private func count(_ tank: TankData, _ candidates: [TankTemplateMatch.Candidate], _ kind: Kind?) -> Int {
        TankTemplateMatch.matchCount(for: tank, among: candidates, oxygenTolerance: 0, heliumTolerance: 0, diveKind: kind)
    }

    // MARK: Tanks the computer flags (format O2 or Diluent)

    @Test(arguments: [Kind?.none, .rebreather, .openCircuit])
    func aFlaggedOxygenTankIsNeverTakenByAStageTemplate(kind: Kind?) {
        let flagged = TankData(o2: 1.0, startPressure: 200, endPressure: 120, tankType: "O2")
        #expect(fill(flagged, [stageOxygen], kind) == nil)
        #expect(count(flagged, [stageOxygen], kind) == 0)
    }

    @Test func aFlaggedOxygenTankTakesTheSizeOfARebreatherTemplateAndKeepsItsFormat() {
        let flagged = TankData(o2: 1.0, startPressure: 200, endPressure: 120, tankType: "O2")
        let filled = fill(flagged, [stageOxygen, ccrOxygen], .rebreather)
        #expect(filled?.volume == 3)
        #expect(filled?.tankMaterial == "Steel")
        #expect(filled?.tankType == "O2")
        #expect(filled?.startPressure == 200)
        // A template without a format fills it too, keeping the computer's format.
        let noFormat = template("O2 3 L", volume: 3, o2: 1, format: nil)
        #expect(fill(flagged, [noFormat], .rebreather)?.tankType == "O2")
    }

    @Test(arguments: [Kind?.none, .rebreather, .openCircuit])
    func aFlaggedDiluentIsNeverTakenByASingleTankTemplate(kind: Kind?) {
        let flagged = TankData(o2: 0.21, tankType: "Diluent")
        #expect(fill(flagged, [singleAir], kind) == nil)
        #expect(fill(flagged, [singleAir, ccrDiluent], kind)?.volume == 3)
        #expect(fill(flagged, [singleAir, ccrDiluent], kind)?.tankType == "Diluent")
    }

    // MARK: Unflagged tanks on a rebreather dive

    @Test func onARebreatherDiveAnUnflaggedOxygenTankIsNeverLabelledStage() {
        let unflagged = TankData(o2: 1.0)
        #expect(fill(unflagged, [stageOxygen], .rebreather) == nil)
        #expect(count(unflagged, [stageOxygen], .rebreather) == 0)
        // The rebreather template labels and sizes it, with no tie against the stage template.
        #expect(count(unflagged, [stageOxygen, ccrOxygen], .rebreather) == 1)
        let filled = fill(unflagged, [stageOxygen, ccrOxygen], .rebreather)
        #expect(filled?.tankType == "O2")
        #expect(filled?.volume == 3)
    }

    @Test func onARebreatherDiveAnUnflaggedDiluentIsNeverLabelledSingleTank() {
        let unflagged = TankData(o2: 0.21)
        #expect(fill(unflagged, [singleAir], .rebreather) == nil)
        #expect(fill(unflagged, [singleAir, ccrDiluent], .rebreather)?.tankType == "Diluent")
    }

    @Test func onARebreatherDiveABailoutTemplateLabelsTheBailout() {
        let filled = fill(TankData(o2: 0.50), [bailout50], .rebreather)
        #expect(filled?.tankType == "Bailout")
        #expect(filled?.volume == 5.7)
    }

    @Test(arguments: ["Single tank", "Twinset", "Sidemount", "Pony", "Stage"])
    func onARebreatherDiveNoOpenCircuitFormatIsGiven(format: String) {
        let candidate = template("Open circuit", volume: 12, o2: 0.32, format: format)
        #expect(fill(TankData(o2: 0.32), [candidate], .rebreather) == nil)
        #expect(fill(TankData(o2: 0.32), [candidate], .openCircuit)?.tankType == format)
    }

    // MARK: Unflagged tanks on an open-circuit dive

    @Test func onAnOpenCircuitDiveADecoBottleIsNeverLabelledARebreatherCylinder() {
        let deco = TankData(o2: 1.0)
        #expect(fill(deco, [ccrOxygen], .openCircuit) == nil)
        #expect(count(deco, [ccrOxygen, stageOxygen], .openCircuit) == 1)
        let filled = fill(deco, [ccrOxygen, stageOxygen], .openCircuit)
        #expect(filled?.tankType == "Stage")
        #expect(filled?.volume == 5.7)
    }

    @Test(arguments: ["Bailout", "Diluent", "O2", "Rebreather"])
    func onAnOpenCircuitDiveNoRebreatherFormatIsGiven(format: String) {
        let candidate = template("Rebreather", volume: 3, o2: 0.50, format: format)
        #expect(fill(TankData(o2: 0.50), [candidate], .openCircuit) == nil)
        #expect(fill(TankData(o2: 0.50), [candidate], .rebreather)?.tankType == format)
    }

    // MARK: Formats of neither kind, and no kind of dive

    @Test(arguments: [Kind?.none, .rebreather, .openCircuit])
    func aTemplateWithoutAFormatOrWithANeutralFormatFitsEveryDive(kind: Kind?) {
        let noFormat = template("EAN32 12 L", volume: 12, o2: 0.32, format: nil)
        #expect(fill(TankData(o2: 0.32), [noFormat], kind)?.volume == 12)
        #expect(fill(TankData(o2: 0.32), [noFormat], kind)?.tankType == nil)
        for neutral in ["Drysuit", "Other", "Deco bottle", "  "] {
            let candidate = template("Neutral", volume: 2, o2: 0.32, format: neutral)
            #expect(fill(TankData(o2: 0.32), [candidate], kind)?.volume == 2, "format \(neutral)")
        }
    }

    @Test func withoutAKindOfDiveEveryFormatFitsAsBefore() {
        let unflagged = TankData(o2: 1.0)
        #expect(fill(unflagged, [stageOxygen], nil)?.tankType == "Stage")
        #expect(fill(unflagged, [ccrOxygen], nil)?.tankType == "O2")
        // Both match: a tie fills nothing, as before.
        #expect(count(unflagged, [stageOxygen, ccrOxygen], nil) == 2)
        #expect(fill(unflagged, [stageOxygen, ccrOxygen], nil) == nil)
    }

    @Test func formatsCompareIgnoringCaseAndSurroundingSpaces() {
        #expect(!TankTemplateMatch.format(" stage ", fits: .rebreather))
        #expect(!TankTemplateMatch.format("o2", fits: .openCircuit))
        #expect(TankTemplateMatch.format(" BAILOUT", fits: .rebreather))
        #expect(TankTemplateMatch.format(nil, fits: .rebreather))
        #expect(TankTemplateMatch.format("Stage", fits: nil))
    }

    // MARK: The dive mode the computer reports

    @Test func theDiveModeGivesTheKindOfDive() {
        let unflagged = [TankData(o2: 0.21), TankData(o2: 0.50)]
        #expect(DiveImportMapper.templateDiveKind(for: .openCircuit, tanks: unflagged) == .openCircuit)
        #expect(DiveImportMapper.templateDiveKind(for: .closedCircuit, tanks: unflagged) == .rebreather)
        #expect(DiveImportMapper.templateDiveKind(for: .semiClosedCircuit, tanks: unflagged) == .rebreather)
        // Gauge (also a rebreather's backup computer), freediving and none: every format fits.
        #expect(DiveImportMapper.templateDiveKind(for: .gauge, tanks: unflagged) == nil)
        #expect(DiveImportMapper.templateDiveKind(for: .freedive, tanks: unflagged) == nil)
        #expect(DiveImportMapper.templateDiveKind(for: nil, tanks: unflagged) == nil)
    }

    @Test(arguments: ["O2", "Diluent", "diluent"])
    func aFlaggedCylinderMakesTheUnflaggedTanksBailouts(format: String) {
        let tanks = [TankData(o2: 1.0, tankType: format), TankData(o2: 0.21)]
        #expect(DiveImportMapper.templateDiveKind(for: .closedCircuit, tanks: tanks) == .rebreatherWithFlaggedCylinders)
        #expect(DiveImportMapper.templateDiveKind(for: .semiClosedCircuit, tanks: tanks) == .rebreatherWithFlaggedCylinders)
        // Other modes ignore the flags.
        #expect(DiveImportMapper.templateDiveKind(for: .openCircuit, tanks: tanks) == .openCircuit)
        #expect(DiveImportMapper.templateDiveKind(for: .gauge, tanks: tanks) == nil)
        // A bailout or stage format is not a flag.
        let bailouts = [TankData(o2: 0.50, tankType: "Bailout"), TankData(o2: 0.21, tankType: "Stage")]
        #expect(DiveImportMapper.templateDiveKind(for: .closedCircuit, tanks: bailouts) == .rebreather)
    }

    // MARK: Bailouts on a rebreather dive whose computer flagged its cylinders

    private var bailoutAir: TankTemplateMatch.Candidate {
        template("Bailout air AL80", volume: 11.1, o2: 0.21, material: "Aluminium", format: "Bailout")
    }
    private var bailoutOxygen: TankTemplateMatch.Candidate {
        template("Bailout O2 AL40", volume: 5.7, o2: 1, material: "Aluminium", format: "Bailout")
    }

    @Test func anUnflaggedAirBailoutIsNeverLabelledDiluent() {
        let bailout = TankData(o2: 0.21, startPressure: 200, endPressure: 150)
        #expect(fill(bailout, [ccrDiluent], .rebreatherWithFlaggedCylinders) == nil)
        #expect(count(bailout, [ccrDiluent, bailoutAir], .rebreatherWithFlaggedCylinders) == 1)
        let filled = fill(bailout, [ccrDiluent, bailoutAir], .rebreatherWithFlaggedCylinders)
        #expect(filled?.tankType == "Bailout")
        #expect(filled?.volume == 11.1)
        // A breathed bailout still counts for RMV/SAC.
        #expect(filled?.isExcludedFromRMV == false)
    }

    @Test func anUnflaggedOxygenBailoutIsNeverLabelledCCROxygen() {
        let bailout = TankData(o2: 1.0)
        #expect(fill(bailout, [ccrOxygen], .rebreatherWithFlaggedCylinders) == nil)
        let filled = fill(bailout, [ccrOxygen, bailoutOxygen], .rebreatherWithFlaggedCylinders)
        #expect(filled?.tankType == "Bailout")
        #expect(filled?.volume == 5.7)
        #expect(filled?.isExcludedFromRMV == false)
    }

    @Test(arguments: ["Diluent", "O2", "Rebreather", "Single tank", "Twinset", "Sidemount", "Pony", "Stage"])
    func onAFlaggedRebreatherDiveAnUnflaggedTankTakesOnlyBailoutOrNeutralFormats(format: String) {
        let candidate = template("Refused", volume: 3, o2: 0.32, format: format)
        #expect(fill(TankData(o2: 0.32), [candidate], .rebreatherWithFlaggedCylinders) == nil)
        for allowed in ["Bailout", "Drysuit", "Other", "Deco bottle"] {
            let fits = template("Allowed", volume: 4, o2: 0.32, format: allowed)
            #expect(fill(TankData(o2: 0.32), [fits], .rebreatherWithFlaggedCylinders)?.volume == 4, "format \(allowed)")
        }
        let noFormat = template("No format", volume: 4, o2: 0.32, format: nil)
        #expect(fill(TankData(o2: 0.32), [noFormat], .rebreatherWithFlaggedCylinders)?.tankType == nil)
    }

    @Test func onAFlaggedRebreatherDiveTheFlaggedCylindersStillTakeTheirTemplates() {
        let diluent = TankData(o2: 0.21, tankType: "Diluent")
        let filledDiluent = fill(diluent, [ccrDiluent, bailoutAir], .rebreatherWithFlaggedCylinders)
        #expect(filledDiluent?.tankType == "Diluent")
        #expect(filledDiluent?.volume == 3)
        let oxygen = TankData(o2: 1.0, tankType: "O2")
        let filledOxygen = fill(oxygen, [ccrOxygen, bailoutOxygen], .rebreatherWithFlaggedCylinders)
        #expect(filledOxygen?.tankType == "O2")
        #expect(filledOxygen?.volume == 3)
    }

    @Test func onAnUnflaggedRebreatherDiveDiluentAndBailoutTemplatesOfOneMixTie() {
        let air = TankData(o2: 0.21)
        #expect(count(air, [ccrDiluent, bailoutAir], .rebreather) == 2)
        #expect(fill(air, [ccrDiluent, bailoutAir], .rebreather) == nil)
        // With only one of them, it is used.
        #expect(fill(air, [ccrDiluent], .rebreather)?.tankType == "Diluent")
        #expect(fill(air, [bailoutAir], .rebreather)?.tankType == "Bailout")
    }

    @Test func formatsFitTheFlaggedRebreatherKind() {
        #expect(TankTemplateMatch.format("Bailout", fits: .rebreatherWithFlaggedCylinders))
        #expect(!TankTemplateMatch.format(" diluent ", fits: .rebreatherWithFlaggedCylinders))
        #expect(!TankTemplateMatch.format("o2", fits: .rebreatherWithFlaggedCylinders))
        #expect(!TankTemplateMatch.format("Rebreather", fits: .rebreatherWithFlaggedCylinders))
        #expect(!TankTemplateMatch.format("Stage", fits: .rebreatherWithFlaggedCylinders))
        #expect(TankTemplateMatch.format("Drysuit", fits: .rebreatherWithFlaggedCylinders))
        #expect(TankTemplateMatch.format(nil, fits: .rebreatherWithFlaggedCylinders))
    }

    // MARK: Through the import

    private func context(_ templates: [TankTemplate]) -> DiveImportContext {
        DiveImportContext(deviceFamily: .shearwaterPetrel, catalogComputerName: nil, connectedDeviceName: nil,
                          computerSerial: "00001234", filterUnusedTanks: false, importWeightUnit: "kg",
                          tankTemplates: TankTemplateMatch.importCandidates(from: templates, diverName: nil),
                          templateOxygenTolerance: 0, templateHeliumTolerance: 0)
    }

    private func stageO2Template() -> TankTemplate {
        TankTemplate(name: "Stage O2", volume: 5.7, workingPressure: 207, material: "Aluminium",
                     format: "Stage", o2: 1.0, he: 0, matchOnBluetoothImport: true)
    }

    private func ccrO2Template() -> TankTemplate {
        TankTemplate(name: "CCR O2", volume: 3, workingPressure: 200, material: "Steel",
                     format: "O2", o2: 1.0, he: 0, matchOnBluetoothImport: true)
    }

    /// A downloaded dive whose computer reports an oxygen cylinder (flagged or not) and a
    /// diluent, in the given dive mode.
    private func download(mode: DiveData.DiveMode?, oxygenUsage: GasUsage, diluentUsage: GasUsage = .diluent,
                          templates: [TankTemplate]) -> (dive: Dive, filled: Int) {
        var data = DiveData(number: 1, datetime: Date(timeIntervalSince1970: 1_800_000_000),
                            maxDepth: 30, avgDepth: 18, divetime: 3600, temperature: 10)
        data.diveMode = mode
        data.gasMixes = [GasMix(helium: 0, oxygen: 1.0, nitrogen: 0, usage: oxygenUsage),
                         GasMix(helium: 0, oxygen: 0.21, nitrogen: 0.79, usage: diluentUsage)]
        let ctx = context(templates)
        let dive = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil,
                                             diverName: "", context: ctx)
        let filled = DiveImportMapper.fillTanksFromTemplates(of: dive, diveMode: data.diveMode, context: ctx)
        return (dive, filled)
    }

    private func oxygenTank(of dive: Dive) -> TankData? { dive.tanks.first { $0.o2Percentage == 100 } }

    @Test(arguments: [DiveData.DiveMode?.none, .closedCircuit, .openCircuit, .gauge])
    func aFlaggedCCROxygenDownloadKeepsItsFormat(mode: DiveData.DiveMode?) {
        let result = download(mode: mode, oxygenUsage: .oxygen, templates: [stageO2Template()])
        #expect(result.filled == 0)
        #expect(oxygenTank(of: result.dive)?.tankType == "O2")
        #expect(oxygenTank(of: result.dive)?.volume == nil)
    }

    @Test func anUnflaggedOxygenOnAClosedCircuitDownloadIsNotLabelledStage() {
        // The computer flagged nothing: the unflagged oxygen may be the loop's.
        let stageOnly = download(mode: .closedCircuit, oxygenUsage: .none, diluentUsage: .none,
                                 templates: [stageO2Template()])
        #expect(stageOnly.filled == 0)
        #expect(oxygenTank(of: stageOnly.dive)?.tankType == nil)
        let both = download(mode: .closedCircuit, oxygenUsage: .none, diluentUsage: .none,
                            templates: [stageO2Template(), ccrO2Template()])
        #expect(both.filled == 1)
        #expect(oxygenTank(of: both.dive)?.tankType == "O2")
        #expect(oxygenTank(of: both.dive)?.volume == 3)
    }

    @Test func anUnflaggedOxygenBesideAFlaggedDiluentIsABailout() {
        // The computer flagged the diluent: the unflagged oxygen is an open-circuit bailout,
        // never the loop's oxygen nor a stage.
        let result = download(mode: .closedCircuit, oxygenUsage: .none,
                              templates: [stageO2Template(), ccrO2Template()])
        #expect(result.filled == 0)
        #expect(oxygenTank(of: result.dive)?.tankType == nil)
        #expect(oxygenTank(of: result.dive)?.isExcludedFromRMV == false)
    }

    @Test func aCCRDownloadWithBailoutsFillsEachCylinderFromItsOwnTemplate() {
        var data = DiveData(number: 1, datetime: Date(timeIntervalSince1970: 1_800_000_000),
                            maxDepth: 45, avgDepth: 25, divetime: 5400, temperature: 9)
        data.diveMode = .closedCircuit
        // The loop's oxygen and air diluent are flagged; EAN50 and air are the bailouts.
        data.gasMixes = [GasMix(helium: 0, oxygen: 1.0, nitrogen: 0, usage: .oxygen),
                         GasMix(helium: 0, oxygen: 0.21, nitrogen: 0.79, usage: .diluent),
                         GasMix(helium: 0, oxygen: 0.50, nitrogen: 0.50, usage: .none),
                         GasMix(helium: 0, oxygen: 0.21, nitrogen: 0.79, usage: .none)]
        let templates = [
            ccrO2Template(),
            TankTemplate(name: "Diluent air", volume: 3, workingPressure: 200, material: "Steel",
                         format: "Diluent", o2: 0.21, he: 0, matchOnBluetoothImport: true),
            TankTemplate(name: "Bailout air", volume: 11.1, workingPressure: 207, material: "Aluminium",
                         format: "Bailout", o2: 0.21, he: 0, matchOnBluetoothImport: true),
            TankTemplate(name: "Bailout EAN50", volume: 5.7, workingPressure: 207, material: "Aluminium",
                         format: "Bailout", o2: 0.50, he: 0, matchOnBluetoothImport: true),
            stageO2Template()
        ]
        let ctx = context(templates)
        let dive = DiveImportMapper.makeDive(from: data, diveNumber: 1, previousDiveEndTime: nil,
                                             diverName: "", context: ctx)
        let filled = DiveImportMapper.fillTanksFromTemplates(of: dive, diveMode: data.diveMode, context: ctx)
        #expect(filled == 4)
        #expect(dive.tanks.count == 4)
        let oxygen = dive.tanks.first { $0.o2Percentage == 100 }
        #expect(oxygen?.tankType == "O2")
        #expect(oxygen?.volume == 3)
        let diluent = dive.tanks.first { $0.tankType == "Diluent" }
        #expect(diluent?.volume == 3)
        let bailouts = dive.tanks.filter { $0.tankType == "Bailout" }
        #expect(bailouts.count == 2)
        #expect(bailouts.first { $0.o2Percentage == 21 }?.volume == 11.1)
        #expect(bailouts.first { $0.o2Percentage == 50 }?.volume == 5.7)
        #expect(bailouts.allSatisfy { !$0.isExcludedFromRMV })
    }

    @Test func anUnflaggedOxygenOnAnOpenCircuitDownloadIsLabelledStage() {
        let result = download(mode: .openCircuit, oxygenUsage: .none, templates: [stageO2Template(), ccrO2Template()])
        #expect(result.filled == 1)
        #expect(oxygenTank(of: result.dive)?.tankType == "Stage")
        #expect(oxygenTank(of: result.dive)?.volume == 5.7)
    }
}
