import Foundation

// MARK: - Matching a Tank Template to a Tank

/// The rule that matches a tank template to a dive's tank by its gas mix, shared by Edit Gas →
/// Apply Tank Templates (the templates already chosen) and the Bluetooth import (the templates
/// set to Match on Bluetooth import), so both pick the same template.
///
/// A template matches when its mix is within the suggestion tolerances (percentage points,
/// Settings → Dive Profile; 0 is an exact match) of the tank's mix, and it contradicts none of
/// the tank's other values: size and working pressure (in the dive's units, compared as Edit Gas
/// shows them), material and format. An empty value, on either side, contradicts nothing, so a
/// match only fills what the tank lacks. Only a template that is the single match is used
/// (owner decision 2026-12-17): two templates with the same mix fill nothing.
enum TankTemplateMatch {

    /// A template's values in a dive's units. Built only for a template with a gas mix Edit Gas
    /// can show (`TankTemplate.matchCandidate`): a template without one never matches.
    struct Candidate: Equatable {
        let mix: StandardGasMix
        let volume: Double?
        let workingPressure: Double?
        let material: String?
        let format: String?
    }

    /// A tank's values, in the dive's units, its mix as whole percentages.
    struct TankValues {
        let o2: Int
        let he: Int
        let volume: Double?
        let workingPressure: Double?
        let material: String
        let format: String
    }

    /// The index of the one candidate that matches the tank; nil when none or several do.
    static func uniqueMatch(for tank: TankValues, among candidates: [Candidate],
                            oxygenTolerance: Int, heliumTolerance: Int) -> Int? {
        let matches = matchingIndices(for: tank, among: candidates,
                                      oxygenTolerance: oxygenTolerance, heliumTolerance: heliumTolerance)
        return matches.count == 1 ? matches[0] : nil
    }

    /// Every candidate that matches the tank.
    static func matchingIndices(for tank: TankValues, among candidates: [Candidate],
                                oxygenTolerance: Int, heliumTolerance: Int) -> [Int] {
        candidates.indices.filter { index in
            let candidate = candidates[index]
            return abs(candidate.mix.o2 - tank.o2) <= oxygenTolerance
                && abs(candidate.mix.he - tank.he) <= heliumTolerance
                && compatible(tank.format, candidate.format)
                && compatible(tank.material, candidate.material)
                && compatible(tank.volume, candidate.volume)
                && compatible(tank.workingPressure, candidate.workingPressure)
        }
    }

    // MARK: Comparing Values

    static func isBlank(_ text: String?) -> Bool {
        (text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Material or format text equal ignoring case and surrounding spaces.
    static func sameText(_ tankValue: String, _ templateValue: String) -> Bool {
        tankValue.trimmingCharacters(in: .whitespaces)
            .caseInsensitiveCompare(templateValue.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// Equal as Edit Gas's fields show them (`TankDraft.formatDouble`), so a difference hidden
    /// past its decimals does not count.
    static func sameValue(_ tankValue: Double?, _ templateValue: Double) -> Bool {
        guard let tankValue else { return false }
        return TankDraft.formatDouble(tankValue) == TankDraft.formatDouble(templateValue)
    }

    /// An empty value on either side contradicts nothing.
    private static func compatible(_ tankValue: String, _ templateValue: String?) -> Bool {
        guard let templateValue, !isBlank(templateValue), !isBlank(tankValue) else { return true }
        return sameText(tankValue, templateValue)
    }

    /// Nil on either side contradicts nothing.
    private static func compatible(_ tankValue: Double?, _ templateValue: Double?) -> Bool {
        guard let tankValue, let templateValue else { return true }
        return sameValue(tankValue, templateValue)
    }

    // MARK: Bluetooth Import

    /// A downloaded tank with the values it lacks taken from the one matching template (the
    /// templates set to Match on Bluetooth import): only an empty size, working pressure,
    /// material or format is filled. The computer's gas mix and every value it reported are kept
    /// (the match contradicts none of them). Nil when no single template matches or nothing is
    /// missing. `candidates` are in the dive's units (litres and bar for a download).
    static func filling(_ tank: TankData, among candidates: [Candidate],
                        oxygenTolerance: Int, heliumTolerance: Int) -> TankData? {
        guard let index = uniqueMatch(for: values(of: tank), among: candidates,
                                      oxygenTolerance: oxygenTolerance, heliumTolerance: heliumTolerance)
        else { return nil }
        let template = candidates[index]
        let volume = tank.volume ?? template.volume
        let workingPressure = tank.workingPressure ?? template.workingPressure
        let material = isBlank(tank.tankMaterial) && !isBlank(template.material) ? template.material : tank.tankMaterial
        let format = isBlank(tank.tankType) && !isBlank(template.format) ? template.format : tank.tankType
        guard volume != tank.volume || workingPressure != tank.workingPressure
                || material != tank.tankMaterial || format != tank.tankType else { return nil }
        return TankData(id: tank.id, o2: tank.o2, he: tank.he, volume: volume,
                        startPressure: tank.startPressure, endPressure: tank.endPressure,
                        workingPressure: workingPressure, tankMaterial: material, tankType: format,
                        usageStartTime: tank.usageStartTime, usageEndTime: tank.usageEndTime)
    }
}

extension TankTemplateMatch {
    /// A downloaded tank's values for matching.
    static func values(of tank: TankData) -> TankValues {
        TankValues(o2: tank.o2Percentage, he: tank.hePercentage,
                   volume: tank.volume, workingPressure: tank.workingPressure,
                   material: tank.tankMaterial ?? "", format: tank.tankType ?? "")
    }

    /// The templates a Bluetooth download's new dives can be filled from, in a download's units
    /// (litres, bar): Match on Bluetooth import on, a gas mix, and for every diver or for the
    /// batch's diver (`TankTemplate.applies(toDiver:)`; a diver's own template never fills a
    /// dive without a diver).
    static func importCandidates(from templates: [TankTemplate], diverName: String?) -> [Candidate] {
        templates
            .filter { $0.matchOnBluetoothImport && $0.applies(toDiver: diverName) }
            .compactMap { $0.matchCandidate(volumeUnit: .liters, pressureUnit: .bar) }
    }

    /// How many candidates match a downloaded tank (the import logs a tie, which fills nothing).
    static func matchCount(for tank: TankData, among candidates: [Candidate],
                           oxygenTolerance: Int, heliumTolerance: Int) -> Int {
        matchingIndices(for: values(of: tank), among: candidates,
                        oxygenTolerance: oxygenTolerance, heliumTolerance: heliumTolerance).count
    }
}

extension TankTemplate {
    /// The template's values in a dive's units for matching; nil without a gas mix Edit Gas can
    /// show. A size or working pressure that cannot be used (not above 0, or a size in another
    /// unit without a working pressure to convert it) is left out: it contradicts nothing.
    func matchCandidate(volumeUnit: VolumeUnit, pressureUnit: PressureUnit) -> TankTemplateMatch.Candidate? {
        guard let mix = gasMixPercentages else { return nil }
        return TankTemplateMatch.Candidate(
            mix: mix,
            volume: TankDraft.templateVolume(self, in: volumeUnit),
            workingPressure: TankDraft.usableWorkingPressure(of: self).map {
                pressureUnit.convert($0, from: storedPressureUnit)
            },
            material: material,
            format: format)
    }
}
