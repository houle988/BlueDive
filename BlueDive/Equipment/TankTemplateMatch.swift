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
    /// `diveKind` is the kind of dive the computer reports (`candidates(for:among:diveKind:)`).
    static func filling(_ tank: TankData, among candidates: [Candidate],
                        oxygenTolerance: Int, heliumTolerance: Int,
                        diveKind: DiveKind? = nil) -> TankData? {
        let candidates = Self.candidates(for: tank, among: candidates, diveKind: diveKind)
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
                           oxygenTolerance: Int, heliumTolerance: Int,
                           diveKind: DiveKind? = nil) -> Int {
        matchingIndices(for: values(of: tank),
                        among: Self.candidates(for: tank, among: candidates, diveKind: diveKind),
                        oxygenTolerance: oxygenTolerance, heliumTolerance: heliumTolerance).count
    }
}

// MARK: - Rebreather and Open-Circuit Formats

extension TankTemplateMatch {
    /// The kind of dive the dive computer reports (its dive mode), which decides the formats a
    /// template may give a downloaded tank that has none.
    enum DiveKind: Equatable {
        /// Open circuit.
        case openCircuit
        /// Closed or semi-closed circuit rebreather whose computer flagged none of its tanks
        /// as the rebreather's oxygen or diluent: an unflagged tank may be either.
        case rebreather
        /// Closed or semi-closed circuit rebreather whose computer flagged its oxygen or
        /// diluent cylinders: the unflagged tanks are its open-circuit gases, the bailouts.
        case rebreatherWithFlaggedCylinders
    }

    /// The formats of a rebreather's cylinders (stored values): its bailout, diluent, oxygen
    /// and other rebreather cylinders.
    static let rebreatherFormats = ["Bailout", "Diluent", "O2", "Rebreather"]
    /// The rebreather formats of the loop's own cylinders (not the bailout). Diluent and O2
    /// leave a tank out of RMV/SAC (`TankData.isExcludedFromRMV`).
    static let loopFormats = ["Diluent", "O2", "Rebreather"]
    /// The formats of open-circuit breathing cylinders (stored values). Drysuit, Other and any
    /// other text belong to neither kind and fit every dive.
    static let openCircuitFormats = ["Single tank", "Twinset", "Sidemount", "Pony", "Stage"]

    /// Whether a template's format can label an unflagged tank of this kind of dive: a
    /// rebreather format only on a rebreather dive (only Bailout when the computer flagged the
    /// loop's cylinders, so a breathed bailout never becomes a diluent or oxygen cylinder and
    /// leaves RMV/SAC), an open-circuit format only on an open-circuit dive; no format, a
    /// format of neither kind, or an unknown kind of dive fit.
    static func format(_ format: String?, fits diveKind: DiveKind?) -> Bool {
        guard let diveKind, let format, !isBlank(format) else { return true }
        let isFormat: ([String]) -> Bool = { list in list.contains { sameText(format, $0) } }
        switch diveKind {
        case .rebreather:  return !isFormat(openCircuitFormats)
        case .rebreatherWithFlaggedCylinders: return !isFormat(openCircuitFormats) && !isFormat(loopFormats)
        case .openCircuit: return !isFormat(rebreatherFormats)
        }
    }

    /// The candidates that can match a downloaded tank. A tank without a format (one the
    /// computer did not flag as a rebreather's diluent or oxygen) takes only the templates
    /// whose format fits the kind of dive: on a rebreather dive an unflagged oxygen or diluent
    /// cylinder is never labelled Stage or Single tank (nor given that template's size), a
    /// bailout on a dive whose computer flagged the loop's cylinders is never labelled Diluent
    /// or O₂ (CCR), and on an open-circuit dive a deco bottle is never labelled O₂ (CCR). A tank with a format
    /// is matched as before: a template with another format contradicts it.
    static func candidates(for tank: TankData, among candidates: [Candidate],
                           diveKind: DiveKind?) -> [Candidate] {
        guard diveKind != nil, isBlank(tank.tankType) else { return candidates }
        return candidates.filter { format($0.format, fits: diveKind) }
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
