import Foundation
import Observation

public struct CachedLibrary: Codable, Sendable {
    public var snapshot: Snapshot
    public var syncedAt: Date
}

public struct ConnectionReport: Sendable {
    public let skillCount: Int
    public let folder: String
}

struct LibraryCache {
    let directory: URL

    private func path(for source: Source) -> URL {
        directory.appending(path: "\(source.id).json")
    }

    func load(_ source: Source) -> CachedLibrary? {
        let url = path(for: source)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= Snapshot.byteLimit * 2,
              let data = try? Data(contentsOf: url),
              let cached = try? JSONDecoder().decode(CachedLibrary.self, from: data),
              (try? cached.snapshot.validate()) != nil else { return nil }
        return cached
    }

    func store(_ value: CachedLibrary, for source: Source) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: path(for: source), options: .atomic)
    }

    func clear(_ source: Source) throws {
        do {
            try FileManager.default.removeItem(at: path(for: source))
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}

@MainActor @Observable
public final class LibrarySync {
    public enum Phase: Sendable { case idle, connecting, synced, failed }

    public private(set) var phase = Phase.idle
    public private(set) var source: Source?
    public private(set) var library: CachedLibrary?
    public private(set) var status = "Choose a source"
    public private(set) var cacheWarning: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    private let cache: LibraryCache
    private let connection: @Sendable (Source) -> any LibrarySource
    private let initialDelay: Duration

    public convenience init(cacheDirectory: URL) {
        self.init(cacheDirectory: cacheDirectory, connection: { HTTPSource(source: $0) })
    }

    init(cacheDirectory: URL, initialDelay: Duration = .seconds(1),
         connection: @escaping @Sendable (Source) -> any LibrarySource) {
        self.cache = LibraryCache(directory: cacheDirectory)
        self.connection = connection
        self.initialDelay = initialDelay
    }

    public func choose(_ next: Source?) {
        task?.cancel()
        task = nil
        source = next
        library = next.flatMap(cache.load)
        cacheWarning = nil
        phase = .idle
        status = "Choose a source"
        refresh()
    }

    public func refresh() {
        guard let source else { return }
        task?.cancel()
        phase = .connecting
        status = "Connecting…"
        let transport = connection(source)
        let minimum = initialDelay
        task = Task { [weak self] in
            var delay = minimum
            while !Task.isCancelled {
                let started = ContinuousClock.now
                do {
                    do {
                        guard let self else { return }
                        let snapshot = try await transport.fetch(previous: self.library?.snapshot)
                        try self.accept(snapshot, for: source)
                    }
                    try await transport.listen { [weak self] revision in
                        guard let self else { throw CancellationError() }
                        try await self.reconcile(revision, for: source, transport: transport)
                    }
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.phase = .failed
                    self.status = error.message(or: "Couldn’t sync. Check the source helper.")
                    if started.duration(to: .now) > .seconds(30) {
                        delay = minimum
                    }
                }
                do { try await Task.sleep(for: delay) } catch { return }
                delay = min(delay * 2, .seconds(30))
            }
        }
    }

    public func clearCache(for source: Source) throws {
        try cache.clear(source)
        if self.source?.id == source.id {
            task?.cancel()
            library = nil
            cacheWarning = nil
            refresh()
        }
    }

    public static func test(_ source: Source) async throws -> ConnectionReport {
        let snapshot = try await HTTPSource(source: source).fetch(previous: nil)
        return ConnectionReport(skillCount: snapshot.skills.count, folder: snapshot.folder)
    }

    private func reconcile(_ revision: String, for source: Source, transport: any LibrarySource) async throws {
        try Task.checkCancellation()
        if let library, revision == library.snapshot.revision, Date().timeIntervalSince(library.syncedAt) < 60 { return }
        let snapshot = try await transport.fetch(previous: library?.snapshot)
        try accept(snapshot, for: source)
    }

    private func accept(_ snapshot: Snapshot, for source: Source) throws {
        try Task.checkCancellation()
        try snapshot.validate()
        let next = CachedLibrary(snapshot: snapshot, syncedAt: Date())
        library = next
        phase = .synced
        status = "Up to date"
        do {
            try cache.store(next, for: source)
            cacheWarning = nil
        } catch {
            cacheWarning = "Offline copy not saved. Check disk space."
        }
    }

    deinit { task?.cancel() }
}
