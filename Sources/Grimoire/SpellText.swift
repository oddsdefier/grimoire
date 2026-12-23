#if os(macOS)
import AppKit
import GrimoireCore
import SwiftUI

/// Shows all blocks in one text view, so a selection can cross them.
/// Code blocks, tables and rules are views inside the text. A selection takes each one whole.
struct SpellText: NSViewRepresentable {
    let blocks: [MarkdownPreviewDocument.Block]

    func makeNSView(context: Context) -> SpellTextView { SpellTextView() }

    func updateNSView(_ view: SpellTextView, context: Context) { view.show(blocks) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpellTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: nsView.height(for: width))
    }
}

private extension NSAttributedString.Key {
    static let inlineCode = NSAttributedString.Key("GrimoireInlineCode")
    /// The left edge of the quote bar.
    static let quoteBar = NSAttributedString.Key("GrimoireQuoteBar")
}

final class SpellTextView: NSTextView {
    private let storage = NSTextStorage()
    private var blocks: [MarkdownPreviewDocument.Block]?
    private var embeds: [(index: Int, view: NSView)] = []

    init() {
        let layout = SpellLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        isVerticallyResizable = false
        textContainerInset = .zero
        if #available(macOS 15.0, *) { writingToolsBehavior = .none }
        linkTextAttributes = [
            .foregroundColor: NSColor(Color.brandText),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ blocks: [MarkdownPreviewDocument.Block]) {
        guard blocks != self.blocks else { return }
        self.blocks = blocks
        embeds.forEach { $0.view.removeFromSuperview() }
        embeds = []
        let text = SpellTextBuilder.text(for: blocks)
        storage.setAttributedString(text)
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let cell = (value as? NSTextAttachment)?.attachmentCell as? EmbedCell else { return }
            embeds.append((range.location, cell.host.view))
            addSubview(cell.host.view)
        }
        placeEmbeds()
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let textContainer, let layoutManager else { return 0 }
        if textContainer.size.width != width { textContainer.size.width = width }
        layoutManager.ensureLayout(for: textContainer)
        return ceil(layoutManager.usedRect(for: textContainer).height)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        placeEmbeds()
    }

    private func placeEmbeds() {
        guard frame.width > 0, let layoutManager else { return }
        _ = height(for: frame.width)
        for (index, view) in embeds {
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            let size = layoutManager.attachmentSize(forGlyphAt: glyph)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let place = layoutManager.location(forGlyphAt: glyph)
            view.frame = NSRect(x: line.minX + place.x, y: line.minY + place.y - size.height,
                                width: size.width, height: size.height)
        }
    }

    // The text on screen has marks and views that other apps cannot read.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        pasteboard.setString(SelectionText.plain(storage, in: selectedRange()), forType: .string)
    }

    /// The standard menu is for an editor. Keep only the items that work on text you read.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        let editing: [Selector?] = [#selector(cut(_:)), #selector(paste(_:)), #selector(pasteAsPlainText(_:)),
                       #selector(toggleQuickLookPreviewPanel(_:))]
        for item in menu.items where item.hasSubmenu || item.action == nil || editing.contains(item.action) {
            menu.removeItem(item)
        }
        return menu
    }

    /// Only one place shows selected text at a time.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        setSelectedRange(NSRange(location: 0, length: 0))
        return true
    }

    /// The text cursor must not show over a button in a code block.
    override func mouseMoved(with event: NSEvent) {
        guard let superview, hitTest(superview.convert(event.locationInWindow, from: nil)) === self else { return }
        super.mouseMoved(with: event)
    }
}

/// Reserves room in the text for a SwiftUI view.
private final class EmbedCell: NSTextAttachmentCell {
    let host: NSHostingController<AnyView>
    private var size = NSSize.zero

    @MainActor init(_ view: some View) {
        host = NSHostingController(rootView: AnyView(view))
        super.init(textCell: "")
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    nonisolated override func cellFrame(for container: NSTextContainer, proposedLineFragment line: NSRect,
                                        glyphPosition position: NSPoint, characterIndex: Int) -> NSRect {
        // Text layout runs on the main thread here.
        MainActor.assumeIsolated {
            let width = max(1, line.width - position.x)
            if size.width != width {
                size = NSSize(width: width, height: ceil(host.sizeThatFits(
                    in: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height))
            }
            return NSRect(origin: .zero, size: size)
        }
    }

    nonisolated override func draw(withFrame frame: NSRect, in view: NSView?) {}
    nonisolated override func draw(withFrame frame: NSRect, in view: NSView?, characterIndex: Int,
                                   layoutManager: NSLayoutManager) {}
}

/// Draws the quote bars and the fill behind inline code.
private final class SpellLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let textStorage {
            let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            textStorage.enumerateAttribute(.quoteBar, in: characters) { value, range, _ in
                if let x = value as? CGFloat { drawBar(at: x, for: range, in: textStorage, origin: origin) }
            }
            textStorage.enumerateAttribute(.inlineCode, in: characters) { value, range, _ in
                if value != nil { drawCode(range, in: textStorage, origin: origin) }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }

    private func drawBar(at x: CGFloat, for range: NSRange, in text: NSTextStorage, origin: NSPoint) {
        NSColor.quaternaryLabelColor.setFill()
        (text.string as NSString).enumerateSubstrings(in: range, options: [.byParagraphs, .substringNotRequired]) { _, _, paragraph, _ in
            let glyphs = self.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let style = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            var box = self.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                .union(self.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil))
            let above = glyphs.location == 0 ? 0 : style?.paragraphSpacingBefore ?? 0
            box.origin.y += above
            box.size.height -= above + (style?.lineSpacing ?? 0)
            NSRect(x: origin.x + x, y: origin.y + box.minY, width: 2, height: box.height).fill()
        }
    }

    private func drawCode(_ range: NSRange, in text: NSTextStorage, origin: NSPoint) {
        guard let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: glyphs) { line, _, container, lineGlyphs, _ in
            guard let part = glyphs.intersection(lineGlyphs), part.length > 0 else { return }
            let box = self.boundingRect(forGlyphRange: part, in: container)
            let baseline = line.minY + self.location(forGlyphAt: part.location).y
            let fill = NSRect(x: origin.x + box.minX, y: origin.y + baseline - font.ascender - 1,
                              width: box.width, height: font.ascender - font.descender + 2)
            NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
        }
    }
}

@MainActor
private enum SpellTextBuilder {
    private typealias Block = MarkdownPreviewDocument.Block
    private static let lineSpacing: CGFloat = 3

    static func text(for blocks: [MarkdownPreviewDocument.Block]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let previous = index == 0 ? nil : blocks[index - 1]
            let style = paragraphStyle(for: block, after: previous)
            let part = NSMutableAttributedString()
            if let previous {
                // List items stay together in the copied text. Other blocks get an empty line between them.
                let tight = block.listDepth > 0 && previous.listDepth > 0
                result.append(NSAttributedString(string: "\n", attributes: [
                    SelectionText.replacement: tight ? "\n" : "\n\n",
                    .font: NSFont.reading, .paragraphStyle: paragraphStyle(for: previous, after: index > 1 ? blocks[index - 2] : nil),
                ]))
            }
            if block.listDepth > 0 {
                let indent = String(repeating: "  ", count: block.listDepth - 1)
                let marker = block.marker.map { indent + ($0 == "•" ? "-" : $0) + " " } ?? indent + "  "
                part.append(NSAttributedString(string: "\t\(block.marker ?? "")\t", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.reading.pointSize, weight: .regular),
                    .foregroundColor: NSColor(Color.quietText), SelectionText.replacement: marker,
                ]))
            }
            part.append(content(block))
            part.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: part.length))
            if block.quoteDepth > 0 {
                part.addAttribute(.quoteBar, value: quoteIndent(block) - 10, range: NSRange(location: 0, length: part.length))
            }
            result.append(part)
        }
        return result
    }

    private static func quoteIndent(_ block: Block) -> CGFloat { CGFloat(min(block.quoteDepth, 5)) * 10 }

    private static func paragraphStyle(for block: Block, after previous: Block?) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        var indent = quoteIndent(block)
        style.firstLineHeadIndent = indent
        if block.listDepth > 0 {
            indent += CGFloat(min(block.listDepth, 5) - 1) * 14
            style.firstLineHeadIndent = indent
            style.tabStops = [NSTextTab(textAlignment: .right, location: indent + 18),
                              NSTextTab(textAlignment: .left, location: indent + 24)]
            indent += 24
        }
        style.headIndent = indent
        style.lineSpacing = spacing(for: block)
        if let previous {
            // Each line has its spacing below it, also the last one.
            style.paragraphSpacingBefore = max(0, gap(before: block, after: previous) - spacing(for: previous))
        }
        return style
    }

    private static func spacing(for block: Block) -> CGFloat {
        switch block.kind {
        case .paragraph: lineSpacing
        case .heading: 1
        case .code, .rule, .table: 0
        }
    }

    /// Items in one list sit close together; headings get more room above than below.
    private static func gap(before block: Block, after previous: Block) -> CGFloat {
        if case .heading = block.kind { return 24 }
        if case .heading = previous.kind { return 8 }
        if block.listDepth > 0 && previous.listDepth > 0 { return 6 }
        return 14
    }

    private static func content(_ block: Block) -> NSAttributedString {
        switch block.kind {
        case .paragraph:
            return inline(block.text, font: .reading, strong: .readingStrong, code: .readingCode)
        case .heading(let level):
            let font = NSFont.readingHeading(level)
            return inline(block.text, font: font, strong: font,
                          code: .monospacedSystemFont(ofSize: font.pointSize, weight: .medium))
        case .code(let language):
            var code = String(block.text.characters)
            if code.hasSuffix("\n") { code.removeLast() }
            return embed(CodeSample(text: code, language: language), copies: code)
        case .rule:
            return embed(Divider(), copies: "---")
        case .table(let rows):
            let text = rows.map { $0.map { String($0.characters) }.joined(separator: "\t") }.joined(separator: "\n")
            return embed(SpellTable(rows: rows), copies: text)
        }
    }

    private static func embed(_ view: some View, copies text: String) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = EmbedCell(view.font(.reading).tint(.brandText).textSelection(.enabled))
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes([SelectionText.replacement: text, .font: NSFont.reading],
                             range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func inline(_ text: AttributedString, font: NSFont, strong: NSFont, code: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor]
            // The system draws strong text as bold. Medium is lighter.
            var face = intent.contains(.stronglyEmphasized) ? strong : font
            if intent.contains(.code) {
                face = code
                attributes[.inlineCode] = true
            }
            if intent.contains(.emphasized) {
                face = NSFont(descriptor: face.fontDescriptor.withSymbolicTraits(
                    face.fontDescriptor.symbolicTraits.union(.italic)), size: face.pointSize) ?? face
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            attributes[.font] = face
            if let link = run.link { attributes[.link] = link }
            // A newline would start a new paragraph.
            let string = String(text[run.range].characters).replacingOccurrences(of: "\n", with: "\u{2028}")
            result.append(NSAttributedString(string: string, attributes: attributes))
        }
        return result
    }
}
#endif
