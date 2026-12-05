import Foundation
import DiveComputerKit
import Testing
import SwiftData
@testable import BlueDive

/// `Dive.importUTCOffsetSeconds` and the `WallClock` helpers built on it: the offset a dive's
/// timestamp was stored with, so the dive computer's clock time reads back the same in any
/// time zone. Every result here is independent of the test device's own time zone. All dates
/// are made up.
@MainActor
struct ClockOffsetTests {

    private let zurich = TimeZone(identifier: "Europe/Zurich") ?? .gmt
    private let bonaire = TimeZone(identifier: "America/Kralendijk") ?? .gmt

    private func clock(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> DateComponents {
        DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }

    /// The fields `WallClock` reads back, for comparing components.
    private func fields(_ c: DateComponents) -> [Int?] {
        [c.year, c.month, c.day, c.hour, c.minute, c.second]
    }

    // MARK: Validation

    @Test func validatedImportOffsetKeepsWholeQuarterHoursWithinFourteenHours() {
        for good in [0, 3600, -14_400, 19_800, 20_700, 50_400, -50_400] {
            #expect(Dive.validatedImportOffset(good) == good, "\(good)")
        }
        for bad in [nil, 50_401, -50_401, 60_000, 3601, -1800 + 1] as [Int?] {
            #expect(Dive.validatedImportOffset(bad) == nil, "\(String(describing: bad))")
        }
    }

    @Test func initValidatesTheOffsetAndKeepsTheIdentifierOnlyWithIt() {
        let dive = Dive(importUTCOffsetSeconds: -14_400, importTimeZoneIdentifier: " America/Kralendijk ")
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(dive.importTimeZoneIdentifier == "America/Kralendijk")

        let invalid = Dive(importUTCOffsetSeconds: 1234, importTimeZoneIdentifier: "America/Kralendijk")
        #expect(invalid.importUTCOffsetSeconds == nil)
        #expect(invalid.importTimeZoneIdentifier == nil)

        let none = Dive()
        #expect(none.importUTCOffsetSeconds == nil)
        #expect(none.importTimeZoneIdentifier == nil)
    }

    // MARK: Round trips

    @Test func aDiveStoredInBonaireReadsBackAsItsClockTime() throws {
        let recorded = clock(2026, 1, 10, 10, 0, 12)
        let stored = try #require(WallClock.storedDateAndOffset(from: recorded, in: bonaire))
        #expect(stored.offsetSeconds == -14_400)
        // 10:00 in Bonaire is 14:00 UTC.
        #expect(stored.date == WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0, 12)))

        let dive = Dive(timestamp: stored.date, importUTCOffsetSeconds: stored.offsetSeconds)
        #expect(fields(dive.clockComponents) == fields(recorded))
        #expect(dive.importTimeZone.secondsFromGMT() == -14_400)
    }

    @Test func summerAndWinterDivesInZurichKeepTheirOwnOffsets() throws {
        let summer = try #require(WallClock.storedDateAndOffset(from: clock(2026, 7, 15, 10, 0), in: zurich))
        let winter = try #require(WallClock.storedDateAndOffset(from: clock(2026, 1, 15, 10, 0), in: zurich))
        #expect(summer.offsetSeconds == 7200)
        #expect(winter.offsetSeconds == 3600)
        #expect(fields(WallClock.components(ofStored: summer.date, offsetSeconds: summer.offsetSeconds))
                == fields(clock(2026, 7, 15, 10, 0)))
        #expect(fields(WallClock.components(ofStored: winter.date, offsetSeconds: winter.offsetSeconds))
                == fields(clock(2026, 1, 15, 10, 0)))
    }

    @Test func aClockTimeInTheSkippedHourRoundTripsExactly() throws {
        // Zurich skips 02:00–03:00 on 29 March 2026.
        let recorded = clock(2026, 3, 29, 2, 30)
        let stored = try #require(WallClock.storedDateAndOffset(from: recorded, in: zurich))
        #expect(fields(WallClock.components(ofStored: stored.date, offsetSeconds: stored.offsetSeconds))
                == fields(recorded))
    }

    @Test func aClockTimeInTheRepeatedHourUsesTheFirstOccurrence() throws {
        // Zurich repeats 02:00–03:00 on 25 October 2026: first in summer time (UTC+2).
        let recorded = clock(2026, 10, 25, 2, 30)
        let stored = try #require(WallClock.storedDateAndOffset(from: recorded, in: zurich))
        #expect(stored.offsetSeconds == 7200)
        #expect(stored.date == WallClock.utcCalendar.date(from: clock(2026, 10, 25, 0, 30)))
        #expect(fields(WallClock.components(ofStored: stored.date, offsetSeconds: stored.offsetSeconds))
                == fields(recorded))
    }

    @Test func aDiveWithoutAnOffsetIsReadInTheDevicesZoneAsBefore() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast
        let dive = Dive(timestamp: date)
        #expect(fields(dive.clockComponents) == fields(WallClock.components(ofStored: date)))
        #expect(WallClock.zone(offsetSeconds: nil) == nil)
    }

    // MARK: Writers

    /// A dive whose computer recorded 10:00:12 in Bonaire (14:00:12 UTC), stored with its offset.
    /// In January, so the test fails if the device's zone were used on a machine in eastern North
    /// America (UTC−05:00 then, the same as Bonaire's UTC−04:00 from March to November).
    private func bonaireDive() -> Dive {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0, 12)) ?? .distantPast
        return Dive(timestamp: date, duration: 60, importUTCOffsetSeconds: -14_400, importTimeZoneIdentifier: "America/Kralendijk")
    }

    @Test func blueDiveXMLWritesTheClockTimeAndOffsetAndReadsThemBackExactly() throws {
        let dive = bonaireDive()
        let xml = BlueDiveXMLExporter.generateXML(for: dive)
        #expect(xml.contains("<date>2026-01-10 10:00:12</date>"))
        #expect(xml.contains("<importUTCOffsetSeconds>-14400</importUTCOffsetSeconds>"))
        #expect(xml.contains("<importTimeZone>America/Kralendijk</importTimeZone>"))
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        let imported = ContentView.makeDive(from: parsed)
        #expect(imported.timestamp == dive.timestamp)
        #expect(imported.importUTCOffsetSeconds == -14_400)
        #expect(imported.importTimeZoneIdentifier == "America/Kralendijk")
        #expect(fields(imported.clockComponents) == fields(clock(2026, 1, 10, 10, 0, 12)))
    }

    /// A file exported before the offset existed (or a dive without one) is read in the device's
    /// zone as before, and the dive gets no offset: like `<durationSeconds>`, a dive never gains
    /// one through a BlueDive XML export and re-import.
    @Test func blueDiveXMLWithoutAnOffsetIsReadInTheDevicesZone() throws {
        let dive = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast)
        let xml = BlueDiveXMLExporter.generateXML(for: dive)
        #expect(!xml.contains("<importUTCOffsetSeconds>"))
        let parsed = try #require(BlueDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        let imported = ContentView.makeDive(from: parsed)
        #expect(imported.timestamp == dive.timestamp)
        #expect(imported.importUTCOffsetSeconds == nil)
        #expect(imported.importTimeZoneIdentifier == nil)
        #expect(fields(imported.clockComponents) == fields(WallClock.components(ofStored: dive.timestamp)))
    }

    @Test func uddfWritesTheOffsetInTheTimeAndReadsItBack() throws {
        let dive = bonaireDive()
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: dive)
        #expect(uddf.contains("<datetime>2026-01-10T10:00:12-04:00</datetime>"))
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        let imported = ContentView.makeDive(from: parsed)
        #expect(imported.timestamp == dive.timestamp)
        #expect(imported.importUTCOffsetSeconds == -14_400)
        #expect(imported.importTimeZoneIdentifier == nil)
    }

    /// Without an offset the UDDF time stays in UTC, as before, which says nothing about the
    /// dive computer's zone: the import records none.
    @Test func uddfTimeInUTCGivesNoOffset() throws {
        let dive = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast)
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: dive)
        #expect(uddf.contains("<datetime>2026-01-10T14:00:00Z</datetime>"))
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(ContentView.makeDive(from: parsed).importUTCOffsetSeconds == nil)
    }

    @Test func uddfKeepsAZeroOffset() throws {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 9, 0)) ?? .distantPast
        let uddf = BlueDiveUDDFExporter.generateUDDF(for: Dive(timestamp: date, importUTCOffsetSeconds: 0))
        #expect(uddf.contains("<datetime>2026-01-10T09:00:00+00:00</datetime>"))
        let parsed = try #require(UDDFXMLParser().parse(data: Data(uddf.utf8))?.first)
        #expect(ContentView.makeDive(from: parsed).importUTCOffsetSeconds == 0)
    }

    @Test func uddfOffsetFormsAreRead() {
        let date = Date()
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00+05:30", parsed: date).seconds == 19_800)
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00.250-0400", parsed: date).seconds == -14_400)
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00+05", parsed: date).seconds == 18_000)
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00Z", parsed: date).seconds == nil)
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00+05:30", parsed: nil).seconds == nil)
        // No zone: read in the device's zone.
        #expect(UDDFXMLParser.importOffset(ofUDDFDate: "2026-01-10T10:00:00", parsed: date).seconds
                == Dive.importOffset(of: .current, at: date))
    }

    /// MacDive and Subsurface times have no zone: they are read in the device's zone, which the
    /// dive records, so the clock time reads back exactly whatever the machine's zone.
    private func expectDeviceOffset(_ parsed: BlueDiveGlobalData, clockTime: DateComponents) throws {
        let date = try #require(parsed.date)
        #expect(parsed.importUTCOffsetSeconds == Dive.importOffset(of: .current, at: date))
        #expect(parsed.importTimeZoneIdentifier == TimeZone.current.identifier)
        let dive = ContentView.makeDive(from: parsed)
        #expect(dive.importUTCOffsetSeconds == parsed.importUTCOffsetSeconds)
        #expect(fields(dive.clockComponents) == fields(clockTime))
    }

    @Test func macDiveXMLRecordsTheDevicesOffset() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <dives><dive><date>2026-01-10 10:00:12</date><maxDepth>18</maxDepth><duration>2700</duration></dive></dives>
        """
        let parsed = try #require(MacDiveXMLParser().parse(data: Data(xml.utf8))?.first)
        try expectDeviceOffset(parsed, clockTime: clock(2026, 1, 10, 10, 0, 12))
    }

    @Test func subsurfaceRecordsTheDevicesOffset() throws {
        let xml = """
        <divelog program='subsurface' version='3'><dives>
        <dive number='1' date='2026-01-10' time='10:00:12' duration='45:00 min'>
        <divecomputer model='Test'><depth max='18.0 m' mean='10.0 m' /></divecomputer>
        </dive></dives></divelog>
        """
        let parsed = try #require(SubsurfaceXMLParser().parse(data: Data(xml.utf8))?.first)
        try expectDeviceOffset(parsed, clockTime: clock(2026, 1, 10, 10, 0, 12))
    }

    /// A photo's EXIF clock time is stored in the device's zone with that zone's offset at the
    /// capture, so it reads back as the camera's clock time.
    @Test func photoImportRecordsTheDevicesOffsetAtTheCapture() {
        var info = PhotoFileInfo()
        info.captureComponents = clock(2026, 7, 15, 10, 20, 0)
        let photo = DivePhoto()
        PhotoImporter.apply(info, filename: "photo.jpg", to: photo)
        let captureDate = photo.captureDate ?? .distantPast
        #expect(photo.importUTCOffsetSeconds == Dive.importOffset(of: .current, at: captureDate))
        #expect(fields(WallClock.components(ofStored: captureDate, offsetSeconds: photo.importUTCOffsetSeconds))
                == fields(clock(2026, 7, 15, 10, 20, 0)))
        // No capture time, no offset.
        let undated = DivePhoto()
        PhotoImporter.apply(PhotoFileInfo(), filename: nil, to: undated)
        #expect(undated.importUTCOffsetSeconds == nil)
    }

    // MARK: Summary

    /// A dive at 23:30 on 31 December in Bonaire is in that year whatever the device's zone
    /// (03:30 UTC on 1 January); a change of offset alone changes the summary, so list rows refresh.
    @Test func theSummaryCarriesTheOffsetAndTakesTheYearFromTheClockTime() {
        let date = WallClock.utcCalendar.date(from: clock(2027, 1, 1, 3, 30)) ?? .distantPast
        let dive = Dive(timestamp: date, importUTCOffsetSeconds: -14_400)
        let summary = DiveSummary(from: dive)
        #expect(summary.importUTCOffsetSeconds == -14_400)
        // The year in the system calendar of the clock time's date (Gregorian 2026 here).
        #expect(summary.year == Calendar.current.component(.year, from: summary.calendarDate))
        #expect(Calendar(identifier: .gregorian).component(.year, from: summary.calendarDate) == 2026)
        #expect(summary.importTimeZone.secondsFromGMT() == -14_400)

        dive.setImportTimeZone(offsetSeconds: 3600, identifier: nil)
        let moved = DiveSummary(from: dive)
        #expect(moved != summary)
        #expect(moved.year == Calendar.current.component(.year, from: moved.calendarDate))
        #expect(Calendar(identifier: .gregorian).component(.year, from: moved.calendarDate) == 2027)
    }

    // MARK: Readers

    /// A photo taken at 10:20 by a camera on Bonaire time matches the dive that started at
    /// 10:00 on the computer, whatever the device's zone.
    @Test func photoMatchingUsesTheDivesClockTime() throws {
        let dive = bonaireDive()  // 10:00:12 Bonaire
        let matcher = PhotoDiveMatcher(summaries: [DiveSummary(from: dive)])
        let capture = clock(2026, 1, 10, 10, 20, 0)
        #expect(matcher.candidates(for: capture, clockAdjustment: 0).map(\.id) == [dive.id])
        let offset = try #require(PhotoTiming.profileOffset(capture: capture, diveStart: dive.timestamp,
                                                            diveImportOffset: dive.importUTCOffsetSeconds,
                                                            durationSeconds: 3600))
        #expect(offset == 1188)
    }

    @Test func aStoredPhotoWithItsOffsetIsPlacedByClockTime() throws {
        let dive = bonaireDive()
        let captured = try #require(WallClock.storedDateAndOffset(from: clock(2026, 1, 10, 10, 20, 12), in: bonaire))
        let offset = try #require(PhotoTiming.profileOffset(storedCapture: captured.date, captureOffset: captured.offsetSeconds,
                                                            diveStart: dive.timestamp,
                                                            diveImportOffset: dive.importUTCOffsetSeconds,
                                                            durationSeconds: 3600))
        #expect(offset == 1200)
    }

    /// An older photo (no offset) on a dive that has one: the two stored dates are compared.
    @Test func anOlderPhotoOnADiveWithAnOffsetComparesTheStoredDates() throws {
        let dive = bonaireDive()
        let captured = dive.timestamp.addingTimeInterval(900)
        let offset = try #require(PhotoTiming.profileOffset(storedCapture: captured, captureOffset: nil,
                                                            diveStart: dive.timestamp,
                                                            diveImportOffset: dive.importUTCOffsetSeconds,
                                                            durationSeconds: 3600))
        #expect(offset == 900)
        #expect(PhotoTiming.profileOffset(storedCapture: dive.timestamp.addingTimeInterval(-60), captureOffset: nil,
                                          diveStart: dive.timestamp, diveImportOffset: -14_400,
                                          durationSeconds: 3600) == nil)
    }

    @Test func theStatisticsCSVWritesTheClockTime() throws {
        let row = StatisticsCSVRow.read(from: bonaireDive(), pressureUnit: .bar)
        let labels = StatisticsCSVExport.Labels(headers: [], yes: "Yes", no: "No", rmvDecimals: 2)
        let text = try #require(String(data: StatisticsCSVExport.build(rows: [row], labels: labels), encoding: .utf8))
        #expect(text.contains("2026-01-10 10:00"))
    }

    // MARK: Display and editing

    @Test func aDiveTimeIsFormattedInItsClockZone() {
        let dive = bonaireDive()
        // A 24-hour locale, so the expected text is the same in any region.
        let style = Date.FormatStyle(locale: Locale(identifier: "de_DE")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        #expect(dive.timestamp.formatted(style.inTimeZone(dive.importTimeZone)) == "10:00")
        #expect(dive.timestamp.formatted(style.inTimeZone(zurich)) == "15:00")
    }

    @Test func aTripRangeShowsEachEndInItsDivesZone() {
        let locale = Locale(identifier: "en_CA")
        // 23:30 in Bonaire on 7 March is 03:30 UTC on 8 March: still 7 March for the trip.
        let start = WallClock.utcCalendar.date(from: clock(2026, 3, 1, 13, 0)) ?? .distantPast
        let end = WallClock.utcCalendar.date(from: clock(2026, 3, 8, 3, 30)) ?? .distantPast
        let fixed = TimeZone(secondsFromGMT: -14_400) ?? .gmt
        let range = DiveTrip.dateRange(start: start, startZone: fixed, end: end, endZone: fixed, locale: locale)
        // The expected text: the same templates over the clock times (09:00 on 1 March, 23:30 on
        // 7 March) read in UTC, so it does not depend on the test machine's zone.
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "dMMM", options: 0, locale: locale)
        let startText = formatter.string(from: WallClock.utcCalendar.date(from: clock(2026, 3, 1, 9, 0)) ?? .distantPast)
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "dMMMyyyy", options: 0, locale: locale)
        let endText = formatter.string(from: WallClock.utcCalendar.date(from: clock(2026, 3, 7, 23, 30)) ?? .distantPast)
        #expect(range == "\(startText) – \(endText)")
        // One day: a single date.
        let sameDay = DiveTrip.dateRange(start: start, startZone: fixed, end: start.addingTimeInterval(3600),
                                         endZone: fixed, locale: locale)
        #expect(!sameDay.contains("–"))
    }

    /// The editor shows and rebuilds the clock time in the dive's zone, keeps the seconds and
    /// keeps the dive's offset: correcting 10:00 to 10:30 moves the dive by 30 minutes.
    @Test func editingTheStartKeepsTheOffsetAndTheSeconds() throws {
        let dive = bonaireDive()  // 10:00:12 Bonaire
        let original = dive.timestamp
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = dive.importTimeZone
        let picked = try #require(calendar.date(from: clock(2026, 1, 10, 10, 30, 0)))
        #expect(dive.applyEditedStart(picked))
        #expect(dive.timestamp == original.addingTimeInterval(1800))
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(fields(dive.clockComponents) == fields(clock(2026, 1, 10, 10, 30, 12)))
        // The same minute again changes nothing.
        #expect(!dive.applyEditedStart(picked))
    }

    private let toronto = TimeZone(identifier: "America/Toronto") ?? .gmt

    /// A dive downloaded in Toronto in January (UTC−05:00) whose start is corrected to 10:00 on
    /// 15 July takes July's offset (UTC−04:00): stored at 14:00 UTC, in order with that day's
    /// other dives, still reading 10:00 with its seconds.
    @Test func anEditedStartTakesItsZonesOffsetOnTheNewDate() throws {
        let january = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 15, 0, 20)) ?? .distantPast
        let dive = Dive(timestamp: january, importUTCOffsetSeconds: -18_000, importTimeZoneIdentifier: toronto.identifier)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 7, 15, 10, 0), offsetSeconds: -18_000))
        #expect(dive.applyEditedStart(shown))
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(dive.importTimeZoneIdentifier == toronto.identifier)
        #expect(dive.timestamp == WallClock.utcCalendar.date(from: clock(2026, 7, 15, 14, 0, 20)))
        #expect(fields(dive.clockComponents) == fields(clock(2026, 7, 15, 10, 0, 20)))
    }

    /// A dive with an offset only (a UDDF `±HH:MM` time) has no zone to follow: it keeps it.
    @Test func anEditedStartWithAnOffsetOnlyKeepsIt() throws {
        let january = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 15, 0, 20)) ?? .distantPast
        let dive = Dive(timestamp: january, importUTCOffsetSeconds: -18_000)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 7, 15, 10, 0), offsetSeconds: -18_000))
        #expect(dive.applyEditedStart(shown))
        #expect(dive.importUTCOffsetSeconds == -18_000)
        #expect(dive.timestamp == WallClock.utcCalendar.date(from: clock(2026, 7, 15, 15, 0, 20)))
    }

    /// A start nudged within the hour repeated when clocks go back stays in its occurrence: the
    /// second 01:30 on 1 November 2026 in Toronto (UTC−05:00) moved to 01:45 is 15 minutes later,
    /// not the first 01:45 (UTC−04:00), 45 minutes earlier.
    @Test func anEditedStartInTheRepeatedHourKeepsItsOccurrence() throws {
        let second = WallClock.utcCalendar.date(from: clock(2026, 11, 1, 6, 30, 10)) ?? .distantPast
        let dive = Dive(timestamp: second, importUTCOffsetSeconds: -18_000, importTimeZoneIdentifier: toronto.identifier)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 11, 1, 1, 45), offsetSeconds: -18_000))
        #expect(dive.applyEditedStart(shown))
        #expect(dive.importUTCOffsetSeconds == -18_000)
        #expect(dive.timestamp == WallClock.utcCalendar.date(from: clock(2026, 11, 1, 6, 45, 10)))
    }

    /// A start moved out of the repeated hour into the next offset: the first 01:30 on 1 November
    /// 2026 in Toronto (UTC−04:00) moved to 02:30 is at UTC−05:00, 07:30 UTC.
    @Test func anEditedStartLeavingTheRepeatedHourTakesTheNextOffset() throws {
        let first = WallClock.utcCalendar.date(from: clock(2026, 11, 1, 5, 30, 10)) ?? .distantPast
        let dive = Dive(timestamp: first, importUTCOffsetSeconds: -14_400, importTimeZoneIdentifier: toronto.identifier)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 11, 1, 2, 30), offsetSeconds: -14_400))
        #expect(dive.applyEditedStart(shown))
        #expect(dive.importUTCOffsetSeconds == -18_000)
        #expect(dive.timestamp == WallClock.utcCalendar.date(from: clock(2026, 11, 1, 7, 30, 10)))
    }

    /// A time typed inside the hour skipped when clocks go forward (02:30 on 8 March 2026 in
    /// Toronto) does not exist: it reads back as typed, at the later offset (UTC−04:00).
    @Test func anEditedStartInTheSkippedHourReadsBackAsTyped() throws {
        let january = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 15, 0, 20)) ?? .distantPast
        let dive = Dive(timestamp: january, importUTCOffsetSeconds: -18_000, importTimeZoneIdentifier: toronto.identifier)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 3, 8, 2, 30), offsetSeconds: -18_000))
        #expect(dive.applyEditedStart(shown))
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(fields(dive.clockComponents) == fields(clock(2026, 3, 8, 2, 30, 20)))
    }

    /// An offset that no longer matched its zone (10:00 on 15 July read at UTC−05:00) is put
    /// right on the next edit; when the new clock time is the same moment (11:00 at UTC−04:00),
    /// the start is reported unchanged and only the offset changes.
    @Test func aMismatchedOffsetIsPutRightWithoutReportingAMove() throws {
        let july = WallClock.utcCalendar.date(from: clock(2026, 7, 15, 15, 0, 20)) ?? .distantPast
        let dive = Dive(timestamp: july, importUTCOffsetSeconds: -18_000, importTimeZoneIdentifier: toronto.identifier)
        let shown = try #require(WallClock.storedDate(from: clock(2026, 7, 15, 11, 0), offsetSeconds: -18_000))
        #expect(!dive.applyEditedStart(shown))
        #expect(dive.timestamp == july)
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(fields(dive.clockComponents) == fields(clock(2026, 7, 15, 11, 0, 20)))
    }

    /// Saving without touching the start changes nothing, even in the hour repeated when clocks
    /// go back (01:30 on 1 November 2026 in Toronto, its second occurrence at UTC−05:00).
    @Test func anUnchangedStartInTheRepeatedHourKeepsEverything() {
        let second = WallClock.utcCalendar.date(from: clock(2026, 11, 1, 6, 30, 10)) ?? .distantPast
        let dive = Dive(timestamp: second, importUTCOffsetSeconds: -18_000, importTimeZoneIdentifier: toronto.identifier)
        #expect(!dive.applyEditedStart(second))
        #expect(dive.timestamp == second)
        #expect(dive.importUTCOffsetSeconds == -18_000)
    }

    @Test func editingTheStartOfADiveWithoutAnOffsetRecordsTheDevicesOne() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast
        let dive = Dive(timestamp: date)
        #expect(dive.applyEditedStart(date.addingTimeInterval(3600)))
        #expect(dive.importUTCOffsetSeconds == Dive.importOffset(of: .current, at: dive.timestamp))
        // Not editing the start leaves an older dive without one.
        let untouched = Dive(timestamp: date)
        #expect(!untouched.applyEditedStart(date))
        #expect(untouched.importUTCOffsetSeconds == nil)
    }

    // MARK: Import Time Zone picker

    /// A Bonaire dive downloaded at home (no offset, read as 15:00 in Zurich): choosing
    /// America/Kralendijk shows 10:00 and leaves the stored start untouched.
    @Test func choosingAZoneChangesHowTheStartReadsNotTheStart() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast
        let dive = Dive(timestamp: date)
        dive.setImportTimeZone(offsetSeconds: Dive.importOffset(of: bonaire, at: dive.timestamp), identifier: bonaire.identifier)
        #expect(dive.timestamp == date)
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(dive.importTimeZoneIdentifier == "America/Kralendijk")
        #expect(fields(dive.clockComponents) == fields(clock(2026, 1, 10, 10, 0)))
    }

    @Test func aChosenZoneTakesItsOffsetAtTheDivesDate() {
        let summer = WallClock.utcCalendar.date(from: clock(2026, 7, 15, 8, 0)) ?? .distantPast
        let winter = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 8, 0)) ?? .distantPast
        #expect(Dive.importOffset(of: zurich, at: summer) == 7200)
        #expect(Dive.importOffset(of: zurich, at: winter) == 3600)
    }

    /// The editor applies the chosen zone first, then the start time picked in it.
    @Test func aChosenZoneAndAnEditedStartCombine() throws {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0, 30)) ?? .distantPast
        let dive = Dive(timestamp: date)
        dive.setImportTimeZone(offsetSeconds: Dive.importOffset(of: bonaire, at: date), identifier: bonaire.identifier)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = dive.importTimeZone
        let picked = try #require(calendar.date(from: clock(2026, 1, 10, 10, 15)))
        #expect(dive.applyEditedStart(picked))
        #expect(fields(dive.clockComponents) == fields(clock(2026, 1, 10, 10, 15, 30)))
        #expect(dive.importUTCOffsetSeconds == -14_400)
    }

    /// Picking a zone without editing the start keeps the stored start and takes the zone's
    /// offset at it.
    @Test func aZoneChoiceWithTheSameStartKeepsTheTimestamp() throws {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 9, 0, 30)) ?? .distantPast
        let dive = Dive(timestamp: date)
        let choice = try #require(dive.importZoneChoice(zurich, pickedStart: date, shownOffset: 3600))
        #expect(choice.offsetSeconds == 3600)
        #expect(choice.start == date)
    }

    /// Zurich picked while the start showed 15 January, then the date moved to 15 July at 10:00:
    /// the dive gets July's offset (UTC+02:00) and still reads 10:00, with its seconds kept.
    @Test func aZoneChoiceTakesTheOffsetAtTheEditedDate() throws {
        let date = WallClock.utcCalendar.date(from: clock(2026, 1, 15, 9, 0, 30)) ?? .distantPast
        let dive = Dive(timestamp: date)
        let shownJuly = try #require(WallClock.storedDate(from: clock(2026, 7, 15, 10, 0), offsetSeconds: 3600))
        let choice = try #require(dive.importZoneChoice(zurich, pickedStart: shownJuly, shownOffset: 3600))
        #expect(choice.offsetSeconds == 7200)
        dive.applyImportTimeZone(offsetSeconds: choice.offsetSeconds, identifier: zurich.identifier)
        #expect(dive.applyEditedStart(choice.start))
        #expect(fields(dive.clockComponents) == fields(clock(2026, 7, 15, 10, 0, 30)))
        #expect(dive.importUTCOffsetSeconds == 7200)
    }

    @Test func applyingAZoneAddsTheAcceptedPhotoCorrections() {
        let start = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 12, 0)) ?? .distantPast
        let dive = Dive(timestamp: start, importUTCOffsetSeconds: -18_000)
        let photo = DivePhoto()
        photo.captureDate = start.addingTimeInterval(300)
        photo.importUTCOffsetSeconds = -18_000
        dive.photos = [photo]
        let corrections = dive.photoCorrections(forImportOffset: -14_400)
        #expect(corrections == [photo.id: 3600])
        #expect(dive.photoCorrections(forImportOffset: -18_000).isEmpty)
        dive.applyImportTimeZone(offsetSeconds: -14_400, identifier: nil, photoCorrections: corrections)
        #expect(dive.importUTCOffsetSeconds == -14_400)
        #expect(dive.timestamp == start)
        #expect(photo.clockAdjustmentSeconds == 3600)
    }

    @Test func utcOffsetTextIsAFixedNotation() {
        #expect(DiveTimeZonePicker.utcOffsetText(-14_400) == "UTC−04:00")
        #expect(DiveTimeZonePicker.utcOffsetText(19_800) == "UTC+05:30")
        #expect(DiveTimeZonePicker.utcOffsetText(0) == "UTC+00:00")
        #expect(DiveTimeZonePicker.detail(of: bonaire, at: Date()).hasSuffix("America/Kralendijk"))
    }

    // MARK: Photos after an Import Time Zone change

    /// A dive and its photo both read at UTC−05:00, the photo 5 minutes in. Setting the dive to
    /// UTC−04:00 moves its clock time an hour later; the correction keeps the photo 5 minutes in.
    @Test func aZoneChangeCorrectionKeepsAPhotoInPlace() throws {
        let start = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 12, 0)) ?? .distantPast
        let photo = PhotoTiming.StoredCapture(id: UUID(), captureDate: start.addingTimeInterval(300), captureOffset: -18_000)
        let corrections = PhotoTiming.correctionsKeepingPositions(of: [photo], diveStart: start,
                                                                  from: -18_000, to: -14_400)
        let correction = try #require(corrections[photo.id])
        #expect(correction == 3600)
        // Without it the photo is an hour before the start; with it, back at 5 minutes.
        #expect(PhotoTiming.profileOffset(storedCapture: photo.captureDate, captureOffset: -18_000,
                                          diveStart: start, diveImportOffset: -14_400, durationSeconds: 3000) == nil)
        #expect(PhotoTiming.profileOffset(storedCapture: photo.captureDate, captureOffset: -18_000,
                                          clockAdjustment: correction, diveStart: start,
                                          diveImportOffset: -14_400, durationSeconds: 3000) == 300)
    }

    /// An older photo (no offset) is placed by stored moments, which a zone change does not move.
    @Test func aPhotoWithoutAnOffsetNeedsNoCorrection() {
        let start = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 12, 0)) ?? .distantPast
        let photo = PhotoTiming.StoredCapture(id: UUID(), captureDate: start.addingTimeInterval(300), captureOffset: nil)
        #expect(PhotoTiming.correctionsKeepingPositions(of: [photo], diveStart: start,
                                                        from: -18_000, to: -14_400).isEmpty)
    }

    /// The Map and Statistics Date filter keeps a dive in its clock day's year: 00:30 on
    /// 1 January 2031 at UTC+13:00 (31 December 2030 in UTC) is in 2031.
    @Test func theYearFilterUsesTheClockDaysYear() {
        let start = WallClock.utcCalendar.date(from: clock(2030, 12, 31, 11, 30)) ?? .distantPast
        let dive = Dive(timestamp: start, importUTCOffsetSeconds: 46_800)
        let year = Calendar.current.component(.year, from: dive.calendarDate)
        func kept(_ year: Int) -> Int {
            DiverFilter.applyDiveFilters(
                to: [dive], dateRange: DiveDateRange.year(year) ?? DiveDateRange(), gasType: nil, gasTypeNegate: false,
                minDepth: 0, maxDepth: 0, minRating: 0, country: nil, countryNegate: false,
                diveType: nil, diveTypeNegate: false, tag: nil, tagNegate: false,
                buddy: nil, buddyNegate: false, marineLife: [], marineLifeMode: .any).count
        }
        #expect(kept(year) == 1)
        #expect(kept(year - 1) == 0)
        #expect(Calendar(identifier: .gregorian).component(.year, from: dive.calendarDate) == 2031)
    }

    // MARK: Weather, exports and merge

    /// The weather is looked up at the dive's real instant: its dive computer's clock time in the
    /// site's zone. A Bonaire dive downloaded in Zurich (10:00 read at UTC+01:00, so 09:00 UTC)
    /// is at 10:00 in Bonaire, 14:00 UTC.
    @Test func theWeatherUsesTheDiveComputersClockTimeAtTheSite() {
        let tenInZurich = WallClock.utcCalendar.date(from: clock(2026, 1, 10, 9, 0)) ?? .distantPast
        let dive = Dive(timestamp: tenInZurich, importUTCOffsetSeconds: 3600)
        #expect(OpenMeteoWeatherService.diveInstant(clockTime: dive.clockComponents, inSiteZone: bonaire)
                == WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)))
        // Downloaded on the trip, the stored moment is already the real one.
        let onTheTrip = bonaireDive()
        #expect(OpenMeteoWeatherService.diveInstant(clockTime: onTheTrip.clockComponents, inSiteZone: bonaire)
                == onTheTrip.timestamp)
    }

    /// 23:30 on 10 January at UTC−10:00 is 09:30 UTC on the 11th: the file is named after the
    /// dive computer's day, and the PDF shows its date and time.
    @Test func exportsUseTheDiveComputersClockDay() {
        let start = WallClock.utcCalendar.date(from: clock(2026, 1, 11, 9, 30)) ?? .distantPast
        let dive = Dive(timestamp: start, importUTCOffsetSeconds: -36_000)
        dive.siteName = "Reef: North"
        #expect(DiveExportFileName.make(for: dive, extension: "uddf") == "BlueDive_2026-01-10_Reef- North.uddf")
        let (date, time) = PDFDiveLogbook.diveDateAndTime(dive, locale: Locale(identifier: "de_DE"))
        #expect(date == "10.01.2026")
        #expect(time == "23:30")
    }

    /// Merge Dives keeps the earlier dive by its moment, not its clock time: 11:00 at UTC+01:00
    /// (10:00 UTC) started before 10:00 at UTC−04:00 (14:00 UTC).
    @Test func mergingOrdersTheDivesByTheirMoments() {
        let later = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 10, 14, 0)) ?? .distantPast,
                         importUTCOffsetSeconds: -14_400)
        let earlier = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 10, 10, 0)) ?? .distantPast,
                           importUTCOffsetSeconds: 3600)
        let order = DiveMergeOrder.resolve(later, earlier)
        #expect(order.earlier === earlier)
        #expect(order.later === later)
    }

    // MARK: DiveStore

    /// A store fed with `dives`, saved in an in-memory container (kept alive by the caller with
    /// `withExtendedLifetime`). It writes no widget data, so the real App Group is left untouched.
    private func store(with dives: [Dive]) throws -> (DiveStore, ModelContainer) {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let context = container.mainContext
        dives.forEach { context.insert($0) }
        try context.save()
        let store = DiveStore(writesWidgetData: false)
        store.rebuildDerivedDiveState(dives: dives, allMarineSights: [], selectedDiver: "")
        return (store, container)
    }

    /// A zone change saved as a row-field edit (as from another device) can move the dive across
    /// New Year: the Date filter (a year) is applied again.
    @Test func aZoneChangeMovesTheDiveOutOfTheFilteredYear() throws {
        // 00:30 on 1 January 2031 at UTC+13:00.
        let dive = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2030, 12, 31, 11, 30)) ?? .distantPast,
                        importUTCOffsetSeconds: 46_800)
        let (store, container) = try store(with: [dive])
        withExtendedLifetime(container) {
            store.filterDateRange = DiveDateRange.year(Calendar.current.component(.year, from: dive.calendarDate)) ?? DiveDateRange()
            store.commit(dive, affects: .list)
            #expect(store.cachedFilteredSummaries.map(\.id) == [dive.id])
            // Read at UTC−10:00 the same moment is 01:30 on 31 December 2030.
            dive.setImportTimeZone(offsetSeconds: -36_000, identifier: nil)
            store.commit(dive, affects: .rowFields)
            #expect(store.cachedFilteredSummaries.isEmpty)
        }
    }

    /// The dive chart's carry-over and the Deco & O₂ days are calculated again after a zone change.
    @Test func aZoneChangeChangesTheEarlierDivesFingerprint() throws {
        let dive = bonaireDive()
        let (store, container) = try store(with: [dive])
        withExtendedLifetime(container) {
            let before = buhlmannPriorFingerprint([dive.id], in: store)
            dive.setImportTimeZone(offsetSeconds: 3600, identifier: nil)
            #expect(buhlmannPriorFingerprint([dive.id], in: store) != before)
        }
    }

    // MARK: Statistics, Calendar, Marine Life, widget, list rows

    /// A Gregorian calendar in the device's zone, as Statistics and the Calendar heatmap build it.
    private var deviceCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Dives at UTC−10:00: 23:30 on 10 January (09:30 UTC on the 11th) and 08:00 on 11 January
    /// are two clock days in a row, whatever the device's zone.
    @Test func statisticsAndTheCalendarGroupDivesByTheirClockDays() {
        let night = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 11, 9, 30)) ?? .distantPast,
                         importUTCOffsetSeconds: -36_000)
        let morning = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2026, 1, 11, 18, 0)) ?? .distantPast,
                           importUTCOffsetSeconds: -36_000)
        let days = DivingDays.days(of: [morning, night], calendar: deviceCalendar)
        #expect(days.map { deviceCalendar.dateComponents([.month, .day], from: $0).day } == [10, 11])
        #expect(DivingDays.longestStreak(days, calendar: deviceCalendar) == 2)
        #expect(DivingDays.byDay([night, morning], calendar: deviceCalendar).values.map(\.count).sorted() == [1, 1])
        #expect(DivingDays.byMonth([night, morning], calendar: deviceCalendar).keys.map(\.month) == [1])
        // 23:30 on 31 December 2030 at UTC−10:00 is already 2031 in UTC: still 2030.
        let newYearsEve = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2031, 1, 1, 9, 30)) ?? .distantPast,
                               importUTCOffsetSeconds: -36_000)
        #expect(DivingDays.years(of: [newYearsEve], calendar: deviceCalendar) == [2030])
    }

    @Test func theCurrentStreakEndsToday() {
        let calendar = deviceCalendar
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        #expect(DivingDays.currentStreak([today, yesterday, lastWeek], today: now, calendar: calendar) == 2)
        #expect(DivingDays.currentStreak([yesterday], today: now, calendar: calendar) == 0)
        #expect(DivingDays.longestStreak([], calendar: calendar) == 0)
    }

    /// Marine Life's "last seen" is the sighting whose dive started last, in that dive's clock
    /// month: 23:30 on 31 January at UTC−10:00 (09:30 UTC on 1 February) beats 06:00 on 1 February
    /// at UTC+01:00 (05:00 UTC), and shows January.
    @Test func lastSeenIsTheLatestSightingInItsClockMonth() {
        let night = WallClock.utcCalendar.date(from: clock(2026, 2, 1, 9, 30)) ?? .distantPast
        let morning = WallClock.utcCalendar.date(from: clock(2026, 2, 1, 5, 0)) ?? .distantPast
        var latest = LatestSighting.latest(nil, morning, offset: 3600)
        latest = LatestSighting.latest(latest, night, offset: -36_000)
        #expect(latest.timestamp == night)
        #expect(latest.importUTCOffsetSeconds == -36_000)
        #expect(deviceCalendar.component(.month, from: latest.calendarDate) == 1)
        // An earlier one or a tie keeps the latest, with its own offset.
        #expect(LatestSighting.latest(latest, morning, offset: 0) == latest)
        #expect(LatestSighting.latest(latest, night, offset: 0) == latest)
    }

    /// The widget's "days since last dive" takes the dive that started last, then its clock day.
    @Test func theWidgetTakesTheClockDayOfTheDiveThatStartedLast() {
        func snapshot(start: TimeInterval, clockDay: TimeInterval) -> DiveStore.WidgetDiveSnapshot {
            .init(diverName: "", duration: 0, maxDepth: 0, importDistanceUnit: "meters",
                  timestamp: start, calendarDate: clockDay)
        }
        let snapshots = [snapshot(start: 100, clockDay: 500), snapshot(start: 200, clockDay: 50)]
        #expect(DiveStore.mostRecentClockDay(of: snapshots) == 50)
        #expect(DiveStore.mostRecentClockDay(of: []) == nil)
    }

    /// A zone change alone changes the widget fingerprint (the widget data is written again), and
    /// the filter's year list follows the clock year: 09:30 UTC on 1 January 2031 is 23:30 on
    /// 31 December 2030 at UTC−10:00 and 10:30 on 1 January 2031 at UTC+01:00.
    @Test func aZoneChangeChangesTheWidgetFingerprintAndTheYears() {
        let dive = Dive(timestamp: WallClock.utcCalendar.date(from: clock(2031, 1, 1, 9, 30)) ?? .distantPast,
                        importUTCOffsetSeconds: -36_000)
        let before = DiveStore.computeDiveAggregation(from: [DiveSummary(from: dive)])
        #expect(before.availableYears == [Calendar.current.component(.year, from: dive.calendarDate)])
        #expect(Calendar(identifier: .gregorian).component(.year, from: dive.calendarDate) == 2030)
        dive.setImportTimeZone(offsetSeconds: 3600, identifier: nil)
        let after = DiveStore.computeDiveAggregation(from: [DiveSummary(from: dive)])
        #expect(after.widgetFingerprint != before.widgetFingerprint)
        #expect(after.availableYears == [Calendar.current.component(.year, from: dive.calendarDate)])
        #expect(Calendar(identifier: .gregorian).component(.year, from: dive.calendarDate) == 2031)
    }

    /// A zone picked on another device patches the dive's row (`classifyRemoteHistory`).
    @Test func aRemoteZoneChangePatchesTheRow() {
        #expect(DiveStore.remoteRowKeys.contains(\Dive.importUTCOffsetSeconds))
        #expect(DiveStore.remoteRowKeys.contains(\Dive.timestamp))
    }

    /// Add Dive records the device's offset and zone at the picked start.
    @Test func addDiveRecordsTheDevicesOffset() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 7, 15, 12, 0)) ?? .distantPast
        let recorded = BlueDiveGlobalData.deviceImportOffset(for: date)
        #expect(recorded.seconds == Dive.importOffset(of: .current, at: date))
        #expect(recorded.identifier == TimeZone.current.identifier)
        #expect(BlueDiveGlobalData.deviceImportOffset(for: nil).seconds == nil)
    }

    /// The dive list row shows the dive computer's clock time.
    @Test func theListRowShowsTheClockTime() {
        let summary = DiveSummary(from: bonaireDive())  // 10:00:12 at UTC−04:00
        let locale = Locale(identifier: "de_DE")
        let text = summary.formattedStart(locale: locale)
        #expect(text.contains("10:00"))
        let fixed = TimeZone(secondsFromGMT: -14_400) ?? .gmt
        #expect(text == summary.timestamp.formatted(.dateTime.day().month().year().hour().minute()
                                                        .locale(locale).inTimeZone(fixed)))
    }

    // MARK: Calendar grouping

    /// 23:30 on 7 March in Bonaire (03:30 UTC on 8 March) is on 7 March in the device's
    /// calendar, whatever the device's zone.
    @Test func theCalendarDateKeepsTheClockDay() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 3, 8, 3, 30)) ?? .distantPast
        let dive = Dive(timestamp: date, importUTCOffsetSeconds: -14_400)
        // Gregorian in the device's zone, so the expected numbers hold whatever the system calendar.
        let local = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: dive.calendarDate)
        #expect([local.year, local.month, local.day, local.hour, local.minute] == [2026, 3, 7, 23, 30])
        // Without an offset nothing changes.
        #expect(Dive(timestamp: date).calendarDate == date)
        #expect(WallClock.calendarDate(of: date, offsetSeconds: nil) == date)
    }

    /// Santiago skips 00:00–01:00 on 6 September 2026: a dive at 00:10 on the computer's clock
    /// stays on 6 September on a device there (moved past the gap, not to the evening before).
    @Test func theCalendarDateStaysOnItsDayAcrossAMidnightGap() throws {
        let santiago = try #require(TimeZone(identifier: "America/Santiago"))
        let stored = WallClock.utcCalendar.date(from: clock(2026, 9, 6, 0, 10)) ?? .distantPast
        let day = WallClock.calendarDate(of: stored, offsetSeconds: 0, deviceZone: santiago)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = santiago
        let local = calendar.dateComponents([.month, .day, .hour, .minute], from: day)
        #expect([local.month, local.day, local.hour, local.minute] == [9, 6, 1, 10])
    }

    /// A night dive in Bonaire and the next morning's dive are on two days of the OTU series,
    /// whatever the zone the logbook is viewed in.
    @Test func otuDaysAreTheDiveComputersClockDays() {
        func exposure(utc: DateComponents, otu: Double) -> OxygenExposure {
            let start = WallClock.utcCalendar.date(from: utc) ?? .distantPast
            return OxygenExposure(diveID: UUID(), start: start, end: start.addingTimeInterval(1800), otu: otu,
                                  cnsSingleExposure: 0, cns24Hours: 0, minutesAboveTable: 0,
                                  calendarDate: WallClock.calendarDate(of: start, offsetSeconds: -14_400))
        }
        let night = exposure(utc: clock(2026, 3, 8, 3, 30), otu: 40)     // 23:30, 7 March in Bonaire
        let morning = exposure(utc: clock(2026, 3, 8, 13, 0), otu: 60)   // 09:00, 8 March in Bonaire
        let multi = MultiDayOxygenExposure(current: morning, earlier: [night], calendar: .current)
        #expect(multi.otuDay == 60)
        #expect(multi.seriesDays == 2)
        #expect(multi.otuSeries == 100)
    }

    // MARK: Bluetooth

    private func context(in zone: TimeZone) -> DiveImportContext {
        DiveImportContext(deviceFamily: .oceanicAtom2, catalogComputerName: nil, connectedDeviceName: nil,
                          computerSerial: "00001234", filterUnusedTanks: false, importWeightUnit: "kg", timeZone: zone)
    }

    private func downloaded(at date: Date) -> DiveData {
        var data = DiveData(number: 1, datetime: date, maxDepth: 18, avgDepth: 11, divetime: 2400,
                            reportedDivetime: 2400, temperature: 26)
        data.profile = [ProfileSample(time: 0, depth: 0), ProfileSample(time: 600, depth: 18),
                        ProfileSample(time: 2400, depth: 0)]
        return data
    }

    @Test func aDownloadRecordsTheDevicesOffsetAtTheDiveDate() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 7, 15, 8, 0)) ?? .distantPast
        let dive = DiveImportMapper.makeDive(from: downloaded(at: date), diveNumber: 1, previousDiveEndTime: nil,
                                             diverName: "", context: context(in: zurich))
        #expect(dive.importUTCOffsetSeconds == 7200)
        #expect(dive.importTimeZoneIdentifier == "Europe/Zurich")
    }

    /// A re-download keeps the offset; a dive saved without one gets this device's only when the
    /// downloaded start is exactly the stored one.
    @Test func aRedownloadKeepsTheOffsetAndFillsAMissingOneOnlyForTheSameStart() {
        let date = WallClock.utcCalendar.date(from: clock(2026, 7, 15, 8, 0)) ?? .distantPast

        let withOffset = Dive(timestamp: date, importUTCOffsetSeconds: -14_400, importTimeZoneIdentifier: "America/Kralendijk")
        DiveImportMapper.merge(downloaded(at: date), into: withOffset, context: context(in: zurich))
        #expect(withOffset.importUTCOffsetSeconds == -14_400)
        #expect(withOffset.importTimeZoneIdentifier == "America/Kralendijk")

        let sameStart = Dive(timestamp: date)
        DiveImportMapper.merge(downloaded(at: date), into: sameStart, context: context(in: zurich))
        #expect(sameStart.importUTCOffsetSeconds == 7200)

        let otherStart = Dive(timestamp: date)
        DiveImportMapper.merge(downloaded(at: date.addingTimeInterval(3600)), into: otherStart, context: context(in: zurich))
        #expect(otherStart.importUTCOffsetSeconds == nil)
        #expect(otherStart.timestamp == date)
    }
}
