#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import QuartzCore
import SwiftUI

/// Scrolls with the arrow and page keys. A display link moves the page a little on each frame.
@MainActor
private final class KeyScroller: NSObject, ObservableObject {
    private weak var scrollView: NSScrollView?
    private var glide = ScrollGlide()
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var seeksEnd = false

    func attach(_ view: NSScrollView) {
        guard view !== scrollView else { return }
        stop()
        NotificationCenter.default.removeObserver(self)
        scrollView = view
        // The trackpad always wins over a key scroll.
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
                                               name: NSScrollView.willStartLiveScrollNotification, object: view)
    }

    func scroll(_ press: KeyPress, animated: Bool) -> Bool {
        guard let scrollView else { return false }
        seeksEnd = press.key == .end
        let step: CGFloat = 60
        // Keep one step visible after a page turn.
        let page = max(0, scrollView.contentView.bounds.height - step)
        switch press.key {
        case .upArrow: glide.add(-step)
        case .downArrow: glide.add(step)
        case .pageUp: glide.add(-page)
        case .pageDown: glide.add(page)
        case .space: glide.add(press.modifiers.contains(.shift) ? -page : page)
        case .home, .end:
            glide.stop()
            glide.add(distance(toEnd: seeksEnd))
        default: return false
        }
        if !animated {
            move(by: glide.remaining)
            stop()
        } else if link == nil {
            lastFrame = CACurrentMediaTime()
            link = scrollView.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        return true
    }

    @objc func stop() {
        glide.stop()
        link?.invalidate()
        link = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        // A late frame must not cause a jump.
        let elapsed = min(max(link.targetTimestamp - lastFrame, 0), 1.0 / 30)
        lastFrame = link.targetTimestamp
        let moved = move(by: glide.advance(by: elapsed))
        guard !moved || !glide.isActive else { return }
        // The page can grow while it scrolls, because blocks load late.
        let rest = seeksEnd ? distance(toEnd: true) : 0
        if rest > 1 { glide.add(rest) } else { stop() }
    }

    private func distance(toEnd: Bool) -> CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let clip = scrollView.contentView
        let far = document.frame.height * (toEnd == clip.isFlipped ? 1 : -1)
        let offset = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: far)).minY - clip.bounds.minY
        return clip.isFlipped ? offset : -offset
    }

    /// Returns false at the top or bottom edge.
    @discardableResult private func move(by distance: CGFloat) -> Bool {
        guard let scrollView else { return false }
        let clip = scrollView.contentView
        let target = clip.bounds.offsetBy(dx: 0, dy: clip.isFlipped ? distance : -distance)
        let origin = clip.constrainBoundsRect(target).origin
        guard distance == 0 || origin != clip.bounds.origin else { return false }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        return true
    }
}

private struct ReadingScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @StateObject private var scroller = KeyScroller()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            content.thinScrollbars { [weak scroller] in scroller?.attach($0) }
        }
        .focusable()
        .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .space, .home, .end]) { press in
            scroller.scroll(press, animated: !reduceMotion) ? .handled : .ignored
        }
        .onDisappear { scroller.stop() }
    }
}

struct SpellMetadata: View {
    let fields: [FrontMatter.Field]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ReadingScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(fields.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: fields[index].name)
                            .font(.uiCaption)
                            .foregroundStyle(Color.quietText)
                        Text(verbatim: fields[index].value)
                            .font(.uiBody)
                            .lineSpacing(3)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 320)
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
        .focusEffectDisabled()
        .onExitCommand { dismiss() }
    }
}

@MainActor
private final class DescriptionState: ObservableObject {
    @Published var expanded = false
    @Published var truncated = false
}

/// Shows two lines. A click shows the rest.
private struct SpellDescription: View {
    let text: String
    @ObservedObject var state: DescriptionState

    var body: some View {
        ZStack(alignment: .leading) {
            if state.truncated || state.expanded {
                Button { state.expanded.toggle() } label: { label.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help(state.expanded ? "Show less" : "Show full description")
                    .accessibilityLabel(text)
                    .accessibilityHint(state.expanded ? "Shows less" : "Shows the full description")
            } else {
                label
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // The second view appears only when the full text does not fit.
            ViewThatFits(in: .vertical) {
                Text(verbatim: text).lineSpacing(3).fixedSize(horizontal: false, vertical: true).hidden()
                Color.clear
                    .onAppear { state.truncated = true }
                    .onDisappear { state.truncated = false }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .font(.uiBody)
    }

    private var label: some View {
        Text(verbatim: text)
            .lineSpacing(3)
            .foregroundStyle(Color.quietText)
            .lineLimit(state.expanded ? nil : 2)
            .multilineTextAlignment(.leading)
    }
}

@MainActor
private final class TableEdge: ObservableObject {
    @Published var hasMore = false
}

/// Scrolls sideways. The trailing edge fades while more columns wait there.
private struct WideTable<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    @StateObject private var edge = TableEdge()
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView(.horizontal) {
            content
                .frame(width: width)
                .thinScrollbars()
                .background {
                    GeometryReader { proxy in
                        let visible = proxy.bounds(of: .scrollView(axis: .horizontal))
                        Color.clear.onChange(of: (visible?.maxX ?? width) < width - 1, initial: true) { _, more in
                            edge.hasMore = more
                        }
                    }
                }
        }
        .mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(edge.hasMore && contrast != .increased ? 0 : 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 40)
            }
        }
    }
}

struct MarkdownPreview: View {
    let document: MarkdownPreviewDocument
    @StateObject private var description = DescriptionState()

    var body: some View {
        ReadingScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let text = document.header.description {
                    SpellDescription(text: text, state: description)
                        .padding(.bottom, 16)
                }
                ForEach(document.blocks.indices, id: \.self) { index in
                    let block = document.blocks[index]
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if block.listDepth > 0 {
                            Text(block.marker ?? "")
                                .monospacedDigit()
                                .foregroundStyle(Color.quietText)
                                .frame(minWidth: 18, alignment: .trailing)
                        }
                        content(block)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(max(0, min(block.listDepth, 5) - 1)) * 14)
                    .padding(.leading, block.quoteDepth > 0 ? 10 : 0)
                    .overlay(alignment: .leading) {
                        if block.quoteDepth > 0 {
                            Rectangle().fill(.quaternary).frame(width: 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.leading, CGFloat(max(0, min(block.quoteDepth, 5) - 1)) * 10)
                    .padding(.top, index == 0 ? 0 : gap(before: block, after: document.blocks[index - 1]))
                }
            }
            .font(.reading)
            // The font adds its own leading, so this gives about 1.5 lines.
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: 540, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Items in one list sit close together; headings get more room above than below.
    private func gap(before block: MarkdownPreviewDocument.Block, after previous: MarkdownPreviewDocument.Block) -> CGFloat {
        if case .heading = block.kind { return 20 }
        if case .heading = previous.kind { return 6 }
        if block.listDepth > 0 && previous.listDepth > 0 { return 4 }
        return 10
    }

    @ViewBuilder private func content(_ block: MarkdownPreviewDocument.Block) -> some View {
        switch block.kind {
        case .paragraph:
            inline(block.text)
        case .heading(let level):
            inline(block.text, code: Font.readingHeading(level, design: .monospaced), strong: nil)
                .font(Font.readingHeading(level))
                .lineSpacing(1)
                .accessibilityAddTraits(.isHeader)
        case .code(let language):
            let value = String(block.text.characters)
            CodeSample(text: value.hasSuffix("\n") ? String(value.dropLast()) : value, language: language)
        case .rule:
            Divider()
        case .table(let rows):
            table(rows)
        }
    }

    @ViewBuilder private func table(_ rows: [[AttributedString]]) -> some View {
        let columns = rows.first?.count ?? 0
        let body = VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { row in
                if row > 0 { Divider() }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(rows[row].indices, id: \.self) { column in
                        inline(rows[row][column])
                            .font(row == 0 ? .readingStrong : .reading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                }
                .background(row == 0 ? Color.primary.opacity(0.06) : .clear)
            }
        }
        .lineSpacing(3)

        Group {
            if columns > 2 {
                WideTable(width: CGFloat(columns) * 180) { body }
            } else {
                body
            }
        }
        .background(.quaternary.opacity(0.25))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func inline(_ content: AttributedString, code: Font = .readingCode, strong: Font? = .readingStrong) -> Text {
        var text = content
        for (intent, range) in content.runs[\.inlinePresentationIntent] {
            guard let intent else { continue }
            // The system draws strong text as bold. Medium is lighter.
            if intent.contains(.stronglyEmphasized) {
                text[range].inlinePresentationIntent = intent.subtracting(.stronglyEmphasized)
                if let strong { text[range].font = strong }
            }
            if intent.contains(.code) {
                text[range].font = code
                text[range].backgroundColor = .primary.opacity(0.1)
            }
        }
        // Colour alone does not mark a link for every reader.
        for (link, range) in content.runs[\.link] where link != nil {
            text[range].underlineStyle = .single
        }
        return Text(text)
    }
}

/// The header identifies the language of each code block.
@MainActor
private final class CodeSampleState: ObservableObject {
    @Published var copied = false
    private var colours: (text: String, language: String?, result: AttributedString)?

    /// Hover and copy redraw the block, so keep the coloured text.
    func coloured(_ text: String, _ language: String?, make: () -> AttributedString) -> AttributedString {
        if let colours, colours.text == text, colours.language == language { return colours.result }
        let result = make()
        colours = (text, language, result)
        return result
    }
}

private struct CodeSample: View {
    let text: String
    let language: String?
    @StateObject private var state = CodeSampleState()

    var body: some View {
        let syntax = CodeSyntax(language: language)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(syntax.label)
                Spacer(minLength: 8)
                Button("Copy code", systemImage: state.copied ? "checkmark" : "doc.on.doc", action: copy)
                    .buttonStyle(ActionButtonStyle(.icon))
                .help("Copy code")
                .accessibilityLabel("Copy \(syntax.label) code")
            }
            .font(.uiCaption)
            .foregroundStyle(Color.quietText)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.05))
            Divider()
            // Long lines wrap. Copy keeps the original lines.
            Text(state.coloured(text, language) { coloured(syntax) })
                .font(.readingCode)
                .lineSpacing(4)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onChange(of: text) { state.copied = false }
        .task(id: state.copied) {
            guard state.copied else { return }
            AccessibilityNotification.Announcement("Copied code").post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { state.copied = false }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        state.copied = NSPasteboard.general.setString(text, forType: .string)
    }

    private func coloured(_ syntax: CodeSyntax) -> AttributedString {
        var result = AttributedString()
        var end = text.startIndex
        for (token, range) in syntax.tokens(in: text) {
            result += AttributedString(text[end..<range.lowerBound])
            var part = AttributedString(text[range])
            part.foregroundColor = token.color
            result += part
            end = range.upperBound
        }
        return result + AttributedString(text[end...])
    }
}

private extension CodeSyntax.Token {
    var color: Color {
        switch self {
        case .comment: Self.adaptive(light: 0x5D6C79, dark: 0x8E9BA8)
        case .string: Self.adaptive(light: 0xB3261E, dark: 0xFF8A7A)
        case .number: Self.adaptive(light: 0x2A3FD0, dark: 0xD9C97C)
        case .keyword: Self.adaptive(light: 0x9B2393, dark: 0xFF7AB2)
        case .type: Self.adaptive(light: 0x5B32B0, dark: 0xCDB0FF)
        case .function: Self.adaptive(light: 0x23656D, dark: 0x78C9BA)
        case .property: Self.adaptive(light: 0x0B5A94, dark: 0x7CC4F5)
        case .inserted: Self.adaptive(light: 0x1A7032, dark: 0x7EE787)
        case .deleted: Self.adaptive(light: 0xB3261E, dark: 0xFF8A7A)
        }
    }

    static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
#endif
