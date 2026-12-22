#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import SwiftUI

@MainActor
private final class SettingsState: ObservableObject {
    @Published var adding = false
    @Published var name = ""
    @Published var hostname = ""
    @Published var testing = false
    @Published var result: String?
    @Published var formMessage: FormMessage?
    @Published var removing: Source?
    @Published var editing: Source?
}

private struct FormMessage: Equatable {
    let text: String
    var failed = false
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    let model: AppModel
    @StateObject private var state = SettingsState()
    @FocusState private var nameFocused: Bool

    private var showsForm: Bool { state.adding || state.editing != nil }
    private var blocksForm: Bool {
        state.testing || state.hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.uiTitle)
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    ForEach(model.sources) { source in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.name).font(.uiBody).help(source.name)
                                Text(source.host).foregroundStyle(Color.quietText).help(source.host)
                                if model.sync.source?.id == source.id, let folder = model.sync.library?.snapshot.folder {
                                    Text(folder).foregroundStyle(Color.quietText).help(folder)
                                }
                            }
                            .font(.uiCaption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            Spacer()
                            Menu {
                                Button("Rename") {
                                    state.editing = source
                                    state.name = source.name
                                    state.hostname = source.host
                                    state.result = nil
                                    state.formMessage = nil
                                }.disabled(state.testing)
                                Button("Clear offline copy") {
                                    perform(or: "Couldn’t clear the offline copy. Try again.") { try model.sync.clearCache(for: source); return "Offline copy cleared." }
                                }.help("The active source syncs again.")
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
                    if showsForm {
                        TextField("Name", text: $state.name, prompt: Text("Optional"))
                            .focused($nameFocused)
                            .onAppear { nameFocused = true }
                        TextField("Hostname", text: $state.hostname, prompt: Text("mac.tailnet.ts.net"))
                            .disabled(state.editing != nil || state.testing)
                            .onChange(of: state.hostname) { _, _ in state.formMessage = nil }
                        if let message = state.formMessage {
                            Text(message.text)
                                .monospacedDigit()
                                .font(.uiCaption)
                                .foregroundStyle(message.failed ? Color.errorText : .quietText)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        HStack {
                            Button { test() } label: {
                                // The hidden title is the longer one. It holds the width, so the next button stays in place.
                                Text("Testing…")
                                    .hidden()
                                    .overlay { Text(state.testing ? "Testing…" : "Test") }
                            }
                            .disabled(blocksForm)
                            Button("Save & use", action: save)
                                .buttonStyle(ActionButtonStyle(.primary))
                                .keyboardShortcut(.defaultAction)
                                .disabled(blocksForm)
                            Button("Cancel") { resetForm() }.disabled(state.testing)
                        }
                        .buttonStyle(ActionButtonStyle())
                    } else {
                        Button("Add source…") {
                            state.result = nil
                            state.adding = true
                        }
                        .buttonStyle(ActionButtonStyle())
                    }
                } header: { Text("Tailnet sources").font(.uiHeading) }
                Section {
                    ShortcutField(model: model)
                    Toggle("Show in Dock", isOn: Binding(get: { model.preferences.showsInDock }, set: { shows in
                        perform(or: "Couldn’t save the setting. Check disk space.") { try model.setShowsInDock(shows); return nil }
                    }))
                    Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { enabled in
                        perform(or: "Couldn’t change this. Use Login Items in System Settings.") {
                            try model.setLogin(enabled)
                            return enabled && !model.launchAtLogin ? "Allow Grimoire in Login Items." : nil
                        }
                    }))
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
                    // Return saves the open form first, so it cannot drop a new source.
                    .keyboardShortcut(showsForm ? nil : .defaultAction)
            }
            .buttonStyle(ActionButtonStyle())
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 600, height: 520)
        .background {
            // A button takes one shortcut only, so Escape has its own.
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .focusable(false)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onChange(of: state.formMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message.text).post() }
        }
        .tint(.brandFill)
        .alert("Remove “\(state.removing?.name ?? "")”?", isPresented: Binding(get: { state.removing != nil }, set: { if !$0 { state.removing = nil } }),
               presenting: state.removing) { source in
            Button("Remove source", role: .destructive) {
                perform(or: "Couldn’t remove the source. Try again.") {
                    try model.remove(source)
                    if state.editing?.id == source.id { resetForm() }
                    return "Source removed."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This deletes its offline copy. Spells on the source don’t change.")
        }
    }

    private func test() {
        do {
            let source = try Source(name: state.name, hostname: state.hostname)
            state.testing = true
            state.result = nil
            state.formMessage = nil
            Task {
                defer { state.testing = false }
                do {
                    let report = try await LibrarySync.test(source)
                    let label = report.skillCount == 1 ? "1 spell" : "\(report.skillCount) spells"
                    state.formMessage = FormMessage(text: "Connected · \(label) · \(report.folder)")
                } catch {
                    fail(error, or: "Test failed. Check the source helper.")
                }
            }
        } catch {
            fail(error, or: "Test failed. Check the source helper.")
        }
    }

    private func save() {
        do {
            try model.save(Source(name: state.name, hostname: state.hostname))
            resetForm()
            state.result = "Source saved."
        } catch {
            fail(error, or: "Couldn’t save the source. Check disk space.")
        }
    }

    private func fail(_ error: Error, or fallback: String) {
        state.formMessage = FormMessage(text: error.message(or: fallback), failed: true)
    }

    private func resetForm() {
        state.adding = false
        state.editing = nil
        state.result = nil
        state.formMessage = nil
        state.name = ""
        state.hostname = ""
    }

    private func perform(or failure: String, _ work: () throws -> String?) {
        do { state.result = try work() } catch { state.result = error.message(or: failure) }
    }
}
#endif
