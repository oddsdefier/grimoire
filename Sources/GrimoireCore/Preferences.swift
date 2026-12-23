import Foundation
import Observation

@MainActor @Observable
public final class Preferences {
    private struct Values: Codable {
        var shortcut = Shortcut.standard
        /// Optional, so settings from older versions still load.
        var showsInDock: Bool?
        /// Older versions kept pins for each library in `pins`.
        var pinned: Set<String>?
    }

    private let file: URL
    private var values = Values()
    public private(set) var warning: String?
    public var shortcut: Shortcut { values.shortcut }
    public var showsInDock: Bool { values.showsInDock ?? true }
    public var pins: Set<String> { values.pinned ?? [] }

    public init(file: URL) {
        self.file = file
        do {
            let data = try Data(contentsOf: file)
            values = try JSONDecoder().decode(Values.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        } catch {
            warning = "Settings.json is damaged. Repair or delete it, then reopen Grimoire."
        }
    }

    public func setShortcut(_ shortcut: Shortcut) throws {
        var next = values
        next.shortcut = shortcut
        try commit(next)
    }

    public func setShowsInDock(_ shows: Bool) throws {
        var next = values
        next.showsInDock = shows
        try commit(next)
    }

    public func setPinned(_ pinned: Bool, _ id: String) throws {
        var pins = pins
        if pinned { pins.insert(id) } else { pins.remove(id) }
        var next = values
        next.pinned = pins
        try commit(next)
    }

    private func commit(_ next: Values) throws {
        if warning != nil { throw CocoaError(.fileReadCorruptFile) }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        values = next
    }
}
