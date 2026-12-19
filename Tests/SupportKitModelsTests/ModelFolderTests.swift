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

    @Test func legacyPathIsPreservedUntilReset() throws {
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let folder = ModelFolder(
        standard: .temporaryDirectory, bookmarkKey: "bookmark", defaults: defaults, pathKey: "path")
      let saved = URL(filePath: "/Volumes/Offline Disk", directoryHint: .isDirectory)
      defaults.set(saved.path, forKey: "path")
      #expect(folder.savedChoice() == .unavailable(saved))
      #expect(folder.resolve() == .unavailable(saved.path))
      defaults.set(Data([0]), forKey: "bookmark")
      #expect(folder.savedChoice() == .unavailable(saved))
      folder.reset()
      #expect(folder.savedChoice() == .container)
      #expect(defaults.object(forKey: "path") == nil)
    }

    @Test func trashDoesNotReplaceSavedPath() throws {
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let root = URL.temporaryDirectory.appending(path: suite)
      let trash = root.appending(path: ".Trash/Models")
      try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let folder = ModelFolder(standard: root, bookmarkKey: "bookmark", defaults: defaults)
      try folder.persist(trash)
      defaults.set(root.path, forKey: "bookmark.path")
      #expect(folder.resolve() == .unavailable(root.path))
      #expect(defaults.string(forKey: "bookmark.path") == root.path)
      #expect(ModelFolder.isInTrash(URL(filePath: "/Volumes/Disk/.Trashes/501/Models")))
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
