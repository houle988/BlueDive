import Foundation
import Testing
@testable import BlueDive

/// `TripBuilder`: how My Trips (and the PDF logbook's Trip field) group dives into trips.
/// All dates and countries are made up.
@MainActor
struct TripBuilderTests {

    /// A dive at noon on the given day of an arbitrary month (noon keeps whole-day gaps whole
    /// across a daylight saving change).
    private func dive(day: Int, hour: Int = 12, country: String? = nil) -> Dive {
        let dive = Dive()
        var components = DateComponents()
        components.year = 2030
        components.month = 3
        components.day = day
        components.hour = hour
        dive.timestamp = Calendar.current.date(from: components) ?? .now
        dive.siteCountry = country
        return dive
    }

    /// The trips, oldest first, each as the days of its dives.
    private func trips(_ dives: [Dive], gap: Int = 3, splitOnCountry: Bool = false, minimumDives: Int = 1) -> [[Int]] {
        TripBuilder.buildTrips(from: dives, maxGapDays: gap, splitOnCountryChange: splitOnCountry, minimumDives: minimumDives)
            .reversed()
            .map { trip in trip.dives.map { Calendar.current.component(.day, from: $0.timestamp) } }
    }

    @Test func noDivesGiveNoTrips() {
        #expect(trips([]).isEmpty)
    }

    @Test func aGapAtTheLimitJoinsAndOneDayMoreSplits() {
        #expect(trips([dive(day: 1), dive(day: 4)], gap: 3) == [[1, 4]])
        #expect(trips([dive(day: 1), dive(day: 5)], gap: 3) == [[1], [5]])
    }

    /// The gap is measured from the previous dive, not from the trip's first dive.
    @Test func theGapIsBetweenConsecutiveDives() {
        #expect(trips([dive(day: 1), dive(day: 4), dive(day: 7), dive(day: 10)], gap: 3) == [[1, 4, 7, 10]])
    }

    /// Whole 24-hour periods: 3 days and 20 hours still counts as 3 days.
    @Test func partOfADayDoesNotCount() {
        #expect(trips([dive(day: 1, hour: 8), dive(day: 4, hour: 23)], gap: 3) == [[1, 4]])
    }

    @Test func diveOrderDoesNotMatter() {
        #expect(trips([dive(day: 20), dive(day: 1), dive(day: 2)], gap: 3) == [[1, 2], [20]])
    }

    @Test func countriesAreIgnoredWhenTheSplitIsOff() {
        #expect(trips([dive(day: 1, country: "Egypt"), dive(day: 2, country: "Switzerland")]) == [[1, 2]])
    }

    @Test func aCountryChangeStartsANewTrip() {
        let dives = [dive(day: 1, country: "Egypt"), dive(day: 2, country: "Egypt"), dive(day: 3, country: "Switzerland")]
        #expect(trips(dives, splitOnCountry: true) == [[1, 2], [3]])
    }

    @Test func countriesCompareIgnoringCaseAndSpaces() {
        let dives = [dive(day: 1, country: "Egypt"), dive(day: 2, country: " egypt ")]
        #expect(trips(dives, splitOnCountry: true) == [[1, 2]])
    }

    @Test func aDiveWithoutACountryNeverSplitsATrip() {
        let dives = [dive(day: 1, country: "Egypt"), dive(day: 2), dive(day: 3, country: ""), dive(day: 4, country: "Egypt")]
        #expect(trips(dives, splitOnCountry: true) == [[1, 2, 3, 4]])
    }

    /// A dive without a country between two countries does not let them share a trip.
    @Test func aDiveWithoutACountryDoesNotBridgeTwoCountries() {
        let dives = [dive(day: 1, country: "Egypt"), dive(day: 2), dive(day: 3, country: "Switzerland")]
        #expect(trips(dives, splitOnCountry: true) == [[1, 2], [3]])
    }

    /// A trip that starts without a country takes the first country it meets.
    @Test func aTripStartingWithoutACountryTakesTheFirstOne() {
        let dives = [dive(day: 1), dive(day: 2, country: "Egypt"), dive(day: 3, country: "Switzerland")]
        #expect(trips(dives, splitOnCountry: true) == [[1, 2], [3]])
    }

    /// The countries a trip card shows: most dives first, ties in date order, one entry per
    /// country (its most common spelling), dives without a country left out.
    @Test func tripCountriesAreRankedByDives() {
        let dives = [
            dive(day: 1, country: "Germany"),
            dive(day: 2, country: "Switzerland"),
            dive(day: 3, country: "switzerland "),
            dive(day: 4, country: "Switzerland"),
            dive(day: 5),
            dive(day: 6, country: "France"),
            dive(day: 7, country: "Germany"),
            dive(day: 8, country: "Italy"),
        ]
        let trip = TripBuilder.buildTrips(from: dives, maxGapDays: 3, splitOnCountryChange: false)
        #expect(trip.map(\.countries) == [["Switzerland", "Germany", "France", "Italy"]])
    }

    @Test func aTripWithoutCountriesHasNone() {
        let trip = TripBuilder.buildTrips(from: [dive(day: 1), dive(day: 2, country: " ")], maxGapDays: 3, splitOnCountryChange: false)
        #expect(trip.map(\.countries) == [[]])
    }

    /// The name of the single trip these dives form.
    private func tripName(_ dives: [Dive]) -> String? {
        TripBuilder.buildTrips(from: dives, maxGapDays: 3, splitOnCountryChange: false).first?.name
    }

    private func dive(day: Int, location: String, site: String = "", country: String? = nil) -> Dive {
        let dive = dive(day: day, country: country)
        dive.location = location
        dive.siteName = site
        return dive
    }

    /// Empty locations are skipped, even when most dives have none.
    @Test func theNameSkipsEmptyLocations() {
        let dives = [dive(day: 1, location: ""), dive(day: 2, location: " "), dive(day: 3, location: "Reef Town")]
        #expect(tripName(dives) == "Reef Town 2030")
    }

    /// A tie goes to the earliest location, whatever the build.
    @Test func aTiedNameGoesToTheEarliestLocation() {
        let dives = [dive(day: 1, location: "North Bay"), dive(day: 2, location: "South Bay"),
                     dive(day: 3, location: "South Bay"), dive(day: 4, location: "North Bay")]
        for _ in 0..<20 { #expect(tripName(dives) == "North Bay 2030") }
    }

    /// Without any location, the site names the trip, then the country.
    @Test func theNameFallsBackToTheSiteThenTheCountry() {
        #expect(tripName([dive(day: 1, location: "", site: "Coral Garden", country: "Egypt")]) == "Coral Garden 2030")
        #expect(tripName([dive(day: 1, location: "", site: "", country: "Egypt")]) == "Egypt 2030")
    }

    /// A trip with nothing to name it after still gets a name, never a lone year.
    @Test func aTripWithoutPlacesStillHasAName() {
        let name = tripName([dive(day: 1, location: "")]) ?? ""
        #expect(name.hasSuffix(" 2030"))
        #expect(name.count > " 2030".count)
    }

    /// The gap still applies when the country stays the same.
    @Test func theGapStillSplitsWithinOneCountry() {
        let dives = [dive(day: 1, country: "Egypt"), dive(day: 10, country: "Egypt")]
        #expect(trips(dives, gap: 3, splitOnCountry: true) == [[1], [10]])
    }

    // MARK: Minimum dives per trip

    @Test func aMinimumOfOneKeepsEveryGroup() {
        #expect(trips([dive(day: 1), dive(day: 10), dive(day: 11)], minimumDives: 1) == [[1], [10, 11]])
    }

    /// A group exactly at the minimum is a trip; one dive fewer is left out.
    @Test func groupsBelowTheMinimumAreLeftOut() {
        let dives = [dive(day: 1), dive(day: 10), dive(day: 11), dive(day: 20), dive(day: 21), dive(day: 22)]
        #expect(trips(dives, minimumDives: 3) == [[20, 21, 22]])
    }

    /// Grouping comes first, then the minimum: dives chained by the gap count as one group.
    @Test func theMinimumAppliesAfterGrouping() {
        let dives = [dive(day: 1), dive(day: 4), dive(day: 7)]
        #expect(trips(dives, minimumDives: 3) == [[1, 4, 7]])
        #expect(trips([dive(day: 1), dive(day: 4)], minimumDives: 3).isEmpty)
    }

    @Test func everyGroupBelowTheMinimumGivesNoTrips() {
        #expect(trips([dive(day: 1), dive(day: 10), dive(day: 20)], minimumDives: 2).isEmpty)
    }

    // MARK: Clock days (import time zone)

    /// 00:30 on 1 January 2031 on a dive computer at UTC+13:00 is still 31 December 2030 in UTC:
    /// the trip is named after its clock day's year, whatever the device's zone.
    @Test func theTripYearIsTheClockDaysYear() {
        let start = WallClock.utcCalendar.date(from: DateComponents(year: 2030, month: 12, day: 31, hour: 11, minute: 30))
        let dive = Dive(timestamp: start ?? .now, importUTCOffsetSeconds: 46_800)
        dive.location = "Reef"
        let trip = TripBuilder.buildTrips(from: [dive], maxGapDays: 3, splitOnCountryChange: false).first
        #expect(trip?.name == "Reef \(Calendar.current.component(.year, from: dive.calendarDate))")
        #expect(Calendar(identifier: .gregorian).component(.year, from: dive.calendarDate) == 2031)
    }

    // MARK: One dive's trip (PDF logbook)

    /// A made-up logbook of `count` dives, newest first (as `DiveStore.currentDives`): 0 to 11
    /// days apart at random hours, so gaps fall on both sides of the limits tested, with a few
    /// countries (some missing) and locations. Seeded, so every run checks the same logbook.
    private func logbook(count: Int, seed: UInt64) -> [Dive] {
        var random = SeededRandom(seed: seed)
        let countries: [String?] = ["Egypt", "egypt ", "Mexico", "Canada", nil, nil]
        let locations = ["Reef", "Wall", "Wreck", "", "Bay"]
        var date = Date(timeIntervalSinceReferenceDate: 0)
        var dives: [Dive] = []
        dives.reserveCapacity(count)
        for _ in 0..<count {
            date += TimeInterval(Int.random(in: 0...(11 * 24), using: &random)) * 3600
            let dive = Dive(timestamp: date)
            dive.siteCountry = countries.randomElement(using: &random) ?? nil
            dive.location = locations.randomElement(using: &random) ?? ""
            dives.append(dive)
        }
        return dives.reversed()
    }

    /// `trip(containing:)` gives exactly the trip `buildTrips` puts the dive in (same dives,
    /// same name), or none when `buildTrips` leaves it out, for several Trips settings.
    @Test(arguments: [(3, false, 1), (3, true, 1), (1, true, 1), (7, true, 3), (0, false, 2)])
    func oneDivesTripMatchesTheFullBuild(gap: Int, splitOnCountry: Bool, minimumDives: Int) {
        let dives = logbook(count: 3_000, seed: 42)
        let trips = TripBuilder.buildTrips(from: dives, maxGapDays: gap, splitOnCountryChange: splitOnCountry,
                                           minimumDives: minimumDives)
        var tripOf: [ObjectIdentifier: DiveTrip] = [:]
        for trip in trips {
            for dive in trip.dives { tripOf[ObjectIdentifier(dive)] = trip }
        }
        for dive in dives {
            let expected = tripOf[ObjectIdentifier(dive)]
            let found = TripBuilder.trip(containing: dive, newestFirst: dives, maxGapDays: gap,
                                         splitOnCountryChange: splitOnCountry, minimumDives: minimumDives)
            #expect(found?.name == expected?.name)
            #expect(found?.dives.map(ObjectIdentifier.init) == expected?.dives.map(ObjectIdentifier.init))
        }
    }

    /// Dives not sorted newest first (e.g. in the list's own sort order, by depth) give the trip
    /// `buildTrips` makes from that same list: the shortcut is used only on newest-first input.
    /// (Compared with the same list because `buildTrips` keeps dives at the same time in the
    /// order given, which can change a trip's name or, with the country split, its dives.)
    @Test func oneDivesTripIgnoresAnyOtherOrder() {
        let newestFirst = logbook(count: 500, seed: 3)
        var random = SeededRandom(seed: 9)
        let shuffled = newestFirst.shuffled(using: &random)
        let trips = TripBuilder.buildTrips(from: shuffled, maxGapDays: 3, splitOnCountryChange: true)
        for dive in newestFirst {
            let expected = trips.first { $0.dives.contains { $0 === dive } }
            let found = TripBuilder.trip(containing: dive, newestFirst: shuffled, maxGapDays: 3,
                                         splitOnCountryChange: true)
            #expect(found?.name == expected?.name)
            #expect(found?.dives.map(ObjectIdentifier.init) == expected?.dives.map(ObjectIdentifier.init))
        }
    }

    /// The PDF's Trip field on a 10 000-dive logbook: the trip of one dive, against grouping the
    /// whole logbook (the times are printed for comparison, not checked: they depend on the Mac).
    @Test func oneDivesTripOnALargeLogbook() {
        let dives = logbook(count: 10_000, seed: 7)
        let dive = dives[5_000]
        let clock = ContinuousClock()
        var fullName: String?
        let full = clock.measure {
            fullName = TripBuilder.buildTrips(from: dives, maxGapDays: 3, splitOnCountryChange: true)
                .first { $0.dives.contains { $0 === dive } }?.name
        }
        var oneName: String?
        let one = clock.measure {
            oneName = TripBuilder.trip(containing: dive, newestFirst: dives, maxGapDays: 3,
                                       splitOnCountryChange: true)?.name
        }
        print("TripBuilder, 10 000 dives: whole logbook \(full), one dive's trip \(one)")
        #expect(oneName == fullName)
    }
}

/// A small seeded generator (SplitMix64), so the made-up logbooks are the same on every run.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
