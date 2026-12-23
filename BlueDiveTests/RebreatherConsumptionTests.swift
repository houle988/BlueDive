import Foundation
import Testing
@testable import BlueDive

/// Gas Used and Consumption Rate of a rebreather's oxygen and diluent cylinders (Gas tab):
/// the gas each fed the loop, in litres at surface pressure, with no depth correction. All
/// values are made up.
@MainActor
struct RebreatherConsumptionTests {

    /// 60 min at 30 m: a depth correction, were one applied, would divide by 4.
    private func samples() -> [BlueDive.DiveProfilePoint] {
        [BlueDive.DiveProfilePoint(time: 0, depth: 30), BlueDive.DiveProfilePoint(time: 60, depth: 30)]
    }

    @Test func onlyOxygenAndDiluentAreRebreatherSupplies() {
        #expect(TankData(tankType: "O2").isRebreatherSupply)
        #expect(TankData(tankType: "diluent").isRebreatherSupply)
        #expect(TankData(tankType: "CCR").isRebreatherSupply)
        #expect(!TankData(tankType: "Bailout").isRebreatherSupply)
        #expect(!TankData(tankType: "Drysuit").isRebreatherSupply)
        #expect(!TankData(tankType: "Rebreather").isRebreatherSupply)
        #expect(!TankData().isRebreatherSupply)
    }

    @Test func oxygenUsedIsAtSurfacePressureOverTheDive() {
        // 3 L, 200 → 140 bar: 180 L over 60 min = 3 L/min, whatever the depth.
        let dive = Dive(duration: 60, profileSamples: samples())
        dive.tanks = [TankData(o2: 1.0, volume: 3, startPressure: 200, endPressure: 140, tankType: "O2")]
        #expect(abs(dive.rebreatherGasUsedLiters(forTankAt: 0) - 180) < 0.001)
        #expect(abs(dive.rebreatherConsumptionRate(forTankAt: 0) - 3) < 0.001)
        // Still no RMV for it.
        #expect(dive.calculatedRMV(forTankAt: 0) == 0)
    }

    @Test func diluentUsedIsAtSurfacePressure() {
        // 5.7 L, 200 → 180 bar: 114 L over 60 min = 1.9 L/min.
        let dive = Dive(duration: 60, profileSamples: samples())
        dive.tanks = [TankData(o2: 0.21, volume: 5.7, startPressure: 200, endPressure: 180, tankType: "Diluent")]
        #expect(abs(dive.rebreatherGasUsedLiters(forTankAt: 0) - 114) < 0.001)
        #expect(abs(dive.rebreatherConsumptionRate(forTankAt: 0) - 1.9) < 0.001)
    }

    @Test func theUsageWindowIsUsedWhenRecorded() {
        // 120 L over a 40-minute window: 3 L/min.
        let dive = Dive(duration: 60, profileSamples: samples())
        dive.tanks = [TankData(o2: 1.0, volume: 3, startPressure: 200, endPressure: 160, tankType: "O2",
                               usageStartTime: 10 * 60, usageEndTime: 50 * 60)]
        #expect(abs(dive.rebreatherConsumptionRate(forTankAt: 0) - 3) < 0.001)
        // No end recorded: the window ends with the profile (50 min).
        dive.tanks = [TankData(o2: 1.0, volume: 3, startPressure: 200, endPressure: 150, tankType: "O2",
                               usageStartTime: 10 * 60)]
        #expect(abs(dive.rebreatherConsumptionRate(forTankAt: 0) - 3) < 0.001)
    }

    @Test func aManualDiveUsesItsDuration() {
        let dive = Dive(duration: 60)
        dive.tanks = [TankData(o2: 1.0, volume: 3, startPressure: 200, endPressure: 140, tankType: "O2")]
        #expect(abs(dive.rebreatherConsumptionRate(forTankAt: 0) - 3) < 0.001)
    }

    @Test func imperialTanksUseTheirWaterVolume() {
        // A 13 cu ft cylinder rated 3000 psi, 3000 → 2000 psi.
        let dive = Dive(duration: 60, importPressureUnit: "psi", importVolumeUnit: "cubic feet",
                        profileSamples: samples())
        dive.tanks = [TankData(o2: 1.0, volume: 13, startPressure: 3000, endPressure: 2000,
                               workingPressure: 3000, tankType: "O2")]
        let expected = PressureUnit.bar.convert(1000, from: .psi)
            * dive.waterVolumeLiters(rawVolume: 13, workingPressureRaw: 3000)
        #expect(abs(dive.rebreatherGasUsedLiters(forTankAt: 0) - expected) < 0.001)
    }

    @Test func missingValuesGiveNothing() {
        let dive = Dive(duration: 60, profileSamples: samples())
        dive.tanks = [
            TankData(o2: 1.0, startPressure: 200, endPressure: 140, tankType: "O2"),           // no size
            TankData(o2: 0.21, volume: 3, startPressure: 200, tankType: "Diluent"),            // no end
            TankData(o2: 0.21, volume: 3, startPressure: 140, endPressure: 200, tankType: "Diluent"), // rose
            TankData(o2: 0.32, volume: 11, startPressure: 200, endPressure: 100)               // open circuit
        ]
        for index in 0...4 {
            #expect(dive.rebreatherGasUsedLiters(forTankAt: index) == 0)
            #expect(dive.rebreatherConsumptionRate(forTankAt: index) == 0)
        }
        #expect(dive.formattedRebreatherGasUsed(forTankAt: 0) == "—")
        #expect(dive.formattedRebreatherConsumptionRate(forTankAt: 3) == "—")
    }
}
