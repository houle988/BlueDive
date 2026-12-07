import SwiftUI
import SwiftData
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

// MARK: - Model

/// The state of Review Older Dive Times: the dives read, their proposals (`ImportZoneReview`),
/// the groups the diver includes, the optional dive-site lookup and the apply step. Holds
/// values only (no `Dive`); the apply step looks each dive up again in `DiveStore`.
@MainActor @Observable
final class ImportZoneReviewModel {

    enum Phase: Equatable {
        case idle
        case reading(done: Int, total: Int)
        case ready
        case lookingUpSites(done: Int, total: Int)
        case readingExport
        case applying(done: Int, total: Int)
        case finished(updated: Int, corrected: Int, skipped: Int)
        /// The device's time zone changed since the dives were read: read them again.
        case zoneChanged
        case failed
    }

    /// The groups, in display order.
    enum Group: Int, CaseIterable, Identifiable {
        case macDiveExport, confirmed, downloadedAtSite, keepShown, needsReview
        var id: Int { rawValue }

        init(_ verdict: ImportZoneReview.Verdict) {
            switch verdict {
            case .matchesExport: self = .macDiveExport
            case .confirmed: self = .confirmed
            case .downloadedAtSite: self = .downloadedAtSite
            case .keepShown: self = .keepShown
            case .needsReview: self = .needsReview
            }
        }
    }

    struct Entry: Identifiable, Hashable {
        let candidate: ImportZoneReviewReader.Candidate
        /// The proposal from the dive's own data (raw clock, site zone), without the export.
        var baseVerdict: ImportZoneReview.Verdict
        /// The MacDive export's proposal, when the export matches the dive.
        var exportVerdict: ImportZoneReview.Verdict?
        var verdict: ImportZoneReview.Verdict { exportVerdict ?? baseVerdict }
        var id: UUID { candidate.id }
        var group: Group { Group(verdict) }
    }

    /// An older Imported Here dive (readable raw dive computer bytes, recovered offset of the
    /// downloading device) whose time is not its dive site's local time: the dive computer's clock
    /// was probably left on home time.
    /// `correction` is the change to its start recorded with its zone when the diver includes it.
    struct ClockEntry: Identifiable, Hashable {
        let id: UUID
        let timestamp: Date
        /// The offset the dive will be recorded with (its proposal).
        let shownOffsetSeconds: Int
        let correction: Int
    }

    /// Dive sites looked up per tap (Apple throttles reverse geocoding at about 50 a minute).
    static let maximumSiteLookups = 40

    var phase: Phase = .idle
    private(set) var entries: [Entry] = []
    /// Dives the reader could not load (a failed batch); left unchanged.
    private(set) var unreadCount = 0
    /// The device's zone when the dives were read: every proposal is relative to it.
    private(set) var deviceZone: TimeZone = .current
    /// Groups whose dives are recorded; Needs Review is off until the diver turns it on.
    var includedGroups: Set<Group> = [.macDiveExport, .confirmed, .downloadedAtSite, .keepShown]
    /// Dives of an included group the diver left out (in the group's dive list).
    var excludedDives: Set<UUID> = []
    /// Each dive site looked up and its zone (nil when Apple Maps gave none), kept for the page.
    private var siteZones: [SiteKey: TimeZone?] = [:]
    /// The dive sites not looked up yet, Needs Review dives' first, then by newest dive.
    private(set) var pendingSiteKeys: [SiteKey] = []
    var hasLookedUpSites: Bool { !siteZones.isEmpty }
    /// Sites of the last tap whose lookup did not complete (offline, too many requests).
    private(set) var failedSiteLookups = 0
    /// Older dives whose time is not their site's local time (Dive Computer Clock).
    private(set) var clockEntries: [ClockEntry] = []
    /// Clock corrections (seconds) the diver turned on; off by default (they edit start times).
    var includedCorrections: Set<Int> = []
    /// Dives of an included correction the diver left out.
    var excludedClockDives: Set<UUID> = []
    /// The dives of the MacDive XML export the diver added, kept for a new read of the page.
    private var exportDives: [ImportZoneReview.ExportDive]?
    /// The last MacDive export added: its dives, the dives imported from MacDive it was compared
    /// with and those it matched; or why it could not be read.
    enum ExportResult: Equatable {
        case matched(exportDives: Int, checked: Int, matched: Int)
        case unreadable
        /// XML that ends before its last dive (a file cut short): refused, not used in part.
        case incomplete
        case notMacDiveExport
        /// The file was accepted, but the logbook's dives with a zone (the claimants) could not
        /// be read: no matching without them.
        case logbookUnreadable
    }
    private(set) var exportResult: ExportResult?
    /// The dives that already have an import zone (read when an export is added, plus those
    /// recorded on this page since): they claim the export dives they resemble (`matchExport`'s
    /// `recorded`). Nil until read: the matching needs them, nothing else does.
    @ObservationIgnored private var recordedKeys: [ImportZoneReview.ExportMatchKey]?
    /// Dives this export matched that were recorded on this page, counted in its result line
    /// (they leave the review, so the line would otherwise count down to none).
    @ObservationIgnored private var exportRecordedCount = 0
    /// Dives imported from MacDive still to review, which a MacDive export can match.
    var macDiveDiveCount: Int { entries.lazy.filter(\.candidate.isMacDiveImport).count }

    /// The read, lookup or apply running; a read or lookup is cancelled when the page is closed
    /// (the model is released with it). Pushing a dive list keeps the page, and the model, alive.
    @ObservationIgnored private var running = RunningTask()
    private var task: Task<Void, Never>? {
        get { running.task }
        set { running.task = newValue }
    }

    var isBusy: Bool {
        switch phase {
        case .reading, .lookingUpSites, .readingExport, .applying: return true
        default: return false
        }
    }

    /// The dives were read and nothing runs: a lookup, a recording or a correction can start.
    var canAct: Bool {
        switch phase {
        case .ready, .finished: return true
        default: return false
        }
    }

    func entries(in group: Group) -> [Entry] { entries.filter { $0.group == group } }

    /// The dives to record: those of included groups, minus the ones left out.
    var selectedEntries: [Entry] {
        entries.filter { includedGroups.contains($0.group) && !excludedDives.contains($0.id) }
    }

    /// The clock corrections found and their dive counts, smallest first.
    var clockCorrections: [(correction: Int, count: Int)] {
        Dictionary(grouping: clockEntries, by: \.correction).map { ($0.key, $0.value.count) }.sorted { $0.correction < $1.correction }
    }

    func clockEntries(correction: Int) -> [ClockEntry] { clockEntries.filter { $0.correction == correction } }

    /// Whether a dive of `group` will be recorded: its group is on and it is not left out.
    func isIncluded(_ id: UUID, in group: Group) -> Bool {
        includedGroups.contains(group) && !excludedDives.contains(id)
    }

    /// Includes or leaves out one dive. Including a dive of a group that is off turns the
    /// group on with that dive alone (the group's other dives are left out).
    func setIncluded(_ included: Bool, dive id: UUID, in group: Group) {
        guard included else {
            excludedDives.insert(id)
            return
        }
        if !includedGroups.contains(group) {
            includedGroups.insert(group)
            excludedDives.formUnion(entries(in: group).map(\.id))
        }
        excludedDives.remove(id)
    }

    /// Whether a Dive Computer Clock dive will be corrected: its correction is on and it is
    /// not left out.
    func isIncluded(_ id: UUID, correction: Int) -> Bool {
        includedCorrections.contains(correction) && !excludedClockDives.contains(id)
    }

    /// Includes or leaves out one Dive Computer Clock dive, as `setIncluded(_:dive:in:)`.
    func setIncluded(_ included: Bool, dive id: UUID, correction: Int) {
        guard included else {
            excludedClockDives.insert(id)
            return
        }
        if !includedCorrections.contains(correction) {
            includedCorrections.insert(correction)
            excludedClockDives.formUnion(clockEntries(correction: correction).map(\.id))
        }
        excludedClockDives.remove(id)
    }

    /// The dives whose start Record Time Zones also moves: an included correction, and the dive
    /// itself recorded (a correction is applied only with its zone, once).
    var selectedClockEntries: [ClockEntry] {
        let recorded = Set(selectedEntries.map(\.id))
        return clockEntries.filter {
            includedCorrections.contains($0.correction) && !excludedClockDives.contains($0.id) && recorded.contains($0.id)
        }
    }

    /// Stops a read or a site lookup (iOS backgrounding): a read returns to the start, a lookup
    /// to the results. An apply is never stopped once it has begun.
    func stopReadingOrLookup() {
        switch phase {
        case .reading:
            task?.cancel()
            task = nil
            phase = .idle
        case .readingExport:
            task?.cancel()
            task = nil
            phase = .ready
        case .lookingUpSites:
            task?.cancel()
            task = nil
            // The sites looked up before the stop are used, and not sent to Apple Maps again.
            reclassify()
            phase = .ready
        default:
            break
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }

    /// Reads every dive without an import time zone (`ImportZoneReviewReader`).
    func read(container: ModelContainer, identities: ImportZoneReviewReader.ComputerIdentities) {
        cancel()
        let zone = TimeZone.current
        deviceZone = zone
        entries = []
        excludedDives = []
        siteZones = [:]
        clockEntries = []
        includedCorrections = []
        excludedClockDives = []
        exportResult = nil
        failedSiteLookups = 0
        phase = .reading(done: 0, total: 0)
        let progress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            guard let model = self else { return }
            Task { @MainActor in model.showReadProgress(done: done, total: total) }
        }
        task = Task { [weak self] in
            let result = await ImportZoneReviewReader.read(container: container, identities: identities,
                                                          progress: progress)
            guard let self, !Task.isCancelled else { return }
            guard let result else {
                self.phase = .failed
                return
            }
            // Nothing read and some dives could not be: a failed read, not "nothing to review".
            if result.candidates.isEmpty, result.skipped > 0 {
                self.phase = .failed
                return
            }
            self.unreadCount = result.skipped
            // A new read: the dives recorded since are in the store now, read again with the
            // others when an export needs them.
            self.recordedKeys = nil
            self.exportRecordedCount = 0
            if self.exportDives != nil {
                let recorded = await ImportZoneReviewReader.recordedKeys(container: container)
                // A stopped read (or a newer one) owns the phase now.
                guard !Task.isCancelled else { return }
                guard let recorded else {
                    self.phase = .failed
                    return
                }
                self.recordedKeys = recorded
            }
            self.entries = result.candidates.compactMap { candidate in
                ImportZoneReview.classify(candidate.evidence, timestamp: candidate.timestamp,
                                          deviceZone: zone, siteZone: nil)
                    .map { Entry(candidate: candidate, baseVerdict: $0) }
            }
            self.reclassify()
            self.phase = .ready
        }
    }

    /// Reads a MacDive XML export (`MacDiveExportReader`, off the MainActor) and matches the
    /// dives imported from MacDive with it (`reclassify`). A new file replaces the previous one:
    /// its matches are made again from the dives' own proposals; a file that cannot be used
    /// removes the previous file's matches.
    func addExport(url: URL, container: ModelContainer) {
        guard canAct else { return }
        phase = .readingExport
        let needsRecordedKeys = recordedKeys == nil
        task = Task { [weak self] in
            // Detached: the file is parsed off the MainActor. A detached task does not inherit
            // cancellation, so closing the page or stopping the read cancels it explicitly.
            let parse = Task.detached(priority: .userInitiated) { () -> Result<[ImportZoneReview.ExportDive]?, MacDiveExportReader.Failure> in
                do throws(MacDiveExportReader.Failure) {
                    return .success(try MacDiveExportReader.read(url: url))
                } catch {
                    return .failure(error)
                }
            }
            let outcome = await withTaskCancellationHandler { await parse.value } onCancel: { parse.cancel() }
            // The claimants, read once per review (off the MainActor, `@concurrent`), and only for
            // a file that was accepted: a refused file keeps its own message.
            var accepted = false
            if case .success(.some) = outcome { accepted = true }
            let recorded = needsRecordedKeys && accepted ? await ImportZoneReviewReader.recordedKeys(container: container) : nil
            guard let self, !Task.isCancelled else { return }
            if needsRecordedKeys && accepted {
                guard let recorded else {
                    // Without them a match could take another dive's export dive: no matching.
                    self.exportDives = nil
                    self.exportResult = .logbookUnreadable
                    self.reclassify()
                    self.phase = .ready
                    return
                }
                self.recordedKeys = recorded
            }
            switch outcome {
            case .success(let dives?):
                self.exportDives = dives
                self.exportRecordedCount = 0
            case .success(nil):
                self.phase = .ready
                return
            case .failure(let failure):
                self.exportDives = nil
                switch failure {
                case .unreadable: self.exportResult = .unreadable
                case .incomplete: self.exportResult = .incomplete
                case .notMacDiveExport: self.exportResult = .notMacDiveExport
                }
            }
            self.reclassify()
            self.phase = .ready
        }
    }

    private func showReadProgress(done: Int, total: Int) {
        guard case .reading = phase else { return }
        phase = .reading(done: done, total: total)
    }

    /// Looks up the time zone of the next `maximumSiteLookups` dive sites of the dives to review
    /// (Apple Maps), one at a time: Needs Review dives whose computer time matches their site's
    /// zone move to Downloaded at the Dive Site, and dives whose time is not their site's local
    /// time are listed under Dive Computer Clock.
    func lookUpSites() {
        guard canAct else { return }
        let keys = Array(pendingSiteKeys.prefix(Self.maximumSiteLookups))
        guard !keys.isEmpty else { return }
        phase = .lookingUpSites(done: 0, total: keys.count)
        failedSiteLookups = 0
        task = Task { [weak self] in
            for (index, key) in keys.enumerated() {
                if index > 0 { try? await Task.sleep(for: .milliseconds(1200)) }
                if Task.isCancelled { return }
                let outcome = await SiteTimeZoneLookup.lookUp(latitude: key.latitude, longitude: key.longitude)
                guard let self, !Task.isCancelled else { return }
                switch outcome {
                case .zone(let found): self.siteZones[key] = .some(found)
                case .noZone: self.siteZones[key] = .some(nil)
                // Not recorded: the site stays to look up, and is asked again on the next tap.
                case .failed: self.failedSiteLookups += 1
                }
                self.phase = .lookingUpSites(done: index + 1, total: keys.count)
            }
            guard let self else { return }
            self.reclassify()
            self.phase = .ready
        }
    }

    /// Makes every proposal again from what is known: each dive's own proposal with its
    /// looked-up site zone, then the MacDive export's matches (a match, or for a dive the export
    /// leaves out, the candidate its raw clock or site zone confirms), then the clock corrections
    /// and the sites still to look up — all from the dives to review only, so a dive leaves them
    /// for good once its zone is recorded. A dive that changes group is no longer left out.
    private func reclassify() {
        let zone = deviceZone
        let previousGroups = Dictionary(entries.map { ($0.id, $0.group) }, uniquingKeysWith: { first, _ in first })
        func siteZone(_ entry: Entry) -> TimeZone? { Self.siteKey(entry).flatMap { siteZones[$0] ?? nil } }

        entries = entries.map { entry in
            var updated = entry
            if let verdict = ImportZoneReview.classify(entry.candidate.evidence, timestamp: entry.candidate.timestamp,
                                                       deviceZone: zone, siteZone: siteZone(entry)) {
                updated.baseVerdict = verdict
            }
            updated.exportVerdict = nil
            return updated
        }

        // Export dives left out with candidates, whose site would confirm one when looked up.
        var exportSiteKeys: [SiteKey] = []
        if let exportDives, let recordedKeys {
            let reviewed = entries.filter(\.candidate.isMacDiveImport).compactMap(\.candidate.exportKey)
            let others = entries.filter { !$0.candidate.isMacDiveImport }.compactMap(\.candidate.exportKey)
            let comparison = ImportZoneReview.compareWithExport(reviewed, recorded: recordedKeys + others, to: exportDives)
            var matched = 0
            entries = entries.map { entry in
                var updated = entry
                if let offset = comparison.matches[entry.id] {
                    updated.exportVerdict = .matchesExport(offsetSeconds: offset)
                } else if let candidates = comparison.leftOut[entry.id] {
                    let site = siteZone(entry)
                    if let offset = ImportZoneReview.confirmedExportOffset(candidates: candidates, evidence: entry.candidate.evidence,
                                                                           siteZone: site, timestamp: entry.candidate.timestamp) {
                        let byComputer = entry.candidate.evidence == .recovered(offsetSeconds: offset)
                        updated.exportVerdict = .matchesExport(offsetSeconds: offset, confirmedBy: byComputer ? .diveComputer : .diveSite)
                    } else if let key = Self.siteKey(entry), siteZones[key] == nil {
                        exportSiteKeys.append(key)
                    }
                }
                if updated.exportVerdict != nil { matched += 1 }
                return updated
            }
            exportResult = .matched(exportDives: exportDives.count, checked: reviewed.count + exportRecordedCount,
                                    matched: matched + exportRecordedCount)
        }
        let groups = Dictionary(entries.map { ($0.id, $0.group) }, uniquingKeysWith: { first, _ in first })
        excludedDives = excludedDives.filter { id in
            guard let previous = previousGroups[id], let group = groups[id] else { return true }
            return group == previous
        }

        var clock: [ClockEntry] = []
        var reviewKeys: [SiteKey] = []
        var otherKeys: [SiteKey] = []
        var seen = Set(siteZones.keys)
        for entry in entries where entry.group == .needsReview {
            if let key = Self.siteKey(entry), seen.insert(key).inserted { reviewKeys.append(key) }
        }
        for key in exportSiteKeys where seen.insert(key).inserted { reviewKeys.append(key) }
        // `entries` is newest first (the reader sorts it).
        for entry in entries {
            // Only a dive whose raw dive computer bytes gave the computer's clock: for a file
            // import or a dive added by hand the time shown may already be the site's local time
            // (a MacDive export's dates are), so a correction could not be backed by anything.
            guard case .recovered = entry.candidate.evidence, let key = Self.siteKey(entry) else { continue }
            if entry.group == .confirmed, seen.insert(key).inserted { otherKeys.append(key) }
            // And only an Imported Here dive: its computer's clock was on the downloading device's
            // zone (home), the case of a clock left on home time during a trip. A Needs Review dive
            // already shows the computer's own clock (e.g. MacDive's "GMT" Shearwater dives, whose
            // clock MacDive stored as UTC), and a dive downloaded at its site shows the site's time.
            guard entry.group == .confirmed else { continue }
            guard let siteZone = siteZones[key] ?? nil else { continue }
            let shown = ImportZoneReview.proposal(for: entry.verdict, deviceZone: zone).offsetSeconds
            if let correction = ImportZoneReview.siteClockCorrection(shownOffsetSeconds: shown, siteZone: siteZone,
                                                                     timestamp: entry.candidate.timestamp) {
                clock.append(ClockEntry(id: entry.id, timestamp: entry.candidate.timestamp,
                                        shownOffsetSeconds: shown, correction: correction))
            }
        }
        clockEntries = clock
        pendingSiteKeys = reviewKeys + otherKeys
        includedCorrections.formIntersection(Set(clock.map(\.correction)))
    }

    /// Photos and dives whose photos would leave their place on the profile with the selected
    /// proposals and clock corrections (photos compared by clock time move with a zone change;
    /// any photo moves with a corrected start), for the "Move the photos with the dive?" question.
    func photoMoves(store: DiveStore) -> (photos: Int, dives: Int) {
        let withPhotos = Set(store.cachedSummaries.lazy.filter(\.hasPhotos).map(\.id))
        // A clock correction moves the start too: its photos, placed by the same clock, would
        // leave their place on the profile unless they move with the dive.
        let corrections = Dictionary(selectedClockEntries.map { ($0.id, $0.correction) }, uniquingKeysWith: { first, _ in first })
        var photos = 0, dives = 0
        for entry in selectedEntries where withPhotos.contains(entry.id) {
            guard let dive = store.liveDive(id: entry.id) else { continue }
            let offset = ImportZoneReview.proposal(for: entry.verdict, deviceZone: deviceZone).offsetSeconds
            let moved = dive.photoCorrections(forImportOffset: offset,
                                              startShift: Double(corrections[entry.id] ?? 0)).count
            if moved > 0 {
                photos += moved
                dives += 1
            }
        }
        return (photos, dives)
    }

    /// Records the selected proposals, 100 dives per save, and moves the start of the dives
    /// whose clock correction is included, in the zone just recorded (`Dive.applyEditedStart`,
    /// the dive editor's start-time edit): each dive gets its zone and its correction once, then
    /// leaves the review. A dive deleted, given a zone, or whose start changed since it was read
    /// is skipped. Surface intervals and dive numbers are recalculated when a start moved and
    /// `recalculateSequences` (Auto Sequence) is on.
    func apply(store: DiveStore, modelContext: ModelContext, movePhotos: Bool, recalculateSequences: Bool) {
        guard canAct else { return }
        guard TimeZone.current.identifier == deviceZone.identifier else {
            phase = .zoneChanged
            return
        }
        let selected = selectedEntries
        let corrections = Dictionary(selectedClockEntries.map { ($0.id, $0.correction) }, uniquingKeysWith: { first, _ in first })
        let zone = deviceZone
        phase = .applying(done: 0, total: selected.count)
        task = Task { [weak self] in
            var updated = 0, corrected = 0, skipped = 0
            var divers: Set<String> = []
            // The dives recorded, with their start as saved (after a correction).
            var recordedStarts: [UUID: Date] = [:]
            for (index, entry) in selected.enumerated() {
                if let dive = store.liveDive(id: entry.id), dive.importUTCOffsetSeconds == nil,
                   dive.timestamp == entry.candidate.timestamp {
                    let proposal = ImportZoneReview.proposal(for: entry.verdict, deviceZone: zone)
                    // The zone, the clock correction and (Move Photos with the Dive) the photos
                    // kept in place, in that order (`Dive.recordReviewedZone`).
                    updated += 1
                    if dive.recordReviewedZone(offsetSeconds: proposal.offsetSeconds, identifier: proposal.identifier,
                                               clockCorrection: corrections[entry.id], movePhotos: movePhotos) {
                        corrected += 1
                        divers.insert(dive.diverName)
                    }
                    recordedStarts[entry.id] = dive.timestamp
                } else {
                    skipped += 1
                }
                if (index + 1) % 100 == 0 {
                    try? modelContext.save()
                    self?.phase = .applying(done: index + 1, total: selected.count)
                    await Task.yield()
                }
            }
            // The run is not cancellable once started: every dive left is recorded, so the
            // logbook never stops halfway through a save.
            try? modelContext.save()
            if recalculateSequences {
                for diver in divers {
                    store.recalcSequencesInBackground(container: modelContext.container,
                                                      newDiverName: diver, originalDiverName: diver)
                }
            }
            store.commitListRebuild()
            guard let self else { return }
            let applied = Set(selected.map(\.id))
            // The dives recorded still claim the export dives they resemble (at their saved start),
            // so another file added on this page never gives a neighbour their export dive. The
            // dives skipped (changed meanwhile) leave the page too, until a new read.
            let recordedEntries = self.entries.filter { recordedStarts[$0.id] != nil }
            if self.recordedKeys != nil {
                self.recordedKeys? += recordedEntries.compactMap { entry in
                    entry.candidate.exportKey.map { key in
                        ImportZoneReview.ExportMatchKey(id: key.id, timestamp: recordedStarts[entry.id] ?? key.timestamp,
                                                        maxDepthMeters: key.maxDepthMeters,
                                                        durationSeconds: key.durationSeconds, serial: key.serial)
                    }
                }
            }
            // The dives skipped (changed meanwhile) keep claiming theirs too, at the start they were
            // read with: a claim never gives a dive an offset, it only keeps others from taking one.
            if self.recordedKeys != nil {
                self.recordedKeys? += self.entries
                    .filter { applied.contains($0.id) && recordedStarts[$0.id] == nil }
                    .compactMap(\.candidate.exportKey)
            }
            self.exportRecordedCount += recordedEntries.filter { $0.exportVerdict != nil }.count
            self.entries.removeAll { applied.contains($0.id) }
            self.reclassify()
            self.phase = .finished(updated: updated, corrected: corrected, skipped: skipped)
        }
    }

    // MARK: Site keys

    /// A dive site rounded to about 1 km, so nearby dives share one lookup.
    struct SiteKey: Hashable {
        let latitude: Double
        let longitude: Double
    }

    private static func siteKey(_ entry: Entry) -> SiteKey? {
        siteKey(latitude: entry.candidate.latitude, longitude: entry.candidate.longitude)
    }

    private static func siteKey(latitude: Double?, longitude: Double?) -> SiteKey? {
        guard let latitude, let longitude, latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              !(latitude == 0 && longitude == 0) else { return nil }
        return SiteKey(latitude: (latitude * 100).rounded() / 100, longitude: (longitude * 100).rounded() / 100)
    }
}

/// Holds a task and cancels it when released, so a model released with its page stops its
/// read or lookup.
private final class RunningTask {
    var task: Task<Void, Never>?
    deinit { task?.cancel() }
}

// MARK: - View

/// Settings → Data Management → Review Older Dive Times: gives the dives saved before BlueDive
/// recorded import time zones the zone they were imported in, so their time shows the same on
/// every device and in every zone. Started by the diver, who confirms each group; nothing is
/// estimated (see `ImportZoneReview`).
struct ImportZoneReviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(DiveStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sheetDismiss) private var sheetDismiss
    @State private var model = ImportZoneReviewModel()
    @State private var showingConfirmation = false
    @AppStorage("autoSequenceEnabled") private var autoSequenceEnabled = UserPreferences.Defaults.autoSequenceEnabled
    /// Photos and dives that would move, while the photo question is shown.
    @State private var photoQuestion: PhotoQuestion?
    @State private var showingExportPicker = false
    @State private var showingInfo = false

    struct PhotoQuestion: Identifiable {
        let photos: Int
        let dives: Int
        var id: String { "\(photos)-\(dives)" }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    introCard
                    if !model.entries.isEmpty || isReadOrLater {
                        resultsCards
                    }
                }
                .padding(.vertical)
            }
            .onChange(of: model.phase) { oldPhase, newPhase in
                // Once Review Older Dives has read dives to review, bring their groups into view.
                guard case .reading = oldPhase, newPhase == .ready, !model.entries.isEmpty else { return }
                // After the groups card is laid out (it appears in this same update).
                Task { @MainActor in
                    await Task.yield()
                    let anchor = model.macDiveDiveCount > 0 ? Self.exportAnchor : Self.resultsAnchor
                    withAnimation { proxy.scrollTo(anchor, anchor: .top) }
                }
            }
        }
        .settingsGradientBackground()
        .navigationTitle(Text("Older Dive Times", comment: "Title of the Settings → Data Management page that records the import time zone of dives saved before BlueDive recorded it; short so it fits as a large title."))
        .alert(Text(verbatim: confirmationTitle), isPresented: $showingConfirmation) {
            Button { askAboutPhotosOrApply() } label: { Text("Record Time Zones") }
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.selectedClockEntries.isEmpty {
                Text("Each dive keeps its start; only the time zone it is read in is recorded. Your other devices update as iCloud syncs.")
            } else {
                Text(verbatim: clockCorrectionMessage)
            }
        }
        .fileImporter(isPresented: $showingExportPicker, allowedContentTypes: [.xml]) { result in
            if case .success(let url) = result { model.addExport(url: url, container: modelContext.container) }
        }
        .toolbar {
            // Pushed inside the Settings sheet: a utility item (`.sheetPrimaryAction`).
            ToolbarItem(placement: .sheetPrimaryAction) {
                Button {
                    showingInfo = true
                } label: {
                    Image(systemName: "info")
                        .sheetToolbarIconOnMac()
                }
                .sheetToolbarControlOnMac()
                .accessibilityLabel(Text("Information"))
            }
        }
        .sheet(isPresented: $showingInfo) {
            ImportZoneReviewInfoSheet()
                .standardSheetPresentation()
        }
        .alert("Move the photos with the dive?", isPresented: photoQuestionShown, presenting: photoQuestion) { _ in
            Button("Move Photos with the Dive") { apply(movePhotos: true) }
            Button("Keep Photos' Camera Time") { apply(movePhotos: false) }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(verbatim: photoQuestionMessage(question))
        }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            // A backgrounded app is suspended: stop a read or lookup cleanly (an apply finishes).
            if phase == .background { model.stopReadingOrLookup() }
        }
        #endif
    }

    /// The groups card, scrolled to once the dives are read; the MacDive Export card first when
    /// it is shown.
    private static let resultsAnchor = "results"
    private static let exportAnchor = "macDiveExport"

    /// "12 dives imported from MacDive. Add your MacDive export first for their exact time."
    private var macDiveCountText: String {
        let count = model.macDiveDiveCount
        if count == 1 {
            return NSLocalizedString("1 dive imported from MacDive. Add your MacDive export first for its exact time.", bundle: .forAppLanguage(), value: "1 dive imported from MacDive. Add your MacDive export first for its exact time.", comment: "MacDive Export card in Settings → Data Management → Older Dive Times when exactly one dive to review was imported from MacDive.")
        }
        return String(format: NSLocalizedString("%@ dives imported from MacDive. Add your MacDive export first for their exact time.", bundle: .forAppLanguage(), value: "%@ dives imported from MacDive. Add your MacDive export first for their exact time.", comment: "MacDive Export card in Settings → Data Management → Older Dive Times. %@ is the locale-formatted number of dives to review imported from MacDive."),
                      Double(count).localizedString(decimals: 0))
    }

    private var isReadOrLater: Bool {
        switch model.phase {
        case .idle, .reading, .failed, .zoneChanged: return false
        default: return true
        }
    }

    // MARK: Intro

    private var introCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Give dives saved before this version the time zone they were imported in, so their time shows the same everywhere.")
                    .font(.subheadline)
                Label {
                    Text("Do this on a device set to the time zone your dives were imported in.")
                        .font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Label {
                    Text("Back up your database first (Data Management → Backup database): recorded time zones and corrected times cannot be undone.")
                        .font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "externaldrive.fill.badge.timemachine")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Text("This Device")
                    Spacer()
                    Text(verbatim: zoneText(model.isBusy || isReadOrLater ? model.deviceZone : .current))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))

            Button {
                readDives()
            } label: {
                Label("Review Older Dives", systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isBusy)

            statusLine
        }
        .padding()
        .reviewCard()
    }

    @ViewBuilder
    private var statusLine: some View {
        switch model.phase {
        case .reading(let done, let total):
            progressRow(NSLocalizedString("Reading older dives…", bundle: .forAppLanguage(), value: "Reading older dives…", comment: "Progress in Settings → Data Management → Older Dive Times while the dives are read."),
                        done: done, total: total)
        case .failed:
            Text("The dives could not be read. Try again.")
                .font(.caption)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .zoneChanged:
            Text("This device's time zone changed. Review the dives again.")
                .font(.caption)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .finished(let updated, let corrected, let skipped):
            Text(verbatim: finishedText(updated: updated, corrected: corrected, skipped: skipped))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            EmptyView()
        }
    }

    // MARK: Results

    @ViewBuilder
    private var resultsCards: some View {
        // First, for dives imported from MacDive: their export gives their exact time, and
        // adding it re-sorts the groups below.
        if model.macDiveDiveCount > 0 || model.exportResult != nil {
            exportCard
                .id(Self.exportAnchor)
        }

        if model.entries.isEmpty {
            Text("Every dive already has its import time zone.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .reviewCard()
        } else {
            VStack(spacing: 12) {
                ForEach(ImportZoneReviewModel.Group.allCases) { group in
                    let count = model.entries(in: group).count
                    if count > 0 { groupRow(group, count: count) }
                }
                if model.unreadCount > 0 {
                    Text(verbatim: unreadText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
            .reviewCard()
            .id(Self.resultsAnchor)

        }

        if !model.pendingSiteKeys.isEmpty || model.phase.isLookingUpSites {
            siteLookupCard
        }

        if model.hasLookedUpSites {
            clockCard
        }

        if !model.entries.isEmpty {
            applyCard
        }
    }

    private func groupRow(_ group: ImportZoneReviewModel.Group, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: groupBinding(group)) {
                HStack {
                    groupTitle(group)
                    Spacer()
                    Text(verbatim: countText(included: model.entries(in: group).filter { model.isIncluded($0.id, in: group) }.count,
                                             total: count, groupOn: model.includedGroups.contains(group)))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .fullWidthSwitch()
            .disabled(model.isBusy)

            groupCaption(group)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            NavigationLink {
                ImportZoneReviewDiveList(model: model, group: group)
                    .closeSheetButtonOnMac(sheetDismiss)
            } label: {
                HStack {
                    Text("Show Dives")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .contentShape(Rectangle())
            }
            .borderlessButton()
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
    }

    @ViewBuilder
    private func groupTitle(_ group: ImportZoneReviewModel.Group) -> some View {
        switch group {
        case .macDiveExport: Text("Matches the MacDive Export")
        case .confirmed: Text("Imported Here")
        case .downloadedAtSite: Text("Downloaded at the Dive Site")
        case .keepShown: Text("Keep the Time Shown")
        case .needsReview: Text("Needs Review")
        }
    }

    @ViewBuilder
    private func groupCaption(_ group: ImportZoneReviewModel.Group) -> some View {
        switch group {
        case .macDiveExport:
            Text("These dives show the time they had in MacDive.")
        case .confirmed:
            Text("Imported in this device's time zone. Nothing changes on screen.")
        case .downloadedAtSite:
            Text("These dives show the dive computer's time again.")
        case .keepShown:
            Text("These dives keep the time they show now.")
        case .needsReview:
            Text("Off by default: check these dives before including them.")
        }
    }

    private var siteLookupCard: some View {
        VStack(spacing: 12) {
            if case .lookingUpSites(let done, let total) = model.phase {
                progressRow(NSLocalizedString("Looking up dive sites…", bundle: .forAppLanguage(), value: "Looking up dive sites…", comment: "Progress in Settings → Data Management → Older Dive Times while the dive sites' time zones are looked up."),
                            done: done, total: total)
            } else {
                Button {
                    model.lookUpSites()
                } label: {
                    Group {
                        if model.hasLookedUpSites {
                            Label("Look Up More Dive Sites", systemImage: "mappin.and.ellipse")
                        } else {
                            Label("Look Up Dive Sites", systemImage: "mappin.and.ellipse")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canAct)
            }
            Text(verbatim: sitesLeftText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.failedSiteLookups > 0, !model.phase.isLookingUpSites {
                Text("Some dive sites could not be looked up (offline, or too many requests). Try again in a few minutes.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(verbatim: siteLookupDisclosure)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .reviewCard()
    }

    /// MacDive Export: the diver's MacDive XML export, matched with the dives imported from
    /// MacDive to record the time zone MacDive showed each of them in.
    private var exportCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("MacDive Export")
                    .font(.headline)
                Text(verbatim: macDiveCountText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.phase == .readingExport {
                progressRow(NSLocalizedString("Reading the MacDive export…", bundle: .forAppLanguage(), value: "Reading the MacDive export…", comment: "Progress in Settings → Data Management → Older Dive Times while a MacDive XML export is read."),
                            done: 0, total: 0)
            } else {
                Button {
                    showingExportPicker = true
                } label: {
                    Group {
                        if case .matched = model.exportResult {
                            Label("Choose Another MacDive Export…", systemImage: "doc.badge.clock")
                        } else {
                            Label("Add MacDive Export…", systemImage: "doc.badge.clock")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canAct)
            }

            switch model.exportResult {
            case .matched(let exportDives, let checked, let matched):
                Text(verbatim: exportMatchedText(exportDives: exportDives, checked: checked, matched: matched))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .unreadable:
                Text("The file could not be read.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .incomplete:
                Text("This MacDive export is incomplete (the file ends too early). Export it again from MacDive.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .logbookUnreadable:
                Text("The logbook could not be read. Try again.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .notMacDiveExport:
                Text("This file is not a MacDive XML export.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case nil:
                EmptyView()
            }

        }
        .padding()
        .reviewCard()
    }

    /// Dive Computer Clock: dives whose time is not their dive site's local time, grouped by
    /// the correction, off by default; Correct Times moves their start.
    private var clockCard: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Dive Computer Clock")
                    .font(.headline)
                if model.clockEntries.isEmpty {
                    Text("Every dive looked up shows its dive site's local time.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Include only dives whose computer clock was left on another time zone (for example, home time).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(model.clockCorrections, id: \.correction) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: correctionBinding(group.correction)) {
                        HStack {
                            Text(verbatim: correctionTitle(group.correction))
                            Spacer()
                            Text(verbatim: countText(included: model.clockEntries(correction: group.correction)
                                                        .filter { model.isIncluded($0.id, correction: group.correction) }.count,
                                                     total: group.count,
                                                     groupOn: model.includedCorrections.contains(group.correction)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .fullWidthSwitch()
                    .disabled(model.isBusy)

                    NavigationLink {
                        ClockCorrectionDiveList(model: model, correction: group.correction)
                            .closeSheetButtonOnMac(sheetDismiss)
                    } label: {
                        HStack {
                            Text("Show Dives")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .contentShape(Rectangle())
                    }
                    .borderlessButton()
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
            }

        }
        .padding()
        .reviewCard()
    }

    private var applyCard: some View {
        VStack(spacing: 12) {
            if case .applying(let done, let total) = model.phase {
                progressRow(NSLocalizedString("Recording time zones…", bundle: .forAppLanguage(), value: "Recording time zones…", comment: "Progress in Settings → Data Management → Older Dive Times while the time zones are saved."),
                            done: done, total: total)
            } else {
                Button {
                    showingConfirmation = true
                } label: {
                    Label("Record Time Zones", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canAct || model.selectedEntries.isEmpty)
            }
            Text("A recorded time zone cannot be changed afterwards. Dives you leave out keep the time they show now; you can give one its zone later in the dive editor, under Import Time Zone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .reviewCard()
    }

    private func progressRow(_ title: String, done: Int, total: Int) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(verbatim: title)
            Spacer()
            if total > 0 {
                Text(verbatim: "\(Double(done).localizedString(decimals: 0)) / \(Double(total).localizedString(decimals: 0))")
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private func readDives() {
        if modelContext.hasChanges { try? modelContext.save() }
        model.read(container: modelContext.container, identities: computerIdentities())
    }

    /// The dive computers this logbook knows, by serial and by name: the `DeviceFingerprint`
    /// records (synced) first, then this device's known Bluetooth devices.
    private func computerIdentities() -> ImportZoneReviewReader.ComputerIdentities {
        var identities = ImportZoneReviewReader.ComputerIdentities()
        func add(_ identity: ImportZoneReviewReader.ComputerIdentity, serial: String?, name: String?) {
            if let serial, !serial.isEmpty {
                let key = DeviceStorage.normalizedSerial(serial)
                if !(identities.bySerial[key] ?? []).contains(identity) { identities.bySerial[key, default: []].append(identity) }
            }
            if let name, case let key = ImportZoneReviewReader.ComputerIdentities.nameKey(name), !key.isEmpty,
               !(identities.byName[key] ?? []).contains(identity) {
                identities.byName[key, default: []].append(identity)
            }
        }
        let fingerprints = (try? modelContext.fetch(FetchDescriptor<DeviceFingerprint>())) ?? []
        for record in fingerprints where record.hasStoredIdentity {
            guard let family = record.family else { continue }
            add(.init(family: family, modelID: record.modelID), serial: record.serial, name: record.computerName)
        }
        for device in DeviceStorage.shared.getAllStoredDevices() ?? [] {
            add(.init(family: device.family, modelID: device.model), serial: device.serial, name: nil)
        }
        return identities
    }

    private func apply(movePhotos: Bool) {
        model.apply(store: store, modelContext: modelContext, movePhotos: movePhotos,
                    recalculateSequences: autoSequenceEnabled)
    }

    private func askAboutPhotosOrApply() {
        let moves = model.photoMoves(store: store)
        if moves.photos > 0 {
            photoQuestion = PhotoQuestion(photos: moves.photos, dives: moves.dives)
        } else {
            apply(movePhotos: false)
        }
    }

    private var photoQuestionShown: Binding<Bool> {
        Binding(get: { photoQuestion != nil }, set: { if !$0 { photoQuestion = nil } })
    }

    private func correctionBinding(_ correction: Int) -> Binding<Bool> {
        Binding(get: { model.includedCorrections.contains(correction) },
                set: { on in
                    if on { model.includedCorrections.insert(correction) } else { model.includedCorrections.remove(correction) }
                })
    }

    private func groupBinding(_ group: ImportZoneReviewModel.Group) -> Binding<Bool> {
        Binding(get: { model.includedGroups.contains(group) },
                set: { on in
                    if on { model.includedGroups.insert(group) } else { model.includedGroups.remove(group) }
                })
    }

    // MARK: Text

    /// A group's dive count: "85", or "1 / 85" when only some of its dives are included.
    private func countText(included: Int, total: Int, groupOn: Bool) -> String {
        let totalText = Double(total).localizedString(decimals: 0)
        guard groupOn, included != total else { return totalText }
        return "\(Double(included).localizedString(decimals: 0)) / \(totalText)"
    }

    private func zoneText(_ zone: TimeZone) -> String {
        "\(zone.identifier.replacingOccurrences(of: "_", with: " ")) · \(DiveTimeZonePicker.utcOffsetText(zone.secondsFromGMT()))"
    }

    private var confirmationTitle: String {
        let count = model.selectedEntries.count
        return count == 1
            ? NSLocalizedString("Record the time zone of 1 dive?", bundle: .forAppLanguage(), value: "Record the time zone of 1 dive?", comment: "Confirmation title in Settings → Data Management → Older Dive Times for exactly one dive.")
            : String(format: NSLocalizedString("Record the time zone of %@ dives?", bundle: .forAppLanguage(), value: "Record the time zone of %@ dives?", comment: "Confirmation title in Settings → Data Management → Older Dive Times. %@ is the locale-formatted number of dives."),
                     Double(count).localizedString(decimals: 0))
    }

    private func photoQuestionMessage(_ question: PhotoQuestion) -> String {
        let photos = Double(question.photos).localizedString(decimals: 0)
        if question.dives == 1 {
            return String(format: NSLocalizedString("Photos: %@ on 1 dive are placed on the profile by their camera's clock time and would move with the dive's time.", bundle: .forAppLanguage(), value: "Photos: %@ on 1 dive are placed on the profile by their camera's clock time and would move with the dive's time.", comment: "Message of the photo question in Settings → Data Management → Older Dive Times for exactly one dive. %@ is the locale-formatted number of photos."),
                          photos)
        }
        return String(format: NSLocalizedString("Photos: %@ on %@ dives are placed on the profile by their camera's clock time and would move with the dive's time.", bundle: .forAppLanguage(), value: "Photos: %@ on %@ dives are placed on the profile by their camera's clock time and would move with the dive's time.", comment: "Message of the photo question in Settings → Data Management → Older Dive Times. The first %@ is the number of photos, the second the number of dives, both locale-formatted."),
                      photos, Double(question.dives).localizedString(decimals: 0))
    }

    private func finishedText(updated: Int, corrected: Int, skipped: Int) -> String {
        var parts = [updated == 1
            ? NSLocalizedString("Time zones recorded: 1 dive.", bundle: .forAppLanguage(), value: "Time zones recorded: 1 dive.", comment: "Result in Settings → Data Management → Older Dive Times for exactly one dive.")
            : String(format: NSLocalizedString("Time zones recorded: %@ dives.", bundle: .forAppLanguage(), value: "Time zones recorded: %@ dives.", comment: "Result in Settings → Data Management → Older Dive Times. %@ is the locale-formatted number of dives."),
                     Double(updated).localizedString(decimals: 0))]
        if corrected == 1 {
            parts.append(NSLocalizedString("Times corrected: 1 dive.", bundle: .forAppLanguage(), value: "Times corrected: 1 dive.", comment: "Result in Settings → Data Management → Older Dive Times (Dive Computer Clock) for exactly one dive whose start moved."))
        } else if corrected > 1 {
            parts.append(String(format: NSLocalizedString("Times corrected: %@ dives.", bundle: .forAppLanguage(), value: "Times corrected: %@ dives.", comment: "Result in Settings → Data Management → Older Dive Times (Dive Computer Clock). %@ is the locale-formatted number of dives whose start moved."),
                                Double(corrected).localizedString(decimals: 0)))
        }
        if skipped == 1 {
            parts.append(NSLocalizedString("Left unchanged because it changed meanwhile: 1 dive.", bundle: .forAppLanguage(), value: "Left unchanged because it changed meanwhile: 1 dive.", comment: "Result in Settings → Data Management → Older Dive Times: exactly one dive deleted, edited or given a time zone (e.g. on another device) after it was read."))
        } else if skipped > 1 {
            parts.append(String(format: NSLocalizedString("Left unchanged because they changed meanwhile: %@ dives.", bundle: .forAppLanguage(), value: "Left unchanged because they changed meanwhile: %@ dives.", comment: "Result in Settings → Data Management → Older Dive Times: dives deleted, edited or given a time zone (e.g. on another device) after they were read. %@ is the locale-formatted number of dives."),
                                Double(skipped).localizedString(decimals: 0)))
        }
        return parts.joined(separator: " ")
    }

    private func exportMatchedText(exportDives: Int, checked: Int, matched: Int) -> String {
        if exportDives == 1 {
            return String(format: NSLocalizedString("Dives imported from MacDive matched: %@ of %@ (export: 1 dive).", bundle: .forAppLanguage(), value: "Dives imported from MacDive matched: %@ of %@ (export: 1 dive).", comment: "Result in Settings → Data Management → Older Dive Times after a MacDive XML export holding exactly one dive is added. The first %@ is the number of dives matched, the second the number of dives imported from MacDive still to review, both locale-formatted."),
                          Double(matched).localizedString(decimals: 0), Double(checked).localizedString(decimals: 0))
        }
        return String(format: NSLocalizedString("Dives imported from MacDive matched: %@ of %@ (export: %@ dives).", bundle: .forAppLanguage(), value: "Dives imported from MacDive matched: %@ of %@ (export: %@ dives).", comment: "Result in Settings → Data Management → Older Dive Times after a MacDive XML export is added. The first %@ is the number of dives matched, the second the number of dives imported from MacDive still to review, the third the number of dives in the export, all locale-formatted."),
               Double(matched).localizedString(decimals: 0), Double(checked).localizedString(decimals: 0),
               Double(exportDives).localizedString(decimals: 0))
    }

    private var unreadText: String {
        String(format: NSLocalizedString("Dives that could not be read, left unchanged: %@.", bundle: .forAppLanguage(), value: "Dives that could not be read, left unchanged: %@.", comment: "Note in Settings → Data Management → Older Dive Times. %@ is the locale-formatted number of dives."),
               Double(model.unreadCount).localizedString(decimals: 0))
    }

    /// What the site lookup sends, shown on the card (the details are in the info sheet).
    private var siteLookupDisclosure: String {
        String(format: NSLocalizedString("Each tap sends the coordinates of up to %@ dive sites to Apple Maps.", bundle: .forAppLanguage(), value: "Each tap sends the coordinates of up to %@ dive sites to Apple Maps.", comment: "Note under the dive-site lookup in Settings → Data Management → Older Dive Times. %@ is the locale-formatted maximum number of sites looked up per tap."),
               Double(ImportZoneReviewModel.maximumSiteLookups).localizedString(decimals: 0))
    }

    private var sitesLeftText: String {
        String(format: NSLocalizedString("Dive sites left to look up: %@", bundle: .forAppLanguage(), value: "Dive sites left to look up: %@", comment: "Count in Settings → Data Management → Older Dive Times. %@ is the locale-formatted number of dive sites not looked up yet."),
               Double(model.pendingSiteKeys.count).localizedString(decimals: 0))
    }

    @Environment(\.locale) private var locale

    /// "−1h", "+30m": the change a clock correction makes to the dives' start.
    private func correctionTitle(_ correction: Int) -> String {
        WallClock.signedDuration(Double(correction), locale: locale) ?? "—"
    }

    private var clockCorrectionMessage: String {
        String(format: NSLocalizedString("Each dive keeps its start; only the time zone it is read in is recorded. The time of %@ of these dives is also corrected to their dive site's local time, as when you edit a start time. Your other devices update as iCloud syncs.", bundle: .forAppLanguage(), value: "Each dive keeps its start; only the time zone it is read in is recorded. The time of %@ of these dives is also corrected to their dive site's local time, as when you edit a start time. Your other devices update as iCloud syncs.", comment: "Confirmation message in Settings → Data Management → Older Dive Times when Dive Computer Clock corrections are included. %@ is the locale-formatted number of dives whose time is corrected."),
               Double(model.selectedClockEntries.count).localizedString(decimals: 0))
    }
}

private extension ImportZoneReviewModel.Phase {
    var isLookingUpSites: Bool {
        if case .lookingUpSites = self { return true }
        return false
    }
}

// MARK: - Info

/// The details of Review Older Dive Times, opened from the page's "i" button: how each group,
/// the MacDive export, the site lookup and the clock check work.
private struct ImportZoneReviewInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Review Older Dives", systemImage: "clock.arrow.circlepath", color: .cyan) {
                        Text("Dives saved before this version of BlueDive did not record the time zone they were imported in. They show the right time on a device in that zone, but shift on a device set to another one. Give them that zone so their time shows the same everywhere.")
                        Text("Dives downloaded over Bluetooth are checked against the time their dive computer recorded. Dives imported from files or added by hand keep the time they show now.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    Divider()
                    section("Matches the MacDive Export", systemImage: "doc.badge.clock", color: .purple) {
                        Text("Imported from MacDive and found in the MacDive export you added: these dives show the time they had in MacDive.")
                    }
                    Divider()
                    section("Imported Here", systemImage: "checkmark.circle", color: .green) {
                        Text("The dive computer's time matches this device's time zone. Nothing changes on screen.")
                    }
                    Divider()
                    section("Downloaded at the Dive Site", systemImage: "mappin.and.ellipse", color: .blue) {
                        Text("The dive computer's time matches the dive site's time zone: these dives show the computer's time again.")
                    }
                    Divider()
                    section("Keep the Time Shown", systemImage: "clock", color: .secondary) {
                        Text("Nothing in these dives shows where they were imported (files, dives added by hand, or computers that cannot be checked): the time they show now is kept.")
                    }
                    Divider()
                    section("Needs Review", systemImage: "exclamationmark.triangle", color: .orange) {
                        Text("The dive computer's time matches neither this device's time zone nor the dive site's: downloaded elsewhere, or the start time was edited. Included dives show the computer's time.")
                    }
                    Divider()
                    section("MacDive Export", systemImage: "doc.badge.clock", color: .purple) {
                        Text("Dives imported from MacDive (with an earlier migration script or as a MacDive XML file) show their time in this device's time zone. Add the XML file you exported from MacDive to give each dive the time zone MacDive showed it in.")
                        Text("A dive is matched when the export has it with the same date, depth and duration (and computer serial, when both have one). A dive that could be either of two is matched only when its dive computer's clock or its dive site's time zone picks one; otherwise it is left out. The file is only read, never kept.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    Divider()
                    section("Look Up Dive Sites", systemImage: "mappin.and.ellipse", color: .blue) {
                        Text(verbatim: siteLookupDetails)
                    }
                    Divider()
                    section("Dive Computer Clock", systemImage: "clock.badge.exclamationmark", color: .orange) {
                        Text("These dives' time differs from their dive site's local time. Include them only if the dive computer's clock was not set to the site's time zone (for example, left on home time during a trip); if it was, leave them out.")
                        Text("Included dives get their time corrected when you record their time zones, once: their start moves to the dive site's local time, as when you edit its start time. Only dives whose time zone is recorded are corrected.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(Text("How It Works"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, systemImage: String, color: Color,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(color)
            content()
        }
    }

    private var siteLookupDetails: String {
        String(format: NSLocalizedString("Checks each dive site's time zone, to find Needs Review dives downloaded at their site, dives whose time is not the site's local time, and MacDive dives the export cannot tell apart. Each tap sends the coordinates of up to %@ dive sites to Apple Maps.", bundle: .forAppLanguage(), value: "Checks each dive site's time zone, to find Needs Review dives downloaded at their site, dives whose time is not the site's local time, and MacDive dives the export cannot tell apart. Each tap sends the coordinates of up to %@ dive sites to Apple Maps.", comment: "Details of the dive-site lookup in the info sheet of Settings → Data Management → Older Dive Times. %@ is the locale-formatted maximum number of sites looked up per tap."),
               Double(ImportZoneReviewModel.maximumSiteLookups).localizedString(decimals: 0))
    }
}

// MARK: - Dive list

/// The dives of one group, with the dive computer's time and the time shown now; each dive can
/// be left out.
private struct ImportZoneReviewDiveList: View {
    @Bindable var model: ImportZoneReviewModel
    let group: ImportZoneReviewModel.Group
    @Environment(DiveStore.self) private var store
    @Environment(\.locale) private var locale

    var body: some View {
        let summaries = Dictionary(store.cachedSummaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groupedList {
            Section {
                Toggle(isOn: groupBinding) { Text("Include These Dives") }
                    .fullWidthSwitch()
                    .disabled(model.isBusy)
            }
            Section {
                ForEach(model.entries(in: group)) { entry in
                    row(entry, summary: summaries[entry.id])
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: Text {
        switch group {
        case .macDiveExport: Text("Matches the MacDive Export")
        case .confirmed: Text("Imported Here")
        case .downloadedAtSite: Text("Downloaded at the Dive Site")
        case .keepShown: Text("Keep the Time Shown")
        case .needsReview: Text("Needs Review")
        }
    }

    private func row(_ entry: ImportZoneReviewModel.Entry, summary: DiveSummary?) -> some View {
        Toggle(isOn: includedBinding(entry.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: ImportZoneReviewText.title(summary))
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: timesText(entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if case .keepShown(_, let reason) = entry.verdict {
                    reasonText(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if case .matchesExport(_, let confirmation) = entry.verdict {
                    switch confirmation {
                    case .exportAlone:
                        EmptyView()
                    case .diveComputer:
                        Text("Picked among several MacDive dives by the dive computer's clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .diveSite:
                        Text("Picked among several MacDive dives by the dive site's time zone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .fullWidthSwitch()
        .disabled(model.isBusy)
    }

    /// Why a Keep the Time Shown dive could not be checked.
    private func reasonText(_ reason: ImportZoneReview.Evidence) -> Text {
        switch reason {
        case .noRawData: Text("No dive computer data (file import or added by hand)")
        case .unknownComputer: Text("Dive computer not recognized")
        case .unreadable: Text("Dive computer data could not be read")
        case .startChanged: Text("Start time edited after the download")
        case .hostZoneClock: Text("This dive computer does not record its time zone")
        case .clockNotInData: Text("This dive computer's data carries no clock time")
        case .recovered: Text(verbatim: "")
        }
    }

    /// "Computer: <date and time> · Shown now: <time>", each read in its own offset; for a
    /// dive without dive computer evidence, "Shown now: <date and time>".
    private func timesText(_ entry: ImportZoneReviewModel.Entry) -> String {
        let style = Date.FormatStyle.dateTime.day().month().year().hour().minute().locale(locale)
        let computerOffset: Int
        switch entry.verdict {
        case .needsReview(let recovered, _): computerOffset = recovered
        case .downloadedAtSite(let offset, _): computerOffset = offset
        case .confirmed(let offset): computerOffset = offset
        case .matchesExport(let offset, _):
            let timestamp = entry.candidate.timestamp
            let macDive = timestamp.formatted(style.inTimeZone(TimeZone(secondsFromGMT: offset) ?? .gmt))
            let shown = timestamp.formatted(Date.FormatStyle.dateTime.hour().minute().locale(locale).inTimeZone(model.deviceZone))
            return String(format: NSLocalizedString("MacDive: %@ · Shown now: %@", bundle: .forAppLanguage(), value: "MacDive: %@ · Shown now: %@", comment: "Row in Settings → Data Management → Older Dive Times for a dive found in the MacDive export. The first %@ is the date and time MacDive showed, the second the time the dive shows now."),
                          macDive, shown)
        case .keepShown:
            let shown = entry.candidate.timestamp.formatted(style.inTimeZone(model.deviceZone))
            return String(format: NSLocalizedString("Shown now: %@", bundle: .forAppLanguage(), value: "Shown now: %@", comment: "Row in Settings → Data Management → Older Dive Times for a dive whose time zone cannot be checked. %@ is the date and time the dive shows now."),
                          shown)
        }
        let timestamp = entry.candidate.timestamp
        let computer = timestamp.formatted(style.inTimeZone(TimeZone(secondsFromGMT: computerOffset) ?? .gmt))
        let shown = timestamp.formatted(Date.FormatStyle.dateTime.hour().minute().locale(locale).inTimeZone(model.deviceZone))
        return String(format: NSLocalizedString("Computer: %@ · Shown now: %@", bundle: .forAppLanguage(), value: "Computer: %@ · Shown now: %@", comment: "Row in Settings → Data Management → Older Dive Times. The first %@ is the date and time the dive computer recorded, the second the time the dive shows now."),
                      computer, shown)
    }

    private var groupBinding: Binding<Bool> {
        Binding(get: { model.includedGroups.contains(group) },
                set: { on in
                    if on { model.includedGroups.insert(group) } else { model.includedGroups.remove(group) }
                })
    }

    private func includedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { model.isIncluded(id, in: group) },
                set: { model.setIncluded($0, dive: id, in: group) })
    }
}

/// The dives of one clock correction, with the time shown now and the dive site's local time;
/// each dive can be left out.
private struct ClockCorrectionDiveList: View {
    @Bindable var model: ImportZoneReviewModel
    let correction: Int
    @Environment(DiveStore.self) private var store
    @Environment(\.locale) private var locale

    var body: some View {
        let summaries = Dictionary(store.cachedSummaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groupedList {
            Section {
                Toggle(isOn: correctionBinding) { Text("Correct These Dives") }
                    .fullWidthSwitch()
                    .disabled(model.isBusy)
            }
            Section {
                ForEach(model.clockEntries(correction: correction)) { entry in
                    Toggle(isOn: includedBinding(entry.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: ImportZoneReviewText.title(summaries[entry.id]))
                                .font(.subheadline.weight(.semibold))
                            Text(verbatim: timesText(entry))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fullWidthSwitch()
                    .disabled(model.isBusy)
                }
            }
        }
        .navigationTitle(Text("Dive Computer Clock"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// "Shown: <date and time> · At the dive site: <time>", each read in its own offset.
    private func timesText(_ entry: ImportZoneReviewModel.ClockEntry) -> String {
        let style = Date.FormatStyle.dateTime.day().month().year().hour().minute().locale(locale)
        let shownZone = TimeZone(secondsFromGMT: entry.shownOffsetSeconds) ?? .gmt
        let siteZone = TimeZone(secondsFromGMT: entry.shownOffsetSeconds + entry.correction) ?? .gmt
        let shown = entry.timestamp.formatted(style.inTimeZone(shownZone))
        let site = entry.timestamp.formatted(Date.FormatStyle.dateTime.hour().minute().locale(locale).inTimeZone(siteZone))
        return String(format: NSLocalizedString("Shown: %@ · At the dive site: %@", bundle: .forAppLanguage(), value: "Shown: %@ · At the dive site: %@", comment: "Row in Settings → Data Management → Older Dive Times (Dive Computer Clock). The first %@ is the date and time the dive shows now, the second the dive site's local time at that moment."),
                      shown, site)
    }

    private var correctionBinding: Binding<Bool> {
        Binding(get: { model.includedCorrections.contains(correction) },
                set: { on in
                    if on { model.includedCorrections.insert(correction) } else { model.includedCorrections.remove(correction) }
                })
    }

    private func includedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { model.isIncluded(id, correction: correction) },
                set: { model.setIncluded($0, dive: id, correction: correction) })
    }
}

/// Text shared by the review's dive lists.
private enum ImportZoneReviewText {
    /// "#137 · Site", the site alone, or "—".
    static func title(_ summary: DiveSummary?) -> String {
        guard let summary else { return "—" }
        let site = summary.siteName.isEmpty ? summary.location : summary.siteName
        if let number = summary.diveNumber {
            return "#\(Double(number).localizedString(decimals: 0))" + (site.isEmpty ? "" : " · \(site)")
        }
        return site.isEmpty ? "—" : site
    }
}

private extension View {
    /// The rounded card used by the Settings pages.
    func reviewCard() -> some View {
        self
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
