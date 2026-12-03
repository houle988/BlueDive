import Foundation

/// The dive numbers a file import assigns (`ContentView.commitParsedDives`).
///
/// A dive keeping its file's number (Continue Numbering off, or a BlueDive XML dive) keeps it
/// when the file has one; every other dive gets the next number after its diver's highest dive
/// number, as a Bluetooth download does. Each diver's dives are numbered in date order (dives
/// without a date last, in file order), whatever order the file lists them in.
nonisolated enum ImportDiveNumbering {
    struct Candidate {
        /// The dive's position in the parsed file.
        let index: Int
        let date: Date?
        let fileNumber: Int?
        /// The diver resolved at import (embedded name, else the gear computer's diver).
        let diverName: String
        let keepsFileNumber: Bool

        var needsNumber: Bool { !keepsFileNumber || fileNumber == nil }
    }

    /// The divers whose highest dive number is needed.
    static func diversNeedingNumbers(_ dives: [Candidate]) -> Set<String> {
        Set(dives.filter(\.needsNumber).map(\.diverName))
    }

    /// The number assigned to each numbered dive, by its index; a dive absent from the result
    /// keeps its file's number. `highestByDiver`: each diver's highest dive number in the
    /// logbook (absent or 0 when the diver has none). A diver whose next number would pass
    /// `Int.max` (a huge number kept from an earlier file) gets no more numbers instead of a trap.
    static func assignedNumbers(for dives: [Candidate], highestByDiver: [String: Int]) -> [Int: Int] {
        // A stable sort: same dates (or none) keep the file's order.
        let ordered = dives.enumerated()
            .filter { $0.element.needsNumber }
            .sorted { lhs, rhs in
                switch (lhs.element.date, rhs.element.date) {
                case let (l?, r?) where l != r: return l < r
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.offset < rhs.offset
                }
            }
            .map(\.element)
        var next: [String: Int] = [:]
        var exhausted: Set<String> = []
        var assigned: [Int: Int] = [:]
        for dive in ordered where !exhausted.contains(dive.diverName) {
            let number: Int
            if let following = next[dive.diverName] {
                number = following
            } else if let highest = highestByDiver[dive.diverName] {
                guard highest < Int.max else {
                    exhausted.insert(dive.diverName)
                    continue
                }
                number = highest + 1
            } else {
                number = 1
            }
            assigned[dive.index] = number
            if number == Int.max {
                exhausted.insert(dive.diverName)
            } else {
                next[dive.diverName] = number + 1
            }
        }
        return assigned
    }
}
