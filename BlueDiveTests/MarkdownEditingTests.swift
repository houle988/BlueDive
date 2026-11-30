import Foundation
import Testing
@testable import BlueDive

/// `MarkdownEditing`, the commands of the Edit Notes sheet's Markdown format bar. A `|` in the
/// expected text marks the cursor, `[` `]` a selection (the helpers place them).
struct MarkdownEditingTests {

    // MARK: Helpers

    /// Text with `|` (cursor) or `[`…`]` (selection) markers → plain text and offsets.
    private func parse(_ marked: String) -> (String, Range<Int>) {
        var text = ""
        var lower = 0
        var upper: Int?
        for char in marked {
            switch char {
            case "|": lower = text.count; upper = text.count
            case "[": lower = text.count
            case "]": upper = text.count
            default: text.append(char)
            }
        }
        return (text, lower..<(upper ?? lower))
    }

    private func render(_ result: MarkdownEditing.Result) -> String {
        var chars = Array(result.text)
        if result.selection.isEmpty {
            chars.insert("|", at: result.selection.lowerBound)
        } else {
            chars.insert("]", at: result.selection.upperBound)
            chars.insert("[", at: result.selection.lowerBound)
        }
        return String(chars)
    }

    private func inline(_ style: MarkdownEditing.InlineStyle, _ marked: String) -> String {
        let (text, range) = parse(marked)
        return render(MarkdownEditing.toggle(style, in: text, selection: range))
    }

    private func line(_ prefix: MarkdownEditing.LinePrefix, _ marked: String) -> String {
        let (text, range) = parse(marked)
        return render(MarkdownEditing.toggle(prefix, in: text, selection: range))
    }

    // MARK: Inline styles

    @Test func boldWrapsAndUnwrapsSelection() {
        #expect(inline(.bold, "A [green] turtle") == "A **[green]** turtle")
        #expect(inline(.bold, "A **[green]** turtle") == "A [green] turtle")
        #expect(inline(.bold, "A [**green**] turtle") == "A [green] turtle")
    }

    @Test func boldUsesWordAtCursor() {
        #expect(inline(.bold, "A gr|een turtle") == "A **[green]** turtle")
    }

    @Test func emptyPairInsertedThenRemoved() {
        #expect(inline(.bold, "Seen: |") == "Seen: **|**")
        #expect(inline(.bold, "Seen: **|**") == "Seen: |")
        #expect(inline(.code, "x |") == "x `|`")
    }

    @Test func italicAndBoldCombine() {
        #expect(inline(.italic, "**[word]**") == "***[word]***")
        #expect(inline(.italic, "***[word]***") == "**[word]**")
        #expect(inline(.bold, "***[word]***") == "*[word]*")
        // Italic inside bold markers is not italic: it is added, not removed.
        #expect(inline(.bold, "*[word]*") == "***[word]***")
    }

    @Test func selectionWhitespaceStaysOutsideMarkers() {
        #expect(inline(.strikethrough, "A[ green ]turtle") == "A ~~[green]~~ turtle")
    }

    @Test func multiLineSelectionStylesEachLine() {
        #expect(inline(.bold, "[one\n\ntwo]") == "[**one**\n\n**two**]")
        #expect(inline(.bold, "[**one**\n\n**two**]") == "[one\n\ntwo]")
    }

    @Test func partlyStyledSelectionGetsOnePair() {
        #expect(inline(.bold, "[**a** b]") == "**[a b]**")
        #expect(inline(.italic, "[*a* b]") == "*[a b]*")
        // Bold inside the selection keeps its bold when italic is added around it.
        #expect(inline(.italic, "[**a** b]") == "*[**a** b]*")
        // An unpaired marker is left as typed.
        #expect(inline(.bold, "[a ** b]") == "**[a ** b]**")
    }

    @Test func separatelyStyledWordsAreUnstyledTogether() {
        #expect(inline(.bold, "[**a** **b**]") == "[a b]")
        #expect(inline(.italic, "[*a* and *b*]") == "[a and b]")
        #expect(inline(.bold, "**[a** **b]**") == "[a b]")
    }

    @Test func dragAcrossStyledLinesRemovesTheStyle() {
        #expect(inline(.bold, "**[a**\n**b]**") == "[a\nb]")
    }

    @Test func styleStartsAfterBlockMarkers() {
        #expect(inline(.bold, "[- Turtle]") == "- **[Turtle]**")
        #expect(inline(.bold, "[# Title]") == "# **[Title]**")
        #expect(inline(.italic, "[* item]") == "* *[item]*")
        #expect(inline(.bold, "[> 1. Calm]") == "> 1. **[Calm]**")
        // The selection then starts at the first item's text.
        #expect(inline(.bold, "[- a\n- b]") == "- [**a**\n- **b**]")
        #expect(inline(.bold, "[- **a**\n- **b**]") == "- [a\n- b]")
    }

    @Test func cursorBetweenStyledSpansChangesNothing() {
        #expect(inline(.bold, "**a**|**b**") == "**a**|**b**")
        #expect(inline(.code, "`a`|`b`") == "`a`|`b`")
        // An empty pair inside punctuation is still removed.
        #expect(inline(.bold, "(**|**)") == "(|)")
    }

    @Test func markerOnlySelectionPutsPairAtLineText() {
        #expect(inline(.bold, "[#]# Title") == "## **|**Title")
        #expect(inline(.bold, "[1]2. Step") == "12. **|**Step")
    }

    @Test func cursorBeforeBlockMarkerPutsPairAtLineText() {
        #expect(inline(.bold, "|- item") == "- **|**item")
        #expect(inline(.bold, "1.| step") == "1. **|**step")
        #expect(inline(.italic, "|# Title") == "# *|*Title")
        #expect(inline(.bold, "|> quote") == "> **|**quote")
    }

    @Test func wordIncludesApostrophesAndHyphens() {
        #expect(inline(.bold, "do|n't") == "**[don't]**")
        #expect(inline(.bold, "Coral-re|ef") == "**[Coral-reef]**")
        #expect(inline(.bold, "it\u{2019}|s") == "**[it\u{2019}s]**")
        // Not at a word's edge: "a -b" bolds "b" only.
        #expect(inline(.bold, "a -|b") == "a -**[b]**")
    }

    @Test func strikethroughNeverLengthensATildeRun() {
        // "~20" is "about 20": wrapping it would make "~~~", a code fence at a line's start.
        #expect(inline(.strikethrough, "~[20] min") == "~[20] min")
        #expect(inline(.strikethrough, "~2|0 min") == "~2|0 min")
        #expect(inline(.code, "`[a]") == "`[a]")
        // A partly struck selection is still struck whole.
        #expect(inline(.strikethrough, "[~~a~~ b]") == "~~[a b]~~")
    }

    @Test func inlineCodeOnALineBreakOnlyInsertsAPair() {
        #expect(inline(.code, "First line[\n]Second") == "First line\n`|`Second")
    }

    @Test func multiLineInlineCodeBecomesCodeBlock() {
        #expect(inline(.code, "[a\nb]") == "```\n[a\nb]\n```")
    }

    // MARK: Line prefixes

    @Test func bulletOnBlankLineStartsList() {
        #expect(line(.bullet, "|") == "- |")
        #expect(line(.bullet, "Notes\n|") == "Notes\n- |")
    }

    @Test func bulletTogglesEveryLineSkippingBlankOnes() {
        #expect(line(.bullet, "[a\n\nb]") == "[- a\n\n- b]")
        #expect(line(.bullet, "[- a\n\n- b]") == "[a\n\nb]")
    }

    @Test func numberedCountsPerIndentAndReplacesBullets() {
        #expect(line(.numbered, "[- a\n- b\n  - c\n- d]") == "[1. a\n2. b\n  1. c\n3. d]")
        #expect(line(.numbered, "[1. a\n2. b]") == "[a\nb]")
    }

    @Test func headingReplacesOtherLevelAndKeepsCursor() {
        #expect(line(.heading(2), "Ti|tle") == "## Ti|tle")
        #expect(line(.heading(1), "## Ti|tle") == "# Ti|tle")
        #expect(line(.heading(1), "# Ti|tle") == "Ti|tle")
    }

    @Test func quoteMarksBlankLinesAndRemovesOneLevel() {
        #expect(line(.quote, "[a\n\nb]") == "[> a\n>\n> b]")
        #expect(line(.quote, "[> a\n>\n> b]") == "[a\n\nb]")
    }

    @Test func quoteOnBlankLineLeavesRoomToType() {
        #expect(line(.quote, "|") == "> |")
        #expect(line(.quote, "Notes\n|") == "Notes\n> |")
        #expect(line(.quote, "> |") == "|")
    }

    @Test func quoteRemovalKeepsUnquotedLinesAndFindsIndentedQuotes() {
        #expect(line(.quote, "[> a\n   \n> b]") == "[a\n   \nb]")
        #expect(line(.quote, "[  > a]") == "[a]")
        #expect(line(.quote, "[> > a]") == "[> a]")
        #expect(line(.quote, "[    > a]") == "[>     > a]")
    }

    @Test func listAndHeadingMarkersGoAfterQuoteMarkers() {
        #expect(line(.bullet, "> Tur|tle") == "> - Tur|tle")
        #expect(line(.bullet, "> - Tur|tle") == "> Tur|tle")
        #expect(line(.numbered, "> - Tur|tle") == "> 1. Tur|tle")
        #expect(line(.heading(2), "> Ca|lm") == "> ## Ca|lm")
        // A list item becomes a heading of its text.
        #expect(line(.heading(2), "- it|em") == "## it|em")
    }

    @Test func quoteKeepsSpaceOnlyLines() {
        #expect(line(.quote, "[c\n  ]") == "[> c\n>   ]")
        #expect(line(.quote, "[> c\n>   ]") == "[c\n  ]")
    }

    @Test func wholeLineSelectionWithBreakLeavesNextLineAlone() {
        #expect(line(.bullet, "[a\n]b") == "[- a]\nb")
    }

    @Test func lineBreaksAreKeptAsTyped() {
        let result = MarkdownEditing.toggle(.bullet, in: "a\r\nb", selection: 0..<3)
        #expect(result.text == "- a\r\n- b")
    }

    // MARK: List continuation

    /// Types a line break at the cursor, then continues the list.
    private func pressReturn(_ marked: String) -> String? {
        let (text, range) = parse(marked)
        var chars = Array(text)
        chars.insert("\n", at: range.lowerBound)
        return MarkdownEditing.continueList(afterLineBreakAt: range.lowerBound, in: String(chars))
            .map(render)
    }

    @Test func returnContinuesBulletsNumbersAndQuotes() {
        #expect(pressReturn("- Turtle|") == "- Turtle\n- |")
        #expect(pressReturn("  * Ray|") == "  * Ray\n  * |")
        #expect(pressReturn("9. Descend|") == "9. Descend\n10. |")
        #expect(pressReturn("1) Descend|") == "1) Descend\n2) |")
        #expect(pressReturn("> Calm|") == "> Calm\n> |")
        #expect(pressReturn(">Calm|") == ">Calm\n> |")
        #expect(pressReturn("> - In a quote|") == "> - In a quote\n> - |")
    }

    @Test func returnInsideItemMovesRestToNewItem() {
        // The moved text loses the space the marker replaces.
        #expect(pressReturn("- Green| turtle") == "- Green\n- |turtle")
    }

    @Test func returnBeforeLaterLinesContinues() {
        #expect(pressReturn("- item|\nnext") == "- item\n- |\nnext")
        #expect(pressReturn("1. One|\n\nAfter") == "1. One\n2. |\n\nAfter")
    }

    @Test func returnRightAfterMarkerKeepsItemText() {
        #expect(pressReturn("- |Turtle") == "- \n- |Turtle")
        #expect(pressReturn("1. |Descend") == "1. \n2. |Descend")
        #expect(pressReturn("> |Calm") == "> \n> |Calm")
    }

    @Test func returnContinuesIndentedQuote() {
        #expect(pressReturn("  > Calm|") == "  > Calm\n  > |")
    }

    @Test func returnOnEmptyNestedOrQuotedItemStepsBackOneLevel() {
        #expect(pressReturn("> - One\n> - |") == "> - One\n> |")
        #expect(pressReturn("- a\n  - b\n  - |") == "- a\n  - b\n- |")
        #expect(pressReturn("1. a\n   - b\n   - |") == "1. a\n   - b\n2. |")
        // No parent item above: the nested marker is removed.
        #expect(pressReturn("Text\n  - |") == "Text\n|")
    }

    @Test func returnFollowsTheRenderersFences() {
        // A "```" line inside a "~~~" block stays code, as the Notes tab draws it.
        #expect(pressReturn("~~~\n```\n- a|") == nil)
        #expect(pressReturn("~~~\n~~~\n- a|") == "~~~\n~~~\n- a\n- |")
    }

    @Test func returnOnEmptyNestedQuoteLineLeavesOneLevel() {
        #expect(pressReturn("> > Calm\n> > |") == "> > Calm\n> |")
    }

    @Test func returnIgnoresTextThatOnlyLooksLikeAFence() {
        #expect(pressReturn("```ls``` was the command\n- a|") == "```ls``` was the command\n- a\n- |")
    }

    @Test func returnFindsParentItemPastWrappedLineInQuote() {
        #expect(pressReturn("> - a\n>   - b\n>     more\n>   - |") == "> - a\n>   - b\n>     more\n> - |")
    }

    @Test func returnAfterRuleStartsNoList() {
        #expect(pressReturn("* * *|") == nil)
        #expect(pressReturn("- - -|") == nil)
    }

    @Test func returnInsideIndentedFenceDoesNothing() {
        #expect(pressReturn("10. step\n\n    ```\n    - x|") == nil)
    }

    @Test func returnOnEmptyItemEndsList() {
        #expect(pressReturn("- One\n- |") == "- One\n|")
        #expect(pressReturn("1. One\n2. |") == "1. One\n|")
        #expect(pressReturn("> Calm\n> |") == "> Calm\n|")
    }

    @Test func returnElsewhereDoesNothing() {
        #expect(pressReturn("Plain text|") == nil)
        #expect(pressReturn("|") == nil)
        #expect(pressReturn("```\n- code|") == nil)
        #expect(pressReturn("```\ncode\n```\n- After|") == "```\ncode\n```\n- After\n- |")
    }

    // MARK: Links

    @Test func linkWrapsSelectionWithCursorOnAddress() {
        let (text, range) = parse("See [site] now")
        let result = MarkdownEditing.insertLink(in: text, selection: range)
        #expect(render(result) == "See [site](https://|) now")
    }

    @Test func linkFromAddressOrNothing() {
        let (text, range) = parse("[https://example.com]")
        #expect(render(MarkdownEditing.insertLink(in: text, selection: range)) == "[|](https://example.com)")
        #expect(render(MarkdownEditing.insertLink(in: "", selection: 0..<0)) == "[|](https://)")
    }

    // MARK: Blocks

    @Test func ruleIsSeparatedByBlankLines() {
        let (text, range) = parse("Before|\nAfter")
        #expect(render(MarkdownEditing.insertRule(in: text, selection: range)) == "Before\n\n---\n|\nAfter")
        #expect(render(MarkdownEditing.insertRule(in: "Text", selection: 4..<4)) == "Text\n\n---\n|")
    }

    @Test func ruleOnBlankLineUsesIt() {
        let (text, range) = parse("Before\n\n|")
        #expect(render(MarkdownEditing.insertRule(in: text, selection: range)) == "Before\n\n---\n|")
    }

    @Test func tableSelectsFirstHeader() {
        let result = MarkdownEditing.insertTable(in: "", selection: 0..<0, headers: ("A", "B"))
        #expect(render(result) == "| [A] | B |\n| --- | --- |\n|  |  |")
        // The template draws as a table.
        #expect(MarkdownParser.blocks(from: result.text).count == 1)
    }

    @Test func codeBlockToggles() {
        let (text, range) = parse("[ls -la\ncd /tmp]")
        let once = MarkdownEditing.insertCodeBlock(in: text, selection: range)
        #expect(render(once) == "```\n[ls -la\ncd /tmp]\n```")
        let twice = MarkdownEditing.insertCodeBlock(in: once.text, selection: once.selection)
        #expect(render(twice) == "[ls -la\ncd /tmp]")
        // Fences selected with the lines.
        let (fenced, all) = parse("[```\nx\n```]")
        #expect(render(MarkdownEditing.insertCodeBlock(in: fenced, selection: all)) == "[x]")
        // A line between two code blocks is wrapped, not merged into them.
        let (between, line) = parse("```\na\n```\n[b]\n```\nc\n```")
        #expect(render(MarkdownEditing.insertCodeBlock(in: between, selection: line))
                == "```\na\n```\n\n```\n[b]\n```\n\n```\nc\n```")
        // An empty block, pressed again.
        let empty = MarkdownEditing.insertCodeBlock(in: "", selection: 0..<0)
        #expect(render(MarkdownEditing.insertCodeBlock(in: empty.text, selection: empty.selection)) == "|")
    }

    @Test func codeBlockOnlyRemovesTheFencesOfItsOwnBlock() {
        // The cursor anywhere in a block removes its fences.
        let (inside, cursor) = parse("```\na\nb|\nc\n```\nafter")
        #expect(render(MarkdownEditing.insertCodeBlock(in: inside, selection: cursor)) == "a\nb|\nc\nafter")
        // Two blocks and the paragraph between them, selected: left alone.
        let (two, all) = parse("[```\na\n```\nb\n```\nc\n```]")
        #expect(render(MarkdownEditing.insertCodeBlock(in: two, selection: all)) == "[```\na\n```\nb\n```\nc\n```]")
        // A shorter fence does not close a longer one: no closed block, left alone.
        let (unclosed, lines) = parse("[````\nx\n```]")
        #expect(render(MarkdownEditing.insertCodeBlock(in: unclosed, selection: lines)) == "[````\nx\n```]")
    }

    @Test func partlyStruckLinesCanBeUnstruck() {
        let (text, all) = parse("[~20 m\nnext]")
        let once = MarkdownEditing.toggle(.strikethrough, in: text, selection: all)
        #expect(once.text == "~20 m\n~~next~~")
        let twice = MarkdownEditing.toggle(.strikethrough, in: once.text, selection: once.selection)
        #expect(twice.text == "~20 m\nnext")
    }

    @Test func inlineCodeOnCodedLinesRemovesTheBackticks() {
        #expect(inline(.code, "[`a`\n`b`]") == "[a\nb]")
    }

    @Test func emptyCodeBlockPutsCursorInside() {
        #expect(render(MarkdownEditing.insertCodeBlock(in: "", selection: 0..<0)) == "```\n|\n```")
    }

    @Test func outOfRangeSelectionIsClamped() {
        // Clamped to the end of the text, which touches the word "ab".
        #expect(render(MarkdownEditing.toggle(.bold, in: "ab", selection: 5..<9)) == "**[ab]**")
    }
}
