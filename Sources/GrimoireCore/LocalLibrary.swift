import Foundation
import Observation

public struct LocalSkill: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var markdown: String
    public var stage: Stage

    public enum Stage: String, Codable, CaseIterable, Identifiable, Sendable {
        case draft = "Draft", ready = "Ready"
        public var id: Self { self }
    }

    public init() {
        id = UUID()
        name = ""
        stage = .draft
        markdown = """
        ---
        name: spell-name
        description: Describe when to use this spell.
        ---

        # Spell instructions

        """
    }
}

enum LocalLibraryError: LocalizedError {
    case missingName, tooLarge, invalidFile

    var errorDescription: String? {
        switch self {
        case .missingName: "Give this spell a name before saving."
        case .tooLarge: "The name or Markdown is too long (limits: 120 characters and 512 KiB)."
        case .invalidFile: "Some local spell files couldn’t be read. They weren’t changed."
        }
    }
}

@MainActor @Observable
public final class LocalLibrary {
    public private(set) var skills: [LocalSkill] = []
    public private(set) var warning: String?
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
        reload()
    }

    public func reload() {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: .skipsHiddenFiles
            )
            var next: [LocalSkill] = []
            var unreadable = false
            for file in files where file.pathExtension == "json" {
                guard let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true,
                      let size = info.fileSize, size <= 6 * (512 << 10) + 8192,
                      let bytes = try? Data(contentsOf: file),
                      let skill = try? JSONDecoder().decode(LocalSkill.self, from: bytes),
                      file.lastPathComponent == filename(skill.id),
                      (try? validate(skill)) != nil else {
                    unreadable = true
                    continue
                }
                next.append(skill)
            }
            skills = next.sorted(by: Self.ordered)
            warning = unreadable ? LocalLibraryError.invalidFile.localizedDescription : nil
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            skills = []
            warning = nil
        } catch {
            warning = error.localizedDescription
        }
    }

    @discardableResult
    public func save(_ skill: LocalSkill) throws -> LocalSkill {
        var next = skill
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(next)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(next).write(to: directory.appending(path: filename(next.id)), options: .atomic)
        skills.removeAll { $0.id == next.id }
        skills.append(next)
        skills.sort(by: Self.ordered)
        return next
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: directory.appending(path: filename(id)))
        skills.removeAll { $0.id == id }
    }

    private func filename(_ id: UUID) -> String { "\(id.uuidString).json" }

    private nonisolated static func ordered(_ a: LocalSkill, _ b: LocalSkill) -> Bool {
        let comparison = a.name.localizedStandardCompare(b.name)
        return comparison == .orderedAscending || (comparison == .orderedSame && a.id.uuidString < b.id.uuidString)
    }

    private func validate(_ skill: LocalSkill) throws {
        guard !skill.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LocalLibraryError.missingName }
        guard skill.name.count <= 120, skill.name.utf8.count <= 1024,
              skill.markdown.utf8.count <= 512 << 10 else { throw LocalLibraryError.tooLarge }
    }
}
