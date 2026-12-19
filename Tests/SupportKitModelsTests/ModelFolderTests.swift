#if os(macOS)
  import Foundation
  import SupportKitModels
  import Testing

  @MainActor
  struct ModelFolderTests {
    @Test func selectionSurvivesRelaunchAndFailedReplacement() throws {
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let url = URL.temporaryDirectory.appending(path: suite)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: url) }
      let folder = ModelFolder(
        standard: .temporaryDirectory, bookmarkKey: "models", defaults: defaults)
      try folder.select(url)
      #expect(throws: (any Error).self) { try folder.select(url.appending(path: "missing")) }
      let reopened = ModelFolder(
        standard: .temporaryDirectory, bookmarkKey: "models", defaults: defaults)
      guard case .custom(let saved) = reopened.resolve() else {
        Issue.record("Lost the selected folder")
        return
      }
      #expect(saved.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
    }

    @Test func unavailableGrantIsPreservedUntilReset() throws {
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let folder = ModelFolder(
        standard: .temporaryDirectory, bookmarkKey: "models", defaults: defaults)
      let invalid = Data([0, 1, 2])
      defaults.set(invalid, forKey: "models")
      defaults.set("/Volumes/Offline", forKey: "models.path")
      #expect(folder.resolve() == .unavailable("/Volumes/Offline"))
      #expect(defaults.data(forKey: "models") == invalid)
      folder.reset()
      #expect(folder.resolve() == .standard(.temporaryDirectory))
      #expect(defaults.string(forKey: "models.path") == nil)
    }
  }
#endif
