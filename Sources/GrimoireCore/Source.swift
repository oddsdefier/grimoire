import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Source: Codable, Identifiable, Equatable, Sendable {
    public let name: String
    public let host: String
    public var id: String { host }

    public init(name: String, hostname: String) throws {
        let host = hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let valid = labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
        guard valid, host.utf8.count <= 253, labels.count == 4, host.hasSuffix(".ts.net") else {
            throw SourceError.hostname
        }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.isEmpty ? String(labels[0]) : name
        self.host = host
    }

    private enum CodingKeys: String, CodingKey { case name, host }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(name: values.decode(String.self, forKey: .name), hostname: values.decode(String.self, forKey: .host))
    }
}

public enum SourceError: LocalizedError, Sendable {
    case hostname, invalidResponse, invalidSnapshot, incomplete, tooLarge, status(Int)

    public var errorDescription: String? {
        switch self {
        case .hostname: "Enter the full Tailscale Serve hostname, such as mac.example.ts.net."
        case .invalidResponse: "Unexpected response from the spell source."
        case .invalidSnapshot: "The source returned an invalid or unsupported spell library."
        case .incomplete: "The connection to the source was interrupted."
        case .tooLarge: "The source response exceeded the size limit."
        case .status(401), .status(403): "Access denied. Check your tailnet policy for this source."
        case .status(503): "The source helper can’t read the spell folder. Check its logs."
        case .status(let code): "The spell source returned HTTP \(code). Check Tailscale Serve and the source helper."
        }
    }
}

public struct Skill: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let markdown: String
}

public struct Snapshot: Codable, Equatable, Sendable {
    public let version: Int
    public let revision: String
    public let skills: [Skill]
    public let folder: String

    static let byteLimit = 16 << 20

    static func validRevision(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func validate() throws {
        guard version == 1, Self.validRevision(revision), skills.count <= 2000,
            !folder.isEmpty, folder.utf8.count <= 4096 else { throw SourceError.invalidSnapshot }
        var ids = Set<String>()
        for skill in skills {
            guard !skill.id.isEmpty, !skill.id.hasPrefix("."), !skill.id.contains("/"),
                skill.markdown.utf8.count <= 512 << 10, ids.insert(skill.id).inserted
            else { throw SourceError.invalidSnapshot }
        }
    }
}

enum Part: Sendable {
    case response(status: Int, etag: String?, contentType: String?)
    case data(Data)
}

struct HTTPStream {
    let parts: AsyncThrowingStream<Part, any Error>
    let cancel: @Sendable () -> Void

    init(request: URLRequest) {
        let (parts, continuation) = AsyncThrowingStream.makeStream(
            of: Part.self, bufferingPolicy: .bufferingOldest(128)
        )
        self.parts = parts
        let delegate = Receiver(continuation)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60 * 60
        config.urlCache = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        cancel = { session.invalidateAndCancel() }
        continuation.onTermination = { _ in session.invalidateAndCancel() }
        task.resume()
    }

    private final class Receiver: NSObject, URLSessionDataDelegate, Sendable {
        let continuation: AsyncThrowingStream<Part, any Error>.Continuation

        init(_ continuation: AsyncThrowingStream<Part, any Error>.Continuation) {
            self.continuation = continuation
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            guard let response = response as? HTTPURLResponse else {
                continuation.finish(throwing: SourceError.invalidResponse)
                completionHandler(.cancel)
                return
            }
            continuation.yield(.response(
                status: response.statusCode, etag: response.value(forHTTPHeaderField: "ETag"), contentType: response.mimeType
            ))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if case .dropped = continuation.yield(.data(data)) {
                continuation.finish(throwing: SourceError.tooLarge)
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            continuation.finish(throwing: error)
            session.finishTasksAndInvalidate()
        }
    }
}

protocol LibrarySource: Sendable {
    func fetch(previous: Snapshot?) async throws -> Snapshot
    func listen(_ receive: @Sendable (String) async throws -> Void) async throws
}

struct HTTPSource: LibrarySource {
    let baseURL: URL

    init(source: Source) { baseURL = URL(string: "https://\(source.host)")! }
    init(baseURL: URL) { self.baseURL = baseURL }

    func fetch(previous: Snapshot?) async throws -> Snapshot {
        var request = URLRequest(url: baseURL.appending(path: "v1/snapshot"))
        if let previous {
            request.setValue("\"\(previous.revision)\"", forHTTPHeaderField: "If-None-Match")
        }
        let stream = HTTPStream(request: request)
        defer { stream.cancel() }
        var bytes = Data()
        var etag: String?
        for try await part in stream.parts {
            switch part {
            case .response(304, let tag, _):
                guard let previous, tag == "\"\(previous.revision)\"" else { throw SourceError.invalidResponse }
                return previous
            case .response(200, let tag, "application/json"):
                etag = tag
            case .response(200, _, _):
                throw SourceError.invalidResponse
            case .response(let code, _, _):
                throw SourceError.status(code)
            case .data(let chunk):
                guard chunk.count <= Snapshot.byteLimit - bytes.count else { throw SourceError.tooLarge }
                bytes.append(chunk)
            }
        }
        try Task.checkCancellation()
        guard let next = try? JSONDecoder().decode(Snapshot.self, from: bytes),
              etag == "\"\(next.revision)\"" else { throw SourceError.invalidSnapshot }
        try next.validate()
        return next
    }

    func listen(_ receive: @Sendable (String) async throws -> Void) async throws {
        var request = URLRequest(url: baseURL.appending(path: "v1/events"))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let stream = HTTPStream(request: request)
        defer { stream.cancel() }
        var line = [UInt8]()
        var event: String?
        for try await part in stream.parts {
            switch part {
            case .response(200, _, "text/event-stream"):
                break
            case .response(200, _, _):
                throw SourceError.invalidResponse
            case .response(let code, _, _):
                throw SourceError.status(code)
            case .data(let bytes):
                for byte in bytes {
                    if byte != 10 {
                        guard line.count < 1024 else { throw SourceError.tooLarge }
                        line.append(byte)
                        continue
                    }
                    if line.last == 13 { line.removeLast() }
                    if line.isEmpty, let value = event {
                        event = nil
                        try await receive(value)
                    } else if let field = String(bytes: line, encoding: .utf8), field.hasPrefix("data: ") {
                        let value = String(field.dropFirst(6))
                        guard value == "unavailable" || Snapshot.validRevision(value) else { throw SourceError.invalidResponse }
                        event = value
                    }
                    line.removeAll(keepingCapacity: true)
                }
            }
        }
        try Task.checkCancellation()
        throw SourceError.incomplete
    }
}
