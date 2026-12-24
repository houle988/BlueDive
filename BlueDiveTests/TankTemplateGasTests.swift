import Foundation
import Testing
@testable import BlueDive

/// A tank template's optional gas mix: its limits (those of Edit Gas), what the template editors
/// save, and the Gear XML export / import round trip. All values are made up.
@MainActor
struct TankTemplateGasTests {

    // MARK: Limits

    @Test func aMixWithinEditGasLimitsIsKept() {
        #expect(TankTemplate.validatedGasMix(o2: 0.32, he: 0)! == (0.32, 0))
        #expect(TankTemplate.validatedGasMix(o2: 0.21, he: 0.35)! == (0.21, 0.35))
        #expect(TankTemplate.validatedGasMix(o2: 1, he: 0)! == (1, 0))
        #expect(TankTemplate.validatedGasMix(o2: 0.01, he: 0.99)! == (0.01, 0.99))
        // O₂ without He reads as He 0.
        #expect(TankTemplate.validatedGasMix(o2: 0.5, he: nil)! == (0.5, 0))
    }

    @Test func aMixOutsideTheLimitsIsDroppedNotAdjusted() {
        #expect(TankTemplate.validatedGasMix(o2: nil, he: nil) == nil)
        #expect(TankTemplate.validatedGasMix(o2: nil, he: 0.35) == nil)
        #expect(TankTemplate.validatedGasMix(o2: 0, he: 0) == nil)
        #expect(TankTemplate.validatedGasMix(o2: 1.2, he: 0) == nil)
        #expect(TankTemplate.validatedGasMix(o2: 0.5, he: 0.6) == nil)
        #expect(TankTemplate.validatedGasMix(o2: 0.21, he: -0.1) == nil)
        #expect(TankTemplate.validatedGasMix(o2: .nan, he: 0) == nil)
        #expect(TankTemplate.validatedGasMix(o2: 0.21, he: .infinity) == nil)
    }

    /// Valid as fractions, but shown as 34 % + 67 % (each rounded up), which no editor could
    /// save: kept and carried by Gear XML unchanged, but never shown as a name or copied.
    @Test func aMixWhosePercentagesBreakTheLimitsIsKeptButNotCopied() throws {
        let odd = try #require(TankTemplate.validatedGasMix(o2: 0.335, he: 0.665))
        #expect(odd == (0.335, 0.665))
        #expect(TankTemplate.shownPercentages(of: odd) == nil)
        #expect(TankTemplate.shownPercentages(of: (0.004, 0)) == nil)      // O₂ shown as 0 %
        #expect(TankTemplate.shownPercentages(of: (0.004, 0.996)) == nil)  // He shown as 100 %
        // Valid percentages: shown and copied.
        #expect(TankTemplate.shownPercentages(of: (0.006, 0.994)) == StandardGasMix(o2: 1, he: 99))
        #expect(TankTemplate.shownPercentages(of: (0.325, 0.5)) == StandardGasMix(o2: 33, he: 50))

        let template = TankTemplate(name: "Odd mix", workingPressure: 232, o2: 0.335, he: 0.665)
        #expect(template.o2 == 0.335)
        #expect(template.he == 0.665)
        #expect(template.gasMixPercentages == nil)
        let parsed = try #require(try roundTrip([template]).first)
        #expect(parsed.o2 == 0.335)
        #expect(parsed.he == 0.665)
    }

    @Test func aTemplateWithoutAMixHasNone() {
        let template = TankTemplate(name: "AL80", workingPressure: 207)
        #expect(template.o2 == nil)
        #expect(template.he == nil)
        #expect(template.gasMixPercentages == nil)
    }

    @Test func setGasMixStoresOrRemovesBothValues() {
        let template = TankTemplate(name: "D12", workingPressure: 232, o2: 0.32, he: 0)
        #expect(template.gasMixPercentages == StandardGasMix(o2: 32, he: 0))

        template.setGasMix(o2: 0.18, he: 0.45)
        #expect(template.o2 == 0.18)
        #expect(template.he == 0.45)

        template.setGasMix(o2: nil, he: nil)
        #expect(template.o2 == nil)
        #expect(template.he == nil)

        // An invalid mix removes it rather than storing half of it.
        template.setGasMix(o2: 0.21, he: 0.35)
        template.setGasMix(o2: 0.9, he: 0.5)
        #expect(template.o2 == nil)
        #expect(template.he == nil)
    }

    // MARK: Editor save rules

    @Test func theEditorSavesNoMixWhileTheSwitchIsOff() {
        #expect(TankTemplateGasCard.savedMix(includesGas: false, o2Text: "32", heText: "0") == nil)
        #expect(TankTemplateGasCard.issue(includesGas: false, o2Text: "abc", heText: "") == nil)
    }

    @Test func theEditorSavesTheTypedMix() {
        let mix = TankTemplateGasCard.savedMix(includesGas: true, o2Text: " 21 ", heText: "35")
        #expect(mix! == (0.21, 0.35))
    }

    @Test func anInvalidTypedMixBlocksSave() {
        #expect(TankTemplateGasCard.issue(includesGas: true, o2Text: "0", heText: "0") == .oxygenRange)
        #expect(TankTemplateGasCard.issue(includesGas: true, o2Text: "21", heText: "") == .heliumRange)
        #expect(TankTemplateGasCard.issue(includesGas: true, o2Text: "50", heText: "60") == .total)
        #expect(TankTemplateGasCard.savedMix(includesGas: true, o2Text: "50", heText: "60") == nil)
    }

    /// An imported 0.325 shown as 33 % is saved unchanged while the field is untouched.
    @Test func anUntouchedPercentageKeepsTheStoredFraction() {
        let original = (o2: 0.325, he: 0.0)
        let kept = TankTemplateGasCard.savedMix(includesGas: true, o2Text: "33", heText: "0", original: original)
        #expect(kept! == (0.325, 0))

        let edited = TankTemplateGasCard.savedMix(includesGas: true, o2Text: "36", heText: "0", original: original)
        #expect(edited! == (0.36, 0))
    }

    // MARK: Gear XML

    private func roundTrip(_ templates: [TankTemplate]) throws -> [GearXMLParser.ParsedTankTemplate] {
        let xml = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: templates)
        let result = try #require(GearXMLParser().parse(data: Data(xml.utf8)))
        return result.tankTemplates
    }

    @Test func gearXMLCarriesTheMixLosslessly() throws {
        let template = TankTemplate(name: "Trimix stage", workingPressure: 232, o2: 0.185, he: 0.45)
        let parsed = try #require(try roundTrip([template]).first)
        #expect(parsed.o2 == 0.185)
        #expect(parsed.he == 0.45)
    }

    @Test func gearXMLWritesNoMixForATemplateWithoutOne() throws {
        let template = TankTemplate(name: "AL80", workingPressure: 207)
        let xml = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: [template])
        #expect(!xml.contains("<o2>"))
        #expect(!xml.contains("<he>"))
        let parsed = try #require(try roundTrip([template]).first)
        #expect(parsed.o2 == nil)
        #expect(parsed.he == nil)
    }

    /// A typed He reaching 100 % with an untouched O₂ kept slightly above its shown percentage
    /// saves O₂ as shown, never a lower He than typed.
    @Test func aTypedHeliumIsNeverSavedLowerThanTyped() {
        let saved = TankTemplateGasCard.savedMix(includesGas: true, o2Text: "35", heText: "65",
                                                 original: (o2: 0.354, he: 0))
        #expect(saved! == (0.35, 0.65))
    }

    /// A missing <he> reads as He 0; an <he> that cannot be read drops the mix.
    @Test func anUnreadableHeliumInAFileDropsTheMix() throws {
        let template = TankTemplate(name: "Trimix", workingPressure: 232)
        let base = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: [template])

        let unreadable = base.replacingOccurrences(of: "</tankTemplate>", with: "<o2>0.10</o2><he>0,70</he></tankTemplate>")
        let dropped = try #require(GearXMLParser().parse(data: Data(unreadable.utf8))?.tankTemplates.first)
        #expect(dropped.o2 == nil)
        #expect(dropped.he == nil)

        let missing = base.replacingOccurrences(of: "</tankTemplate>", with: "<o2>0.32</o2></tankTemplate>")
        let nitrox = try #require(GearXMLParser().parse(data: Data(missing.utf8))?.tankTemplates.first)
        #expect(nitrox.o2 == 0.32)
        #expect(nitrox.he == 0)
    }

    @Test func gearXMLCarriesTheBluetoothMatchAndTheDiver() throws {
        let template = TankTemplate(name: "AL80 EAN32", workingPressure: 207, o2: 0.32,
                                    matchOnBluetoothImport: true, diverName: "Alex Diver")
        let parsed = try #require(try roundTrip([template]).first)
        #expect(parsed.matchOnBluetoothImport)
        #expect(parsed.diverName == "Alex Diver")

        // Written only when set; a file without them gives off and every diver.
        let plain = TankTemplate(name: "AL80", workingPressure: 207)
        let xml = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: [plain])
        #expect(!xml.contains("matchOnBluetoothImport"))
        #expect(!xml.contains("diverName"))
        let older = try #require(try roundTrip([plain]).first)
        #expect(!older.matchOnBluetoothImport)
        #expect(older.diverName == nil)
    }

    /// As the editors save it: a template whose mix a file does not give (missing or invalid),
    /// or gives with percentages Edit Gas cannot show, never keeps Match on Bluetooth import on.
    @Test func aFileTemplateWithoutAMixDoesNotMatchOnBluetoothImport() throws {
        let template = TankTemplate(name: "AL80", workingPressure: 207)
        let base = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: [template])
        let flag = "<matchOnBluetoothImport>true</matchOnBluetoothImport>"
        for extra in [flag, flag + "<o2>0.9</o2><he>0.5</he>"] {
            let xml = base.replacingOccurrences(of: "</tankTemplate>", with: extra + "</tankTemplate>")
            let parsed = try #require(GearXMLParser().parse(data: Data(xml.utf8))?.tankTemplates.first)
            #expect(parsed.o2 == nil)
            #expect(!parsed.matchOnBluetoothImport)
        }
        // A valid mix the editors cannot show (33.5 % + 66.5 % shows as 34 % + 67 %) is kept,
        // but can never match.
        let unshown = base.replacingOccurrences(of: "</tankTemplate>", with: flag + "<o2>0.335</o2><he>0.665</he></tankTemplate>")
        let kept335 = try #require(GearXMLParser().parse(data: Data(unshown.utf8))?.tankTemplates.first)
        #expect(kept335.o2 == 0.335)
        #expect(!kept335.matchOnBluetoothImport)
        let withMix = base.replacingOccurrences(of: "</tankTemplate>", with: flag + "<o2>0.32</o2></tankTemplate>")
        let kept = try #require(GearXMLParser().parse(data: Data(withMix.utf8))?.tankTemplates.first)
        #expect(kept.matchOnBluetoothImport)
    }

    @Test func anInvalidMixInAFileIsDropped() throws {
        let template = TankTemplate(name: "Bad mix", workingPressure: 232)
        var xml = GearXMLExporter.generateXML(for: [], groups: [], tankTemplates: [template])
        xml = xml.replacingOccurrences(of: "</tankTemplate>", with: "<o2>0.9</o2><he>0.5</he></tankTemplate>")
        let parsed = try #require(GearXMLParser().parse(data: Data(xml.utf8))?.tankTemplates.first)
        #expect(parsed.o2 == nil)
        #expect(parsed.he == nil)
    }
}
