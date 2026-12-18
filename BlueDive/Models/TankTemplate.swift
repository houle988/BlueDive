import Foundation
import SwiftData

// MARK: - Tank Template Model

@Model
final class TankTemplate {
    var id: UUID = UUID()
    var name: String = ""
    var volume: Double?            // Tank volume in the unit specified by volumeUnit
    var workingPressure: Double?   // Working pressure in the unit specified by pressureUnit
    var volumeUnit: String = "liters"       // VolumeUnit rawValue ("liters" or "cubic feet")
    var pressureUnit: String = "bar"        // PressureUnit rawValue ("bar", "psi", or "pa")
    var material: String?          // Tank material (Steel, Aluminium, etc.)
    var format: String?            // Tank format/type (Single tank, Twinset, etc.)
    var manufacturer: String?      // Tank manufacturer
    var model: String?             // Tank model
    /// Optional gas mix, as fractions like `TankData` (O₂ 0.32 = 32 %). Nil when the template
    /// has no gas: dive computers usually report every gas they were set up with, so a
    /// template's gas is copied into an existing tank only when the user asks (Edit Gas → Apply
    /// Tank Templates → Use, per tank); a new tank added from it always takes it. Both are set or both are nil (`setGasMix`).
    var o2: Double?
    var he: Double?
    /// The Bluetooth import fills a new dive's tanks from this template when its gas mix matches
    /// (`TankTemplateMatch`). Only a template with a gas mix can match; the editors save it off
    /// without one.
    var matchOnBluetoothImport: Bool = false
    /// The diver this template belongs to; nil (or empty) for every diver. The Bluetooth import
    /// uses it only for that diver's dives, Edit Gas suggests it only on them, and Equipment →
    /// Tank Templates lists it under the diver filter.
    var diverName: String?

    init(
        id: UUID = UUID(),
        name: String,
        volume: Double? = nil,
        workingPressure: Double? = nil,
        volumeUnit: String = "liters",
        pressureUnit: String = "bar",
        material: String? = nil,
        format: String? = nil,
        manufacturer: String? = nil,
        model: String? = nil,
        o2: Double? = nil,
        he: Double? = nil,
        matchOnBluetoothImport: Bool = false,
        diverName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.volume = volume
        self.workingPressure = workingPressure
        self.volumeUnit = volumeUnit
        self.pressureUnit = pressureUnit
        self.material = material
        self.format = format
        self.manufacturer = manufacturer
        self.model = model
        let mix = Self.validatedGasMix(o2: o2, he: he)
        self.o2 = mix?.o2
        self.he = mix?.he
        self.matchOnBluetoothImport = matchOnBluetoothImport
        self.diverName = diverName
    }
}

// MARK: - Diver

extension TankTemplate {
    /// The template's diver, trimmed; nil when it is for every diver.
    var trimmedDiverName: String? {
        let name = (diverName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Whether the template applies to a dive of this diver: a template for every diver applies
    /// to every dive; a diver's own template only to that diver's dives (names compared ignoring
    /// surrounding spaces only, as Equipment's diver filter compares them), never to a dive
    /// without a diver.
    func applies(toDiver diver: String?) -> Bool {
        guard let own = trimmedDiverName else { return true }
        let other = (diver ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !other.isEmpty && own == other
    }
}

// MARK: - Gas Mix

extension TankTemplate {
    /// A stored gas mix: finite fractions, O₂ above 0, He not negative, O₂ + He at most 1;
    /// else nil. O₂ without He reads as He 0; He without O₂ is no mix. This is what the model
    /// keeps and Gear XML carries: a valid mix is never dropped or adjusted, even one whose
    /// whole percentages the editors cannot show (see `gasMixPercentages`).
    nonisolated static func validatedGasMix(o2: Double?, he: Double?) -> (o2: Double, he: Double)? {
        guard let o2, o2.isFinite, o2 > 0, o2 <= 1 else { return nil }
        let he = he ?? 0
        guard he.isFinite, he >= 0, he <= 1, o2 + he <= 1.000_000_1 else { return nil }
        return (o2, he)
    }

    /// A stored mix as the whole percentages the editors show, nil when they break Edit Gas's
    /// limits (O₂ 1–100 %, He 0–99 %, O₂ + He ≤ 100 %; `GasBlendInput`'s limits, written as
    /// literals so this stays nonisolated). E.g. 0.335 + 0.665 shows as 34 % + 67 %: kept, but
    /// never copied into a tank, where Edit Gas could not save it.
    nonisolated static func shownPercentages(of mix: (o2: Double, he: Double)) -> StandardGasMix? {
        // Both fractions are at most 1 (`validatedGasMix`), so the conversions cannot trap.
        let o2Percent = Int((mix.o2 * 100).rounded())
        let hePercent = Int((mix.he * 100).rounded())
        guard (1...100).contains(o2Percent), (0...99).contains(hePercent),
              o2Percent + hePercent <= 100 else { return nil }
        return StandardGasMix(o2: o2Percent, he: hePercent)
    }

    /// Sets the template's gas mix, or removes it (nil, or not a valid mix).
    func setGasMix(o2: Double?, he: Double?) {
        let mix = Self.validatedGasMix(o2: o2, he: he)
        self.o2 = mix?.o2
        self.he = mix?.he
    }

    /// The template's gas mix as whole percentages: what the list shows and Edit Gas copies.
    /// Nil when it has none, or when its percentages break Edit Gas's limits.
    var gasMixPercentages: StandardGasMix? {
        guard let mix = Self.validatedGasMix(o2: o2, he: he) else { return nil }
        return Self.shownPercentages(of: mix)
    }
}

// MARK: - Computed Properties

extension TankTemplate {
    /// The resolved VolumeUnit for this template.
    var storedVolumeUnit: VolumeUnit {
        VolumeUnit(rawValue: volumeUnit) ?? .liters
    }

    /// The resolved PressureUnit for this template.
    var storedPressureUnit: PressureUnit {
        PressureUnit(rawValue: pressureUnit) ?? .bar
    }

    /// Converts tank volume to the target volume unit using the working pressure.
    /// L → cu ft:  cuft = (L × wp_bar) / 28.3168
    /// cu ft → L:  L = (cuft × 28.3168) / wp_bar
    /// Returns the original value when the units match; nil when they differ and the template
    /// has no usable working pressure (finite, above 0) to convert it, so a size is never shown
    /// with a unit it is not in (nor as ∞ or NaN).
    func convertedVolume(to targetUnit: VolumeUnit) -> Double? {
        guard let vol = volume, vol.isFinite else { return nil }
        if storedVolumeUnit == targetUnit { return vol }
        guard let wp = workingPressure, wp.isFinite, wp > 0 else { return nil }

        let wpBar = PressureUnit.bar.convert(wp, from: storedPressureUnit)
        let converted: Double
        if storedVolumeUnit == .liters && targetUnit == .cubicFeet {
            converted = (vol * wpBar) / 28.3168
        } else if storedVolumeUnit == .cubicFeet && targetUnit == .liters {
            converted = (vol * 28.3168) / wpBar
        } else {
            converted = vol
        }
        return converted.isFinite ? converted : nil
    }

    /// A summary string for display in lists, using the user's preferred units.
    /// Volume is converted between L and cu ft using the working pressure formula.
    /// e.g. "80.0 ft³ · 3000 psi · Steel · Single tank" (the gas mix has its own line in the row)
    var summaryDescription: String {
        let prefs = UserPreferences.shared
        var parts: [String] = []
        if let displayVol = convertedVolume(to: prefs.volumeUnit) {
            parts.append(displayVol.localizedString(decimals: 1) + " \(prefs.volumeUnit.symbol)")
        } else if let vol = volume, vol.isFinite {
            // Not convertible (no usable working pressure): shown in its own unit.
            parts.append(vol.localizedString(decimals: 1) + " \(storedVolumeUnit.symbol)")
        }
        if let wp = workingPressure, wp.isFinite, wp > 0 {
            let displayWP = prefs.pressureUnit.convert(wp, from: storedPressureUnit)
            parts.append(displayWP.localizedString(decimals: 0) + " \(prefs.pressureUnit.symbol)")
        }
        if let mat = material, !mat.isEmpty {
            parts.append(localizedTankMaterial(mat))
        }
        if let fmt = format, !fmt.isEmpty {
            parts.append(localizedTankFormat(fmt))
        }
        return parts.isEmpty
            ? NSLocalizedString("tank_template_no_details", bundle: Bundle.forAppLanguage(), comment: "Fallback shown in the tank template list when no properties are set")
            : parts.joined(separator: " · ")
    }

    /// Manufacturer and model combined (e.g. "Aqualung / Calypso")
    var manufacturerAndModel: String? {
        let mfr = manufacturer ?? ""
        let mdl = model ?? ""
        if mfr.isEmpty && mdl.isEmpty { return nil }
        if mfr.isEmpty { return mdl }
        if mdl.isEmpty { return mfr }
        return "\(mfr) / \(mdl)"
    }
}

// MARK: - Localized Display Helpers

/// Returns the localized display name for a stored tank material value.
func localizedTankMaterial(_ material: String) -> String {
    let bundle = Bundle.forAppLanguage()
    switch material {
    case "Steel":            return NSLocalizedString("Steel", bundle: bundle, comment: "Tank material: steel")
    case "Galvanized Steel": return NSLocalizedString("Galvanized Steel", bundle: bundle, comment: "Tank material: galvanized steel")
    case "Aluminium":        return NSLocalizedString("Aluminium", bundle: bundle, comment: "Tank material: aluminium")
    case "Carbon":           return NSLocalizedString("Carbon", bundle: bundle, comment: "Tank material: carbon fibre")
    default:                 return material
    }
}

/// Returns the localized display name for a stored tank format value.
func localizedTankFormat(_ format: String) -> String {
    let bundle = Bundle.forAppLanguage()
    switch format {
    case "Single tank":  return NSLocalizedString("Single tank", bundle: bundle, comment: "Tank format: single cylinder")
    case "Twinset":      return NSLocalizedString("Twinset", bundle: bundle, comment: "Tank format: twinset")
    case "Sidemount":    return NSLocalizedString("Sidemount", bundle: bundle, comment: "Tank format: sidemount")
    case "Pony":         return NSLocalizedString("Pony", bundle: bundle, comment: "Tank format: pony bottle")
    case "Stage":        return NSLocalizedString("Stage", bundle: bundle, value: "Stage", comment: "Tank format: stage bottle (travel, bottom or deco gas) clipped to the diver")
    case "Bailout":      return NSLocalizedString("Bailout", bundle: bundle, value: "Bailout", comment: "Tank format: open-circuit bailout cylinder carried on a rebreather dive")
    case "Drysuit":      return NSLocalizedString("Drysuit", bundle: bundle, value: "Drysuit", comment: "Tank format: drysuit inflation bottle")
    case "Rebreather":   return NSLocalizedString("Rebreather (other)", bundle: bundle, value: "Rebreather (other)", comment: "Tank format: rebreather cylinder other than a CCR diluent or oxygen one (e.g. semi-closed); stored value stays \"Rebreather\"")
    case "Diluent":      return NSLocalizedString("Diluent (CCR)", bundle: bundle, value: "Diluent (CCR)", comment: "Tank format: closed-circuit rebreather diluent cylinder")
    case "O2":           return NSLocalizedString("O₂ (CCR)", bundle: bundle, value: "O₂ (CCR)", comment: "Tank format: closed-circuit rebreather oxygen cylinder")
    case "Other":        return NSLocalizedString("Other", bundle: bundle, comment: "Tank format: other")
    default:             return format
    }
}
