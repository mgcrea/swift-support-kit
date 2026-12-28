import SupportKit
import SwiftUI

extension View {
  /// Every `@AppStorage` below this view that names no `store:` reads and writes
  /// `SupportDefaults.store`: the person's preferences, or a driven copy's own suite.
  ///
  /// Put it on a scene's root view, or on the scene itself (`Scene.supportDefaults()`), which a
  /// `WindowGroup` with no id needs. It reaches only views below it, so three places need the
  /// store named instead: an `@AppStorage` on the `App` itself or in a `Commands`, and a view
  /// hosted from AppKit (`NSHostingView`, `NSHostingController`), which starts a new
  /// environment.
  public func supportDefaults() -> some View {
    defaultAppStorage(SupportDefaults.store)
  }
}

extension Scene {
  /// `View.supportDefaults()` for every view of the scene, without touching its root view.
  ///
  /// The one to use on a `WindowGroup` with no id: the Mac saves its window's frame under the
  /// type of the root view, so a modifier added there gives the frame a new name, and everyone's
  /// window opens at the default place after the update (Chevalet, macOS 27, 2026-12-28). Giving
  /// the group an id changes the name too.
  public func supportDefaults() -> some Scene {
    defaultAppStorage(SupportDefaults.store)
  }
}
