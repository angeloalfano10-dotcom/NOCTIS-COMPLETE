import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum RelayError: Error, Equatable, Sendable {
    /// The phone couldn't reach the relay at all.
    case unreachable
    /// The relay asked for fewer requests.
    case rateLimited
    /// The relay answered with an error status.
    case status(Int)
    /// The relay answered, but not in a way this app understands.
    case badReply
}

/// The relay the app and the bridge meet on (the NOCTIS bridge on Cloudflare, which speaks the ntfy API).
/// Behind a protocol so the rest of the app, and its tests, don't need the network.
public protocol RelayTransport: Sendable {
    /// Publishes `body` on `topic` and returns the relay's own time for it, in seconds. The relay's clock is the only
    /// one used for "since", so a phone with the wrong time still works.
    func post(topic: String, body: String) async throws -> Int

    /// Reads `topic` from relay time `since` until `match` returns a value, or `timeout` seconds pass (nil).
    /// `match` gets the JSON inside each message. Throws `CancellationError` when the task is cancelled.
    func wait<T: Sendable>(topic: String, since: Int, timeout: TimeInterval, match: @escaping @Sendable (JSON) -> T?) async throws -> T?
}

/// The ntfy API over HTTPS, served by the NOCTIS bridge on Cloudflare. One stream per wait (never polling every
/// second); a dropped stream is reopened until the deadline; every message is posted as plain text.
public final class NtfyRelay: RelayTransport, @unchecked Sendable {
    public let baseURL: URL
    private let configuration: URLSessionConfiguration
    private let postSession: URLSession
    private let retryDelay: @Sendable (Int) -> Duration

    /// `retryDelay` is how long to wait before opening a dropped stream again, given how many times in a row it dropped.
    public init(baseURL: URL = URL(string: "https://noctis-bridge.noctis-bridge.workers.dev/")!, configuration: URLSessionConfiguration = .ephemeral,
                retryDelay: @escaping @Sendable (Int) -> Duration = { .seconds(min(1 + $0, 4)) }) {
        self.baseURL = baseURL
        self.retryDelay = retryDelay
        configuration.timeoutIntervalForRequest = 75       // ntfy sends a keepalive every 45 seconds
        configuration.timeoutIntervalForResource = 3600
        self.configuration = configuration
        self.postSession = URLSession(configuration: configuration)
    }

    private func url(_ topic: String, _ suffix: String = "") -> URL {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let safe = topic.addingPercentEncoding(withAllowedCharacters: allowed) ?? topic
        var base = baseURL.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        return URL(string: base + safe + suffix)!
    }

    public func post(topic: String, body: String) async throws -> Int {
        var request = URLRequest(url: url(topic))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("no", forHTTPHeaderField: "X-Firebase")
        request.setValue("yes", forHTTPHeaderField: "X-Cache")
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await postSession.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RelayError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw RelayError.badReply }
        if http.statusCode == 429 { throw RelayError.rateLimited }
        guard (200..<300).contains(http.statusCode) else { throw RelayError.status(http.statusCode) }
        guard let time = JSON.parse(data)?["time"].int else { throw RelayError.badReply }
        return time
    }

    public func wait<T: Sendable>(topic: String, since: Int, timeout: TimeInterval, match: @escaping @Sendable (JSON) -> T?) async throws -> T? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(Int(max(0, timeout) * 1000)))
        return try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await self.listen(topic: topic, since: since, match: match) }
            group.addTask {
                try await Task.sleep(until: deadline, clock: clock)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    private func listen<T: Sendable>(topic: String, since: Int, match: @Sendable (JSON) -> T?) async throws -> T? {
        var from = since - 1
        var seen = Set<String>()
        var failures = 0
        while true {
            try Task.checkCancellation()
            do {
                for try await line in lines(for: url(topic, "/json?since=\(from)")) {
                    guard let j = JSON.parse(line), j["event"].string == "message" else { continue }
                    if let id = j["id"].string, !seen.insert(id).inserted { continue }
                    if let t = j["time"].int { from = max(from, t - 1) }
                    guard let inner = JSON.parse(j["message"].stringValue), let hit = match(inner) else { continue }
                    return hit
                }
                failures = 0                                  // the relay closed the stream: open it again
            } catch is CancellationError {
                throw CancellationError()
            } catch RelayError.rateLimited {
                throw RelayError.rateLimited
            } catch {
                failures += 1
                if failures >= 4 { throw (error as? RelayError) ?? RelayError.unreachable }
            }
            try await Task.sleep(for: retryDelay(failures))
        }
    }

    /// The lines of one streaming response. Ends when the relay closes the stream; throws when it can't be opened.
    private func lines(for url: URL) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let reader = LineReader(continuation)
            let session = URLSession(configuration: configuration, delegate: reader, delegateQueue: nil)
            var request = URLRequest(url: url)
            request.setValue("no", forHTTPHeaderField: "X-Firebase")
            let task = session.dataTask(with: request)
            continuation.onTermination = { @Sendable _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }
}

/// Cuts a streaming HTTP body into lines. A line can arrive in pieces, and one piece can hold several lines.
final class LineReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let lock = NSLock()
    private var pending = Data()
    private var failed = false

    init(_ continuation: AsyncThrowingStream<String, Error>.Continuation) {
        self.continuation = continuation
    }

    private func statusProblem(_ task: URLSessionTask) -> RelayError? {
        guard let http = task.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return nil }
        return http.statusCode == 429 ? .rateLimited : .status(http.statusCode)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        defer { lock.unlock() }
        if failed { return }
        if let problem = statusProblem(dataTask) {            // an error body, not messages
            failed = true
            continuation.finish(throwing: problem)
            dataTask.cancel()
            return
        }
        pending.append(data)
        while let newline = pending.firstIndex(of: 0x0A) {
            var line = pending[pending.startIndex..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            if !line.isEmpty { continuation.yield(String(decoding: line, as: UTF8.self)) }
            pending = Data(pending[pending.index(after: newline)...])
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        if failed { return }
        failed = true
        if let problem = statusProblem(task) {
            continuation.finish(throwing: problem)
        } else if let error {
            if (error as? URLError)?.code == .cancelled { continuation.finish() }
            else { continuation.finish(throwing: RelayError.unreachable) }
        } else {
            if !pending.isEmpty { continuation.yield(String(decoding: pending, as: UTF8.self)) }
            continuation.finish()
        }
    }
}
