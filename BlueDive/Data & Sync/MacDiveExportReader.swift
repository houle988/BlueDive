import Foundation

// MARK: - MacDive Export Reader

/// Reads, off the MainActor, the few fields Review Older Dive Times matches a MacDive XML
/// export on (`ImportZoneReview.ExportDive`): each top-level dive's `<date>`, `<maxDepth>`,
/// `<duration>` and `<serial>`, and the file's `<units>` (feet for Imperial and Canadian). Streams the file (an export with
/// samples can reach hundreds of megabytes) and skips everything else, samples included.
///
/// `<date>` is read as clock components, not as a moment: MacDive writes the clock time it shows
/// (in the dive's own MacDive zone) with no zone, and the match compares that clock time with
/// the stored start. So no `DateFormatter` (and no `TimeZone.current`) is involved.
nonisolated enum MacDiveExportReader {

    enum Failure: Error, Sendable {
        /// The file could not be opened or is not XML.
        case unreadable
        /// A MacDive export that ends in an XML error (a file cut short, e.g. a download that
        /// did not complete): refused, since a dive missing from it could let a neighbour take
        /// its export dive.
        case incomplete
        /// XML, but not a MacDive logbook export (no `<dives>` root), or one without dives.
        case notMacDiveExport
    }

    /// The export's dives; nil when cancelled.
    static func read(url: URL) throws(Failure) -> [ImportZoneReview.ExportDive]? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let stream = InputStream(url: url) else { throw .unreadable }
        let parser = XMLParser(stream: stream)
        let delegate = Delegate()
        parser.delegate = delegate
        let parsed = parser.parse()
        if Task.isCancelled { return nil }
        guard let root = delegate.rootName else { throw .unreadable }
        guard root == "dives" else { throw .notMacDiveExport }
        guard parsed else { throw .incomplete }
        guard !delegate.dives.isEmpty else { throw .notMacDiveExport }
        return delegate.dives
    }

    /// "yyyy-MM-dd HH:mm:ss" (seconds optional) as clock components read in UTC.
    static func clockAsUTC(_ text: String) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "-" || $0 == " " || $0 == ":" || $0 == "T" })
        guard parts.count == 5 || parts.count == 6 else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        var components = DateComponents()
        components.year = numbers[0]
        components.month = numbers[1]
        components.day = numbers[2]
        components.hour = numbers[3]
        components.minute = numbers[4]
        components.second = numbers.count == 6 ? numbers[5] : 0
        guard components.isValidDate(in: WallClock.utcCalendar) else { return nil }
        return WallClock.utcCalendar.date(from: components)
    }

    /// A decimal as MacDive writes it ("11.40"; a comma accepted as well).
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            .flatMap { $0.isFinite ? $0 : nil }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var dives: [ImportZoneReview.ExportDive] = []
        /// The root element's name, once read.
        var rootName: String?
        private var inFeet = false
        /// Elements open below the root: 1 is `<units>` or `<dive>`, 2 a dive's own field.
        private var depth = 0
        private var inDive = false
        private var text = ""
        private var date: Date?
        private var maxDepth: Double?
        private var duration: Double?
        private var serial = ""
        private var elementCount = 0

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            elementCount += 1
            if elementCount % 5_000 == 0, Task.isCancelled {
                parser.abortParsing()
                return
            }
            if depth == 0 {
                rootName = elementName
                if elementName != "dives" { parser.abortParsing() }
            } else if depth == 1, elementName == "dive" {
                inDive = true
                date = nil
                maxDepth = nil
                duration = nil
                serial = ""
            }
            depth += 1
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            // Only the fields read: the root's `<units>` and a dive's own fields.
            if depth == 2 || (inDive && depth == 3) { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?) {
            depth -= 1
            if depth == 1, elementName == "units" {
                // MacDive's unit systems: Metric exports metres; Imperial and Canadian (feet,
                // °C, PSI) export feet, as the migration script's unit table reads them.
                let units = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                inFeet = units == "imperial" || units == "canadian"
            } else if inDive, depth == 2 {
                switch elementName {
                case "date": date = MacDiveExportReader.clockAsUTC(text)
                case "maxDepth": maxDepth = MacDiveExportReader.number(text)
                case "duration": duration = MacDiveExportReader.number(text)
                case "serial": serial = text.trimmingCharacters(in: .whitespacesAndNewlines)
                default: break
                }
            } else if inDive, depth == 1, elementName == "dive" {
                inDive = false
                if let date, let maxDepth, let duration {
                    // Metres, as the dives' depths are compared.
                    dives.append(.init(clockAsUTC: date, maxDepthMeters: inFeet ? maxDepth / 3.28084 : maxDepth,
                                       durationSeconds: duration, serial: serial))
                }
            }
            text = ""
        }
    }
}
