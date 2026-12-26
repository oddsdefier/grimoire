import Foundation
import Observation

/// A note about a skill that does not exist yet.
public struct Idea: Identifiable, Equatable, Sendable {
    /// The file name without its extension.
    public let id: String
    public var text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }

    public var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    /// The first line with text, without Markdown heading marks.
    public var title: String {
        for line in text.split(whereSeparator: \.isNewline) {
            let title = line.drop { $0 == "#" || $0.isWhitespace }
            if !title.isEmpty { return String(title).trimmingCharacters(in: .whitespaces) }
        }
        return "New idea"
    }

    /// The text to paste to an agent.
    public var prompt: String {
        """
        Create a new agent skill from this idea.
        Check the existing skills first. If one overlaps, tell me before you write.

        \(text.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }
}

/// Keeps each idea in its own Markdown file. Each edit is saved at once.
/// A blank idea stays in memory only, so an unused one leaves no file.
@MainActor @Observable
public final class IdeaStore {
    /// Newest first. An edit does not change the order.
    public private(set) var ideas: [Idea] = []
    public var warning: String? {
        if !unsaved.isEmpty && hasStoredFiles && !FileManager.default.fileExists(atPath: directory.path) {
            return "Unsaved. Restore the Ideas folder and reopen the panel."
        }
        if !unsaved.isEmpty { return "Couldn’t save the idea. Check disk space." }
        return !unreadable.isEmpty || folderError ? "Couldn’t read some ideas." : nil
    }

    private let directory: URL
    private let trash: (URL) throws -> URL?
    private let now: () -> Date
    /// Ideas with text that is not on disk yet, because a save failed.
    private var unsaved: Set<Idea.ID> = []
    private var hasStoredFiles = false
    private var folderError = false
    private var unreadable: Set<Idea.ID> = []

    /// The last idea that `delete` removed, and its file in the Trash.
    @ObservationIgnored private var deleted: (idea: Idea, file: URL?)?

    public init(
        directory: URL,
        trash: @escaping (URL) throws -> URL? = { file in
            var trashed: NSURL?
            try FileManager.default.trashItem(at: file, resultingItemURL: &trashed)
            return trashed as URL?
        },
        now: @escaping () -> Date = { Date() }
    ) {
        self.directory = directory
        self.trash = trash
        self.now = now
        reload()
    }

    public func isReadOnly(_ id: Idea.ID) -> Bool { unreadable.contains(id) }

    /// Reads the files again. Text that is not on disk yet stays, and its save runs again.
    public func reload() {
        for idea in ideas where unsaved.contains(idea.id) { save(idea) }
        let kept = ideas.filter { $0.isBlank || unsaved.contains($0.id) }
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            ).filter { $0.pathExtension == "md" }
        } catch {
            // A new library has no folder. Keep saved ideas if the folder disappears.
            folderError = (error as? CocoaError)?.code != .fileReadNoSuchFile
            for idea in ideas where !idea.isBlank && !unsaved.contains(idea.id) {
                unreadable.insert(idea.id)
            }
            return
        }
        hasStoredFiles = !files.isEmpty
        folderError = false
        unreadable.removeAll()
        var found: [Idea] = []
        for file in files {
            let id = file.deletingPathExtension().lastPathComponent
            guard !kept.contains(where: { $0.id == id }) else { continue }
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                found.append(Idea(id: id, text: text))
            } else {
                unreadable.insert(id)
                if let previous = ideas.first(where: { $0.id == id }) { found.append(previous) }
            }
        }
        ideas = (kept + found).sorted { $0.id > $1.id }
    }

    /// Starts an idea, or uses the blank one that is already there.
    public func create(_ text: String = "") -> Idea.ID {
        let id: Idea.ID
        if let blank = ideas.first(where: \.isBlank) {
            id = blank.id
        } else {
            id = freeID()
            ideas.insert(Idea(id: id, text: ""), at: 0)
        }
        update(id, text: text)
        return id
    }

    public func update(_ id: Idea.ID, text: String) {
        guard !isReadOnly(id), let index = ideas.firstIndex(where: { $0.id == id }),
              ideas[index].text != text else { return }
        ideas[index].text = text
        save(ideas[index])
    }

    /// Moves the file to the Trash. `restore` brings the idea back.
    public func delete(_ id: Idea.ID) throws {
        guard let idea = ideas.first(where: { $0.id == id }) else { return }
        deleted = (idea, try remove(id))
    }

    /// Brings back the last deleted idea. It never replaces another idea.
    public func restore() -> Idea.ID? {
        guard let (old, trashed) = deleted else { return nil }
        deleted = nil
        let isUsed = ideas.contains { $0.id == old.id } || FileManager.default.fileExists(atPath: file(old.id).path)
        let idea = Idea(id: isUsed ? freeID() : old.id, text: old.text)
        if let trashed { try? FileManager.default.moveItem(at: trashed, to: file(idea.id)) }
        ideas.append(idea)
        ideas.sort { $0.id > $1.id }
        // The Trash can be empty, or the last save can have failed.
        save(idea)
        return idea.id
    }

    /// Removes blank ideas. An idea that lost its text goes to the Trash with its last saved text.
    public func discardBlanks(except id: Idea.ID? = nil) {
        for idea in ideas where idea.isBlank && idea.id != id { _ = try? remove(idea.id) }
    }

    /// Moves the file to the Trash and returns its new place.
    private func remove(_ id: Idea.ID) throws -> URL? {
        guard !isReadOnly(id) else { throw CocoaError(.fileReadUnknown) }
        let file = file(id)
        let trashed = FileManager.default.fileExists(atPath: file.path) ? try trash(file) : nil
        unsaved.remove(id)
        ideas.removeAll { $0.id == id }
        return trashed
    }

    private func save(_ idea: Idea) {
        guard !idea.isBlank else {
            unsaved.remove(idea.id)
            return
        }
        do {
            // A replacement folder would hide the saved ideas on the next reload.
            if !hasStoredFiles {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            try Data(idea.text.utf8).write(to: file(idea.id), options: .atomic)
            hasStoredFiles = true
            unsaved.remove(idea.id)
        } catch {
            unsaved.insert(idea.id)
        }
    }

    private func file(_ id: Idea.ID) -> URL { directory.appending(path: id + ".md") }

    private func freeID() -> Idea.ID {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "'Idea' yyyy-MM-dd 'at' HH.mm.ss"
        let base = format.string(from: now())
        var id = base
        var count = 2
        while ideas.contains(where: { $0.id == id }) || FileManager.default.fileExists(atPath: file(id).path) {
            id = "\(base) \(count)"
            count += 1
        }
        return id
    }
}
