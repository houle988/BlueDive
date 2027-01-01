import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

// MARK: - Unit formatting helper

private func formatLocalizedUnit(_ value: Double, decimals: Int, symbol: String) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale.current
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = decimals
    formatter.numberStyle = .decimal
    return (formatter.string(from: NSNumber(value: value)) ?? String(value)) + " \(symbol)"
}

// MARK: - Depth Unit

enum DepthUnit: String, CaseIterable {
    case meters = "meters"
    case feet   = "feet"

    /// Canonical metres-to-feet conversion factor. Used in both main app and widget targets.
    static let metersToFeetFactor: Double = 3.28084

    var symbol: String {
        switch self {
        case .meters: return NSLocalizedString("unit.depth.symbol.meters", bundle: .forAppLanguage(), comment: "Depth unit symbol for metres")
        case .feet:   return NSLocalizedString("unit.depth.symbol.feet", bundle: .forAppLanguage(), comment: "Depth unit symbol for feet")
        }
    }

    /// Converts a value stored in metres to the display unit.
    func convert(_ meters: Double) -> Double {
        switch self {
        case .meters: return meters
        case .feet:   return meters * DepthUnit.metersToFeetFactor
        }
    }

    /// Formats a metre value with the correct unit symbol.
    func formatted(_ meters: Double, decimals: Int = 1) -> String {
        formatLocalizedUnit(convert(meters), decimals: decimals, symbol: symbol)
    }
}

// MARK: - Pressure Unit

enum PressureUnit: String, CaseIterable {
    case bar = "bar"
    case psi = "psi"
    case pa  = "pa"

    var symbol: String {
        switch self {
        case .bar: return "bar"
        case .psi: return "psi"
        case .pa:  return "Pa"
        }
    }

    // MARK: Internal canonical representation

    /// Normalises an import-time `pressureFormat` string (as stored in
    /// `importPressureUnit`) to a `PressureUnit` case.
    /// Accepted values: `"bar"`, `"psi"`, `"pa"` (case-insensitive).
    static func from(importFormat: String) -> PressureUnit {
        switch importFormat.lowercased() {
        case "bar":          return .bar
        case "psi":          return .psi
        case "pa", "pascal": return .pa
        default:             return .bar  // safe fallback
        }
    }

    // MARK: Conversion helpers

    /// Converts a raw value **stored in `storedUnit`** to a value expressed in
    /// the receiver unit.  This is the single read-time conversion point for all
    /// pressure fields (`startPressure`, `endPressure`, `TankData.startPressure`,
    /// `TankData.endPressure`, `TankData.workingPressure`, sample `tankPressure`).
    ///
    /// **Rule:** never call this at import time and never use the result to
    /// mutate the database.  It is a read-time display helper only.
    func convert(_ value: Double, from storedUnit: PressureUnit) -> Double {
        // Step 1 — normalise stored value to bar
        let bar: Double
        switch storedUnit {
        case .bar: bar = value
        case .psi: bar = value / 14.5038
        case .pa:  bar = value / 100_000.0
        }
        // Step 2 — convert bar to the target (display) unit
        switch self {
        case .bar: return bar
        case .psi: return bar * 14.5038
        case .pa:  return bar * 100_000.0
        }
    }

    /// Formats a stored pressure value using the correct source unit and this
    /// display unit, appending the unit symbol.
    ///
    /// - Parameters:
    ///   - value: The value **exactly as stored in the database**.
    ///   - storedUnit: The unit the value was originally imported in.
    ///   - decimals: Number of decimal places (default 0).
    func formatted(_ value: Double, from storedUnit: PressureUnit, decimals: Int = 0) -> String {
        formatLocalizedUnit(convert(value, from: storedUnit), decimals: decimals, symbol: symbol)
    }

    /// Convenience: converts a value already known to be in bar to the display
    /// unit.  Use this **only** when the source is guaranteed to be bar
    /// (e.g. UDDF parser always normalises to bar internally).
    func convertFromBar(_ bar: Double) -> Double {
        convert(bar, from: .bar)
    }

    /// Formats a bar value with the correct unit symbol.
    /// Legacy convenience for callers that already hold a bar value.
    func formatted(_ bar: Double, decimals: Int = 0) -> String {
        formatted(bar, from: .bar, decimals: decimals)
    }
}

// MARK: - Temperature Unit

enum TemperatureUnit: String, CaseIterable {
    case celsius    = "celsius"
    case fahrenheit = "fahrenheit"
    case kelvin     = "kelvin"

    var symbol: String {
        switch self {
        case .celsius:    return "°C"
        case .fahrenheit: return "°F"
        case .kelvin:     return "K"
        }
    }

    // MARK: Internal canonical representation

    /// Normalises an import-time `temperatureFormat` string (as stored in
    /// `importTemperatureUnit`) to a `TemperatureUnit` case.
    /// Accepted values: `"°c"`, `"°f"`, `"°k"` (case-insensitive),
    /// plus the `rawValue` spellings (`"celsius"`, `"fahrenheit"`, `"kelvin"`).
    static func from(importFormat: String) -> TemperatureUnit {
        switch importFormat.lowercased() {
        case "°c", "celsius":    return .celsius
        case "°f", "fahrenheit": return .fahrenheit
        case "°k", "kelvin":     return .kelvin
        default:                 return .celsius   // safe fallback
        }
    }

    // MARK: Conversion helpers

    /// Converts a raw value **stored in `storedUnit`** to a value expressed in
    /// the receiver unit.  This is the canonical, single conversion point.
    ///
    /// **Rule:** never call this at import time and never use the result to
    /// mutate the database.  It is a read-time display helper only.
    func convert(_ value: Double, from storedUnit: TemperatureUnit) -> Double {
        // Step 1 — normalise stored value to Celsius
        let celsius: Double
        switch storedUnit {
        case .celsius:    celsius = value
        case .fahrenheit: celsius = (value - 32) * 5 / 9
        case .kelvin:     celsius = value - 273.15
        }
        // Step 2 — convert Celsius to the target (display) unit
        switch self {
        case .celsius:    return celsius
        case .fahrenheit: return celsius * 9 / 5 + 32
        case .kelvin:     return celsius + 273.15
        }
    }

    // MARK: Formatting

    /// Formats a raw stored value using the correct source unit and this display unit.
    ///
    /// - Parameters:
    ///   - value: The value **exactly as stored in the database** (no pre-conversion).
    ///   - storedUnit: The unit the value was originally imported in.
    func formatted(_ value: Double, from storedUnit: TemperatureUnit) -> String {
        let display = convert(value, from: storedUnit)
        return display.localizedString(decimals: 0) + symbol
    }

    /// Convenience overload for legacy callers that provide a value already in
    /// Celsius (UDDF import path, manual entry, etc.).
    /// All call sites in views/charts should migrate to `formatted(_:from:)`.
    func formatted(_ celsius: Double) -> String {
        formatted(celsius, from: .celsius)
    }
}

// MARK: - Volume Unit

enum VolumeUnit: String, CaseIterable {
    case liters     = "liters"
    case cubicFeet  = "cubic feet"

    var symbol: String {
        switch self {
        case .liters:    return NSLocalizedString("unit.volume.symbol.liters", bundle: .forAppLanguage(), comment: "Volume unit symbol for litres")
        case .cubicFeet: return NSLocalizedString("unit.volume.symbol.cubicFeet", bundle: .forAppLanguage(), comment: "Volume unit symbol for cubic feet")
        }
    }

    // MARK: Internal canonical representation

    /// Normalises an import-time `volumeFormat` string (as stored in
    /// `importVolumeUnit`) to a `VolumeUnit` case.
    /// Accepted values: `"liters"`, `"cubic feet"` (case-insensitive).
    static func from(importFormat: String) -> VolumeUnit {
        switch importFormat.lowercased() {
        case "liters", "litres", "l": return .liters
        case "cubic feet", "cuft", "ft³", "ft3": return .cubicFeet
        default: return .liters  // safe fallback
        }
    }

}

// MARK: - Weight Unit

enum WeightUnit: String, CaseIterable {
    case kilograms = "kilograms"
    case pounds    = "pounds"

    var symbol: String {
        switch self {
        case .kilograms: return "kg"
        case .pounds:    return "lb"
        }
    }

    // MARK: Internal canonical representation

    /// Normalises an import-time `weightFormat` string (as stored in
    /// `importWeightUnit`) to a `WeightUnit` case.
    /// Accepted values: `"kg"`, `"lb"`, `"kilograms"`, `"pounds"` (case-insensitive).
    static func from(importFormat: String) -> WeightUnit {
        switch importFormat.lowercased() {
        case "kg", "kilograms", "kilogram": return .kilograms
        case "lb", "lbs", "pounds", "pound": return .pounds
        default: return .kilograms  // safe fallback
        }
    }

    // MARK: Conversion helpers

    /// Converts a raw value **stored in `storedUnit`** to a value expressed in
    /// the receiver unit.  This is the single read-time conversion point for all
    /// weight fields (diver weight, equipment weight, weight systems).
    ///
    /// **Rule:** never call this at import time and never use the result to
    /// mutate the database.  It is a read-time display helper only.
    func convert(_ value: Double, from storedUnit: WeightUnit) -> Double {
        // Step 1 — normalise stored value to kilograms
        let kilograms: Double
        switch storedUnit {
        case .kilograms: kilograms = value
        case .pounds:    kilograms = value / 2.20462
        }
        // Step 2 — convert kilograms to the target (display) unit
        switch self {
        case .kilograms: return kilograms
        case .pounds:    return kilograms * 2.20462
        }
    }

    /// Formats a stored weight value using the correct source unit and this
    /// display unit, appending the unit symbol.
    ///
    /// - Parameters:
    ///   - value: The value **exactly as stored in the database**.
    ///   - storedUnit: The unit the value was originally imported in.
    ///   - decimals: Number of decimal places (default 1).
    func formatted(_ value: Double, from storedUnit: WeightUnit, decimals: Int = 2) -> String {
        formatLocalizedUnit(convert(value, from: storedUnit), decimals: decimals, symbol: symbol)
    }

    /// Formats a kilograms value with the correct unit symbol.
    func formatted(_ kilograms: Double, decimals: Int = 2) -> String {
        formatted(kilograms, from: .kilograms, decimals: decimals)
    }
}

// MARK: - Switch Start Mode

/// How a sheet's switch starts when the sheet opens: Edit Site Details' "Include GPS Coordinates
/// (Entry & Exit)" (Settings → Dive Profile), Edit
/// Conditions' "Replace existing weather" (Settings → Online Services), the import options' "Continue Numbering" (Settings → File
/// Import), the Marine Life tab's "Group by Category" (Settings → Appearance & Language) and Edit
/// Gas's tank template gas mix (Settings → Dive Profile → Use the template's gas mix).
enum SwitchStartMode: String, CaseIterable {
    case off      = "off"
    case on       = "on"
    /// The state the user last gave the switch in the sheet; `firstValue` until they have.
    case lastUsed = "lastUsed"

    var label: LocalizedStringKey {
        switch self {
        case .off:      "Off"
        case .on:       "On"
        case .lastUsed: "Last Used"
        }
    }

    /// The switch's initial state, given the last choice recorded for it (nil until the user
    /// first changes the switch) and the state Last Used starts in before any choice.
    func initialValue(lastChoice: Bool?, firstValue: Bool = false) -> Bool {
        switch self {
        case .off:      false
        case .on:       true
        case .lastUsed: lastChoice ?? firstValue
        }
    }
}

// MARK: - Appearance Mode

enum AppearanceMode: String, CaseIterable {
    case system = "system"
    case light  = "light"
    case dark   = "dark"

    var label: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light:  "Light"
        case .dark:   "Dark"
        }
    }

    /// Same text as `label`, as a `String` for places that build text, such as the
    /// Settings row detail.
    var displayName: String {
        switch self {
        case .system: return NSLocalizedString("System", bundle: .forAppLanguage(), value: "System", comment: "Theme option that follows the device appearance")
        case .light:  return NSLocalizedString("Light", bundle: .forAppLanguage(), value: "Light", comment: "Theme option: always light")
        case .dark:   return NSLocalizedString("Dark", bundle: .forAppLanguage(), value: "Dark", comment: "Theme option: always dark")
        }
    }

    /// The theme actually shown: for System, Light or Dark according to `colorScheme`,
    /// the scheme currently in effect (pass the view's `@Environment(\.colorScheme)`).
    func effective(in colorScheme: ColorScheme) -> AppearanceMode {
        guard self == .system else { return self }
        return colorScheme == .dark ? .dark : .light
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

// MARK: - App Language

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case english = "en"
    case frenchCanada = "fr-CA"
    case german = "de"
    case dutch = "nl"
    case norwegianBokmal = "nb"
    case spanish = "es"
    case italian = "it"

    /// Picker label. Language names are shown as endonyms (each in its own
    /// language) and are intentionally NOT localized — only "System" follows
    /// the in-app language. Rendered with `Text(verbatim:)` so the language
    /// names are never treated as localizable keys.
    var displayName: String {
        switch self {
        case .system:       return NSLocalizedString("System", bundle: .forAppLanguage(), value: "System", comment: "Language picker option that follows the device language")
        case .english:      return "English"
        case .frenchCanada: return "Français"
        case .german:       return "Deutsch"
        case .dutch:        return "Nederlands"
        case .norwegianBokmal: return "Norsk bokmål"
        case .spanish:      return "Español"
        case .italian:      return "Italiano"
        }
    }

    /// The language the app actually shows: for System, the localization the system chose
    /// from the device's languages (or BlueDive's per-app language setting); English when
    /// none of them is available in BlueDive. Matches by language code only, which assumes
    /// one case per language; compare full identifiers if a second regional variant is added.
    var effective: AppLanguage {
        guard self == .system else { return self }
        let resolved = Bundle.main.preferredLocalizations.first.map { Locale(identifier: $0).language.languageCode }
        return AppLanguage.allCases.first { language in
            language != .system && Locale(identifier: language.rawValue).language.languageCode == resolved
        } ?? .english
    }

    var locale: Locale? {
        switch self {
        case .system: return nil
        case .english: return Locale(identifier: "en_CA")
        case .frenchCanada: return Locale(identifier: "fr-CA")
        case .german: return Locale(identifier: "de")
        case .dutch: return Locale(identifier: "nl")
        case .norwegianBokmal: return Locale(identifier: "nb")
        case .spanish: return Locale(identifier: "es")
        case .italian: return Locale(identifier: "it")
        }
    }
}

// MARK: - User Preferences

@Observable
class UserPreferences {

    static let shared = UserPreferences()

    var depthUnit: DepthUnit {
        didSet {
            UserDefaults.standard.set(depthUnit.rawValue, forKey: "depthUnit")
            // Write the widget-facing key so the widget reflects the correct unit
            // even before DiveStore.updateWidgetDiveData(dives:) runs.
            UserDefaults(suiteName: "group.app.bluedive.universal")?
                .set(depthUnit == .feet ? "feet" : "meters", forKey: "depthUnit")
            WidgetCenter.shared.reloadTimelines(ofKind: "DiverStatsWidget")
        }
    }
    var pressureUnit: PressureUnit {
        didSet { UserDefaults.standard.set(pressureUnit.rawValue, forKey: "pressureUnit") }
    }
    var temperatureUnit: TemperatureUnit {
        didSet { UserDefaults.standard.set(temperatureUnit.rawValue, forKey: "temperatureUnit") }
    }
    var volumeUnit: VolumeUnit {
        didSet { UserDefaults.standard.set(volumeUnit.rawValue, forKey: "volumeUnit") }
    }
    var weightUnit: WeightUnit {
        didSet { UserDefaults.standard.set(weightUnit.rawValue, forKey: "weightUnit") }
    }
    var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode")
            UserDefaults(suiteName: "group.app.bluedive.universal")?.set(appearanceMode.rawValue, forKey: "appearanceMode")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    var languageMode: AppLanguage {
        didSet {
            UserDefaults.standard.set(languageMode.rawValue, forKey: "languageMode")
            UserDefaults(suiteName: "group.app.bluedive.universal")?.set(languageMode.rawValue, forKey: "languageMode")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    /// When true, the dive profile chart and the PDF logbook omit mandatory-deco-stop
    /// markers whose obligation had already cleared before the diver reached that depth.
    /// Deliberately no App Group write and no widget reload: the shared container carries
    /// only depthUnit/appearanceMode/languageMode, and the widget renders no chart.
    var hideClearedDecoStops: Bool {
        didSet { UserDefaults.standard.set(hideClearedDecoStops, forKey: "hideClearedDecoStops") }
    }
    /// When true, the dive profile chart shows a thumbnail for each photo taken during the
    /// dive, at its capture time. On by default. No App Group write: the widget renders no chart.
    var showPhotosOnProfile: Bool {
        didSet { UserDefaults.standard.set(showPhotosOnProfile, forKey: "showPhotosOnProfile") }
    }
    /// When true, the dive detail view shows the Samples tab (raw dive computer data).
    /// Off by default: the tab is a diagnostic view and a long table is slow to render.
    /// Set by the Samples switch in Settings → Dive Profile → Dive Detail Tabs
    /// (`setDiveTab(.samples, shown:)`) and reset by its Restore Default Layout, which both
    /// assume it defaults to off.
    /// No App Group write: the widget does not show dive detail tabs.
    var showSamplesTab: Bool {
        didSet { UserDefaults.standard.set(showSamplesTab, forKey: "showSamplesTab") }
    }
    /// The user's order of the dive detail tabs (`DiveTab` raw values), set in Settings →
    /// Dive Profile → Dive Detail Tabs; empty for the default order. Read through `orderedDiveTabs`, which keeps
    /// Overview first. No App Group write: the widget does not show dive detail tabs.
    var diveTabOrder: [String] {
        didSet { UserDefaults.standard.set(diveTabOrder, forKey: "diveTabOrder") }
    }
    /// The dive detail tabs the user hid (`DiveTab` raw values); Overview is never hidden and
    /// the Samples tab is shown by `showSamplesTab` instead.
    var hiddenDiveTabs: [String] {
        didSet { UserDefaults.standard.set(hiddenDiveTabs, forKey: "hiddenDiveTabs") }
    }
    /// The user's order of the main window's tabs (`MainTab` raw values), set in Settings →
    /// Appearance & Language → Main Tabs; empty for the default order. Read through
    /// `orderedMainTabs`, which keeps Dives first. Applied by each window when it is created or
    /// its Settings closes. No App Group write: the widget shows no tabs.
    var mainTabOrder: [String] {
        didSet { UserDefaults.standard.set(mainTabOrder, forKey: Self.mainTabOrderKey) }
    }
    static let mainTabOrderKey = "mainTabOrder"
    /// The main tabs the user hid (`MainTab` raw values); Dives is never hidden.
    var hiddenMainTabs: [String] {
        didSet { UserDefaults.standard.set(hiddenMainTabs, forKey: Self.hiddenMainTabsKey) }
    }
    static let hiddenMainTabsKey = "hiddenMainTabs"
    /// When true, Edit Conditions offers a Fetch Weather button, and the Bluetooth sync results
    /// offer to fetch the weather for downloaded dives with GPS coordinates; both send the
    /// dive's GPS coordinates and date to Open-Meteo, only when the user chooses Fetch Weather.
    /// Off by default: nothing leaves the device unless the user opts in. No App Group write:
    /// the widget shows no weather.
    var fetchWeatherOnline: Bool {
        didSet {
            UserDefaults.standard.set(fetchWeatherOnline, forKey: "fetchWeatherOnline")
            // Turning it on anywhere answers the one-time launch question, so turning it off
            // later (or Reset to Defaults) does not bring that question back.
            if fetchWeatherOnline { UserDefaults.standard.set(true, forKey: "onlineServicesPromptShown") }
        }
    }
    /// When true, species can be looked up on iNaturalist (taxonomy, common names, Wikipedia
    /// summary, a Creative Commons photo); only the species name is sent. Off by default.
    /// No App Group write: the widget shows no species.
    var fetchTaxonomyOnline: Bool {
        didSet {
            UserDefaults.standard.set(fetchTaxonomyOnline, forKey: "fetchTaxonomyOnline")
            // Turning it on anywhere answers the one-time launch question, as for the weather.
            if fetchTaxonomyOnline { UserDefaults.standard.set(true, forKey: "taxonomyPromptShown") }
        }
    }
    /// Language of the common names fetched from iNaturalist and shown for linked species: a
    /// two-letter code, or "" to follow the app language (`INaturalistService.nameLanguageCode`).
    var taxonomyNameLanguage: String {
        didSet { UserDefaults.standard.set(taxonomyNameLanguage, forKey: "taxonomyNameLanguage") }
    }
    /// When true, linking a species to iNaturalist makes iNaturalist's common name its name and
    /// keeps the name it had as another name (`INaturalistUpdater.apply`). On by default.
    var useINaturalistCommonNames: Bool {
        didSet { UserDefaults.standard.set(useINaturalistCommonNames, forKey: "useINaturalistCommonNames") }
    }
    /// When true, a species whose default iNaturalist photo is not Creative Commons gets the
    /// taxon's first Creative Commons photo instead (`INaturalistService.chosenPhoto`); the lookup
    /// previews that photo. On by default.
    var useAlternativeINaturalistPhoto: Bool {
        didSet { UserDefaults.standard.set(useAlternativeINaturalistPhoto, forKey: "useAlternativeINaturalistPhoto") }
    }
    /// When true, the dive list search also matches dive notes, through a query on the store
    /// (DiveStore's Notes Search section). Off by default: few people need it, and with it off the search
    /// costs nothing more. No App Group write: the widget does not search.
    var searchDiveNotes: Bool {
        didSet { UserDefaults.standard.set(searchDiveNotes, forKey: "searchDiveNotes") }
    }
    /// Trips (`TripBuilder`): a dive more than this many days after the previous one starts a
    /// new trip. `defaultTripGapDays` by default, `tripGapDaysRange` in Settings.
    /// No App Group write: the widget does not show trips.
    var tripGapDays: Int {
        didSet { UserDefaults.standard.set(tripGapDays, forKey: "tripGapDays") }
    }
    static let tripGapDaysRange = 1...30
    static let defaultTripGapDays = 3
    /// Trips (`TripBuilder`): a group of fewer dives than this is not shown as a trip (My Trips,
    /// the PDF logbook's Trip field). `Defaults.tripMinimumDives` (every group, as before) by
    /// default, `tripMinimumDivesRange` in Settings. No App Group write: the widget does not show trips.
    var tripMinimumDives: Int {
        didSet { UserDefaults.standard.set(tripMinimumDives, forKey: "tripMinimumDives") }
    }
    static let tripMinimumDivesRange = 1...10
    /// Statistics' Surface Interval tile (average, shortest, longest) leaves out intervals longer
    /// than this many hours, such as the time between diving trips. 0 (the default) includes
    /// every interval, as before. Display only: stored surface intervals never change.
    /// No App Group write: the widget does not show surface intervals.
    var statisticsMaxSurfaceIntervalHours: Int {
        didSet { UserDefaults.standard.set(statisticsMaxSurfaceIntervalHours, forKey: "statisticsMaxSurfaceIntervalHours") }
    }
    static let statisticsMaxSurfaceIntervalHoursRange = 0...8760
    /// When true, a dive whose country differs from the previous dive's starts a new trip (dives
    /// without a country never split one). Off by default, so trips stay grouped by date only.
    var splitTripsOnCountryChange: Bool {
        didSet { UserDefaults.standard.set(splitTripsOnCountryChange, forKey: "splitTripsOnCountryChange") }
    }
    /// When true, the dive page (`MarkdownText`) and the PDF logbook (`PDFNotesText`) show notes
    /// formatted as Markdown. Display only: notes are stored, searched and exported as typed. Off
    /// by default, so notes typed or imported with `*`, `#` or `1.` keep their look.
    /// No App Group write: the widget does not show notes.
    var formatNotesAsMarkdown: Bool {
        didSet { UserDefaults.standard.set(formatNotesAsMarkdown, forKey: "formatNotesAsMarkdown") }
    }
    /// When true, species photos are shown in a 3:2 format (`SpeciesImageView.wideAspectRatio`)
    /// in the Marine Life list, on the species page and in Edit Species, instead of squares.
    /// Display only: stored images are unchanged. On by default. No App Group write: the
    /// widget does not show species.
    var wideSpeciesImages: Bool {
        didSet { UserDefaults.standard.set(wideSpeciesImages, forKey: "wideSpeciesImages") }
    }
    /// Settings → Online Services, iNaturalist card (active whether lookups are on or off).
    /// When true, a dive photo linked to a species that has no featured image (photo import
    /// review, Find Species, Species on This Photo) gives the species its picture: the photo's
    /// stored 512 px copy, with no credit (`SpeciesCatalog.fillPictureFromPhotos`). A species
    /// that already has a picture keeps it; the photo is unchanged. Off by default. No App
    /// Group write: the widget does not show species.
    var useOwnPhotosForSpecies: Bool {
        didSet { UserDefaults.standard.set(useOwnPhotosForSpecies, forKey: "useOwnPhotosForSpecies") }
    }
    /// How the Marine Life tab's "Group by Category" choice starts each time the tab is opened
    /// in a window (`initialGroupSpeciesByCategory`). When on, the species are shown in one
    /// section per category. Display only. Last Used by default, starting off.
    /// No App Group write: the widget does not show species.
    var groupSpeciesByCategoryMode: SwitchStartMode {
        didSet { UserDefaults.standard.set(groupSpeciesByCategoryMode.rawValue, forKey: "groupSpeciesByCategoryMode") }
    }
    /// The choice the user last made in the Marine Life filter sheet, recorded whatever the mode so
    /// that choosing Last Used later starts from it. Absent (nil) until first changed, so Last
    /// Used starts off. Not observed, for the same reason as `copySiteGPSLastChoice`.
    @ObservationIgnored var groupSpeciesByCategoryLastChoice: Bool? {
        didSet {
            if let groupSpeciesByCategoryLastChoice {
                UserDefaults.standard.set(groupSpeciesByCategoryLastChoice, forKey: "groupSpeciesByCategoryLastChoice")
            } else {
                UserDefaults.standard.removeObject(forKey: "groupSpeciesByCategoryLastChoice")
            }
        }
    }
    /// Whether the Marine Life tab starts grouped by category.
    var initialGroupSpeciesByCategory: Bool {
        groupSpeciesByCategoryMode.initialValue(lastChoice: groupSpeciesByCategoryLastChoice)
    }
    /// How Edit Site Details' "Include GPS Coordinates (Entry & Exit)" switch starts each time the
    /// sheet opens (`initialCopySiteGPSCoordinates`). When the switch is on, Copy Site Information
    /// also copies the entry/exit coordinates and altitude. Last Used by default.
    /// No App Group write: the widget does not edit sites.
    var copySiteGPSMode: SwitchStartMode {
        didSet { UserDefaults.standard.set(copySiteGPSMode.rawValue, forKey: "copySiteGPSMode") }
    }
    /// The state the user last gave that switch in the sheet, recorded whatever the mode so that
    /// choosing Last Used later starts from it. Absent (nil) until the switch is first changed,
    /// so Last Used starts off and copying a site keeps the dive's own coordinates.
    /// Not observed: no view shows it, and the sheet's `init` reads it, so a write on every flip
    /// of the switch would otherwise redraw whatever view tracked that read (the dive page).
    @ObservationIgnored var copySiteGPSLastChoice: Bool? {
        didSet {
            if let copySiteGPSLastChoice {
                UserDefaults.standard.set(copySiteGPSLastChoice, forKey: "copySiteGPSLastChoice")
            } else {
                UserDefaults.standard.removeObject(forKey: "copySiteGPSLastChoice")
            }
        }
    }
    /// The state Edit Site Details' "Include GPS Coordinates (Entry & Exit)" switch starts in.
    var initialCopySiteGPSCoordinates: Bool {
        copySiteGPSMode.initialValue(lastChoice: copySiteGPSLastChoice)
    }
    /// Whether a tank template's gas mix starts chosen when the user picks a template whose mix
    /// differs from the tank's (`initialCopyTemplateGas`): Edit Gas's Copy from Tank Template
    /// ("Also copy gas mix") and Apply Tank Templates (Use rather than Keep). Last Used by
    /// default, starting off (owner decisions 2026-12-16/17: keep the tank's own mix, e.g. the
    /// gas the dive computer reported, until the user chooses otherwise). A template Apply Tank
    /// Templates chose itself always starts on Keep, and a blank new tank on the template's mix.
    /// No App Group write: the widget does not show tanks.
    var copyTemplateGasMode: SwitchStartMode {
        didSet { UserDefaults.standard.set(copyTemplateGasMode.rawValue, forKey: "copyTemplateGasMode") }
    }
    /// The gas choice the user last made for a template in Edit Gas (the card's switch, or a
    /// tank's Keep/Use on the sheet), recorded whatever the mode so that choosing Last Used later
    /// starts from it. Absent (nil) until then. Not observed, for the same reason as
    /// `copySiteGPSLastChoice`.
    @ObservationIgnored var copyTemplateGasLastChoice: Bool? {
        didSet {
            if let copyTemplateGasLastChoice {
                UserDefaults.standard.set(copyTemplateGasLastChoice, forKey: "copyTemplateGasLastChoice")
            } else {
                UserDefaults.standard.removeObject(forKey: "copyTemplateGasLastChoice")
            }
        }
    }
    /// Whether a template's gas mix starts chosen (see `copyTemplateGasMode`).
    var initialCopyTemplateGas: Bool {
        copyTemplateGasMode.initialValue(lastChoice: copyTemplateGasLastChoice,
                                         firstValue: Defaults.copyTemplateGasFirstValue)
    }
    /// Apply Tank Templates chooses a template for a tank when its mix is the only one within
    /// these many percentage points of the tank's O₂ and He (`TankDraft.suggestedTemplate`); 0 is
    /// an exact match. A dive computer's mix may differ a little from the template's (an analysed
    /// fill, e.g. 31 % for a 32 % template). No App Group write: the widget does not show tanks.
    var templateSuggestionOxygenTolerance: Int {
        didSet { UserDefaults.standard.set(templateSuggestionOxygenTolerance, forKey: "templateSuggestionOxygenTolerance") }
    }
    static let templateSuggestionOxygenToleranceRange = 0...10
    var templateSuggestionHeliumTolerance: Int {
        didSet { UserDefaults.standard.set(templateSuggestionHeliumTolerance, forKey: "templateSuggestionHeliumTolerance") }
    }
    static let templateSuggestionHeliumToleranceRange = 0...20
    /// How Edit Conditions' "Replace existing weather" switch starts each time the sheet opens
    /// (`initialReplaceExistingWeather`). When the switch is on, Fetch Weather replaces values
    /// already in the fields; when off, it fills only empty ones. Last Used by default.
    /// No App Group write: the widget shows no weather.
    var replaceWeatherMode: SwitchStartMode {
        didSet { UserDefaults.standard.set(replaceWeatherMode.rawValue, forKey: "replaceWeatherMode") }
    }
    /// The state the user last gave that switch in the sheet, recorded whatever the mode so that
    /// choosing Last Used later starts from it. Absent (nil) until the switch is first changed,
    /// so Last Used starts off and a fetch fills only empty fields.
    /// Not observed, for the same reason as `copySiteGPSLastChoice`.
    @ObservationIgnored var replaceWeatherLastChoice: Bool? {
        didSet {
            if let replaceWeatherLastChoice {
                UserDefaults.standard.set(replaceWeatherLastChoice, forKey: "replaceWeatherLastChoice")
            } else {
                UserDefaults.standard.removeObject(forKey: "replaceWeatherLastChoice")
            }
        }
    }
    /// The state Edit Conditions' "Replace existing weather" switch starts in.
    var initialReplaceExistingWeather: Bool {
        replaceWeatherMode.initialValue(lastChoice: replaceWeatherLastChoice)
    }
    /// How the import options' "Continue Numbering" switch starts each time a dive file is
    /// imported (`initialContinueNumbering`). When the switch is on, the imported dives are
    /// numbered after their diver's highest dive number instead of keeping the file's numbers
    /// (BlueDive XML always keeps them). Last Used by default, starting on.
    /// No App Group write: the widget shows no dive numbers.
    var continueNumberingMode: SwitchStartMode {
        didSet { UserDefaults.standard.set(continueNumberingMode.rawValue, forKey: "continueNumberingMode") }
    }
    /// The state that switch had when the user last confirmed an import showing it, recorded
    /// whatever the mode so that choosing Last Used later starts from it. Absent (nil) until
    /// then, so Last Used starts on (`Defaults.continueNumberingFirstValue`).
    /// Not observed, for the same reason as `copySiteGPSLastChoice`.
    @ObservationIgnored var continueNumberingLastChoice: Bool? {
        didSet {
            if let continueNumberingLastChoice {
                UserDefaults.standard.set(continueNumberingLastChoice, forKey: "continueNumberingLastChoice")
            } else {
                UserDefaults.standard.removeObject(forKey: "continueNumberingLastChoice")
            }
        }
    }
    /// The state the import options' "Continue Numbering" switch starts in.
    var initialContinueNumbering: Bool {
        continueNumberingMode.initialValue(lastChoice: continueNumberingLastChoice,
                                           firstValue: Defaults.continueNumberingFirstValue)
    }
    /// When true, the main dive list shows the profile chart of the selected dive above the
    /// list; a click (macOS) or a tap (iPad) selects a dive, a double-click or Return (macOS) or
    /// a second tap (iPad) opens it. When false, the list has no chart and a click or tap opens
    /// the dive. On iPad it applies only in a wide window, and iPhone never shows the preview.
    /// On by default on macOS and iPad (see `defaultShowsDiveListProfilePreview`).
    /// No App Group write: the widget does not show the dive list.
    var showDiveListProfilePreview: Bool {
        didSet { UserDefaults.standard.set(showDiveListProfilePreview, forKey: "showDiveListProfilePreview") }
    }
    /// The preview is on until turned off, on macOS and iPad (the devices that can show it;
    /// iPhone never reads the setting).
    static var defaultShowsDiveListProfilePreview: Bool {
        WideWindowLayout.isSupportedOnDevice
    }

    /// The default value of each preference shown in Settings: read by `init` (an absent key),
    /// `resetToDefaults()`, the `@AppStorage` preferences and the "Default:" captions of
    /// Getting Started, so a caption can never show a value other than the real default.
    /// The trip gap and the profile preview keep their own (`defaultTripGapDays`,
    /// `defaultShowsDiveListProfilePreview`).
    enum Defaults {
        static let depthUnit: DepthUnit = .meters
        static let pressureUnit: PressureUnit = .bar
        static let temperatureUnit: TemperatureUnit = .celsius
        static let volumeUnit: VolumeUnit = .liters
        static let weightUnit: WeightUnit = .kilograms
        static let appearanceMode: AppearanceMode = .system
        static let languageMode: AppLanguage = .system
        static let hideClearedDecoStops = false
        static let showPhotosOnProfile = true
        static let searchDiveNotes = false
        static let formatNotesAsMarkdown = false
        static let wideSpeciesImages = true
        static let useOwnPhotosForSpecies = false
        static let groupSpeciesByCategoryMode: SwitchStartMode = .lastUsed
        static let splitTripsOnCountryChange = false
        static let tripMinimumDives = 1
        /// 0: no limit, every surface interval counts in Statistics.
        static let statisticsMaxSurfaceIntervalHours = 0
        static let copySiteGPSMode: SwitchStartMode = .lastUsed
        static let copyTemplateGasMode: SwitchStartMode = .lastUsed
        /// The state the gas choice's Last Used starts in, before any choice was recorded.
        static let copyTemplateGasFirstValue = false
        static let templateSuggestionOxygenTolerance = 2
        static let templateSuggestionHeliumTolerance = 5
        static let replaceWeatherMode: SwitchStartMode = .lastUsed
        static let continueNumberingMode: SwitchStartMode = .lastUsed
        /// The state Continue Numbering's Last Used starts in, before any import recorded one.
        static let continueNumberingFirstValue = true
        static let fetchWeatherOnline = false
        static let fetchTaxonomyOnline = false
        /// Empty: the app language.
        static let taxonomyNameLanguage = ""
        static let useINaturalistCommonNames = true
        static let useAlternativeINaturalistPhoto = true
        // Preferences kept in @AppStorage by their views.
        static let notificationsEnabled = false
        static let gearMaintenanceReminders = true
        static let certificationReminders = true
        static let insuranceReminders = true
        static let milestoneNotifications = false
        static let autoSequenceEnabled = false
        static let filterUnusedTanks = false
        static let iCloudSyncEnabled = true
    }

    init() {
        self.depthUnit        = DepthUnit(rawValue: UserDefaults.standard.string(forKey: "depthUnit") ?? "") ?? Defaults.depthUnit
        self.pressureUnit     = PressureUnit(rawValue: UserDefaults.standard.string(forKey: "pressureUnit") ?? "") ?? Defaults.pressureUnit
        self.temperatureUnit  = TemperatureUnit(rawValue: UserDefaults.standard.string(forKey: "temperatureUnit") ?? "") ?? Defaults.temperatureUnit
        self.volumeUnit       = VolumeUnit(rawValue: UserDefaults.standard.string(forKey: "volumeUnit") ?? "") ?? Defaults.volumeUnit
        self.weightUnit       = WeightUnit(rawValue: UserDefaults.standard.string(forKey: "weightUnit") ?? "") ?? Defaults.weightUnit
        self.appearanceMode   = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "") ?? Defaults.appearanceMode
        self.languageMode     = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "languageMode") ?? "") ?? Defaults.languageMode
        // An absent key reads as the preference's default.
        self.hideClearedDecoStops = UserDefaults.standard.object(forKey: "hideClearedDecoStops") as? Bool ?? Defaults.hideClearedDecoStops
        self.showSamplesTab = UserDefaults.standard.bool(forKey: "showSamplesTab")
        self.diveTabOrder = UserDefaults.standard.stringArray(forKey: "diveTabOrder") ?? []
        self.hiddenDiveTabs = UserDefaults.standard.stringArray(forKey: "hiddenDiveTabs") ?? []
        self.mainTabOrder = UserDefaults.standard.stringArray(forKey: Self.mainTabOrderKey) ?? []
        self.hiddenMainTabs = UserDefaults.standard.stringArray(forKey: Self.hiddenMainTabsKey) ?? []
        self.searchDiveNotes = UserDefaults.standard.object(forKey: "searchDiveNotes") as? Bool ?? Defaults.searchDiveNotes
        let storedTripGap = UserDefaults.standard.object(forKey: "tripGapDays") as? Int ?? Self.defaultTripGapDays
        self.tripGapDays = min(max(storedTripGap, Self.tripGapDaysRange.lowerBound), Self.tripGapDaysRange.upperBound)
        self.splitTripsOnCountryChange = UserDefaults.standard.object(forKey: "splitTripsOnCountryChange") as? Bool ?? Defaults.splitTripsOnCountryChange
        let storedTripMinimum = UserDefaults.standard.object(forKey: "tripMinimumDives") as? Int ?? Defaults.tripMinimumDives
        self.tripMinimumDives = min(max(storedTripMinimum, Self.tripMinimumDivesRange.lowerBound), Self.tripMinimumDivesRange.upperBound)
        let storedMaxSurfaceInterval = UserDefaults.standard.object(forKey: "statisticsMaxSurfaceIntervalHours") as? Int ?? Defaults.statisticsMaxSurfaceIntervalHours
        self.statisticsMaxSurfaceIntervalHours = min(max(storedMaxSurfaceInterval, Self.statisticsMaxSurfaceIntervalHoursRange.lowerBound), Self.statisticsMaxSurfaceIntervalHoursRange.upperBound)
        self.formatNotesAsMarkdown = UserDefaults.standard.object(forKey: "formatNotesAsMarkdown") as? Bool ?? Defaults.formatNotesAsMarkdown
        self.copySiteGPSMode = SwitchStartMode(rawValue: UserDefaults.standard.string(forKey: "copySiteGPSMode") ?? "") ?? Defaults.copySiteGPSMode
        self.copySiteGPSLastChoice = UserDefaults.standard.object(forKey: "copySiteGPSLastChoice") as? Bool
        // Development builds had an On/Off "Use the template's gas mix" (key useTemplateGasMix):
        // carried over once as On or Off, then removed.
        if let legacy = UserDefaults.standard.object(forKey: "useTemplateGasMix") as? Bool {
            UserDefaults.standard.set((legacy ? SwitchStartMode.on : .off).rawValue, forKey: "copyTemplateGasMode")
            UserDefaults.standard.removeObject(forKey: "useTemplateGasMix")
        }
        self.copyTemplateGasMode = SwitchStartMode(rawValue: UserDefaults.standard.string(forKey: "copyTemplateGasMode") ?? "") ?? Defaults.copyTemplateGasMode
        self.copyTemplateGasLastChoice = UserDefaults.standard.object(forKey: "copyTemplateGasLastChoice") as? Bool
        let storedOxygenTolerance = UserDefaults.standard.object(forKey: "templateSuggestionOxygenTolerance") as? Int ?? Defaults.templateSuggestionOxygenTolerance
        self.templateSuggestionOxygenTolerance = min(max(storedOxygenTolerance, Self.templateSuggestionOxygenToleranceRange.lowerBound), Self.templateSuggestionOxygenToleranceRange.upperBound)
        let storedHeliumTolerance = UserDefaults.standard.object(forKey: "templateSuggestionHeliumTolerance") as? Int ?? Defaults.templateSuggestionHeliumTolerance
        self.templateSuggestionHeliumTolerance = min(max(storedHeliumTolerance, Self.templateSuggestionHeliumToleranceRange.lowerBound), Self.templateSuggestionHeliumToleranceRange.upperBound)
        self.replaceWeatherMode = SwitchStartMode(rawValue: UserDefaults.standard.string(forKey: "replaceWeatherMode") ?? "") ?? Defaults.replaceWeatherMode
        self.replaceWeatherLastChoice = UserDefaults.standard.object(forKey: "replaceWeatherLastChoice") as? Bool
        self.continueNumberingMode = SwitchStartMode(rawValue: UserDefaults.standard.string(forKey: "continueNumberingMode") ?? "") ?? Defaults.continueNumberingMode
        self.continueNumberingLastChoice = UserDefaults.standard.object(forKey: "continueNumberingLastChoice") as? Bool
        self.wideSpeciesImages = UserDefaults.standard.object(forKey: "wideSpeciesImages") as? Bool ?? Defaults.wideSpeciesImages
        self.useOwnPhotosForSpecies = UserDefaults.standard.object(forKey: "useOwnPhotosForSpecies") as? Bool ?? Defaults.useOwnPhotosForSpecies
        self.groupSpeciesByCategoryMode = SwitchStartMode(rawValue: UserDefaults.standard.string(forKey: "groupSpeciesByCategoryMode") ?? "") ?? Defaults.groupSpeciesByCategoryMode
        self.groupSpeciesByCategoryLastChoice = UserDefaults.standard.object(forKey: "groupSpeciesByCategoryLastChoice") as? Bool
        self.showPhotosOnProfile = UserDefaults.standard.object(forKey: "showPhotosOnProfile") as? Bool ?? Defaults.showPhotosOnProfile
        self.fetchWeatherOnline = UserDefaults.standard.object(forKey: "fetchWeatherOnline") as? Bool ?? Defaults.fetchWeatherOnline
        self.fetchTaxonomyOnline = UserDefaults.standard.object(forKey: "fetchTaxonomyOnline") as? Bool ?? Defaults.fetchTaxonomyOnline
        self.taxonomyNameLanguage = UserDefaults.standard.string(forKey: "taxonomyNameLanguage") ?? Defaults.taxonomyNameLanguage
        self.useINaturalistCommonNames = UserDefaults.standard.object(forKey: "useINaturalistCommonNames") as? Bool ?? Defaults.useINaturalistCommonNames
        self.useAlternativeINaturalistPhoto = UserDefaults.standard.object(forKey: "useAlternativeINaturalistPhoto") as? Bool ?? Defaults.useAlternativeINaturalistPhoto
        // An absent key reads as the platform default (on for macOS and iPad).
        self.showDiveListProfilePreview = UserDefaults.standard.object(forKey: "showDiveListProfilePreview") as? Bool
            ?? Self.defaultShowsDiveListProfilePreview
        // Seed shared container after self is fully initialised (required by @Observable)
        let shared = UserDefaults(suiteName: "group.app.bluedive.universal")
        shared?.set(self.appearanceMode.rawValue, forKey: "appearanceMode")
        shared?.set(self.languageMode.rawValue, forKey: "languageMode")
        shared?.set(self.depthUnit == .feet ? "feet" : "meters", forKey: "depthUnit")
    }

    func resetToDefaults() {
        depthUnit       = Defaults.depthUnit
        pressureUnit    = Defaults.pressureUnit
        temperatureUnit = Defaults.temperatureUnit
        volumeUnit      = Defaults.volumeUnit
        weightUnit      = Defaults.weightUnit
        appearanceMode  = Defaults.appearanceMode
        languageMode    = Defaults.languageMode
        hideClearedDecoStops = Defaults.hideClearedDecoStops
        showSamplesTab = false
        diveTabOrder = []
        hiddenDiveTabs = []
        mainTabOrder = []
        hiddenMainTabs = []
        searchDiveNotes = Defaults.searchDiveNotes
        tripGapDays = Self.defaultTripGapDays
        splitTripsOnCountryChange = Defaults.splitTripsOnCountryChange
        tripMinimumDives = Defaults.tripMinimumDives
        statisticsMaxSurfaceIntervalHours = Defaults.statisticsMaxSurfaceIntervalHours
        formatNotesAsMarkdown = Defaults.formatNotesAsMarkdown
        wideSpeciesImages = Defaults.wideSpeciesImages
        useOwnPhotosForSpecies = Defaults.useOwnPhotosForSpecies
        groupSpeciesByCategoryMode = Defaults.groupSpeciesByCategoryMode
        groupSpeciesByCategoryLastChoice = nil
        showPhotosOnProfile = Defaults.showPhotosOnProfile
        copySiteGPSMode = Defaults.copySiteGPSMode
        copySiteGPSLastChoice = nil
        copyTemplateGasMode = Defaults.copyTemplateGasMode
        copyTemplateGasLastChoice = nil
        templateSuggestionOxygenTolerance = Defaults.templateSuggestionOxygenTolerance
        templateSuggestionHeliumTolerance = Defaults.templateSuggestionHeliumTolerance
        replaceWeatherMode = Defaults.replaceWeatherMode
        replaceWeatherLastChoice = nil
        continueNumberingMode = Defaults.continueNumberingMode
        continueNumberingLastChoice = nil
        fetchWeatherOnline = Defaults.fetchWeatherOnline
        fetchTaxonomyOnline = Defaults.fetchTaxonomyOnline
        taxonomyNameLanguage = Defaults.taxonomyNameLanguage
        useINaturalistCommonNames = Defaults.useINaturalistCommonNames
        useAlternativeINaturalistPhoto = Defaults.useAlternativeINaturalistPhoto
        showDiveListProfilePreview = Self.defaultShowsDiveListProfilePreview
        SharedChartLineVisibility.shared.value = ChartLineVisibility()
        ChartLineVisibility().save()
        UserDefaults.standard.removeObject(forKey: DiverFilter.storageKey)
        UserDefaults.standard.set(Defaults.filterUnusedTanks, forKey: "filterUnusedTanks")
        UserDefaults.standard.set(Defaults.autoSequenceEnabled, forKey: "autoSequenceEnabled")
        DiveSortOrder.resetPersisted()
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var prefs = UserPreferences.shared
    @State private var showingAboutSheet = false
    @State private var showWelcomeWizard = false
    @State private var showDisclaimer = false
    @Environment(\.showGettingStarted) private var showGettingStarted

    var body: some View {
        NavigationStack {
            groupedList {
                Section {
                    NavigationLink {
                        AppearanceSettingsView(onNeedsRootDismiss: { dismiss() })
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        // The detail shows the language in use, written in its own language
                        // (e.g. "Deutsch"), so the row is recognisable to someone who does not
                        // read the app's current language, followed by the theme in use. For
                        // System, both show what the device resolves to rather than "System".
                        SettingsListRow(
                            title: "Appearance & Language",
                            icon: "paintbrush",
                            color: .pink,
                            detail: "\(prefs.languageMode.effective.displayName) · \(prefs.appearanceMode.effective(in: colorScheme).displayName)"
                        )
                    }

                    NavigationLink {
                        UnitsSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(
                            title: "Units of Measure",
                            icon: "ruler",
                            color: .orange,
                            detail: "\(prefs.depthUnit.symbol) · \(prefs.pressureUnit.symbol) · \(prefs.temperatureUnit.symbol)"
                        )
                    }

                    NavigationLink {
                        BluetoothSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Bluetooth Import", icon: "antenna.radiowaves.left.and.right", color: .blue)
                    }

                    NavigationLink {
                        FileImportSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "File Import", icon: "square.and.arrow.down", color: .teal)
                    }

                    NavigationLink {
                        NotificationsSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Notifications", icon: "bell", color: .purple)
                    }

                    NavigationLink {
                        DiveSequenceSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Dive Sequence", icon: "arrow.triangle.2.circlepath", color: .indigo)
                    }

                    NavigationLink {
                        DiveProfileSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Dive Profile", icon: "chart.xyaxis.line", color: .green)
                    }

                    NavigationLink {
                        ICloudSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "iCloud", icon: "icloud", color: .cyan)
                    }

                    NavigationLink {
                        OnlineServicesSettingsView(closeSettings: { dismiss() })
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Online Services", icon: "globe", color: .mint)
                    }

                    NavigationLink {
                        DataManagementSettingsView()
                            .closeSheetButtonOnMac { dismiss() }
                    } label: {
                        SettingsListRow(title: "Data Management", icon: "externaldrive", color: .red)
                    }
                }

                Section("About") {
                    Button { showingAboutSheet = true } label: {
                        SettingsListRow(title: "About BlueDive", icon: "water.waves", color: .cyan)
                    }
                    .foregroundStyle(.primary)
                    .listRowButton()

                    Button { showDisclaimer = true } label: {
                        SettingsListRow(title: "Disclaimer", icon: "exclamationmark.triangle", color: .orange)
                    }
                    .foregroundStyle(.primary)
                    .listRowButton()

                    Button { showWelcomeWizard = true } label: {
                        SettingsListRow(title: "Welcome Tour", icon: "hand.wave", color: .orange)
                    }
                    .foregroundStyle(.primary)
                    .listRowButton()

                    if let showGettingStarted {
                        // The window presents the guide, not Settings: a language change from or
                        // to System there rebuilds the window, which would close Settings with it.
                        Button {
                            showGettingStarted()
                            dismiss()
                        } label: {
                            SettingsListRow(title: "Getting Started", icon: "slider.horizontal.3", color: .cyan)
                        }
                        .foregroundStyle(.primary)
                        .listRowButton()
                    }

                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(400))
                            UserDefaults.standard.set(DiveIntroConfig.replayValue, forKey: DiveIntroConfig.versionStorageKey)
                        }
                    } label: {
                        SettingsListRow(title: "Intro Animation", icon: "play.circle", color: .teal)
                    }
                    .foregroundStyle(.primary)
                    .listRowButton()
                }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .preferredColorScheme(prefs.appearanceMode.colorScheme)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                        .keyboardShortcut(.escape, modifiers: [])
                }
            }
            .sheet(isPresented: $showingAboutSheet) {
                AboutView()
                    .standardSheetPresentation()
            }
            .sheet(isPresented: $showDisclaimer) {
                DisclaimerView(isReview: true)
                    .standardSheetPresentation()
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showWelcomeWizard) {
                WelcomeWizardView()
            }
            #else
            .sheet(isPresented: $showWelcomeWizard) {
                WelcomeWizardView()
                    .standardSheetPresentation()
            }
            #endif
        }
    }
}

// MARK: - Settings List Row

struct SettingsListRow: View {
    let title: Text
    let icon: String
    let color: Color
    var detail: String? = nil

    init(title: LocalizedStringKey, icon: String, color: Color, detail: String? = nil) {
        self.init(title: Text(title), icon: icon, color: color, detail: detail)
    }

    /// For a title already in the app's language (e.g. a main tab's `MainTab.title`).
    init(title: Text, icon: String, color: Color, detail: String? = nil) {
        self.title = title
        self.icon = icon
        self.color = color
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.2))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A card on a Settings topic page that opens another page: an icon and title with a chevron,
/// and a caption below, in the pages' card style (Dive Profile → Dive Detail Tabs, Appearance &
/// Language → Main Tabs).
struct SettingsLinkCard<Destination: View>: View {
    let title: LocalizedStringKey
    let icon: String
    let color: Color
    let caption: LocalizedStringKey
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        VStack(spacing: 12) {
            NavigationLink {
                destination()
            } label: {
                HStack {
                    Label {
                        Text(title)
                    } icon: {
                        Image(systemName: icon)
                            .foregroundStyle(color)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding()
                .contentShape(Rectangle())
            }
            .borderlessButton()
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                )
        )
        .padding(.horizontal)
    }
}

// MARK: - Default Captions

extension EnvironmentValues {
    /// True in Getting Started: the settings cards it shares with the Settings pages add a
    /// "Default: …" caption under each control, and footers that refer to the Settings page
    /// itself use the guide's wording. False in Settings.
    @Entry var isInGettingStarted = false
    /// Opens Getting Started in the window once Settings has closed; set by `MainTabView` on
    /// the Settings sheet. Nil elsewhere, which hides the Settings → About row.
    @Entry var showGettingStarted: ShowSheetAction? = nil
}

/// The "Default: …" caption under a control of a shared settings card, shown only where
/// `isInGettingStarted` is set. The value comes from
/// `UserPreferences.Defaults` (or the preference's own default constant).
struct SettingDefaultCaption: View {
    @Environment(\.isInGettingStarted) private var showsDefaults
    private let value: Text

    init(_ value: LocalizedStringKey) { self.value = Text(value) }
    init(verbatim value: String) { self.value = Text(verbatim: value) }
    /// For a switch: "On" or "Off".
    init(isOn: Bool) { self.value = isOn ? Text("On") : Text("Off") }

    var body: some View {
        if showsDefaults {
            Text("Default: \(value)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Supporting Views

struct SectionHeaderModern: View {
    let title: LocalizedStringKey
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 36, height: 36)

                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }

            Text(title)
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(.primary)

            Spacer()
        }
        .padding(.horizontal)
    }
}

struct ModernToggleRow: View {
    @Binding var isOn: Bool
    let icon: String
    let iconColor: Color
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.15))
                    .frame(width: 40, height: 40)

                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .fullWidthSwitch()
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.03))
        )
    }
}

/// The vertical blue gradient background shared across the Settings sub-views,
/// matching the Sync Fingerprints screen. The `platformBackground` endpoints keep
/// it seamless in both light and dark mode. The middle tint uses a stronger blue
/// in light mode (where 5% over white is nearly invisible) and the original subtle
/// value in dark mode.
private struct SettingsGradientBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background(
            LinearGradient(
                colors: [
                    Color.platformBackground,
                    Color.blue.opacity(colorScheme == .dark ? 0.05 : 0.10),
                    Color.platformBackground
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }
}

extension View {
    /// Applies the subtle vertical blue gradient background used across the
    /// Settings sub-views, matching the Sync Fingerprints screen.
    func settingsGradientBackground() -> some View {
        modifier(SettingsGradientBackground())
    }
}

// Extension pour le text field autocapitalization multiplatform
extension View {
    @ViewBuilder
    func platformTextInputAutocapitalization(_ style: PlatformTextInputAutocapitalizationType) -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(style.toSwiftUI)
        #else
        self
        #endif
    }
}

enum PlatformTextInputAutocapitalizationType {
    case capitalizeWords
    case capitalizeSentences
    case never

    #if os(iOS)
    var toSwiftUI: TextInputAutocapitalization {
        switch self {
        case .capitalizeWords: return .words
        case .capitalizeSentences: return .sentences
        case .never: return .never
        }
    }
    #endif
}

/// A lightweight FileDocument wrapper for exporting raw data via .fileExporter.
/// Works on both iOS and macOS. The content type is specified at the call site.
struct ExportableFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    static var writableContentTypes: [UTType] { [.zip, .data, .xml, .uddf, .pdf, .plainText, .commaSeparatedText, .blueDiveXML] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#Preview {
    SettingsView()
        .environment(DiveStore())
}
