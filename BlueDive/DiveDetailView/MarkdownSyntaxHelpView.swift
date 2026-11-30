import SwiftUI

/// The Markdown syntax the dive notes support, opened from the Edit Notes sheet's format bar:
/// for each style, what to type and how the Notes tab draws it (through `MarkdownText`, so the
/// two always agree). The sample text is the style's own name in the app's language.
struct MarkdownSyntaxHelpView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Example: Identifiable {
        let id: Int
        let title: LocalizedStringKey
        let source: String
    }

    var body: some View {
        NavigationStack {
            groupedList {
                Section {
                    ForEach(examples) { example in
                        row(example)
                    }
                } footer: {
                    Text("Notes are saved as plain text with these marks. Your line breaks are kept.")
                }
            }
            .navigationTitle("Markdown Syntax")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    closeToolbarButton { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private func row(_ example: Example) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(example.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            // What to type…
            Text(verbatim: example.source)
                .font(.system(.callout, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                .textSelection(.enabled)
            // …and how the notes show it. The sample link opens nothing.
            MarkdownText(example.source)
                .environment(\.openURL, OpenURLAction { _ in .handled })
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// Built from literal keys (each style's name, already in the catalog) so Xcode extracts them.
    private var examples: [Example] {
        let bundle = Bundle.forAppLanguage()
        let bold = NSLocalizedString("Bold", bundle: bundle, value: "Bold", comment: "")
        let italic = NSLocalizedString("Italic", bundle: bundle, value: "Italic", comment: "")
        let strikethrough = NSLocalizedString("Strikethrough", bundle: bundle, value: "Strikethrough", comment: "")
        let inlineCode = NSLocalizedString("Inline Code", bundle: bundle, value: "Inline Code", comment: "")
        // A noun ("Link" is the species-linking verb).
        let link = NSLocalizedString("Web Link", bundle: bundle, value: "Web Link", comment: "")
        let heading1 = NSLocalizedString("Heading 1", bundle: bundle, value: "Heading 1", comment: "")
        let heading2 = NSLocalizedString("Heading 2", bundle: bundle, value: "Heading 2", comment: "")
        let heading3 = NSLocalizedString("Heading 3", bundle: bundle, value: "Heading 3", comment: "")
        let bulleted = NSLocalizedString("Bulleted List", bundle: bundle, value: "Bulleted List", comment: "")
        let numbered = NSLocalizedString("Numbered List", bundle: bundle, value: "Numbered List", comment: "")
        let quote = NSLocalizedString("Quote", bundle: bundle, value: "Quote", comment: "")
        let codeBlock = NSLocalizedString("Code Block", bundle: bundle, value: "Code Block", comment: "")
        let (column1, column2) = MarkdownEditing.localizedTableHeaders()

        let sources: [(LocalizedStringKey, String)] = [
            ("Bold", "**\(bold)**"),
            ("Italic", "*\(italic)*"),
            ("Strikethrough", "~~\(strikethrough)~~"),
            ("Inline Code", "`\(inlineCode)`"),
            ("Web Link", "[\(link)](https://example.com)"),
            ("Heading", "# \(heading1)\n## \(heading2)\n### \(heading3)"),
            ("Bulleted List", "- \(bulleted)\n  - \(bulleted)"),
            ("Numbered List", "1. \(numbered)\n2. \(numbered)"),
            ("Quote", "> \(quote)"),
            ("Code Block", "```\n\(codeBlock)\n```"),
            ("Table", "| \(column1) | \(column2) |\n| --- | --- |\n| 1 | 2 |"),
            ("Horizontal Rule", "---")
        ]
        return sources.enumerated().map { Example(id: $0.offset, title: $0.element.0, source: $0.element.1) }
    }
}
