import Foundation
import Observation

@MainActor @Observable
public final class Preferences {
    private struct Values: Codable {
        var sources: [Source] = []
        var activeID = ""
        var shortcut = Shortcut.standard
        /// Optional, so settings from older versions still load.
        var showsInDock: Bool?
        /// Pinned spell IDs for each library. The Local library has an empty ID.
        var pins: [String: Set<String>]?
    }

    private let file: URL
    private var values = Values()
    public private(set) var warning: String?
    public var sources: [Source] { values.sources }
    public var activeID: String { values.activeID }
    public var activeSource: Source? { values.sources.first { $0.id == values.activeID } }
    public var shortcut: Shortcut { values.shortcut }
    public var showsInDock: Bool { values.showsInDock ?? true }
    /// The pinned spells of the active library.
    public var pins: Set<String> { values.pins?[values.activeID] ?? [] }

    public init(file: URL) {
        self.file = file
        do {
            let data = try Data(contentsOf: file)
            let stored = try JSONDecoder().decode(Values.self, from: data)
            guard Set(stored.sources.map(\.id)).count == stored.sources.count,
                  stored.activeID.isEmpty || stored.sources.contains(where: { $0.id == stored.activeID }) else {
                throw SourceError.invalidResponse
            }
            values = stored
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        } catch {
            warning = "Settings.json is damaged. Repair or delete it, then reopen Grimoire."
        }
    }

    public func save(_ source: Source) throws {
        var next = values
        if let index = next.sources.firstIndex(where: { $0.id == source.id }) {
            next.sources[index] = source
        } else {
            next.sources.append(source)
        }
        next.activeID = source.id
        try commit(next)
    }

    public func select(_ id: String) throws {
        guard id != values.activeID else { return }
        guard id.isEmpty || values.sources.contains(where: { $0.id == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var next = values
        next.activeID = id
        try commit(next)
    }

    public func remove(_ id: String) throws {
        var next = values
        next.sources.removeAll { $0.id == id }
        next.pins?[id] = nil
        if next.activeID == id { next.activeID = "" }
        try commit(next)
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

    /// Pins or unpins a spell of the active library.
    public func setPinned(_ pinned: Bool, _ id: String) throws {
        var pins = pins
        if pinned { pins.insert(id) } else { pins.remove(id) }
        var next = values
        next.pins = next.pins ?? [:]
        next.pins?[next.activeID] = pins.isEmpty ? nil : pins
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
