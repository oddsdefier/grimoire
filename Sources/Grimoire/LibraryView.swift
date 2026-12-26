#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import SwiftUI

/// Spells are finished skills. Ideas are notes for new ones. The two never share a list.
private enum LibraryMode { case spells, ideas }

/// For an idea, the preview is its editor.
private enum LibraryFocus { case search, results, preview }

private struct Notice: Equatable {
    private let id = UUID()
    let text: String
    var offersUndo = false

    init(_ text: String, offersUndo: Bool = false) {
        self.text = text
        self.offersUndo = offersUndo
    }
}

/// Runs the clock of a notice. The clock stops while the pointer is over the notice.
private struct NoticeClock: Equatable {
    let notice: Notice?
    let held: Bool
}

@MainActor
private final class PickerState: ObservableObject {
    @Published var mode = LibraryMode.spells
    /// Each mode keeps its own search and selection.
    @Published private var pickers: [LibraryMode: SkillPicker] = [.spells: SkillPicker(), .ideas: SkillPicker()] {
        didSet {
            if notice != nil { notice = nil }
            if copied != nil { copied = nil }
            finishedIdea = false
        }
    }
    var picker: SkillPicker {
        get { pickers[mode]! }
        set {
            // The search field writes the same text again when it loses focus. That must not clear the notice.
            guard newValue.query != picker.query || newValue.selectedID != picker.selectedID else { return }
            pickers[mode] = newValue
        }
    }
    @Published var settings = false
    @Published var notice: Notice? {
        didSet {
            noticeTime = .seconds(notice?.offersUndo == true ? 6 : 4)
            if noticeHeld { noticeHeld = false }
        }
    }
    @Published var noticeHeld = false
    /// The time that the notice still has.
    var noticeTime = Duration.zero
    @Published var copied: String?
    /// Each spell copy adds one, so a second copy of the same spell also shows the light.
    @Published var copies = 0
    /// The search that found the last copied spell. That search is done, so the next opening clears it.
    var finishedQuery: String?
    /// A copied idea is with an agent now, so the next opening shows spells. An edit or another selection clears this.
    var finishedIdea = false
    /// The caret starts at the end of a new idea.
    var startsIdea = false
    @Published var showsMetadata = false {
        didSet { if oldValue, !showsMetadata { metadataClosedAt = ProcessInfo.processInfo.systemUptime } }
    }
    private(set) var metadataClosedAt: TimeInterval?
    @Published var readingHeight: CGFloat?
    /// The spell that stays in the preview while the arrow keys are busy.
    @Published private(set) var heldID: String?
    private var settle: Task<Void, Never>?
    var focusBeforeMetadata: LibraryFocus?
    let glide = ListGlide()

    init() {
        glide.onArrival = { [weak self] in
            guard let self, settle == nil else { return }
            release()
        }
    }

    /// Keeps the preview still until the keys rest and the highlight arrives. Fast keys then cause one change.
    func hold(_ id: String?) {
        if heldID == nil { heldID = id }
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            settle = nil
            if !glide.isMoving { release() }
        }
    }

    /// Shows the highlighted spell now.
    func release() {
        settle?.cancel()
        settle = nil
        if heldID != nil { heldID = nil }
    }

    private typealias Parsed = (source: String, document: MarkdownPreviewDocument)
    private var parsed: [String: Parsed] = [:]
    private var parsing: Set<String> = []

    /// The header and reader share one parse, even when only focus changes.
    func document(for entry: SkillPicker.Entry) -> MarkdownPreviewDocument {
        if let hit = parsed[entry.id], hit.source == entry.markdown { return hit.document }
        let document = MarkdownPreviewDocument(entry.markdown)
        keep((entry.markdown, document), for: entry.id)
        return document
    }

    /// Parses the nearby spells in the background, so the arrow keys never wait for a parse.
    func prepare(_ entries: [SkillPicker.Entry], around id: String?) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let nearby = entries[max(0, index - 3)...min(entries.count - 1, index + 3)]
            .filter { parsed[$0.id]?.source != $0.markdown && !parsing.contains($0.id) }
            .map { (id: $0.id, source: $0.markdown) }
        guard !nearby.isEmpty else { return }
        parsing.formUnion(nearby.map(\.id))
        Task.detached(priority: .userInitiated) { [weak self] in
            for (id, source) in nearby {
                let document = MarkdownPreviewDocument(source)
                await self?.finish((source, document), for: id)
            }
        }
    }

    private func finish(_ value: Parsed, for id: String) {
        parsing.remove(id)
        keep(value, for: id)
    }

    private func keep(_ value: Parsed, for id: String) {
        if parsed.count >= 64 { parsed.removeAll() }
        parsed[id] = value
    }
}

/// Redraws its content only when `key` changes. The key must hold each value that the content reads
/// from its parent. Reads of the observable model still cause a redraw.
private struct Stable<Key: Equatable & Sendable, Content: View>: View, Equatable {
    nonisolated let key: Key
    @ViewBuilder let content: () -> Content

    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}

private struct HeaderKey: Equatable {
    let mode: LibraryMode
    let query: String
    let focus: LibraryFocus?
    let readingHeight: CGFloat?
    let hasPreview: Bool
    let contrast: ColorSchemeContrast
    let pixel: CGFloat
}

private struct FooterKey: Equatable {
    let mode: LibraryMode
    let notice: Notice?
    let focus: LibraryFocus?
    let showsMetadata: Bool
    let count: Int
}

struct LibraryView: View {
    let model: AppModel
    @StateObject private var state = PickerState()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pixelLength) private var pixel
    static let size = NSSize(width: 780, height: 530)
    @FocusState private var focus: LibraryFocus?

    private var entries: [SkillPicker.Entry] {
        switch state.mode {
        case .spells: state.picker.results(in: .spells(model.library.skills ?? []), pins: model.preferences.pins)
        case .ideas: state.picker.results(in: .ideas(model.ideas.ideas))
        }
    }

    var body: some View {
        let results = entries
        let preview = state.picker.preview(in: results)
        let shown = state.heldID.flatMap { id in results.first { $0.id == id } } ?? preview

        VStack(spacing: 0) {
            Stable(key: HeaderKey(mode: state.mode, query: state.picker.query, focus: focus, readingHeight: state.readingHeight,
                                  hasPreview: preview != nil, contrast: contrast, pixel: pixel)) {
                header(hasPreview: preview != nil)
            }
            .equatable()
            separator
            HSplitView {
                sidebar(results, previewID: preview?.id)
                    .frame(minWidth: 236, idealWidth: 254, maxWidth: 280)
                    .background(reduceTransparency || contrast == .increased
                                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                                : AnyShapeStyle(.thickMaterial))
                detail(shown)
                    .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
            separator
            Stable(key: FooterKey(mode: state.mode, notice: state.notice, focus: focus,
                                  showsMetadata: state.showsMetadata, count: results.count)) {
                footer(count: results.count)
            }
            .equatable()
        }
        .frame(width: Self.size.width, height: state.readingHeight ?? Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: state.copies) {
            guard let copied = state.copied else { return }
            AccessibilityNotification.Announcement("Copied \(copied)").post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { state.copied = nil }
        }
        .onChange(of: state.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice.text).post() }
        }
        .task(id: NoticeClock(notice: state.notice, held: state.noticeHeld)) {
            guard let notice = state.notice, !state.noticeHeld else { return }
            let start = ContinuousClock.now
            try? await Task.sleep(for: state.noticeTime)
            guard state.notice == notice else { return }
            if Task.isCancelled {
                state.noticeTime -= ContinuousClock.now - start
            } else {
                state.notice = nil
            }
        }
        .onAppear {
            focus = .search
            if state.mode == .spells { state.prepare(results, around: preview?.id) }
        }
        .onChange(of: state.showsMetadata) { _, presented in
            if presented {
                state.focusBeforeMetadata = focus
            } else if focus == nil {
                focus = state.focusBeforeMetadata
            }
        }
        .onChange(of: preview?.id) { _, id in
            if state.showsMetadata { state.showsMetadata = false }
            if state.mode == .spells { state.prepare(results, around: id) }
            model.ideas.discardBlanks(except: id)
        }
        .onChange(of: model.focusRequest) { _, _ in
            if state.readingHeight != nil { state.readingHeight = readingHeight }
            state.notice = nil
            state.copied = nil
            state.release()
            if state.finishedIdea {
                state.picker.query = ""
                state.mode = .spells
                state.finishedIdea = false
            }
            if state.mode == .spells {
                if state.finishedQuery == state.picker.query { state.picker.query = "" }
                state.finishedQuery = nil
            }
            // The clock stops while the window is closed.
            state.glide.clearHover()
            state.glide.jump(to: state.glide.row)
            // An open idea keeps its caret.
            if state.mode == .spells || focus != .preview { focusSearch() }
        }
        .onChange(of: model.settingsRequest) { _, _ in
            state.settings = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if state.readingHeight != nil { state.readingHeight = readingHeight }
        }
        .onChange(of: focus) { _, focus in
            guard state.mode == .ideas, focus == .preview else { return }
            // An edit can change the search results. A selected idea always stays.
            if let id = preview?.id, state.picker.selectedID != id { state.picker.selectedID = id }
            guard state.startsIdea else { return }
            state.startsIdea = false
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
            }
        }
        .tint(.brandFill)
        .sheet(isPresented: $state.settings) { SettingsView(model: model) }
    }

    private var readingHeight: CGFloat {
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return Self.size.height }
        // Leave room for the popover frame and a gap above the bottom edge.
        return max(Self.size.height, floor(screen.visibleFrame.height - 48))
    }

    /// The Copy button uses this. The reset is instant, so list navigation never animates.
    private var copyFeedback: Animation? {
        state.copied == nil ? nil : .easeOut(duration: 0.15)
    }

    /// Marks keyboard focus. It stays soft, because the caret or the selected row also shows focus.
    private var focusColor: Color {
        .primary.opacity(contrast == .increased ? 0.85 : 0.22)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(contrast == .increased ? 0.3 : 0.08))
            .frame(height: pixel)
            .accessibilityHidden(true)
    }

    private func header(hasPreview: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.uiSearch)
                    .foregroundStyle(Color.quietText)
                    .accessibilityHidden(true)
                TextField(state.mode == .spells ? "Search spells" : "Search ideas", text: $state.picker.query)
                    .font(.uiSearch)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                    .onSubmit(copyAndClose)
                    .onKeyPress(.downArrow) {
                        let results = entries
                        guard !results.isEmpty else { return .ignored }
                        move(.down, in: results)
                        focus = .results
                        return .handled
                    }
                HStack(spacing: 0) {
                    if !state.picker.query.isEmpty {
                        Button {
                            state.picker.query = ""
                            focus = .search
                        } label: {
                            Label("Clear search", systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .frame(width: 40, height: 40)
                                .contentShape(.interaction, Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.quietText)
                        .help("Clear search")
                    }
                    let searching = focus == .search
                    Button(action: focusSearch) {
                        KeyHint(keys: "⌘K", boxed: true)
                            .fixedSize()
                            .frame(height: 40)
                            .contentShape(.interaction, Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.quietText)
                    .keyboardShortcut("k")
                    .accessibilityLabel("Focus search")
                    .help("Focus search (⌘K)")
                    .padding(.trailing, 8)
                    // The hint is not useful in search. The button stays, so the shortcut still selects the query.
                    .frame(width: searching ? 0 : nil)
                    .opacity(searching ? 0 : 1)
                    .allowsHitTesting(!searching)
                    .accessibilityHidden(searching)
                }
            }
            .padding(.leading, 12)
            .frame(height: 40)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(focus == .search ? focusColor
                                  : Color(nsColor: .separatorColor),
                                  lineWidth: focus == .search || contrast == .increased ? 1 : pixel)
                    .allowsHitTesting(false)
            }
            modePicker
            let reading = state.readingHeight != nil
            let readingLabel = reading ? "Exit reading mode" : "Enter reading mode"
            HStack(spacing: 8) {
                Button("New idea", systemImage: "plus", action: newIdea)
                    .keyboardShortcut("n")
                    .accessibilityLabel("New idea")
                    .help("New idea (⌘N)")
                Button {
                    state.readingHeight = reading ? nil : readingHeight
                    if !reading, hasPreview { focus = .preview }
                } label: {
                    Label {
                        Text(readingLabel)
                    } icon: {
                        // This symbol has no filled form, so color shows the mode.
                        Image(systemName: "eyeglasses")
                            .font(.system(size: 12))
                            .foregroundStyle(reading ? AnyShapeStyle(Color.brandMark) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .accessibilityLabel(readingLabel)
                .help("\(readingLabel) (⇧⌘R)")
            }
            .buttonStyle(ActionButtonStyle(.icon))
            // The buttons have no fill, so the last icon, not its frame, keeps the trailing edge.
            .padding(.trailing, -8)
        }
        .padding(.horizontal, Layout.inset)
        .padding(.vertical, 12)
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            modeTab("Spells", .spells, key: "1")
            modeTab("Ideas", .ideas, key: "2")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }

    private func modeTab(_ title: String, _ mode: LibraryMode, key: Character) -> some View {
        let isSelected = state.mode == mode
        return Button { show(mode) } label: {
            Text(title)
                .font(.uiButton)
                .foregroundStyle(isSelected ? Color.primary : Color.quietText)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.quaternary.opacity(isSelected ? 1 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .keyboardShortcut(KeyEquivalent(key))
        .help(Text(verbatim: "\(title) (⌘\(key))"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func show(_ mode: LibraryMode) {
        guard !state.settings else { return }
        if state.mode != mode {
            state.release()
            state.copied = nil
            state.notice = nil
            state.mode = mode
        }
        focus = .search
    }

    /// Starts an idea. A search that finds nothing becomes its text.
    private func newIdea() {
        guard !state.settings else { return }
        let query = state.picker.query
        let text = entries.isEmpty ? query : ""
        if !text.isEmpty { state.picker.query = "" }
        state.release()
        state.mode = .ideas
        state.picker.query = ""
        state.picker.selectedID = model.ideas.create(text)
        state.startsIdea = true
        // The editor must exist before it can take focus.
        focus = nil
        Task { focus = .preview }
    }

    private func trash(_ entry: SkillPicker.Entry) {
        let results = entries
        let index = results.firstIndex { $0.id == entry.id } ?? 0
        let rest = results.filter { $0.id != entry.id }
        let selected = state.picker.preview(in: results)?.id
        state.release()
        do {
            try model.ideas.delete(entry.id)
            if selected == entry.id {
                state.picker.selectedID = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
            }
            state.notice = Notice("Moved to Trash", offersUndo: true)
        } catch {
            state.notice = Notice("Couldn’t move the idea to the Trash.")
        }
        focus = entries.isEmpty ? .search : .results
    }

    private func undoTrash() {
        state.release()
        state.notice = nil
        guard let id = model.ideas.restore() else { return }
        state.picker.selectedID = id
        focus = .results
    }

    @ViewBuilder private func sidebarRows<Rows: View>(count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        // Build short lists in full when switching from a scrolled list.
        if CGFloat(count) * (ListGlide.rowHeight + ListGlide.rowGap) <= Self.size.height {
            VStack(spacing: ListGlide.rowGap, content: rows)
        } else {
            LazyVStack(spacing: ListGlide.rowGap, content: rows)
        }
    }

    private func sidebar(_ results: [SkillPicker.Entry], previewID: String?) -> some View {
        let previewRow = results.firstIndex { $0.id == previewID }
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    sidebarRows(count: results.count) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { row, entry in
                            SkillRow(entry: entry, row: row, previewed: row == previewRow,
                                     listFocused: focus == .results, glide: state.glide,
                                     pin: state.mode == .spells ? { if !Click.isRepeat { togglePin(entry) } } : nil,
                                     copy: { Click.isDouble ? copyAndClose() : copy() }) {
                                // The first click can remove a blank idea and move the rows.
                                let isSecond = Click.isDouble && state.picker.selectedID == entry.id
                                state.picker.selectedID = entry.id
                                focus = .results
                                if isSecond { copyAndClose() }
                            }
                            .contextMenu {
                                Button(state.mode == .ideas ? "Copy prompt" : "Copy spell", systemImage: "doc.on.doc") {
                                    state.picker.selectedID = entry.id
                                    focus = .results
                                    copy()
                                }
                                if state.mode == .ideas {
                                    Button("Move to Trash", systemImage: "trash") { trash(entry) }
                                        .disabled(model.ideas.isReadOnly(entry.id))
                                } else {
                                    Button(entry.isPinned ? "Unpin" : "Pin",
                                           systemImage: entry.isPinned ? "pin.slash" : "pin") { togglePin(entry) }
                                }
                            }
                        }
                    }
                    .background(alignment: .top) {
                        if previewRow != nil {
                            ListHighlight(position: state.glide.highlight,
                                          listFocused: focus == .results,
                                          copies: state.copies, copied: state.copied != nil)
                        }
                    }
                    .padding(Layout.listInset)
                    .thinScrollbars { [glide = state.glide] in glide.attach($0) }
                }
                // The inset keeps the last row and the selected row clear of the fade.
                .safeAreaPadding(.bottom, Layout.listFade)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(contrast == .increased ? 1 : 0)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: Layout.listFade)
                    }
                }
                .focusable(!results.isEmpty)
                .focused($focus, equals: .results)
                .focusEffectDisabled()
                .accessibilityLabel(state.mode == .spells ? "Spells" : "Ideas")
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { press in
                    if previewID == results.first?.id {
                        // A held key stops at the first row.
                        if press.phase == .down { focus = .search }
                    } else {
                        move(.up, in: results)
                    }
                    return .handled
                }
                .onKeyPress(.home) {
                    if previewID != results.first?.id { state.hold(previewID) }
                    state.picker.selectFirst(in: results)
                    state.glide.leap(to: 0)
                    return .handled
                }
                .onKeyPress(.end) {
                    if previewID != results.last?.id { state.hold(previewID) }
                    state.picker.selectLast(in: results)
                    state.glide.leap(to: results.count - 1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    move(.down, in: results)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    guard previewID != nil else { return .ignored }
                    if state.heldID == nil {
                        focus = .preview
                    } else {
                        // Focus must land in the new preview, so that preview must exist first.
                        state.release()
                        Task { focus = .preview }
                    }
                    return .handled
                }
                .onKeyPress(.return) {
                    copyAndClose()
                    return .handled
                }
                .background {
                    // Outside the list, ⌘⌫ deletes text as usual.
                    Button("Move to Trash") {
                        if let entry = results.first(where: { $0.id == previewID }) { trash(entry) }
                    }
                    // The ⌫ key sends 7F. The `.delete` constant is 08 and does not match it.
                    .keyboardShortcut("\u{7F}", modifiers: .command)
                    .disabled(state.mode != .ideas || focus != .results)
                    .opacity(0)
                    .focusable(false)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .onChange(of: state.mode) { _, _ in
                    state.glide.clearHover()
                    if let previewID { proxy.scrollTo(previewID) }
                }
                .onChange(of: state.picker.selectedID) { _, id in
                    if let id, let entry = results.first(where: { $0.id == id }) {
                        // The keys scroll the list themselves.
                        if state.glide.row != previewRow { proxy.scrollTo(id) }
                        AccessibilityNotification.Announcement(entry.title).post()
                    } else if let first = results.first {
                        proxy.scrollTo(first.id, anchor: .top)
                    }
                }
                // This must come after the scroll check above, because it changes the row.
                .onChange(of: previewRow) { _, row in
                    // Clicks, searches and new results land at once.
                    if let row, row != state.glide.row {
                        state.release()
                        state.glide.jump(to: row)
                    }
                }
            }
        }
    }

    private func move(_ direction: SkillPicker.Direction, in results: [SkillPicker.Entry]) {
        let before = state.picker.preview(in: results)?.id
        state.picker.move(direction, in: results)
        guard let id = state.picker.selectedID, id != before,
              let row = results.firstIndex(where: { $0.id == id }) else { return }
        state.hold(before)
        if reduceMotion || !state.glide.glide(to: row) { state.glide.leap(to: row) }
    }

    @ViewBuilder private func detail(_ preview: SkillPicker.Entry?) -> some View {
        if let entry = preview {
            Group {
                switch state.mode {
                case .spells: spellDetail(entry)
                case .ideas: ideaDetail(entry)
                }
            }
            .overlay {
                CopySheen(trigger: state.copies, active: state.copied != nil,
                          light: scheme == .dark ? .white : .brandMark, strength: scheme == .dark ? 0.13 : 0.16)
            }
        } else {
            emptyDetail
        }
    }

    private func spellDetail(_ entry: SkillPicker.Entry) -> some View {
        let document = state.document(for: entry)
        // The title already shows the name.
        let fields = document.header.fields.filter { $0.name != "name" || $0.value != entry.title }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    detailTitle(entry)
                    SpellByline(author: document.header.author, manualOnly: document.header.isManualOnly)
                }
                Spacer(minLength: 12)
                if !fields.isEmpty {
                    Button("Show metadata", systemImage: "info.circle") {
                        if state.showsMetadata {
                            state.showsMetadata = false
                        } else if !Click.closed(at: state.metadataClosedAt) {
                            state.release()
                            state.showsMetadata = true
                        }
                    }
                        .accessibilityLabel("Show metadata")
                        .help("Show metadata (⌘I)")
                        .keyboardShortcut("i")
                        .popover(isPresented: $state.showsMetadata, arrowEdge: .bottom) {
                            SpellMetadata(fields: fields)
                        }
                }
                copyButton("Copy spell")
            }
            .buttonStyle(ActionButtonStyle(.quietIcon))
            .padding(.leading, Layout.readingInset)
            // The icon, not its hover area, lines up with the text.
            .padding(.trailing, Layout.readingInset - 8)
            .frame(height: Layout.barHeight)
            focusLine
            MarkdownPreview(document: document)
                // Links take the tint. The fill indigo is too dark for text.
                .tint(.brandText)
                .id(entry.id)
                .focused($focus, equals: .preview)
                .focusEffectDisabled()
                .accessibilityLabel("Spell preview")
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    // A focus change would clear text that is selected in the preview.
                    let selection = selectedTextView
                    if selection == nil || (selection as? NSTextView)?.isEditable == true {
                        state.release()
                        focus = .preview
                    }
                })
                .onKeyPress(.leftArrow) {
                    if state.picker.selectedID != entry.id { state.picker.selectedID = entry.id }
                    focus = .results
                    return .handled
                }
                .onKeyPress(.return) {
                    copyAndClose()
                    return .handled
                }
        }
    }

    private func ideaDetail(_ entry: SkillPicker.Entry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                detailTitle(entry)
                Spacer(minLength: 12)
                // A double-click must not remove the next idea too.
                Button("Move to Trash", systemImage: "trash") { if !Click.isRepeat { trash(entry) } }
                    .disabled(model.ideas.isReadOnly(entry.id))
                    .accessibilityLabel("Move to Trash")
                    .help("Move to Trash (⌘⌫ in the list)")
                copyButton("Copy prompt")
            }
            .buttonStyle(ActionButtonStyle(.quietIcon))
            .padding(.leading, Layout.readingInset)
            // The icon, not its hover area, lines up with the text.
            .padding(.trailing, Layout.readingInset - 8)
            .frame(height: Layout.barHeight)
            focusLine
            TextEditor(text: Binding(
                get: { model.ideas.ideas.first { $0.id == entry.id }?.text ?? "" },
                set: {
                    model.ideas.update(entry.id, text: $0)
                    state.notice = nil
                    state.copied = nil
                    state.finishedIdea = false
                }
            ))
            .font(.reading)
            .lineSpacing(3)
            .thinScrollbars { scrollView in
                // `TextEditor` ignores content margins. The text view adds 5 pt of its own on each side.
                (scrollView.documentView as? NSTextView)?.textContainerInset =
                    NSSize(width: Layout.readingInset - 5, height: 16)
            }
            .overlay(alignment: .topLeading) {
                if entry.markdown.isEmpty {
                    Text("What should the skill do?")
                        .font(.reading)
                        .foregroundStyle(Color.quietText)
                        .padding(.horizontal, Layout.readingInset)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .id(entry.id)
            .focused($focus, equals: .preview)
            .disabled(model.ideas.isReadOnly(entry.id))
            .accessibilityLabel("Idea")
            .background {
                // Return adds a line here, so the editor needs its own copy command.
                Button("Copy and close", action: copyAndClose)
                    .keyboardShortcut(.return)
                    .opacity(0)
                    .focusable(false)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func detailTitle(_ entry: SkillPicker.Entry) -> some View {
        Text(entry.title)
            .font(.uiSpellTitle)
            .foregroundStyle(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.spellTitle))
            .lineLimit(1)
            .truncationMode(.middle)
            .help(entry.title)

    }

    private func copyButton(_ label: String) -> some View {
        let copied = state.copied != nil
        return Button(action: copySelectionOrEntry) {
            Label {
                Text(label)
            } icon: {
                CopyMark(copied: copied)
            }
        }
        .animation(copyFeedback, value: copied)
        .accessibilityLabel(copied ? "Copied" : label)
        .keyboardShortcut("c")
        .help("\(label) (⌘C)")

    }

    private var focusLine: some View {
        separator
            .overlay(alignment: .top) {
                // The preview has no focus ring, so this line shows keyboard focus.
                if focus == .preview {
                    Rectangle()
                        .fill(focusColor)
                        .frame(height: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .zIndex(1)

    }

    @ViewBuilder private var emptyDetail: some View {
        if !state.picker.query.isEmpty {
            EmptyDetail(title: "No results for “\(state.picker.query)”", symbol: "magnifyingglass") {
                Button("New idea", action: newIdea)
                    .buttonStyle(ActionButtonStyle(.primary))
                Button(state.mode == .spells ? "Show all spells" : "Show all ideas") {
                    state.picker.query = ""
                    focus = .search
                }
            }
        } else if state.mode == .ideas {
            EmptyDetail(title: "No ideas yet", symbol: "lightbulb", text: "Write one. Your agent makes the skill.") {
                Button("New idea", action: newIdea)
                    .buttonStyle(ActionButtonStyle(.primary))
            }
        } else if model.library.skills != nil {
            EmptyDetail(title: "No spells here", symbol: "folder", text: "Add a skill to ~/.agents/skills.") {
                Button("Show folder") {
                    if !NSWorkspace.shared.open(model.library.directory) {
                        state.notice = Notice("Couldn’t open the folder.")
                    }
                }
            }
        } else if let warning = model.library.warning {
            EmptyDetail(title: "Library not loaded", symbol: "folder", text: warning) {
                Button("Retry") { model.library.refresh() }
            }
        } else {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Loading…").font(.uiBody).foregroundStyle(Color.quietText)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// One line: a notice, a problem, or the count.
    private func footerLine(count: Int, problem: String?) -> String {
        if let notice = state.notice { return notice.text }
        if let problem { return problem }
        switch state.mode {
        case .spells: return count == 1 ? "1 spell" : "\(count.formatted()) spells"
        case .ideas: return count == 1 ? "1 idea" : "\(count.formatted()) ideas"
        }
    }

    private func footer(count: Int) -> some View {
        let activePane = state.showsMetadata ? state.focusBeforeMetadata : focus
        let problem = model.settingsError ?? model.preferences.warning
            ?? (state.mode == .spells ? model.library.warning : model.ideas.warning)
        let writing = state.mode == .ideas && activePane == .preview
        let line = footerLine(count: count, problem: problem)
        return HStack(spacing: 16) {
            HStack(spacing: 6) {
                if state.notice == nil, problem != nil {
                    Image(systemName: "exclamationmark.triangle").accessibilityLabel("Warning")
                }
                Text(line)
                    .monospacedDigit()
                    .lineLimit(1)
                    .help(line)
                if state.notice?.offersUndo == true {
                    // An edit or a new search removes this button, so ⌘Z still works in text.
                    FooterButton(action: undoTrash) { Text("Undo").foregroundStyle(Color.brandText) }
                        .keyboardShortcut("z")
                        .help("Undo (⌘Z)")
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { state.noticeHeld = $0 && state.notice != nil }
            Spacer()
            // Hints keep their full width. A long status shortens instead.
            HStack(spacing: 16) {
                if count > 0 {
                    if writing {
                        HStack(spacing: 6) {
                            KeyHint(keys: "⌘K")
                            Text("Search")
                        }
                    } else if activePane == .search {
                        HStack(spacing: 6) {
                            KeyHint(keys: "↓")
                            Text("Navigate")
                        }
                    } else {
                        HStack(spacing: 6) {
                            KeyHint(keys: "↑ ↓")
                            Text(activePane == .preview ? "Scroll" : "Navigate")
                        }
                        HStack(spacing: 6) {
                            KeyHint(keys: activePane == .preview ? "←" : "→")
                            Text(activePane == .preview ? "Spells" : state.mode == .spells ? "Read" : "Edit")
                        }
                    }
                    FooterButton(action: copyAndClose) {
                        KeyHint(keys: writing ? "⌘↩" : "↩")
                        Text("Copy and close")
                    }
                }
                // The app delegate handles Escape.
                FooterButton(action: { model.close?() }) {
                    KeyHint(keys: "esc")
                    Text("Close")
                }
                FooterButton(action: { state.settings = true }) {
                    Image(systemName: "gearshape").font(.uiBody)
                }
                .accessibilityLabel("Settings")
                .help("Settings (⌘,)")
            }
            .fixedSize()
        }
        .foregroundStyle(Color.quietText)
        .font(.uiCaption)
        .padding(.horizontal, Layout.inset)
        // A fixed height, so a status change never resizes the panes above.
        .frame(height: Layout.footerHeight)
    }

    private func focusSearch() {
        guard !state.settings else { return }
        if focus == .search, let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            editor.selectAll(nil)
        }
        focus = .search
    }

    /// The focused view, if it holds selected text. SwiftUI text and AppKit fields both report it this way.
    private var selectedTextView: NSView? {
        guard let view = NSApp.keyWindow?.firstResponder as? NSView,
              view.accessibilitySelectedText()?.isEmpty == false else { return nil }
        return view
    }

    /// ⌘C copies the selected text first. A click on Copy always takes the full text.
    private func copySelectionOrEntry() {
        if NSApp.currentEvent?.type == .keyDown, let view = selectedTextView,
           NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: nil) {
            state.copied = nil
            state.notice = Notice("Copied selection")
        } else {
            copy()
        }
    }

    private func copy() {
        guard let title = writeEntry() else { return }
        state.notice = nil
        // The light must cross the spell that was copied.
        state.release()
        state.copied = title
        state.copies += 1
        state.finishedIdea = state.mode == .ideas
    }

    /// The panel closes at once, so the menu bar icon confirms the copy.
    private func copyAndClose() {
        guard let title = writeEntry() else { return }
        AccessibilityNotification.Announcement("Copied \(title)").post()
        state.finishedIdea = state.mode == .ideas
        model.closeAfterCopy?()
    }

    /// Puts the previewed spell, or the prompt for the idea, on the clipboard and returns its title. A notice tells of a failure.
    private func writeEntry() -> String? {
        guard !state.settings, let entry = state.picker.preview(in: entries) else { return nil }
        var text = entry.markdown
        if state.mode == .ideas {
            let idea = Idea(id: entry.id, text: entry.markdown)
            guard !idea.isBlank else {
                state.copied = nil
                state.notice = Notice("Write the idea first.")
                return nil
            }
            text = idea.prompt
        }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else {
            state.copied = nil
            state.notice = Notice("Couldn’t copy. Try again.")
            return nil
        }
        if state.mode == .spells { state.finishedQuery = state.picker.query }
        return entry.title
    }

    private func togglePin(_ entry: SkillPicker.Entry) {
        state.copied = nil
        let saved = model.setPinned(!entry.isPinned, entry.id)
        state.notice = saved ? Notice("\(entry.isPinned ? "Unpinned" : "Pinned") \(entry.title)") : nil
    }
}

/// Shared insets so the header, sidebar, detail, and footer share column edges.
enum Layout {
    static let inset: CGFloat = 16
    static let readingInset: CGFloat = 20
    static let barHeight: CGFloat = 52
    static let footerHeight: CGFloat = 36
    static let listInset: CGFloat = 12
    static let listFade: CGFloat = 24
}

/// Fills the detail pane when there is nothing to show.
private struct EmptyDetail<Actions: View>: View {
    let title: String
    let symbol: String
    var text: String?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title).font(.uiHeading).fontWeight(.regular).bold(false)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: symbol)
            }
        } description: {
            if let text { Text(text) }
        } actions: {
            HStack(spacing: 8, content: actions).buttonStyle(ActionButtonStyle())
        }
    }
}

/// A quiet text button in the footer. Its hover fill does not change the layout.
private struct FooterButton<Label: View>: View {
    @StateObject private var hover = HoverState()
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6, content: label)
                .foregroundStyle(hover.inside ? Color.primary : .quietText)
                .padding(.horizontal, 6)
                .frame(minWidth: 26, minHeight: 24)
                .background(Color.primary.opacity(hover.inside ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                // The full height of the footer takes the click.
                .frame(height: Layout.footerHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover.inside = $0 }
        .fixedSize()
        .padding(.horizontal, -6)
    }
}

struct KeyHint: View {
    let keys: String
    var boxed = false

    var body: some View {
        Text(keys)
            .font(.uiCaption)
            .padding(.horizontal, boxed ? 6 : 0)
            .frame(minHeight: 21)
            .background(.quaternary.opacity(boxed ? 1 : 0), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// The line under the spell title. It is absent when there is nothing to say.
/// A long author shortens first, so the rest stays readable.
private struct SpellByline: View {
    let author: String?
    let manualOnly: Bool

    var body: some View {
        if author != nil || manualOnly {
            HStack(spacing: 0) {
                if let author {
                    Text(verbatim: author).truncationMode(.tail).help(author)
                    if manualOnly { Text(verbatim: " · ").fixedSize() }
                }
                if manualOnly {
                    Text("Manual only").fixedSize()
                        .help("Runs only when you call it by name.")
                }
            }
            .lineLimit(1)
            .font(.uiCaption)
            .foregroundStyle(Color.quietText)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct SkillRow: View {
    @ObservedObject private var covered: ListGlide.Covered
    @ObservedObject private var hovered: ListGlide.Hovered
    let entry: SkillPicker.Entry
    let row: Int
    let previewed: Bool
    let listFocused: Bool
    let glide: ListGlide
    /// Absent for rows that cannot be pinned.
    let pin: (() -> Void)?
    let copy: () -> Void
    let select: () -> Void

    init(entry: SkillPicker.Entry, row: Int, previewed: Bool, listFocused: Bool, glide: ListGlide,
         pin: (() -> Void)?, copy: @escaping () -> Void, select: @escaping () -> Void) {
        self.entry = entry
        self.row = row
        self.previewed = previewed
        self.listFocused = listFocused
        self.glide = glide
        self.pin = pin
        self.copy = copy
        self.select = select
        covered = glide.covered
        hovered = glide.hovered
    }

    private static let pinWidth: CGFloat = 24

    private var selected: Bool { listFocused && covered.row == row }
    private var isHovered: Bool { hovered.id == entry.id }

    private var fill: Color {
        // No animation, so the fill keeps up with a fast pointer.
        Color.primary.opacity(isHovered && covered.row != row ? 0.06 : 0)
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Text(entry.title).font(.uiBody).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                // The tools go here. All rows keep the space, so titles never change width.
                KeyHint(keys: "⌘C").hidden().fixedSize().padding(.leading, pin == nil ? 0 : Self.pinWidth)
            }
            .padding(.horizontal, 8)
            .frame(height: ListGlide.rowHeight)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(entry.title)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.isPinned ? "Pinned" : "")
        .accessibilityAddTraits(previewed ? .isSelected : [])
        .overlay(alignment: .trailing) { tools }
        .onHover { glide.setPointer(in: entry.id, inside: $0) }
        .onDisappear { glide.setPointer(in: entry.id, inside: false) }
    }

    /// The menu and the preview give the same actions to VoiceOver.
    private var tools: some View {
        HStack(spacing: 0) {
            if let pin, entry.isPinned || isHovered {
                RowTool(selected: selected, hoverEnabled: isHovered, action: pin) {
                    Image(systemName: entry.isPinned ? "pin.fill" : "pin").imageScale(.small).frame(width: 12)
                }
                .help(entry.isPinned ? "Unpin" : "Pin")
            } else if pin != nil {
                Color.clear.frame(width: Self.pinWidth, height: 1).allowsHitTesting(false)
            }
            // The highlight draws the hint, so the two move together. This is only the click area.
            RowTool(selected: selected, hoverEnabled: isHovered, action: copy) { KeyHint(keys: "⌘C").hidden() }
                .help("Copy (⌘C)")
                .allowsHitTesting(previewed)
        }
        .fixedSize()
        .padding(.trailing, 2)
        .accessibilityHidden(true)
    }
}

/// A small button at the end of a row.
private struct RowTool<Label: View>: View {
    @StateObject private var hover = HoverState()
    let selected: Bool
    let hoverEnabled: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    private var isHovered: Bool { hover.inside && hoverEnabled }

    var body: some View {
        Button(action: action) {
            label()
                .font(.uiCaption)
                .foregroundStyle(selected ? Color.white : isHovered ? .primary : .quietText)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background((selected ? Color.white : .primary).opacity(isHovered ? (selected ? 0.18 : 0.08) : 0),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(height: ListGlide.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover.inside = $0 }
    }
}
#endif
