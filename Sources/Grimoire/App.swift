#if os(macOS)
import AppKit
import Carbon
import GrimoireCore
import Observation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension Shortcut {
    var key: UInt32? {
        switch self {
        case .g: UInt32(kVK_ANSI_G)
        case .k: UInt32(kVK_ANSI_K)
        case .j: UInt32(kVK_ANSI_J)
        case .off: nil
        }
    }
}

@MainActor @Observable
final class AppModel {
    let sync: LibrarySync
    let local: LocalLibrary
    let preferences: Preferences
    var sources: [Source] { preferences.sources }
    var active: String { preferences.activeID }
    var shortcut: Shortcut { preferences.shortcut }
    var shortcutError: String?
    var settingsError: String?
    var launchAtLogin: Bool
    var focusRequest = 0
    var settingsRequest = 0
    @ObservationIgnored var configureShortcut: ((Shortcut) -> Bool)?

    init() {
        let directory = URL.applicationSupportDirectory.appending(path: "Grimoire", directoryHint: .isDirectory)
        sync = LibrarySync(cacheDirectory: directory.appending(path: "RemoteSnapshots"))
        local = LocalLibrary(directory: directory.appending(path: "LocalSkills"))
        preferences = Preferences(file: directory.appending(path: "Settings.json"))
        launchAtLogin = SMAppService.mainApp.status == .enabled
        sync.choose(preferences.activeSource)
    }

    func select(_ id: String) {
        guard active != id else { return }
        do {
            try preferences.select(id)
            sync.choose(preferences.activeSource)
            settingsError = nil
        } catch {
            settingsError = error.localizedDescription
        }
    }

    func save(_ source: Source) throws {
        try preferences.save(source)
        sync.choose(preferences.activeSource)
    }

    func remove(_ source: Source) throws {
        let wasActive = active == source.id
        try preferences.remove(source.id)
        if wasActive { sync.choose(nil) }
        try sync.clearCache(for: source)
    }

    func setShortcut(_ next: Shortcut) {
        guard next != shortcut else { return }
        guard configureShortcut?(next) == true else {
            shortcutError = "That shortcut couldn’t be registered. Try another."
            return
        }
        do {
            try preferences.setShortcut(next)
            shortcutError = nil
        } catch {
            _ = configureShortcut?(shortcut)
            shortcutError = "Couldn’t save shortcut: \(error.localizedDescription)"
        }
    }

    func setShowsInDock(_ shows: Bool) throws {
        try preferences.setShowsInDock(shows)
        applyDockPolicy()
        // A policy change can take focus from the app.
        NSApp.activate()
    }

    func applyDockPolicy() {
        NSApp.setActivationPolicy(preferences.showsInDock ? .regular : .accessory)
    }

    func setLogin(_ enabled: Bool) throws {
        defer { launchAtLogin = SMAppService.mainApp.status == .enabled }
        if enabled {
            try SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let model = AppModel()
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x4752494d

    func applicationWillFinishLaunching(_ notification: Notification) {
        model.applyDockPolicy()
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = grimoireMenuIcon()
            button.toolTip = "Grimoire"
            button.target = self
            button.action = #selector(clickItem)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        // People open this often from the keyboard, so it appears at once.
        popover.animates = false
        popover.contentViewController = NSHostingController(rootView: LibraryView(model: model))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(woke(_:)), name: NSWorkspace.didWakeNotification, object: nil
        )
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in owner.togglePopover() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        model.configureShortcut = { [weak self] in self?.register($0) == true }
        if result != noErr || !register(model.shortcut) {
            model.shortcutError = "The global shortcut isn’t available. Try another in Settings."
        }
        if !model.launchAtLogin {
            DispatchQueue.main.async { [weak self] in self?.showPopover() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func register(_ shortcut: Shortcut) -> Bool {
        var next: EventHotKeyRef?
        if let key = shortcut.key {
            guard handler != nil else { return false }
            let code = RegisterEventHotKey(
                key, UInt32(optionKey | cmdKey), EventHotKeyID(signature: signature, id: key),
                GetApplicationEventTarget(), 0, &next
            )
            guard code == noErr else { return false }
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = next
        return true
    }

    @objc private func woke(_ notification: Notification) { model.sync.refresh() }

    @objc private func clickItem() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true, let button = item.button else {
            return togglePopover()
        }
        popover.performClose(nil)
        let menu = NSMenu()
        menu.addItem(command("About Grimoire", #selector(showAbout)))
        menu.addItem(command("Settings…", #selector(showSettings), ","))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Grimoire", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }

    private func command(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// The Edit menu also makes paste, undo, and select all work in text fields.
    private func makeMainMenu() -> NSMenu {
        let app = NSMenu(title: "Grimoire")
        app.addItem(command("About Grimoire", #selector(showAbout)))
        app.addItem(.separator())
        app.addItem(command("Settings…", #selector(showSettings), ","))
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Grimoire", action: #selector(NSApplication.hide), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Grimoire", action: #selector(NSApplication.terminate), keyEquivalent: "q")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")

        let window = NSMenu(title: "Window")
        window.addItem(command("Show Library", #selector(showPopover), "0"))
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")

        let main = NSMenu()
        for menu in [app, edit, window] {
            main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        }
        return main
    }

    @objc private func showAbout() {
        NSApp.activate()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(
            string: "Your agent skills, one keystroke away.\nMade by Jeffry James Paner.\nOpen source under the MIT License.",
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        )])
    }

    @objc private func showSettings() {
        showPopover()
        model.settingsRequest += 1
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    @objc private func showPopover() {
        guard !popover.isShown, let button = item?.button, let view = popover.contentViewController?.view else { return }
        NSApp.activate()
        // AppKit keeps the previous opening size after SwiftUI resizes the reader.
        popover.contentSize = view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        view.window?.makeKey()
        model.focusRequest += 1
    }
}

@main
struct GrimoireApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#else
@main
enum GrimoireApp {
    static func main() { print("Grimoire’s menu bar app requires macOS 14 or later.") }
}
#endif
