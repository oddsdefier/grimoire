#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import SwiftUI

@MainActor
private final class SettingsState: ObservableObject {
    @Published var name = ""
    @Published var hostname = ""
    @Published var testing = false
    @Published var result: String?
    @Published var removing: Source?
    @Published var editing: Source?
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    let model: AppModel
    @StateObject private var state = SettingsState()
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.uiTitle)
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    ForEach(model.sources) { source in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.name).font(.uiBody)
                                Text(source.host).foregroundStyle(Color.quietText)
                                if model.sync.source?.id == source.id, let folder = model.sync.library?.snapshot.folder {
                                    Text(folder).foregroundStyle(Color.quietText)
                                }
                            }.font(.uiCaption)
                            Spacer()
                            Menu {
                                Button("Edit name") {
                                    state.editing = source
                                    state.name = source.name
                                    state.hostname = source.host
                                    state.result = nil
                                }.disabled(state.testing)
                                Button("Clear cache") {
                                    perform { try model.sync.clearCache(for: source); return "Cached copy cleared." }
                                }.help("If this is the active source, Grimoire will try to load a fresh copy.")
                                Divider()
                                Button("Remove…", role: .destructive) { state.removing = source }
                            } label: {
                                Label("Actions for \(source.name)", systemImage: "ellipsis.circle")
                                    .labelStyle(.iconOnly)
                                    .frame(width: 40, height: 40)
                                    .contentShape(.interaction, Rectangle())
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            // The 40 pt click area extends past the icon; the icon keeps the trailing edge.
                            .padding(.horizontal, -12)
                            .padding(.vertical, -4)
                            .help("Source actions")
                        }
                    }
                    TextField("Display name", text: $state.name, prompt: Text("Optional"))
                    TextField("Tailscale hostname", text: $state.hostname, prompt: Text("machine.tailnet.ts.net"))
                        .disabled(state.editing != nil || state.testing)
                    HStack {
                        Button { test() } label: {
                            // The hidden title holds the width, so the next button stays in place.
                            Text("Test connection")
                                .hidden()
                                .overlay { Text(state.testing ? "Testing…" : "Test connection") }
                        }
                        .disabled(state.testing || state.hostname.isEmpty)
                        Button("Save & use") {
                            perform {
                                try model.save(Source(name: state.name, hostname: state.hostname))
                                resetForm()
                                return "Source saved."
                            }
                        }
                        .buttonStyle(ActionButtonStyle(.primary))
                        .disabled(state.testing || state.hostname.isEmpty)
                        if state.editing != nil {
                            Button("Cancel edit") { resetForm() }.disabled(state.testing)
                        }
                    }
                    .buttonStyle(ActionButtonStyle())
                    Text("The source helper controls which folder is shared. Grimoire can’t write to it.")
                        .font(.uiCaption).foregroundStyle(Color.quietText)
                } header: { Text("Tailnet sources").font(.uiHeading) }
                Section {
                    Picker("Global shortcut", selection: Binding(get: { model.shortcut }, set: model.setShortcut)) {
                        ForEach(Shortcut.allCases) { shortcut in Text(shortcut.rawValue).tag(shortcut) }
                    }
                    if let message = model.shortcutError {
                        Text(message).font(.uiCaption).foregroundStyle(Color.quietText)
                    }
                    Toggle("Show in Dock", isOn: Binding(get: { model.preferences.showsInDock }, set: { shows in
                        perform { try model.setShowsInDock(shows); return nil }
                    }))
                    Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { enabled in
                        perform {
                            try model.setLogin(enabled)
                            return enabled && !model.launchAtLogin ? "Approve Grimoire in Login Items." : nil
                        }
                    }))
                    Text("Grimoire saves local spells on this Mac, outside any agent or sync folder.")
                        .font(.uiCaption).foregroundStyle(Color.quietText)
                } header: { Text("Mac").font(.uiHeading) }
            }
            .formStyle(.grouped)
            .thinScrollbars()
            Divider()
            HStack {
                Button("Quit Grimoire") { NSApp.terminate(nil) }
                // The result sits in the button row, so it does not resize the form.
                if let result = model.preferences.warning ?? state.result {
                    Text(result)
                        .monospacedDigit()
                        .font(.uiCaption)
                        .foregroundStyle(Color.quietText)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(result)
                        .padding(.leading, 4)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(ActionButtonStyle(.primary))
                    .keyboardShortcut(.cancelAction)
            }
            .buttonStyle(ActionButtonStyle())
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 600, height: 520)
        .alert("Remove this source?", isPresented: Binding(get: { state.removing != nil }, set: { if !$0 { state.removing = nil } }),
               presenting: state.removing) { source in
            Button("Remove", role: .destructive) {
                perform {
                    try model.remove(source)
                    if state.editing?.id == source.id { resetForm() }
                    return "Source removed."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the connection and its offline copy from Grimoire. It won’t change anything on the source.")
        }
    }

    private func test() {
        do {
            let source = try Source(name: state.name, hostname: state.hostname)
            state.testing = true
            state.result = nil
            Task {
                defer { state.testing = false }
                do {
                    let report = try await LibrarySync.test(source)
                    let label = report.skillCount == 1 ? "1 spell" : "\(report.skillCount) spells"
                    state.result = "Connected · \(label) · \(report.folder)"
                } catch {
                    state.result = error.localizedDescription
                }
            }
        } catch {
            state.result = error.localizedDescription
        }
    }

    private func resetForm() {
        state.editing = nil
        state.name = ""
        state.hostname = ""
    }

    private func perform(_ work: () throws -> String?) {
        do { state.result = try work() } catch { state.result = error.localizedDescription }
    }
}
#endif
