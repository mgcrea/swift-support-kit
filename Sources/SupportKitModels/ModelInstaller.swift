import CryptoKit
import Foundation
import Synchronization

public enum InstallProgress: Equatable, Sendable {
  case downloading(received: Int64, total: Int64)
  /// Hashing a file that just arrived.
  case verifying
  case compiling
}

/// Why an install failed. The descriptions are plain English and name no app; an app that
/// words them differently, or localizes them, passes its own `describe` to
/// `ModelInstallStore`.
public enum ModelInstallError: Error, Equatable, LocalizedError {
  case network(String)
  /// A non-2xx answer other than 404.
  case httpStatus(Int)
  /// A file whose size or hash is not what the registry pins, or that is missing (404) at the
  /// pinned revision. Names the file and where it came from, which is where the fix
  /// starts.
  case fileMismatch(path: String, repo: String)
  case diskFull
  case compileFailed(String)

  public var errorDescription: String? {
    switch self {
    case .network(let detail):
      "The download failed: \(detail). Check your connection and try again."
    case .httpStatus(let status):
      "The download failed with HTTP \(status)."
    case .fileMismatch(let path, let repo):
      "\(path) from \(repo) isn't the expected file. The source may have changed; try again, "
        + "or update the app."
    case .diskFull:
      "There isn't enough disk space. Free up some space and try again."
    case .compileFailed(let detail):
      "The model downloaded but couldn't be prepared: \(detail)."
    }
  }
}

/// Downloads a model's files one by one, checks each file's size and SHA-256 against the
/// registry, turns them into the finished model (compiled, or a file or folder kept as is)
/// and moves it into place. The previously installed version is untouched until the new one
/// is, and a model is either fully installed or not there at all.
///
/// **Resuming.** Each file downloads into `locations.downloads(for:)` under its SHA-256, and
/// what arrived stays there when an install stops before the end: a lost connection, a full
/// disk, a cancellation, a quit or a crash. The next install of the same package asks only
/// for the missing bytes (see `FileFetcher.fetch(_:resuming:progress:)`), and skips a file
/// that is already whole. A resumed file is trusted no more than a fresh one: it is hashed
/// whole once complete, and one that does not match is deleted and downloaded once more from
/// its first byte, so a bad prefix (a crash mid-write, a file that changed upstream) costs a
/// download, never a wrong model. A fresh download that does not match fails the install.
///
/// **Cleaning up.** Whatever stops an install deletes the staging folder, which holds only
/// hard links to the downloads, so verified files outlive a compile that fails. The downloads
/// folder goes only when the install lands, with everything else in the model's folder but
/// the finished model; a download of a file the package no longer pins (an update to another
/// revision) is deleted when the next install starts; `ModelInstallStore.uninstall` deletes
/// the whole folder.
public struct ModelInstaller: Sendable {
  public let locations: ModelLocations
  private let fetcher: any FileFetcher
  private let compiler: any ModelCompiler

  public init(
    locations: ModelLocations, fetcher: any FileFetcher = URLSessionFetcher(),
    compiler: any ModelCompiler = CoreMLCompiler()
  ) {
    self.locations = locations
    self.fetcher = fetcher
    self.compiler = compiler
  }

  /// Returns the finished model's URL, `locations.artifact(of: package)`. `@concurrent` so
  /// hashing hundreds of megabytes never runs on the caller's actor.
  @concurrent
  public func install(
    _ package: ModelPackage, progress: @escaping @Sendable (InstallProgress) -> Void
  ) async throws -> URL {
    let files = FileManager.default
    let staging = locations.staging(for: package.id)
    let downloads = locations.downloads(for: package.id)
    try? files.removeItem(at: staging)
    do {
      try Self.mappingDiskFull {
        try locations.createRoot()
        try files.createDirectory(at: downloads, withIntermediateDirectories: true)
      }
      Self.removeDownloads(in: downloads, notPinnedBy: package)
      let total = package.totalBytes
      let gate = ProgressGate(total: total)
      var done: Int64 = 0
      progress(.downloading(received: 0, total: total))
      for file in package.files {
        try Task.checkCancellation()
        try await download(
          file, of: package, to: Self.download(of: file, in: downloads), after: done, gate: gate,
          progress: progress)
        done += file.bytes
      }
      try Task.checkCancellation()
      try Self.mappingDiskFull {
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        try Self.place(package.files, from: downloads, into: staging)
      }
      let finished: URL
      switch package.form {
      case .file(let path), .folder(let path):
        finished = staging.appending(path: path)
      case .coreML(let path):
        progress(.compiling)
        finished = try await compile(staging.appending(path: path))
      }
      let target = locations.artifact(of: package)
      try? files.removeItem(at: target)
      try Self.mappingDiskFull { try files.moveItem(at: finished, to: target) }
      Self.removeEverything(in: locations.folder(for: package.id), except: target)
      return target
    } catch {
      try? files.removeItem(at: staging)
      throw error
    }
  }

  /// Brings one file's download to its full, verified bytes: resumes it, or skips the fetch
  /// when it is already whole, then hashes it. See the type's comment for what happens when
  /// the hash does not match.
  private func download(
    _ file: ModelFile, of package: ModelPackage, to partial: URL, after done: Int64,
    gate: ProgressGate, progress: @escaping @Sendable (InstallProgress) -> Void
  ) async throws {
    let total = package.totalBytes
    var pass = 0
    while true {
      pass += 1
      var existing = Self.size(of: partial)
      if let size = existing, size > file.bytes {
        try Self.discard(partial)
        existing = nil
      }
      let kept = existing ?? 0
      if kept > 0 {
        gate.reset(to: done + kept)
        progress(.downloading(received: done + kept, total: total))
      }
      // A missing file is fetched even when the pin says it is empty.
      if existing == nil || kept < file.bytes {
        try await fetch(file, of: package, into: partial) { received in
          if gate.admit(done + received) {
            progress(.downloading(received: done + received, total: total))
          }
        }
      }
      gate.reset(to: done + file.bytes)
      progress(.downloading(received: done + file.bytes, total: total))
      // After the byte count, not before it: a last file reporting its bytes once more
      // after the hash would show "downloading" again between "verifying" and the end.
      progress(.verifying)
      do {
        try Self.verify(partial, against: file, repo: package.source.repo)
        return
      } catch {
        // Thrown, not ignored: a file that stays would be hashed and refused again.
        try Self.discard(partial)
        // Bytes this run fetched from the first one are what the source serves: a mismatch
        // there is the source's, and fetching again would get the same. And never more than
        // one fresh start per file, whatever the disk does.
        guard kept > 0, pass < 2 else { throw error }
      }
      try Task.checkCancellation()
    }
  }

  /// Deletes a download that cannot be used. Already gone is fine; anything else that keeps
  /// it on disk is an error, so the next pass cannot read the same bad bytes again.
  private static func discard(_ partial: URL) throws {
    do {
      try FileManager.default.removeItem(at: partial)
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      return
    }
  }

  /// Where `file`'s bytes collect until the install lands. Named by content, not path, so a
  /// file an update did not change is not fetched twice, and a download is never resumed
  /// with another file's bytes.
  static func download(of file: ModelFile, in downloads: URL) -> URL {
    downloads.appending(path: file.sha256.lowercased(), directoryHint: .notDirectory)
  }

  /// Puts every verified download at its path in the staging folder as a hard link, so the
  /// downloads stay whole whatever happens to staging: a compile that fails, or a cancel
  /// while it runs, costs a hash of each file on the next install, not a download. A link
  /// takes no space and the same file can be linked at several paths. Copies where the
  /// volume refuses a link.
  static func place(_ pinned: [ModelFile], from downloads: URL, into staging: URL) throws {
    let files = FileManager.default
    for file in pinned {
      let source = download(of: file, in: downloads)
      let destination = staging.appending(path: file.path)
      try files.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      do {
        try files.linkItem(at: source, to: destination)
      } catch {
        try files.copyItem(at: source, to: destination)
      }
    }
  }

  /// Deletes every download in `downloads` that `package` does not pin: one left by an
  /// install of another revision, or anything else that has no business there.
  private static func removeDownloads(in downloads: URL, notPinnedBy package: ModelPackage) {
    let pinned = Set(package.files.map { $0.sha256.lowercased() })
    let files = FileManager.default
    let children = (try? files.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil))
    for child in children ?? [] where !pinned.contains(child.lastPathComponent) {
      try? files.removeItem(at: child)
    }
  }

  private static func size(of url: URL) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: url.path())[.size] as? NSNumber)?
      .int64Value
  }

  private func compile(_ model: URL) async throws -> URL {
    let compiled: URL
    do {
      compiled = try await compiler.compile(model)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw ModelInstallError.compileFailed(error.localizedDescription)
    }
    // The compiler may finish its work regardless of a cancel that came in meanwhile, and a
    // cancel during compiling must not install.
    do {
      try Task.checkCancellation()
    } catch {
      try? FileManager.default.removeItem(at: compiled)
      throw error
    }
    return compiled
  }

  private func fetch(
    _ file: ModelFile, of package: ModelPackage, into partial: URL,
    progress: @escaping @Sendable (Int64) -> Void
  ) async throws {
    do {
      try await fetcher.fetch(package.url(for: file), resuming: partial, progress: progress)
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    } catch let error as HTTPStatusError where error.status == 404 {
      throw ModelInstallError.fileMismatch(path: file.path, repo: package.source.repo)
    } catch let error as HTTPStatusError {
      throw ModelInstallError.httpStatus(error.status)
    } catch let error as ModelInstallError {
      throw error
    } catch  where Self.isDiskFull(error) {
      throw ModelInstallError.diskFull
    } catch {
      throw ModelInstallError.network(error.localizedDescription)
    }
  }

  static func verify(_ url: URL, against file: ModelFile, repo: String) throws {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    guard size == file.bytes, try FileDigest.sha256(of: url) == file.sha256.lowercased() else {
      throw ModelInstallError.fileMismatch(path: file.path, repo: repo)
    }
  }

  private static func mappingDiskFull(_ body: () throws -> Void) throws {
    do { try body() } catch  where isDiskFull(error) { throw ModelInstallError.diskFull }
  }

  /// A full disk arrives directly as `CocoaError.fileWriteOutOfSpace` or POSIX `ENOSPC`, or,
  /// from `URLSessionFetcher`, as a `URLError` (e.g. `.cannotWriteToFile`) whose real cause is
  /// nested under `NSUnderlyingErrorKey`. Walks that chain, bounded so a cyclic or pathological
  /// `userInfo` cannot loop forever.
  static func isDiskFull(_ error: any Error) -> Bool {
    var current: any Error = error
    for _ in 0..<8 {
      if let cocoa = current as? CocoaError, cocoa.code == .fileWriteOutOfSpace { return true }
      let ns = current as NSError
      if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) { return true }
      guard let underlying = ns.userInfo[NSUnderlyingErrorKey] as? any Error else { return false }
      current = underlying
    }
    return false
  }

  private static func removeEverything(in folder: URL, except keep: URL) {
    let files = FileManager.default
    let children = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
    for child in children ?? [] where child.lastPathComponent != keep.lastPathComponent {
      try? files.removeItem(at: child)
    }
  }
}

/// Lets a byte count through every half percent of the download, not on every
/// `didWriteData`: a session reports every few kilobytes, and each report hops to the main
/// actor and redraws whatever reads the install state, thousands of times for a large model.
final class ProgressGate: Sendable {
  private let step: Int64
  private let last = Mutex<Int64>(0)

  init(total: Int64) {
    step = max(total / 200, 1)
  }

  func admit(_ received: Int64) -> Bool {
    last.withLock { last in
      guard received - last >= step else { return false }
      last = received
      return true
    }
  }

  /// Called at each file's end, which is always reported.
  func reset(to received: Int64) {
    last.withLock { $0 = received }
  }
}

/// SHA-256 of a file, read in 4 MB chunks so a several-hundred-megabyte weight file is never
/// in memory whole.
public enum FileDigest {
  public static func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
