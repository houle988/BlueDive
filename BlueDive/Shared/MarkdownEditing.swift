import Foundation

// MARK: - Markdown Editing

/// The commands of the Edit Notes sheet's Markdown format bar (shown when Settings → Dive Profile
/// → Format notes as Markdown is on): each takes the note and the selection and returns the
/// edited note with the selection to show afterwards. They change the note only by adding or
/// removing Markdown markers (and a template's placeholder text) at the user's request.
///
/// Positions are `Character` offsets into the text, so the commands are pure and testable; the
/// sheet converts them from and to `TextSelection`'s `String.Index` values.
enum MarkdownEditing {

    /// An edited note and the selection to show (an insertion point when empty).
    struct Result: Equatable {
        let text: String
        let selection: Range<Int>
    }

    // MARK: Inline styles

    enum InlineStyle {
        case bold, italic, strikethrough, code

        var markerCharacter: Character {
            switch self {
            case .bold, .italic: return "*"
            case .strikethrough: return "~"
            case .code:          return "`"
            }
        }

        var markerWidth: Int {
            switch self {
            case .bold, .strikethrough: return 2
            case .italic, .code:        return 1
            }
        }

        /// Whether a run of `run` marker characters on each side applies this style. `*` is
        /// shared: a run of 3 is bold and italic, a run of 2 is bold only, a run of 1 italic only.
        func isApplied(byRun run: Int) -> Bool {
            switch self {
            case .bold:          return run == 2 || run == 3
            case .italic:        return run == 1 || run == 3
            case .strikethrough: return run == 2
            case .code:          return run == 1
            }
        }
    }

    /// Wraps the selection in the style's markers, or removes them when it already has the
    /// style (its markers just outside the selection or selected with it, on either side). With
    /// no selection the word at the cursor is used; between no word a pair of markers is
    /// inserted with the cursor inside it (or an empty pair at the cursor is removed). A
    /// selection over several lines styles each line, as Markdown styles do not span
    /// paragraphs, and starts after a line's list, heading or quote marker; inline code over
    /// several lines becomes a code block.
    static func toggle(_ style: InlineStyle, in text: String, selection: Range<Int>) -> Result {
        var chars = Array(text)
        var range = clamped(selection, count: chars.count)

        if range.isEmpty {
            range = wordRange(around: range.lowerBound, in: chars)
        }
        if range.isEmpty {
            // Not before or inside the line's block marker ("****- item"): at its text.
            let line = lineBounds(at: range.lowerBound, in: chars)
            let contentStart = line.lowerBound + blockMarkerLength(String(chars[line]))
            return toggleEmptyPair(style, chars: chars, at: max(range.lowerBound, contentStart))
        }
        let segments = lineSegments(in: range, chars: chars).compactMap { afterBlockMarker($0, chars: chars) }
        guard !segments.isEmpty else {
            // Only spaces, line breaks or block markers selected: an empty pair at the selection's
            // end, but never inside a marker ("#****# Title"): at the start of the line's text.
            let line = lineBounds(at: range.upperBound, in: chars)
            let contentStart = line.lowerBound + blockMarkerLength(String(chars[line]))
            return toggleEmptyPair(style, chars: chars, at: max(range.upperBound, contentStart))
        }

        let width = style.markerWidth
        let marker = Array(repeating: style.markerCharacter, count: width)
        let removals = segments.map { markerRanges(of: style, around: $0, chars: chars) }
        // A partly styled segment ("**a** b") loses its inner markers first, so it gets one pair
        // ("**a b**") instead of unbalanced ones. A segment that cannot be wrapped (a "~" or "`"
        // touching it) is left out of every decision.
        let wrapped = zip(segments, removals).map { segment, removal -> [Character]? in
            guard removal == nil else { return nil }
            let inner = removingInnerMarkers(of: style, from: Array(chars[segment]))
            return wouldLengthenRun(of: style, inner: inner, around: segment, chars: chars) ? nil : inner
        }
        // Removed only when every segment that can have the style has it, so a mixed selection
        // is styled whole.
        let removing = removals.contains { $0 != nil }
            && zip(removals, wrapped).allSatisfy { $0 != nil || $1 == nil }

        if style == .code, segments.count > 1, !removing {
            // Text on several lines: inline code cannot span them, a code block can.
            return insertCodeBlock(in: text, selection: selection)
        }

        var edits: [(range: Range<Int>, replacement: [Character])] = []
        for (segment, (removal, inner)) in zip(segments, zip(removals, wrapped)) {
            if removing {
                edits += (removal ?? []).map { ($0, []) }
            } else if let inner {
                edits.append((segment, marker + inner + marker))
            }
        }
        guard !edits.isEmpty else {
            // Nothing could be styled: the note and the selection stay as they were.
            return Result(text: text, selection: clamped(selection, count: chars.count))
        }
        // From the last edit, so the earlier offsets stay valid.
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            chars.replaceSubrange(edit.range, with: edit.replacement)
        }

        /// A position after the edits: moved by every edit that ends at or before it.
        func moved(_ offset: Int) -> Int {
            offset + edits.filter { $0.range.upperBound <= offset }
                .reduce(0) { $0 + $1.replacement.count - $1.range.count }
        }
        let first = moved(segments.first!.lowerBound)
        let last = moved(segments.last!.upperBound)
        if segments.count == 1 && !removing {
            // The styled text stays selected, inside its markers.
            return Result(text: String(chars), selection: (first + width)..<(last - width))
        }
        return Result(text: String(chars), selection: first..<last)
    }

    /// Whether wrapping would join a "~" or "`" already touching the text into a longer run
    /// ("~20" → "~~~20~~", where "~~~" at a line's start opens a code block). `*` runs of 3 are
    /// bold italic, so only strikethrough and code are checked.
    private static func wouldLengthenRun(of style: InlineStyle, inner: [Character], around segment: Range<Int>,
                                         chars: [Character]) -> Bool {
        guard style == .strikethrough || style == .code else { return false }
        let mark = style.markerCharacter
        return inner.first == mark || inner.last == mark
            || (segment.lowerBound > 0 && chars[segment.lowerBound - 1] == mark)
            || (segment.upperBound < chars.count && chars[segment.upperBound] == mark)
    }

    /// The markers that give `segment` the style, to remove: one on each side, just outside the
    /// segment or selected with it (a drag from one styled word to another on the next line has
    /// one of each), plus the style's paired markers between them ("**a** **b**" selected
    /// whole). nil when either side has none, or the markers between do not pair up.
    private static func markerRanges(of style: InlineStyle, around segment: Range<Int>,
                                     chars: [Character]) -> [Range<Int>]? {
        let mark = style.markerCharacter
        let width = style.markerWidth
        let before = run(of: mark, endingAt: segment.lowerBound, in: chars)
        let after = run(of: mark, startingAt: segment.upperBound, in: chars)
        let leading = run(of: mark, startingAt: segment.lowerBound, in: chars, limit: segment.upperBound)
        let trailing = run(of: mark, endingAt: segment.upperBound, in: chars, limit: segment.lowerBound)

        let left: Range<Int>
        var innerStart = segment.lowerBound
        if style.isApplied(byRun: before) {
            left = (segment.lowerBound - width)..<segment.lowerBound
        } else if style.isApplied(byRun: leading) {
            left = segment.lowerBound..<(segment.lowerBound + width)
            innerStart += leading
        } else {
            return nil
        }
        let right: Range<Int>
        var innerEnd = segment.upperBound
        if style.isApplied(byRun: after) {
            right = segment.upperBound..<(segment.upperBound + width)
        } else if style.isApplied(byRun: trailing) {
            right = (segment.upperBound - width)..<segment.upperBound
            innerEnd -= trailing
        } else {
            return nil
        }
        guard left.upperBound <= right.lowerBound, innerStart <= innerEnd else { return nil }

        let inner = styleRuns(of: style, in: chars, within: innerStart..<innerEnd)
        guard inner.count.isMultiple(of: 2) else { return nil }
        return [left, right] + inner.map { $0.lowerBound..<($0.lowerBound + width) }
    }

    /// The runs of the style's marker character within `range` that apply the style.
    private static func styleRuns(of style: InlineStyle, in chars: [Character],
                                  within range: Range<Int>) -> [Range<Int>] {
        let mark = style.markerCharacter
        var runs: [Range<Int>] = []
        var index = range.lowerBound
        while index < range.upperBound {
            guard chars[index] == mark else { index += 1; continue }
            let start = index
            while index < range.upperBound, chars[index] == mark { index += 1 }
            if style.isApplied(byRun: index - start) { runs.append(start..<index) }
        }
        return runs
    }

    /// The text with every run of the style's marker that applies the style shortened by the
    /// marker's width (a run of 3 `*` keeps the other style), when such runs pair up; else
    /// unchanged.
    private static func removingInnerMarkers(of style: InlineStyle, from text: [Character]) -> [Character] {
        let runs = styleRuns(of: style, in: text, within: 0..<text.count)
        guard !runs.isEmpty, runs.count.isMultiple(of: 2) else { return text }
        var result = text
        for run in runs.reversed() {
            result.removeSubrange(run.lowerBound..<(run.lowerBound + style.markerWidth))
        }
        return result
    }

    /// The segment without the part that lies in its line's block marker ("- ", "1. ", "## ",
    /// "> "), so a whole selected list item becomes "- **Turtle**", not "**- Turtle**". nil
    /// when nothing is left.
    private static func afterBlockMarker(_ segment: Range<Int>, chars: [Character]) -> Range<Int>? {
        let line = lineBounds(at: segment.lowerBound, in: chars)
        let contentStart = line.lowerBound + blockMarkerLength(String(chars[line]))
        guard segment.lowerBound < contentStart else { return segment }
        let trimmedSegment = trimmed(min(contentStart, segment.upperBound)..<segment.upperBound, chars: chars)
        return trimmedSegment.isEmpty ? nil : trimmedSegment
    }

    /// The length of a line's block markers: quote markers, indentation, then a heading or list
    /// marker.
    private static func blockMarkerLength(_ line: String) -> Int {
        let (quote, rest) = splitQuote(line)
        let (indent, body) = split(rest)
        var length = quote.count + indent.count
        if let level = headingLevel(body) {
            length += level + (body.dropFirst(level).first == " " ? 1 : 0)
        } else {
            length += max(bulletMarkerLength(body), numberMarkerLength(body))
        }
        return length
    }

    private static func toggleEmptyPair(_ style: InlineStyle, chars: [Character], at offset: Int) -> Result {
        var chars = chars
        let width = style.markerWidth
        let mark = style.markerCharacter
        let before = run(of: mark, endingAt: offset, in: chars)
        let after = run(of: mark, startingAt: offset, in: chars)
        if before == after, style.isApplied(byRun: before), before >= width {
            // Between two styled spans ("**a**|**b**") the markers belong to them: nothing to do
            // (removing them would merge the spans).
            let outerBefore = offset - before - 1
            let outerAfter = offset + after
            if outerBefore >= 0, outerAfter < chars.count,
               isWordCharacter(chars[outerBefore]), isWordCharacter(chars[outerAfter]) {
                return Result(text: String(chars), selection: offset..<offset)
            }
            // An empty pair just inserted: pressing the button again removes it.
            chars.removeSubrange(offset..<(offset + width))
            chars.removeSubrange((offset - width)..<offset)
            return Result(text: String(chars), selection: (offset - width)..<(offset - width))
        }
        if (style == .strikethrough || style == .code), before > 0 || after > 0 {
            // Next to a "~" or "`" already there, a pair would make a longer run of them.
            return Result(text: String(chars), selection: offset..<offset)
        }
        chars.insert(contentsOf: Array(repeating: mark, count: 2 * width), at: offset)
        return Result(text: String(chars), selection: (offset + width)..<(offset + width))
    }

    // MARK: Line prefixes

    enum LinePrefix: Equatable {
        case heading(Int), bullet, numbered, quote
    }

    /// Adds the prefix to every line the selection touches, or removes it when they all have
    /// it. A heading of another level is replaced; a bullet becomes a number and back. Blank
    /// lines are left alone (quotes mark them too, so the quote stays one block), except when
    /// only blank lines are touched (a new line: "- " starts the list there). Numbers count up
    /// per indentation level.
    static func toggle(_ prefix: LinePrefix, in text: String, selection: Range<Int>) -> Result {
        let chars = Array(text)
        let range = clamped(selection, count: chars.count)
        let block = lineBlock(covering: range, chars: chars)
        let pieces = splitLines(chars[block])
        let lines = pieces.map(\.line)

        let isBlank = { (line: String) in line.allSatisfy(\.isWhitespace) }
        let hasText = lines.contains { !isBlank($0) }
        let targets = lines.indices.filter { prefix == .quote || !hasText || !isBlank(lines[$0]) }

        // A quote's blank lines are marked too, but whether it is removed depends on its text.
        let checked = hasText ? targets.filter { !isBlank(lines[$0]) } : targets
        let removing = !checked.isEmpty && checked.allSatisfy { has(prefix, lines[$0]) }
        var counters: [Int: Int] = [:]
        var newLines = lines
        for index in targets {
            let line = lines[index]
            if removing {
                newLines[index] = removed(prefix, from: line)
                continue
            }
            // Headings and list markers go after the line's quote markers ("> - Turtle").
            let (quote, rest) = splitQuote(line)
            let (indent, body) = split(rest)
            switch prefix {
            case .heading(let level):
                // A list item becomes a heading of its text.
                newLines[index] = quote + indent + String(repeating: "#", count: level) + " "
                    + stripHeading(stripListMarker(body))
            case .bullet:
                guard !has(.bullet, line) else { continue }
                newLines[index] = quote + indent + "- " + stripListMarker(body)
            case .numbered:
                counters = counters.filter { $0.key <= indent.count }
                let number = (counters[indent.count] ?? 0) + 1
                counters[indent.count] = number
                newLines[index] = quote + indent + "\(number). " + stripListMarker(body)
            case .quote:
                guard !has(.quote, line) else { continue }
                // An empty line inside a quoted block gets a bare ">" (it only joins the block);
                // any other line, spaces included, gets "> " before it, which removing the
                // quote takes off again, so the line comes back as it was.
                newLines[index] = line.isEmpty && hasText ? ">" : "> " + line
            }
        }

        // Each line keeps its own line break ("\r\n" in an imported note stays as it was).
        let newBlock = zip(newLines, pieces).map { $0 + $1.separator }.joined()
        let newText = String(chars[..<block.lowerBound]) + newBlock + String(chars[block.upperBound...])
        let newCount = newBlock.count
        if range.isEmpty {
            // The cursor keeps its place in the line's text.
            let delta = newCount - block.count
            let cursor = min(max(range.lowerBound + delta, block.lowerBound), block.lowerBound + newCount)
            return Result(text: newText, selection: cursor..<cursor)
        }
        return Result(text: newText, selection: block.lowerBound..<(block.lowerBound + newCount))
    }

    private static func has(_ prefix: LinePrefix, _ line: String) -> Bool {
        let (_, body) = split(splitQuote(line).rest)
        switch prefix {
        case .heading(let level):
            return headingLevel(body) == level
        case .bullet:
            return bulletMarkerLength(body) > 0
        case .numbered:
            return numberMarkerLength(body) > 0
        case .quote:
            return !quoteLevelEnds(line).isEmpty
        }
    }

    private static func removed(_ prefix: LinePrefix, from line: String) -> String {
        let (quote, rest) = splitQuote(line)
        let (indent, body) = split(rest)
        switch prefix {
        case .heading:
            return quote + indent + stripHeading(body)
        case .bullet, .numbered:
            return quote + indent + stripListMarker(body)
        case .quote:
            // One level removed, with its spaces; a line inside the quote without ">" (a blank
            // one) keeps its text.
            guard let firstLevel = quoteLevelEnds(line).first else { return line }
            return String(line.dropFirst(firstLevel))
        }
    }

    /// Where each quote level of a line ends: each ">" (after at most 3 spaces) with the space
    /// after it. "> > Calm" → [2, 4]; empty when the line is not quoted.
    private static func quoteLevelEnds(_ line: String) -> [Int] {
        let chars = Array(line)
        var ends: [Int] = []
        var index = 0
        while true {
            var next = index
            var spaces = 0
            while next < chars.count, chars[next] == " ", spaces < 3 {
                next += 1
                spaces += 1
            }
            guard next < chars.count, chars[next] == ">" else { break }
            next += 1
            if next < chars.count, chars[next] == " " { next += 1 }
            ends.append(next)
            index = next
        }
        return ends
    }

    /// The line's quote markers and the rest.
    private static func splitQuote(_ line: String) -> (quote: String, rest: String) {
        let length = quoteLevelEnds(line).last ?? 0
        return (String(line.prefix(length)), String(line.dropFirst(length)))
    }

    /// The lines of a block with the line break after each (none after the last).
    private static func splitLines(_ chars: ArraySlice<Character>) -> [(line: String, separator: String)] {
        var pieces: [(line: String, separator: String)] = []
        var current = ""
        for char in chars {
            if char.isNewline {
                pieces.append((current, String(char)))
                current = ""
            } else {
                current.append(char)
            }
        }
        pieces.append((current, ""))
        return pieces
    }

    /// The line's leading spaces and tabs, and the rest.
    private static func split(_ line: String) -> (indent: String, body: String) {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        return (String(indent), String(line.dropFirst(indent.count)))
    }

    /// The level of an ATX heading ("## Title" → 2), else nil.
    private static func headingLevel(_ body: String) -> Int? {
        let hashes = body.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = body.dropFirst(hashes)
        return rest.isEmpty || rest.first == " " ? hashes : nil
    }

    private static func stripHeading(_ body: String) -> String {
        guard let level = headingLevel(body) else { return body }
        var rest = body.dropFirst(level)
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }

    /// Length of a "- ", "* " or "+ " marker, else 0.
    private static func bulletMarkerLength(_ body: String) -> Int {
        let chars = Array(body.prefix(2))
        guard chars.count == 2, "-*+".contains(chars[0]), chars[1] == " " else { return 0 }
        return 2
    }

    /// Length of a "12. " or "12) " marker, else 0.
    private static func numberMarkerLength(_ body: String) -> Int {
        let digits = body.prefix { $0.isASCII && $0.isNumber }.count
        guard (1...9).contains(digits) else { return 0 }
        let rest = Array(body.dropFirst(digits).prefix(2))
        guard rest.count == 2, rest[0] == "." || rest[0] == ")", rest[1] == " " else { return 0 }
        return digits + 2
    }

    private static func stripListMarker(_ body: String) -> String {
        let length = max(bulletMarkerLength(body), numberMarkerLength(body))
        return String(body.dropFirst(length))
    }

    // MARK: List continuation

    /// After a line break typed at `offset` (the break's own offset in `text`): continues the
    /// list item or quote of the line before it with the same marker ("- ", the next number,
    /// "> ", with the same indentation). When that item is empty (nothing after its marker,
    /// before or after the cursor), Return removes the break and steps back one level instead,
    /// as Notes and GitHub do: a nested item becomes an item of its parent list, an item inside
    /// a quote leaves the list but stays in the quote, and an empty top-level item or quote line
    /// ends it. nil when the line is neither, or inside a code block.
    static func continueList(afterLineBreakAt offset: Int, in text: String) -> Result? {
        let chars = Array(text)
        guard offset >= 0, offset < chars.count, chars[offset].isNewline else { return nil }
        let lineStart = lineBounds(at: offset, in: chars).lowerBound
        guard !isInsideCodeBlock(lineStart: lineStart, chars: chars) else { return nil }
        let line = String(chars[lineStart..<offset])
        guard let item = ListLine(line) else { return nil }

        let nextLine = (offset + 1)..<lineBounds(at: offset + 1, in: chars).upperBound
        let isEmptyItem = item.content.allSatisfy(\.isWhitespace)
            && chars[nextLine].allSatisfy(\.isWhitespace)

        if isEmptyItem {
            let replacement: String
            if item.marker.isEmpty {
                // An empty quote line: one quote level less ("> > " → "> ", "> " → "").
                let levels = quoteLevelEnds(line)
                replacement = String(line.prefix(levels.dropLast().last ?? 0))
            } else if !item.indent.isEmpty {
                // A nested item: an item of the parent list, under its parent.
                let parent = parentItem(of: item, before: lineStart, chars: chars)
                replacement = item.quote + (parent.map { $0.indent + $0.nextMarker } ?? "")
            } else {
                // Leaves the list; inside a quote the line stays quoted.
                replacement = item.quote
            }
            var edited = chars
            edited.remove(at: offset)
            edited.replaceSubrange(lineStart..<offset, with: Array(replacement))
            let cursor = lineStart + replacement.count
            return Result(text: String(edited), selection: cursor..<cursor)
        }
        var prefix = item.quote + item.indent + item.nextMarker
        if item.marker.isEmpty, item.quote.last == ">" { prefix += " " }
        var edited = chars
        // The text moved to the new item ("- Green| turtle") loses its leading spaces, which the
        // marker replaces.
        let movedSpaces = chars[nextLine].prefix { $0 == " " || $0 == "\t" }.count
        edited.removeSubrange((offset + 1)..<(offset + 1 + movedSpaces))
        edited.insert(contentsOf: Array(prefix), at: offset + 1)
        let cursor = offset + 1 + prefix.count
        return Result(text: String(edited), selection: cursor..<cursor)
    }

    /// A line read as a list item or a quote line: its quote markers, indentation, list marker
    /// (empty for a quote line without one) and text.
    private struct ListLine {
        let quote: String
        let indent: String
        let marker: String
        let content: Substring

        init?(_ line: String) {
            (quote, _) = MarkdownEditing.splitQuote(line)
            let rest = String(line.dropFirst(quote.count))
            guard !MarkdownEditing.isThematicBreak(rest) else { return nil }
            let (indent, body) = MarkdownEditing.split(rest)
            let length = max(MarkdownEditing.bulletMarkerLength(body), MarkdownEditing.numberMarkerLength(body))
            if length > 0 {
                self.indent = indent
                marker = String(body.prefix(length))
                content = body.dropFirst(length)
            } else if !quote.isEmpty {
                self.indent = ""
                marker = ""
                content = Substring(rest)
            } else {
                return nil
            }
        }

        /// The marker of the item after this one: the same bullet, or the next number.
        var nextMarker: String {
            let digits = marker.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty else { return marker }
            let delimiter = marker.dropFirst(digits.count).prefix(1)
            return "\((Int(digits) ?? 0) + 1)\(delimiter) "
        }
    }

    /// Whether the line is a horizontal rule: 3 or more "-", "*" or "_", only spaces between.
    private static func isThematicBreak(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " && $0 != "\t" }
        guard let mark = marks.first, "-*_".contains(mark) else { return false }
        return marks.count >= 3 && marks.allSatisfy { $0 == mark }
    }

    /// The nearest list item above `lineStart` in the same quote that is less indented than
    /// `item`; nil when a less indented line that is not a list item comes first.
    private static func parentItem(of item: ListLine, before lineStart: Int, chars: [Character]) -> ListLine? {
        var end = lineStart - 1
        while end >= 0 {
            var start = end
            while start > 0, !chars[start - 1].isNewline { start -= 1 }
            let line = String(chars[start..<end])
            if let candidate = ListLine(line), candidate.quote == item.quote, !candidate.marker.isEmpty {
                if candidate.indent.count < item.indent.count { return candidate }
            } else if !line.allSatisfy(\.isWhitespace),
                      split(splitQuote(line).rest).indent.count < item.indent.count {
                return nil
            }
            end = start - 1
        }
        return nil
    }

    /// Whether the line starting at `lineStart` is inside a fenced code block, read as the
    /// renderer reads fences (`MarkdownParser.FenceTracker`).
    private static func isInsideCodeBlock(lineStart: Int, chars: [Character]) -> Bool {
        var fences = MarkdownParser.FenceTracker()
        var start = 0
        for offset in 0..<lineStart where chars[offset].isNewline {
            _ = fences.read(String(chars[start..<offset]))
            start = offset + 1
        }
        return fences.isInCode
    }

    // MARK: Links

    /// Makes the selection a link's text, with the cursor where the address goes
    /// ("[text](https://|)"). A selected address becomes the link's address, with the cursor in
    /// the empty text; no selection gives "[|](https://)".
    static func insertLink(in text: String, selection: Range<Int>) -> Result {
        var chars = Array(text)
        let range = trimmed(clamped(selection, count: chars.count), chars: chars)
        let selected = String(chars[range])
        let scheme = "https://"
        let link: String
        let cursor: Int
        if selected.contains(where: \.isNewline) {
            // A link's text stays on one line: insert an empty link at the selection's end.
            return insertLink(in: text, selection: range.upperBound..<range.upperBound)
        } else if selected.hasPrefix("http://") || selected.hasPrefix("https://") {
            link = "[](\(selected))"
            cursor = range.lowerBound + 1
        } else if selected.isEmpty {
            link = "[](\(scheme))"
            cursor = range.lowerBound + 1
        } else {
            link = "[\(selected)](\(scheme))"
            cursor = range.lowerBound + selected.count + 3 + scheme.count
        }
        chars.replaceSubrange(range, with: Array(link))
        return Result(text: String(chars), selection: cursor..<cursor)
    }

    // MARK: Blocks

    /// Puts the selected lines in a fenced code block, or inserts an empty one with the cursor
    /// inside it. When the lines are already a code block (their fences just above and below,
    /// or selected with them), the fences are removed instead.
    static func insertCodeBlock(in text: String, selection: Range<Int>) -> Result {
        let chars = Array(text)
        let range = clamped(selection, count: chars.count)
        if let removed = removingFences(around: range, chars: chars) {
            return removed
        }
        if overlapsCodeBlock(range, chars: chars) {
            // Partly code already (or an unclosed fence): new fences would mix with its own.
            return Result(text: text, selection: range)
        }
        if range.isEmpty {
            return insertBlock("```\n\n```", selectingFrom: 4, length: 0, in: chars, at: range.lowerBound)
        }
        let block = lineBlock(covering: range, chars: chars)
        let inner = String(chars[block])
        return replaceWithBlock(block, by: "```\n" + inner + "\n```",
                                selectingFrom: 4, length: inner.count, in: chars)
    }

    /// The table template's header placeholders in the app's language (shared by the format bar
    /// and the syntax help, so the two always match).
    @MainActor
    static func localizedTableHeaders() -> (String, String) {
        (NSLocalizedString("Column 1", bundle: Bundle.forAppLanguage(), value: "Column 1",
                           comment: "Placeholder header of a table inserted in the dive notes"),
         NSLocalizedString("Column 2", bundle: Bundle.forAppLanguage(), value: "Column 2",
                           comment: "Placeholder header of a table inserted in the dive notes"))
    }

    /// A fenced code block: the line ranges of its opening and closing fences (nil while it is
    /// left open, running to the end of the note).
    private struct CodeBlock {
        let open: Range<Int>
        let close: Range<Int>?

        /// From its opening fence to its closing one (or the end of the note).
        func span(count: Int) -> ClosedRange<Int> {
            open.lowerBound...(close?.upperBound ?? count)
        }
    }

    /// The note's code blocks, read in one pass as the renderer reads them
    /// (`MarkdownParser.FenceTracker`): which fence opens a block and which one closes it.
    private static func codeBlocks(in chars: [Character]) -> [CodeBlock] {
        var tracker = MarkdownParser.FenceTracker()
        var blocks: [CodeBlock] = []
        var opening: Range<Int>?
        var start = 0
        for offset in 0...chars.count where offset == chars.count || chars[offset].isNewline {
            let line = start..<offset
            let wasInCode = tracker.isInCode
            if tracker.read(String(chars[line])) {
                if !wasInCode {
                    opening = line
                } else if let open = opening {
                    blocks.append(CodeBlock(open: open, close: line))
                    opening = nil
                }
            }
            start = offset + 1
        }
        if let open = opening {
            blocks.append(CodeBlock(open: open, close: nil))
        }
        return blocks
    }

    /// The code block around the selection without its fences, when the selected lines are
    /// inside one closed block (its fences may be selected too); the selection keeps its place
    /// in the block's text. nil otherwise.
    private static func removingFences(around range: Range<Int>, chars: [Character]) -> Result? {
        let lines = lineBlock(covering: range, chars: chars)
        guard let block = codeBlocks(in: chars).first(where: { block in
            guard let close = block.close else { return false }
            return block.open.lowerBound <= lines.lowerBound && lines.upperBound <= close.upperBound
        }), let close = block.close else { return nil }

        // The block's text: between the opening fence's line break and the closing fence's.
        let contentStart = block.open.upperBound + 1
        let contentEnd = max(contentStart, close.lowerBound - 1)
        let text = String(chars[..<block.open.lowerBound]) + String(chars[contentStart..<contentEnd])
            + String(chars[close.upperBound...])
        // An offset on a fence line goes to the nearest end of the text.
        let moved = { (offset: Int) in block.open.lowerBound + min(max(offset, contentStart), contentEnd) - contentStart }
        return Result(text: text, selection: moved(range.lowerBound)..<moved(range.upperBound))
    }

    /// Whether the selected lines overlap a code block they are not inside of: wrapping them
    /// in new fences would mix those with the block's own.
    private static func overlapsCodeBlock(_ range: Range<Int>, chars: [Character]) -> Bool {
        let lines = lineBlock(covering: range, chars: chars)
        return codeBlocks(in: chars).contains { $0.span(count: chars.count).overlaps(lines.lowerBound...lines.upperBound) }
    }

    /// Inserts a two-column table with the given header placeholders, the first one selected
    /// so typing replaces it. (A table whose header cells are empty draws nothing.)
    static func insertTable(in text: String, selection: Range<Int>,
                            headers: (String, String)) -> Result {
        let chars = Array(text)
        let range = clamped(selection, count: chars.count)
        let table = "| \(headers.0) | \(headers.1) |\n| --- | --- |\n|  |  |"
        return insertBlock(table, selectingFrom: 2, length: headers.0.count, in: chars, at: range.upperBound)
    }

    /// Inserts a horizontal rule, with the cursor on the line after it.
    static func insertRule(in text: String, selection: Range<Int>) -> Result {
        let chars = Array(text)
        let range = clamped(selection, count: chars.count)
        return insertBlock("---", selectingFrom: 3, length: 0, in: chars, at: range.upperBound,
                           cursorAfterBlock: true)
    }

    /// Inserts `block` on lines of its own: on the cursor's line when it is blank, else after
    /// it. A blank line separates it from text before and after (without one, "---" under text
    /// is read as a heading underline and text under a table as one of its rows).
    private static func insertBlock(_ block: String, selectingFrom start: Int, length: Int,
                                    in chars: [Character], at offset: Int,
                                    cursorAfterBlock: Bool = false) -> Result {
        let lineRange = lineBlock(covering: offset..<offset, chars: chars)
        let lineIsBlank = chars[lineRange].allSatisfy(\.isWhitespace)
        let target = lineIsBlank ? lineRange : lineRange.upperBound..<lineRange.upperBound
        return replaceWithBlock(target, by: block, selectingFrom: start, length: length, in: chars,
                                cursorAfterBlock: cursorAfterBlock)
    }

    private static func replaceWithBlock(_ target: Range<Int>, by block: String,
                                         selectingFrom start: Int, length: Int,
                                         in chars: [Character],
                                         cursorAfterBlock: Bool = false) -> Result {
        let before = chars[..<target.lowerBound]
        let after = chars[target.upperBound...]
        let lead: String
        if before.isEmpty || before.suffix(2).allSatisfy(\.isNewline) && before.count >= 2 {
            lead = ""
        } else if before.last?.isNewline == true {
            lead = before.count == 1 ? "" : "\n"
        } else {
            lead = "\n\n"
        }
        let trail: String
        if after.isEmpty {
            trail = cursorAfterBlock ? "\n" : ""
        } else if after.prefix(2).count == 2 && after.prefix(2).allSatisfy(\.isNewline) {
            trail = ""
        } else if after.first?.isNewline == true {
            trail = "\n"
        } else {
            trail = "\n\n"
        }
        let newText = String(before) + lead + block + trail + String(after)
        let blockStart = before.count + lead.count
        if cursorAfterBlock {
            // On the line after the block.
            let cursor = blockStart + block.count + 1
            return Result(text: newText, selection: cursor..<cursor)
        }
        return Result(text: newText, selection: (blockStart + start)..<(blockStart + start + length))
    }

    // MARK: Helpers

    private static func clamped(_ range: Range<Int>, count: Int) -> Range<Int> {
        let lower = min(max(range.lowerBound, 0), count)
        let upper = min(max(range.upperBound, lower), count)
        return lower..<upper
    }

    /// The range without its leading and trailing whitespace.
    private static func trimmed(_ range: Range<Int>, chars: [Character]) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, chars[lower].isWhitespace { lower += 1 }
        while upper > lower, chars[upper - 1].isWhitespace { upper -= 1 }
        return lower..<upper
    }

    private static func isWordCharacter(_ char: Character) -> Bool {
        char.isLetter || char.isNumber
    }

    /// The word the cursor touches (letters and digits, with an apostrophe, hyphen or
    /// underscore between two of them: "don't", "Coral-reef"), else the empty range at the
    /// cursor.
    private static func wordRange(around offset: Int, in chars: [Character]) -> Range<Int> {
        func isWordPart(_ index: Int) -> Bool {
            if isWordCharacter(chars[index]) { return true }
            guard "'\u{2019}-_".contains(chars[index]), index > 0, index + 1 < chars.count else { return false }
            return isWordCharacter(chars[index - 1]) && isWordCharacter(chars[index + 1])
        }
        var lower = offset
        var upper = offset
        while lower > 0, isWordPart(lower - 1) { lower -= 1 }
        while upper < chars.count, isWordPart(upper) { upper += 1 }
        return lower..<upper
    }

    /// The selection's part on each line, without leading and trailing whitespace; lines with
    /// none are skipped.
    private static func lineSegments(in range: Range<Int>, chars: [Character]) -> [Range<Int>] {
        var segments: [Range<Int>] = []
        var start = range.lowerBound
        for offset in range.lowerBound...range.upperBound
        where offset == range.upperBound || chars[offset].isNewline {
            let segment = trimmed(start..<offset, chars: chars)
            if !segment.isEmpty { segments.append(segment) }
            start = offset + 1
        }
        return segments
    }

    /// The line containing `offset`, without its line break (an offset on a line break belongs
    /// to the line it ends).
    private static func lineBounds(at offset: Int, in chars: [Character]) -> Range<Int> {
        var lower = min(offset, chars.count)
        while lower > 0, !chars[lower - 1].isNewline { lower -= 1 }
        var upper = min(offset, chars.count)
        while upper < chars.count, !chars[upper].isNewline { upper += 1 }
        return lower..<upper
    }

    /// The whole lines the range touches, without their final line break. A selection ending
    /// at the start of a line (a whole line selected with its break) leaves that line out.
    private static func lineBlock(covering range: Range<Int>, chars: [Character]) -> Range<Int> {
        var lower = range.lowerBound
        while lower > 0, !chars[lower - 1].isNewline { lower -= 1 }
        var upper = range.upperBound
        if upper > range.lowerBound, upper > 0, chars[upper - 1].isNewline { upper -= 1 }
        while upper < chars.count, !chars[upper].isNewline { upper += 1 }
        return lower..<max(lower, upper)
    }

    private static func run(of mark: Character, endingAt offset: Int, in chars: [Character],
                            limit: Int = 0) -> Int {
        var count = 0
        while offset - count > limit, chars[offset - count - 1] == mark { count += 1 }
        return count
    }

    private static func run(of mark: Character, startingAt offset: Int, in chars: [Character],
                            limit: Int? = nil) -> Int {
        let end = limit ?? chars.count
        var count = 0
        while offset + count < end, chars[offset + count] == mark { count += 1 }
        return count
    }
}
