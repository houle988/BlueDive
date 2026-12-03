import Foundation

/// The rules of Review Older Dive Times (Settings → Data Management): which import time zone to
/// propose for a dive saved before `Dive.importUTCOffsetSeconds` existed, and the clock correction
/// it may also take (`siteClockCorrection`). Nothing here writes to a dive; the diver confirms each
/// proposal, and `timestamp` changes only through a correction the diver includes.
///
/// A dive downloaded over Bluetooth keeps the computer's raw bytes. Parsed again, they give the
/// clock time the computer recorded; `timestamp` is that clock time read in the zone of the
/// device that downloaded it, so the difference between the two is exactly the offset that
/// device used (`recoveredOffset`). It is a fact, not an estimate — unless the start was edited
/// after the download, which is why a recovered offset that matches neither this device's zone
/// nor the dive site's is only proposed for review. A dive without raw bytes (file imports,
/// manual dives) can only keep the time it shows today: the device's current zone.
nonisolated enum ImportZoneReview {

    /// What the dive's stored data says about the zone it was downloaded in.
    enum Evidence: Sendable, Hashable {
        /// The offset the downloading device used, from the raw bytes' clock time.
        case recovered(offsetSeconds: Int)
        /// No raw bytes: a file import or a manual dive.
        case noRawData
        /// Raw bytes from a computer this logbook has no family and model for.
        case unknownComputer
        /// Raw bytes the parser could not read, or whose clock time is more than a day from the
        /// stored start (`maximumClockDifference`): not this dive's clock.
        case unreadable
        /// The raw clock time and `timestamp` differ by something that is not a time zone
        /// offset: the start was edited after the download.
        case startChanged
        /// Raw bytes that do not carry the dive's clock time at all: a Suunto EON Steel family
        /// dive file stored without its download's timestamp (MacDive's copy;
        /// `DiveParser.clockMissingFromData`).
        case clockNotInData
        /// A computer whose parser reads its clock in the device's current zone (Uwatec Smart,
        /// Halcyon Symbios, DiveSystem iDive without a zone of their own): the clock time
        /// matches this device by construction, which proves nothing.
        case hostZoneClock
    }

    /// How a dive matched its MacDive export dive.
    enum ExportConfirmation: Sendable, Hashable {
        /// One export dive (or copies of it) matches the dive alone.
        case exportAlone
        /// Several export dives could be the dive; its raw dive computer clock gives one of them.
        case diveComputer
        /// Several export dives could be the dive; its dive site's zone gives one of them.
        case diveSite
    }

    /// The proposal for one dive.
    enum Verdict: Sendable, Hashable {
        /// The recovered offset is this device's zone's at the dive: it was downloaded here,
        /// and recording the zone changes nothing on screen.
        case confirmed(offsetSeconds: Int)
        /// The recovered offset is the dive site's zone's at the dive: it was downloaded on the
        /// trip; recording it shows the computer's time again.
        case downloadedAtSite(offsetSeconds: Int, siteZoneIdentifier: String)
        /// The recovered offset matches neither: downloaded somewhere else, or the start was
        /// edited by a whole number of quarter hours. The diver decides.
        case needsReview(recoveredOffsetSeconds: Int, shownOffsetSeconds: Int)
        /// No evidence: keep the time shown today (the device's current zone at the dive).
        case keepShown(offsetSeconds: Int, reason: Evidence)
        /// A dive imported from MacDive whose date in the diver's MacDive XML export is its
        /// stored start read with this offset (`matchExport`): recording it shows MacDive's time.
        case matchesExport(offsetSeconds: Int, confirmedBy: ExportConfirmation = .exportAlone)
    }

    /// The offset turning `timestamp` back into `clock` (the raw bytes' clock time): the clock
    /// time read as UTC minus `timestamp`. Nil when the difference is not a time zone offset
    /// (`Dive.validatedImportOffset`, whole quarter hours to the second), e.g. an edited start.
    static func recoveredOffset(clock: DateComponents, timestamp: Date) -> Int? {
        guard let clockAsUTC = WallClock.utcCalendar.date(from: clock) else { return nil }
        let difference = clockAsUTC.timeIntervalSince(timestamp)
        let rounded = difference.rounded()
        guard abs(difference - rounded) < 0.5, abs(rounded) <= Double(Int32.max),
              let seconds = Int(exactly: rounded) else { return nil }
        return Dive.validatedImportOffset(seconds)
    }

    /// A raw clock time further than this from the stored start is not the same dive's clock
    /// (bytes decoded with the wrong model, or a format whose clock is not in the bytes): no edit
    /// or time zone explains it.
    static let maximumClockDifference: TimeInterval = 24 * 3600

    /// The evidence from a dive's parsed clock time. `reportedOffsetSeconds` is the offset the
    /// parser reported with it, and `clockMayBeReadInHostZone` whether the computer's family
    /// may read its clock in the device's zone (`DiveParser.clockMayBeReadInHostZone`).
    static func evidence(clock: DateComponents, reportedOffsetSeconds: Int?,
                         clockMayBeReadInHostZone: Bool, timestamp: Date) -> Evidence {
        guard let clockAsUTC = WallClock.utcCalendar.date(from: clock),
              abs(clockAsUTC.timeIntervalSince(timestamp)) <= maximumClockDifference else { return .unreadable }
        guard let offset = recoveredOffset(clock: clock, timestamp: timestamp) else { return .startChanged }
        if clockMayBeReadInHostZone, reportedOffsetSeconds == offset { return .hostZoneClock }
        return .recovered(offsetSeconds: offset)
    }

    /// The verdict for a dive stored at `timestamp`, read on a device in `deviceZone`, with the
    /// dive site's zone when it was looked up. Nil when not even the device's offset can be
    /// stored (outside `Dive.validImportOffsetSeconds`).
    static func classify(_ evidence: Evidence, timestamp: Date, deviceZone: TimeZone,
                         siteZone: TimeZone?) -> Verdict? {
        guard let shown = Dive.importOffset(of: deviceZone, at: timestamp) else { return nil }
        guard case .recovered(let offset) = evidence else {
            return .keepShown(offsetSeconds: shown, reason: evidence)
        }
        if offset == shown { return .confirmed(offsetSeconds: offset) }
        if let siteZone, siteZone.secondsFromGMT(for: timestamp) == offset {
            return .downloadedAtSite(offsetSeconds: offset, siteZoneIdentifier: siteZone.identifier)
        }
        return .needsReview(recoveredOffsetSeconds: offset, shownOffsetSeconds: shown)
    }

    /// The change to a dive's start that makes it show the dive site's local time, when the time
    /// it shows (read with `shownOffsetSeconds`) is not in the site's zone at the dive: the dive
    /// computer's clock was probably left on another zone (e.g. home time on a trip). Nil when the
    /// site's offset is the shown one, or the difference is not whole quarter hours within 14 h.
    /// A suggestion only: the diver confirms each correction, which edits the start time.
    static func siteClockCorrection(shownOffsetSeconds: Int, siteZone: TimeZone, timestamp: Date) -> Int? {
        let difference = siteZone.secondsFromGMT(for: timestamp) - shownOffsetSeconds
        guard difference != 0, abs(difference) <= 14 * 3600, difference % 900 == 0 else { return nil }
        return difference
    }

    /// The offset and zone to record for a verdict. A dive to review gets its recovered offset
    /// with no zone name (the zone it was downloaded in is unknown; the editor then shows the
    /// recorded offset read-only).
    static func proposal(for verdict: Verdict, deviceZone: TimeZone) -> (offsetSeconds: Int, identifier: String?) {
        switch verdict {
        case .confirmed(let offset):
            return (offset, deviceZone.identifier)
        case .downloadedAtSite(let offset, let identifier):
            return (offset, identifier)
        case .needsReview(let recovered, _):
            return (recovered, nil)
        case .keepShown(let offset, _):
            return (offset, deviceZone.identifier)
        case .matchesExport(let offset, _):
            // MacDive's export carries no zone, only the clock time: the offset alone.
            return (offset, nil)
        }
    }

    // MARK: MacDive export

    /// One dive of a MacDive XML export (`MacDiveExportReader`): its `<date>`, the clock time
    /// MacDive showed (in the dive's own MacDive zone), read as UTC; depth in metres, duration in
    /// seconds and the computer's serial, to tell it from the other dives of the day.
    struct ExportDive: Sendable, Hashable {
        let clockAsUTC: Date
        let maxDepthMeters: Double
        let durationSeconds: Double
        let serial: String
    }

    /// What a dive imported from MacDive is matched on: its stored start, depth in metres,
    /// duration in seconds and computer serial.
    struct ExportMatchKey: Sendable, Hashable {
        let id: UUID
        let timestamp: Date
        let maxDepthMeters: Double
        let durationSeconds: Double
        let serial: String
    }

    /// The export's clock time may lack the stored start's seconds (an older migration wrote
    /// whole minutes): an offset is whole quarter hours to within this.
    static let exportClockTolerance: TimeInterval = 60
    /// A dive is matched when an export dive's depth and duration agree to within these. The
    /// duration allows for MacDive's export adding a few minutes to some computers' dives
    /// (180 s on a tester's logbook, against the database's `ZTOTALDURATION` the migration
    /// script writes).
    static let exportDepthTolerance = 1.0
    static let exportDurationTolerance: TimeInterval = 240
    /// The margin: every export dive within these of the dive (a look-alike) must give the
    /// same offset, or the dive is left out. Without it, a dive whose own export dive falls just
    /// outside the match tolerances could take a similar dive of the next day (on a tester's
    /// logbook, one 14 h away).
    static let exportLookAlikeDepthTolerance = 2.0
    static let exportLookAlikeDurationTolerance: TimeInterval = 600

    /// The offset reading `timestamp` as the export's clock time, when the two differ by whole
    /// quarter hours within 14 h (to within `exportClockTolerance`).
    static func exportOffset(clockAsUTC: Date, timestamp: Date) -> Int? {
        let difference = clockAsUTC.timeIntervalSince(timestamp)
        guard difference.isFinite, abs(difference) <= 14 * 3600 + exportClockTolerance else { return nil }
        let quarterHours = (difference / 900).rounded() * 900
        guard abs(difference - quarterHours) <= exportClockTolerance,
              let seconds = Int(exactly: quarterHours) else { return nil }
        return Dive.validatedImportOffset(seconds)
    }

    /// Whether an export dive can be `dive`: an offset (`exportOffset`), depth and duration
    /// within the given tolerances (the match tolerances by default), and the same computer
    /// serial when both have one.
    static func exportOffset(of dive: ExportMatchKey, in export: ExportDive,
                             depthTolerance: Double = exportDepthTolerance,
                             durationTolerance: TimeInterval = exportDurationTolerance) -> Int? {
        guard abs(export.maxDepthMeters - dive.maxDepthMeters) <= depthTolerance,
              abs(export.durationSeconds - dive.durationSeconds) <= durationTolerance else { return nil }
        if !dive.serial.isEmpty, !export.serial.isEmpty,
           DeviceStorage.normalizedSerial(dive.serial) != DeviceStorage.normalizedSerial(export.serial) { return nil }
        return exportOffset(clockAsUTC: export.clockAsUTC, timestamp: dive.timestamp)
    }

    /// The offset of each dive the export matches, never guessed: a dive is matched when at
    /// least one export dive is within the match tolerances, and every look-alike (export dive
    /// within the wider look-alike tolerances) gives the same offset, which every other dive
    /// matching those look-alikes gives too. So copies of one dive (a logbook holding the same
    /// dive twice, in MacDive or here) all get their single offset, while two dives that could
    /// be either of two moments are left out. `recorded` are every other dive of the logbook
    /// (those with an import zone, whatever their source, and those under review that are not
    /// MacDive imports): they still claim the export dives they resemble (so a dive leaving the
    /// review, or the same dive re-downloaded over Bluetooth, never lets a neighbour take its
    /// export dive), but get no offset.
    static func matchExport(_ dives: [ExportMatchKey], recorded: [ExportMatchKey] = [],
                            to export: [ExportDive]) -> [UUID: Int] {
        compareWithExport(dives, recorded: recorded, to: export).matches
    }

    /// `matchExport`'s matches, and for each dive left out that has export dives within the match
    /// tolerances, the offsets those give (`confirmedExportOffset` may pick one of them). A
    /// look-alike only (within the wider look-alike tolerances) is never a candidate.
    static func compareWithExport(_ dives: [ExportMatchKey], recorded: [ExportMatchKey] = [],
                                  to export: [ExportDive]) -> (matches: [UUID: Int], leftOut: [UUID: Set<Int>]) {
        func day(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 86_400).rounded(.down)) }
        var byDay: [Int: [Int]] = [:]
        for (index, dive) in export.enumerated() { byDay[day(dive.clockAsUTC), default: []].append(index) }

        struct Candidate {
            let export: Int
            let offset: Int
            let withinMatchTolerances: Bool
        }
        // An offset is at most 14 h (plus the tolerance), so the export dive is on the stored
        // start's UTC day or a neighbouring one.
        func candidates(of dive: ExportMatchKey) -> [Candidate] {
            let today = day(dive.timestamp)
            var found: [Candidate] = []
            for candidateDay in (today - 1)...(today + 1) {
                for index in byDay[candidateDay] ?? [] {
                    guard let offset = exportOffset(of: dive, in: export[index],
                                                    depthTolerance: exportLookAlikeDepthTolerance,
                                                    durationTolerance: exportLookAlikeDurationTolerance) else { continue }
                    let matches = exportOffset(of: dive, in: export[index]) != nil
                    found.append(Candidate(export: index, offset: offset, withinMatchTolerances: matches))
                }
            }
            return found
        }

        let reviewed = dives.map(candidates(of:))
        // The offsets every dive, reviewed or recorded, gives each look-alike.
        var claims: [Int: Set<Int>] = [:]
        for candidate in reviewed.joined() + recorded.flatMap(candidates(of:)) {
            claims[candidate.export, default: []].insert(candidate.offset)
        }
        var matches: [UUID: Int] = [:]
        var leftOut: [UUID: Set<Int>] = [:]
        for (dive, found) in zip(dives, reviewed) where found.contains(where: \.withinMatchTolerances) {
            let offsets = Set(found.map(\.offset))
            if offsets.count == 1, let offset = offsets.first, found.allSatisfy({ claims[$0.export] == offsets }) {
                matches[dive.id] = offset
            } else {
                leftOut[dive.id] = Set(found.filter(\.withinMatchTolerances).map(\.offset))
            }
        }
        return (matches, leftOut)
    }

    /// For a dive the export leaves out, the one candidate offset (`compareWithExport`'s
    /// `leftOut`) that the dive's own evidence also gives: its raw dive computer clock (the
    /// recovered offset) or its dive site's zone at the dive. Nil when neither gives a
    /// candidate, or when they give two different candidates. Checked on two testers' logbooks
    /// against MacDive's databases: every pick was MacDive's offset.
    static func confirmedExportOffset(candidates: Set<Int>, evidence: Evidence, siteZone: TimeZone?,
                                      timestamp: Date) -> Int? {
        var picks: Set<Int> = []
        if case .recovered(let offset) = evidence, candidates.contains(offset) { picks.insert(offset) }
        if let siteOffset = siteZone?.secondsFromGMT(for: timestamp), candidates.contains(siteOffset) {
            picks.insert(siteOffset)
        }
        return picks.count == 1 ? picks.first : nil
    }
}
