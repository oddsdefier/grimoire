#if os(macOS)
import AppKit
import Carbon
import GrimoireCore
import Observation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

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
    @ObservationIgnored var closeAfterCopy: (() -> Void)?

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
            settingsError = preferences.warning ?? error.message(or: "Couldn’t switch library. Check disk space.")
        }
    }

    /// Returns false if the pin is not saved. The footer then shows the error.
    func setPinned(_ pinned: Bool, _ id: String) -> Bool {
        do {
            try preferences.setPinned(pinned, id)
            settingsError = nil
            return true
        } catch {
            settingsError = preferences.warning ?? error.message(or: "Couldn’t save the pin. Check disk space.")
            return false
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

    func pauseShortcut() { _ = configureShortcut?(.off) }

    func resumeShortcut() {
        if configureShortcut?(shortcut) != true { shortcutError = "Shortcut isn’t available. Choose another." }
    }

    /// Returns false if the shortcut is not in use. `shortcutError` then says why.
    func setShortcut(_ next: Shortcut) -> Bool {
        guard configureShortcut?(next) == true else {
            shortcutError = "Shortcut isn’t available. Choose another."
            return false
        }
        do {
            try preferences.setShortcut(next)
            shortcutError = nil
            return true
        } catch {
            pauseShortcut()
            shortcutError = preferences.warning ?? error.message(or: "Couldn’t save the shortcut. Check disk space.")
            return false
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

extension NSPopover {
    /// Hides the arrow on every popover, including the ones that SwiftUI makes.
    /// AppKit has no public option for this. The check keeps the app safe if this one goes away.
    @MainActor static func hideArrows() {
        NotificationCenter.default.addObserver(forName: willShowNotification, object: nil, queue: nil) { note in
            guard let popover = note.object as? NSPopover,
                  popover.responds(to: NSSelectorFromString("setShouldHideAnchor:")) else { return }
            popover.setValue(true, forKey: "shouldHideAnchor")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let model = AppModel()
    private var hotKey: EventHotKeyRef?
    private var registered = Shortcut.off
    private var escapeKey: EventHotKeyRef?
    private var keyMonitor: Any?
    private var handler: EventHandlerRef?
    /// The app that gets the keyboard back when the panel closes.
    private var lastApp: NSRunningApplication?
    private var iconReset: Task<Void, Never>?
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
        popover.delegate = self
        NSPopover.hideArrows()
        popover.contentViewController = NSHostingController(rootView: LibraryView(model: model))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(woke(_:)), name: NSWorkspace.didWakeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        appActivated()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return false }
                if self.closes(on: event) { return true }
                if self.typesInPanel(event) { self.focusSearchField() }
                return false
            } ? nil : event
        }
        model.closeAfterCopy = { [weak self] in
            self?.closePanel()
            self?.showCopied()
        }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = Int(id.id)
            let owner = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            // macOS can refuse to activate the app if this waits for a later turn.
            MainActor.assumeIsolated { key == kVK_Escape ? owner.sendEscape() : owner.togglePopover() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        model.configureShortcut = { [weak self] in self?.register($0) == true }
        if result != noErr || !register(model.shortcut) {
            model.shortcutError = "Shortcut isn’t available. Choose another."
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
        if let escapeKey { UnregisterEventHotKey(escapeKey) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let handler { RemoveEventHandler(handler) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func register(_ shortcut: Shortcut) -> Bool {
        // macOS refuses the same shortcut twice.
        guard shortcut != registered else { return true }
        var next: EventHotKeyRef?
        if !shortcut.isOff {
            guard handler != nil else { return false }
            let code = RegisterEventHotKey(
                UInt32(shortcut.code), shortcut.carbonModifiers, EventHotKeyID(signature: signature, id: 1),
                GetApplicationEventTarget(), 0, &next
            )
            guard code == noErr else { return false }
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = next
        registered = shortcut
        return true
    }

    @objc private func appActivated() {
        if let app = NSWorkspace.shared.frontmostApplication, app != .current { lastApp = app }
        updateEscapeKey()
    }

    /// macOS can keep another app in front of the open panel. That app then gets the keys.
    /// The panel borrows Escape for that time only, so Escape always closes it.
    private func updateEscapeKey() {
        let borrows = popover.isShown && NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid()
        if borrows, escapeKey == nil {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: signature, id: UInt32(kVK_Escape)),
                                GetApplicationEventTarget(), 0, &escapeKey)
        } else if !borrows, let key = escapeKey {
            UnregisterEventHotKey(key)
            escapeKey = nil
        }
    }

    func popoverDidShow(_ notification: Notification) { updateEscapeKey() }
    func popoverDidClose(_ notification: Notification) { updateEscapeKey() }

    /// Sends Escape to the key window. A sheet or a small popover then closes before the panel.
    private func sendEscape() {
        guard let window = NSApp.keyWindow ?? popover.contentViewController?.view.window,
              let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: UInt16(kVK_Escape)
              ) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Closes the panel on Escape, whatever view has focus. Sheets, small popovers, and text input keep their own Escape.
    private func closes(on event: NSEvent) -> Bool {
        guard event.keyCode == UInt16(kVK_Escape), popover.isShown,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
              let window = popover.contentViewController?.view.window,
              event.window === window, window.attachedSheet == nil,
              window.childWindows?.contains(where: \.isVisible) != true,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        closePanel()
        return true
    }

    /// Closes the panel and gives the keyboard back, so a paste goes to the right place.
    /// A click outside does not come here, because that click already picks the next app.
    private func closePanel() {
        popover.close()
        if NSWorkspace.shared.frontmostApplication == .current { lastApp?.activate() }
    }

    /// True for text that no field takes. Space scrolls the preview, so it stays there.
    private func typesInPanel(_ event: NSEvent) -> Bool {
        guard popover.isShown, let window = popover.contentViewController?.view.window,
              event.window === window, window.attachedSheet == nil,
              event.modifierFlags.isDisjoint(with: [.command, .control, .function]),
              (window.firstResponder as? NSTextView)?.isEditable != true else { return false }
        if event.keyCode == UInt16(kVK_Delete) { return true }
        guard let typed = event.characters?.unicodeScalars, !typed.isEmpty else { return false }
        return typed.allSatisfy { !$0.properties.isWhitespace && $0.properties.generalCategory != .control }
    }

    /// The caret goes to the end now, so the key that is on its way adds to the search.
    private func focusSearchField() {
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(field).first
        }
        guard let root = popover.contentViewController?.view, let search = field(in: root),
              root.window?.makeFirstResponder(search) == true, let editor = search.currentEditor() else { return }
        editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
    }

    /// Shows a check in the menu bar for a moment.
    private func showCopied() {
        iconReset?.cancel()
        let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        check?.isTemplate = true
        item.button?.image = check
        iconReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { self?.item.button?.image = grimoireMenuIcon() }
        }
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
        window.addItem(command("Close", #selector(closeWindow), "w"))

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
            closePanel()
        } else {
            showPopover()
        }
    }

    @objc private func closeWindow() {
        if let key = NSApp.keyWindow, key !== popover.contentViewController?.view.window {
            key.performClose(nil)
        } else if popover.isShown {
            closePanel()
        }
    }

    @objc private func showPopover() {
        guard !popover.isShown, let button = item?.button, let view = popover.contentViewController?.view else { return }
        // The plain form can leave another app in front. The keys then go to that app.
        NSApp.activate(ignoringOtherApps: true)
        // AppKit keeps the previous opening size after SwiftUI resizes the reader.
        popover.contentSize = view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        view.window?.makeKey()
        // AppKit hides an open sheet with the panel, but does not show it again.
        if let sheet = view.window?.attachedSheet, !sheet.isVisible { sheet.makeKeyAndOrderFront(nil) }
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
