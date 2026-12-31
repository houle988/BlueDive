import Foundation

/// The number of dives a download will deliver, read from libdivecomputer's progress values
/// for the families whose backend counts them before the first dive (Docs/DECISIONS.md L23).
///
/// libdivecomputer reports no dive count. Some backends, however, compare their dive list
/// with the fingerprint before downloading any dive and then set the progress maximum to one
/// step per dive to download, on top of what they already read:
/// - Shearwater (`shearwater_petrel.c`): `NSTEPS` (10 000) per manifest page read, plus one
///   per dive to download (deleted dives left out), set once the manifest is read and kept
///   until the end. The number of pages is not known here, but the event announcing that
///   maximum has `current` = the pages read; the maximum differs from every earlier one (the
///   last page always lowers it) and no later event goes below that `current`, so the
///   lowest `current` seen with the latest maximum is where the dives begin.
/// - Halcyon Symbios (`halcyon_symbios.c`), Cressi Goa (`cressi_goa.c`) and Deepblu Cosmiq
///   (`deepblu_cosmiq.c`): `(dives + 1) * NSTEPS` (1 000), one step for the logbook or
///   headers read first. Deepblu announces `(all dives + 1)` steps from position 0 during its
///   header pass, which equals the final maximum when every dive is new, so the lowest
///   `current` cannot be used there: the count is `maximum / step − 1`.
///
/// A remainder means the backend no longer fills its progress this way (a libdivecomputer
/// update): no count then, never an estimate.
struct ExpectedDiveCount {

    enum Rule: Equatable {
        /// Dives = (maximum − lowest current seen with that maximum) / step.
        case fromLowestCurrent(step: UInt32)
        /// Dives = maximum / step − 1 (one step for the logbook).
        case afterOneStep(step: UInt32)
    }

    /// How the dive count is read for a family, nil for the families not counted here.
    static func rule(for family: DeviceFamily) -> Rule? {
        switch family {
        case .shearwaterPetrel: .fromLowestCurrent(step: 10_000)
        case .halcyonSymbios, .cressiGoa, .deepbluCosmiq: .afterOneStep(step: 1_000)
        default: nil
        }
    }

    private var maximum: UInt32?
    private var lowestCurrent: UInt32 = 0

    /// Records one `DC_EVENT_PROGRESS`, every one of them (not the throttled stream).
    mutating func record(current: UInt32, maximum: UInt32) {
        if maximum != self.maximum {
            self.maximum = maximum
            lowestCurrent = current
        } else {
            lowestCurrent = min(lowestCurrent, current)
        }
    }

    /// The dives the backend will deliver, read when its first dive arrives (the dive list has
    /// been read by then); nil for other families or when the values do not divide exactly.
    func count(for family: DeviceFamily) -> Int? {
        guard let rule = Self.rule(for: family), let maximum, maximum != UInt32.max else { return nil }
        switch rule {
        case .fromLowestCurrent(let step):
            guard maximum > lowestCurrent else { return nil }
            let remaining = maximum - lowestCurrent
            guard remaining % step == 0 else { return nil }
            return Int(remaining / step)
        case .afterOneStep(let step):
            guard maximum > step, maximum % step == 0 else { return nil }
            return Int(maximum / step) - 1
        }
    }
}
