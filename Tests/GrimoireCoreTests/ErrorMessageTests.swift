import Foundation
import Testing
@testable import GrimoireCore

@Test func systemErrorTextNeverReachesTheScreen() {
    let host = URLError(.cannotFindHost, userInfo: [NSLocalizedDescriptionKey: "raw text"])
    #expect(host.message(or: "Other.") == "Can’t reach the source. Check Tailscale.")
    #expect(URLError(.notConnectedToInternet).message(or: "Other.") == "You’re offline. Check your connection.")
    #expect(CocoaError(.fileWriteNoPermission).message(or: "Couldn’t save.") == "Couldn’t save.")
}

@Test func ownErrorsKeepShortText() {
    let errors: [any Error] = [
        SourceError.hostname, SourceError.invalidResponse, SourceError.invalidSnapshot, SourceError.incomplete,
        SourceError.tooLarge, SourceError.status(403), SourceError.status(503), SourceError.status(502),
        LocalLibraryError.missingName, LocalLibraryError.tooLarge, LocalLibraryError.invalidFile
    ]
    for error in errors {
        let text = error.message(or: "")
        #expect(!text.isEmpty)
        // The footer holds two lines of about 60 characters.
        #expect(text.count <= 60, "\(text)")
    }
}

@Test @MainActor func settingsWarningHidesTheFilePath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    try Data("broken".utf8).write(to: file)
    let warning = try #require(Preferences(file: file).warning)
    #expect(!warning.contains("/"))
}
