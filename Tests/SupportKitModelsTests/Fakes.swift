import CryptoKit
import Foundation

@testable import SupportKitModels

/// A scratch folder per test, removed when the test's value goes away.
///
/// `@unchecked Sendable`: only ever holds an immutable `URL`, but conforming keeps the test
/// struct's `self` a Sendable value so `cancellingLeavesNoStaging` can capture it into a `Task`
/// and still read `locations` afterwards without the compiler flagging a data race.
final class TempDir: @unchecked Sendable {
  let url: URL
  init() {
    url = FileManager.default.temporaryDirectory
      .appending(path: "SupportKitModelsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }
  deinit { try? FileManager.default.removeItem(at: url) }
}

func sha256Hex(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// A tiny three-file Core ML "package", a weights file and a two-file MLX folder, and the
/// packages that pin them.
enum Fixture {
  static let manifest = Data("{\"manifest\":1}".utf8)
  static let model = Data(repeating: 7, count: 2048)
  static let weights = Data((0..<4096).map { UInt8($0 % 251) })
  static let config = Data("{\"model_type\":\"fake\"}".utf8)

  static func package(id: String = "fake", revision: String = String(repeating: "a", count: 40))
    -> ModelPackage
  {
    let pkg = "Fake.mlpackage"
    func file(_ path: String, _ data: Data) -> ModelFile {
      ModelFile(path: "\(pkg)/\(path)", bytes: Int64(data.count), sha256: sha256Hex(data))
    }
    return .huggingFace(
      id: id,
      HuggingFaceSource(
        repo: "test/\(id)", revision: revision,
        files: [
          file("Manifest.json", manifest), file("Data/model.mlmodel", model),
          file("Data/weights/weight.bin", weights),
        ]),
      packagePath: pkg)
  }

  /// Weights kept as downloaded, like MLX's, under a fixed name.
  static func weightsFile(id: String = "mlx") -> ModelPackage {
    ModelPackage(
      id: id,
      source: HuggingFaceSource(
        repo: "test/\(id)", revision: String(repeating: "e", count: 40),
        files: [
          ModelFile(
            path: "\(id)/weights.safetensors", bytes: Int64(weights.count),
            sha256: sha256Hex(weights))
        ]),
      form: .file(path: "\(id)/weights.safetensors"), artifactName: "weights.safetensors")
  }

  /// A model made of several files kept together as they are, like MLX's: a config beside the
  /// weights, under `m/` in the repository, installed as `<revision>.mlx`.
  static func folder(
    id: String = "mlx-folder", revision: String = String(repeating: "f", count: 40)
  )
    -> ModelPackage
  {
    func file(_ path: String, _ data: Data) -> ModelFile {
      ModelFile(path: "m/\(path)", bytes: Int64(data.count), sha256: sha256Hex(data))
    }
    return ModelPackage(
      id: id,
      source: HuggingFaceSource(
        repo: "test/\(id)", revision: revision,
        files: [file("config.json", config), file("model.safetensors", weights)]),
      form: .folder(path: "m"), artifactName: "\(revision).mlx")
  }

  /// A folder model that is the whole repository: its files at the root and in a
  /// subfolder, kept with `.folder(path: "")`, as a repository holding nothing but one MLX
  /// model is.
  static func rootFolder(id: String = "mlx-root") -> ModelPackage {
    func file(_ path: String, _ data: Data) -> ModelFile {
      ModelFile(path: path, bytes: Int64(data.count), sha256: sha256Hex(data))
    }
    return ModelPackage(
      id: id,
      source: HuggingFaceSource(
        repo: "test/\(id)", revision: String(repeating: "d", count: 40),
        files: [
          file("config.json", config), file("model.safetensors", weights),
          file("tokenizer/tokenizer.json", manifest),
        ]),
      form: .folder(path: ""), artifactName: "model.mlx")
  }

  /// What the installer keeps of an unfinished download of `file`.
  static func download(of file: ModelFile, in locations: ModelLocations, id: String) -> URL {
    ModelInstaller.download(of: file, in: locations.downloads(for: id))
  }
}

/// Serves bytes by URL path suffix. Behaviour per suffix: normal data, an error, hanging
/// until cancelled, or the connection lost partway. Resumes as a server honouring `Range`
/// does: a fetch into a partial file sends only the bytes past its end.
final class FakeFetcher: FileFetcher, @unchecked Sendable {
  enum Response {
    case data(Data)
    case error(any Error)
    case hang
    /// Sends the body's bytes up to `after`, then loses the connection.
    case lost(Data, after: Int)
  }
  private let lock = NSLock()
  private var responses: [String: Response]
  private(set) var requested: [URL] = []
  /// For each fetch, the file's last path component and the byte it resumed from.
  private var resumes: [(name: String, from: Int64)] = []
  /// How many progress reports each file makes on its way in.
  var reportsPerFile = 2

  init(_ responses: [String: Response]) { self.responses = responses }

  /// Every fixture file, served correctly.
  static func serving(weights: Data = Fixture.weights) -> FakeFetcher {
    FakeFetcher([
      "Manifest.json": .data(Fixture.manifest), "model.mlmodel": .data(Fixture.model),
      "weight.bin": .data(weights), "weights.safetensors": .data(weights),
      "config.json": .data(Fixture.config), "model.safetensors": .data(weights),
      "tokenizer.json": .data(Fixture.manifest),
    ])
  }

  func set(_ suffix: String, _ response: Response) {
    lock.withLock { responses[suffix] = response }
  }

  /// The bytes each fetch of the file named `name` resumed from, in order.
  func resumedFrom(_ name: String) -> [Int64] {
    lock.withLock { resumes.filter { $0.name == name }.map(\.from) }
  }

  func requests(endingWith suffix: String) -> Int {
    lock.withLock { requested.filter { $0.path().hasSuffix(suffix) }.count }
  }

  private func lookUp(_ url: URL) -> (Response?, Int) {
    lock.withLock {
      requested.append(url)
      return (responses.first { url.path().hasSuffix($0.key) }?.value, reportsPerFile)
    }
  }

  func fetch(_ url: URL, resuming partial: URL, progress: @escaping @Sendable (Int64) -> Void)
    async throws
  {
    let (response, reports) = lookUp(url)
    let files = FileManager.default
    if !files.fileExists(atPath: partial.path()) {
      files.createFile(atPath: partial.path(), contents: nil)
    }
    let handle = try FileHandle(forWritingTo: partial)
    defer { try? handle.close() }
    var offset = Int(try handle.seekToEnd())
    lock.withLock { resumes.append((url.lastPathComponent, Int64(offset))) }
    func send(_ body: Data, upTo end: Int) throws {
      if offset > body.count {
        // A real server answers 416, and the fetcher starts over.
        try handle.truncate(atOffset: 0)
        offset = 0
      }
      let end = max(offset, min(end, body.count))
      try handle.write(contentsOf: body[offset..<end])
      for report in 1...reports {
        progress(Int64(offset + (end - offset) * report / reports))
      }
    }
    switch response {
    case .data(let data)?:
      try send(data, upTo: data.count)
    case .lost(let data, let after)?:
      try send(data, upTo: after)
      throw URLError(.networkConnectionLost)
    case .error(let error)?:
      throw error
    case .hang?:
      while true {
        try Task.checkCancellation()
        try await Task.sleep(for: .milliseconds(5))
      }
    case nil:
      throw HTTPStatusError(status: 404)
    }
  }

  func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
    let (response, reports) = lookUp(url)
    switch response {
    case .data(let data)?:
      for report in 1...reports { progress(Int64(data.count * report / reports)) }
      let out = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      try data.write(to: out)
      return out
    case .error(let error)?:
      throw error
    case .hang?:
      while true {
        try Task.checkCancellation()
        try await Task.sleep(for: .milliseconds(5))
      }
    case .lost?:
      throw URLError(.networkConnectionLost)
    case nil:
      throw HTTPStatusError(status: 404)
    }
  }
}

/// A fetcher with no way to resume, as an app's own may be: it implements only
/// `fetch(_:progress:)`, so the installer goes through the protocol's default.
struct WholeFileFetcher: FileFetcher {
  let inner: FakeFetcher

  func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
    try await inner.fetch(url, progress: progress)
  }
}

/// Stands in for `MLModel.compileModel`: records the package it was given and returns a
/// folder named like a compiled model.
final class FakeCompiler: ModelCompiler, @unchecked Sendable {
  var failure: (any Error)?
  /// Cancels the task it runs in, then compiles anyway: like `MLModel.compileModel`, which
  /// finishes its work whether or not the caller has since been cancelled.
  var cancelsItsTask = false
  private(set) var compiledPackages: [URL] = []

  func compile(_ package: URL) async throws -> URL {
    if let failure { throw failure }
    if cancelsItsTask { withUnsafeCurrentTask { $0?.cancel() } }
    compiledPackages.append(package)
    let out = FileManager.default.temporaryDirectory
      .appending(path: "\(UUID().uuidString).mlmodelc", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try Data("compiled".utf8).write(to: out.appending(path: "marker"))
    return out
  }
}

/// Collects progress updates from any thread.
final class Updates: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [InstallProgress] = []
  func append(_ update: InstallProgress) { lock.withLock { items.append(update) } }
  var all: [InstallProgress] { lock.withLock { items } }
}
