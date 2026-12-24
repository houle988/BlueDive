import Foundation
import SwiftData

/// The dive numbers and the first surface interval a Bluetooth download gives its new dives,
/// per diver. Shared by the import (`importDownloadedDives`) and by saving a download's new
/// dives for a diver from the sync results (a dive computer added to Equipment there), so the
/// dives get the same values as if the diver had been known when they were downloaded.
///
/// Neither runs Auto Sequence: the Bluetooth import never does (CLAUDE.md); the card runs it
/// after saving, when it is on (`resequenceAfterDiverChange`), as Move to Diver does.
@MainActor
enum BluetoothBatchSequencing {

    /// The highest dive number of the diver's dives (dives without a diver for ""), 0 when none.
    /// Stored `diverName` values are always trimmed, so the comparison is done in the store.
    static func highestDiveNumber(forDiver diverName: String, in context: ModelContext) -> Int {
        let target = diverName.trimmingCharacters(in: .whitespaces)
        var descriptor = FetchDescriptor<Dive>(
            predicate: #Predicate<Dive> { dive in
                dive.diveNumber != nil && dive.diverName == target
            },
            sortBy: [SortDescriptor(\Dive.diveNumber, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first?.diveNumber) ?? 0
    }

    /// The end of the latest dive before `date`, for the first downloaded dive's surface interval:
    /// the diver's latest dive, or, for "", the latest dive of any diver.
    ///
    /// Scoped to the diver so that, in a shared logbook, the surface interval is not computed
    /// against another diver's dive. But not for "" (a computer without a diver in Equipment, the
    /// common case): scoping on "" would match only dives without a diver, silently dropping the
    /// surface interval for logbooks whose dives carry a real diver name.
    static func previousDiveEndTime(before date: Date, diverName: String, in context: ModelContext) -> Date? {
        let target = diverName.trimmingCharacters(in: .whitespaces)
        let predicate: Predicate<Dive> = target.isEmpty
            ? #Predicate<Dive> { dive in dive.timestamp < date }
            : #Predicate<Dive> { dive in dive.timestamp < date && dive.diverName == target }
        var descriptor = FetchDescriptor<Dive>(predicate: predicate, sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let previous = try? context.fetch(descriptor).first else { return nil }
        // End time = start time + its computer/file time, else its minutes
        return previous.timestamp.addingTimeInterval(Double(previous.consistentDurationSeconds ?? previous.duration * 60))
    }

    /// Saves for `diverName` the dives a download added without a diver: they take the dive
    /// numbers that follow the diver's highest one, in date order, as the import gives them.
    /// `firstOfDownload` is the dive created from the download's first (oldest) dive, when that
    /// one was new: its surface interval was measured from the dive before it in the logbook,
    /// which depends on the diver, so it is measured again from the diver's own previous dive.
    /// The other dives' surface intervals were measured from the download's previous dive and
    /// do not change. Does not save.
    static func assign(_ dives: [Dive], toDiver diverName: String,
                       firstOfDownload: PersistentIdentifier?, in context: ModelContext) {
        let target = diverName.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, !dives.isEmpty else { return }
        let sorted = dives.sorted { $0.timestamp < $1.timestamp }

        // Read before any dive changes diver, as the import reads it before inserting.
        var nextDiveNumber = highestDiveNumber(forDiver: target, in: context) + 1
        let first = sorted.first { $0.persistentModelID == firstOfDownload }
        let previousEnd = first.map { previousDiveEndTime(before: $0.timestamp, diverName: target, in: context) }

        for dive in sorted {
            dive.diverName = target
            dive.diveNumber = nextDiveNumber
            nextDiveNumber += 1
        }
        if let first, let previousEnd {
            let interval = DiveImportMapper.surfaceInterval(from: previousEnd, to: first.timestamp)
            first.surfaceInterval = interval.text
            first.isRepetitiveDive = interval.isRepetitive
        }
    }

    /// The fields `assign` writes, kept before it runs so a failed save can put back exactly
    /// these dives' values without `rollback()`, which would also discard any other unsaved
    /// change of the main context.
    struct AssignedValues {
        private let values: [(dive: Dive, diverName: String, diveNumber: Int?,
                              surfaceInterval: String, isRepetitive: Bool)]

        init(_ dives: [Dive]) {
            values = dives.map { ($0, $0.diverName, $0.diveNumber, $0.surfaceInterval, $0.isRepetitiveDive) }
        }

        func restore() {
            for value in values where !value.dive.isDeleted && value.dive.modelContext != nil {
                value.dive.diverName = value.diverName
                value.dive.diveNumber = value.diveNumber
                value.dive.surfaceInterval = value.surfaceInterval
                value.dive.isRepetitiveDive = value.isRepetitive
            }
        }
    }
}
