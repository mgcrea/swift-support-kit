import Foundation
import Testing

@testable import SupportKitModels

/// `URLSessionFetcher` against a `URLProtocol` stub, so the real delegate plumbing runs
/// without the network. The URL's path picks the stub's behaviour.
@Suite("URLSession fetcher")
struct URLSessionFetcherTests {
  private let fetcher: URLSessionFetcher = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return URLSessionFetcher(configuration: configuration)
  }()

  @Test func downloadsEveryChunkAndReportsProgress() async throws {
    let received = Received()
    let url = try await fetcher.fetch(StubProtocol.url(.chunks)) { received.append($0) }
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(try Data(contentsOf: url) == StubProtocol.body)
    #expect(!received.all.isEmpty)
    #expect(received.all.max() == Int64(StubProtocol.body.count))
  }

  @Test func notFoundThrowsTheStatus() async {
    await #expect(throws: HTTPStatusError(status: 404)) {
      _ = try await fetcher.fetch(StubProtocol.url(.notFound)) { _ in }
    }
  }

  /// The race below, made deterministic: the task's completion reaches the delegate before
  /// the awaiting side attaches its continuation. The result must wait for it, not be lost.
  @Test func aCompletionBeforeTheContinuationIsAttachedIsKept() async throws {
    let delegate = DownloadDelegate(progress: { _ in })
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let download = session.downloadTask(with: StubProtocol.url(.hang))
    delegate.urlSession(session, task: download, didCompleteWithError: URLError(.cancelled))

    let outcome = Outcome()
    Task {
      do {
        _ = try await withCheckedThrowingContinuation { delegate.attach($0) }
        outcome.set("returned")
      } catch let error as URLError where error.code == .cancelled {
        outcome.set("cancelled")
      } catch {
        outcome.set("threw \(error)")
      }
    }
    let deadline = ContinuousClock.now + .seconds(2)
    while outcome.value == nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(1))
    }
    #expect(outcome.value == "cancelled")
  }

  /// A cancellation that lands before, during or after the download task starts must still
  /// end the fetch: the task's completion can reach the delegate before the awaiting side has
  /// handed over its continuation, and that result must not be dropped.
  @Test(arguments: [false, true])
  func cancellingAlwaysEndsTheFetch(afterADelay: Bool) async throws {
    for attempt in 0..<200 {
      let outcome = Outcome()
      let fetcher = self.fetcher
      let task = Task {
        do {
          let url = try await fetcher.fetch(StubProtocol.url(.hang)) { _ in }
          try? FileManager.default.removeItem(at: url)
          outcome.set("returned")
        } catch let error as URLError where error.code == .cancelled {
          outcome.set("cancelled")
        } catch is CancellationError {
          outcome.set("cancelled")
        } catch {
          outcome.set("threw \(error)")
        }
      }
      if afterADelay { try await Task.sleep(for: .microseconds(Int.random(in: 0...3_000))) }
      task.cancel()
      // Polled, not awaited: a fetch that never returns would otherwise hang the suite.
      let deadline = ContinuousClock.now + .seconds(5)
      while outcome.value == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(1))
      }
      guard let value = outcome.value else {
        Issue.record("attempt \(attempt): the fetch never returned after cancellation")
        return
      }
      #expect(value == "cancelled", "attempt \(attempt)")
    }
  }
}

/// The resuming fetch: what it asks for and what it does with each kind of answer.
@Suite("URLSession fetcher, resuming")
struct URLSessionResumingFetcherTests {
  private let fetcher: URLSessionFetcher = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return URLSessionFetcher(configuration: configuration)
  }()
  let temp = TempDir()
  let token = UUID().uuidString
  var partial: URL { temp.url.appending(path: "partial") }

  private func seed(_ data: Data) throws { try data.write(to: partial) }

  @Test func withNoPartialFileItAsksForTheWholeBody() async throws {
    try await fetcher.fetch(StubProtocol.url(.ranged, token: token), resuming: partial) { _ in }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
    #expect(StubProtocol.ranges.of(token) == ["none"])
  }

  @Test func itAsksOnlyForTheBytesPastThePartialFile() async throws {
    try seed(StubProtocol.body.prefix(10_000))
    let received = Received()
    try await fetcher.fetch(StubProtocol.url(.ranged, token: token), resuming: partial) {
      received.append($0)
    }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
    #expect(StubProtocol.ranges.of(token) == ["bytes=10000-"])
    // Counted from the kept bytes, never from zero.
    #expect(received.all.min().map { $0 > 10_000 } == true)
    #expect(received.all.max() == Int64(StubProtocol.body.count))
  }

  /// A `200` to a `Range` request is the whole body: it replaces the partial file.
  @Test func aServerThatIgnoresTheRangeReplacesTheFile() async throws {
    try seed(Data(repeating: 0xEE, count: 10_000))
    try await fetcher.fetch(StubProtocol.url(.ignoresRange, token: token), resuming: partial) {
      _ in
    }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
  }

  /// A `206` that does not start at the file's end is never appended: the fetcher empties
  /// the file and asks for the whole body.
  @Test func aRangeThatDoesNotLineUpStartsOver() async throws {
    try seed(StubProtocol.body.prefix(10_000))
    try await fetcher.fetch(StubProtocol.url(.misranged, token: token), resuming: partial) {
      _ in
    }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
    #expect(StubProtocol.ranges.of(token) == ["bytes=10000-", "none"])
  }

  /// A lost connection keeps what arrived, and the next fetch picks up from there.
  @Test func aCutOffKeepsWhatArrivedForTheNextFetch() async throws {
    await #expect(throws: URLError.self) {
      try await fetcher.fetch(StubProtocol.url(.cutOff, token: token), resuming: partial) { _ in
      }
    }
    let half = StubProtocol.body.count / 2
    #expect(try Data(contentsOf: partial) == StubProtocol.body.prefix(half))
    try await fetcher.fetch(StubProtocol.url(.ranged, token: token), resuming: partial) { _ in }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
    #expect(StubProtocol.ranges.of(token) == ["none", "bytes=\(half)-"])
  }

  /// Hugging Face redirects `resolve` URLs to its CDN: the range must reach it.
  @Test func theRangeSurvivesARedirect() async throws {
    try seed(StubProtocol.body.prefix(10_000))
    try await fetcher.fetch(StubProtocol.url(.redirect, token: token), resuming: partial) { _ in }
    #expect(try Data(contentsOf: partial) == StubProtocol.body)
    #expect(StubProtocol.ranges.of(token) == ["bytes=10000-", "bytes=10000-"])
  }

  @Test func aMissingFileStillThrowsItsStatus() async throws {
    await #expect(throws: HTTPStatusError(status: 404)) {
      try await fetcher.fetch(StubProtocol.url(.notFound), resuming: partial) { _ in }
    }
  }

  @Test func cancellingEndsTheFetchAndKeepsTheFile() async throws {
    try seed(StubProtocol.body.prefix(100))
    let fetcher = self.fetcher
    let partial = self.partial
    let task = Task {
      try await fetcher.fetch(StubProtocol.url(.hang), resuming: partial) { _ in }
    }
    try await Task.sleep(for: .milliseconds(20))
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
    #expect(try Data(contentsOf: partial) == StubProtocol.body.prefix(100))
  }

  @Test func contentRangeIsRead() {
    func response(_ header: String) -> HTTPURLResponse {
      HTTPURLResponse(
        url: URL(string: "https://x.invalid")!, statusCode: 206, httpVersion: nil,
        headerFields: ["Content-Range": header])!
    }
    #expect(RangeDownloadDelegate.rangeStart(of: response("bytes 100-199/200")) == 100)
    #expect(RangeDownloadDelegate.rangeStart(of: response("bytes 0-0/1")) == 0)
    #expect(RangeDownloadDelegate.rangeStart(of: response("bytes */200")) == nil)
  }
}

/// Serves `body` in several chunks, never answers, or answers 404; or, for the resuming
/// fetch, answers a `Range` request as a server that honours it, ignores it or gets it
/// wrong would, loses the connection halfway, or redirects to the one that honours it.
final class StubProtocol: URLProtocol, @unchecked Sendable {
  enum Behaviour: String {
    case chunks, hang, notFound
    case ranged, ignoresRange, misranged, cutOff, redirect
  }

  static let body = Data((0..<48_000).map { UInt8($0 % 253) })

  static func url(_ behaviour: Behaviour, token: String = "") -> URL {
    URL(string: "https://stub.invalid/\(behaviour.rawValue)?t=\(token)")!
  }

  /// The `Range` header of every request, "none" when it had none, by the URL's `t`, so
  /// tests running side by side each read only their own.
  static let ranges = RangeLog()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let client else { return }
    switch Behaviour(rawValue: url.lastPathComponent) {
    case .chunks:
      respond(url, status: 200, length: Self.body.count)
      let size = Self.body.count / 4
      for start in stride(from: 0, to: Self.body.count, by: size) {
        client.urlProtocol(self, didLoad: Self.body[start..<min(start + size, Self.body.count)])
      }
      client.urlProtocolDidFinishLoading(self)
    case .notFound:
      let page = Data("Entry not found".utf8)
      respond(url, status: 404, length: page.count)
      client.urlProtocol(self, didLoad: page)
      client.urlProtocolDidFinishLoading(self)
    case .ranged:
      let range = request.value(forHTTPHeaderField: "Range")
      Self.ranges.record(range, for: url)
      if let first = range.flatMap(Self.firstByte) {
        respondPartial(url, from: first)
      } else {
        respondWhole(url)
      }
    case .ignoresRange:
      Self.ranges.record(request.value(forHTTPHeaderField: "Range"), for: url)
      respondWhole(url)
    case .misranged:
      let range = request.value(forHTTPHeaderField: "Range")
      Self.ranges.record(range, for: url)
      // Answers a range, but not the one asked for: from the first byte.
      if range != nil { respondPartial(url, from: 0) } else { respondWhole(url) }
    case .cutOff:
      Self.ranges.record(request.value(forHTTPHeaderField: "Range"), for: url)
      respond(url, status: 200, length: Self.body.count)
      client.urlProtocol(self, didLoad: Self.body.prefix(Self.body.count / 2))
      // A moment later, as a real connection drops: failing in the same instant, the loader
      // drops the bytes before they reach the delegate.
      DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(100)) {
        client.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      }
    case .redirect:
      Self.ranges.record(request.value(forHTTPHeaderField: "Range"), for: url)
      var target = URLComponents(url: url, resolvingAgainstBaseURL: false)!
      target.path = "/\(Behaviour.ranged.rawValue)"
      let response = HTTPURLResponse(
        url: url, statusCode: 302, httpVersion: "HTTP/1.1",
        headerFields: ["Location": target.url!.absoluteString])!
      // A fresh request, as a redirect makes: whatever headers it carries are the session's.
      client.urlProtocol(
        self, wasRedirectedTo: URLRequest(url: target.url!), redirectResponse: response)
    case .hang, nil:
      break  // until the task is cancelled
    }
  }

  private static func firstByte(of range: String) -> Int? {
    guard range.hasPrefix("bytes="), range.hasSuffix("-") else { return nil }
    return Int(range.dropFirst("bytes=".count).dropLast())
  }

  private func respondWhole(_ url: URL) {
    respond(url, status: 200, length: Self.body.count)
    client?.urlProtocol(self, didLoad: Self.body)
    client?.urlProtocolDidFinishLoading(self)
  }

  private func respondPartial(_ url: URL, from first: Int) {
    let rest = Self.body[first...]
    let response = HTTPURLResponse(
      url: url, statusCode: 206, httpVersion: "HTTP/1.1",
      headerFields: [
        "Content-Length": "\(rest.count)",
        "Content-Range": "bytes \(first)-\(Self.body.count - 1)/\(Self.body.count)",
      ])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(rest))
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}

  private func respond(_ url: URL, status: Int, length: Int) {
    let response = HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "\(length)"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
  }
}

/// What `StubProtocol` saw of each request's `Range`, by the URL's `t`.
final class RangeLog: @unchecked Sendable {
  private let lock = NSLock()
  private var seen: [String: [String]] = [:]

  func record(_ range: String?, for url: URL) {
    let token = Self.token(of: url)
    lock.withLock { seen[token, default: []].append(range ?? "none") }
  }

  func of(_ token: String) -> [String] { lock.withLock { seen[token] ?? [] } }

  private static func token(of url: URL) -> String {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?
      .queryItems?.first { $0.name == "t" }?.value ?? ""
  }
}

/// Byte counts reported from any thread.
private final class Received: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [Int64] = []
  func append(_ value: Int64) { lock.withLock { items.append(value) } }
  var all: [Int64] { lock.withLock { items } }
}

/// How one fetch ended, set once from the fetching task.
private final class Outcome: @unchecked Sendable {
  private let lock = NSLock()
  private var result: String?
  func set(_ value: String) { lock.withLock { result = value } }
  var value: String? { lock.withLock { result } }
}
