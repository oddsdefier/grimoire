import Foundation
import Observation

public enum Shortcut: String, Codable, CaseIterable, Identifiable, Sendable {
    case g = "⌥⌘G", k = "⌥⌘K", j = "⌥⌘J", off = "Off"
    public var id: Self { self }
}

@MainActor @Observable
public final class Preferences {
    private struct Values: Codable {
        var sources: [Source] = []
        var activeID = ""
        var shortcut: Shortcut = .g
        /// Optional, so settings from older versions still load.
        var showsInDock: Bool?
    }

    private let file: URL
    private var values = Values()
    public private(set) var warning: String?
    public var sources: [Source] { values.sources }
    public var activeID: String { values.activeID }
    public var activeSource: Source? { values.sources.first { $0.id == values.activeID } }
    public var shortcut: Shortcut { values.shortcut }
    public var showsInDock: Bool { values.showsInDock ?? true }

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
            warning = "Couldn’t read settings. The original file was kept: \(file.path)"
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

    private func commit(_ next: Values) throws {
        if warning != nil { throw CocoaError(.fileReadCorruptFile) }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        values = next
    }
}
