#if os(macOS)
import Foundation

package struct MarkdownPreviewDocument: Sendable {
    package struct Block: Identifiable, Sendable {
        package enum Kind: Sendable {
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
                table?.rows[row][column] = AttributedString(parsed[range])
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
            result.append(block)
        }
        Self.appendTable(table, to: &result)
        blocks = result
    }

    private static func appendTable(_ table: (id: Int, rows: [[AttributedString]])?, to blocks: inout [Block]) {
        if let table { blocks.append(Block(id: blocks.count, kind: .table(table.rows))) }
    }
}
#endif
