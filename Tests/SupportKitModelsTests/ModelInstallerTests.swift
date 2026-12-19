import Foundation
import Testing

@testable import SupportKitModels

@Suite("Model installer")
struct ModelInstallerTests {
  let temp = TempDir()
  var locations: ModelLocations { ModelLocations(root: temp.url) }

  private func installer(_ fetcher: FakeFetcher, _ compiler: FakeCompiler = FakeCompiler())
    -> ModelInstaller
  {
    ModelInstaller(locations: locations, fetcher: fetcher, compiler: compiler)
  }

  private func installer(fetchingWith fetcher: any FileFetcher) -> ModelInstaller {
    ModelInstaller(locations: locations, fetcher: fetcher, compiler: FakeCompiler())
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path()) }

  // MARK: - Core ML packages

  @Test func installsEveryFileThenCompilesThePackage() async throws {
    let compiler = FakeCompiler()
    let package = Fixture.package()
    let updates = Updates()
    let url = try await installer(.serving(), compiler).install(package) { updates.append($0) }

    #expect(url == locations.compiled(for: "fake", revision: String(repeating: "a", count: 40)))
    #expect(url == locations.artifact(of: package))
    #expect(exists(url.appending(path: "marker")))
    #expect(!exists(locations.staging(for: "fake")))
    let compiled = try #require(compiler.compiledPackages.first)
    #expect(compiled.lastPathComponent == "Fake.mlpackage")
    #expect(updates.all.last == .compiling)
    #expect(updates.all.contains(.verifying))
    #expect(
      updates.all.contains(.downloading(received: package.totalBytes, total: package.totalBytes)))
  }

  @Test func aWrongSizeFailsNamingTheFile() async {
    let fetcher = FakeFetcher.serving(weights: Data(repeating: 1, count: 10))
    let package = Fixture.package()
    await #expect(
      throws: ModelInstallError.fileMismatch(
        path: "Fake.mlpackage/Data/weights/weight.bin", repo: "test/fake")
    ) {
      try await installer(fetcher).install(package) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
    // Nothing of the wrong file is kept to resume from.
    #expect(!exists(Fixture.download(of: package.files[2], in: locations, id: "fake")))
    // A fresh download that does not match is the source's answer: asked for once.
    #expect(fetcher.requests(endingWith: "weight.bin") == 1)
  }

  @Test func aWrongHashOfTheRightSizeFails() async {
    var tampered = Fixture.weights
    tampered[0] ^= 0xFF
    await #expect(throws: ModelInstallError.self) {
      try await installer(.serving(weights: tampered)).install(Fixture.package()) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
  }

  /// A pinned commit that no longer exists answers 404.
  @Test func notFoundIsAMismatchNamingTheRepo() async {
    let fetcher = FakeFetcher.serving()
    fetcher.set("model.mlmodel", .error(HTTPStatusError(status: 404)))
    await #expect(
      throws: ModelInstallError.fileMismatch(
        path: "Fake.mlpackage/Data/model.mlmodel", repo: "test/fake")
    ) {
      try await installer(fetcher).install(Fixture.package()) { _ in }
    }
  }

  @Test func anotherStatusIsReportedAsIs() async {
    let fetcher = FakeFetcher.serving()
    fetcher.set("model.mlmodel", .error(HTTPStatusError(status: 403)))
    await #expect(throws: ModelInstallError.httpStatus(403)) {
      try await installer(fetcher).install(Fixture.package()) { _ in }
    }
  }

  @Test func otherFailuresAreNetworkErrors() async {
    let fetcher = FakeFetcher.serving()
    fetcher.set("Manifest.json", .error(URLError(.notConnectedToInternet)))
    let error = await #expect(throws: ModelInstallError.self) {
      try await installer(fetcher).install(Fixture.package()) { _ in }
    }
    guard case .network? = error else {
      Issue.record("expected a network error, got \(String(describing: error))")
      return
    }
  }

  /// The disk fills during a download.
  @Test func aFullDiskSaysSoAndLeavesNoStaging() async {
    let fetcher = FakeFetcher.serving()
    fetcher.set("weight.bin", .error(CocoaError(.fileWriteOutOfSpace)))
    await #expect(throws: ModelInstallError.diskFull) {
      try await installer(fetcher).install(Fixture.package()) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
  }

  /// `URLSessionFetcher` reports a full disk as a `URLError` whose real cause is nested under
  /// `NSUnderlyingErrorKey`, not as a bare `CocoaError` or POSIX error.
  @Test func aFullDiskBehindAURLErrorSaysSoAndLeavesNoStaging() async {
    let fetcher = FakeFetcher.serving()
    let cause = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
    fetcher.set(
      "weight.bin",
      .error(URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: cause])))
    await #expect(throws: ModelInstallError.diskFull) {
      try await installer(fetcher).install(Fixture.package()) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
  }

  @Test func cancellingLeavesNoStaging() async {
    let fetcher = FakeFetcher.serving()
    fetcher.set("weight.bin", .hang)
    let task = Task { try await installer(fetcher).install(Fixture.package()) { _ in } }
    try? await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(!exists(locations.staging(for: "fake")))
  }

  @Test func aCompileFailureIsReported() async {
    let compiler = FakeCompiler()
    compiler.failure = CocoaError(.fileReadCorruptFile)
    let error = await #expect(throws: ModelInstallError.self) {
      try await installer(.serving(), compiler).install(Fixture.package()) { _ in }
    }
    guard case .compileFailed? = error else {
      Issue.record("expected compileFailed, got \(String(describing: error))")
      return
    }
    #expect(!exists(locations.staging(for: "fake")))
  }

  /// Cancelling while the model is being prepared must not install it.
  @Test func cancellingDuringCompileInstallsNothing() async {
    let compiler = FakeCompiler()
    compiler.cancelsItsTask = true
    let package = Fixture.package()
    await #expect(throws: CancellationError.self) {
      try await installer(.serving(), compiler).install(package) { _ in }
    }
    #expect(!exists(locations.artifact(of: package)))
    #expect(!exists(locations.staging(for: "fake")))
  }

  @Test func aCompilerCancellationIsACancellation() async {
    let compiler = FakeCompiler()
    compiler.failure = CancellationError()
    await #expect(throws: CancellationError.self) {
      try await installer(.serving(), compiler).install(Fixture.package()) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
  }

  /// Models are re-downloadable, so they stay out of the user's backups.
  @Test func theModelsFolderIsExcludedFromBackup() async throws {
    _ = try await installer(.serving()).install(Fixture.package()) { _ in }
    let values = try locations.root.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true)
  }

  @Test func aNewRevisionReplacesTheOldOne() async throws {
    let old = locations.compiled(for: "fake", revision: String(repeating: "b", count: 40))
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    let url = try await installer(.serving()).install(Fixture.package()) { _ in }
    #expect(exists(url))
    #expect(!exists(old))
  }

  /// A session reports every few kilobytes; the store must not hop to the main actor for each.
  @Test func progressIsReportedInSteps() async throws {
    let fetcher = FakeFetcher.serving()
    fetcher.reportsPerFile = 5_000
    let updates = Updates()
    _ = try await installer(fetcher).install(Fixture.package()) { updates.append($0) }
    let downloading = updates.all.filter {
      if case .downloading = $0 { true } else { false }
    }
    #expect(downloading.count <= 210)
    #expect(downloading.count > 10)
  }

  // MARK: - Plain files

  @Test func aFileIsKeptAsDownloadedAndNeverCompiled() async throws {
    let compiler = FakeCompiler()
    let updates = Updates()
    let url = try await installer(.serving(), compiler).install(Fixture.weightsFile()) {
      updates.append($0)
    }
    #expect(url == locations.folder(for: "mlx").appending(path: "weights.safetensors"))
    #expect(try Data(contentsOf: url) == Fixture.weights)
    #expect(compiler.compiledPackages.isEmpty)
    #expect(!updates.all.contains(.compiling))
    // Verifying is the last thing it does, with no byte count after it.
    #expect(updates.all.last == .verifying)
    #expect(!exists(locations.staging(for: "mlx")))
  }

  // MARK: - Folders

  @Test func installsAFolderAsItIs() async throws {
    let compiler = FakeCompiler()
    let package = Fixture.folder()
    let url = try await installer(.serving(), compiler).install(package) { _ in }
    #expect(url == locations.artifact(of: package))
    #expect(url.hasDirectoryPath)
    #expect(try Data(contentsOf: url.appending(path: "config.json")) == Fixture.config)
    #expect(try Data(contentsOf: url.appending(path: "model.safetensors")) == Fixture.weights)
    #expect(compiler.compiledPackages.isEmpty)
    #expect(!exists(locations.staging(for: package.id)))
  }

  /// A leftover from anything but the finished model goes once the install lands: an older
  /// app's `download.tmp`, say.
  @Test func anInstallClearsWhateverElseIsInTheFolder() async throws {
    let folder = locations.folder(for: "mlx")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(count: 10).write(to: folder.appending(path: "download.tmp"))
    let url = try await installer(.serving()).install(Fixture.weightsFile()) { _ in }
    let left = try FileManager.default.contentsOfDirectory(atPath: folder.path())
    #expect(left == [url.lastPathComponent])
  }

  // MARK: - Resuming

  private func contents(of folder: URL) throws -> [String] {
    let walker = try #require(FileManager.default.enumerator(atPath: folder.path()))
    return (walker.allObjects as? [String] ?? []).sorted()
  }

  /// The connection drops partway through the last file: the next install asks only for the
  /// bytes past those that arrived, and does not fetch the finished files again.
  @Test func aLostConnectionResumesWhereItStopped() async throws {
    let fetcher = FakeFetcher.serving()
    fetcher.set("weight.bin", .lost(Fixture.weights, after: 1000))
    let package = Fixture.package()
    let partial = Fixture.download(of: package.files[2], in: locations, id: "fake")
    let error = await #expect(throws: ModelInstallError.self) {
      try await installer(fetcher).install(package) { _ in }
    }
    guard case .network? = error else {
      Issue.record("expected a network error, got \(String(describing: error))")
      return
    }
    #expect(!exists(locations.staging(for: "fake")))
    #expect(try Data(contentsOf: partial) == Fixture.weights.prefix(1000))

    fetcher.set("weight.bin", .data(Fixture.weights))
    let updates = Updates()
    let url = try await installer(fetcher).install(package) { updates.append($0) }
    #expect(exists(url.appending(path: "marker")))
    #expect(fetcher.resumedFrom("weight.bin") == [0, 1000])
    #expect(fetcher.requests(endingWith: "Manifest.json") == 1)
    #expect(fetcher.requests(endingWith: "model.mlmodel") == 1)
    // The bar picks up from the bytes already on disk, never from zero again.
    let kept = package.files[0].bytes + package.files[1].bytes + 1000
    #expect(updates.all.contains(.downloading(received: kept, total: package.totalBytes)))
    // Once the model lands, nothing of the download is left.
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: locations.folder(for: "fake").path())
        == [url.lastPathComponent])
  }

  /// A cancelled install keeps the files it finished, and the next one does not fetch them.
  @Test func cancellingKeepsWhatArrivedForTheNextInstall() async throws {
    let fetcher = FakeFetcher.serving()
    fetcher.set("weight.bin", .hang)
    let package = Fixture.package()
    let task = Task { try await installer(fetcher).install(package) { _ in } }
    try? await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(exists(Fixture.download(of: package.files[0], in: locations, id: "fake")))

    fetcher.set("weight.bin", .data(Fixture.weights))
    _ = try await installer(fetcher).install(package) { _ in }
    #expect(fetcher.requests(endingWith: "Manifest.json") == 1)
    #expect(fetcher.requests(endingWith: "model.mlmodel") == 1)
  }

  /// A prefix that is not the file's (a crash mid-write, a file changed upstream) fails the
  /// hash once complete: the file is fetched once more from its first byte, and installs.
  @Test func aResumedFileThatDoesNotMatchStartsOver() async throws {
    let package = Fixture.weightsFile()
    let partial = Fixture.download(of: package.files[0], in: locations, id: "mlx")
    try FileManager.default.createDirectory(
      at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 0xAB, count: 1000).write(to: partial)
    let fetcher = FakeFetcher.serving()
    let url = try await installer(fetcher).install(package) { _ in }
    #expect(try Data(contentsOf: url) == Fixture.weights)
    #expect(fetcher.resumedFrom("weights.safetensors") == [1000, 0])
  }

  /// A download already whole is hashed, not fetched; one whole but wrong is fetched again.
  @Test func aWholeDownloadIsCheckedBeforeItIsUsed() async throws {
    let package = Fixture.weightsFile()
    let partial = Fixture.download(of: package.files[0], in: locations, id: "mlx")
    try FileManager.default.createDirectory(
      at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)

    try Fixture.weights.write(to: partial)
    let fetcher = FakeFetcher.serving()
    var url = try await installer(fetcher).install(package) { _ in }
    #expect(fetcher.requests(endingWith: "weights.safetensors") == 0)
    #expect(try Data(contentsOf: url) == Fixture.weights)

    try FileManager.default.createDirectory(
      at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
    var tampered = Fixture.weights
    tampered[10] ^= 0xFF
    try tampered.write(to: partial)
    try FileManager.default.removeItem(at: url)
    url = try await installer(fetcher).install(package) { _ in }
    #expect(fetcher.resumedFrom("weights.safetensors") == [0])
    #expect(try Data(contentsOf: url) == Fixture.weights)
  }

  /// A bad download the installer cannot delete must fail the install, not be hashed and
  /// refused over and over.
  @Test(.timeLimit(.minutes(1)))
  func aBadDownloadThatCannotBeDeletedFailsTheInstall() async throws {
    let package = Fixture.weightsFile()
    let partial = Fixture.download(of: package.files[0], in: locations, id: "mlx")
    let downloads = partial.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    var tampered = Fixture.weights
    tampered[10] ^= 0xFF
    try tampered.write(to: partial)
    // A folder that cannot be written to keeps its files.
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o555], ofItemAtPath: downloads.path())
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: downloads.path())
    }
    let fetcher = FakeFetcher.serving()
    await #expect(throws: (any Error).self) {
      try await installer(fetcher).install(package) { _ in }
    }
    #expect(fetcher.requests(endingWith: "weights.safetensors") == 0)
    #expect(!exists(locations.artifact(of: package)))
  }

  /// Verified files outlive a compile that fails: staging only links to them. The next
  /// install hashes them and fetches nothing, and they go once it lands.
  @Test func aCompileFailureKeepsTheDownloads() async throws {
    let compiler = FakeCompiler()
    compiler.failure = CocoaError(.fileReadCorruptFile)
    let fetcher = FakeFetcher.serving()
    let package = Fixture.package()
    await #expect(throws: ModelInstallError.self) {
      try await installer(fetcher, compiler).install(package) { _ in }
    }
    #expect(!exists(locations.staging(for: "fake")))
    for file in package.files {
      let download = Fixture.download(of: file, in: locations, id: "fake")
      #expect(try ModelInstaller.verify(download, against: file, repo: "test/fake") == ())
    }

    compiler.failure = nil
    let url = try await installer(fetcher, compiler).install(package) { _ in }
    #expect(exists(url.appending(path: "marker")))
    for file in package.files {
      #expect(fetcher.requests(endingWith: (file.path as NSString).lastPathComponent) == 1)
    }
    #expect(!exists(locations.downloads(for: "fake")))
  }

  @Test func cancellingDuringCompileKeepsTheDownloads() async throws {
    let compiler = FakeCompiler()
    compiler.cancelsItsTask = true
    let fetcher = FakeFetcher.serving()
    let package = Fixture.package()
    await #expect(throws: CancellationError.self) {
      try await installer(fetcher, compiler).install(package) { _ in }
    }
    for file in package.files {
      #expect(exists(Fixture.download(of: file, in: locations, id: "fake")))
    }
  }

  /// A hard link is the same file at a second path: staging takes no second copy.
  @Test func stagingLinksToTheDownloads() throws {
    let downloads = temp.url.appending(path: "downloads", directoryHint: .isDirectory)
    let staging = temp.url.appending(path: "staging", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    let file = Fixture.weightsFile().files[0]
    try Fixture.weights.write(to: ModelInstaller.download(of: file, in: downloads))
    try ModelInstaller.place([file], from: downloads, into: staging)
    let links =
      try FileManager.default.attributesOfItem(
        atPath: staging.appending(path: file.path).path())[.referenceCount] as? Int
    #expect(links == 2)
  }

  /// More bytes than the file has cannot be a prefix of it.
  @Test func aDownloadLongerThanTheFileIsDiscarded() async throws {
    let package = Fixture.weightsFile()
    let partial = Fixture.download(of: package.files[0], in: locations, id: "mlx")
    try FileManager.default.createDirectory(
      at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (Fixture.weights + Data(count: 10)).write(to: partial)
    let fetcher = FakeFetcher.serving()
    let url = try await installer(fetcher).install(package) { _ in }
    #expect(fetcher.resumedFrom("weights.safetensors") == [0])
    #expect(try Data(contentsOf: url) == Fixture.weights)
  }

  /// An update to another revision drops the downloads of files it no longer pins, and keeps
  /// those it does, even when the install then fails.
  @Test func downloadsTheNewPinDoesNotNameAreSwept() async throws {
    let package = Fixture.package()
    let downloads = locations.downloads(for: "fake")
    try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    let stale = downloads.appending(path: String(repeating: "0", count: 64))
    try Data(count: 100).write(to: stale)
    let kept = Fixture.download(of: package.files[0], in: locations, id: "fake")
    try Fixture.manifest.prefix(3).write(to: kept)
    let fetcher = FakeFetcher.serving()
    fetcher.set("weight.bin", .error(HTTPStatusError(status: 403)))
    await #expect(throws: ModelInstallError.httpStatus(403)) {
      try await installer(fetcher).install(package) { _ in }
    }
    #expect(!exists(stale))
    #expect(try Data(contentsOf: kept) == Fixture.manifest)
    #expect(fetcher.resumedFrom("Manifest.json") == [3])
  }

  @Test func aFetcherThatCannotResumeStillInstalls() async throws {
    let inner = FakeFetcher.serving()
    let package = Fixture.package()
    let partial = Fixture.download(of: package.files[2], in: locations, id: "fake")
    try FileManager.default.createDirectory(
      at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Fixture.weights.prefix(1000).write(to: partial)
    let url = try await installer(fetchingWith: WholeFileFetcher(inner: inner))
      .install(package) { _ in }
    #expect(exists(url.appending(path: "marker")))
    #expect(fetcher(inner, fetched: "weight.bin"))
  }

  private func fetcher(_ fetcher: FakeFetcher, fetched suffix: String) -> Bool {
    fetcher.requests(endingWith: suffix) == 1 && fetcher.resumedFrom(suffix).isEmpty
  }

  /// Two pinned paths with the same bytes share one download, and each gets its copy.
  @Test func filesWithTheSameBytesAreBothInstalled() async throws {
    let file = { (path: String) in
      ModelFile(path: path, bytes: Int64(Fixture.config.count), sha256: sha256Hex(Fixture.config))
    }
    let package = ModelPackage(
      id: "twins",
      source: HuggingFaceSource(
        repo: "test/twins", revision: String(repeating: "c", count: 40),
        files: [file("a/config.json"), file("b/config.json")]),
      form: .folder(path: ""), artifactName: "twins.mlx")
    let url = try await installer(.serving()).install(package) { _ in }
    #expect(try Data(contentsOf: url.appending(path: "a/config.json")) == Fixture.config)
    #expect(try Data(contentsOf: url.appending(path: "b/config.json")) == Fixture.config)
  }

  @Test func anEmptyFileIsInstalled() async throws {
    let empty = ModelFile(path: "m/empty.txt", bytes: 0, sha256: sha256Hex(Data()))
    let package = ModelPackage(
      id: "empty",
      source: HuggingFaceSource(
        repo: "test/empty", revision: String(repeating: "c", count: 40), files: [empty]),
      form: .folder(path: "m"), artifactName: "empty.mlx")
    let fetcher = FakeFetcher(["empty.txt": .data(Data())])
    let url = try await installer(fetcher).install(package) { _ in }
    #expect(exists(url.appending(path: "empty.txt")))
  }

  // MARK: - The repository's root as the folder

  /// `.folder(path: "")` makes the whole staging folder the model. Nothing the installer
  /// keeps for itself (the downloads) may end up inside it.
  @Test func theRootFolderInstallsExactlyThePinnedFiles() async throws {
    let package = Fixture.rootFolder()
    let url = try await installer(.serving()).install(package) { _ in }
    #expect(url == locations.artifact(of: package))
    #expect(url.hasDirectoryPath)
    #expect(
      try contents(of: url) == [
        "config.json", "model.safetensors", "tokenizer", "tokenizer/tokenizer.json",
      ])
    #expect(try Data(contentsOf: url.appending(path: "model.safetensors")) == Fixture.weights)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: locations.folder(for: package.id).path())
        == ["model.mlx"])
  }

  @Test func theRootFolderInstallsExactlyThePinnedFilesAfterAResume() async throws {
    let package = Fixture.rootFolder()
    let fetcher = FakeFetcher.serving()
    fetcher.set("model.safetensors", .lost(Fixture.weights, after: 2000))
    await #expect(throws: ModelInstallError.self) {
      try await installer(fetcher).install(package) { _ in }
    }
    fetcher.set("model.safetensors", .data(Fixture.weights))
    let url = try await installer(fetcher).install(package) { _ in }
    #expect(fetcher.resumedFrom("model.safetensors") == [0, 2000])
    #expect(
      try contents(of: url) == [
        "config.json", "model.safetensors", "tokenizer", "tokenizer/tokenizer.json",
      ])
    #expect(try Data(contentsOf: url.appending(path: "model.safetensors")) == Fixture.weights)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: locations.folder(for: package.id).path())
        == ["model.mlx"])
  }

  @Test func diskUsageCountsEveryFile() throws {
    let folder = locations.folder(for: "x")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(count: 1000).write(to: folder.appending(path: "a"))
    try Data(count: 24).write(to: folder.appending(path: "b"))
    #expect(locations.diskUsage() == 1024)
  }
}
