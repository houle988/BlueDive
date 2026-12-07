import Foundation
import SwiftData
import DiveComputerKit

// MARK: - Import Zone Review Reader

/// Reads, off the MainActor, every dive without an import time zone and what its stored data
/// says about the zone it was downloaded in (`ImportZoneReview.Evidence`), for Review Older Dive
/// Times. Each dive's raw dive computer bytes are parsed again for their clock time only
/// (`DiveParser.clockTime`), in worker tasks of 200-dive batches, each batch in a fresh
/// `ModelContext` (author `"BlueDive.importZoneReview"`) so the raw bytes are released with it.
/// It reads saved values: the review page saves the main context before it starts.
/// Single, cancellable caller (the review page), so it is called directly rather than through
/// `DiveStore` (CLAUDE.md, "Store-backed readers"), like `DiveGasReader`. The dives to review
/// are fetched whole (their raw bytes are parsed); the claimants (`recordedKeys`) only with the
/// fields of their match key (`propertiesToFetch`).
nonisolated enum ImportZoneReviewReader {
    static let author = "BlueDive.importZoneReview"

    /// A dive computer's libdivecomputer identity, from `DeviceFingerprint` or the known
    /// devices, to parse its dives' raw bytes.
    struct ComputerIdentity: Sendable, Hashable {
        let family: DeviceFamily
        let modelID: UInt32
    }

    /// The identities the reader may use for a dive: by normalised serial
    /// (`DeviceStorage.normalizedSerial`), else (no serial, or one this logbook does not know) by
    /// computer name, then the catalog model of that name.
    struct ComputerIdentities: Sendable {
        var bySerial: [String: [ComputerIdentity]] = [:]
        var byName: [String: [ComputerIdentity]] = [:]

        /// By serial, else by a known computer's name, else by the catalog's model of that name
        /// (a dive from a computer this logbook never downloaded, e.g. one migrated from MacDive).
        /// Names compare ignoring case (`nameKey`); nothing else about them is guessed.
        func candidates(serial: String?, name: String) -> [ComputerIdentity] {
            if let serial, !serial.isEmpty,
               let found = bySerial[DeviceStorage.normalizedSerial(serial)], !found.isEmpty {
                return found
            }
            let key = Self.nameKey(name)
            if let found = byName[key], !found.isEmpty { return found }
            return DeviceCatalog.supportedModels.first { Self.nameKey($0.name) == key }
                .map { [ComputerIdentity(family: $0.family, modelID: $0.modelID)] } ?? []
        }

        /// The key `byName` is keyed by: the name trimmed and lowercased.
        static func nameKey(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    /// One dive to review.
    struct Candidate: Sendable, Identifiable, Hashable {
        let id: UUID
        let persistentID: PersistentIdentifier
        let timestamp: Date
        let evidence: ImportZoneReview.Evidence
        /// The dive's Site Details coordinates: the entry point, else the exit point.
        let latitude: Double?
        let longitude: Double?
        /// What the dive is compared with a MacDive export's dives on.
        var exportKey: ImportZoneReview.ExportMatchKey? = nil
        /// Whether a MacDive export can give the dive its offset: a dive imported from MacDive
        /// (`sourceImport` "MacDive": the migration script or the MacDive XML import). Every
        /// other dive only claims the export dives it resembles (`ImportZoneReview.matchExport`).
        var isMacDiveImport = false
    }

    /// What a read gives: the dives to review and the dives skipped (a batch that failed to load).
    struct Result: Sendable {
        let candidates: [Candidate]
        let skipped: Int
    }

    /// The dives without an import offset, newest first, with their evidence; nil when
    /// cancelled or when the dives cannot be listed. A dive whose batch fails to load is left
    /// out (`skipped` counts them; a dive given an offset meanwhile is not counted). `progress` gets the number of dives read so far.
    /// `@concurrent`: the whole read, its first fetches included, runs off the MainActor (the
    /// app target's nonisolated async functions otherwise run on their caller's actor).
    @concurrent
    static func read(container: ModelContainer, identities: ComputerIdentities,
                     progress: @escaping @Sendable (Int, Int) -> Void) async -> Result? {
        guard let reviewed = await readCandidates(container: container, identities: identities, progress: progress)
        else { return nil }
        return Result(candidates: reviewed.candidates, skipped: reviewed.skipped)
    }

    /// The export keys of every dive that has an import offset, whatever its source (a dive
    /// re-downloaded over Bluetooth is the same dive as its MacDive copy), 200 per fetch in a
    /// fresh context; nil when cancelled or when they cannot be listed (a match could then take
    /// an export dive that is another dive's). Read only when a MacDive export is accepted, or
    /// again by a new review while one is loaded: they matter to the matching alone, and a
    /// logbook downloaded over Bluetooth has many.
    @concurrent
    static func recordedKeys(container: ModelContainer) async -> [ImportZoneReview.ExportMatchKey]? {
        let ids: [PersistentIdentifier]
        do {
            let context = ModelContext(container)
            context.author = author
            ids = try context.fetchIdentifiers(FetchDescriptor<Dive>(predicate: #Predicate {
                $0.importUTCOffsetSeconds != nil
            }))
        } catch {
            return nil
        }
        var keys: [ImportZoneReview.ExportMatchKey] = []
        keys.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: 200) {
            if Task.isCancelled { return nil }
            let batch = Array(ids[start..<min(start + 200, ids.count)])
            let part: [ImportZoneReview.ExportMatchKey]? = autoreleasepool {
                let context = ModelContext(container)
                context.author = author
                var descriptor = FetchDescriptor<Dive>(predicate: #Predicate { batch.contains($0.persistentModelID) })
                // Only the fields of the match key.
                descriptor.propertiesToFetch = [\.id, \.timestamp, \.maxDepth, \.importDistanceUnit, \.duration,
                                                \.durationSeconds, \.computerSerialNumber]
                return (try? context.fetch(descriptor))?.map(exportKey(for:))
            }
            guard let part else { return nil }
            keys.append(contentsOf: part)
        }
        return keys
    }

    private static func readCandidates(container: ModelContainer, identities: ComputerIdentities,
                                       progress: @escaping @Sendable (Int, Int) -> Void) async -> (candidates: [Candidate], skipped: Int)? {
        let ids: [PersistentIdentifier]
        do {
            let context = ModelContext(container)
            context.author = author
            // Unsorted: sorting identifiers throws in SwiftData (`sortingPendingChangesWithIdentifiers`);
            // the candidates are sorted once read.
            ids = try context.fetchIdentifiers(FetchDescriptor<Dive>(predicate: #Predicate { $0.importUTCOffsetSeconds == nil }))
        } catch {
            return nil
        }
        guard !ids.isEmpty else { return ([], 0) }
        progress(0, ids.count)

        // One core left for the interface, at most 8 workers.
        let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount - 1, 8))
        let chunkSize = max(200, (ids.count + workers - 1) / workers)
        let chunks = stride(from: 0, to: ids.count, by: chunkSize).map {
            Array(ids[$0..<min($0 + chunkSize, ids.count)])
        }
        let counter = ProgressCounter(total: ids.count, report: progress)
        return await withTaskGroup(of: (candidates: [Candidate], failed: Int)?.self) { group in
            for chunk in chunks {
                group.addTask(priority: .userInitiated) {
                    readChunk(container: container, ids: chunk, identities: identities, counter: counter)
                }
            }
            var candidates: [Candidate] = []
            candidates.reserveCapacity(ids.count)
            var failed = 0
            for await part in group {
                guard let part else {
                    group.cancelAll()
                    return nil
                }
                candidates.append(contentsOf: part.candidates)
                failed += part.failed
            }
            if Task.isCancelled { return nil }
            candidates.sort { $0.timestamp > $1.timestamp }
            return (candidates, failed)
        }
    }

    /// One worker: the dives fetched 200 at a time by identifier, each batch in a fresh context.
    /// `failed` counts the dives of batches that could not be fetched (a dive given an offset
    /// meanwhile is simply not listed, not counted).
    private static func readChunk(container: ModelContainer, ids: [PersistentIdentifier], identities: ComputerIdentities,
                                  counter: ProgressCounter) -> (candidates: [Candidate], failed: Int)? {
        var result: [Candidate] = []
        result.reserveCapacity(ids.count)
        var failed = 0
        for start in stride(from: 0, to: ids.count, by: 200) {
            if Task.isCancelled { return nil }
            let batch = Array(ids[start..<min(start + 200, ids.count)])
            let part: [Candidate]? = autoreleasepool {
                let context = ModelContext(container)
                context.author = author
                let descriptor = FetchDescriptor<Dive>(predicate: #Predicate { batch.contains($0.persistentModelID) })
                guard let dives = try? context.fetch(descriptor) else { return nil }
                // A dive given an offset since the list was read (another device) is not listed.
                return dives.filter { $0.importUTCOffsetSeconds == nil }
                    .map { candidate(for: $0, identities: identities) }
            }
            if let part { result.append(contentsOf: part) } else { failed += batch.count }
            counter.add(batch.count)
        }
        return (result, failed)
    }

    private static func candidate(for dive: Dive, identities: ComputerIdentities) -> Candidate {
        let raw = dive.rawDiveComputerData.flatMap { $0.isEmpty ? nil : $0 }
        // The dive's Site Details position (filled from the computer's GPS at download, for every
        // brand that records one): the entry point, else the exit point.
        let entry = dive.siteLatitude.flatMap { latitude in dive.siteLongitude.map { (latitude, $0) } }
        let exit = dive.exitLatitude.flatMap { latitude in dive.exitLongitude.map { (latitude, $0) } }
        let position = entry ?? exit
        return Candidate(id: dive.id, persistentID: dive.persistentModelID, timestamp: dive.timestamp,
                         evidence: evidence(raw: raw, timestamp: dive.timestamp,
                                            computers: identities.candidates(serial: dive.computerSerialNumber,
                                                                             name: dive.computerName)),
                         latitude: position?.0, longitude: position?.1, exportKey: exportKey(for: dive),
                         isMacDiveImport: dive.sourceImport?.caseInsensitiveCompare("MacDive") == .orderedSame)
    }

    /// The MacDive export match key of a dive: depth in metres, and the recorded seconds while
    /// they still round to `duration` (the `consistentDurationSeconds` rule), else the minutes.
    private static func exportKey(for dive: Dive) -> ImportZoneReview.ExportMatchKey {
        let depth = dive.importDistanceUnit.lowercased() == "feet" ? dive.maxDepth / 3.28084 : dive.maxDepth
        let seconds = dive.durationSeconds.flatMap { Dive.roundedMinutes(fromSeconds: $0) == dive.duration ? Double($0) : nil }
            ?? Double(dive.duration) * 60
        return .init(id: dive.id, timestamp: dive.timestamp, maxDepthMeters: depth, durationSeconds: seconds,
                     serial: dive.computerSerialNumber ?? "")
    }

    /// The evidence from a dive's raw bytes, trying each identity until one parses them. A
    /// Shearwater dive is also tried decompressed: other apps (MacDive, so the MacDive migration
    /// script) store the compressed stream the computer sends (`ShearwaterDownload`).
    static func evidence(raw: Data?, timestamp: Date, computers: [ComputerIdentity]) -> ImportZoneReview.Evidence {
        guard let raw else { return .noRawData }
        guard !computers.isEmpty else { return .unknownComputer }
        if computers.contains(where: { DiveParser.clockMissingFromData(family: $0.family, data: raw) }) {
            return .clockNotInData
        }
        // Decompressed only when the stored bytes do not parse (BlueDive's own downloads are
        // already decompressed), and at most once for all identities.
        var decompressed: Data??
        func parsed(_ computer: ComputerIdentity) -> DiveClockTime? {
            if let clock = try? DiveParser.clockTime(family: computer.family, modelID: computer.modelID, data: raw) {
                return clock
            }
            guard computer.family == .shearwaterPetrel else { return nil }
            if decompressed == nil { decompressed = .some(ShearwaterDownload.decompressed(raw)) }
            guard let data = decompressed ?? nil else { return nil }
            return try? DiveParser.clockTime(family: computer.family, modelID: computer.modelID, data: data)
        }
        func evidence(of clock: DiveClockTime, _ computer: ComputerIdentity) -> ImportZoneReview.Evidence {
            ImportZoneReview.evidence(
                clock: clock.components, reportedOffsetSeconds: clock.reportedUTCOffsetSeconds,
                clockMayBeReadInHostZone: DiveParser.clockMayBeReadInHostZone(computer.family),
                timestamp: timestamp)
        }
        for computer in computers {
            guard let clock = parsed(computer) else { continue }
            let found = evidence(of: clock, computer)
            // Compressed bytes the parser read without an error but whose clock is not this
            // dive's (far from the start, or no offset): try the decompressed stream as well.
            if computer.family == .shearwaterPetrel, found == .unreadable || found == .startChanged {
                if decompressed == nil { decompressed = .some(ShearwaterDownload.decompressed(raw)) }
                if let data = decompressed ?? nil,
                   let clock = try? DiveParser.clockTime(family: computer.family, modelID: computer.modelID, data: data),
                   case .recovered = evidence(of: clock, computer) {
                    return evidence(of: clock, computer)
                }
            }
            return found
        }
        return .unreadable
    }

    /// Dives read so far, across workers.
    private final class ProgressCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var done = 0
        private let total: Int
        private let report: @Sendable (Int, Int) -> Void

        init(total: Int, report: @escaping @Sendable (Int, Int) -> Void) {
            self.total = total
            self.report = report
        }

        func add(_ count: Int) {
            lock.lock()
            done += count
            let now = done
            lock.unlock()
            report(now, total)
        }
    }
}
