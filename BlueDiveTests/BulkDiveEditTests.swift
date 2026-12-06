import Foundation
import SwiftData
import Testing
@testable import BlueDive

/// Edit Multiple Dives (`BulkDiveEdit`): only the fields turned on are written, list fields add
/// (default) or replace, GPS keeps dives that already have coordinates when asked, and an
/// unchanged dive reports no change. All values are made up.
@MainActor
struct BulkDiveEditTests {

    // MARK: Name lists

    @Test func splitTrimsAndDropsEmptyNames() {
        #expect(DiveNameList.split(" Ann ,Bob,, ") == ["Ann", "Bob"])
        #expect(DiveNameList.split(nil) == [])
    }

    @Test func addingSkipsNamesAlreadyThereWithAnyCapitals() {
        #expect(DiveNameList.adding(["reef", " Wall ", "", "wall"], to: ["Reef"]) == ["Reef", "Wall"])
    }

    @Test func listChangeAddsOrReplaces() {
        let add = BulkListChange(mode: .add, names: ["Bob"])
        #expect(add.applied(to: ["Ann"]) == ["Ann", "Bob"])
        let replace = BulkListChange(mode: .replace, names: ["Bob"])
        #expect(replace.applied(to: ["Ann"]) == ["Bob"])
        #expect(BulkListChange(mode: .replace, names: []).applied(to: ["Ann"]) == [])
    }

    // MARK: Fields

    @Test func onlyFieldsTurnedOnAreWritten() {
        let dive = Dive(location: "Bay", siteName: "Old Reef", rating: 2, weather: "Rain", boat: "Skiff")
        var edit = BulkDiveEdit()
        edit.siteName = "New Reef"
        edit.boat = ""
        #expect(edit.apply(to: dive))
        #expect(dive.siteName == "New Reef")
        #expect(dive.boat == nil)
        #expect(dive.location == "Bay")
        #expect(dive.rating == 2)
        #expect(dive.weather == "Rain")
    }

    @Test func dryRunReportsWithoutWriting() {
        let dive = Dive(siteName: "Old Reef")
        var edit = BulkDiveEdit()
        edit.siteName = "New Reef"
        #expect(edit.apply(to: dive, dryRun: true))
        #expect(dive.siteName == "Old Reef")
    }

    @Test func sameValuesAreNoChange() {
        let dive = Dive(diveTypes: "Wreck", tags: "fun", buddies: "Ann,Bob", rating: 3)
        var edit = BulkDiveEdit()
        edit.rating = 3
        edit.buddies = BulkListChange(mode: .add, names: ["bob"])
        edit.diveTypes = BulkListChange(mode: .replace, names: ["Wreck"])
        edit.tags = BulkListChange(mode: .add, names: [])
        #expect(!edit.apply(to: dive))
        // The stored text is kept as it was (no spacing rewrite).
        #expect(dive.buddies == "Ann,Bob")
    }

    @Test func listFieldsAddAndReplace() {
        let dive = Dive(diveTypes: "None", tags: "fun", buddies: "Ann")
        var edit = BulkDiveEdit()
        edit.buddies = BulkListChange(mode: .add, names: ["Bob"])
        edit.diveTypes = BulkListChange(mode: .add, names: ["Night"])
        edit.tags = BulkListChange(mode: .replace, names: [])
        #expect(edit.apply(to: dive))
        #expect(dive.buddies == "Ann, Bob")
        #expect(dive.diveTypes == "Night")
        #expect(dive.tags == nil)
    }

    // MARK: GPS

    @Test func gpsFillsOnlyDivesWithoutCoordinatesByDefault() {
        let withGPS = Dive(siteLatitude: 10.5, siteLongitude: -60.25)
        let withoutGPS = Dive()
        let sentinel = Dive(siteLatitude: 0, siteLongitude: 0)
        var edit = BulkDiveEdit()
        edit.entryCoordinates = BulkCoordinateChange(action: .set(latitude: 45.123456, longitude: -73.654321),
                                                     onlyDivesWithout: true)
        #expect(!edit.apply(to: withGPS))
        #expect(withGPS.siteLatitude == 10.5)
        #expect(edit.apply(to: withoutGPS))
        #expect(withoutGPS.siteLatitude == 45.123456)
        #expect(withoutGPS.siteLongitude == -73.654321)
        #expect(edit.apply(to: sentinel))
        #expect(sentinel.siteLatitude == 45.123456)
    }

    @Test func gpsCanReplaceOrClearEveryDive() {
        let dive = Dive(siteLatitude: 10.5, siteLongitude: -60.25)
        var replace = BulkDiveEdit()
        replace.entryCoordinates = BulkCoordinateChange(action: .set(latitude: 1, longitude: 2), onlyDivesWithout: false)
        #expect(replace.apply(to: dive))
        #expect(dive.siteLatitude == 1)
        dive.exitLatitude = 3
        dive.exitLongitude = 4
        var clear = BulkDiveEdit()
        clear.exitCoordinates = BulkCoordinateChange(action: .clear, onlyDivesWithout: true)
        #expect(clear.apply(to: dive))
        #expect(dive.exitLatitude == nil)
        #expect(dive.exitLongitude == nil)
        #expect(dive.siteLatitude == 1)
    }

    // MARK: Diver

    @Test func diverNameIsWrittenAndEmptyMeansNoDiver() {
        let dive = Dive(diverName: "Alex")
        var edit = BulkDiveEdit()
        edit.diverName = "Sam"
        #expect(edit.apply(to: dive))
        #expect(dive.diverName == "Sam")
        edit.diverName = ""
        #expect(edit.apply(to: dive))
        #expect(dive.diverName == "")
    }

    @Test func anUnchangedDiverIsNoChange() {
        let dive = Dive(diverName: "Alex")
        var edit = BulkDiveEdit()
        edit.diverName = "Alex"
        #expect(!edit.apply(to: dive))
    }

    // MARK: Measured values and text fields

    @Test func measuredValuesAreStoredAsTypedInTheDivesUnit() {
        // The page offers these fields only when every selected dive uses the same unit, and a
        // dive's units never change: the value is written exactly as typed.
        let imperial = Dive(importDistanceUnit: "feet", importTemperatureUnit: "°f", importWeightUnit: "lb")
        var edit = BulkDiveEdit()
        edit.siteAltitude = .set(1234.5)
        edit.weights = .set(13.2)
        edit.airTemperature = .set(77)
        #expect(edit.apply(to: imperial))
        #expect(imperial.siteAltitude == 1234.5)
        #expect(imperial.weights == 13.2)
        #expect(imperial.airTemperature == 77)
        #expect(imperial.importDistanceUnit == "feet")
    }

    @Test func measuredValuesCanBeCleared() {
        let dive = Dive(weights: 4, airTemperature: 25, siteAltitude: 100)
        var edit = BulkDiveEdit()
        edit.siteAltitude = .clear
        edit.weights = .clear
        edit.airTemperature = .clear
        #expect(edit.apply(to: dive))
        #expect(dive.siteAltitude == nil)
        #expect(dive.weights == nil)
        #expect(dive.airTemperature == nil)
    }

    /// Every optional text or choice field: a value is written as given, and an empty one clears it.
    @Test func textAndChoiceFieldsAreWrittenAndEmptyClearsThem() {
        let fields: [(name: String, edit: WritableKeyPath<BulkDiveEdit, String?>, dive: ReferenceWritableKeyPath<Dive, String?>)] = [
            ("entryType", \.entryType, \.entryType),
            ("diveOperator", \.diveOperator, \.diveOperator),
            ("diveMaster", \.diveMaster, \.diveMaster),
            ("skipper", \.skipper, \.skipper),
            ("boat", \.boat, \.boat),
            ("siteCountry", \.siteCountry, \.siteCountry),
            ("siteBodyOfWater", \.siteBodyOfWater, \.siteBodyOfWater),
            ("siteWaterType", \.siteWaterType, \.siteWaterType),
            ("siteDifficulty", \.siteDifficulty, \.siteDifficulty),
            ("weather", \.weather, \.weather),
            ("surfaceConditions", \.surfaceConditions, \.surfaceConditions),
            ("wind", \.wind, \.wind),
            ("windDirection", \.windDirection, \.windDirection),
            ("current", \.current, \.current),
            ("visibility", \.visibility, \.visibility)
        ]
        for field in fields {
            let dive = Dive()
            var edit = BulkDiveEdit()
            edit[keyPath: field.edit] = "Made-up value"
            #expect(edit.apply(to: dive), "\(field.name)")
            #expect(dive[keyPath: field.dive] == "Made-up value", "\(field.name)")
            edit[keyPath: field.edit] = ""
            #expect(edit.apply(to: dive), "\(field.name)")
            #expect(dive[keyPath: field.dive] == nil, "\(field.name)")
        }
    }

    @Test func locationIsWrittenAndEmptyEmptiesIt() {
        let dive = Dive(location: "Bay")
        var edit = BulkDiveEdit()
        edit.location = "Cove"
        #expect(edit.apply(to: dive))
        #expect(dive.location == "Cove")
        edit.location = ""
        #expect(edit.apply(to: dive))
        #expect(dive.location == "")
    }

    // MARK: Dive types, gear and edge cases

    @Test func buddiesReplacedWithNothingAreEmptied() {
        // `buddies` is a required text: emptied, never nil (dive types and tags become nil).
        let dive = Dive(buddies: "Ann, Bob")
        var edit = BulkDiveEdit()
        edit.buddies = BulkListChange(mode: .replace, names: [])
        #expect(edit.apply(to: dive))
        #expect(dive.buddies == "")
    }

    @Test func addingADiveTypeDropsTheNonePlaceholder() {
        let dive = Dive(diveTypes: "None, Reef")
        var edit = BulkDiveEdit()
        edit.diveTypes = BulkListChange(mode: .add, names: ["Night"])
        #expect(edit.apply(to: dive))
        #expect(dive.diveTypes == "Reef, Night")
    }

    @Test func exitCoordinatesFillOnlyDivesWithoutThem() {
        let withExit = Dive()
        withExit.exitLatitude = 10.5
        withExit.exitLongitude = -60.25
        let withoutExit = Dive()
        var edit = BulkDiveEdit()
        edit.exitCoordinates = BulkCoordinateChange(action: .set(latitude: 45.5, longitude: -73.6), onlyDivesWithout: true)
        #expect(!edit.apply(to: withExit))
        #expect(withExit.exitLatitude == 10.5)
        #expect(edit.apply(to: withoutExit))
        #expect(withoutExit.exitLatitude == 45.5)
        #expect(withoutExit.exitLongitude == -73.6)
    }

    @Test func gearAddSkipsAnItemDeletedFromTheDive() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let oldMask = Gear(name: "Old Mask", category: "Mask")
        let fins = Gear(name: "Fins", category: "Fins")
        let dive = Dive()
        [oldMask, fins].forEach(context.insert)
        context.insert(dive)
        dive.usedGear = [oldMask]
        try context.save()
        // Deleted (e.g. on another device) while the dive still lists it.
        context.delete(oldMask)
        try context.save()

        var edit = BulkDiveEdit()
        edit.gear = BulkGearChange(mode: .add, gear: [fins])
        #expect(edit.apply(to: dive))
        #expect((dive.usedGear ?? []).map(\.name) == ["Fins"])
    }

    @Test func noneIsNeverAddedAsADiveType() {
        let dive = Dive(diveTypes: "Reef")
        var edit = BulkDiveEdit()
        edit.diveTypes = BulkListChange(mode: .add, names: ["None", " None "])
        #expect(!edit.apply(to: dive))
        #expect(dive.diveTypes == "Reef")
    }

    @Test func gearReplaceKeepsRetiredItemsAlreadyOnTheDive() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let retired = Gear(name: "Old BCD", category: "BCD/Backplate", isInactive: true)
        let oldRegulator = Gear(name: "Old Regulator", category: "First Stage")
        let newRegulator = Gear(name: "New Regulator", category: "First Stage")
        let dive = Dive()
        [retired, oldRegulator, newRegulator].forEach(context.insert)
        context.insert(dive)
        dive.usedGear = [retired, oldRegulator]
        try context.save()

        var edit = BulkDiveEdit()
        edit.gear = BulkGearChange(mode: .replace, gear: [newRegulator])
        #expect(edit.apply(to: dive))
        let names = Set((dive.usedGear ?? []).map(\.name))
        #expect(names == ["Old BCD", "New Regulator"])
        // Applying again changes nothing.
        #expect(!edit.apply(to: dive, dryRun: true))
    }

    @Test func ratingCanBeClearedAndSiteNameEmptied() {
        let dive = Dive(location: "Bay", siteName: "Reef", rating: 4)
        var edit = BulkDiveEdit()
        edit.rating = 0
        edit.siteName = ""
        #expect(edit.apply(to: dive))
        #expect(dive.rating == 0)
        #expect(dive.siteName == "")
        #expect(dive.location == "Bay")
    }

    @Test func gearAddKeepsTheDivesItemsAndSkipsThoseAlreadyThere() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let mask = Gear(name: "Mask", category: "Mask")
        let fins = Gear(name: "Fins", category: "Fins")
        let dive = Dive()
        [mask, fins].forEach(context.insert)
        context.insert(dive)
        dive.usedGear = [mask]
        try context.save()

        var edit = BulkDiveEdit()
        edit.gear = BulkGearChange(mode: .add, gear: [mask, fins])
        #expect(edit.apply(to: dive))
        #expect(Set((dive.usedGear ?? []).map(\.name)) == ["Mask", "Fins"])
        #expect((dive.usedGear ?? []).count == 2)
        // Everything is already there: no change.
        #expect(!edit.apply(to: dive))
    }

    @Test func gearDeletedAfterTheEditWasMadeIsSkipped() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let fins = Gear(name: "Fins", category: "Fins")
        let dive = Dive()
        context.insert(fins)
        context.insert(dive)
        try context.save()

        var edit = BulkDiveEdit()
        edit.gear = BulkGearChange(mode: .add, gear: [fins])
        // Deleted (e.g. on another device) while a run is in progress.
        context.delete(fins)
        try context.save()
        #expect(!edit.apply(to: dive))
        #expect((dive.usedGear ?? []).isEmpty)
    }

    @Test func replacingDiveTypesWithNothingKeepsTheNonePlaceholder() {
        let dive = Dive(diveTypes: "None")
        var edit = BulkDiveEdit()
        edit.diveTypes = BulkListChange(mode: .replace, names: [])
        #expect(!edit.apply(to: dive))
        #expect(dive.diveTypes == "None")
    }

    @Test func aDiveWithOnlyOneCoordinateCountsAsWithout() {
        let dive = Dive(siteLatitude: 12.5)
        var edit = BulkDiveEdit()
        edit.entryCoordinates = BulkCoordinateChange(action: .set(latitude: 1, longitude: 2), onlyDivesWithout: true)
        #expect(edit.apply(to: dive))
        #expect(dive.siteLatitude == 1)
        #expect(dive.siteLongitude == 2)
    }

    @Test func gearReplaceWithNothingCheckedKeepsAnInactiveOnlyDive() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let inactive = Gear(name: "Old BCD", category: "BCD/Backplate", isInactive: true)
        let dive = Dive()
        context.insert(inactive)
        context.insert(dive)
        dive.usedGear = [inactive]
        try context.save()

        var edit = BulkDiveEdit()
        edit.gear = BulkGearChange(mode: .replace, gear: [])
        #expect(!edit.apply(to: dive))
        #expect((dive.usedGear ?? []).map(\.name) == ["Old BCD"])
    }

    // MARK: Fields switched off

    /// Every field given a value and then switched off: the edit Apply writes contains none of
    /// them, so the dive is left unchanged. Switching one back on applies its kept value.
    @Test func fieldsSwitchedOffAfterAValueIsEnteredAreNotApplied() {
        var values = BulkFieldValues()
        values.diver = BulkField(isOn: false, value: "Sam")
        values.rating = BulkField(isOn: false, value: 4)
        values.weight.text = "6"
        values.entryType = BulkField(isOn: false, value: "Shore")
        values.diveCenter = BulkField(isOn: false, value: "Made-up Center")
        values.guide = BulkField(isOn: false, value: "Guide")
        values.captain = BulkField(isOn: false, value: "Captain")
        values.boat = BulkField(isOn: false, value: "Boat")
        values.buddies.names = ["Ann"]
        values.diveTypes.names = ["Night"]
        values.tags.names = ["fun"]
        values.siteName = BulkField(isOn: false, value: "Reef")
        values.country = BulkField(isOn: false, value: "Country")
        values.location = BulkField(isOn: false, value: "Bay")
        values.difficulty = BulkField(isOn: false, value: "3")
        values.waterType = BulkField(isOn: false, value: "Saltwater")
        values.bodyOfWater = BulkField(isOn: false, value: "Ocean")
        values.altitude.text = "100"
        values.entryGPS.latitudeText = "45.5"
        values.entryGPS.longitudeText = "-73.6"
        values.exitGPS.latitudeText = "45.6"
        values.exitGPS.longitudeText = "-73.7"
        values.weather = BulkField(isOn: false, value: "Rain")
        values.wind = BulkField(isOn: false, value: "Light")
        values.windDirection = BulkField(isOn: false, value: "N")
        values.surface = BulkField(isOn: false, value: "Calm")
        values.current = BulkField(isOn: false, value: "Weak")
        values.visibility = BulkField(isOn: false, value: "20 m")
        values.airTemperature.text = "25"
        values.gearMode = .replace

        let dive = Dive(siteName: "Original")
        let edit = values.makeEdit(checkedGear: [])
        #expect(!edit.apply(to: dive))
        #expect(edit.diverName == nil && edit.rating == nil && edit.weights == nil)
        #expect(edit.buddies == nil && edit.diveTypes == nil && edit.tags == nil)
        #expect(edit.siteName == nil && edit.siteAltitude == nil)
        #expect(edit.entryCoordinates == nil && edit.exitCoordinates == nil)
        #expect(edit.weather == nil && edit.airTemperature == nil && edit.gear == nil)
        #expect(dive.siteName == "Original")

        // Switched back on, the kept value is applied.
        values.siteName.isOn = true
        #expect(values.makeEdit(checkedGear: []).apply(to: dive))
        #expect(dive.siteName == "Reef")
    }
}
