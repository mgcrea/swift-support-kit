#if os(macOS)
  import AppKit

  /// One sandbox grant per model library. The caller owns the layout below this
  /// folder and should finish active transfers before changing the grant.
  @MainActor
  public final class ModelFolder {
    public enum Location: Equatable {
      case standard(URL)
      case custom(URL)
      /// Retain the last path for display only. Do not start a fallback download.
      case unavailable(String?)
    }

    private let defaults: UserDefaults
    private let key: String
    private let standard: URL
    private var grant: URL?

    public init(standard: URL, bookmarkKey: String, defaults: UserDefaults = .standard) {
      self.standard = standard
      self.key = bookmarkKey
      self.defaults = defaults
    }

    deinit { grant?.stopAccessingSecurityScopedResource() }

    public func resolve() -> Location {
      guard let data = defaults.data(forKey: key) else { return .standard(standard) }
      if let grant, Self.isDirectory(grant) { return .custom(grant) }
      releaseGrant()
      var stale = false
      guard
        let url = try? URL(
          resolvingBookmarkData: data,
          options: [.withSecurityScope, .withoutUI, .withoutMounting],
          relativeTo: nil, bookmarkDataIsStale: &stale)
      else { return .unavailable(defaults.string(forKey: key + ".path")) }
      let scoped = url.startAccessingSecurityScopedResource()
      guard Self.isDirectory(url) else {
        if scoped { url.stopAccessingSecurityScopedResource() }
        return .unavailable(url.path)
      }
      if scoped { grant = url }
      defaults.set(url.path, forKey: key + ".path")
      if stale { try? persist(url) }
      return .custom(url)
    }

    /// Cancelling the panel or failing to save the new bookmark keeps the old grant.
    @discardableResult
    public func choose(message: String, startingAt: URL? = nil) throws -> URL? {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.canCreateDirectories = true
      panel.message = message
      panel.directoryURL = startingAt
      guard panel.runModal() == .OK, let url = panel.url else { return nil }
      try select(url)
      return url
    }

    public func select(_ url: URL) throws {
      let scoped = url.startAccessingSecurityScopedResource()
      do {
        guard Self.isDirectory(url) else { throw CocoaError(.fileReadNoSuchFile) }
        try persist(url)
      } catch {
        if scoped { url.stopAccessingSecurityScopedResource() }
        throw error
      }
      releaseGrant()
      if scoped { grant = url }
    }

    public func reset() {
      releaseGrant()
      defaults.removeObject(forKey: key)
      defaults.removeObject(forKey: key + ".path")
    }

    private static func isDirectory(_ url: URL) -> Bool {
      FileManager.default.isReadableFile(atPath: url.path)
        && (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isDirectoryKey])
          .isDirectory) == true
    }

    private func persist(_ url: URL) throws {
      let data = try url.bookmarkData(options: .withSecurityScope)
      defaults.set(data, forKey: key)
      defaults.set(url.path, forKey: key + ".path")
    }

    private func releaseGrant() {
      grant?.stopAccessingSecurityScopedResource()
      grant = nil
    }
  }
#endif
