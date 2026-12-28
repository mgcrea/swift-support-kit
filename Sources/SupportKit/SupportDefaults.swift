import Foundation

/// The preferences this copy of the app reads and writes: `UserDefaults.standard`, except in a
/// driven copy, which gets a suite of its own.
///
/// A driven copy is a Debug build launched beside the person's own copy with
/// `-DrivingChannel YES` (Cupertino's `apple_desktop_launch` with `channel: true`; see
/// `SupportKitDriving`). The two share the bundle id, and so `UserDefaults.standard`: left alone,
/// whatever the driven copy writes (a setting a check flips, the pane Settings opened on, a
/// prompt's counters, the Pro cache) lands live in the copy the person is using. Here it lands in
/// `<bundle id>.driven` instead, a domain nobody else reads.
///
/// Every type in the kit that keeps something in the defaults takes this store unless it is
/// handed another. An app routes its own preferences the same way: `SupportDefaults.store`
/// where it names a `UserDefaults`, and `.supportDefaults()` (SupportKitUI) on each scene, or its
/// root view, for its `@AppStorage`.
///
/// What still reaches the person's domain: what AppKit writes there on its own (the Open panel's
/// last folder, text substitutions; `DrivenLaunch.keepWindowsFromSaving` stops the frames of
/// windows and split views, and toolbar customisation), and any code that names `UserDefaults.standard` or leaves an
/// `@AppStorage` outside a view that has the modifier. The argument and registration domains
/// are shared by every `UserDefaults`, so the suite still sees launch arguments and what was
/// registered on `.standard`.
///
/// The suite starts empty: a driven copy reads the registered defaults, not the person's
/// values, so a check starts from the same state on every Mac.
public enum SupportDefaults {
  /// What a driven copy's suite name adds to the bundle id.
  public nonisolated static let drivenSuffix = ".driven"

  /// Whether the arguments ask for the driving channel: `-DrivingChannel` followed by `YES`,
  /// `yes`, `true` or `1`. The same test as `DrivenLaunch.isRequested`, which this module
  /// cannot see.
  public nonisolated static func isDriven(_ arguments: [String]) -> Bool {
    guard let flag = arguments.firstIndex(of: "-DrivingChannel"), flag + 1 < arguments.count
    else { return false }
    return ["YES", "yes", "true", "1"].contains(arguments[flag + 1])
  }

  /// The suite a driven copy of `bundleIdentifier` keeps its preferences in.
  public nonisolated static func drivenSuiteName(for bundleIdentifier: String) -> String {
    bundleIdentifier + drivenSuffix
  }

  /// The store for a launch with these arguments, under this bundle id: the driven suite when
  /// the arguments ask for the channel and there is a bundle id to name it after, otherwise
  /// `.standard`. Not gated on DEBUG, for the tests; `store` is.
  public nonisolated static func resolve(
    arguments: [String], bundleIdentifier: String?
  ) -> UserDefaults {
    guard isDriven(arguments), let bundleIdentifier,
      let suite = UserDefaults(suiteName: drivenSuiteName(for: bundleIdentifier))
    else { return .standard }
    return suite
  }

  /// This process's store, decided once from its arguments. Always `.standard` in a Release
  /// build and on iOS, which have no driving channel.
  public nonisolated(unsafe) static let store: UserDefaults = {
    #if os(macOS) && DEBUG
      resolve(
        arguments: ProcessInfo.processInfo.arguments,
        bundleIdentifier: Bundle.main.bundleIdentifier)
    #else
      .standard
    #endif
  }()

  /// Whether this process keeps its preferences apart from the person's.
  public nonisolated static var isSeparate: Bool { store !== UserDefaults.standard }
}
