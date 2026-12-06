import Foundation
import SwiftData

// MARK: - Name Lists

/// The comma-separated name lists stored on a dive (buddies, dive types, tags), shared by the
/// dive editor and Edit Multiple Dives so both split and add names the same way.
nonisolated enum DiveNameList {
    /// The names of a stored list, trimmed, without empty entries.
    static func split(_ text: String?) -> [String] {
        (text ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The dive editor's "None" dive type, a placeholder that is never stored with other types.
    static func isNoneType(_ name: String) -> Bool {
        name.trimmingCharacters(in: .whitespaces) == "None"
    }

    /// `list` with each of `names` appended (trimmed), skipping empty names and names already
    /// there with any capitals ("reef" is not added next to "Reef").
    static func adding(_ names: [String], to list: [String]) -> [String] {
        var result = list
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  !result.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            result.append(trimmed)
        }
        return result
    }
}

// MARK: - Bulk Edit

/// How Edit Multiple Dives changes a list field (buddies, dive types, tags, gear used).
enum BulkListMode: Hashable {
    /// Adds the names to each dive's own list (the default: nothing is removed).
    case add
    /// Replaces each dive's list with the names (an empty list clears it).
    case replace
}

/// A change to a name list field.
struct BulkListChange {
    var mode: BulkListMode
    var names: [String]

    /// The dive's list after the change.
    func applied(to list: [String]) -> [String] {
        switch mode {
        case .add:     return DiveNameList.adding(names, to: list)
        case .replace: return DiveNameList.adding(names, to: [])
        }
    }
}

/// A change to a pair of GPS coordinates (entry or exit).
struct BulkCoordinateChange {
    enum Action {
        case set(latitude: Double, longitude: Double)
        case clear
    }

    var action: Action
    /// With `set`: dives that already have coordinates (e.g. recorded by their dive computer)
    /// keep them. Ignored by `clear`.
    var onlyDivesWithout: Bool

    /// The coordinates after the change.
    func applied(latitude: Double?, longitude: Double?) -> (latitude: Double?, longitude: Double?) {
        switch action {
        case .clear:
            return (nil, nil)
        case let .set(newLatitude, newLongitude):
            if onlyDivesWithout && Self.hasCoordinates(latitude, longitude) {
                return (latitude, longitude)
            }
            return (newLatitude, newLongitude)
        }
    }

    /// The same rule as `Dive.hasGPSCoordinates`: both values set and not the (0, 0) sentinel.
    static func hasCoordinates(_ latitude: Double?, _ longitude: Double?) -> Bool {
        guard let latitude, let longitude else { return false }
        return !(latitude == 0 && longitude == 0)
    }
}

/// A change to a measured value stored in each dive's own import unit (site altitude, weight,
/// air temperature). Edit Multiple Dives offers these fields only when every selected dive
/// stores them in the same unit, and a dive's units are fixed when it is created, so the value is
/// given in the dives' unit and stored exactly as given: it is never converted.
enum BulkMeasureChange {
    case set(Double)
    case clear

    /// The value to store (nil clears it).
    var value: Double? {
        switch self {
        case .clear:          return nil
        case let .set(value): return value
        }
    }
}

/// A change to the gear used on the dives. Replace keeps the inactive items already on
/// a dive: Edit Multiple Dives offers only active gear, so they could not be checked again.
struct BulkGearChange {
    var mode: BulkListMode
    var gear: [Gear]
}

/// The fields Edit Multiple Dives writes. A nil field keeps each dive's own value. Text fields
/// hold the trimmed new value: an empty text clears an optional attribute (stored as nil) and
/// empties a required one (site name, location), as the dive editors save them.
struct BulkDiveEdit {
    // Overview
    /// Trimmed; empty means no diver. The caller recalculates numbering for the divers involved.
    var diverName: String?
    var rating: Int?
    var weights: BulkMeasureChange?
    var entryType: String?
    var diveOperator: String?
    var diveMaster: String?
    var skipper: String?
    var boat: String?
    var buddies: BulkListChange?
    var diveTypes: BulkListChange?
    var tags: BulkListChange?

    // Site Details
    var siteName: String?
    var location: String?
    var siteCountry: String?
    var siteBodyOfWater: String?
    var siteWaterType: String?
    var siteDifficulty: String?
    var siteAltitude: BulkMeasureChange?
    var entryCoordinates: BulkCoordinateChange?
    var exitCoordinates: BulkCoordinateChange?

    // Conditions
    var weather: String?
    var surfaceConditions: String?
    var wind: String?
    var windDirection: String?
    var current: String?
    var visibility: String?
    var airTemperature: BulkMeasureChange?

    // Equipment
    var gear: BulkGearChange?

    /// Applies the edit to `dive` and returns whether any attribute changed. Only attributes
    /// whose value differs are written, so an unchanged dive is not saved (nor synced). With
    /// `dryRun`, nothing is written: the result says whether the dive would change.
    @discardableResult
    func apply(to dive: Dive, dryRun: Bool = false) -> Bool {
        var changed = false

        func write<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Dive, Value>, _ value: Value) {
            guard dive[keyPath: keyPath] != value else { return }
            changed = true
            if !dryRun { dive[keyPath: keyPath] = value }
        }

        func optionalText(_ text: String) -> String? {
            text.isEmpty ? nil : text
        }

        /// A list field: written only when the names change, so an Add of names already on the
        /// dive keeps its stored text as it was (spacing included).
        func writeList(_ keyPath: ReferenceWritableKeyPath<Dive, String?>, _ change: BulkListChange?,
                       existing: [String]) {
            guard let change else { return }
            let updated = change.applied(to: existing)
            guard updated != existing else { return }
            write(keyPath, updated.isEmpty ? nil : updated.joined(separator: ", "))
        }

        // Overview
        if let diverName { write(\.diverName, diverName) }
        if let rating { write(\.rating, rating) }
        if let weights { write(\.weights, weights.value) }
        if let entryType { write(\.entryType, optionalText(entryType)) }
        if let diveOperator { write(\.diveOperator, optionalText(diveOperator)) }
        if let diveMaster { write(\.diveMaster, optionalText(diveMaster)) }
        if let skipper { write(\.skipper, optionalText(skipper)) }
        if let boat { write(\.boat, optionalText(boat)) }
        if let buddies {
            let existing = DiveNameList.split(dive.buddies)
            let updated = buddies.applied(to: existing)
            if updated != existing { write(\.buddies, updated.joined(separator: ", ")) }
        }
        // "None" is the editor's placeholder type: never kept with another type, never added.
        writeList(\.diveTypes,
                  diveTypes.map { BulkListChange(mode: $0.mode, names: $0.names.filter { !DiveNameList.isNoneType($0) }) },
                  existing: DiveNameList.split(dive.diveTypes).filter { $0 != "None" })
        writeList(\.tags, tags, existing: DiveNameList.split(dive.tags))

        // Site Details
        if let siteName { write(\.siteName, siteName) }
        if let location { write(\.location, location) }
        if let siteCountry { write(\.siteCountry, optionalText(siteCountry)) }
        if let siteBodyOfWater { write(\.siteBodyOfWater, optionalText(siteBodyOfWater)) }
        if let siteWaterType { write(\.siteWaterType, optionalText(siteWaterType)) }
        if let siteDifficulty { write(\.siteDifficulty, optionalText(siteDifficulty)) }
        if let siteAltitude { write(\.siteAltitude, siteAltitude.value) }
        if let entryCoordinates {
            let new = entryCoordinates.applied(latitude: dive.siteLatitude, longitude: dive.siteLongitude)
            write(\.siteLatitude, new.latitude)
            write(\.siteLongitude, new.longitude)
        }
        if let exitCoordinates {
            let new = exitCoordinates.applied(latitude: dive.exitLatitude, longitude: dive.exitLongitude)
            write(\.exitLatitude, new.latitude)
            write(\.exitLongitude, new.longitude)
        }

        // Conditions
        if let weather { write(\.weather, optionalText(weather)) }
        if let surfaceConditions { write(\.surfaceConditions, optionalText(surfaceConditions)) }
        if let wind { write(\.wind, optionalText(wind)) }
        if let windDirection { write(\.windDirection, optionalText(windDirection)) }
        if let current { write(\.current, optionalText(current)) }
        if let visibility { write(\.visibility, optionalText(visibility)) }
        if let airTemperature { write(\.airTemperature, airTemperature.value) }

        // Equipment: by record, as Edit Equipment compares gear.
        if let gear {
            // Gear deleted on another device may still be listed until the merge: never read it.
            let current = (dive.usedGear ?? []).filter { !$0.isDeleted && $0.modelContext != nil }
            let currentIDs = Set(current.map(\.persistentModelID))
            // The checked gear was captured before a run that pauses between batches: an item
            // deleted on another device meanwhile is skipped.
            let checked = gear.gear.filter { !$0.isDeleted && $0.modelContext != nil }
            switch gear.mode {
            case .add:
                var seen = currentIDs
                let added = checked.filter { seen.insert($0.persistentModelID).inserted }
                if !added.isEmpty {
                    changed = true
                    if !dryRun { dive.usedGear = current + added }
                }
            case .replace:
                var seen = Set<PersistentIdentifier>()
                let replacement = (checked + current.filter(\.isInactive))
                    .filter { seen.insert($0.persistentModelID).inserted }
                if seen != currentIDs {
                    changed = true
                    if !dryRun { dive.usedGear = replacement }
                }
            }
        }

        return changed
    }
}
