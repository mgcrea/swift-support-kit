import Foundation

/// What an app checks before it downloads a model, and how the download reaches the network.
///
/// Silhouette's `ModelStore` and Carbone's `Models` each carried this word for word: the
/// headroom kept free beyond a download, the session configuration the privacy pages promise,
/// and the free-space read on the volume a models folder will be made on. The app keeps its
/// own blocker type and its own wording; this holds only the numbers and the reads.
public enum ModelDownloadPolicy {
  /// Free space kept beyond a download's size: 1 GiB.
  public static let headroom: Int64 = 1 << 30

  /// How a download reaches Hugging Face: ephemeral, with no cookie store and no cache, and
  /// cookies never set on a request. Sessions made from one ephemeral configuration share its
  /// cookies until the app quits, so `.ephemeral` alone would keep them between downloads. The
  /// apps' privacy pages say no cookie is sent or kept, and nothing downloaded is cached.
  ///
  /// Computed, so each caller gets a configuration of its own to change.
  public static var configuration: URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    return configuration
  }

  /// Space free for important data on the volume holding `folder`, or its nearest existing
  /// parent (a models folder is made at the first download). When it can't be read, nothing
  /// is blocked: this answers `.max`, and a disk that fills anyway fails the download with
  /// its reason.
  public static func volumeFreeSpace(at folder: URL) -> Int64 {
    let values = try? nearestExistingFolder(folder).resourceValues(
      forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage ?? .max
  }

  /// `folder`, or its nearest parent on disk. The path goes to `FileManager` unencoded: a
  /// percent-encoded "My%20Disk" reads as missing, and the walk would land on the boot disk.
  public static func nearestExistingFolder(_ folder: URL) -> URL {
    var url = folder
    while !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
      url.pathComponents.count > 1
    {
      url = url.deletingLastPathComponent()
    }
    return url
  }

  /// The free space a download of `downloadBytes` needs (its size plus `headroom`) when
  /// `available` falls short of it, or nil when it fits. `reclaiming` is space the install
  /// frees as it goes, such as the copy of the model it replaces, and counts as free.
  ///
  /// The answer is the full need, not the shortfall: it is what the app shows. Every sum
  /// saturates rather than traps, and `reclaiming` is subtracted from the need rather than
  /// added to `available`, because `available` is `.max` when it could not be read.
  public static func insufficientSpace(
    downloadBytes: Int64, available: Int64, reclaiming: Int64 = 0
  ) -> Int64? {
    let needed = saturating(downloadBytes.addingReportingOverflow(headroom), positive: true)
    let required = saturating(
      needed.subtractingReportingOverflow(reclaiming), positive: reclaiming < 0)
    return available < required ? needed : nil
  }

  /// `result`'s value, or the bound it overflowed past: `.max` when it went over, `.min` under.
  private static func saturating(
    _ result: (partialValue: Int64, overflow: Bool), positive: Bool
  ) -> Int64 {
    guard result.overflow else { return result.partialValue }
    return positive ? .max : .min
  }
}
