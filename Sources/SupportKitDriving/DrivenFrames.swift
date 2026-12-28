#if os(macOS) && DEBUG
  import AppKit
  import ObjectiveC

  /// Keeps the layout of a driven copy's windows out of the person's preferences.
  ///
  /// AppKit saves a window's frame, a split view's and a toolbar's items by itself, under an
  /// autosave name or the toolbar's identifier, in `UserDefaults.standard`: the person's own
  /// domain, which `SupportDefaults` cannot redirect. A driven copy would move the person's
  /// windows at their next launch.
  ///
  /// So a window or a split view that is given a name takes the layout saved under it, and not
  /// the name. Clearing the name later is too late: a SwiftUI Settings window has saved its frame
  /// by the end of the pass that opened it, and a split view saves in a layout pass that posts no
  /// notification (both measured on macOS 27, 2026-12-28). A toolbar is never told to save, and
  /// so shows its default items.
  @MainActor
  enum DrivenFrames {
    private(set) static var areNamesRefused = false

    private static let exchanges: [(type: AnyClass, original: Selector, replacement: Selector)] = [
      (
        NSWindow.self, #selector(NSWindow.setFrameAutosaveName(_:)),
        #selector(NSWindow.supportKitDrivenReadFrame(autosaveName:))
      ),
      (
        NSWindow.self, #selector(NSWindow.saveFrame(usingName:)),
        #selector(NSWindow.supportKitDrivenSaveNoFrame(usingName:))
      ),
      (
        NSSplitView.self, #selector(setter: NSSplitView.autosaveName),
        #selector(NSSplitView.supportKitDrivenReadLayout(autosaveName:))
      ),
      (
        NSToolbar.self, #selector(setter: NSToolbar.autosavesConfiguration),
        #selector(NSToolbar.supportKitDrivenSaveNoConfiguration(_:))
      ),
    ]

    /// For the life of the process, from before its first window. The classes themselves are
    /// changed, since an app has no place to say so for the windows SwiftUI makes.
    static func refuseNames() {
      guard !areNamesRefused else { return }
      areNamesRefused = true
      exchange()
    }

    /// Puts AppKit back as it was, for the tests that share this process.
    static func allowNames() {
      guard areNamesRefused else { return }
      areNamesRefused = false
      exchange()
    }

    private static func exchange() {
      for exchange in exchanges {
        guard let from = class_getInstanceMethod(exchange.type, exchange.original),
          let to = class_getInstanceMethod(exchange.type, exchange.replacement)
        else { continue }
        method_exchangeImplementations(from, to)
      }
    }

    /// Takes away what a window was given before names were refused.
    static func forget(_ windows: [NSWindow]) {
      for window in windows {
        if !window.frameAutosaveName.isEmpty { window.setFrameAutosaveName("") }
        if let toolbar = window.toolbar, toolbar.autosavesConfiguration {
          toolbar.autosavesConfiguration = false
        }
      }
    }
  }

  /// Its address is the key under which a window or a split view keeps the name it was given.
  @MainActor private var givenNameKey: UInt8 = 0

  extension NSResponder {
    /// The name last given and not kept. The layout under it is read once: the name AppKit answers
    /// stays empty, so a view that sets it whenever the two differ does so at every update, and
    /// would go back to the saved layout each time.
    @MainActor fileprivate var givenName: String? {
      get { objc_getAssociatedObject(self, &givenNameKey) as? String }
      set {
        objc_setAssociatedObject(self, &givenNameKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC)
      }
    }
  }

  // `dynamic`, so that a method calling its own name goes through the exchange to AppKit's.

  extension NSWindow {
    /// `setFrameAutosaveName` once names are refused: the saved frame is taken, the name is not.
    @objc dynamic fileprivate func supportKitDrivenReadFrame(
      autosaveName name: NSWindow.FrameAutosaveName
    ) -> Bool {
      guard !name.isEmpty else {
        givenName = nil
        return supportKitDrivenReadFrame(autosaveName: name)
      }
      guard givenName != name else { return true }
      // AppKit gives a name to one window at a time; the others keep the place they opened in.
      let isTaken = (NSApp?.windows ?? []).contains { $0 !== self && $0.givenName == name }
      guard !isTaken else { return false }
      givenName = name
      setFrameUsingName(name)
      return true
    }

    /// `saveFrame(usingName:)` once names are refused.
    @objc dynamic fileprivate func supportKitDrivenSaveNoFrame(
      usingName name: NSWindow.FrameAutosaveName
    ) {}
  }

  extension NSSplitView {
    /// Setting `autosaveName` once names are refused. AppKit lays the split view out as it was
    /// saved when the name is set, and keeps that layout when the name goes.
    @objc dynamic fileprivate func supportKitDrivenReadLayout(
      autosaveName name: NSSplitView.AutosaveName?
    ) {
      if let name, givenName != name { supportKitDrivenReadLayout(autosaveName: name) }
      givenName = name
      supportKitDrivenReadLayout(autosaveName: nil)
    }
  }

  extension NSToolbar {
    /// Setting `autosavesConfiguration` once names are refused.
    @objc dynamic fileprivate func supportKitDrivenSaveNoConfiguration(_ saves: Bool) {
      supportKitDrivenSaveNoConfiguration(false)
    }
  }
#endif
