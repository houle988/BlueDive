import Foundation

/// A dive search text, read once for all the dives it is compared with: the dive list's search
/// (`DiveStore`), Edit Multiple Dives, Merge Dives and the copy-from-dive search use it, so a dive
/// number is matched the same way everywhere.
nonisolated struct DiveSearch {
    /// The text as typed (trimmed, not empty).
    let text: String
    /// The digits of a dive number typed as the app shows it ("#1,234", "1 234": "1234"),
    /// else nil.
    let numberDigits: String?

    init(_ text: String) {
        self.text = text
        // Only a number written as the app shows it: an optional "#", then ASCII digits, in
        // groups of three after the first when split by a grouping separator. "12.5" or
        // "1-2" are not dive numbers and must not match 125 or 12.
        var rest = Substring(text)
        if rest.first == "#" { rest = rest.dropFirst() }
        let separators: Set<Character> = [",", ".", "'", "’", " ", "\u{00A0}", "\u{202F}"]
        let groups = rest.split(omittingEmptySubsequences: false, whereSeparator: { separators.contains($0) })
        if let first = groups.first, !first.isEmpty,
           groups.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
           groups.count == 1 || (first.count <= 3 && groups.dropFirst().allSatisfy { $0.count == 3 }) {
            numberDigits = groups.joined()
        } else {
            numberDigits = nil
        }
    }

    /// Whether the text matches a dive number: as plain digits, or as a number typed the
    /// way dive numbers are shown, with the region's grouping separator or a "#".
    func matchesNumber(_ diveNumber: Int?) -> Bool {
        guard let diveNumber else { return false }
        let number = String(diveNumber)
        return number.contains(text) || (numberDigits.map { number.contains($0) } ?? false)
    }
}
