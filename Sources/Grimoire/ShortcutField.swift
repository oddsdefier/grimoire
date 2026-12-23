#if os(macOS)
import AppKit
import Carbon
import Combine
import GrimoireCore
import SwiftUI

/// A settings row that records the next key press as the global shortcut.
struct ShortcutField: View {
    let model: AppModel
    @StateObject private var recorder = ShortcutRecorder()

    private var caption: String {
        if let problem = recorder.problem ?? model.shortcutError { return problem }
        if recorder.recording { return "Press the keys. Delete turns it off." }
        return model.shortcut.isOff ? "Opens from the menu bar only." : model.shortcut.warning ?? "Works from any app."
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Open and close")
                // The caption is always there, so the form does not move.
                Text(caption).font(.uiCaption)
                    .foregroundStyle(recorder.problem ?? model.shortcutError == nil ? Color.quietText : .errorText)
            }
            Spacer()
            Button("Turn off shortcut", systemImage: "xmark") {
                recorder.stop()
                _ = model.setShortcut(.off)
            }
            .buttonStyle(ActionButtonStyle(.quietIcon))
            .help("Turn off shortcut")
            // The recorder takes Delete for the same job. Focus must not start on this button.
            .focusable(false)
            // The space stays, so the form does not move.
            .opacity(model.shortcut.isOff ? 0 : 1)
            .disabled(model.shortcut.isOff)
            .accessibilityHidden(model.shortcut.isOff)
            Button { recorder.toggle(model) } label: {
                // The hidden title keeps the button from shrinking while it records.
                ZStack {
                    Text("Press keys…").hidden()
                    Text(!recorder.recording ? model.shortcut.label : recorder.held.isEmpty ? "Press keys…" : recorder.held + "…")
                }
            }
            .buttonStyle(ActionButtonStyle())
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.brandMark, lineWidth: 2)
                    .opacity(recorder.recording ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onHover { recorder.hovered = $0 }
            .help(recorder.recording ? "Cancel (Escape)" : "Change shortcut")
            .accessibilityLabel("Change shortcut")
            .accessibilityValue(recorder.recording ? "Recording" : model.shortcut.label)
        }
        .onChange(of: caption) { _, text in AccessibilityNotification.Announcement(text).post() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { recorder.lostFocus($0.object as? NSWindow) }
        .onDisappear { recorder.stop() }
    }
}

@MainActor
private final class ShortcutRecorder: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var problem: String?
    /// The modifier keys that are down now.
    @Published private(set) var held = ""
    var hovered = false
    private var model: AppModel?
    private var monitor: Any?
    private var window: NSWindow?

    func toggle(_ model: AppModel) {
        if recording { return stop() }
        self.model = model
        model.shortcutError = nil
        // The old shortcut must reach this view, not close the panel.
        model.pauseShortcut()
        recording = true
        window = NSApp.currentEvent?.window ?? NSApp.keyWindow
        // Another app can stay in front of the open panel and get the keys.
        // The plain `activate()` does nothing then, because the app is already active.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
        }
    }

    func stop() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        problem = nil
        held = ""
        window = nil
        model?.resumeShortcut()
    }

    /// Focus moves between other windows while the app comes to the front. Only this window counts.
    func lostFocus(_ lost: NSWindow?) {
        if lost === window { stop() }
    }

    /// Returns true when the recorder uses the event.
    private func takes(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged {
            held = Shortcut.Modifiers(event.modifierFlags).label
            return false
        }
        guard event.type == .keyDown else {
            // A click on the button stops the recorder itself.
            if !hovered { stop() }
            return false
        }
        guard !event.isARepeat, let model else { return true }
        var next = Shortcut(event)
        if next.modifiers.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape:
                stop()
                return true
            case kVK_Delete, kVK_ForwardDelete: next = .off
            default: break
            }
        }
        problem = next.problem ?? (next.isUsedByMacOS ? "macOS uses \(next.label). Choose another." : nil)
        if problem == nil, model.setShortcut(next) { stop() }
        return true
    }
}

extension Shortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        let pairs: [(NSEvent.ModifierFlags, Self)] = [
            (.control, .control), (.option, .option), (.shift, .shift), (.command, .command)
        ]
        self = pairs.reduce(into: []) { if flags.contains($1.0) { $0.insert($1.1) } }
    }
}

extension Shortcut {
    init(_ event: NSEvent) {
        let typed = (event.characters(byApplyingModifiers: []) ?? "").uppercased()
        self.init(code: event.keyCode, modifiers: Modifiers(event.modifierFlags),
                  key: Self.names[Int(event.keyCode)] ?? (typed.isEmpty ? "Key \(event.keyCode)" : typed))
    }

    var carbonModifiers: UInt32 {
        let pairs: [(Modifiers, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return UInt32(pairs.reduce(0) { modifiers.contains($1.0) ? $0 | $1.1 : $0 })
    }

    /// Carbon accepts a shortcut that macOS already uses, but the key press then never arrives.
    var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard !isOff, CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        // macOS lists arrows and function keys (codes from 96) with the fn flag.
        let modifiers = Int(carbonModifiers) | (code >= 96 ? Int(kEventKeyModifierFnMask) : 0)
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(code)
                && $0[kHISymbolicHotKeyModifiers] as? Int == modifiers
        }
    }

    /// Keys that type no visible character.
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Help: "Help",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
        kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]
}
#endif
