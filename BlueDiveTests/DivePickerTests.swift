import Foundation
import Testing
@testable import BlueDive

/// The dive search of the dive list, Edit Multiple Dives and Merge Dives (`DivePicker`): a dive
/// number matches as plain digits or as the app shows it ("#1,234", "1 234"), and a number
/// written otherwise ("12.5", "1-2") never matches; the pickers' search cache searches again only
/// when the text or the list changes. All values are made up.
@MainActor
struct DivePickerTests {

    @Test func plainDigitsMatchAsBefore() {
        #expect(DiveSearch("1234").matchesNumber(1234))
        #expect(DiveSearch("34").matchesNumber(1234))
        #expect(DiveSearch("12").matchesNumber(125))
        #expect(!DiveSearch("99").matchesNumber(1234))
    }

    @Test func aNumberTypedAsShownMatchesByItsDigits() {
        #expect(DiveSearch("#1234").matchesNumber(1234))
        #expect(DiveSearch("#1,234").matchesNumber(1234))
        #expect(DiveSearch("1.234").matchesNumber(1234))
        #expect(DiveSearch("1’234").matchesNumber(1234))
        #expect(DiveSearch("1 234").matchesNumber(1234))
        // French (Canada) groups with a no-break space, French (France) with a narrow no-break space.
        #expect(DiveSearch("1\u{202F}234").matchesNumber(1234))
        #expect(DiveSearch("1\u{00A0}234").matchesNumber(1234))
        #expect(DiveSearch("10,000").matchesNumber(10000))
    }

    @Test func otherNumbersAndPunctuationNeverMatch() {
        #expect(!DiveSearch("12.5").matchesNumber(125))
        #expect(!DiveSearch("12/5").matchesNumber(125))
        #expect(!DiveSearch("1-2").matchesNumber(12))
        #expect(!DiveSearch("1,2").matchesNumber(12))
        #expect(!DiveSearch("1,2345").matchesNumber(12345))
        #expect(!DiveSearch("#").matchesNumber(12))
        #expect(!DiveSearch("...").matchesNumber(12))
        #expect(!DiveSearch("a1").matchesNumber(1))
        // Digits of other number systems are not read as ASCII digits.
        #expect(!DiveSearch("١٢").matchesNumber(12))
    }

    @Test func aDiveWithoutANumberNeverMatchesANumber() {
        #expect(!DiveSearch("12").matchesNumber(nil))
    }

    // MARK: Search cache

    @Test func theCacheSearchesAgainOnlyWhenTheTextOrTheListChanges() {
        let cache = DivePickerSearchCache<String>()
        var searches = 0
        func shown(_ items: [String], _ query: String) -> [String] {
            cache.shown(items, query: query) { search, item in
                searches += 1
                return item.localizedCaseInsensitiveContains(search.text)
            }
        }
        let reefs = ["Test Reef", "Test Wall", "Other Reef"]

        #expect(shown(reefs, "reef") == ["Test Reef", "Other Reef"])
        let afterFirst = searches
        // A redraw with the same text and list reuses the result.
        #expect(shown(reefs, "reef") == ["Test Reef", "Other Reef"])
        #expect(searches == afterFirst)
        // An empty text shows every item, and the same text again is still remembered.
        #expect(shown(reefs, "") == reefs)
        #expect(shown(reefs, "reef") == ["Test Reef", "Other Reef"])
        #expect(searches == afterFirst)
        // A changed list under the same text is searched again.
        #expect(shown(reefs + ["New Reef"], "reef") == ["Test Reef", "Other Reef", "New Reef"])
        #expect(searches > afterFirst)
        // So is a changed text.
        #expect(shown(reefs + ["New Reef"], "wall") == ["Test Wall"])
    }

    // MARK: Fields

    @Test func theSearchLooksAtEverythingTheRowShowsButTheDate() {
        func match(_ query: String) -> Bool {
            DivePicker.matches(.init(query), siteName: "Test Reef", location: "Test Town", country: "Mexico",
                               diveNumber: 1234)
        }
        #expect(match("reef"))
        #expect(match("town"))
        #expect(match("mexico"))
        #expect(match("#1,234"))
        #expect(!match("Canada"))
        #expect(!DivePicker.matches(.init("Mexico"), siteName: "Test Reef", location: "", country: nil,
                                    diveNumber: nil))
    }
}
