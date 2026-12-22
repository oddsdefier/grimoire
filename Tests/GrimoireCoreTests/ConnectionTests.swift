import Foundation
import Testing
@testable import GrimoireCore

private func snapshot(_ byte: String, _ text: String) -> Snapshot {
    Snapshot(version: 1, revision: String(repeating: byte, count: 64),
             skills: [.init(id: "sample", markdown: text)], folder: "~/.agents/skills")
}

private actor FakeSource: LibrarySource {
    var result: Result<Snapshot, SourceError> = .failure(.status(503))

    func set(_ next: Result<Snapshot, SourceError>) { result = next }
    func fetch(previous: Snapshot?) async throws -> Snapshot { try result.get() }
    func listen(_ receive: @Sendable (String) async throws -> Void) async throws {
        try await Task.sleep(for: .seconds(3600))
    }
}

@Test func hostnamesAndSnapshotsAreValidated() throws {
    #expect(try Source(name: "", hostname: "MAC.demo.ts.net").name == "mac")
    for invalid in ["other.com", "http://mac.demo.ts.net", "mac.demo.ts.net:443", "../test", "100.64.0.1"] {
        #expect(throws: SourceError.self) { try Source(name: "", hostname: invalid) }
    }
    let sample = Skill(id: "same", markdown: "")
    let duplicate = Snapshot(version: 1, revision: String(repeating: "a", count: 64),
                             skills: [sample, sample], folder: "~/.agents/skills")
    #expect(throws: SourceError.self) { try duplicate.validate() }
}

@MainActor private func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(condition())
}

@Test @MainActor func failuresPreserveCacheAndRetryRecovers() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = try Source(name: "", hostname: "mac.demo.ts.net")
    let other = try Source(name: "", hostname: "pc.demo.ts.net")
    let transport = FakeSource()
    let sync = LibrarySync(cacheDirectory: directory, initialDelay: .milliseconds(50), connection: { _ in transport })
    defer { sync.choose(nil) }
    await transport.set(.success(snapshot("a", "original")))
    sync.choose(source)
    try await eventually { sync.library?.snapshot.skills.first?.markdown == "original" }
    await transport.set(.failure(.status(403)))
    sync.refresh()
    try await eventually { sync.status.contains("denied") }
    #expect(sync.phase == .failed)
    #expect(sync.library?.snapshot.skills.first?.markdown == "original")
    await transport.set(.failure(.invalidSnapshot))
    sync.refresh()
    try await eventually { sync.status.contains("invalid") }
    #expect(LibraryCache(directory: directory).load(source)?.snapshot.skills.first?.markdown == "original")
    sync.choose(other)
    #expect(sync.library == nil)
    sync.choose(source)
    #expect(sync.library?.snapshot.skills.first?.markdown == "original")
    await transport.set(.success(snapshot("b", "edited")))
    try await eventually { sync.library?.snapshot.skills.first?.markdown == "edited" }
    await transport.set(.failure(.incomplete))
    sync.refresh()
    try await eventually { sync.status.contains("interrupted") }
    #expect(sync.library?.snapshot.skills.first?.markdown == "edited")
    try sync.clearCache(for: source)
    #expect(sync.library == nil)
    #expect(LibraryCache(directory: directory).load(source) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GRIMOIRE_TEST_ENDPOINT"] != nil), .timeLimit(.minutes(1)))
func sourceHelperLoopbackIntegration() async throws {
    let environment = ProcessInfo.processInfo.environment
    let address = try #require(environment["GRIMOIRE_TEST_ENDPOINT"])
    let url = try #require(URL(string: address))
    let folder = try #require(environment["GRIMOIRE_TEST_FOLDER"])
    let source = HTTPSource(baseURL: url)
    let initial = try await source.fetch(previous: nil)
    try #require(initial.skills.first?.markdown == "original")
    let unchanged = try await source.fetch(previous: initial)
    #expect(initial == unchanged)

    let file = URL(fileURLWithPath: folder).appending(path: "sample/SKILL.md")
    try Data("edited".utf8).write(to: file, options: .atomic)
    do {
        try await source.listen { revision in
            if revision != initial.revision {
                let changed = try await source.fetch(previous: initial)
                try #require(changed.skills.first?.markdown == "edited")
                throw EventReceived()
            }
        }
        Issue.record("event stream ended without an update")
    } catch is EventReceived {}
    try FileManager.default.removeItem(at: file)
    do {
        try await source.listen { _ in
            let changed = try await source.fetch(previous: nil)
            if changed.skills.isEmpty { throw EventReceived() }
        }
        Issue.record("event stream ended without the deletion")
    } catch is EventReceived {}
    try FileManager.default.removeItem(atPath: folder)
    do {
        try await source.listen { revision in
            if revision == "unavailable" {
                await #expect(throws: SourceError.self) { try await source.fetch(previous: nil) }
                throw EventReceived()
            }
        }
        Issue.record("event stream ended without the failure")
    } catch is EventReceived {}
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("recovered".utf8).write(to: file, options: .atomic)
    do {
        try await source.listen { revision in
            if revision != "unavailable" {
                let changed = try await source.fetch(previous: initial)
                try #require(changed.skills.first?.markdown == "recovered")
                throw EventReceived()
            }
        }
        Issue.record("event stream ended without recovery")
    } catch is EventReceived {}
}

private struct EventReceived: Error {}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GRIMOIRE_TAILNET_HOST"] != nil), .timeLimit(.minutes(1)))
func realTailnetSource() async throws {
    let host = try #require(ProcessInfo.processInfo.environment["GRIMOIRE_TAILNET_HOST"])
    let source = try Source(name: "", hostname: host)
    let client = HTTPSource(source: source)
    let first = try await client.fetch(previous: nil)
    let next = try await client.fetch(previous: first)
    try next.validate()
    do {
        try await client.listen { revision in
            try #require(revision != "unavailable")
            throw EventReceived()
        }
        Issue.record("The live source closed its stream without sending a revision.")
    } catch is EventReceived {}
}
