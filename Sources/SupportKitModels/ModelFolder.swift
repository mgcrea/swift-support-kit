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
    private let pathKey: String
    private let standard: URL
    private var grant: URL?

    public init(
      standard: URL, bookmarkKey: String, defaults: UserDefaults = .standard, pathKey: String? = nil
    ) {
      self.standard = standard
      self.key = bookmarkKey
      self.pathKey = pathKey ?? bookmarkKey + ".path"
      self.defaults = defaults
    }

    deinit { grant?.stopAccessingSecurityScopedResource() }

    /// Apps that store a separate path use its presence as the selection flag.
    public func savedChoice() -> ModelFolderChoice {
      guard let path = defaults.string(forKey: pathKey) else { return .container }
      if case .custom(let url) = savedLocation() { return .chosen(url) }
      return .unavailable(URL(filePath: path, directoryHint: .isDirectory))
    }

    public func applyChoice(_ choice: ModelFolderChoice, relocate: (ModelFolderChoice) -> Void) {
      let location: Location
      switch choice {
      case .container: location = .standard(standard)
      case .unavailable(let url): location = .unavailable(url.path)
      case .chosen(let url): location = .custom(url)
      }
      apply(location) { applied in
        if case .chosen(let url) = choice, case .unavailable = applied {
          relocate(.unavailable(url))
        } else {
          relocate(choice)
        }
      }
    }

    public func resolve() -> Location {
      let location = savedLocation()
      var result = location
      apply(location, requireScope: false) { result = $0 }
      return result
    }

    /// Resolve afresh even while a grant is active. A bookmark can follow a move
    /// into the Trash, or a disk may have been replaced at the same mount point.
    private func savedLocation() -> Location {
      let path = defaults.string(forKey: pathKey)
      guard let data = defaults.data(forKey: key) else {
        if let path { return .unavailable(path) }
        return .standard(standard)
      }
      var stale = false
      guard
        let url = try? URL(
          resolvingBookmarkData: data,
          options: [.withSecurityScope, .withoutUI, .withoutMounting],
          relativeTo: nil, bookmarkDataIsStale: &stale),
        !Self.isInTrash(url)
      else { return .unavailable(path) }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      guard Self.isDirectory(url) else { return .unavailable(path ?? url.path) }
      if stale { try? persist(url) }
      if path.map({ Self.canonical(URL(filePath: $0)) }) != Self.canonical(url) {
        defaults.set(url.path(percentEncoded: false), forKey: pathKey)
      }
      return .custom(url)
    }

    public static func isInTrash(_ url: URL) -> Bool {
      url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    static func canonical(_ url: URL) -> String {
      (url.resolvingSymlinksInPath().path as NSString).standardizingPath
    }

    /// Keep the previous scope alive until the store has stopped using it.
    private func apply(
      _ location: Location, requireScope: Bool = true, relocate: (Location) -> Void
    ) {
      let previous = grant
      grant = nil
      defer { previous?.stopAccessingSecurityScopedResource() }
      guard case .custom(let url) = location else {
        relocate(location)
        return
      }
      let scoped = url.startAccessingSecurityScopedResource()
      guard scoped || !requireScope, !Self.isInTrash(url), Self.isDirectory(url) else {
        if scoped { url.stopAccessingSecurityScopedResource() }
        relocate(.unavailable(url.path))
        return
      }
      if scoped { grant = url }
      relocate(location)
    }

    /// Remove the returned observers from the same center when monitoring ends.
    public static func watchVolumes(
      on center: NotificationCenter = NSWorkspace.shared.notificationCenter,
      changed: @escaping @MainActor @Sendable () -> Void
    ) -> [any NSObjectProtocol] {
      [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
        center.addObserver(forName: name, object: nil, queue: .main) { _ in
          MainActor.assumeIsolated { changed() }
        }
      }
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
        guard !Self.isInTrash(url), Self.isDirectory(url) else {
          throw CocoaError(.fileReadNoSuchFile)
        }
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
      defaults.removeObject(forKey: pathKey)
    }

    private static func isDirectory(_ url: URL) -> Bool {
      FileManager.default.isReadableFile(atPath: url.path)
        && (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isDirectoryKey])
          .isDirectory) == true
    }

    /// Save a bookmark without switching the active store.
    public func persist(_ url: URL) throws {
      let data = try url.bookmarkData(options: .withSecurityScope)
      defaults.set(data, forKey: key)
      defaults.set(url.path(percentEncoded: false), forKey: pathKey)
    }

    private func releaseGrant() {
      grant?.stopAccessingSecurityScopedResource()
      grant = nil
    }
  }
#endif
