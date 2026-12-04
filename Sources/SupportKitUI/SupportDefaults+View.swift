import SupportKit
import SwiftUI

extension View {
  /// Every `@AppStorage` below this view that names no `store:` reads and writes
  /// `SupportDefaults.store`: the person's preferences, or a driven copy's own suite.
  ///
  /// Put it on each scene's root view. It reaches only views below it, so three places need the
  /// store named instead: an `@AppStorage` on the `App` itself or in a `Commands`, and a view
  /// hosted from AppKit (`NSHostingView`, `NSHostingController`), which starts a new
  /// environment.
  public func supportDefaults() -> some View {
    defaultAppStorage(SupportDefaults.store)
  }
}
