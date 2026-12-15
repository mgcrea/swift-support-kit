import Foundation

/// Pass the first directory component only. Apps store either file paths or directory paths.
/// Keep the first spelling for display, even when later items use different casing.
public struct LibraryFolderIndex: Sendable {
  private var folders: [String: (name: String, count: Int)] = [:]

  private let key: @Sendable (String) -> String

  /// Use the same comparison as the app's selection predicate.
  public init(
    key: @escaping @Sendable (String) -> String = {
      $0.precomposedStringWithCanonicalMapping.lowercased()
    }
  ) {
    self.key = key
  }

  public mutating func add(_ firstFolder: String) {
    guard !firstFolder.isEmpty else { return }
    folders[key(firstFolder), default: (firstFolder, 0)].count += 1
  }

  public var names: [String] {
    folders.values.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  public subscript(_ name: String) -> Int {
    folders[key(name)]?.count ?? 0
  }
}
