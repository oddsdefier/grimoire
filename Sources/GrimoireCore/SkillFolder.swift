import CoreServices
import Foundation
import Observation

public struct Skill: Identifiable, Equatable, Sendable {
    public let id: String
    public let markdown: String

    public init(id: String, markdown: String) {
        self.id = id
        self.markdown = markdown
    }
}

/// Reads one folder of skills and follows its changes. It never writes to the folder.
/// Each skill is a subfolder, or a link to one, that holds a `SKILL.md`.
@MainActor @Observable
public final class SkillFolder {
    /// Nil until the first good read. A failed read keeps the last good list.
    public private(set) var skills: [Skill]?
    public private(set) var warning: String?

    public let directory: URL
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var changedWhileReading = false
    @ObservationIgnored private var watcher: FolderWatcher?

    public init(directory: URL) {
        self.directory = directory
        refresh()
    }

    public func refresh() {
        guard !isReading else { return changedWhileReading = true }
        isReading = true
        let directory = directory
        let known = Dictionary(uniqueKeysWithValues: (skills ?? []).map { ($0.id, $0) })
        // A new watcher starts here, so it also reports changes made during the read.
        let start = FSEventsGetCurrentEventId()
        Task { [self] in
            let reading = await Task.detached(priority: .userInitiated) { Self.read(directory, known: known) }.value
            if let found = reading.skills, found != skills { skills = found }
            if warning != reading.warning { warning = reading.warning }
            if watcher?.folders != reading.folders {
                watcher = FolderWatcher(folders: reading.folders, since: start) { [weak self] in self?.refresh() }
            }
            isReading = false
            if changedWhileReading {
                changedWhileReading = false
                refresh()
            }
        }
    }

    private struct Reading: Sendable {
        var skills: [Skill]?
        var warning: String?
        /// The folder, and the folders that its links point into.
        var folders: Set<String>
    }

    /// A larger file is not a skill that a person wrote. It would freeze the preview.
    private nonisolated static let sizeLimit = 512 * 1024

    private nonisolated static func read(_ directory: URL, known: [String: Skill]) -> Reading {
        let files = FileManager.default
        let root = directory.resolvingSymlinksInPath()
        var reading = Reading(folders: [root.path])
        guard let entries = try? files.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else {
            reading.warning = "Couldn’t read the skill folder."
            return reading
        }
        var skills: [Skill] = []
        var failed: [String] = []
        for entry in entries {
            let id = entry.lastPathComponent
            let target = entry.resolvingSymlinksInPath()
            let file = target.appending(path: "SKILL.md")
            guard files.fileExists(atPath: file.path) else { continue }
            if !target.path.hasPrefix(root.path + "/") {
                reading.folders.insert(target.deletingLastPathComponent().path)
            }
            if let data = try? Data(contentsOf: file), data.count <= sizeLimit,
               let markdown = String(data: data, encoding: .utf8) {
                skills.append(Skill(id: id, markdown: markdown))
            } else if files.fileExists(atPath: file.path) {
                failed.append(id)
                if let old = known[id] { skills.append(old) }
            }
        }
        reading.skills = skills.sorted { $0.id < $1.id }
        if let first = failed.min() {
            reading.warning = failed.count == 1 ? "Couldn’t read \(first)." : "Couldn’t read \(failed.count) spells."
        }
        return reading
    }
}

/// Reports changes at any depth in a set of folders.
@MainActor
private final class FolderWatcher {
    let folders: Set<String>
    private let changed: () -> Void
    private nonisolated(unsafe) var stream: FSEventStreamRef?

    init(folders: Set<String>, since: FSEventStreamEventId, changed: @escaping () -> Void) {
        self.folders = folders
        self.changed = changed
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        stream = FSEventStreamCreate(nil, { _, info, count, _, flags, _ in
            guard let info else { return }
            // The end of the old events is a report too, but not a change.
            let done = FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone)
            guard (0..<count).contains(where: { flags[$0] & done == 0 }) else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, &context, Array(folders) as CFArray, since, 0.3, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
