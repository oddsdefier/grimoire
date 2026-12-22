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
    @Published var showsMetadata = false
    @Published var readingHeight: CGFloat?
    var focusBeforeMetadata: LibraryFocus?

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
    let copied: String?
    let focus: LibraryFocus?
    let showsMetadata: Bool
    let hasPreview: Bool
}

struct LibraryView: View {
    let model: AppModel
    @StateObject private var state = PickerState()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pixelLength) private var pixel
    static let size = NSSize(width: 780, height: 530)
    @FocusState private var focus: LibraryFocus?

    private var localMode: Bool { model.active.isEmpty }

    private var entries: [SkillPicker.Entry] {
        let library: SkillPicker.Library = localMode
            ? .local(model.local.skills)
            : .remote(model.sync.library?.snapshot.skills ?? [])
        return state.picker.results(in: library)
    }

    var body: some View {
        let results = entries
        let preview = state.picker.preview(in: results)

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
                detail(preview)
                    .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
            separator
            Stable(key: FooterKey(notice: state.notice, copied: state.copied, focus: focus,
                                  showsMetadata: state.showsMetadata, hasPreview: preview != nil)) {
                footer(hasResults: preview != nil)
            }
            .equatable()
        }
        .frame(width: Self.size.width, height: state.readingHeight ?? Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: state.copied) {
            guard let copied = state.copied else { return }
            AccessibilityNotification.Announcement("Copied \(copied)").post()
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { state.copied = nil }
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

    /// The icon and status line share this. The reset is instant, so list navigation never animates.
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
                    .foregroundStyle(focus == .search ? Color.accentColor : .quietText)
                    .accessibilityHidden(true)
                TextField("Search spells", text: $state.picker.query)
                    .font(.uiSearch)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                    .onSubmit { copy() }
                    .onKeyPress(.downArrow) {
                        let results = entries
                        guard !results.isEmpty else { return .ignored }
                        state.picker.selectFirst(in: results)
                        focus = .results
                        return .handled
                    }
                if !state.picker.query.isEmpty {
                    Button {
                        state.picker.query = ""
                        focus = .search
                    } label: {
                        Label("Clear search", systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly)
                            .frame(width: 24, height: 40)
                            .contentShape(.interaction, Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.quietText)
                    .padding(.horizontal, -4)
                    .help("Clear search")
                }
                Button(action: focusSearch) {
                    KeyHint(keys: "⌘K")
                        .frame(height: 40)
                        .contentShape(.interaction, Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.quietText)
                .keyboardShortcut("k")
                .accessibilityLabel("Focus search")
                .help("Focus search (⌘K)")
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 40)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(focus == .search ? Color.primary.opacity(contrast == .increased ? 0.85 : 0.5)
                                  : Color(nsColor: .separatorColor),
                                  lineWidth: focus == .search || contrast == .increased ? 1 : pixel)
                    .allowsHitTesting(false)
            }
            Picker("Library", selection: Binding(get: { model.active }, set: model.select)) {
                Label("Local", systemImage: "internaldrive").tag("")
                ForEach(model.sources) { source in
                    Label(source.name, systemImage: "network").tag(source.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .frame(maxWidth: 136)
            .help("Choose a library")
            let reading = state.readingHeight != nil
            let readingLabel = reading ? "Exit reading mode" : "Enter reading mode"
            Button(readingLabel, systemImage: reading ? "book.fill" : "book") {
                state.readingHeight = reading ? nil : readingHeight
                if !reading, hasPreview { focus = .preview }
            }
            .buttonStyle(ActionButtonStyle(.icon))
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .accessibilityLabel(readingLabel)
            .help("\(readingLabel) (⇧⌘R)")
            Button("Settings", systemImage: "gearshape") { state.settings = true }
                .buttonStyle(ActionButtonStyle(.icon))
                .accessibilityLabel("Settings")
                .help("Settings (⌘,)")
        }
        .padding(.horizontal, Layout.inset)
        .padding(.vertical, 12)
    }

    private func sidebar(_ results: [SkillPicker.Entry], previewID: String?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Spells").font(.uiHeading)
                Text(results.count, format: .number)
                    .font(.uiBody)
                    .monospacedDigit()
                    .foregroundStyle(Color.quietText)
                Spacer()
                if localMode {
                    Button("New spell", systemImage: "plus") { state.editor = LocalSkill() }
                        .help("New spell")
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") { model.sync.refresh() }
                        .help("Refresh now")
                }
            }
            .buttonStyle(ActionButtonStyle(.icon))
            .padding(.horizontal, Layout.inset)
            .frame(height: Layout.barHeight)
            if localMode {
                Picker("Stage", selection: $state.picker.stage) {
                    Text("All").tag(LocalSkill.Stage?.none)
                    ForEach(LocalSkill.Stage.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Layout.inset)
                .padding(.bottom, 8)
                .onChange(of: state.picker.stage) { _, _ in focus = .search }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { entry in
                            SkillRow(entry: entry, previewed: entry.id == previewID,
                                     selected: focus == .results && entry.id == previewID) {
                                state.picker.selectedID = entry.id
                                focus = .results
                            }
                        }
                    }
                    .padding(.horizontal, Layout.inset - SkillRow.inset)
                    .padding(.vertical, 4)
                    .thinScrollbars()
                }
                .focusable(!results.isEmpty)
                .focused($focus, equals: .results)
                .focusEffectDisabled()
                .accessibilityLabel("Spells")
                .onKeyPress(.upArrow) {
                    state.picker.move(.up, in: results)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    state.picker.move(.down, in: results)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    guard previewID != nil else { return .ignored }
                    focus = .preview
                    return .handled
                }
                .onKeyPress(.return) {
                    copy()
                    return .handled
                }
                .onChange(of: state.picker.selectedID) { _, id in
                    if let id, let entry = results.first(where: { $0.id == id }) {
                        proxy.scrollTo(id)
                        AccessibilityNotification.Announcement(entry.title).post()
                    } else if let first = results.first {
                        proxy.scrollTo(first.id, anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder private func detail(_ preview: SkillPicker.Entry?) -> some View {
        if let entry = preview {
            let document = state.document(for: entry)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.uiHeading)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(entry.title)
                        SpellByline(header: document.header, status: entry.local?.stage.rawValue ?? "Read-only")
                    }
                    Spacer(minLength: 12)
                    if !document.header.fields.isEmpty {
                        Button("Spell metadata", systemImage: "info.circle") { state.showsMetadata.toggle() }
                            .accessibilityLabel("Spell metadata")
                            .help("Spell metadata (⌘I)")
                            .keyboardShortcut("i")
                            .popover(isPresented: $state.showsMetadata, arrowEdge: .bottom) {
                                SpellMetadata(fields: document.header.fields)
                            }
                    }
                    if let local = entry.local {
                        Button("Edit spell", systemImage: "pencil") { state.editor = local }
                            .accessibilityLabel("Edit spell")
                            .help("Edit spell")
                        Button("Export spell…", systemImage: "square.and.arrow.up") { export(local) }
                            .accessibilityLabel("Export spell")
                            .help("Export SKILL.md…")
                    }
                    Button("Copy", systemImage: state.copied == nil ? "doc.on.doc" : "checkmark", action: copy)
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .animation(copyFeedback, value: state.copied == nil)
                        .buttonStyle(ActionButtonStyle(.primary))
                        .keyboardShortcut("c")
                        .help("Copy the full SKILL.md (⌘C)")
                }
                .buttonStyle(ActionButtonStyle(.icon))
                .padding(.horizontal, Layout.readingInset)
                .frame(height: Layout.barHeight)
                separator
                MarkdownPreview(document: document)
                    .id(entry.id)
                    .focused($focus, equals: .preview)
                    .focusEffectDisabled()
                    .accessibilityLabel("Spell preview")
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { focus = .preview })
                    .onKeyPress(.leftArrow) {
                        if state.picker.selectedID != entry.id { state.picker.selectedID = entry.id }
                        focus = .results
                        return .handled
                    }
                    .onKeyPress(.return) {
                        copy()
                        return .handled
                    }
            }
        } else if localMode && model.local.skills.isEmpty {
            ContentUnavailableView {
                Label {
                    Text("No local spells yet").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    SpellMark(isDraft: true).frame(width: 44, height: 44)
                }
            } description: {
                Text("Create a spell on this Mac or add a source in Settings.")
            } actions: {
                Button("New spell", systemImage: "plus") { state.editor = LocalSkill() }
                    .buttonStyle(ActionButtonStyle(.primary))
            }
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
                Button("Refresh") { model.sync.refresh() }
                    .buttonStyle(ActionButtonStyle())
            }
        } else if !localMode && model.sync.library?.snapshot.skills.isEmpty == true {
            ContentUnavailableView {
                Label {
                    Text("No spells in this library").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    Image(systemName: "folder")
                }
            } description: {
                Text("Choose another library or add a SKILL.md file on the source machine.")
            }
        } else {
            ContentUnavailableView {
                Label {
                    Text("No matching spells").font(.uiHeading).fontWeight(.regular).bold(false)
                } icon: {
                    Image(systemName: "magnifyingglass")
                }
            } description: {
                Text("Try another name or show all spells in this library.")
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

    private func footer(hasResults: Bool) -> some View {
        let activePane = state.showsMetadata ? state.focusBeforeMetadata : focus
        let syncedAt = localMode ? nil : model.sync.library?.syncedAt
        let status = state.notice ?? model.settingsError ?? model.preferences.warning ?? (localMode
            ? model.local.warning ?? "On this Mac" : model.sync.cacheWarning ?? model.sync.status)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                // Crossfade so the status line does not pop. Opacity only, so reduced motion keeps it.
                ZStack(alignment: .leading) {
                    if let copied = state.copied {
                        Label("Copied \(copied)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .transition(.opacity)
                    } else {
                        Text(status)
                            .lineLimit(syncedAt == nil ? 2 : 1)
                            .help(status)
                            .transition(.opacity)
                    }
                }
                .animation(copyFeedback, value: state.copied)
                if let syncedAt {
                    Text("Last synced \(syncedAt.formatted(date: .abbreviated, time: .shortened))")
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            Spacer()
            if hasResults {
                if activePane == .search {
                    HStack(spacing: 6) {
                        KeyHint(keys: "↓")
                        Text("Select first spell")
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
                    KeyHint(keys: "⌘C")
                    Text("Copy spell")
                }
            }
        }
        .foregroundStyle(Color.quietText)
        .font(.uiCaption)
        .padding(.horizontal, Layout.inset)
        // Two lines always fit, so a status change never resizes the panes above.
        .frame(height: Layout.footerHeight)
    }

    private func focusSearch() {
        guard !state.settings, state.editor == nil else { return }
        if focus == .search, let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            editor.selectAll(nil)
        }
        focus = .search
    }

    private func copy() {
        guard !state.settings, state.editor == nil, let entry = state.picker.preview(in: entries) else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(entry.markdown, forType: .string) {
            state.notice = nil
            state.copied = entry.title
        } else {
            state.copied = nil
            state.notice = "Couldn’t copy the spell."
        }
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
                state.notice = error.localizedDescription
            }
        }
    }
}

/// Shared insets so the header, sidebar, detail, and footer share column edges.
enum Layout {
    static let inset: CGFloat = 16
    static let readingInset: CGFloat = 20
    static let barHeight: CGFloat = 52
    static let footerHeight: CGFloat = 44
}

private struct KeyHint: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(.uiCaption)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 21)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
    }
}

/// The line under the spell title. A long author shortens first, so the status stays readable.
private struct SpellByline: View {
    let header: FrontMatter
    let status: String

    var body: some View {
        HStack(spacing: 0) {
            if let author = header.author {
                Text(verbatim: author).truncationMode(.tail).help(author)
                Text(verbatim: " · ").fixedSize()
            }
            if header.isManualOnly {
                Text("Manual only").fixedSize()
                    .help("The agent never starts this spell. Call it by name.")
                Text(verbatim: " · ").fixedSize()
            }
            Text(status).fixedSize()
        }
        .lineLimit(1)
        .font(.uiCaption)
        .foregroundStyle(Color.quietText)
        .accessibilityElement(children: .combine)
    }
}

private struct SkillRow: View {
    static let inset: CGFloat = 8
    let entry: SkillPicker.Entry
    let previewed: Bool
    let selected: Bool
    let select: () -> Void

    private var fill: Color {
        if selected { return Color(nsColor: .selectedContentBackgroundColor) }
        return previewed ? Color.accentColor.opacity(0.12) : .clear
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                SpellMark(isDraft: entry.local?.stage == .draft)
                    .foregroundStyle(selected ? Color.primary : .quietText)
                    .frame(width: 16, height: 16)
                Text(entry.title).font(.uiBody).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.inset)
            .frame(height: 30)
            .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(entry.title)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.local?.stage.rawValue ?? "Read-only")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
private final class EditorState: ObservableObject {
    @Published var item: LocalSkill
    @Published var error: String?
    @Published var confirmDelete = false

    init(_ item: LocalSkill) { self.item = item }
}

struct SkillEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pixelLength) private var pixel
    @StateObject private var state: EditorState
    let store: LocalLibrary
    let completion: (LocalSkill?) -> Void

    private var isEditing: Bool { store.skills.contains { $0.id == state.item.id } }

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
                    TextField("Spell name", text: $state.item.name)
                        .textFieldStyle(.roundedBorder)
                }
                Picker("Stage", selection: $state.item.stage) {
                    ForEach(LocalSkill.Stage.allCases) { value in Text(value.rawValue).tag(value) }
                }
                .fixedSize()
            }
            Text("SKILL.md").font(.uiHeading)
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
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .help(error)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        completion(try store.save(state.item))
                        dismiss()
                    } catch {
                        state.error = error.localizedDescription
                    }
                }
                .buttonStyle(ActionButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(ActionButtonStyle())
        }
        .alert("Delete this local spell?", isPresented: $state.confirmDelete) {
            Button("Delete", role: .destructive) {
                do {
                    try store.delete(state.item.id)
                    completion(nil)
                    dismiss()
                } catch {
                    state.error = error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .padding(20)
        .frame(width: 600, height: 420)
    }
}
#endif
