import Foundation
import DiveComputerKit
import Testing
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
