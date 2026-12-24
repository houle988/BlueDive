import Foundation
import Testing
@testable import BlueDive

/// Edit Gas → Apply Tank Templates: what a tank template fills in a
/// tank (`TankDraft.apply`), the template suggested for a tank and the tanks the sheet adds.
/// All values are made up.
@MainActor
struct ApplyTankTemplatesTests {

    private func al40Bailout() -> TankTemplate {
        TankTemplate(name: "AL40 Bailout", volume: 5.7, workingPressure: 207, material: "Aluminium",
                     format: "Bailout", o2: 0.50, he: 0)
    }

    private func diluent() -> TankTemplate {
        TankTemplate(name: "3 L Diluent", volume: 3, workingPressure: 232, material: "Steel",
                     format: "Diluent", o2: 0.18, he: 0.45)
    }

    // MARK: - Copying a Template

    @Test func sizeWithoutWorkingPressureIsCopiedInTheSameUnit() {
        var draft = TankDraft(tank: nil)
        draft.apply(template: TankTemplate(name: "3 L", volume: 3), volumeUnit: .liters,
                    pressureUnit: .bar, copyGas: false)
        #expect(draft.resolvedTank.volume == 3)
    }

    @Test func sizeWithoutWorkingPressureIsNotConverted() {
        var draft = TankDraft(tank: nil)
        draft.apply(template: TankTemplate(name: "3 L", volume: 3), volumeUnit: .cubicFeet,
                    pressureUnit: .psi, copyGas: false)
        #expect(draft.resolvedTank.volume == nil)
    }

    @Test func sizeAndPressureAreConvertedToTheDivesUnits() {
        var draft = TankDraft(tank: nil)
        draft.apply(template: TankTemplate(name: "AL80", volume: 80, workingPressure: 3000,
                                           volumeUnit: "cubic feet", pressureUnit: "psi"),
                    volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        let tank = draft.resolvedTank
        let wpBar = PressureUnit.bar.convert(3000, from: .psi)
        #expect(tank.workingPressure == wpBar)
        #expect(tank.volume == (80 * 28.3168) / wpBar)
    }

    @Test func copyGasWritesTheTemplatesMix() {
        var draft = TankDraft(tank: TankData(o2: 0.21))
        draft.apply(template: diluent(), volumeUnit: .liters, pressureUnit: .bar,
                    copyGas: true)
        #expect(draft.resolvedTank.o2 == 0.18)
        #expect(draft.resolvedTank.he == 0.45)
    }

    // MARK: - Apply Tank Templates (fills)

    @Test func applyReplacesTheSizeAndPressureAComputerReported() {
        var draft = TankDraft(tank: TankData(o2: 0.50, volume: 12, startPressure: 200, endPressure: 120,
                                             workingPressure: 232))
        draft.apply(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar,
                    copyGas: false)
        let tank = draft.resolvedTank
        #expect(tank.volume == 5.7)
        #expect(tank.workingPressure == 207)
        #expect(tank.tankMaterial == "Aluminium")
        #expect(tank.tankType == "Bailout")
        // Dive-specific values are never touched.
        #expect(tank.startPressure == 200)
        #expect(tank.endPressure == 120)
    }

    @Test func applyReplacesAReportedFormatButNeverClearsOne() {
        var replaced = TankDraft(tank: TankData(o2: 0.18, he: 0.45, tankType: "Diluent"))
        replaced.apply(template: TankTemplate(name: "Rebreather", format: "Rebreather"),
                       volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        #expect(replaced.resolvedTank.tankType == "Rebreather")

        var kept = TankDraft(tank: TankData(o2: 0.18, he: 0.45, tankType: "Diluent"))
        kept.apply(template: TankTemplate(name: "Size only", volume: 3, workingPressure: 232),
                   volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        #expect(kept.resolvedTank.tankType == "Diluent")
        #expect(kept.resolvedTank.volume == 3)
    }

    @Test func copyingTheSameMixKeepsTheStoredFractions() {
        let stored = TankData(o2: 0.3217, volume: nil)
        var draft = TankDraft(tank: stored)
        draft.apply(template: TankTemplate(name: "EAN32", volume: 12, workingPressure: 232, o2: 0.32),
                    volumeUnit: .liters, pressureUnit: .bar, copyGas: true)
        // The template's 32 % equals the shown mix: the stored fraction is kept.
        #expect(draft.resolvedTank.o2 == 0.3217)
    }

    @Test func templateWithoutSizeKeepsTheTanksSize() {
        let reported = TankDraft(tank: TankData(o2: 0.50, volume: 12, workingPressure: 232))
        let formatOnly = TankTemplate(name: "Bailout", format: "Bailout")
        let result = TankDraft.applyingTemplates(to: [reported], assignments: [reported.id: formatOnly],
                                                 additions: [], gasCopiedTankIDs: [],
                                                 volumeUnit: .liters, pressureUnit: .bar)
        let tank = result.drafts[0].resolvedTank
        #expect(tank.volume == 12)
        #expect(tank.workingPressure == 232)
        #expect(tank.tankType == "Bailout")
    }

    @Test func reapplyingATemplateHoldsTheSameValues() {
        // Edit Gas's footer counts a tank its template left as it was (applied again).
        let dil = TankDraft(tank: TankData(o2: 0.32, volume: 11, workingPressure: 207,
                                           tankMaterial: "Aluminium", tankType: "Diluent"))
        let template = TankTemplate(name: "Double 40s Diluent", volume: 11, workingPressure: 207,
                                    material: "Aluminium", format: "Diluent")
        let again = TankDraft.applyingTemplates(to: [dil], assignments: [dil.id: template], additions: [],
                                                gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(again.drafts[0].holdsSameValues(as: dil))
        // A template with other values changes the tank.
        let changed = TankDraft.applyingTemplates(to: [dil], assignments: [dil.id: al40Bailout()], additions: [],
                                                  gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(!changed.drafts[0].holdsSameValues(as: dil))
    }

    @Test func anUnusableWorkingPressureIsNeverCopied() {
        for wp in [0, -1, Double.nan, Double.infinity] {
            var draft = TankDraft(tank: TankData(o2: 0.21, volume: 12, workingPressure: 232))
            draft.apply(template: TankTemplate(name: "Bad", volume: 80, workingPressure: wp,
                                               volumeUnit: "cubic feet", pressureUnit: "psi"),
                        volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
            #expect(draft.resolvedTank.volume == 12)
            #expect(draft.resolvedTank.workingPressure == 232)
        }
    }

    @Test func aSizeWithoutWorkingPressureInAnotherUnitIsFlagged() {
        let litres = TankTemplate(name: "3 L", volume: 3)
        #expect(TankDraft.hasSizeNotCopied(litres, volumeUnit: .cubicFeet))
        #expect(!TankDraft.hasSizeNotCopied(litres, volumeUnit: .liters))
        #expect(!TankDraft.hasSizeNotCopied(TankTemplate(name: "No size"), volumeUnit: .cubicFeet))
        // A volume that is not a number is never copied, but is not this note's case.
        #expect(!TankDraft.hasSizeNotCopied(TankTemplate(name: "NaN", volume: .nan), volumeUnit: .cubicFeet))
    }

    /// The template lists' size: never a number in a unit it is not in, nor ∞.
    @Test func aTemplateSizeIsConvertedOnlyWithAUsableWorkingPressure() {
        #expect(TankTemplate(name: "3 L", volume: 3).convertedVolume(to: .cubicFeet) == nil)
        #expect(TankTemplate(name: "3 L", volume: 3).convertedVolume(to: .liters) == 3)
        let zeroPressure = TankTemplate(name: "AL80", volume: 80, workingPressure: 0,
                                        volumeUnit: "cubic feet", pressureUnit: "psi")
        #expect(zeroPressure.convertedVolume(to: .liters) == nil)
        let al80 = TankTemplate(name: "AL80", volume: 80, workingPressure: 3000,
                                volumeUnit: "cubic feet", pressureUnit: "psi")
        #expect(al80.convertedVolume(to: .liters) == (80 * 28.3168) / PressureUnit.bar.convert(3000, from: .psi))
    }

    // MARK: - Suggestions

    @Test func suggestsTheTemplateWithinTheTolerances() {
        let templates = [al40Bailout(), diluent()]
        let bailout = TankDraft(tank: TankData(o2: 0.48))
        #expect(TankDraft.suggestedTemplate(for: bailout, among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5)?.name == "AL40 Bailout")
        let dil = TankDraft(tank: TankData(o2: 0.20, he: 0.40, tankType: "Diluent"))
        #expect(TankDraft.suggestedTemplate(for: dil, among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5)?.name == "3 L Diluent")
    }

    @Test func suggestsNothingOutsideTheTolerances() {
        let templates = [al40Bailout(), diluent()]
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.47)), among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.18, he: 0.39)), among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func suggestsNothingForAContradictingFormatOrMaterial() {
        let templates = [al40Bailout()]
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.50, tankType: "Stage")),
                                            among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.50, tankMaterial: "Steel")),
                                            among: templates, volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func suggestionsFollowTheTolerancesChosenInSettings() {
        let templates = [al40Bailout()]
        let bailout = TankDraft(tank: TankData(o2: 0.47))
        #expect(TankDraft.suggestedTemplate(for: bailout, among: templates,
                                            volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 3, heliumTolerance: 5)?.name == "AL40 Bailout")
        // 0: an exact match only.
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.49)), among: templates,
                                            volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 0, heliumTolerance: 0) == nil)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.50)), among: templates,
                                            volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 0, heliumTolerance: 0)?.name == "AL40 Bailout")
    }

    @Test func suggestsATemplateThatOnlyFillsWhatTheTankLacks() {
        // A dive computer's tank: size and pressure reported, no material or format.
        let reported = TankDraft(tank: TankData(o2: 0.50, volume: 5.7, workingPressure: 207))
        #expect(TankDraft.suggestedTemplate(for: reported, among: [al40Bailout()],
                                            volumeUnit: .liters, pressureUnit: .bar,
                                            oxygenTolerance: 2, heliumTolerance: 5)?.name == "AL40 Bailout")
    }

    @Test func suggestsNothingThatContradictsTheTanksSizeOrPressure() {
        let otherSize = TankDraft(tank: TankData(o2: 0.50, volume: 12, workingPressure: 207))
        #expect(TankDraft.suggestedTemplate(for: otherSize, among: [al40Bailout()],
                                            volumeUnit: .liters, pressureUnit: .bar,
                                            oxygenTolerance: 2, heliumTolerance: 5) == nil)
        let otherPressure = TankDraft(tank: TankData(o2: 0.50, volume: 5.7, workingPressure: 232))
        #expect(TankDraft.suggestedTemplate(for: otherPressure, among: [al40Bailout()],
                                            volumeUnit: .liters, pressureUnit: .bar,
                                            oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func suggestsNothingWhenSeveralTemplatesMatch() {
        let other = TankTemplate(name: "AL80 Stage", volume: 11.1, workingPressure: 207, o2: 0.50)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.50)),
                                            among: [al40Bailout(), other], volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func suggestsNothingForTheBlankTankOrATemplateWithoutMix() {
        let air = TankTemplate(name: "AL80 Air", volume: 11.1, workingPressure: 207, o2: 0.21)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: nil), among: [air], volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
        let noMix = TankTemplate(name: "AL80", volume: 11.1, workingPressure: 207)
        #expect(TankDraft.suggestedTemplate(for: TankDraft(tank: TankData(o2: 0.21)), among: [noMix], volumeUnit: .liters, pressureUnit: .bar, oxygenTolerance: 2, heliumTolerance: 5) == nil)
    }

    @Test func aSizeOfZeroOrLessIsNeverCopied() {
        for volume in [0.0, -3] {
            var draft = TankDraft(tank: TankData(o2: 0.50, volume: 11.1))
            let template = TankTemplate(name: "Bad", volume: volume, workingPressure: 207)
            draft.apply(template: template, volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
            #expect(draft.resolvedTank.volume == 11.1)
            #expect(!TankDraft.hasSizeNotCopied(template, volumeUnit: .cubicFeet))
        }
    }

    @Test func aCubicFeetTankKeepsItsPressureWithoutTheTemplatesSize() {
        var imperial = TankDraft(tank: TankData(o2: 0.21, volume: 80, workingPressure: 3000))
        imperial.apply(template: TankTemplate(name: "HP", workingPressure: 3442, pressureUnit: "psi",
                                              format: "Single tank"),
                       volumeUnit: .cubicFeet, pressureUnit: .psi, copyGas: false)
        #expect(imperial.resolvedTank.workingPressure == 3000)
        #expect(imperial.resolvedTank.volume == 80)
        #expect(imperial.resolvedTank.tankType == "Single tank")
        #expect(TankDraft(tank: TankData(o2: 0.21, volume: 80, workingPressure: 3000))
            .holdsBackWorkingPressure(of: TankTemplate(name: "HP", workingPressure: 3442, pressureUnit: "psi"),
                                      volumeUnit: .cubicFeet))

        // A tank without a size has no volume to change: it takes the working pressure.
        var sizeless = TankDraft(tank: TankData(o2: 0.21))
        sizeless.apply(template: TankTemplate(name: "HP", workingPressure: 3442, pressureUnit: "psi"),
                       volumeUnit: .cubicFeet, pressureUnit: .psi, copyGas: false)
        #expect(sizeless.resolvedTank.workingPressure == 3442)

        // With the template's size, both are copied; in litres the size does not depend on it.
        var withSize = TankDraft(tank: TankData(o2: 0.21, volume: 80, workingPressure: 3000))
        withSize.apply(template: TankTemplate(name: "HP100", volume: 100, workingPressure: 3442,
                                              volumeUnit: "cubic feet", pressureUnit: "psi"),
                       volumeUnit: .cubicFeet, pressureUnit: .psi, copyGas: false)
        #expect(withSize.resolvedTank.workingPressure == 3442)
        #expect(withSize.resolvedTank.volume == 100)

        var metric = TankDraft(tank: TankData(o2: 0.21, volume: 12, workingPressure: 200))
        metric.apply(template: TankTemplate(name: "232", workingPressure: 232),
                     volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        #expect(metric.resolvedTank.workingPressure == 232)
    }

    // MARK: - Values Already There

    @Test func applyLeavesValuesThatAlreadyMatchAsStored() {
        var draft = TankDraft(tank: TankData(o2: 0.50, volume: 5.70004, workingPressure: 207.00003,
                                             tankMaterial: "aluminium", tankType: "bailout"))
        draft.apply(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        let tank = draft.resolvedTank
        #expect(tank.volume == 5.70004)
        #expect(tank.workingPressure == 207.00003)
        #expect(tank.tankMaterial == "aluminium")
        #expect(tank.tankType == "bailout")
    }

    @Test func aBlankNewTankStartsOnTheTemplatesMix() {
        #expect(TankDraft(tank: nil).templateGasStartsOnUse(preference: false))
        #expect(!TankDraft(tank: TankData(o2: 0.21)).templateGasStartsOnUse(preference: false))
        #expect(TankDraft(tank: TankData(o2: 0.21)).templateGasStartsOnUse(preference: true))
        var typed = TankDraft(tank: nil)
        typed.workingEndPressureText = "50"
        #expect(!typed.templateGasStartsOnUse(preference: false))
    }

    // MARK: - Template Summary

    @Test func aSizeThatCannotBeConvertedIsSummarizedInItsOwnUnit() {
        let display = UserPreferences.shared.volumeUnit
        let other: VolumeUnit = display == .liters ? .cubicFeet : .liters
        let template = TankTemplate(name: "No WP", volume: 3, workingPressure: 0,
                                    volumeUnit: other == .liters ? "liters" : "cubic feet")
        #expect(template.storedVolumeUnit == other)
        let summary = template.summaryDescription
        #expect(summary.contains(other.symbol))
        #expect(!summary.contains(UserPreferences.shared.pressureUnit.symbol))
    }

    // MARK: - Adding Tanks

    @Test func addedTanksReplaceTheBlankOpeningTank() {
        let blank = TankDraft(tank: nil)
        let result = TankDraft.applyingTemplates(to: [blank], assignments: [:],
                                                 additions: [diluent(), al40Bailout(), al40Bailout()],
                                                 gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(result.drafts.count == 3)
        #expect(!result.drafts.contains { $0.id == blank.id })
        #expect(result.firstAddedID == result.drafts[0].id)
        let tanks = result.drafts.map(\.resolvedTank)
        // New tanks always take their template's mix.
        #expect(tanks.map(\.o2) == [0.18, 0.50, 0.50])
        #expect(tanks.map(\.tankType) == ["Diluent", "Bailout", "Bailout"])
    }

    @Test func addedTanksKeepATouchedOrStoredTank() {
        var typed = TankDraft(tank: nil)
        typed.workingEndPressureText = "50"
        let result = TankDraft.applyingTemplates(to: [typed], assignments: [:], additions: [al40Bailout()],
                                                 gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(result.drafts.count == 2)

        let stored = TankDraft(tank: TankData(o2: 0.21))
        let withStored = TankDraft.applyingTemplates(to: [stored], assignments: [:], additions: [al40Bailout()],
                                                     gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(withStored.drafts.first?.id == stored.id)
        #expect(withStored.drafts.count == 2)
    }

    @Test func assignedTanksAreFilledAndGasFollowsTheSwitch() {
        let dil = TankDraft(tank: TankData(o2: 0.19, he: 0.44, tankType: "Diluent"))
        let bailout = TankDraft(tank: TankData(o2: 0.49))
        let assignments = [dil.id: diluent(), bailout.id: al40Bailout()]

        let without = TankDraft.applyingTemplates(to: [dil, bailout], assignments: assignments, additions: [],
                                                  gasCopiedTankIDs: [], volumeUnit: .liters, pressureUnit: .bar)
        #expect(without.firstAddedID == nil)
        #expect(without.drafts.map(\.resolvedTank.volume) == [3, 5.7])
        #expect(without.drafts.map(\.resolvedTank.o2) == [0.19, 0.49])

        let with = TankDraft.applyingTemplates(to: [dil, bailout], assignments: assignments, additions: [],
                                               gasCopiedTankIDs: [dil.id, bailout.id],
                                               volumeUnit: .liters, pressureUnit: .bar)
        #expect(with.drafts.map(\.resolvedTank.o2) == [0.18, 0.50])
        #expect(with.drafts[0].resolvedTank.he == 0.45)

        // A tank's own switch: only the diluent takes its template's gas.
        let one = TankDraft.applyingTemplates(to: [dil, bailout], assignments: assignments, additions: [],
                                              gasCopiedTankIDs: [dil.id],
                                              volumeUnit: .liters, pressureUnit: .bar)
        #expect(one.drafts.map(\.resolvedTank.o2) == [0.18, 0.49])
    }

    // MARK: - Edit Gas: Copy from Tank Template (one tank)

    @Test func theGasSwitchIsShownOnlyWhenTheMixDiffers() {
        let bailout = TankDraft(tank: TankData(o2: 0.49))
        #expect(bailout.templateGasChoice(for: al40Bailout())?.o2 == 50)
        let sameMix = TankDraft(tank: TankData(o2: 0.50))
        #expect(sameMix.templateGasChoice(for: al40Bailout()) == nil)
        // A template without a mix: no choice.
        #expect(bailout.templateGasChoice(for: TankTemplate(name: "Size only", volume: 3)) == nil)
        // A blank new tank shows it too (Air may be what was breathed), starting on.
        let blank = TankDraft(tank: nil)
        #expect(blank.templateGasChoice(for: al40Bailout())?.o2 == 50)
        #expect(blank.templateGasStartsOnUse(preference: false))
        #expect(!bailout.templateGasStartsOnUse(preference: false))
        // A blank tank and an air template: no switch.
        #expect(blank.templateGasChoice(for: TankTemplate(name: "AL80 Air", volume: 11.1, o2: 0.21, he: 0)) == nil)
    }

    @Test func copyingOneTankFillsItAsTheSheetDoes() {
        let tank = TankDraft(tank: TankData(o2: 0.49, startPressure: 200, endPressure: 120))
        for copyGas in [false, true] {
            var fromCard = tank
            fromCard.apply(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar, copyGas: copyGas)
            let fromSheet = TankDraft.applyingTemplates(
                to: [tank], assignments: [tank.id: al40Bailout()], additions: [],
                gasCopiedTankIDs: copyGas ? [tank.id] : [], volumeUnit: .liters, pressureUnit: .bar)
            let copiedTank = fromCard.resolvedTank, sheetTank = fromSheet.drafts[0].resolvedTank
            #expect(copiedTank.o2 == sheetTank.o2 && copiedTank.he == sheetTank.he)
            #expect(copiedTank.volume == sheetTank.volume && copiedTank.workingPressure == sheetTank.workingPressure)
            #expect(copiedTank.tankMaterial == sheetTank.tankMaterial && copiedTank.tankType == sheetTank.tankType)
            #expect(copiedTank.startPressure == 200 && copiedTank.endPressure == 120)
        }
    }

    @Test func aBlankNewTankCanKeepAirOrUseTheTemplatesMix() {
        var kept = TankDraft(tank: nil)
        kept.apply(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar, copyGas: false)
        #expect(kept.resolvedTank.o2 == 0.21)
        #expect(kept.resolvedTank.volume == 5.7)

        var used = TankDraft(tank: nil)
        used.apply(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar, copyGas: true)
        #expect(used.resolvedTank.o2 == 0.50)
    }

    @Test func withoutAChoiceTheTanksStoredMixIsKept() {
        // Same whole percentages: the tank's stored mix is kept.
        var stored = TankDraft(tank: TankData(o2: 0.501))
        stored.applyWithoutGasChoice(template: al40Bailout(), volumeUnit: .liters, pressureUnit: .bar)
        #expect(stored.resolvedTank.o2 == 0.501)
        #expect(stored.resolvedTank.tankType == "Bailout")
    }
}
