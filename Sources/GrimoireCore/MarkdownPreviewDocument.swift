#if os(macOS)
import Foundation

package struct MarkdownPreviewDocument: Sendable {
    package struct Block: Identifiable, Equatable, Sendable {
        package enum Kind: Equatable, Sendable {
            case paragraph, heading(Int), code(language: String?), rule, table([[AttributedString]])
        }

        package let id: Int
        package var kind: Kind = .paragraph
        package var text: AttributedString = ""
        package var listDepth = 0
        package var marker: String?
        package var quoteDepth = 0
    }

    package let header: FrontMatter
    package let blocks: [Block]

    package init(_ markdown: String) {
        let (header, body) = FrontMatter.split(markdown)
        self.header = header
        guard var parsed = try? AttributedString(markdown: body, options: .init(interpretedSyntax: .full)) else {
            blocks = [Block(id: 0, text: AttributedString(body))]
            return
        }

        for (link, range) in parsed.runs[\.link] {
            if let link, !["https", "http"].contains(link.scheme?.lowercased() ?? "") {
                parsed[range].link = nil
            }
        }
        parsed.imageURL = nil

        var result: [Block] = []
        var shownItems: Set<Int> = []
        var table: (id: Int, rows: [[AttributedString]])?
        for (intent, range) in parsed.runs[\.presentationIntent] {
            let components = intent?.components ?? []
            if components.count >= 3, let last = components.last, case .table(let columns) = last.kind,
               case .tableCell(let column) = components[0].kind {
                if table?.id != last.identity {
                    Self.appendTable(table, to: &result)
                    table = (last.identity, [])
                }
                let row: Int
                if case .tableRow(let index) = components[1].kind { row = index } else { row = 0 }
                if let rowCount = table?.rows.count, rowCount <= row {
                    let emptyRow = Array(repeating: AttributedString(), count: columns.count)
                    table?.rows.append(contentsOf: repeatElement(emptyRow, count: row - rowCount + 1))
                }
                table?.rows[row][column] = Self.linkingBareURLs(in: AttributedString(parsed[range]))
                continue
            }
            Self.appendTable(table, to: &result)
            table = nil

            var block = Block(id: result.count, text: AttributedString(parsed[range]))
            for (index, component) in components.enumerated() {
                switch component.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock(let language): block.kind = .code(language: language)
                case .thematicBreak: block.kind = .rule
                case .blockQuote: block.quoteDepth += 1
                case .orderedList, .unorderedList: block.listDepth += 1
                case .listItem(let ordinal) where block.listDepth == 0 && block.marker == nil:
                    if shownItems.insert(component.identity).inserted {
                        if index + 1 < components.count, case .orderedList = components[index + 1].kind {
                            block.marker = "\(ordinal)."
                        } else {
                            block.marker = "•"
                        }
                    }
                default: break
                }
            }
            if case .code = block.kind {} else { block.text = Self.linkingBareURLs(in: block.text) }
            result.append(block)
        }
        Self.appendTable(table, to: &result)
        blocks = result
    }

    /// Links web addresses that have no Markdown link syntax. Inline code stays plain.
    private static func linkingBareURLs(in text: AttributedString) -> AttributedString {
        let plain = String(text.characters)
        guard plain.contains("://"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return text }
        var result = text
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            // The detector also finds names such as `SKILL.md`, so require a written scheme.
            guard let url = match.url, let source = Range(match.range, in: plain),
                  plain[source].range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil,
                  let range = Range(match.range, in: text),
                  text[range].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true })
            else { continue }
            result[range].link = url
        }
        return result
    }

    private static func appendTable(_ table: (id: Int, rows: [[AttributedString]])?, to blocks: inout [Block]) {
        if let table { blocks.append(Block(id: blocks.count, kind: .table(table.rows))) }
    }
}
#endif
