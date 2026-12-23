#if os(macOS)
import AppKit

/// Facts about the mouse click that runs an action now. All are false for a key or VoiceOver.
@MainActor
enum Click {
    /// True for the second click of a double-click.
    static var isDouble: Bool { count == 2 }
    /// True for each fast click after the first at one place.
    static var isRepeat: Bool { count > 1 }

    /// True if something closed at `time` because this click pressed the mouse.
    /// A small popover closes on the press, so the release must not open it again.
    static func closed(at time: TimeInterval?) -> Bool {
        guard count > 0, let time else { return false }
        let press = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return time >= ProcessInfo.processInfo.systemUptime - press - 0.02
    }

    private static var count: Int {
        // AppKit raises an exception for the click count of a key event.
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp else { return 0 }
        return event.clickCount
    }
}
#endif
