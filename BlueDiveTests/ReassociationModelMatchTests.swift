import Foundation
import DiveComputerKit
import Testing
@testable import BlueDive

/// A known device found under a new Bluetooth identifier is matched by its stored name or by
/// the model its advertised name resolves to (`BluetoothScannerView.reassociationMatches`,
/// `reassociationModelMatches`). A Halcyon Symbios may match any stored Symbios model, since its
/// name resolved to the HUD before `BLENameResolver.halcyonModel` (`DECISIONS.md` L19), but
/// only when no record matches exactly; other families need the same model. All values are
/// made up.
@MainActor
struct ReassociationModelMatchTests {

    private func model(_ name: String) throws -> ComputerModel {
        try #require(DeviceCatalog.model(named: name))
    }

    private func record(_ serial: String, _ name: String, _ family: DeviceFamily, _ model: UInt32) -> DeviceFingerprint {
        DeviceFingerprint(serial: serial, computerName: name, fingerprintData: Data([1, 2, 3, 4]),
                          family: family, model: model)
    }

    // MARK: - Model match

    @Test func symbiosMatchesEitherStoredModelWhenAllowed() throws {
        let handset = try model("Halcyon Symbios Handset")
        #expect(BluetoothScannerView.reassociationModelMatches(handset, matchesFamily: .halcyonSymbios, modelID: 1, anySymbiosModel: true))
        #expect(BluetoothScannerView.reassociationModelMatches(handset, matchesFamily: .halcyonSymbios, modelID: 7, anySymbiosModel: true))
        #expect(!BluetoothScannerView.reassociationModelMatches(handset, matchesFamily: .halcyonSymbios, modelID: 1, anySymbiosModel: false))
        #expect(BluetoothScannerView.reassociationModelMatches(handset, matchesFamily: .halcyonSymbios, modelID: 7, anySymbiosModel: false))
    }

    @Test func otherFamiliesNeedTheSameModel() throws {
        let perdix = try model("Shearwater Perdix")
        #expect(BluetoothScannerView.reassociationModelMatches(perdix, matchesFamily: perdix.family, modelID: perdix.modelID, anySymbiosModel: true))
        #expect(!BluetoothScannerView.reassociationModelMatches(perdix, matchesFamily: perdix.family, modelID: perdix.modelID + 1, anySymbiosModel: true))
    }

    @Test func anotherFamilyNeverMatches() throws {
        let handset = try model("Halcyon Symbios Handset")
        #expect(!BluetoothScannerView.reassociationModelMatches(handset, matchesFamily: .shearwaterPetrel, modelID: 7, anySymbiosModel: true))
    }

    // MARK: - Records offered

    /// A diver with both Symbios models gets only the record of the model the name gives.
    @Test func exactSymbiosRecordWins() throws {
        let hud = record("0000aaaa", "Halcyon Symbios HUD", .halcyonSymbios, 1)
        let handset = record("0000bbbb", "Halcyon Symbios Handset", .halcyonSymbios, 7)
        let handsetModel = try model("Halcyon Symbios Handset")
        let matches = BluetoothScannerView.reassociationMatches(in: [hud, handset], displayName: handsetModel.name, model: handsetModel)
        #expect(matches.map(\.record.serial) == ["0000bbbb"])
        #expect(matches.first?.byName == true)
    }

    /// A Handset recorded as HUD (and named so) is still offered when nothing matches exactly.
    @Test func otherSymbiosRecordWhenNoneMatchesExactly() throws {
        let handsetAsHUD = record("0000bbbb", "Halcyon Symbios HUD", .halcyonSymbios, 1)
        let other = record("0000cccc", "Shearwater Perdix", .shearwaterPetrel, 5)
        let handsetModel = try model("Halcyon Symbios Handset")
        let matches = BluetoothScannerView.reassociationMatches(in: [handsetAsHUD, other], displayName: handsetModel.name, model: handsetModel)
        #expect(matches.map(\.record.serial) == ["0000bbbb"])
        #expect(matches.first?.byName == false)
    }

    /// Other families: a record of another model is never offered.
    @Test func otherFamilyNeedsTheSameModel() throws {
        let perdix = try model("Shearwater Perdix")
        let teric = record("0000dddd", "Shearwater Teric", .shearwaterPetrel, perdix.modelID + 1)
        #expect(BluetoothScannerView.reassociationMatches(in: [teric], displayName: perdix.name, model: perdix).isEmpty)
    }
}
