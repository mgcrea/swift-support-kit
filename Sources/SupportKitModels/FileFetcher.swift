import Foundation

/// Downloads one file. The installer depends on this rather than on `URLSession`, so tests
/// serve files from memory and never touch the network.
public protocol FileFetcher: Sendable {
  /// Downloads `url` to a temporary file the caller then owns, reporting bytes received.
  func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL

  /// Downloads `url` into the file at `partial`, keeping the bytes already there and asking
  /// only for the rest, and returns once the file holds the whole body. `progress` reports
  /// the bytes in the file, the kept ones included, so a resumed download does not start its
  /// bar from zero.
  ///
  /// Whatever stops it (an error, a cancellation, a quit) leaves in `partial` the bytes that
  /// arrived, for the next call to resume from. Nothing here proves those bytes belong to
  /// the body: the caller checks the whole file against a hash it trusts, and starts again
  /// from an empty file when it does not match.
  ///
  /// The default discards `partial` and downloads the whole file with `fetch(_:progress:)`,
  /// so a fetcher that cannot resume still works, only without the saving.
  func fetch(_ url: URL, resuming partial: URL, progress: @escaping @Sendable (Int64) -> Void)
    async throws
}

extension FileFetcher {
  public func fetch(
    _ url: URL, resuming partial: URL, progress: @escaping @Sendable (Int64) -> Void
  ) async throws {
    let whole = try await fetch(url, progress: progress)
    let files = FileManager.default
    try? files.removeItem(at: partial)
    do {
      try files.moveItem(at: whole, to: partial)
    } catch {
      try? files.removeItem(at: whole)
      throw error
    }
  }
}

/// A response that was not 2xx. Hugging Face answers 404 for a file missing at a revision.
public struct HTTPStatusError: Error, Equatable {
  public let status: Int
}

/// Downloads with a session-level delegate, not a task-level one: only a session delegate
/// actually receives `didWriteData` as bytes arrive. `session.download(from:delegate:)` takes
/// a *task* delegate, and in practice that gets none of them for a real network download,
/// however large the file — confirmed by experiment (0 calls for a 20 MB file through that
/// API, versus 174 for the same file through a session-level delegate on a `downloadTask`).
/// Reporting nothing until the whole file lands leaves a progress bar frozen for the length
/// of a several-hundred-megabyte download.
public struct URLSessionFetcher: FileFetcher {
  private let configuration: URLSessionConfiguration

  public init(configuration: URLSessionConfiguration = .default) {
    self.configuration = configuration
  }

  public func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws
    -> URL
  {
    let delegate = DownloadDelegate(progress: progress)
    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let task = session.downloadTask(with: url)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        delegate.attach(continuation)
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  /// Asks for the bytes past those already in `partial` with a `Range` request and appends
  /// what comes back. It trusts a reply only when it lines up with the file: a `206` whose
  /// `Content-Range` starts exactly at the file's end is appended, a `200` (a server that
  /// ignores `Range`) replaces the file from its first byte, and anything else, a `206` that
  /// starts elsewhere or a `416`, empties the file and asks once more for the whole body.
  /// Hugging Face answers a `resolve` URL with a redirect to its CDN, which honours `Range`;
  /// the header is set again on every redirect so it is never dropped on the way.
  ///
  /// Unlike a `downloadTask`'s resume data, which names a file in `URLSession`'s own scratch
  /// space, the partial file is the caller's, so a download survives the app quitting.
  public func fetch(
    _ url: URL, resuming partial: URL, progress: @escaping @Sendable (Int64) -> Void
  ) async throws {
    do {
      try await fetchRange(url, into: partial, progress: progress)
    } catch is RangeMismatch {
      try FileManager.default.removeItem(at: partial)
      do {
        try await fetchRange(url, into: partial, progress: progress)
      } catch let mismatch as RangeMismatch {
        // Even a request with no `Range` got a partial reply: nothing to append it to.
        throw HTTPStatusError(status: mismatch.status)
      }
    }
  }

  private func fetchRange(
    _ url: URL, into partial: URL, progress: @escaping @Sendable (Int64) -> Void
  ) async throws {
    let files = FileManager.default
    if !files.fileExists(atPath: partial.path()) {
      guard files.createFile(atPath: partial.path(), contents: nil) else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: partial])
      }
    }
    let handle = try FileHandle(forWritingTo: partial)
    defer { try? handle.close() }
    let offset = Int64(try handle.seekToEnd())
    var request = URLRequest(url: url)
    if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
    let delegate = RangeDownloadDelegate(
      handle: handle, offset: offset, range: request.value(forHTTPHeaderField: "Range"),
      progress: progress)
    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let task = session.dataTask(with: request)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        delegate.result.attach(continuation)
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }
}

/// A reply to a `Range` request that does not continue the partial file: the caller empties
/// it and asks for the whole body.
struct RangeMismatch: Error {
  let status: Int
}

/// A result delivered exactly once to a continuation that may be attached before or after it
/// arrives. A cancelled task can report its end on the session's queue before the awaiting
/// side has handed over its continuation; the result then waits here instead of being lost.
final class OneShot<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, any Error>?
  private var pending: Result<Value, any Error>?
  private var finished = false

  func attach(_ continuation: CheckedContinuation<Value, any Error>) {
    let ready: Result<Value, any Error>? = lock.withLock {
      if let pending {
        self.pending = nil
        return pending
      }
      self.continuation = continuation
      return nil
    }
    if let ready { continuation.resume(with: ready) }
  }

  /// Delivers the first result; any later one is dropped.
  func finish(_ result: Result<Value, any Error>) {
    let continuation: CheckedContinuation<Value, any Error>? = lock.withLock {
      guard !finished else { return nil }
      finished = true
      guard let attached = self.continuation else {
        pending = result
        return nil
      }
      self.continuation = nil
      return attached
    }
    continuation?.resume(with: result)
  }
}

/// Appends one `Range` reply to a partial file. A session delegate, created per fetch, for
/// the same reason as `DownloadDelegate`. Its callbacks arrive one at a time on the
/// session's serial queue, so `written` and `failure` need no lock.
final class RangeDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let result = OneShot<Void>()
  private let handle: FileHandle
  private let offset: Int64
  private let range: String?
  private let progress: @Sendable (Int64) -> Void
  private var written: Int64
  /// Why the delegate cancelled the task itself, reported instead of the cancellation.
  private var failure: (any Error)?

  init(
    handle: FileHandle, offset: Int64, range: String?,
    progress: @escaping @Sendable (Int64) -> Void
  ) {
    self.handle = handle
    self.offset = offset
    self.range = range
    self.progress = progress
    written = offset
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 200
    do {
      switch status {
      case 206 where Self.rangeStart(of: response) == offset:
        break
      case 206, 416:
        throw RangeMismatch(status: status)
      case 200..<300:
        // The whole body, from its first byte: whatever the file held goes.
        try handle.truncate(atOffset: 0)
        written = 0
      default:
        throw HTTPStatusError(status: status)
      }
      completionHandler(.allow)
    } catch {
      failure = error
      completionHandler(.cancel)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard failure == nil else { return }
    do {
      try handle.write(contentsOf: data)
      written += Int64(data.count)
      progress(written)
    } catch {
      // A full disk, typically. Stop the transfer rather than drop bytes and go on.
      failure = error
      dataTask.cancel()
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    var request = request
    if let range { request.setValue(range, forHTTPHeaderField: "Range") }
    completionHandler(request)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    if let failure {
      result.finish(.failure(failure))
    } else if let error {
      result.finish(.failure(error))
    } else {
      result.finish(.success(()))
    }
  }

  /// The first byte of a `Content-Range: bytes <first>-<last>/<length>` header.
  static func rangeStart(of response: URLResponse) -> Int64? {
    guard
      let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"),
      let unit = header.range(of: "bytes ", options: [.anchored, .caseInsensitive]),
      let dash = header[unit.upperBound...].firstIndex(of: "-")
    else { return nil }
    return Int64(header[unit.upperBound..<dash].trimmingCharacters(in: .whitespaces))
  }
}

/// Bridges one `URLSessionDownloadTask` to structured concurrency. A session (not a task)
/// delegate, created fresh per fetch so each download's progress reaches only its own caller.
/// Internal rather than private so a test can deliver a completion before `attach`.
final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  private let progress: @Sendable (Int64) -> Void
  private let result = OneShot<URL>()

  init(progress: @escaping @Sendable (Int64) -> Void) {
    self.progress = progress
  }

  /// Called before `task.resume()`, but a cancelled task can still complete first: if the
  /// fetch was cancelled on entry, `onCancel` runs `task.cancel()` before this, and the
  /// session may report that on its own queue at once. A result already in hand is delivered
  /// here instead of waiting for a callback that has come and gone.
  func attach(_ continuation: CheckedContinuation<URL, any Error>) {
    result.attach(continuation)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    progress(totalBytesWritten)
  }

  /// Runs synchronously, before this delegate call returns: `location` is a file in
  /// `URLSession`'s own scratch space that it deletes right after, so the move to somewhere
  /// this process owns has to happen here, not after hopping back to the awaiting task.
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode)
    {
      try? FileManager.default.removeItem(at: location)
      result.finish(.failure(HTTPStatusError(status: http.statusCode)))
      return
    }
    let kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    do {
      try FileManager.default.moveItem(at: location, to: kept)
      result.finish(.success(kept))
    } catch {
      result.finish(.failure(error))
    }
  }

  /// Always called last, success or failure (including cancellation, as a `URLError` whose
  /// `.code == .cancelled` the installer already maps to `CancellationError`). On success
  /// `didFinishDownloadingTo` already resolved the result and this one is dropped; the
  /// fallback error only lands if a task somehow completed cleanly without a file, so the
  /// fetch still ends.
  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    result.finish(.failure(error ?? URLError(.zeroByteResource)))
  }
}
