import Foundation
import Testing
@testable import BlueDive

/// Oxygen tolerance units (`oxygenToleranceUnits`, `OxygenExposure.otu`), calculated from the
/// profile's ppO₂ on the Deco & O₂ tab and in the PDF: Lambertsen's dose for a constant ppO₂, Baker's
/// integral for a linear change, nothing at or below 0.5 bar, and nil when a sample has no ppO₂.
@MainActor
struct OxygenToleranceUnitsTests {

    @Test func constantPPO2UsesLambertsenDose() throws {
        // 30 min at 1.4 bar: 30 × 1.8^(5/6) ≈ 48.96 OTU.
        let times = (0...30).map(Double.init)
        let otu = try #require(oxygenToleranceUnits(times: times, ppo2: times.map { _ in 1.4 }))
        #expect(abs(otu - 30 * pow(1.8, 5.0 / 6.0)) < 1e-9)
        #expect(abs(otu - 48.96) < 0.01)
    }

    @Test func nothingCountsAtOrBelowHalfABar() {
        #expect(oxygenToleranceUnits(times: [0, 60], ppo2: [0.21, 0.5]) == 0)
        #expect(oxygenToleranceUnits(times: [0, 60, 120], ppo2: [0.5, 0.5, 0.3]) == 0)
    }

    @Test func linearChangeMatchesFineConstantSteps() throws {
        // 0.3 → 1.6 bar over 20 min, then back: compare with a fine midpoint sum.
        // Samples every 5 min along the ramp (linear in between, as the function assumes).
        let times = stride(from: 0.0, through: 40, by: 5).map { $0 }
        let ramp = times.map { $0 <= 20 ? 0.3 + 1.3 * $0 / 20 : 1.6 - 1.3 * ($0 - 20) / 20 }
        let exact = try #require(oxygenToleranceUnits(times: times, ppo2: ramp))
        var approx = 0.0
        let steps = 200_000
        for i in 0..<steps {
            let t = (Double(i) + 0.5) / Double(steps) * 40
            let p = t <= 20 ? 0.3 + 1.3 * t / 20 : 1.6 - 1.3 * (t - 20) / 20
            if p > 0.5 { approx += 40 / Double(steps) * pow((p - 0.5) / 0.5, 5.0 / 6.0) }
        }
        #expect(abs(exact - approx) < 1e-3)
    }

    @Test func longGapIsNotCounted() throws {
        // A merged dive: 20 min at 1.3 bar, a 60-min surface interval, 20 min at 1.3 bar. The gap
        // is at the surface and not counted, so the total is the two dives' exposure only.
        let times = (0...20).map(Double.init) + (80...100).map(Double.init)
        // The gap's two ends (20 and 80 min) are at the surface.
        let atSurface = times.map { $0 == 20 || $0 == 80 }
        let otu = try #require(oxygenToleranceUnits(times: times, ppo2: times.map { _ in 1.3 }, atSurface: atSurface))
        #expect(abs(otu - 40 * pow(1.6, 5.0 / 6.0)) < 1e-9)
        // A gap of exactly the maximum still counts.
        let atMaximum = try #require(oxygenToleranceUnits(times: [0, oxygenExposureMaximumSampleGap], ppo2: [1.3, 1.3]))
        #expect(abs(atMaximum - oxygenExposureMaximumSampleGap * pow(1.6, 5.0 / 6.0)) < 1e-9)
        // A longer gap at depth makes the OTU unknown.
        #expect(oxygenToleranceUnits(times: [0, oxygenExposureMaximumSampleGap + 1], ppo2: [1.3, 1.3]) == nil)
    }

    @Test func invalidInputGivesNil() {
        #expect(oxygenToleranceUnits(times: [0], ppo2: [1.4]) == nil)
        #expect(oxygenToleranceUnits(times: [0, 10], ppo2: [1.4]) == nil)
        #expect(oxygenToleranceUnits(times: [0, 10], ppo2: [1.4, .nan]) == nil)
    }

    @Test func diveWithAnOpenCircuitProfileIsCalculated() throws {
        // Air at 30 m in sea water, surface 1.013 bar: ppO₂ ≈ 0.21 × 4.03 ≈ 0.85 bar.
        let dive = Dive(surfacePressure: 1.013)
        dive.tanks = [TankData(o2: 0.21)]
        dive.profileSamples = (0...20).map { DiveProfilePoint(time: Double($0), depth: 30) }
        let otu = try #require(oxygenExposure(for: dive).otu)
        let p = PPO2Setup(dive: dive).ppo2(o2Fraction: 0.21, rawDepth: 30)
        #expect(abs(otu - 20 * pow((p - 0.5) / 0.5, 5.0 / 6.0)) < 1e-9)
    }

    @Test func sampleWithoutPPO2GivesNil() {
        // A CCR sample (setpoint) with no reported ppO₂ has no ppO₂, so no OTU is shown.
        let dive = Dive()
        dive.tanks = [TankData(o2: 0.21)]
        dive.profileSamples = [DiveProfilePoint(time: 0, depth: 30, ppo2: 1.3),
                               DiveProfilePoint(time: 10, depth: 30, setpoint: 1.3)]
        #expect(oxygenExposure(for: dive).otu == nil)
    }

    @Test func diveWithoutTanksGivesNil() {
        let dive = Dive()
        dive.profileSamples = [DiveProfilePoint(time: 0, depth: 30), DiveProfilePoint(time: 20, depth: 30)]
        #expect(oxygenExposure(for: dive).otu == nil)
    }
}
