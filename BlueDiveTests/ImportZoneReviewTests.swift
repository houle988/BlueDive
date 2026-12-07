import Foundation
import DiveComputerKit
import Testing
import SwiftData
@testable import BlueDive

/// Review Older Dive Times: the offset recovered from a dive's raw clock time, the verdicts and
/// proposals, and the reader's evidence for dives without usable raw bytes. Zones are pinned, so
/// every result is independent of the test device's own zone. All dates are made up.
@MainActor
struct ImportZoneReviewTests {

    private let zurich = TimeZone(identifier: "Europe/Zurich") ?? .gmt
    private let bonaire = TimeZone(identifier: "America/Kralendijk") ?? .gmt
    private let toronto = TimeZone(identifier: "America/Toronto") ?? .gmt

    private func clock(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> DateComponents {
        DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }

    /// The timestamp a download on a device in `zone` stored for `components`.
    private func stored(_ components: DateComponents, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: Recovered offset

    @Test func recoveredOffsetIsTheDownloadingDevicesOffset() {
        let c = clock(2025, 3, 10, 10, 0)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: stored(c, in: bonaire)) == -14_400)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: stored(c, in: zurich)) == 3600)
        let summer = clock(2025, 7, 10, 10, 0)
        #expect(ImportZoneReview.recoveredOffset(clock: summer, timestamp: stored(summer, in: zurich)) == 7200)
    }

    @Test func aStartEditedByMinutesIsNotAnOffset() {
        let c = clock(2025, 3, 10, 10, 0)
        let edited = stored(c, in: zurich).addingTimeInterval(7 * 60)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: edited) == nil)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: nil, clockMayBeReadInHostZone: false,
                                          timestamp: edited) == .startChanged)
        let seconds = stored(c, in: zurich).addingTimeInterval(1)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: seconds) == nil)
    }

    /// The accepted risk: an edit of a whole hour looks like another zone's offset.
    @Test func aStartEditedByAWholeHourLooksLikeAnotherOffset() {
        let c = clock(2025, 3, 10, 10, 0)
        let edited = stored(c, in: zurich).addingTimeInterval(-3600)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: edited) == 7200)
    }

    @Test func aDifferenceBeyondFourteenHoursIsNotAnOffset() {
        let c = clock(2025, 3, 10, 10, 0)
        let far = stored(c, in: zurich).addingTimeInterval(-15 * 3600)
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: far) == nil)
    }

    /// A clock time years away (wrong model, or no clock in the bytes) is unreadable data, not
    /// an edited start; a difference beyond 14 h but within a day is still an edited start.
    @Test func aClockFarFromTheStartIsUnreadable() {
        let c = clock(2025, 3, 10, 10, 0)
        let years = stored(clock(2011, 1, 30, 10, 49, 55), in: zurich)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: nil, clockMayBeReadInHostZone: false,
                                          timestamp: years) == .unreadable)
        let twentyHours = stored(c, in: zurich).addingTimeInterval(-20 * 3600)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: nil, clockMayBeReadInHostZone: false,
                                          timestamp: twentyHours) == .startChanged)
        let twoDays = stored(c, in: zurich).addingTimeInterval(48 * 3600)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: nil, clockMayBeReadInHostZone: false,
                                          timestamp: twoDays) == .unreadable)
    }

    @Test func aHostZoneClockIsNoEvidence() {
        let c = clock(2025, 3, 10, 10, 0)
        let timestamp = stored(c, in: zurich)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: 3600, clockMayBeReadInHostZone: true,
                                          timestamp: timestamp) == .hostZoneClock)
        // A computer of such a family with its own zone, different from the device's, is evidence.
        let trip = stored(c, in: bonaire)
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: 3600, clockMayBeReadInHostZone: true,
                                          timestamp: trip) == .recovered(offsetSeconds: -14_400))
        // Other families: the reported offset is not used.
        #expect(ImportZoneReview.evidence(clock: c, reportedOffsetSeconds: 3600, clockMayBeReadInHostZone: false,
                                          timestamp: timestamp) == .recovered(offsetSeconds: 3600))
    }

    // MARK: Verdicts

    @Test func downloadedHereIsConfirmedInSummerAndWinter() {
        let winter = clock(2025, 1, 12, 10, 0)
        let summer = clock(2025, 7, 12, 10, 0)
        #expect(ImportZoneReview.classify(.recovered(offsetSeconds: 3600), timestamp: stored(winter, in: zurich),
                                          deviceZone: zurich, siteZone: nil) == .confirmed(offsetSeconds: 3600))
        #expect(ImportZoneReview.classify(.recovered(offsetSeconds: 7200), timestamp: stored(summer, in: zurich),
                                          deviceZone: zurich, siteZone: nil) == .confirmed(offsetSeconds: 7200))
    }

    @Test func downloadedOnTheTripMatchesTheSitesZone() {
        let c = clock(2025, 3, 10, 10, 0)
        let timestamp = stored(c, in: bonaire)
        let evidence = ImportZoneReview.Evidence.recovered(offsetSeconds: -14_400)
        #expect(ImportZoneReview.classify(evidence, timestamp: timestamp, deviceZone: zurich, siteZone: bonaire)
                == .downloadedAtSite(offsetSeconds: -14_400, siteZoneIdentifier: "America/Kralendijk"))
    }

    @Test func neitherZoneNeedsReview() {
        let c = clock(2025, 3, 10, 10, 0)
        let timestamp = stored(c, in: toronto)
        let evidence = ImportZoneReview.Evidence.recovered(offsetSeconds: -14_400)
        // 10 March 2025: Toronto is already on daylight time (−4 h), like Bonaire all year.
        #expect(ImportZoneReview.recoveredOffset(clock: c, timestamp: timestamp) == -14_400)
        let shown = zurich.secondsFromGMT(for: timestamp)
        #expect(ImportZoneReview.classify(.recovered(offsetSeconds: -18_000), timestamp: timestamp,
                                          deviceZone: zurich, siteZone: bonaire)
                == .needsReview(recoveredOffsetSeconds: -18_000, shownOffsetSeconds: shown))
        #expect(ImportZoneReview.classify(evidence, timestamp: timestamp, deviceZone: zurich, siteZone: nil)
                == .needsReview(recoveredOffsetSeconds: -14_400, shownOffsetSeconds: shown))
    }

    @Test func thisDevicesZoneWinsWhenTheSiteHasTheSameOffset() {
        let c = clock(2025, 3, 10, 10, 0)
        let timestamp = stored(c, in: zurich)
        let evidence = ImportZoneReview.Evidence.recovered(offsetSeconds: 3600)
        #expect(ImportZoneReview.classify(evidence, timestamp: timestamp, deviceZone: zurich, siteZone: zurich)
                == .confirmed(offsetSeconds: 3600))
    }

    /// A clock time in the hour skipped when clocks go forward was stored past the gap; its
    /// recovered offset is the one before the change, which reads it back as recorded.
    @Test func aStartInTheSpringGapNeedsReviewAndReadsBackAsRecorded() throws {
        let c = clock(2025, 3, 30, 2, 30)
        let timestamp = stored(c, in: zurich)
        let offset = try #require(ImportZoneReview.recoveredOffset(clock: c, timestamp: timestamp))
        #expect(offset == 3600)
        #expect(ImportZoneReview.classify(.recovered(offsetSeconds: offset), timestamp: timestamp,
                                          deviceZone: zurich, siteZone: nil)
                == .needsReview(recoveredOffsetSeconds: 3600, shownOffsetSeconds: 7200))
        let readBack = WallClock.components(ofStored: timestamp, offsetSeconds: offset)
        #expect(readBack.hour == 2 && readBack.minute == 30)
    }

    @Test func noEvidenceKeepsTheTimeShown() {
        let timestamp = stored(clock(2025, 7, 12, 10, 0), in: zurich)
        for reason in [ImportZoneReview.Evidence.noRawData, .unknownComputer, .unreadable, .startChanged, .hostZoneClock,
                       .clockNotInData] {
            #expect(ImportZoneReview.classify(reason, timestamp: timestamp, deviceZone: zurich, siteZone: bonaire)
                    == .keepShown(offsetSeconds: 7200, reason: reason), "\(reason)")
        }
    }

    // MARK: Dive computer clock

    private let cancun = TimeZone(identifier: "America/Cancun") ?? .gmt

    /// A computer left on Toronto summer time in Cancún (UTC−5 all year): one hour back.
    @Test func aClockLeftOnHomeTimeIsCorrectedToTheSitesTime() {
        let summer = stored(clock(2026, 7, 17, 10, 28), in: toronto)
        #expect(ImportZoneReview.siteClockCorrection(shownOffsetSeconds: -14_400, siteZone: cancun, timestamp: summer) == -3600)
        // In winter Toronto is on UTC−5 too: nothing to correct.
        let winter = stored(clock(2026, 1, 17, 10, 28), in: toronto)
        #expect(ImportZoneReview.siteClockCorrection(shownOffsetSeconds: -18_000, siteZone: cancun, timestamp: winter) == nil)
    }

    @Test func aHalfHourZoneGivesAHalfHourCorrection() {
        let kolkata = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        let timestamp = stored(clock(2026, 3, 10, 9, 0), in: kolkata)
        #expect(ImportZoneReview.siteClockCorrection(shownOffsetSeconds: 18_000, siteZone: kolkata, timestamp: timestamp) == 1800)
    }

    @Test func applyingTheCorrectionShowsTheSitesLocalTime() throws {
        let dive = Dive(timestamp: stored(clock(2026, 7, 17, 10, 28, 55), in: toronto), importUTCOffsetSeconds: -14_400,
                        importTimeZoneIdentifier: "America/Toronto")
        let correction = try #require(ImportZoneReview.siteClockCorrection(shownOffsetSeconds: -14_400, siteZone: cancun,
                                                                          timestamp: dive.timestamp))
        #expect(dive.applyEditedStart(dive.timestamp.addingTimeInterval(Double(correction))))
        let shown = dive.clockComponents
        #expect(shown.hour == 9 && shown.minute == 28 && shown.second == 55)
        #expect(dive.importUTCOffsetSeconds == -14_400)
    }

    /// Record Time Zones with a clock correction: the older dive gets its zone, then its start
    /// moves once in that zone, and the zone stays the recorded one.
    @Test func recordingWithACorrectionKeepsTheImportZone() throws {
        let dive = Dive(timestamp: stored(clock(2026, 7, 17, 10, 28, 55), in: toronto))
        let verdict = ImportZoneReview.Verdict.confirmed(offsetSeconds: -14_400)
        let proposal = ImportZoneReview.proposal(for: verdict, deviceZone: toronto)
        dive.applyImportTimeZone(offsetSeconds: proposal.offsetSeconds, identifier: proposal.identifier)
        let correction = try #require(ImportZoneReview.siteClockCorrection(shownOffsetSeconds: proposal.offsetSeconds,
                                                                          siteZone: cancun, timestamp: dive.timestamp))
        #expect(dive.applyEditedStart(dive.timestamp.addingTimeInterval(Double(correction))))
        #expect(dive.importUTCOffsetSeconds == -14_400 && dive.importTimeZoneIdentifier == "America/Toronto")
        let shown = dive.clockComponents
        #expect(shown.hour == 9 && shown.minute == 28 && shown.second == 55)
    }

    // MARK: Proposals

    @Test func proposalsRecordTheZoneOnlyWhenItIsKnown() {
        #expect(ImportZoneReview.proposal(for: .confirmed(offsetSeconds: 3600), deviceZone: zurich)
                == (3600, "Europe/Zurich"))
        #expect(ImportZoneReview.proposal(for: .downloadedAtSite(offsetSeconds: -14_400, siteZoneIdentifier: "America/Kralendijk"),
                                          deviceZone: zurich) == (-14_400, "America/Kralendijk"))
        let review = ImportZoneReview.Verdict.needsReview(recoveredOffsetSeconds: -18_000, shownOffsetSeconds: 3600)
        let computerTime = ImportZoneReview.proposal(for: review, deviceZone: zurich)
        #expect(computerTime.offsetSeconds == -18_000 && computerTime.identifier == nil)
        #expect(ImportZoneReview.proposal(for: .keepShown(offsetSeconds: 3600, reason: .noRawData), deviceZone: zurich)
                == (3600, "Europe/Zurich"))
    }

    /// Applying a confirmed or kept proposal never changes the time a dive shows on this device.
    @Test func applyingAKeptProposalShowsTheSameTime() {
        let c = clock(2025, 7, 12, 10, 0)
        let dive = Dive(timestamp: stored(c, in: zurich))
        let proposal = ImportZoneReview.proposal(for: .keepShown(offsetSeconds: 7200, reason: .noRawData), deviceZone: zurich)
        dive.applyImportTimeZone(offsetSeconds: proposal.offsetSeconds, identifier: proposal.identifier)
        #expect(dive.timestamp == stored(c, in: zurich))
        let shown = dive.clockComponents
        #expect(shown.hour == 10 && shown.minute == 0 && shown.day == 12)
    }

    // MARK: Reader

    @Test func readerEvidenceWithoutUsableRawBytes() {
        let timestamp = stored(clock(2025, 3, 10, 10, 0), in: zurich)
        let perdix = ImportZoneReviewReader.ComputerIdentity(family: .shearwaterPetrel, modelID: 0)
        #expect(ImportZoneReviewReader.evidence(raw: nil, timestamp: timestamp, computers: [perdix]) == .noRawData)
        #expect(ImportZoneReviewReader.evidence(raw: Data([1, 2, 3]), timestamp: timestamp, computers: []) == .unknownComputer)
        #expect(ImportZoneReviewReader.evidence(raw: Data([1, 2, 3]), timestamp: timestamp, computers: [perdix]) == .unreadable)
        // An EON Steel file as MacDive stores it: no download prefix, so no clock time in the bytes.
        let eonSteel = ImportZoneReviewReader.ComputerIdentity(family: .suuntoEonSteel, modelID: 0)
        let bareFile = Data("SBEM".utf8) + Data(repeating: 0, count: 60)
        #expect(ImportZoneReviewReader.evidence(raw: bareFile, timestamp: timestamp, computers: [eonSteel]) == .clockNotInData)
    }

    @Test func identitiesMatchBySerialThenByName() {
        let perdix = ImportZoneReviewReader.ComputerIdentity(family: .shearwaterPetrel, modelID: 11)
        let teric = ImportZoneReviewReader.ComputerIdentity(family: .shearwaterPetrel, modelID: 8)
        let identities = ImportZoneReviewReader.ComputerIdentities(bySerial: ["0001a2b3": [perdix]],
                                                                    byName: ["shearwater teric": [teric]])
        #expect(identities.candidates(serial: " 0001A2B3 ", name: "Shearwater Teric") == [perdix])
        #expect(identities.candidates(serial: nil, name: "Shearwater Teric") == [teric])
        #expect(identities.candidates(serial: "ffff0000", name: "Other") == [])
        // A computer this logbook never downloaded (a dive migrated from MacDive): the catalog.
        #expect(identities.candidates(serial: "ffff0000", name: "Shearwater Perdix 2")
                == [ImportZoneReviewReader.ComputerIdentity(family: .shearwaterPetrel, modelID: 11)])
        // Names compare ignoring case, and only that: a missing brand is not guessed.
        #expect(identities.candidates(serial: nil, name: " SHEARWATER teric ") == [teric])
        #expect(identities.candidates(serial: nil, name: "shearwater PERDIX 2")
                == [ImportZoneReviewReader.ComputerIdentity(family: .shearwaterPetrel, modelID: 11)])
        #expect(identities.candidates(serial: nil, name: "Perdix 2") == [])
    }

    @Test func readerListsOnlyDivesWithoutAnOffset() async throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let manual = Dive(timestamp: stored(clock(2025, 3, 10, 10, 0), in: zurich))
        let unknown = Dive(timestamp: stored(clock(2025, 3, 11, 10, 0), in: zurich))
        unknown.rawDiveComputerData = Data([1, 2, 3])
        unknown.computerSerialNumber = "ffff0000"
        unknown.computerName = "Unknown Computer"   // not a catalog name (`Dive.init` defaults to one)
        let recorded = Dive(timestamp: stored(clock(2025, 3, 12, 10, 0), in: zurich), importUTCOffsetSeconds: 3600)
        let context = container.mainContext
        [manual, unknown, recorded].forEach { context.insert($0) }
        try context.save()

        let result = try #require(await ImportZoneReviewReader.read(container: container, identities: .init(),
                                                                   progress: { _, _ in }))
        #expect(result.skipped == 0)
        #expect(result.candidates.map(\.id) == [unknown.id, manual.id])
        #expect(result.candidates.map(\.evidence) == [.unknownComputer, .noRawData])
        withExtendedLifetime(container) {}
    }

    @Test func readerTakesTheSiteDetailsEntryThenExitPosition() async throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let entry = Dive(timestamp: stored(clock(2025, 3, 10, 10, 0), in: zurich))
        entry.siteLatitude = 12.1
        entry.siteLongitude = -68.2
        entry.exitLatitude = 12.3
        entry.exitLongitude = -68.4
        let exitOnly = Dive(timestamp: stored(clock(2025, 3, 11, 10, 0), in: zurich))
        exitOnly.exitLatitude = 12.3
        exitOnly.exitLongitude = -68.4
        let none = Dive(timestamp: stored(clock(2025, 3, 12, 10, 0), in: zurich))
        let context = container.mainContext
        [entry, exitOnly, none].forEach { context.insert($0) }
        try context.save()

        let result = try #require(await ImportZoneReviewReader.read(container: container, identities: .init(),
                                                                   progress: { _, _ in }))
        let byID = Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.id, $0) })
        #expect(byID[entry.id]?.latitude == 12.1 && byID[entry.id]?.longitude == -68.2)
        #expect(byID[exitOnly.id]?.latitude == 12.3 && byID[exitOnly.id]?.longitude == -68.4)
        #expect(byID[none.id]?.latitude == nil && byID[none.id]?.longitude == nil)
        withExtendedLifetime(container) {}
    }

    // MARK: MacDive export

    private func key(_ timestamp: Date, depth: Double = 18.4, duration: Double = 2_700, serial: String = "",
                     id: UUID = UUID()) -> ImportZoneReview.ExportMatchKey {
        .init(id: id, timestamp: timestamp, maxDepthMeters: depth, durationSeconds: duration, serial: serial)
    }

    private func exportDive(_ components: DateComponents, depth: Double = 18.4, duration: Double = 2_700,
                            serial: String = "") -> ImportZoneReview.ExportDive {
        .init(clockAsUTC: WallClock.utcCalendar.date(from: components) ?? .distantPast,
              maxDepthMeters: depth, durationSeconds: duration, serial: serial)
    }

    @Test func anExportDiveGivesTheOffsetMacDiveShowedTheDiveIn() {
        // Migrated on a Toronto Mac; MacDive showed the dive in Zurich time.
        let dive = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        let matches = ImportZoneReview.matchExport([dive], to: [exportDive(clock(2025, 7, 10, 10, 0))])
        #expect(matches == [dive.id: 7200])
    }

    @Test func exportSecondsAreToleratedButNotOtherDifferences() {
        let timestamp = stored(clock(2025, 7, 10, 10, 0, 40), in: zurich)
        // The export's whole minutes: 40 s off a quarter-hour offset.
        #expect(ImportZoneReview.exportOffset(clockAsUTC: WallClock.utcCalendar.date(from: clock(2025, 7, 10, 10, 0)) ?? .distantPast,
                                              timestamp: timestamp) == 7200)
        // Seven minutes off: not a time zone.
        #expect(ImportZoneReview.exportOffset(clockAsUTC: WallClock.utcCalendar.date(from: clock(2025, 7, 10, 10, 7)) ?? .distantPast,
                                              timestamp: timestamp) == nil)
        // Beyond 14 h.
        #expect(ImportZoneReview.exportOffset(clockAsUTC: timestamp.addingTimeInterval(15 * 3600), timestamp: timestamp) == nil)
    }

    @Test func depthDurationAndSerialMustAgree() {
        let timestamp = stored(clock(2025, 7, 10, 10, 0), in: zurich)
        let dive = key(timestamp, serial: "A1B2")
        let c = clock(2025, 7, 10, 10, 0)
        #expect(ImportZoneReview.exportOffset(of: dive, in: exportDive(c, depth: 20.0, serial: "A1B2")) == nil)
        #expect(ImportZoneReview.exportOffset(of: dive, in: exportDive(c, duration: 3_000, serial: "A1B2")) == nil)
        #expect(ImportZoneReview.exportOffset(of: dive, in: exportDive(c, serial: "FFFF")) == nil)
        #expect(ImportZoneReview.exportOffset(of: dive, in: exportDive(c, depth: 18.9, duration: 2_760, serial: "a1b2")) == 7200)
        // A serial on one side only is not a mismatch.
        #expect(ImportZoneReview.exportOffset(of: dive, in: exportDive(c)) == 7200)
    }

    @Test func aDiveThatCouldBeEitherOfTwoIsNotMatched() {
        let first = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        // Two export dives the same day, an hour apart, that both fit the dive.
        #expect(ImportZoneReview.matchExport([first], to: [exportDive(clock(2025, 7, 10, 10, 0)),
                                                           exportDive(clock(2025, 7, 10, 11, 0))]).isEmpty)
        // Two dives that both fit one export dive.
        let second = key(stored(clock(2025, 7, 10, 11, 0), in: zurich))
        #expect(ImportZoneReview.matchExport([first, second], to: [exportDive(clock(2025, 7, 10, 10, 0))]).isEmpty)
    }

    @Test func aRecordedDiveStillClaimsItsExportDive() {
        let reviewed = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        let recorded = key(stored(clock(2025, 7, 10, 11, 0), in: zurich))
        let export = [exportDive(clock(2025, 7, 10, 10, 0))]
        #expect(ImportZoneReview.matchExport([reviewed], to: export) == [reviewed.id: 7200])
        #expect(ImportZoneReview.matchExport([reviewed], recorded: [recorded], to: export).isEmpty)
    }

    @Test func exportDivesNearMidnightAreFound() {
        // 23:30 in Bonaire is 03:30 UTC the next day.
        let dive = key(stored(clock(2025, 3, 10, 23, 30), in: bonaire))
        #expect(ImportZoneReview.matchExport([dive], to: [exportDive(clock(2025, 3, 10, 23, 30))]) == [dive.id: -14_400])
    }

    @Test func copiesOfOneDiveAllGetTheirOffset() {
        // The same dive twice in the export and twice here (a logbook holding a duplicate).
        let first = key(stored(clock(2025, 7, 10, 10, 0), in: zurich), serial: "A1B2")
        let copy = key(stored(clock(2025, 7, 10, 10, 0), in: zurich), serial: "A1B2")
        let export = [exportDive(clock(2025, 7, 10, 10, 0), serial: "A1B2"),
                      exportDive(clock(2025, 7, 10, 10, 0), serial: "A1B2")]
        #expect(ImportZoneReview.matchExport([first, copy], to: export) == [first.id: 7200, copy.id: 7200])
    }

    @Test func macDivesLongerExportDurationStillMatches() {
        // MacDive's export can give a computer's dives 180 s more than its database.
        let dive = key(stored(clock(2025, 7, 10, 10, 0), in: zurich), duration: 1_940)
        #expect(ImportZoneReview.matchExport([dive], to: [exportDive(clock(2025, 7, 10, 10, 0), duration: 2_120)])
                == [dive.id: 7200])
    }

    @Test func aLookAlikeAtAnotherOffsetLeavesTheDiveOut() {
        // The dive's own export dive is just outside the match tolerances (1.6 m deeper); a
        // similar dive of the next day fits, 14 h away. The look-alike margin sees both and refuses.
        let dive = key(stored(clock(2025, 5, 14, 8, 10), in: toronto), depth: 22.0, duration: 2_400)
        let own = exportDive(clock(2025, 5, 14, 8, 10), depth: 23.6, duration: 2_400)
        let nextDay = exportDive(clock(2025, 5, 15, 2, 11), depth: 22.5, duration: 2_490)
        #expect(ImportZoneReview.exportOffset(of: dive, in: nextDay) != nil)
        #expect(ImportZoneReview.matchExport([dive], to: [own, nextDay]).isEmpty)
        // Without its own look-alike, the dive would have taken the wrong one.
        #expect(ImportZoneReview.matchExport([dive], to: [nextDay]).count == 1)
    }

    @Test func exportReaderReadsCanadianUnitsAsFeet() throws {
        let xml = """
        <dives><units>Canadian</units><dive><date>2025-07-10 10:00:00</date><maxDepth>47.00</maxDepth><duration>1860</duration></dive></dives>
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("macdive-canadian-\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let dive = try #require(try MacDiveExportReader.read(url: url)?.first)
        #expect(abs(dive.maxDepthMeters - 47 / 3.28084) < 0.0001)
    }

    @Test func aRecordedCopyWithTheSameOffsetLetsTheDiveMatch() {
        // The same dive already recorded (e.g. re-downloaded over Bluetooth) claims the export
        // dive at the same offset: no conflict.
        let reviewed = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        let recordedCopy = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        #expect(ImportZoneReview.matchExport([reviewed], recorded: [recordedCopy], to: [exportDive(clock(2025, 7, 10, 10, 0))])
                == [reviewed.id: 7200])
    }

    @Test func aDiveLeftOutListsItsCandidateOffsets() {
        let dive = key(stored(clock(2025, 7, 10, 10, 0), in: zurich))
        let comparison = ImportZoneReview.compareWithExport([dive], to: [exportDive(clock(2025, 7, 10, 10, 0)),
                                                                         exportDive(clock(2025, 7, 10, 11, 0))])
        #expect(comparison.matches.isEmpty)
        #expect(comparison.leftOut[dive.id] == [7200, 10_800])
    }

    @Test func theRawClockOrTheSiteZonePicksOneCandidate() {
        let timestamp = stored(clock(2025, 7, 10, 10, 0), in: zurich)
        let candidates: Set<Int> = [7200, 10_800]
        // The raw clock gives one candidate.
        #expect(ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: .recovered(offsetSeconds: 7200),
                                                       siteZone: nil, timestamp: timestamp) == 7200)
        // The site's zone (Zurich, +2 h in July) gives one.
        #expect(ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: .noRawData,
                                                       siteZone: zurich, timestamp: timestamp) == 7200)
        // Both agree.
        #expect(ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: .recovered(offsetSeconds: 7200),
                                                       siteZone: zurich, timestamp: timestamp) == 7200)
        // They disagree: nothing is picked.
        #expect(ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: .recovered(offsetSeconds: 10_800),
                                                       siteZone: zurich, timestamp: timestamp) == nil)
        // Neither is a candidate.
        #expect(ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: .recovered(offsetSeconds: 0),
                                                       siteZone: toronto, timestamp: timestamp) == nil)
    }

    @Test func exportReaderRefusesAFileCutShort() throws {
        let xml = "<dives><units>Metric</units><dive><date>2025-07-10 10:00:00</date><maxDepth>18</maxDepth><duration>2700</duration></dive><dive><date>2025-07-11"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("macdive-cut-\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: MacDiveExportReader.Failure.incomplete) { try MacDiveExportReader.read(url: url) }
    }

    @Test func aMatchedDiveIsRecordedWithItsOffsetOnly() {
        let proposal = ImportZoneReview.proposal(for: .matchesExport(offsetSeconds: 7200), deviceZone: toronto)
        #expect(proposal.offsetSeconds == 7200 && proposal.identifier == nil)
    }

    @Test func exportReaderReadsTopLevelDivesAndUnits() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <dives>
            <units>Imperial</units>
            <dive>
                <date>2025-07-10 10:00:00</date>
                <serial> A1B2 </serial>
                <maxDepth>60.0</maxDepth>
                <duration>2700.5</duration>
                <gases><gas><duration>99</duration></gas></gases>
                <samples><sample><time>0</time><depth>1.0</depth></sample></samples>
            </dive>
            <dive>
                <date>not a date</date>
                <maxDepth>10</maxDepth>
                <duration>600</duration>
            </dive>
        </dives>
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("macdive-export-\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let dives = try #require(try MacDiveExportReader.read(url: url))
        #expect(dives.count == 1)
        let dive = try #require(dives.first)
        #expect(dive.clockAsUTC == WallClock.utcCalendar.date(from: clock(2025, 7, 10, 10, 0)))
        #expect(abs(dive.maxDepthMeters - 60.0 / 3.28084) < 0.0001)
        #expect(dive.durationSeconds == 2700.5)   // the dive's own duration, not a gas's
        #expect(dive.serial == "A1B2")
    }

    @Test func exportReaderRefusesOtherXML() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-macdive-\(UUID().uuidString).xml")
        try Data("<uddf><dive/></uddf>".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: MacDiveExportReader.Failure.notMacDiveExport) { try MacDiveExportReader.read(url: url) }
    }

    @Test func readerGivesExportKeysAndMarksMacDiveImports() async throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let macDive = Dive(timestamp: stored(clock(2025, 7, 10, 10, 0), in: zurich), maxDepth: 60, duration: 45,
                           sourceImport: "MacDive")
        macDive.importDistanceUnit = "feet"
        macDive.setDuration(seconds: 2_690)
        macDive.computerSerialNumber = "A1B2"
        let manual = Dive(timestamp: stored(clock(2025, 7, 11, 10, 0), in: zurich), sourceImport: "Manual")
        let recorded = Dive(timestamp: stored(clock(2025, 7, 12, 10, 0), in: zurich), sourceImport: "MacDive",
                            importUTCOffsetSeconds: 7200)
        let context = container.mainContext
        [macDive, manual, recorded].forEach { context.insert($0) }
        try context.save()

        let result = try #require(await ImportZoneReviewReader.read(container: container, identities: .init(),
                                                                   progress: { _, _ in }))
        let byID = Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.id, $0) })
        let key = try #require(byID[macDive.id]?.exportKey)
        #expect(abs(key.maxDepthMeters - 60 / 3.28084) < 0.0001)
        #expect(key.durationSeconds == 2_690 && key.serial == "A1B2")
        #expect(byID[macDive.id]?.isMacDiveImport == true)
        // Every dive claims the export dives it resembles; only MacDive imports get an offset.
        #expect(byID[manual.id]?.exportKey != nil && byID[manual.id]?.isMacDiveImport == false)
        let recordedKeys = try #require(await ImportZoneReviewReader.recordedKeys(container: container))
        #expect(recordedKeys.map(\.id) == [recorded.id])
        withExtendedLifetime(container) {}
    }

    @Test func aSecondExportReplacesTheFirstOnesMatches() async throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let dive = Dive(timestamp: stored(clock(2025, 7, 10, 10, 0), in: zurich), maxDepth: 18.4, duration: 45,
                        sourceImport: "MacDive")
        container.mainContext.insert(dive)
        try container.mainContext.save()

        func file(_ date: String) throws -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("macdive-\(UUID().uuidString).xml")
            try Data("<dives><units>Metric</units><dive><date>\(date)</date><maxDepth>18.4</maxDepth><duration>2700</duration></dive></dives>".utf8)
                .write(to: url)
            return url
        }
        let matching = try file("2025-07-10 10:00:00")
        let other = try file("2024-01-02 09:00:00")
        defer {
            try? FileManager.default.removeItem(at: matching)
            try? FileManager.default.removeItem(at: other)
        }
        let model = ImportZoneReviewModel()
        func settle() async {
            for _ in 0..<200 where !model.canAct { try? await Task.sleep(for: .milliseconds(25)) }
        }
        model.read(container: container, identities: .init())
        await settle()
        #expect(model.entries.first?.group == .keepShown)

        model.addExport(url: matching, container: container)
        await settle()
        #expect(model.entries.first?.group == .macDiveExport)

        model.addExport(url: other, container: container)
        await settle()
        #expect(model.entries.first?.group == .keepShown)
        #expect(model.exportResult == .matched(exportDives: 1, checked: 1, matched: 0))
        withExtendedLifetime(container) {}
    }

    /// A container with one dive imported from MacDive, and a MacDive export file matching it.
    private func macDiveLogbookAndExport() throws -> (ModelContainer, Dive, URL) {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let dive = Dive(timestamp: stored(clock(2025, 7, 10, 10, 0), in: zurich), maxDepth: 18.4, duration: 45,
                        sourceImport: "MacDive")
        container.mainContext.insert(dive)
        try container.mainContext.save()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("macdive-\(UUID().uuidString).xml")
        try Data("<dives><units>Metric</units><dive><date>2025-07-10 10:00:00</date><maxDepth>18.4</maxDepth><duration>2700</duration></dive></dives>".utf8)
            .write(to: url)
        return (container, dive, url)
    }

    private func settle(_ model: ImportZoneReviewModel) async {
        for _ in 0..<200 where !model.canAct { try? await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func aNewReviewWithAnExportLoadedKeepsItsMatches() async throws {
        let (container, _, url) = try macDiveLogbookAndExport()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ImportZoneReviewModel()
        model.read(container: container, identities: .init())
        await settle(model)
        model.addExport(url: url, container: container)
        await settle(model)
        #expect(model.entries.first?.group == .macDiveExport)

        // Reviewing again re-reads the dives and their claimants, and matches them again.
        model.read(container: container, identities: .init())
        await settle(model)
        #expect(model.phase == .ready)
        #expect(model.entries.first?.group == .macDiveExport)
        #expect(model.exportResult == .matched(exportDives: 1, checked: 1, matched: 1))
        withExtendedLifetime(container) {}
    }

    @Test func aStoppedReviewIsNotReportedAsFailed() async throws {
        let (container, _, url) = try macDiveLogbookAndExport()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = ImportZoneReviewModel()
        model.read(container: container, identities: .init())
        await settle(model)
        model.addExport(url: url, container: container)
        await settle(model)

        // Stopped (iOS backgrounding) while it reads: the page returns to the start, not "failed".
        model.read(container: container, identities: .init())
        model.stopReadingOrLookup()
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.phase == .idle)
        withExtendedLifetime(container) {}
    }

    /// A dive downloaded at home (no zone yet) whose photos, by the same home clock, are placed
    /// 5 min into it; recording its zone with a +1 h clock correction must keep them there when
    /// the diver chooses Move Photos with the Dive (a tester's case: they fell before the dive).
    @Test func aClockCorrectionKeepsThePhotosInPlace() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let start = stored(clock(2025, 3, 6, 9, 44), in: toronto)
        let dive = Dive(timestamp: start, duration: 34)
        let photo = DivePhoto()
        photo.captureDate = start.addingTimeInterval(300)
        photo.importUTCOffsetSeconds = -18_000
        container.mainContext.insert(dive)
        container.mainContext.insert(photo)
        photo.attach(to: dive)

        func position() -> Double? {
            PhotoTiming.timelineOffset(storedCapture: photo.captureDate ?? .distantPast, captureOffset: photo.importUTCOffsetSeconds,
                                       diveStart: dive.timestamp, diveImportOffset: dive.importUTCOffsetSeconds)
                .map { $0 + photo.clockAdjustmentSeconds }
        }
        #expect(position() == 300)

        // The photo question counts it: the zone alone would not move it, the correction does.
        #expect(dive.photoCorrections(forImportOffset: -18_000).isEmpty)
        #expect(dive.photoCorrections(forImportOffset: -18_000, startShift: 3600) == [photo.id: 3600])

        // Record Time Zones with the correction and Move Photos with the Dive (the step it runs).
        #expect(dive.recordReviewedZone(offsetSeconds: -18_000, identifier: "America/Toronto",
                                        clockCorrection: 3600, movePhotos: true))
        #expect(position() == 300)
        withExtendedLifetime(container) {}
    }

    /// The same with a photo placed by stored moments (no offset of its own) next to one placed
    /// by clock time, and a correction across the spring daylight-saving change (Toronto, 9 March
    /// 2025: 01:30 EST + 2 h is 03:30 EDT, one hour later in UTC, at the new offset): both keep
    /// their place exactly.
    @Test func aCorrectionAcrossDaylightSavingKeepsEveryPhotoInPlace() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let start = stored(clock(2025, 3, 9, 1, 30), in: toronto)
        let dive = Dive(timestamp: start, duration: 40)
        let byClock = DivePhoto()
        byClock.captureDate = start.addingTimeInterval(300)
        byClock.importUTCOffsetSeconds = -18_000
        let byMoment = DivePhoto()
        byMoment.captureDate = start.addingTimeInterval(600)
        container.mainContext.insert(dive)
        [byClock, byMoment].forEach {
            container.mainContext.insert($0)
            $0.attach(to: dive)
        }
        func position(_ photo: DivePhoto) -> Double? {
            PhotoTiming.timelineOffset(storedCapture: photo.captureDate ?? .distantPast, captureOffset: photo.importUTCOffsetSeconds,
                                       diveStart: dive.timestamp, diveImportOffset: dive.importUTCOffsetSeconds)
                .map { $0 + photo.clockAdjustmentSeconds }
        }
        let before = (position(byClock), position(byMoment))
        // The question sees both photos move.
        #expect(dive.photoCorrections(forImportOffset: -18_000, startShift: 7200).count == 2)

        #expect(dive.recordReviewedZone(offsetSeconds: -18_000, identifier: "America/Toronto",
                                        clockCorrection: 7200, movePhotos: true))
        #expect(dive.importUTCOffsetSeconds == -14_400)                      // EDT after the change
        #expect(dive.timestamp == start.addingTimeInterval(3600))           // one hour later in UTC
        #expect(position(byClock) == before.0)
        #expect(position(byMoment) == before.1)
        withExtendedLifetime(container) {}
    }

    /// Keep Photos' Camera Time: the photos keep their camera time, so a corrected start moves
    /// them on the profile (5 min into the dive becomes 55 min before it), as in the editor.
    @Test func keepingTheCameraTimeLeavesThePhotosWhereTheCameraPutThem() throws {
        let container = try ModelContainer(for: Schema(BlueDiveApp.appModelTypes),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                              cloudKitDatabase: .none))
        let start = stored(clock(2025, 3, 6, 9, 44), in: toronto)
        let dive = Dive(timestamp: start, duration: 34)
        let photo = DivePhoto()
        photo.captureDate = start.addingTimeInterval(300)
        photo.importUTCOffsetSeconds = -18_000
        container.mainContext.insert(dive)
        container.mainContext.insert(photo)
        photo.attach(to: dive)

        #expect(dive.recordReviewedZone(offsetSeconds: -18_000, identifier: "America/Toronto",
                                        clockCorrection: 3600, movePhotos: false))
        #expect(photo.clockAdjustmentSeconds == 0)
        #expect(PhotoTiming.timelineOffset(storedCapture: photo.captureDate ?? .distantPast, captureOffset: -18_000,
                                           diveStart: dive.timestamp, diveImportOffset: dive.importUTCOffsetSeconds) == -3300)
        withExtendedLifetime(container) {}
    }
}
