import Foundation

/// A store's selected root. An unavailable folder must never silently redirect a download.
public enum ModelFolderChoice: Equatable, Sendable {
  case container
  case chosen(URL)
  case unavailable(URL)

  /// The chosen folder, available or not.
  public var url: URL? {
    switch self {
    case .container: nil
    case .chosen(let url), .unavailable(let url): url
    }
  }

  #if os(macOS)
    @MainActor
    public func matches(_ other: Self) -> Bool {
      switch (self, other) {
      case (.container, .container): true
      case (.chosen(let a), .chosen(let b)), (.unavailable(let a), .unavailable(let b)):
        ModelFolder.canonical(a) == ModelFolder.canonical(b)
      default: false
      }
    }
  #endif
}
