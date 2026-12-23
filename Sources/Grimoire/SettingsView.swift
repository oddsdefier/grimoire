#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import SwiftUI

@MainActor
private final class SettingsState: ObservableObject {
    @Published var result: String?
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
                }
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
                    .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(ActionButtonStyle())
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 480, height: 300)
        .background {
            // A button takes one shortcut only, so Escape has its own.
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .focusable(false)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .tint(.brandFill)
    }

    private func perform(or failure: String, _ work: () throws -> String?) {
        do { state.result = try work() } catch { state.result = failure }
    }
}
#endif
