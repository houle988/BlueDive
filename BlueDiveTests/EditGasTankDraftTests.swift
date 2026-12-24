import Foundation
import Testing
@testable import BlueDive

/// Edit Gas with every tank in one editor: each tank's draft (`TankDraft`) and the single Save
/// (`Dive.applyTankEdits`). All values are made up.
@MainActor
struct EditGasTankDraftTests {

    /// A dive with three tanks told apart by their O₂ (21 %, 32 %, 50 %), and a profile whose
    /// readings equal 100 × (position + 1).
    private func threeTankDive() -> Dive {
        let dive = Dive()
        dive.tanks = [TankData(o2: 0.21, startPressure: 200, endPressure: 50),
                      TankData(o2: 0.32, startPressure: 210, endPressure: 120),
                      TankData(o2: 0.50, startPressure: 190, endPressure: 150)]
        dive.profileSamples = [
            DiveProfilePoint(time: 0, depth: 10, tankPressure: 100,
                             tankPressures: [0: 100, 1: 200, 2: 300], currentGas: 0),
            DiveProfilePoint(time: 60, depth: 20, tankPressure: 100,
                             tankPressures: [0: 100, 1: 200, 2: 300], currentGas: 2)
        ]
        return dive
    }

    // MARK: - TankDraft

    @Test func untouchedDraftHasNoChangesAndKeepsFullPrecision() {
        let stored = TankData(o2: 0.3217, he: 0.1049, volume: 11.1, startPressure: 206.84,
                              endPressure: 51.37, workingPressure: 232, tankMaterial: "Steel",
                              tankType: "Single tank", usageStartTime: 12.5, usageEndTime: 2_700)
        let draft = TankDraft(tank: stored)
        #expect(!draft.hasChanges)
        let resolved = draft.resolvedTank
        #expect(resolved.id == stored.id)
        // Untouched fields keep the stored values, not their rounded pre-fill text.
        #expect(resolved.o2 == 0.3217)
        #expect(resolved.he == 0.1049)
        #expect(resolved.startPressure == 206.84)
        #expect(resolved.endPressure == 51.37)
    }

    @Test func importedMixAboveOneHundredPercentIsNotAChange() {
        // A mix whose fractions add up to more than 1, as an import can give.
        let draft = TankData(o2: 0.18, he: 0.83)
        #expect(!TankDraft(tank: draft).hasChanges)
    }

    @Test func editingAnotherFieldKeepsAnImportedMixAboveOneHundredPercent() {
        var draft = TankDraft(tank: TankData(o2: 0.18, he: 0.83, endPressure: 50))
        draft.workingEndPressureText = "40"
        #expect(draft.hasChanges)
        let tank = draft.resolvedTank
        // The mix is written back exactly as imported, not capped to 100 %.
        #expect(tank.o2 == 0.18)
        #expect(tank.he == 0.83)
        #expect(tank.endPressure == 40)
    }

    @Test func untouchedOutOfRangeMixDoesNotBlockSave() {
        // An imported O₂ above 100 %: the fields cannot hold it, but untouched it is no error.
        let untouched = TankDraft(tank: TankData(o2: 1.5))
        #expect(untouched.gasBlendIssue != nil)
        #expect(!untouched.blocksSave)
        #expect(!untouched.hasChanges)

        var typed = TankDraft(tank: TankData(o2: 0.21))
        typed.o2Text = "150"
        #expect(typed.blocksSave)
    }

    @Test func retypingTheOpeningMixKeepsTheStoredMix() {
        // The fields cannot hold this stored mix; a valid mix typed then undone by retyping
        // the opening text leaves the last valid one in the working values.
        let stored = TankData(o2: 1.5)
        var draft = TankDraft(tank: stored)
        let openingO2 = draft.o2Text, openingHe = draft.heText
        draft.o2Text = "32"
        draft.heText = "0"
        draft.workingO2 = 32
        draft.workingHe = 0
        draft.o2Text = openingO2
        draft.heText = openingHe
        #expect(!draft.blocksSave)
        #expect(!draft.hasChanges)
        #expect(draft.resolvedTank.o2 == 1.5)
    }

    @Test func changingOneGasSavesTheOtherAsShown() {
        // Stored 50 % / 60 %: the He field opens at 50 so the mix fits 100 %.
        var draft = TankDraft(tank: TankData(o2: 0.50, he: 0.60))
        #expect(draft.heText == GasBlendInput.percentText(50))
        draft.o2Text = "40"
        draft.workingO2 = 40
        let tank = draft.resolvedTank
        #expect(tank.o2 == 0.40)
        // The He shown (50 %), not the stored 60 % the field never showed.
        #expect(tank.he == 0.50)
    }

    @Test func editedFieldsAreChanges() {
        var pressure = TankDraft(tank: TankData(o2: 0.21, startPressure: 200))
        pressure.workingStartPressureText = "180"
        #expect(pressure.hasChanges)
        #expect(pressure.resolvedTank.startPressure == 180)

        var mix = TankDraft(tank: TankData(o2: 0.21))
        mix.workingO2 = 32
        mix.o2Text = "32"
        #expect(mix.hasChanges)
        #expect(mix.resolvedTank.o2 == 0.32)

        var cleared = TankDraft(tank: TankData(o2: 0.21, endPressure: 50))
        cleared.workingEndPressureText = ""
        #expect(cleared.hasChanges)
        #expect(cleared.resolvedTank.endPressure == nil)
    }

    @Test func untouchedTextKeepsItsStoredForm() {
        // An imported material with a trailing space, untouched while a pressure is edited.
        var draft = TankDraft(tank: TankData(o2: 0.21, endPressure: 50, tankMaterial: "Steel ",
                                             tankType: " Single tank"))
        #expect(!draft.hasChanges)
        draft.workingEndPressureText = "40"
        #expect(draft.resolvedTank.tankMaterial == "Steel ")
        #expect(draft.resolvedTank.tankType == " Single tank")

        // An edited text is trimmed; an emptied one is none.
        draft.workingCylinderMaterial = " Aluminium "
        draft.workingCylinderType = "  "
        #expect(draft.resolvedTank.tankMaterial == "Aluminium")
        #expect(draft.resolvedTank.tankType == nil)

        // A new tank's text is trimmed too.
        var new = TankDraft(tank: nil)
        new.workingCylinderMaterial = "Steel "
        #expect(new.resolvedTank.tankMaterial == "Steel")
    }

    @Test func invalidMixIsAChange() {
        var draft = TankDraft(tank: TankData(o2: 0.21))
        draft.o2Text = "80"
        draft.heText = "30"
        #expect(draft.blocksSave)
        #expect(draft.hasChanges)
    }

    @Test func newDraftIsAirWithNoOtherValue() {
        let draft = TankDraft(tank: nil)
        #expect(draft.isNew)
        #expect(!draft.hasChanges)
        let tank = draft.resolvedTank
        #expect(tank.id == draft.id)
        #expect(tank.o2 == 0.21 && tank.he == 0)
        #expect(tank.volume == nil && tank.startPressure == nil && tank.tankMaterial == nil)
    }

    @Test func heFieldNeverOpensNegative() {
        // A stored O₂ above 100 % (an import) leaves no room for He: the field opens at 0.
        let draft = TankDraft(tank: TankData(o2: 1.5, he: 0.10))
        #expect(draft.heText == GasBlendInput.percentText(0))
        #expect(!draft.hasChanges)
        #expect(draft.resolvedTank.o2 == 1.5 && draft.resolvedTank.he == 0.10)
    }

    @Test func menuLabelFollowsTheEditedMix() {
        var draft = TankDraft(tank: TankData(o2: 0.21))
        #expect(draft.menuLabel(index: 0) == TankData(o2: 0.21).pickerLabel(index: 0))
        // As typing does: the field, then the working mix once valid.
        draft.o2Text = "50"
        draft.workingO2 = 50
        #expect(draft.menuLabel(index: 1) == TankData(o2: 0.50).pickerLabel(index: 1))
    }

    @Test func labelsNameTheTanksFormat() {
        let oxygen = TankData(o2: 1.0, tankType: "O2")
        #expect(oxygen.pickerLabel(index: 0)
                == TankData(o2: 1.0).pickerLabel(index: 0) + " · " + localizedTankFormat("O2"))
        // Pickers show the number alone; a sentence names the tank.
        #expect(oxygen.pickerLabel(index: 0).hasPrefix("1 — "))
        #expect(oxygen.sentenceLabel(index: 0).hasSuffix(oxygen.pickerLabel(index: 0)))
        #expect(oxygen.sentenceLabel(index: 0) != oxygen.pickerLabel(index: 0))
        // No format, or a blank one: the label stays as before.
        #expect(TankData(o2: 0.32, tankType: "  ").pickerLabel(index: 1) == TankData(o2: 0.32).pickerLabel(index: 1))
        // Edit Gas follows the format being edited.
        var draft = TankDraft(tank: TankData(o2: 0.32))
        draft.workingCylinderType = "Diluent"
        #expect(draft.menuLabel(index: 1) == TankData(o2: 0.32, tankType: "Diluent").pickerLabel(index: 1))
    }

    // MARK: - Dive.applyTankEdits

    @Test func saveWithNothingChangedChangesNothing() {
        let dive = threeTankDive()
        let tanks = dive.tanks.map(\.id), profile = dive.profileSamples
        #expect(!dive.applyTankEdits(changed: [], added: [], removedIDs: []))
        #expect(dive.tanks.map(\.id) == tanks)
        #expect(dive.profileSamples.map(\.tankPressures) == profile.map(\.tankPressures))
    }

    @Test func changedTanksAreWrittenByIdAndOthersKept() {
        let dive = threeTankDive()
        let second = dive.tanks[1]
        let edited = TankData(id: second.id, o2: 0.36, startPressure: 205, endPressure: 100)
        #expect(dive.applyTankEdits(changed: [edited], added: [], removedIDs: []))
        #expect(dive.tanks.map(\.o2) == [0.21, 0.36, 0.50])
        #expect(dive.tanks[1].id == second.id)
        #expect(dive.tanks[1].startPressure == 205)
        #expect(dive.tanks[0].startPressure == 200)
    }

    @Test func addedTanksAreAppendedInOrder() {
        let dive = threeTankDive()
        let first = TankData(o2: 0.80), second = TankData(o2: 1.0)
        #expect(dive.applyTankEdits(changed: [], added: [first, second], removedIDs: []))
        #expect(dive.tanks.map(\.id).suffix(2) == [first.id, second.id])
        #expect(dive.tanks.count == 5)
    }

    @Test func removalsMatchRemovingOneByOne() {
        let saved = threeTankDive()
        let ids = saved.tanks.map(\.id)
        #expect(saved.applyTankEdits(changed: [], added: [], removedIDs: [ids[0], ids[2]]))

        // The same removals made one at a time, from the highest position down.
        let oneByOne = threeTankDive()
        oneByOne.removeTank(at: 2)
        oneByOne.removeTank(at: 0)

        #expect(saved.tanks.map(\.o2) == [0.32])
        #expect(saved.tanks.map(\.o2) == oneByOne.tanks.map(\.o2))
        #expect(saved.profileSamples.map(\.tankPressures) == oneByOne.profileSamples.map(\.tankPressures))
        #expect(saved.profileSamples.map(\.currentGas) == oneByOne.profileSamples.map(\.currentGas))
    }

    @Test func removingEveryStoredTankKeepsTheAddedOne() {
        let dive = threeTankDive()
        let ids = dive.tanks.map(\.id)
        let added = TankData(o2: 0.32)
        #expect(dive.applyTankEdits(changed: [], added: [added], removedIDs: ids))
        #expect(dive.tanks.map(\.id) == [added.id])
    }

    @Test func tanksGoneFromTheDiveAreNeitherWrittenNorRemoved() {
        let dive = threeTankDive()
        let gone = TankData(o2: 0.40)
        #expect(!dive.applyTankEdits(changed: [gone], added: [], removedIDs: [UUID()]))
        #expect(dive.tanks.map(\.o2) == [0.21, 0.32, 0.50])
    }
}
