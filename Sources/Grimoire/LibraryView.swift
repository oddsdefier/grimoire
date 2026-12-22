#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import SwiftUI
import UniformTypeIdentifiers

private enum LibraryFocus { case search, results, preview }

@MainActor
private final class PickerState: ObservableObject {
    @Published var picker = SkillPicker() {
        didSet {
            if notice != nil { notice = nil }
            if copied != nil { copied = nil }
        }
    }
    @Published var settings = false
    @Published var editor: LocalSkill?
    @Published var notice: String?
    @Published var copied: String?
    /// Each spell copy adds one, so a second copy of the same spell also shows the light.
    @Published var copies = 0
    /// The search that found the last copied spell. That search is done, so the next opening clears it.
    var finishedQuery: String?
    @Published var showsMetadata = false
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
    let query: String
    let focus: LibraryFocus?
    let readingHeight: CGFloat?
    let hasPreview: Bool
    let contrast: ColorSchemeContrast
    let pixel: CGFloat
}

private struct FooterKey: Equatable {
    let notice: String?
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

    private var localMode: Bool { model.active.isEmpty }

    private var entries: [SkillPicker.Entry] {
        let library: SkillPicker.Library = localMode
            ? .local(model.local.skills)
            : .remote(model.sync.library?.snapshot.skills ?? [])
        return state.picker.results(in: library, pins: model.preferences.pins)
    }

    var body: some View {
        let results = entries
        let preview = state.picker.preview(in: results)
        let shown = state.heldID.flatMap { id in results.first { $0.id == id } } ?? preview

        VStack(spacing: 0) {
            Stable(key: HeaderKey(query: state.picker.query, focus: focus, readingHeight: state.readingHeight,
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
            Stable(key: FooterKey(notice: state.notice, focus: focus,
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
        .task(id: state.notice) {
            guard let notice = state.notice else { return }
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { state.notice = nil }
        }
        .onAppear {
            focus = .search
            state.prepare(results, around: preview?.id)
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
            state.prepare(results, around: id)
        }
        .onChange(of: model.focusRequest) { _, _ in
            if state.readingHeight != nil { state.readingHeight = readingHeight }
            state.notice = nil
            state.copied = nil
            state.release()
            if state.finishedQuery == state.picker.query { state.picker.query = "" }
            state.finishedQuery = nil
            // The clock stops while the window is closed.
            state.glide.jump(to: state.glide.row)
            focusSearch()
        }
        .onChange(of: model.settingsRequest) { _, _ in
            if state.editor == nil { state.settings = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if state.readingHeight != nil { state.readingHeight = readingHeight }
        }
        .onChange(of: model.active) { _, _ in
            state.picker = SkillPicker()
            focus = .search
        }
        .tint(.brandFill)
        .sheet(isPresented: $state.settings) { SettingsView(model: model) }
        .sheet(item: $state.editor) { item in
            SkillEditor(original: item, store: model.local) { saved in
                if saved != nil {
                    state.picker.stage = nil
                    state.picker.query = ""
                }
                state.picker.selectedID = saved?.id.uuidString
            }
        }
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
                    .foregroundStyle(focus == .search ? Color.brandMark : .quietText)
                    .accessibilityHidden(true)
                TextField("Search spells", text: $state.picker.query)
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
                    .strokeBorder(focus == .search ? Color.primary.opacity(contrast == .increased ? 0.85 : 0.5)
                                  : Color(nsColor: .separatorColor),
                                  lineWidth: focus == .search || contrast == .increased ? 1 : pixel)
                    .allowsHitTesting(false)
            }
            libraryMenu
            let reading = state.readingHeight != nil
            let readingLabel = reading ? "Exit reading mode" : "Enter reading mode"
            HStack(spacing: 8) {
                if localMode {
                    Button("New spell", systemImage: "plus") { state.editor = LocalSkill() }
                        .accessibilityLabel("New spell")
                        .help("New spell")
                }
                Button(readingLabel, systemImage: reading ? "book.fill" : "book") {
                    state.readingHeight = reading ? nil : readingHeight
                    if !reading, hasPreview { focus = .preview }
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

    /// A menu picker ignores its width limit, so a long name would cover the search field. This label truncates.
    private var libraryMenu: some View {
        let source = model.sources.first { $0.id == model.active }
        let name = source?.name ?? "Local"
        return Menu {
            Picker("Library", selection: Binding(get: { model.active }, set: model.select)) {
                Label("Local", systemImage: "internaldrive").tag("")
                ForEach(model.sources) { source in
                    Label(source.name, systemImage: "network").tag(source.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            if source != nil {
                let refreshing = model.sync.phase == .connecting
                Button(refreshing ? "Refreshing…" : "Refresh") { model.sync.refresh() }
                    .disabled(refreshing)
            }
            Button("Settings…") { state.settings = true }
        } label: {
            HStack(spacing: 6) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.uiBody)
            .frame(maxWidth: 136, minHeight: 40)
            // A short name takes only its own width. Search gets the rest.
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(.interaction, Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Library")
        .accessibilityValue(name)
        .help("Choose a library: \(name)")
    }

    private func sidebar(_ results: [SkillPicker.Entry], previewID: String?) -> some View {
        let previewRow = results.firstIndex { $0.id == previewID }
        return VStack(spacing: 0) {
            if localMode {
                Picker("Stage", selection: $state.picker.stage) {
                    Text("All").tag(LocalSkill.Stage?.none)
                    ForEach(LocalSkill.Stage.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Layout.inset)
                .padding(.top, 12)
                .padding(.bottom, 4)
                .onChange(of: state.picker.stage) { _, _ in focus = .search }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: ListGlide.rowGap) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { row, entry in
                            SkillRow(entry: entry, row: row, previewed: row == previewRow,
                                     listFocused: focus == .results, glide: state.glide) {
                                state.picker.selectedID = entry.id
                                focus = .results
                            }
                            .contextMenu {
                                Button(entry.isPinned ? "Unpin" : "Pin",
                                       systemImage: entry.isPinned ? "pin.slash" : "pin") { togglePin(entry) }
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
                .accessibilityLabel("Spells")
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
            let document = state.document(for: entry)
            // The title already shows the name.
            let fields = document.header.fields.filter { $0.name != "name" || $0.value != entry.title }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.uiSpellTitle)
                            .foregroundStyle(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.spellTitle))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(entry.title)
                        SpellByline(author: document.header.author, manualOnly: document.header.isManualOnly,
                                    stage: entry.local?.stage.rawValue)
                    }
                    Spacer(minLength: 12)
                    if !fields.isEmpty {
                        Button("Show metadata", systemImage: "info.circle") {
                            state.release()
                            state.showsMetadata.toggle()
                        }
                            .accessibilityLabel("Show metadata")
                            .help("Show metadata (⌘I)")
                            .keyboardShortcut("i")
                            .popover(isPresented: $state.showsMetadata, arrowEdge: .bottom) {
                                SpellMetadata(fields: fields)
                            }
                    }
                    if let local = entry.local {
                        Button("Edit spell", systemImage: "pencil") { state.editor = local }
                            .accessibilityLabel("Edit spell")
                            .help("Edit spell")
                        Button("Export spell…", systemImage: "square.and.arrow.up") { export(local) }
                            .accessibilityLabel("Export spell")
                            .help("Export spell")
                    }
                    let copied = state.copied != nil
                    Button(action: copySelectionOrSpell) {
                        Label {
                            Text("Copy spell")
                        } icon: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc.fill")
                                .foregroundStyle(copied ? Color.brandMark : .primary)
                                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        }
                    }
                    .animation(copyFeedback, value: copied)
                    .accessibilityLabel(copied ? "Copied" : "Copy spell")
                    .keyboardShortcut("c")
                    .help("Copy spell (⌘C)")
                }
                .buttonStyle(ActionButtonStyle(.icon))
                .padding(.leading, Layout.readingInset)
                // The icon, not its hover area, lines up with the text.
                .padding(.trailing, Layout.readingInset - 8)
                .frame(height: Layout.barHeight)
                separator
                    .overlay(alignment: .top) {
                        // The preview has no focus ring, so this line shows keyboard focus.
                        if focus == .preview {
                            Rectangle()
                                .fill(Color.primary.opacity(contrast == .increased ? 0.85 : 0.5))
                                .frame(height: 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .zIndex(1)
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
                        if selection == nil || selection is NSTextView {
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
            .overlay {
                CopySheen(trigger: state.copies, active: state.copied != nil,
                          light: scheme == .dark ? .white : .brandMark, strength: scheme == .dark ? 0.13 : 0.16)
            }
        } else if localMode && model.local.skills.isEmpty {
            ContentUnavailableView {
                Label {
                    Text("No spells yet").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    SpellMark().frame(width: 44, height: 44)
                }
            } description: {
                Text("Create one, or add a source in Settings.")
            } actions: {
                Button("New spell", systemImage: "plus") { state.editor = LocalSkill() }
                    .buttonStyle(ActionButtonStyle(.primary))
            }
        } else if !localMode && model.sync.library == nil && model.sync.phase != .failed {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Loading…").font(.uiBody).foregroundStyle(Color.quietText)
            }
            .accessibilityElement(children: .combine)
        } else if !localMode && model.sync.library == nil {
            ContentUnavailableView {
                Label {
                    Text("Library not loaded").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    Image(systemName: "network")
                }
            } description: {
                Text(model.sync.status)
            } actions: {
                Button("Retry") { model.sync.refresh() }
                    .buttonStyle(ActionButtonStyle())
            }
        } else if !localMode && model.sync.library?.snapshot.skills.isEmpty == true {
            ContentUnavailableView {
                Label {
                    Text("No spells here").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    Image(systemName: "folder")
                }
            } description: {
                Text("Add a SKILL.md file to the source folder.")
            }
        } else {
            ContentUnavailableView {
                Label {
                    Text(emptyTitle).font(.uiHeading).fontWeight(.regular).bold(false)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "magnifyingglass")
                }
            } actions: {
                Button("Show all spells") {
                    state.picker.query = ""
                    state.picker.stage = nil
                    focus = .search
                }
                .buttonStyle(ActionButtonStyle())
            }
        }
    }

    private var emptyTitle: String {
        guard state.picker.query.isEmpty else { return "No results for “\(state.picker.query)”" }
        return state.picker.stage == .draft ? "No drafts" : "No ready spells"
    }

    /// One line: a notice, a problem, or the spell count and its state.
    private func footerLine(count: Int, problem: String?) -> String {
        if let notice = state.notice { return notice }
        let synced = localMode ? nil : model.sync.library.map { library in
            let date = library.syncedAt
            return "Synced " + (Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(.dateTime.month().day().hour().minute()))
        }
        if let problem {
            // An old library stays on screen when sync fails, so its age matters.
            guard model.sync.phase == .failed, let synced else { return problem }
            return "\(problem) \(synced)."
        }
        let spells = count == 1 ? "1 spell" : "\(count.formatted()) spells"
        if localMode { return "\(spells) · On this Mac" }
        guard let synced else { return model.sync.status }
        let progress = switch model.sync.phase {
        case .synced: synced
        case .connecting: "Refreshing…"
        default: model.sync.status
        }
        return "\(spells) · \(progress)"
    }

    private func footer(count: Int) -> some View {
        let activePane = state.showsMetadata ? state.focusBeforeMetadata : focus
        let problem = model.settingsError ?? model.preferences.warning ?? (localMode
            ? model.local.warning : model.sync.cacheWarning ?? (model.sync.phase == .failed ? model.sync.status : nil))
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
            }
            Spacer()
            // Hints keep their full width. A long status shortens instead.
            HStack(spacing: 16) {
                if count > 0 {
                    if activePane == .search {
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
                            Text(activePane == .preview ? "Spells" : "Read")
                        }
                    }
                    HStack(spacing: 6) {
                        KeyHint(keys: "↩")
                        Text("Copy and close")
                    }
                }
                // The app delegate handles Escape.
                HStack(spacing: 6) {
                    KeyHint(keys: "esc")
                    Text("Close")
                }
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
        guard !state.settings, state.editor == nil else { return }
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

    /// ⌘C copies the selected text first. A click on Copy always takes the full spell.
    private func copySelectionOrSpell() {
        if NSApp.currentEvent?.type == .keyDown, let view = selectedTextView,
           NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: nil) {
            state.copied = nil
            state.notice = "Copied selection"
        } else {
            copy()
        }
    }

    private func copy() {
        guard let title = writeSpell() else { return }
        state.notice = nil
        // The light must cross the spell that was copied.
        state.release()
        state.copied = title
        state.copies += 1
    }

    /// The panel closes at once, so the menu bar icon confirms the copy.
    private func copyAndClose() {
        guard let title = writeSpell() else { return }
        AccessibilityNotification.Announcement("Copied \(title)").post()
        model.closeAfterCopy?()
    }

    /// Puts the previewed spell on the clipboard and returns its title. A notice tells of a failure.
    private func writeSpell() -> String? {
        guard !state.settings, state.editor == nil, let entry = state.picker.preview(in: entries) else { return nil }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(entry.markdown, forType: .string) else {
            state.copied = nil
            state.notice = "Couldn’t copy. Try again."
            return nil
        }
        state.finishedQuery = state.picker.query
        return entry.title
    }

    private func togglePin(_ entry: SkillPicker.Entry) {
        state.copied = nil
        let saved = model.setPinned(!entry.isPinned, entry.id)
        state.notice = saved ? "\(entry.isPinned ? "Unpinned" : "Pinned") \(entry.title)" : nil
    }

    private func export(_ skill: LocalSkill) {
        state.copied = nil
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SKILL.md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = URL.downloadsDirectory
        panel.canCreateDirectories = true
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try skill.markdown.write(to: url, atomically: true, encoding: .utf8)
                state.notice = "Exported \(url.lastPathComponent)"
            } catch {
                state.notice = "Couldn’t export. Choose another folder."
            }
        }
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
    let stage: String?

    var body: some View {
        if author != nil || manualOnly || stage != nil {
            HStack(spacing: 0) {
                if let author {
                    Text(verbatim: author).truncationMode(.tail).help(author)
                    if manualOnly || stage != nil { dot }
                }
                if manualOnly {
                    Text("Manual only").fixedSize()
                        .help("Runs only when you call it by name.")
                    if stage != nil { dot }
                }
                if let stage { Text(stage).fixedSize() }
            }
            .lineLimit(1)
            .font(.uiCaption)
            .foregroundStyle(Color.quietText)
            .accessibilityElement(children: .combine)
        }
    }

    private var dot: some View { Text(verbatim: " · ").fixedSize() }
}

private struct SkillRow: View {
    @StateObject private var hover = HoverState()
    @ObservedObject private var covered: ListGlide.Covered
    let entry: SkillPicker.Entry
    let row: Int
    let previewed: Bool
    let listFocused: Bool
    let glide: ListGlide
    let select: () -> Void

    init(entry: SkillPicker.Entry, row: Int, previewed: Bool, listFocused: Bool, glide: ListGlide,
         select: @escaping () -> Void) {
        self.entry = entry
        self.row = row
        self.previewed = previewed
        self.listFocused = listFocused
        self.glide = glide
        self.select = select
        covered = glide.covered
    }

    private var selected: Bool { listFocused && covered.row == row }

    private var fill: Color {
        // No animation, so the fill keeps up with a fast pointer.
        Color.primary.opacity(hover.inside && covered.row != row ? 0.06 : 0)
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Text(entry.title).font(.uiBody).lineLimit(1).truncationMode(.middle)
                if entry.isPinned {
                    Image(systemName: "pin.fill")
                        .imageScale(.small)
                        .font(.uiCaption)
                        .foregroundStyle(selected ? Color.white : .quietText)
                }
                Spacer(minLength: 0)
                // The highlight draws the hint here. All rows keep the space, so titles never change width.
                ZStack(alignment: .trailing) {
                    KeyHint(keys: "⌘C").hidden()
                    if entry.local?.stage == .draft {
                        Text("Draft").font(.uiCaption).foregroundStyle(Color.quietText)
                            .opacity(covered.row == row ? 0 : 1)
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, 8)
            .frame(height: ListGlide.rowHeight)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.inside = $0 && glide.pointerMoved }
        .focusable(false)
        .help(entry.title)
        .accessibilityLabel(entry.title)
        .accessibilityValue([entry.isPinned ? "Pinned" : nil, entry.local?.stage.rawValue]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(previewed ? .isSelected : [])
    }
}

@MainActor
private final class EditorState: ObservableObject {
    @Published var item: LocalSkill
    @Published var error: String?
    @Published var confirmDelete = false
    @Published var confirmDiscard = false
    private let original: LocalSkill

    var changed: Bool { item != original }

    init(_ item: LocalSkill) {
        self.item = item
        original = item
    }
}

struct SkillEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pixelLength) private var pixel
    @StateObject private var state: EditorState
    let store: LocalLibrary
    let completion: (LocalSkill?) -> Void

    private var isEditing: Bool { store.skills.contains { $0.id == state.item.id } }
    private var savedName: String { store.skills.first { $0.id == state.item.id }?.name ?? state.item.name }

    init(original: LocalSkill, store: LocalLibrary, completion: @escaping (LocalSkill?) -> Void) {
        _state = StateObject(wrappedValue: EditorState(original))
        self.store = store
        self.completion = completion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isEditing ? "Edit spell" : "New spell")
                .font(.uiTitle)
            HStack {
                LabeledContent("Name") {
                    TextField("Code review", text: $state.item.name)
                        .textFieldStyle(.roundedBorder)
                }
                Picker("Stage", selection: $state.item.stage) {
                    ForEach(LocalSkill.Stage.allCases) { value in Text(value.rawValue).tag(value) }
                }
                .fixedSize()
            }
            Text("SKILL.md").font(.uiBody)
            TextEditor(text: $state.item.markdown)
                .font(.uiEditor)
                .accessibilityLabel("SKILL.md Markdown")
                .thinScrollbars()
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.quaternary, lineWidth: pixel)
                        .allowsHitTesting(false)
                }
            HStack {
                if isEditing {
                    Button("Delete…", role: .destructive) { state.confirmDelete = true }
                }
                // The error sits in the button row, so it does not resize the editor.
                if let error = state.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.uiCaption)
                        .foregroundStyle(Color.errorText)
                        .lineLimit(2)
                        .help(error)
                }
                Spacer()
                Button("Cancel") {
                    if state.changed { state.confirmDiscard = true } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                .alert("Discard changes?", isPresented: $state.confirmDiscard) {
                    Button("Discard changes", role: .destructive) { dismiss() }
                    Button("Keep editing", role: .cancel) {}
                } message: {
                    Text("You can’t undo this.")
                }
                Button("Save") {
                    do {
                        completion(try store.save(state.item))
                        dismiss()
                    } catch {
                        state.error = error.message(or: "Couldn’t save. Check disk space.")
                    }
                }
                .buttonStyle(ActionButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(ActionButtonStyle())
        }
        .alert("Delete “\(savedName)”?", isPresented: $state.confirmDelete) {
            Button("Delete spell", role: .destructive) {
                do {
                    try store.delete(state.item.id)
                    completion(nil)
                    dismiss()
                } catch {
                    state.error = error.message(or: "Couldn’t delete. Try again.")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can’t undo this.")
        }
        .padding(20)
        .frame(width: 600, height: 420)
        // Escape must go through Cancel, so it cannot drop changes.
        .interactiveDismissDisabled(state.changed)
    }
}
#endif
