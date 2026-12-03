import Foundation
import Testing
@testable import BlueDive

/// `GasBlendInput`, the rules of the typed O₂ and He fields in Edit Gas: whole percentages only,
/// the steppers' limits, the pre-fill round trip in several regions, and the stored fraction kept
/// while the shown percentage is unchanged. All values are made up.
@MainActor
struct GasBlendInputTests {

    // MARK: Parsing

    @Test func parsedPercentAcceptsWholeNumbers() {
        #expect(GasBlendInput.parsedPercent("18") == 18)
        #expect(GasBlendInput.parsedPercent(" 18 ") == 18)
        #expect(GasBlendInput.parsedPercent("18,0") == 18)
        #expect(GasBlendInput.parsedPercent("18.0") == 18)
        #expect(GasBlendInput.parsedPercent("0") == 0)
        #expect(GasBlendInput.parsedPercent("100") == 100)
    }

    @Test func parsedPercentRejectsFractionsAndInvalidTextWithoutTrapping() {
        for bad in ["18.5", "18,5", "", "   ", "abc", "1e400", "inf", "nan", "99999999999999999999"] {
            #expect(GasBlendInput.parsedPercent(bad) == nil, "\(bad)")
        }
    }

    @Test func percentTextRoundTripsInEveryRegion() {
        for identifier in ["en_CA", "fr_CA", "de_DE"] {
            let locale = Locale(identifier: identifier)
            for percent in 0...100 {
                let text = GasBlendInput.percentText(percent, locale: locale)
                #expect(GasBlendInput.parsedPercent(text) == percent, "\(identifier) \(percent) → \(text)")
            }
        }
    }

    // MARK: Limits

    @Test func validMixesHaveNoIssue() {
        for (o2, he) in [("21", "0"), ("18", "45"), ("1", "99"), ("100", "0"), ("55", "45")] {
            #expect(GasBlendInput.issue(o2Text: o2, heText: he) == nil, "\(o2)/\(he)")
        }
    }

    @Test func oxygenOutOfRangeIsReportedFirst() {
        for o2 in ["0", "101", "", "18.5"] {
            #expect(GasBlendInput.issue(o2Text: o2, heText: "0") == .oxygenRange, "\(o2)")
        }
        // O₂ is checked before He.
        #expect(GasBlendInput.issue(o2Text: "0", heText: "100") == .oxygenRange)
    }

    @Test func heliumOutOfRange() {
        for he in ["100", "-1", "", "45.5"] {
            #expect(GasBlendInput.issue(o2Text: "1", heText: he) == .heliumRange, "\(he)")
        }
    }

    @Test func totalAboveOneHundred() {
        #expect(GasBlendInput.issue(o2Text: "80", heText: "45") == .total)
        #expect(GasBlendInput.issue(o2Text: "50", heText: "51") == .total)
        #expect(GasBlendInput.issue(o2Text: "55", heText: "45") == nil)
    }

    // MARK: Steppers

    @Test func stepperCountsFromTheTypedValueWhenItIsInRange() {
        #expect(GasBlendInput.stepperValue(text: "80", working: 55, range: GasBlendInput.oxygenRange) == 80)
        #expect(GasBlendInput.stepperValue(text: " 32 ", working: 21, range: GasBlendInput.oxygenRange) == 32)
    }

    @Test func stepperCountsFromTheLastValidValueWhenTheFieldIsOutOfRange() {
        for text in ["", "abc", "0", "101", "18.5"] {
            #expect(GasBlendInput.stepperValue(text: text, working: 21, range: GasBlendInput.oxygenRange) == 21, "\(text)")
        }
        #expect(GasBlendInput.stepperValue(text: "100", working: 45, range: GasBlendInput.heliumRange) == 45)
    }

    @Test func stepperRangeFollowsTheOtherGas() {
        // 18/45: O₂ up to 55, He up to 82.
        #expect(GasBlendInput.stepperRange(value: 18, otherValue: 45, minimum: 1) == 1...55)
        #expect(GasBlendInput.stepperRange(value: 45, otherValue: 18, minimum: 0) == 0...82)
        #expect(GasBlendInput.stepperRange(value: 100, otherValue: 0, minimum: 1) == 1...100)
        #expect(GasBlendInput.stepperRange(value: 0, otherValue: 100, minimum: 0) == 0...0)
    }

    @Test func stepperRangeStillStepsDownFromAMixOverOneHundred() {
        // O₂ typed 80 while He is 45: "−" gives 79 and "+" stays disabled at 80.
        let range = GasBlendInput.stepperRange(value: 80, otherValue: 45, minimum: 1)
        #expect(range == 1...80)
        #expect(range.contains(79))
        #expect(!range.contains(81))
    }

    @Test func stepperRangeIsNeverEmptyAndHoldsItsValue() {
        // Every value a stepper can be given: within the gas's own range.
        for o2 in GasBlendInput.oxygenRange {
            for he in GasBlendInput.heliumRange {
                let o2Range = GasBlendInput.stepperRange(value: o2, otherValue: he, minimum: 1)
                let heRange = GasBlendInput.stepperRange(value: he, otherValue: o2, minimum: 0)
                #expect(o2Range.contains(o2) && o2Range.lowerBound == 1)
                #expect(heRange.contains(he) && heRange.lowerBound == 0)
            }
        }
    }

    // MARK: Saved fraction

    @Test func unchangedPercentageKeepsAFractionalImportedMix() {
        // A UDDF file can carry 0.325, shown as 33 %.
        let stored = 0.325
        let shown = Int((stored * 100).rounded())
        #expect(shown == 33)
        #expect(GasBlendInput.savedFraction(working: shown, original: shown, stored: stored) == 0.325)
        #expect(GasBlendInput.savedFraction(working: 32, original: shown, stored: stored) == 0.32)
    }

    @Test func unchangedPercentageKeepsTheComputersValueBitForBit() {
        // McLean Extreme reports 0.01 × percent, a double one bit away from percent / 100.
        let stored = 0.01 * 35
        #expect(stored != 0.35)
        #expect(GasBlendInput.savedFraction(working: 35, original: 35, stored: stored) == stored)
    }

    @Test func retypingTheShownNumberKeepsTheStoredFraction() {
        let stored = 0.325
        let retyped = GasBlendInput.parsedPercent("33")
        #expect(retyped == 33)
        #expect(GasBlendInput.savedFraction(working: retyped ?? 0, original: 33, stored: stored) == 0.325)
    }

    // MARK: Standard mixes

    @Test func standardMixesAreValidAndDistinct() {
        for mix in StandardGasMix.standard {
            #expect(GasBlendInput.issue(o2Text: GasBlendInput.percentText(mix.o2),
                                        heText: GasBlendInput.percentText(mix.he)) == nil, "\(mix)")
        }
        #expect(Set(StandardGasMix.standard).count == StandardGasMix.standard.count)
    }

    @Test func pickerChoicesAddOnlyANonStandardCurrentMix() {
        #expect(StandardGasMix.pickerChoices(current: StandardGasMix(o2: 32, he: 0)) == StandardGasMix.standard)
        #expect(StandardGasMix.pickerChoices(current: nil) == StandardGasMix.standard)
        let custom = StandardGasMix(o2: 19, he: 33)
        #expect(StandardGasMix.pickerChoices(current: custom) == [custom] + StandardGasMix.standard)
    }

    /// The FR's list, by gas family (language-independent): Air, three Nitrox, Oxygen, four Trimix.
    @Test func standardMixesAreTheRequestedFamilies() {
        let families = StandardGasMix.standard.map {
            TankData(o2: Double($0.o2) / 100, he: Double($0.he) / 100).gasName
        }
        #expect(families == ["Air", "Nitrox", "Nitrox", "Nitrox", "Oxygen", "Trimix", "Trimix", "Trimix", "Trimix"])
    }

    @Test func selectionIsTheFieldsMixOnlyWhileItIsValid() {
        #expect(StandardGasMix.selection(o2Text: "21", heText: "35") == StandardGasMix(o2: 21, he: 35))
        #expect(StandardGasMix.selection(o2Text: " 32 ", heText: "0") == StandardGasMix(o2: 32, he: 0))
        for (o2, he) in [("abc", "0"), ("", "0"), ("32", ""), ("18.5", "0"), ("0", "0"), ("60", "50"), ("21", "100")] {
            #expect(StandardGasMix.selection(o2Text: o2, heText: he) == nil, "\(o2)/\(he)")
        }
    }

    /// Choosing a mix writes text that reads back as that mix in every region, and a percentage
    /// equal to the shown one keeps the stored fraction on save.
    @Test func choosingAMixRoundTripsAndKeepsAnUnchangedFraction() {
        for identifier in ["en_CA", "fr_CA", "de_DE"] {
            let locale = Locale(identifier: identifier)
            for mix in StandardGasMix.standard {
                let selection = StandardGasMix.selection(o2Text: GasBlendInput.percentText(mix.o2, locale: locale),
                                                         heText: GasBlendInput.percentText(mix.he, locale: locale))
                #expect(selection == mix, "\(identifier) \(mix)")
            }
        }
        let stored = 0.319
        #expect(GasBlendInput.savedFraction(working: 32, original: 32, stored: stored) == stored)
    }
}
